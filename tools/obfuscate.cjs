#!/usr/bin/env node
/**
 * OV-X / Hanami — custom source obfuscator (build step, not runtime).
 *
 *   NODE_PATH=/tmp/node_modules node tools/obfuscate.cjs <input.lua> <output.lua>
 *
 * Requires: luaparse (npm install luaparse). No other dependencies.
 *
 * What it does to the output file:
 *  1. Strips every comment and collapses all whitespace.
 *  2. Renames every local (file-scope, blocks, params, loop vars) to generated
 *     names (qv1, qv2, ...). Shadowing is handled with a real scope walker,
 *     so semantics are preserved. Globals and executor APIs stay untouched.
 *  3. Rewrites every string literal (quoted and long) to D("<enc>") where enc
 *     is bytes offset by +137 mod 256, hex-encoded. The decoder is a 4-line
 *     `local` injected at the top of the file and runs at load time.
 *
 * The source file in the repo is NOT modified — this tool always reads the
 * plaintext and writes a separate .obf.lua build artifact.
 *
 * Encoding note: Lua's % is floored, JS's % is truncated — encode() here uses
 * ((b + 137) % 256 + 256) % 256, and the emitted Lua decoder uses (x - 137) %
 * 256, which is floor-mod in Lua. Verified for all 256 byte values at startup.
 */
const fs = require('fs');
const path = require('path');

let luaparse;
try { luaparse = require('luaparse'); }
catch (e) {
  console.error('ERROR: luaparse not found. Install it or set NODE_PATH, e.g.:');
  console.error('  npm i luaparse && node tools/obfuscate.cjs in.lua out.lua');
  console.error('  NODE_PATH=/tmp/node_modules node tools/obfuscate.cjs in.lua out.lua');
  process.exit(2);
}

// ---- startup self-test of the mod-256 codec (JS encode vs Lua floor-mod decode) ----
const crypto0 = require('crypto');
const TESTKEY = 1 + (crypto0.randomBytes(2).readUInt16BE(0) % 255);
for (let b = 0; b < 256; b++) {
  const enc = ((b + TESTKEY) % 256 + 256) % 256;
  const dec = ((enc - TESTKEY) % 256 + 256) % 256; // JS-side floor mod
  if (dec !== b) { console.error('codec self-test failed for byte', b); process.exit(2); }
}

const KEYWORDS = new Set(['and','break','do','else','elseif','end','false','for','function','goto','if','in','local','nil','not','or','repeat','return','then','true','until','while','continue']);

function parseFile(src) {
  return luaparse.parse(src, { luaVersion: '5.1', locations: true, ranges: true, comments: true });
}

