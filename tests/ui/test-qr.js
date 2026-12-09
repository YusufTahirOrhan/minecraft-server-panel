// Tests of the QR encoder in app\panel\panel.js (qrMatrix): every symbol it draws is read back here with an independent reader
// (ISO/IEC 18004: function patterns, format and version information, unmasking, block de-interleaving, Reed-Solomon syndromes,
// byte-mode data), for versions 1 to 10, every mask, and the panel addresses and "Add to Minecraft" links it is used for.
// Usage: node test-qr.js <app\panel folder>
'use strict';
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');

const js = fs.readFileSync(path.join(process.argv[2], 'panel.js'), 'utf8').replace(/\r\n/g, '\n');
function extract(name) {
  const start = js.indexOf('  function ' + name + '(');
  assert.ok(start >= 0, name + ' not found in panel.js');
  const end = js.indexOf('\n  }\n', start);
  return js.slice(start, end + 4);
}
const qrMatrix = new Function(extract('qrMatrix') + '\nreturn qrMatrix;')();
const joinLink = new Function(extract('joinLink') + '\nreturn joinLink;')();

let good = 0, bad = 0;
function test(name, f) {
  try { f(); good++; console.log('PASS  ' + name); } catch (e) { bad++; console.log('FAIL  ' + name + ': ' + (e && e.message)); }
}

// ---------------------------------------------------------------- independent reader
// Level M: [error correction codewords per block, [block count, data codewords per block], ...] for versions 1..10 (ISO/IEC 18004 table 9).
const LEVEL_M = [null,
  [10, [1, 16]], [16, [1, 28]], [26, [1, 44]], [18, [2, 32]], [24, [2, 43]],
  [16, [4, 27]], [18, [4, 31]], [22, [2, 38], [2, 39]], [22, [3, 36], [2, 37]], [26, [4, 43], [1, 44]]];
