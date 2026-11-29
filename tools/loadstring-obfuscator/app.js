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

  const MODES = [
    { id: 'decimal', label: 'Decimal escapes', gen: genDecimal },
    { id: 'hex',     label: 'Hex + inline decoder', gen: genHex },
    { id: 'offset',  label: 'Offset cipher (our k-shifted mod 256)', gen: genOffset },
    { id: 'reverse', label: 'Reversed string', gen: genReverse },
    { id: 'chars',   label: 'Char-code list', gen: genCharCodes },
    { id: 'plain',   label: 'Plain split (no encoding)', gen: genPlainSplit },
  ];

  // ---------- assembly ----------
  const NOTES = ['cache prewarm bridge', 'integrity anchor', 'runtime contact check', 'channel warm start', 'prefetch guard'];

  function buildVariant(url, opts) {
    const mode = opts.mode === 'surprise' ? MODES[rndInt(MODES.length)] : MODES.find(m => m.id === opts.mode);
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
    lines.push('  local ' + urlVar + ' = ' + expr);
    lines.push('  loadstring(game:HttpGet(' + urlVar + '))()');
    lines.push('end)()');
    return lines.join('\n');
  }

  return {
    extractUrl, buildVariant, utf8ToBytes, encOff, decOff, hex2,
    MODES, junkIdent, escapeLuaStr, splitTokens,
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
    };
    const n = parseInt(countSel.value, 10) || 1;
    const items = [];
    for (let i = 0; i < n; i++) {
      items.push({ code: Core.buildVariant(url, opts), note: opts.mode === 'surprise' ? 'surprise mix' : encSel.selectedOptions[0].textContent });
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