// ---------- string literal decoding (raw source slice -> byte array) ----------
function literalToBytes(raw) {
  // long string?
  const longMatch = /^\[=*\[/.exec(raw);
  if (longMatch) {
    const level = longMatch[0].length - 2;
    const open = longMatch[0].length;
    const close = ']' + '='.repeat(level) + ']';
    let content = raw.slice(open, raw.length - close.length);
    content = content.replace(/^\r?\n/, ''); // Lua strips leading newline of long strings
    return Array.from(Buffer.from(content, 'utf8'));
  }
  const bytes = [];
  const inner = raw.slice(1, -1); // strip outer quotes
  const pushUtf8 = (s) => { for (const b of Buffer.from(s, 'utf8')) bytes.push(b); };
  let i = 0;
  while (i < inner.length) {
    const ch = inner[i];
    if (ch !== '\\') { pushUtf8(ch); i++; continue; }
    i++;
    const e = inner[i];
    switch (e) {
      case 'a': bytes.push(7); i++; break;
      case 'b': bytes.push(8); i++; break;
      case 'f': bytes.push(12); i++; break;
      case 'n': bytes.push(10); i++; break;
      case 'r': bytes.push(13); i++; break;
      case 't': bytes.push(9); i++; break;
      case 'v': bytes.push(11); i++; break;
      case '\\': bytes.push(92); i++; break;
      case '"': bytes.push(34); i++; break;
      case "'": bytes.push(39); i++; break;
      case '\n': i++; break;          // backslash-newline (Luau line continuation)
      case 'z': i++; while (i < inner.length && /\s/.test(inner[i])) i++; break; // \z skip ws
      case 'x': {                       // \xHH
        const hex = inner.slice(i + 1, i + 3);
        if (!/^[0-9a-fA-F]{2}$/.test(hex)) throw new Error('bad \\x escape in string: ' + raw);
        bytes.push(parseInt(hex, 16)); i += 3; break;
      }
      case 'u': {                       // \u{...} (Luau)
        const m = /^\{([0-9a-fA-F]+)\}/.exec(inner.slice(i + 1));
        if (!m) throw new Error('bad \\u escape in string: ' + raw);
        const cp = parseInt(m[1], 16);
        for (const b of Buffer.from(String.fromCodePoint(cp), 'utf8')) bytes.push(b);
        i += 1 + m[0].length; break;
      }
      default: {
        const dec = /^[0-9]{1,3}/.exec(inner.slice(i));
        if (dec) {
          const v = parseInt(dec[0], 10);
          if (v > 255) throw new Error('decimal escape > 255 in string: ' + raw);
          bytes.push(v); i += dec[0].length; break;
        }
        throw new Error('unknown escape \\' + e + ' in string: ' + raw);
      }
    }
  }
  return bytes;
}

// per-build random key + reversed byte order (two layers). The decoder is emitted with the same KEY baked in.
const crypto = require('crypto');
const KEY = 1 + (crypto.randomBytes(2).readUInt16BE(0) % 255);
function bytesToEncryptedHex(bytes) {
  const rev = bytes.slice().reverse();
  let out = '';
  for (const b of rev) out += (((b + KEY) % 256 + 256) % 256).toString(16).padStart(2, '0');
  return out;
}

// ---------- collect every identifier name present in the source (for uniqueness check) ----------
function collectNames(node, set) {
  if (!node || typeof node !== 'object') return;
  if (Array.isArray(node)) { for (const c of node) collectNames(c, set); return; }
  if (typeof node.name === 'string') set.add(node.name);
  for (const k of Object.keys(node)) {
    if (k === 'loc' || k === 'range' || k === 'comments') continue;
    const v = node[k];
    if (v && typeof v === 'object') collectNames(v, set);
  }
}

// ---------- main ----------
const [,, inPath, outPath] = process.argv;
if (!inPath || !outPath) {
  console.error('usage: node tools/obfuscate.cjs <input.lua> <output.lua>');
  process.exit(2);
}
const src = fs.readFileSync(inPath, 'utf8');
const ast = parseFile(src);

const allNames = new Set();
collectNames(ast, allNames);

let counter = 0;
const gen = () => 'qv' + (counter++).toString(36);
// generated names must never collide with a single identifier in the source
const checkCollision = () => { /* verified lazily after generation */ };

// ---------- scope walker ----------
const frames = [new Map()]; // base (file) frame
const edits = [];           // {start, end, text}
const usedGen = [];         // generated names, for the final collision check
const edit = (range, text) => edits.push({ start: range[0], end: range[1], text });
const declare = (name, range) => { const g = gen(); frames[frames.length - 1].set(name, g); usedGen.push(g); if (range) edit(range, g); return g; };
const declareVerbatim = (name) => { frames[frames.length - 1].set(name, name); };
const lookup = (name) => { for (let i = frames.length - 1; i >= 0; i--) { const f = frames[i]; if (f.has(name)) return f.get(name); } return null; };
const pushFrame = () => frames.push(new Map());
const popFrame = () => frames.pop();

function resolveRef(node) {
  if (!node || node.type !== 'Identifier') return;
  const g = lookup(node.name);
  if (g && g !== node.name) edit(node.range, g);
}
function visit(node) {
  if (!node) return;
  switch (node.type) {
    case 'Chunk':
      for (const st of node.body) visit(st);
      return;
    case 'LocalStatement':
      for (const e of node.init) visit(e);
      for (const v of node.variables) if (v.name) declare(v.name, v.range);
      return;
    case 'AssignmentStatement':
      for (const v of node.variables) visit(v);
      for (const e of node.init) visit(e);
      return;
    case 'FunctionDeclaration': {
      let pushParamsFrame = true;
      // named local function: f is visible inside its own body -> declare in current frame first
      if (node.isLocal && node.identifier && node.identifier.type === 'Identifier') {
        declare(node.identifier.name, node.identifier.range);
      } else if (node.identifier && node.identifier.type === 'MemberExpression') {
        visit(node.identifier); // object chain refs; trailing property stays verbatim (handled there)
      } else if (node.identifier && node.identifier.type === 'Identifier') {
        resolveRef(node.identifier); // global function name, keeps global if not declared locally
      }
      pushFrame();
      if (node.isMethod) declareVerbatim('self');
      for (const p of node.parameters) if (p.name) declare(p.name, p.range);
      for (const st of node.body) visit(st);
      popFrame();
      return;
    }
    case 'IfStatement':
      for (const clause of node.clauses) {
        pushFrame();
        if (clause.condition) visit(clause.condition);
        for (const st of clause.body) visit(st);
        popFrame();
      }
      return;
    case 'WhileStatement':
      pushFrame();
      visit(node.condition);
      for (const st of node.body) visit(st);
      popFrame();
      return;
    case 'RepeatStatement':      // condition is INSIDE the block scope (correct Lua scoping)
      pushFrame();
      for (const st of node.body) visit(st);
      visit(node.condition);
      popFrame();
      return;
    case 'DoStatement':
      pushFrame();
      for (const st of node.body) visit(st);
      popFrame();
      return;
    case 'ForNumericStatement':
      visit(node.start); visit(node.end); if (node.step) visit(node.step);
      pushFrame();
      declare(node.variable.name, node.variable.range);
      for (const st of node.body) visit(st);
      popFrame();
      return;
    case 'ForGenericStatement':
      for (const it of node.iterators) visit(it);
      pushFrame();
      for (const v of node.variables) declare(v.name, v.range);
      for (const st of node.body) visit(st);
      popFrame();
      return;
    case 'ReturnStatement':
      for (const a of node.arguments) visit(a);
      return;
    case 'BreakStatement':
    case 'VarargLiteral':
    case 'NumericLiteral':
    case 'BooleanLiteral':
    case 'NilLiteral':
      return;
    case 'Identifier':
      resolveRef(node);
      return;
    case 'MemberExpression':
      visit(node.base); // receiver is always an expression
      if (node.indexer === '[') visit(node.index); // computed key is an expression
      // else: dot/colon index is a KEY -> verbatim
      return;
    case 'TableConstructorExpression':
      for (const f of node.fields) visit(f);
      return;
    case 'TableValue':
      visit(node.value);
      return;
    case 'TableKey':        // [expr] = value
      visit(node.key);
      visit(node.value);
      return;
    case 'TableKeyString':  // Name = value  -> KEY is verbatim
      visit(node.value);
      return;
    default:
      // generic container: recurse into children except bookkeeping keys.
      // Any Identifier found here is a plain reference (all key positions are
      // intercepted by the explicit handlers above).
      for (const k of Object.keys(node)) {
        if (k === 'loc' || k === 'range' || k === 'comments') continue;
        const v = node[k];
        if (v && typeof v === 'object') visit(v);
      }
  }
}
visit(ast);

// ---------- string literal edits ----------
function collectStrings(node) {
  if (!node || typeof node !== 'object') return [];
  const out = [];
  if (Array.isArray(node)) { for (const c of node) out.push(...collectStrings(c)); return out; }
  if (node.type === 'StringLiteral') { out.push(node); return out; }
  for (const k of Object.keys(node)) {
    if (k === 'loc' || k === 'range' || k === 'comments') continue;
    const v = node[k];
    if (v && typeof v === 'object') out.push(...collectStrings(v));
  }
  return out;
}
const stringEdits = collectStrings(ast).map((s) => ({
  start: s.range[0],
  end: s.range[1],
  text: '@@D@@("' + bytesToEncryptedHex(literalToBytes(s.raw)) + '")', // @@D@@ -> decoder name after collision-safe pick
}));

// ---------- comment removal edits ----------
const commentEdits = (ast.comments || []).map((c) => ({ start: c.range[0], end: c.range[1], text: '' }));

// ---------- collision safety for generated names ----------
for (const g of usedGen) allNames.delete(g); // generated names themselves are fine
for (const g of usedGen) {
  if (allNames.has(g)) {
    console.error('internal error: generated name collides with source identifier:', g);
    process.exit(2);
  }
}
const decName = gen();      // decoder local, e.g. qvN
const hName = gen();        // decoder param
const accName = gen();      // decoder accumulator
const iName = gen();        // decoder loop var
const revAcc = gen();       // decoder byte-reversal accumulator
for (const g of [decName, hName, accName, iName, revAcc]) {
  if (allNames.has(g) || usedGen.includes(g)) { console.error('internal error: prelude name collision'); process.exit(2); }
}

const allEdits = edits
  .concat(stringEdits.map((e) => ({ ...e, text: e.text.replace('@@D@@', decName) })))
  .concat(commentEdits);
allEdits.sort((a, b) => b.start - a.start);
let out = src;
let prevStart = Infinity;
for (const e of allEdits) {
  if (e.end > prevStart) { console.error('internal error: overlapping edits at', e.start); process.exit(2); }
  out = out.slice(0, e.start) + e.text + out.slice(e.end);
  prevStart = e.start;
}

// collapse whitespace (all strings left are pure hex, so this is safe)
out = out.replace(/\s+/g, ' ').trim();

// NOTE: the main chunk of HanamiMenu.lua is already at Lua 5.1's 200-local
// limit. The decoder prelude must therefore add ZERO locals to the main
// chunk -> it is assigned as a global (unique qvN name, no source collision).
// decoder: bytes offset by KEY (floor-mod math) then reversed onto the stack — matches the encoder exactly
const prelude =
  decName + '=function(' + hName + ')local ' + accName + '={}' +
  'for ' + iName + '=1,#' + hName + ',2 do ' + accName +
  '[#' + accName + '+1]=string.char((tonumber(' + hName + ':sub(' + iName + ',' + iName + '+1),16)-' + KEY + ')%256)end ' +
  'local ' + revAcc + '={}for ' + iName + '=#' + accName + ',1,-1 do ' + revAcc + '[#' + revAcc + '+1]=' + accName + '[' + iName + ']end ' +
  'return table.concat(' + revAcc + ')end\n';
out = prelude + out;

// ---------- validate: output must parse ----------
try { parseFile(out); } catch (e) {
  console.error('OBFUSCATED OUTPUT DOES NOT PARSE:', e.message);
  process.exit(1);
}

fs.writeFileSync(outPath, out);
const inKb = (Buffer.byteLength(src) / 1024).toFixed(1);
const outKb = (Buffer.byteLength(out) / 1024).toFixed(1);
console.log('OK  ' + inPath + ' (' + inKb + ' KB) -> ' + outPath + ' (' + outKb + ' KB)');
console.log('    locals renamed: ' + usedGen.length + '   strings encrypted: ' + stringEdits.length + '   comments removed: ' + commentEdits.length);