const ALIGN = [null, [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]];
const MASKS = [
  (r, c) => (r + c) % 2 === 0, (r) => r % 2 === 0, (r, c) => c % 3 === 0, (r, c) => (r + c) % 3 === 0,
  (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0, (r, c) => ((r * c) % 2) + ((r * c) % 3) === 0,
  (r, c) => (((r * c) % 2) + ((r * c) % 3)) % 2 === 0, (r, c) => (((r + c) % 2) + ((r * c) % 3)) % 2 === 0];

function bch(value, bits, generator, generatorBits) {
  let r = value << (generatorBits - 1);
  for (let i = bits + generatorBits - 2; i >= generatorBits - 1; i--) if ((r >>> i) & 1) r ^= generator << (i - generatorBits + 1);
  return (value << (generatorBits - 1)) | r;
}

function read(m) {
  const n = m.length;
  assert.ok(m.every((row) => row.length === n && row.every((v) => v === 0 || v === 1)), 'square matrix of 0/1');
  const version = (n - 17) / 4;
  assert.ok(Number.isInteger(version) && version >= 1 && version <= 10, 'size ' + n);
  const isFunction = Array.from({ length: n }, () => new Array(n).fill(false));
  const expect = (r, c, v, what) => {
    isFunction[r][c] = true;
    if (v != null) assert.strictEqual(m[r][c], v, what + ' at ' + r + ',' + c);
  };
  // finder patterns and separators
  for (const [r0, c0] of [[0, 0], [0, n - 7], [n - 7, 0]]) {
    for (let r = -1; r <= 7; r++) for (let c = -1; c <= 7; c++) {
      const rr = r0 + r, cc = c0 + c;
      if (rr < 0 || cc < 0 || rr >= n || cc >= n) continue;
      const ring = Math.max(Math.abs(r - 3), Math.abs(c - 3));
      expect(rr, cc, ring === 4 ? 0 : ring === 2 ? 0 : 1, 'finder');
    }
  }
  // timing patterns
  for (let i = 8; i < n - 8; i++) { expect(6, i, i % 2 === 0 ? 1 : 0, 'timing'); expect(i, 6, i % 2 === 0 ? 1 : 0, 'timing'); }
  // alignment patterns
  const a = ALIGN[version];
  for (const r of a) for (const c of a) {
    if ((r === 6 && c === 6) || (r === 6 && c === a[a.length - 1]) || (r === a[a.length - 1] && c === 6)) continue;
    for (let dr = -2; dr <= 2; dr++) for (let dc = -2; dc <= 2; dc++) expect(r + dr, c + dc, Math.max(Math.abs(dr), Math.abs(dc)) === 1 ? 0 : 1, 'alignment');
  }
  // dark module
  expect(n - 8, 8, 1, 'dark module');
  // format information: both copies, level M (00), a valid BCH(15,5) code
  const f1 = [], f2 = [];
  for (let i = 0; i <= 5; i++) f1.push([i, 8]);
  f1.push([7, 8], [8, 8], [8, 7]);
  for (let i = 9; i < 15; i++) f1.push([8, 14 - i]);
  for (let i = 0; i < 8; i++) f2.push([8, n - 1 - i]);
  for (let i = 8; i < 15; i++) f2.push([n - 15 + i, 8]);
  const word = (cells) => cells.reduce((w, [r, c], i) => { expect(r, c, null, 'format'); return w | (m[r][c] << i); }, 0);
  const format = word(f1);
  assert.strictEqual(word(f2), format, 'the two format copies differ');
  const f = format ^ 0x5412;
  assert.strictEqual(bch(f >>> 10, 5, 0x537, 11), f, 'format BCH');
  assert.strictEqual(f >>> 13, 0, 'error correction level M');
  const mask = (f >>> 10) & 7;
  // version information (versions 7 and up): both blocks, BCH(18,6)
  if (version >= 7) {
    let v1 = 0, v2 = 0;
    for (let i = 0; i < 18; i++) {
      const r = Math.floor(i / 3), c = n - 11 + (i % 3);
      expect(r, c, null, 'version'); expect(c, r, null, 'version');
      v1 |= m[r][c] << i;
      v2 |= m[c][r] << i;
    }
    assert.strictEqual(v1, v2, 'the two version blocks differ');
    assert.strictEqual(v1, bch(version, 6, 0x1f25, 13), 'version information for version ' + version);
  }
  // data modules, read in the zig-zag order and unmasked
  const bits = [];
  for (let right = n - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    const upward = ((right + 1) & 2) === 0;
    for (let k = 0; k < n; k++) {
      const r = upward ? n - 1 - k : k;
      for (let c = right; c > right - 2; c--) if (!isFunction[r][c]) bits.push(m[r][c] ^ (MASKS[mask](r, c) ? 1 : 0));
    }
  }
  const [ec, ...groups] = LEVEL_M[version];
  const sizes = [];
  for (const [count, size] of groups) for (let i = 0; i < count; i++) sizes.push(size);
  const total = sizes.reduce((s, x) => s + x + ec, 0);
  assert.strictEqual(Math.floor(bits.length / 8), total, 'codeword count');
  assert.ok(bits.slice(total * 8).every((b) => b === 0), 'remainder bits are zero');
  const codewords = [];
  for (let i = 0; i < total; i++) codewords.push(bits.slice(i * 8, i * 8 + 8).reduce((x, b) => x * 2 + b, 0));
  // de-interleave: data codewords column by column (short blocks end first), then the correction codewords
  const blocks = sizes.map(() => []);
  let k = 0;
  for (let i = 0; i < Math.max(...sizes); i++) for (let b = 0; b < sizes.length; b++) if (i < sizes[b]) blocks[b].push(codewords[k++]);
  for (let i = 0; i < ec; i++) for (let b = 0; b < sizes.length; b++) blocks[b].push(codewords[k++]);
  // Reed-Solomon: all syndromes S_j = c(2^j), j = 0..ec-1, are zero
  const exp = [], log = [];
  for (let i = 0, x = 1; i < 255; i++, x = (x << 1) ^ (x & 0x80 ? 0x11d : 0)) { exp[i] = x; log[x] = i; }
  const mul = (p, q) => (p && q ? exp[(log[p] + log[q]) % 255] : 0);
  blocks.forEach((block, b) => {
    for (let j = 0; j < ec; j++) {
      let s = 0;
      for (const c of block) s = mul(s, exp[j]) ^ c;
      assert.strictEqual(s, 0, 'syndrome ' + j + ' of block ' + b);
    }
  });
  // byte-mode data
  const data = [].concat(...blocks.map((block, b) => block.slice(0, sizes[b])));
  const dataBits = [];
  for (const x of data) for (let i = 7; i >= 0; i--) dataBits.push((x >>> i) & 1);
  let p = 0;
  const take = (count) => { let v = 0; for (let i = 0; i < count; i++) v = v * 2 + dataBits[p++]; return v; };
  assert.strictEqual(take(4), 4, 'byte mode');
  const length = take(version <= 9 ? 8 : 16);
  const bytes = [];
  for (let i = 0; i < length; i++) bytes.push(take(8));
  const terminator = Math.min(4, dataBits.length - p);
  assert.strictEqual(take(terminator), 0, 'terminator');
  while (p % 8) assert.strictEqual(take(1), 0, 'padding bit');
  for (let pad = 0xec; p < dataBits.length; pad ^= 0xec ^ 0x11) assert.strictEqual(take(8), pad, 'pad codeword');
  return { version, mask, text: new TextDecoder().decode(Uint8Array.from(bytes)) };
}

// ---------------------------------------------------------------- tests
const capacity = [0, 14, 26, 42, 62, 84, 106, 122, 152, 180, 213];   // byte mode, level M

test('the reader accepts what it should and rejects a damaged symbol', () => {
  const m = qrMatrix('http://192.168.1.20:19150');
  assert.strictEqual(read(m).text, 'http://192.168.1.20:19150');
  const broken = m.map((row) => row.slice());
  broken[broken.length - 1][broken.length - 1] ^= 1;
  assert.throws(() => read(broken));
});

test('every version 1-10 at its largest and one byte past the previous one; anything longer: null', () => {
  for (let v = 1; v <= 10; v++) {
    for (const length of [capacity[v - 1] + 1, capacity[v]]) {
      const text = Array.from({ length }, (x, i) => String.fromCharCode(33 + ((i * 7 + v) % 90))).join('');
      const r = read(qrMatrix(text));
      assert.strictEqual(r.version, v, 'version for ' + length + ' bytes');
      assert.strictEqual(r.text, text);
    }
  }
  assert.strictEqual(qrMatrix('x'.repeat(capacity[10] + 1)), null);
});

test('every mask can be forced and is written into the format information', () => {
  for (const text of ['http://10.0.0.5:19150', 'minecraft://?addExternalServer=Ev%20sunucusu|192.168.178.101:19132']) {
    for (let mask = 0; mask < 8; mask++) {
      const r = read(qrMatrix(text, mask));
      assert.strictEqual(r.mask, mask);
      assert.strictEqual(r.text, text);
    }
  }
});

test('with the automatically chosen mask the symbol reads back', () => {
  for (const text of ['http://192.168.1.2:19150', 'minecraft://?addExternalServer=Minecraft|10.0.0.7:19132', 'ÇĞİÖŞÜ çğıöşü']) {
    const r = read(qrMatrix(text));
    assert.strictEqual(r.text, text);
  }
});

test('Add to Minecraft link: URL-encoded name without "|", plain address and port', () => {
  assert.strictEqual(joinLink('Ev sunucusu', '192.168.1.20', 19132), 'minecraft://?addExternalServer=Ev%20sunucusu|192.168.1.20:19132');
  const tricky = joinLink('A|B&c=d#e', '10.0.0.5', 19133);
  assert.strictEqual(tricky, 'minecraft://?addExternalServer=A%20B%26c%3Dd%23e|10.0.0.5:19133');
  assert.strictEqual(tricky.split('|').length, 2);
  assert.strictEqual(joinLink('', '10.0.0.5', 19132), 'minecraft://?addExternalServer=Minecraft|10.0.0.5:19132');
  assert.strictEqual(joinLink('  §aRenkli§r  ', '10.0.0.5', 19132), 'minecraft://?addExternalServer=Renkli|10.0.0.5:19132');
  const long = joinLink('Ş'.repeat(200), '192.168.100.200', 65535);
  assert.ok(long.length <= capacity[10], 'a long name is shortened so the link always fits a QR code: ' + long.length);
  assert.strictEqual(read(qrMatrix(long)).text, long);
  assert.strictEqual(joinLink('x', '', 19132), null);
});

console.log('QR RESULT good=' + good + ' bad=' + bad);
console.log(bad ? 'QR TESTS FAILED' : 'ALL QR TESTS PASSED');
process.exit(bad ? 1 : 0);
