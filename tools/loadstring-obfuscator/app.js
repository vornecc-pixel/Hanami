/* OV-X // Loadstring Obfuscator — core encoders + UI wiring.
 * Pure encoder functions are exported for node-side self-tests
 * (executing generated snippets in fengari / stock Lua 5.1 semantics). */

const Core = (() => {
  const utf8ToBytes = (s) => Array.from(new TextEncoder().encode(s));
  const hex2 = (b) => b.toString(16).padStart(2, '0');
  // encoder mirror of the Lua floor-mod decoder: (x - off) % 256
  const encOff = (b, off) => (((b + off) % 256) + 256) % 256;
  const decOff = (b, off) => (((b - off) % 256) + 256) % 256;
  const rndInt = (n) => {
    if (typeof crypto !== 'undefined' && crypto.getRandomValues) {
      const a = new Uint32Array(1); crypto.getRandomValues(a); return a[0] % n;
    }
    return Math.floor(Math.random() * n);
  };
  const junkIdent = () => {
    const n = 2 + rndInt(3); let s = 'qv';
    for (let i = 0; i < n; i++) s += 'abcdefghijklmnopqrstuvwxyz0123456789'[rndInt(36)];
    return s;
  };
  const escapeLuaStr = (s) => s.replace(/\\/g, '\\\\').replace(/"/g, '\\"');

  const splitTokens = (tokens, k) => {
    if (!k || k <= 0) return [tokens];
    const out = [];
    for (let i = 0; i < tokens.length; i += k) out.push(tokens.slice(i, i + k));
    return out;
  };

  // ---------- URL extraction ----------
  const URL_RE = /https?:\/\/[^\s"')\]]+/;
  const extractUrl = (input) => {
    const m = URL_RE.exec(input || '');
    if (m) return m[0];
    const t = (input || '').trim();
    if (/^https?:\/\/\S+$/.test(t)) return t;
    return null;
  };

  // ---------- per-mode generators: return the Lua expression text that evaluates to the URL ----------
  function genDecimal(url, chunk) {
    const toks = utf8ToBytes(url).map(b => '\\' + b);
    const pieces = splitTokens(toks, chunk).map(ps => '"' + ps.join('') + '"');
    return pieces.join(' .. ');
  }

  function genHex(url, chunk) {
    const toks = utf8ToBytes(url).map(b => hex2(b));
    const pieces = splitTokens(toks, chunk ? chunk : 0).map(ps => '"' + ps.join('') + '"');
    // offset-0 decoder (plain hex)
    const arg = pieces.join(' .. ');
    return '(function(h) local t = {} for i = 1, #h, 2 do t[#t + 1] = string.char(tonumber(h:sub(i, i + 1), 16)) end return table.concat(t) end)(' + arg + ')';
  }

  function genOffset(url, chunk) {
    const off = 1 + rndInt(255);
    const toks = utf8ToBytes(url).map(b => hex2(encOff(b, off)));
    const pieces = splitTokens(toks, chunk ? chunk : 0).map(ps => '"' + ps.join('') + '"');
    const arg = pieces.join(' .. ');
    return '(function(h, o) local t = {} for i = 1, #h, 2 do t[#t + 1] = string.char((tonumber(h:sub(i, i + 1), 16) - o) % 256) end return table.concat(t) end)(' + arg + ', ' + off + ')';
  }

  function genReverse(url, chunk) {
    const toks = utf8ToBytes(url).reverse().map(b => escapeLuaStr(String.fromCharCode(b)));
    const pieces = splitTokens(toks, chunk).map(ps => '"' + ps.join('') + '"');
    return '(' + pieces.join(' .. ') + '):reverse()';
  }

  function genCharCodes(url, chunk) {
    const bytes = utf8ToBytes(url);
    const groups = splitTokens(bytes, chunk > 0 ? chunk : bytes.length);
    return groups.map(g => 'string.char(' + g.join(', ') + ')').join(' .. ');
  }

  function genPlainSplit(url, chunk) {
    const toks = Array.from(url).map(escapeLuaStr);
    const pieces = splitTokens(toks, chunk > 0 ? chunk : Number.MAX_SAFE_INTEGER).map(ps => '"' + ps.join('') + '"');
    return pieces.join(' .. ');
  }

  // ---------- custom VM mode: bytecodes + per-build shuffled opcode IDs ----------
  const vmGen = (url) => {
    const bytes = utf8ToBytes(url);
    // two distinct opcode IDs in random positions out of 1..254, per build
    const idChar = 10 + rndInt(100);            // e.g. opcode for "emit char"
    let idNop = 110 + rndInt(140);              // e.g. opcode for "trap door / no-op"
    if (idNop === idChar) idNop += 1;
    const names = ['prog', 'buf', 'pc', 'opcode', 'arg', 'url'].map(() => junkIdent());
    const [vProg, vBuf, vPc, vOp, vArg, vUrl] = names;
    // emit program: one real op per byte, plus ~1 NOP decoy per 4 bytes
    const prog = [];
    for (const b of bytes) {
      prog.push(idChar, b);
      if (rndInt(4) === 0) prog.push(idNop, rndInt(256));
    }
    const lines = [];
    lines.push('(function()');
    lines.push('  -- cache prewarm bridge');
    lines.push('  if _VERSION == "Lua 6.0" then local ' + junkIdent() + ' = os.clock and os.clock() or 0 return end -- opaque predicate: never true');
    lines.push('  local opChar, opNop = ' + idChar + ', ' + idNop + ' -- shuffled opcode table (random per build)');
    lines.push('  local ' + vProg + ' = { ' + prog.join(', ') + ' }');
    lines.push('  local ' + vBuf + ' = {}');
    lines.push('  local ' + vPc + ' = 1');
    lines.push('  while ' + vPc + ' <= #' + vProg + ' do');
    lines.push('    local ' + vOp + ', ' + vArg + ' = ' + vProg + '[' + vPc + '], ' + vProg + '[' + vPc + ' + 1]');
    lines.push('    if ' + vOp + ' == opChar then ' + vBuf + '[#' + vBuf + ' + 1] = string.char(' + vArg + ')');
    lines.push('    elseif ' + vOp + ' == opNop then ' + vProg + '[' + vPc + '] = 0 -- decoy: program self-modifies, looks like real VM state');
    lines.push('    end');
    lines.push('    ' + vPc + ' = ' + vPc + ' + 2');
    lines.push('  end');
    lines.push('  local ' + vUrl + ' = table.concat(' + vBuf + ')');
    lines.push('  loadstring(game:HttpGet(' + vUrl + '))()');
    lines.push('end)()');
    return lines.join('\n');
  };

  // ---------- encrypted Lua obfuscator: whole-source cipher + mini-VM, per-build random ----------
  const rid = () => {
    const bytes = new Uint8Array(3);
    if (typeof crypto !== 'undefined' && crypto.getRandomValues) crypto.getRandomValues(bytes);
    else for (let i = 0; i < 3; i++) bytes[i] = Math.floor(Math.random() * 256);
    return 'qv' + Array.from(bytes).map(b => b.toString(16).padStart(2, '0')).join('');
  };
  const uniq = () => { const s2 = rid(); return s2; };

  /**
   * emitEncryptedLua(sourceBytes, opts):
   * whole source -> reversed bytes -> +KEY mod 256 -> hex payload, wrapped in a
   * per-build polymorphic mini-VM that decrypts, optionally integrity-checks the
   * plaintext, and loadstring()s it. Returns the .enc.lua text.
   */
  function emitEncryptedLua(sourceText, opts) {
    opts = opts || {};
    const integrity = opts.integrity !== false;
    const bytes = utf8ToBytes(sourceText);
    const KEY = 1 + rndInt(255);
    const rev = bytes.slice().reverse();
    let hex = '';
    for (const b of rev) hex += hex2(encOff(b, KEY));

    let CHECK = 0;
    if (integrity) for (const b of bytes) CHECK = (CHECK + b) % 16777259;

    const ids = [];
    while (ids.length < 6) { const id = 1 + (rndInt(224) + 1); if (!ids.includes(id)) ids.push(id); }
    const [idEmit, idKey, idCheck, idLoad, idNop] = ids;
    const ident = {
      stack: uniq(), handlers: uniq(), prog: uniq(), pc: uniq(),
      payload: uniq(), opA: uniq(), opB: uniq(), opC: uniq(), opD: uniq(),
    };
    const L = [];
    L.push('-- OV-X encrypted build (generated client-side by the OV-X Encrypted Lua Obfuscator)');
    L.push('(function()');
    L.push('\t-- channel constants (shuffled per build)');
    L.push('\tlocal ' + ident.opA + ', ' + ident.opB + ', ' + ident.opC + ', ' + ident.opD + ' = ' + idKey + ', ' + 16777259 + ', ' + CHECK + ', ' + KEY);
    // payload, chunked so the parser is happy on big files
    L.push('\tlocal ' + ident.payload + ' = "' + hex.slice(0, 65536) + '"');
    for (let off = 65536; off < hex.length; off += 65536) {
      L.push('\t\t.. "' + hex.slice(off, off + 65536) + '"');
    }
    L.push('\tlocal ' + ident.stack + ' = {}');
    L.push('\tlocal ' + ident.handlers + ' = {}');
    // decoy dispatch entries — never referenced by the program
    const decoyIds = [];
    while (decoyIds.length < 4) { const id = 100 + (rndInt(155) + 1); if (!ids.includes(id) && !decoyIds.includes(id)) decoyIds.push(id); }
    for (const d of decoyIds) {
      const dvar = uniq();
      L.push('\t' + ident.handlers + '[' + d + '] = function(' + uniq() + ') local ' + dvar + ' = ' + (rndInt(999) + 1) + ' ' + dvar + ' = (' + dvar + ' * ' + (rndInt(97) + 3) + ') % ' + ident.opB + ' return ' + dvar + ' end -- decoy');
    }
    // real handlers
    L.push('\t' + ident.handlers + '[' + idEmit + '] = function(' + ident.opD + ')');
    L.push('\t\tfor i = 1, #' + ident.payload + ', 2 do ' + ident.stack + '[#' + ident.stack + ' + 1] = string.char((tonumber(' + ident.payload + ':sub(i, i + 1), 16) - ' + ident.opD + ') % 256) end');
    L.push('\tend');
    L.push('\t' + ident.handlers + '[' + idKey + '] = function(' + uniq() + ')');
    L.push('\t\tlocal r = {} for i = #' + ident.stack + ', 1, -1 do r[#r + 1] = ' + ident.stack + '[i] end');
    L.push('\t\t' + ident.stack + ' = r');
    L.push('\tend');
    if (integrity) {
      L.push('\t' + ident.handlers + '[' + idCheck + '] = function(' + uniq() + ')');
      L.push('\t\tlocal t = table.concat(' + ident.stack + ') local h = 0');
      L.push('\t\tfor i = 1, #t do h = (h + t:byte(i)) % ' + ident.opB + ' end');
      L.push('\t\tif h ~= ' + CHECK + ' then error("integrity fault", 0) end');
      L.push('\tend');
    } else {
      L.push('\t' + ident.handlers + '[' + idCheck + '] = function(' + uniq() + ') end -- no-op check');
    }
    L.push('\t' + ident.handlers + '[' + idLoad + '] = function(' + uniq() + ')');
    L.push('\t\tloadstring(table.concat(' + ident.stack + '))()');
    L.push('\tend');
    L.push('\t' + ident.handlers + '[' + idNop + '] = function(' + uniq() + ') end -- trap');
    // bytecode program: emit, NOP decoys, reverse, check, load
    const prog = [idEmit, KEY, idNop, rndInt(256), idNop, rndInt(256), idKey, 0, idCheck, 0, idNop, rndInt(256), idLoad, 0];
    L.push('\tlocal ' + ident.prog + ' = { ' + prog.join(', ') + ' }');
    L.push('\tlocal ' + ident.pc + ' = 1');
    L.push('\twhile ' + ident.pc + ' <= #' + ident.prog + ' do');
    L.push('\t\tlocal op = ' + ident.prog + '[' + ident.pc + ']');
    L.push('\t\tlocal arg = ' + ident.prog + '[' + ident.pc + ' + 1]');
    L.push('\t\tlocal h = ' + ident.handlers + '[op]');
    L.push('\t\tif h then h(arg) end');
    L.push('\t\t' + ident.pc + ' = ' + ident.pc + ' + 2');
    L.push('\tend');
    L.push('end)()');
    return L.join('\n') + '\n';
  }

  const MODES = [
    { id: 'decimal', label: 'Decimal escapes', gen: genDecimal },
    { id: 'decimal', label: 'Decimal escapes', gen: genDecimal },
    { id: 'hex',     label: 'Hex + inline decoder', gen: genHex },
    { id: 'offset',  label: 'Offset cipher (our k-shifted mod 256)', gen: genOffset },
    { id: 'reverse', label: 'Reversed string', gen: genReverse },
    { id: 'chars',   label: 'Char-code list', gen: genCharCodes },
    { id: 'plain',   label: 'Plain split (no encoding)', gen: genPlainSplit },
    { id: 'vm',      label: 'Custom VM (bytecodes, shuffled opcodes)', gen: vmGen, full: true },
  ];

  // ---------- assembly ----------
  const NOTES = ['cache prewarm bridge', 'integrity anchor', 'runtime contact check', 'channel warm start', 'prefetch guard'];

  function buildVariant(url, opts) {
    let modeId = opts.mode;
    let paranoia = false;
    if (modeId === 'surprise++') { paranoia = true; modeId = 'vm'; }
    else if (modeId === 'surprise') {
      // surprises never pick VM (its code shape is distinctive); paranoia is opt-in
      const pool = MODES.filter(m => m.id !== 'vm');
      modeId = pool[rndInt(pool.length)].id;
    }
    const mode = MODES.find(m => m.id === modeId);
    // full-program modes emit the entire snippet (they run the fetch themselves)
    if (mode.full) return mode.gen(url);
    const k = opts.chunkBytes; // 0/none -> 0
    const expr = mode.gen(url, k);
    if (!opts.iife) {
      return 'loadstring(game:HttpGet(' + expr + '))()';
    }
    const note = NOTES[rndInt(NOTES.length)];
    const clockVar = junkIdent();
    const urlVar = junkIdent();
    const lines = [];
    lines.push('(function()');
    if (opts.junk) lines.push('  -- ' + note);
    lines.push('  local ' + clockVar + ' = os.clock and os.clock() or 0');
    if (paranoia || opts.opaque) {
      lines.push('  if _VERSION == "Lua 6.0" then local ' + junkIdent() + ' = 2 + 2 return end -- opaque predicate: never taken');
    }
    lines.push('  local ' + urlVar + ' = ' + expr);
    lines.push('  loadstring(game:HttpGet(' + urlVar + '))()');
    lines.push('end)()');
    return lines.join('\n');
  }

  return {
    extractUrl, buildVariant, utf8ToBytes, encOff, decOff, hex2,
    MODES, junkIdent, escapeLuaStr, splitTokens, emitEncryptedLua,
  };
})();

if (typeof module !== 'undefined' && module.exports) module.exports = Core;

/* ================= DOM wiring (browser only) ================= */
if (typeof document !== 'undefined') {
  const $ = (id) => document.getElementById(id);
  const input = $('input');
  const outList = $('outputs');
  const status = $('status');
  const encSel = $('encoding');
  const chunkSel = $('chunking');
  const iifeBox = $('iife');
  const junkBox = $('junk');
  const countSel = $('count');
  const generateBtn = $('generate');

  const flash = (msg) => {
    status.textContent = msg;
    status.classList.add('show');
    setTimeout(() => status.classList.remove('show'), 1800);
  };

  function setOutputs(items) {
    outList.innerHTML = '';
    items.forEach((item, i) => {
      const card = document.createElement('div');
      card.className = 'out-card';
      const head = document.createElement('div');
      head.className = 'out-head';
      head.innerHTML =
        '<span class="variant">VARIANT ' + (i + 1) + '</span>' +
        '<span class="mode">' + escapeHtml(item.note) + '</span>' +
        '<span class="chars">' + item.code.length.toLocaleString() + ' chars</span>';
      const area = document.createElement('textarea');
      area.className = 'out-area';
      area.readOnly = true;
      area.value = item.code;
      area.rows = Math.min(8, Math.max(3, item.code.split('\n').length + 1));
      const row = document.createElement('div');
      row.className = 'out-actions';
      const copyBtn = document.createElement('button');
      copyBtn.className = 'btn small';
      copyBtn.textContent = 'Copy';
      copyBtn.onclick = async () => {
        try { await navigator.clipboard.writeText(item.code); flash('Copied variant ' + (i + 1)); }
        catch { area.select(); document.execCommand('copy'); flash('Copied variant ' + (i + 1)); }
      };
      const dlBtn = document.createElement('button');
      dlBtn.className = 'btn small ghost';
      dlBtn.textContent = 'Download .lua';
      dlBtn.onclick = () => {
        const blob = new Blob([item.code], { type: 'text/plain' });
        const a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = 'loadstring-' + (i + 1) + '.lua';
        a.click();
        URL.revokeObjectURL(a.href);
      };
      row.appendChild(copyBtn); row.appendChild(dlBtn);
      card.appendChild(head); card.appendChild(area); card.appendChild(row);
      outList.appendChild(card);
    });
  }

  function escapeHtml(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;'); }

  generateBtn.addEventListener('click', () => {
    const raw = input.value || '';
    const url = Core.extractUrl(raw);
    if (!url) { flash('No URL found — paste a loadstring or a raw URL'); return; }
    const opts = {
      mode: encSel.value,
      chunkBytes: parseInt(chunkSel.value, 10) || 0,
      iife: iifeBox.checked,
      junk: junkBox.checked,
      opaque: document.getElementById('opaque').checked,
    };
    const n = parseInt(countSel.value, 10) || 1;
    const items = [];
    for (let i = 0; i < n; i++) {
      items.push({ code: Core.buildVariant(url, opts), note: (opts.mode === 'surprise' || opts.mode === 'surprise++') ? encSel.selectedOptions[0].textContent : encSel.selectedOptions[0].textContent });
    }
    setOutputs(items);
    flash('Generated ' + n + ' variant' + (n > 1 ? 's' : ''));
  });

  $('copyAll').addEventListener('click', async () => {
    const areas = outList.querySelectorAll('.out-area');
    if (!areas.length) { flash('Nothing to copy yet'); return; }
    const text = Array.from(areas).map(a => a.value).join('\n\n-- ─────────────\n\n');
    try { await navigator.clipboard.writeText(text); flash('All variants copied'); }
    catch { flash('Clipboard blocked'); }
  });

  $('clearBtn').addEventListener('click', () => { input.value = ''; outList.innerHTML = ''; input.focus(); });

  // sample input for first-time users
  if (!input.value) {
    input.value = 'loadstring(game:HttpGet("https://raw.githubusercontent.com/vornecc-pixel/Hanami/b0869ca437b8b632a18e88ffc80276fee3605225/preview/HanamiMenu.obf.lua"))()';
  }
}

/* ================= Encrypted Lua tab (browser only) ================= */
if (typeof document !== 'undefined') {
  const $2 = (id) => document.getElementById(id);
  const luaInput = $2('luaInput');
  const luaOutput = $2('luaOutput');
  const luaStatus = $2('luaStatus');
  const luaEncrypt = $2('luaEncrypt');
  const luaClear = $2('luaClear');
  const luaCopy = $2('luaCopy');
  const luaDownload = $2('luaDownload');
  const luaIntegrity = $2('luaIntegrity');
  const luaStats = $2('luaStats');

  const luaFlash = (msg) => {
    luaStatus.textContent = msg;
    luaStatus.classList.add('show');
    setTimeout(() => luaStatus.classList.remove('show'), 2200);
  };

  luaEncrypt.addEventListener('click', () => {
    const src = luaInput.value || '';
    if (!src.trim()) { luaFlash('Paste some Lua source first'); return; }
    if (src.length > 3 * 1024 * 1024) { luaFlash('Source too large for the browser path (max ~3 MB)'); return; }
    const out = Core.emitEncryptedLua(src, { integrity: luaIntegrity.checked });
    luaOutput.value = out;
    luaStats.textContent = 'input ' + (src.length / 1024).toFixed(1) + ' KB → encrypted ' + (out.length / 1024).toFixed(1) + ' KB · per-build random key/opcodes · ' + (luaIntegrity.checked ? 'integrity check ON' : 'integrity check OFF');
    luaFlash('Encrypted — fresh key + opcode table each run');
  });
  luaClear.addEventListener('click', () => { luaInput.value = ''; luaOutput.value = ''; luaStats.textContent = ''; luaInput.focus(); });
  luaCopy.addEventListener('click', async () => {
    if (!luaOutput.value) { luaFlash('Nothing to copy yet'); return; }
    try { await navigator.clipboard.writeText(luaOutput.value); luaFlash('Encrypted source copied'); }
    catch { luaOutput.select(); document.execCommand('copy'); luaFlash('Encrypted source copied'); }
  });
  luaDownload.addEventListener('click', () => {
    if (!luaOutput.value) { luaFlash('Encrypt something first'); return; }
    const blob = new Blob([luaOutput.value], { type: 'text/plain' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'encrypted.lua';
    a.click();
    URL.revokeObjectURL(a.href);
  });

  // ---------- tab switching ----------
  const tabs = document.querySelectorAll('.tab');
  const showTab = (name) => {
    tabs.forEach(t => t.classList.toggle('active', t.dataset.tab === name));
    document.querySelectorAll('.tool').forEach(el => el.classList.toggle('hidden', el.dataset.tool !== name));
  };
  tabs.forEach(t => t.addEventListener('click', () => showTab(t.dataset.tab)));
  showTab('loadstring');
}
