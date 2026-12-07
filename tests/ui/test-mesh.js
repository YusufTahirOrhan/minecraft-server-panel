// Tests of app\panel\world3d-mesh.js (MSW3 reader + mesher) with synthetic areas written here. No network, no pack.
// Usage: node test-mesh.js <app\panel folder>
'use strict';
const assert = require('node:assert');
const path = require('path');
const M = require(path.resolve(process.argv[2], 'world3d-mesh.js'));
let good = 0, bad = 0;
function test(name, f) {
  try { f(); good++; console.log('PASS  ' + name); } catch (e) { bad++; console.log('FAIL  ' + name + ': ' + (e && e.message)); }
}

// ------------------------------------------------------------------ MSW3 writer (test side)
// models: name -> { shape, layer, flags, rot, tex }; chunks: 16 x [{ y, blocks: Array(4096) of names | null (air), water }]
const DEF = {
  air: { shape: 10, layer: 3, flags: 0 },
  stone: { shape: 0, layer: 0, flags: 1 },
  dirt: { shape: 0, layer: 0, flags: 1 },
  glass: { shape: 0, layer: 1, flags: 0 },
  water: { shape: 5, layer: 2, flags: 0 },
  poppy: { shape: 4, layer: 1, flags: 0 },
  stone_slab: { shape: 1, layer: 0, flags: 0 },
  stone_slab_top: { shape: 2, layer: 0, flags: 0 },
  seagrass: { shape: 4, layer: 1, flags: 0 }
};

function writeArea(sx, sz, chunks, opt) {
  opt = opt || {};
  const names = [];
  const id = (n) => { let i = names.indexOf(n); if (i < 0) { names.push(n); i = names.length - 1; } return i; };
  id('air');
  const body = [];
  const u8 = (v) => body.push(v & 255);
  const u16 = (v) => { u8(v); u8(v >> 8); };
  const u32 = (v) => { u16(v & 0xFFFF); u16(v >>> 16); };
  const layer = (arr, bits) => {
    const local = [];
    const idx = arr.map((n) => { const g = id(n || 'air'); let l = local.indexOf(g); if (l < 0) { local.push(g); l = local.length - 1; } return l; });
    if (bits === undefined) bits = local.length === 1 ? 0 : local.length <= 2 ? 1 : local.length <= 4 ? 2 : local.length <= 8 ? 3 : local.length <= 16 ? 4 : 16;
    u8(bits); u16(local.length); for (const g of local) u16(g);
    if (!bits) return;
    const per = Math.floor(32 / bits), words = Math.ceil(4096 / per);
    for (let w = 0; w < words; w++) {
      let word = 0;
      for (let k = 0; k < per; k++) { const i = w * per + k; if (i < 4096) word += idx[i] * (2 ** (k * bits)); }
      u32(word);
    }
  };
  for (let c = 0; c < 16; c++) {
    const subs = chunks[c] || [];
    u8(subs.length);
    for (const s of subs) {
      u8(s.y); u8(s.water ? 1 : 0);
      layer(s.blocks, s.bits);
      if (s.water) layer(s.water);
    }
  }
  const head = [];
  const h8 = (v) => head.push(v & 255), h16 = (v) => { h8(v); h8(v >> 8); }, h32 = (v) => { h16(v & 0xFFFF); h16(v >>> 16); };
  for (const ch of 'MSW3') h8(ch.charCodeAt(0));
  h16(1); h16(0); h32(sx); h32(sz); h16(opt.y1 === undefined ? 320 : opt.y1); h16(opt.depth || 64); h32(opt.generation || 7);
  for (let i = 0; i < 12; i++) h8(0);
  h16(names.length);
  for (const n of names) {
    const d = DEF[n];
    h8(d.shape); h8(d.layer); h8(d.rot || 0); h8(d.flags);
    for (let f = 0; f < 6; f++) h16(0xFFFF);
    h32(0xFF808080);
    const b = Buffer.from(n, 'utf8'); h16(b.length); for (const x of b) h8(x);
  }
  return new Uint8Array(head.concat(body)).buffer;
}

const I = (x, y, z) => (x << 8) | (z << 4) | y;
function sub(y, fill) { const b = new Array(4096).fill(null); if (fill) fill(b); return { y, blocks: b }; }
function one(subs) { const c = []; c[5] = subs; return c; }   // chunk (1, 1) of section (0, 0): away from the borders
function load(areaList) {
  const reg = new M.Registry(), areas = new Map();
  for (const buf of areaList) { const a = M.parseArea(buf, reg); areas.set(a.sx + ',' + a.sz, a); }
  return { reg, areas };
}
function quadsOf(r) {
  const out = [];
  for (const layer of ['opaque', 'cutout', 'translucent']) {
    const i16 = new Int16Array(r[layer].buffer), u16 = new Uint16Array(r[layer].buffer);
    for (let q = 0; q < r[layer].quads; q++) {
      const o = q * 32, vs = [];
      for (let k = 0; k < 4; k++) vs.push([i16[o + k * 8], i16[o + k * 8 + 1], i16[o + k * 8 + 2]]);
      out.push({ layer, face: u16[o + 5] & 255, flags: u16[o + 5] >> 8, v: vs, light: u16[o + 7] >> 8 });
    }
  }
  return out;
}
function mesh(areaList, cut, sx, sz) { const { reg, areas } = load(areaList); return M.meshSection(areas, reg, sx || 0, sz || 0, cut === undefined ? null : cut); }

// A floor of dirt at y 0 under everything keeps the window bottom away from the tested blocks.
function withFloor(fill) { return sub(0, (b) => { for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) b[I(x, 0, z)] = 'dirt'; if (fill) fill(b); }); }
const facesAbove = (q, y16) => q.filter((x) => x.v.every((v) => v[1] > y16) || (x.face === 1 && x.v[0][1] > y16));

test('parse: header, palette, bits 0/1/3/16, values', () => {
  const s1 = sub(2, (b) => { b[I(1, 2, 3)] = 'stone'; });
  const s2 = sub(3, (b) => { b.fill('stone'); });
  const s3 = sub(4, (b) => { b[I(0, 0, 0)] = 'stone'; b[I(1, 0, 0)] = 'glass'; b[I(2, 0, 0)] = 'water'; b[I(15, 15, 15)] = 'poppy'; });
  s3.bits = 3;
  const s4 = sub(5, (b) => { b[I(4, 4, 4)] = 'dirt'; }); s4.bits = 16;
  const reg = new M.Registry();
  const a = M.parseArea(writeArea(-2, 3, one([s4, s3, s2, s1]), { y1: 90, depth: 32, generation: 0xDEADBEEF }), reg);
  assert.strictEqual(a.sx, -2); assert.strictEqual(a.sz, 3); assert.strictEqual(a.y1, 90); assert.strictEqual(a.depth, 32); assert.strictEqual(a.generation, 0xDEADBEEF);
  const name = (v) => (v ? reg.models[v - 1].name : 'air');
  const c = a.chunks[5];
  assert.strictEqual(name(c[3].blocks[I(1, 2, 3)]), 'stone');
  assert.strictEqual(name(c[3].blocks[I(1, 2, 4)]), 'air');
  assert.ok(c[2].blocks.every((v) => name(v) === 'stone'));
  assert.deepStrictEqual([0, 1, 2].map((x) => name(c[1].blocks[I(x, 0, 0)])), ['stone', 'glass', 'water']);
  assert.strictEqual(name(c[1].blocks[I(15, 15, 15)]), 'poppy');
  assert.strictEqual(name(c[0].blocks[I(4, 4, 4)]), 'dirt');
  assert.strictEqual(a.minY, 32); assert.strictEqual(a.maxY, 95);
  M.parseArea(writeArea(0, 0, one([s1])), reg);
  assert.strictEqual(reg.models.filter((m) => m.name === 'stone').length, 1, 'registry shared between areas');
});

test('cube in air: 6 faces', () => {
  const r = mesh([writeArea(0, 0, one([withFloor(), sub(1, (b) => { b[I(8, 8, 8)] = 'stone'; })]))]);
  const q = quadsOf(r).filter((x) => x.v.every((v) => v[1] >= 24 * 16 && v[1] <= 25 * 16));
  assert.strictEqual(q.length, 6);
  assert.deepStrictEqual(q.map((x) => x.face).sort(), [0, 1, 2, 3, 4, 5]);
});

// Area of quads in block faces (greedy quads count as the faces they cover).
const area = (qs) => qs.reduce((n, x) => {
  const d = [0, 1, 2].map((k) => Math.max(...x.v.map((v) => v[k])) - Math.min(...x.v.map((v) => v[k])));
  return n + d.filter((v) => v > 0).reduce((p, v) => p * v, 1) / 256;
}, 0);

test('two adjacent cubes: 10 faces', () => {
  const r = mesh([writeArea(0, 0, one([withFloor(), sub(1, (b) => { b[I(8, 8, 8)] = 'stone'; b[I(9, 8, 8)] = 'stone'; })]))]);
  const q = quadsOf(r).filter((x) => x.v.every((v) => v[1] >= 24 * 16 && v[1] <= 25 * 16));
  assert.strictEqual(area(q), 10);
  assert.ok(q.length < 10, 'coplanar faces joined: ' + q.length + ' quads');
});

test('glass next to stone: the stone face behind the glass stays, glass-glass faces go', () => {
  const r = mesh([writeArea(0, 0, one([withFloor(), sub(1, (b) => { b[I(8, 8, 8)] = 'stone'; b[I(9, 8, 8)] = 'glass'; b[I(10, 8, 8)] = 'glass'; })]))]);
  const q = quadsOf(r).filter((x) => x.v.every((v) => v[1] >= 24 * 16 && v[1] <= 25 * 16));
  assert.strictEqual(area(q.filter((x) => x.layer === 'opaque')), 6);
  assert.strictEqual(area(q.filter((x) => x.layer === 'cutout')), 9);
});

test('16 x 16 floor: one top quad', () => {
  const r = mesh([writeArea(0, 0, one([withFloor()]))]);
  const tops = quadsOf(r).filter((x) => x.face === 0);
  assert.strictEqual(tops.length, 1);
  const xs = tops[0].v.map((v) => v[0]), zs = tops[0].v.map((v) => v[2]);
  assert.strictEqual(Math.max(...xs) - Math.min(...xs), 256); assert.strictEqual(Math.max(...zs) - Math.min(...zs), 256);
  assert.strictEqual(quadsOf(r).filter((x) => x.face === 1).length, 0, 'no bottom faces at the window bottom');
});

function cave() {
  // stone y 0..47 with a hollow 4 x 4 x 4 at y 20..23
  return [0, 1, 2].map((sy) => sub(sy, (b) => {
    for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) for (let y = 0; y < 16; y++) {
      const wy = sy * 16 + y;
      b[I(x, y, z)] = x >= 6 && x < 10 && z >= 6 && z < 10 && wy >= 20 && wy < 24 ? null : 'stone';
    }
  })).reverse();
}
const inCave = (q) => q.v.every((v) => v[0] >= (16 + 6) * 16 && v[0] <= (16 + 10) * 16 && v[2] >= (16 + 6) * 16 && v[2] <= (16 + 10) * 16 && v[1] >= 20 * 16 && v[1] <= 24 * 16);

test('enclosed cave: no faces', () => {
  const r = mesh([writeArea(0, 0, one(cave()))]);
  assert.strictEqual(quadsOf(r).filter(inCave).length, 0);
});

test('a cut through the cave shows its walls and floor', () => {
  const r = mesh([writeArea(0, 0, one(cave()))], 22);
  const q = quadsOf(r).filter(inCave);
  assert.ok(q.length >= 5, 'cave faces: ' + q.length);
  assert.ok(q.some((x) => x.face === 0 && x.v[0][1] === 20 * 16), 'cave floor');
  assert.ok(quadsOf(r).some((x) => x.face === 0 && (x.flags & 8) && x.v[0][1] === 23 * 16), 'cut surface flagged');
});

test('a cut below the window asks for a new fetch', () => {
  const reg = new M.Registry();
  const a = M.parseArea(writeArea(0, 0, one(cave().slice(0, 2)), { y1: 47, depth: 32 }), reg);
  assert.strictEqual(M.windowBottom(a), 16);
  assert.strictEqual(M.cutBelowWindow(a, 30), false);
  assert.strictEqual(M.cutBelowWindow(a, 10), true);
});

test('slabs: bottom slab top at y + 8/16, top slab bottom at y + 8/16', () => {
  const r = mesh([writeArea(0, 0, one([withFloor(), sub(1, (b) => { b[I(3, 4, 3)] = 'stone_slab'; b[I(6, 4, 6)] = 'stone_slab_top'; })]))]);
  const q = quadsOf(r);
  assert.ok(q.some((x) => x.face === 0 && x.v.every((v) => v[1] === 20 * 16 + 8) && x.v[0][0] >= (16 + 3) * 16 && x.v[0][0] <= (16 + 4) * 16));
  assert.ok(q.some((x) => x.face === 1 && x.v.every((v) => v[1] === 20 * 16 + 8) && x.v[0][0] >= (16 + 6) * 16 && x.v[0][0] <= (16 + 7) * 16));
});

test('cross plant: 2 quads', () => {
  const r = mesh([writeArea(0, 0, one([withFloor((b) => { b[I(5, 1, 5)] = 'poppy'; })]))]);
  const q = quadsOf(r).filter((x) => x.face === 6);
  assert.strictEqual(q.length, 2);
  assert.ok(q.every((x) => x.layer === 'cutout'));
});

test('water in a basin: top faces only', () => {
  const r = mesh([writeArea(0, 0, one([sub(0, (b) => {
    for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) for (let y = 0; y < 6; y++) b[I(x, y, z)] = 'stone';
    for (let x = 4; x < 12; x++) for (let z = 4; z < 12; z++) for (let y = 3; y < 6; y++) b[I(x, y, z)] = 'water';
  })]))]);
  const w = quadsOf(r).filter((x) => x.layer === 'translucent');
  assert.strictEqual(w.length, 64);
  assert.ok(w.every((x) => x.face === 0 && x.v[0][1] === 5 * 16 + 14));
});

test('waterlogged seagrass: cross + water', () => {
  const s = withFloor((b) => { b[I(5, 1, 5)] = 'seagrass'; });
  s.water = new Array(4096).fill(null); s.water[I(5, 1, 5)] = 'water';
  const q = quadsOf(mesh([writeArea(0, 0, one([s]))]));
  assert.strictEqual(q.filter((x) => x.face === 6).length, 2);
  assert.ok(q.filter((x) => x.layer === 'translucent').length >= 5);
});

test('neighbour section culls the border faces', () => {
  const left = [], right = [];
  left[3] = [withFloor()];   // chunk (3, 0) of section (0, 0)
  right[0] = [withFloor()];  // chunk (4, 0) = chunk (0, 0) of section (1, 0)
  const alone = quadsOf(mesh([writeArea(0, 0, left)])).filter((x) => x.face === 4);
  const joined = quadsOf(mesh([writeArea(0, 0, left), writeArea(1, 0, right)])).filter((x) => x.face === 4);
  assert.strictEqual(alone.length, 1, 'east wall without the neighbour');
  assert.strictEqual(joined.length, 0, 'no east wall next to a loaded neighbour');
});

test('ambient occlusion darkens a corner', () => {
  const r = mesh([writeArea(0, 0, one([withFloor((b) => { b[I(8, 1, 8)] = 'stone'; })]))]);
  const floorTops = quadsOf(r).filter((x) => x.face === 0 && x.v[0][1] === 16);
  assert.ok(floorTops.some((x) => x.light < 255), 'some floor vertex next to the block is darker');
});

test('a cave open to the window bottom gets a dark floor cap, never the sky', () => {
  // window y 16..47 (two subchunks); a shaft x 6..9, z 6..9 from y 30 down to the window bottom, open by the cut at 30
  const subs = [1, 2].map((sy) => sub(sy, (b) => {
    for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) for (let y = 0; y < 16; y++) {
      const wy = sy * 16 + y;
      b[I(x, y, z)] = x >= 6 && x < 10 && z >= 6 && z < 10 && wy <= 30 ? null : 'stone';
    }
  })).reverse();
  const q = quadsOf(mesh([writeArea(0, 0, one(subs), { y1: 47, depth: 32 })], 30));
  const caps = q.filter((x) => x.flags & M.FLOOR_FLAG);
  assert.strictEqual(area(caps.filter((x) => x.face === 0)), 16, 'cap under the shaft: 4 x 4');
  assert.ok(caps.every((x) => x.face === 0 && x.v[0][1] === 16 * 16), 'cap at the window bottom, facing up');
  assert.ok(caps.every((x) => x.layer === 'opaque'), 'caps are opaque');
  // without the shaft reaching down, no cap
  const closed = quadsOf(mesh([writeArea(0, 0, one(cave()))], 22)).filter((x) => x.flags & M.FLOOR_FLAG);
  assert.strictEqual(closed.length, 0);
});

test('a lower window bottom next to a higher one: side cap on the rock below the higher window', () => {
  const chunks = [];
  chunks[5] = [sub(0, (b) => { for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) for (let y = 0; y < 16; y++) b[I(x, y, z)] = x === 15 && y >= 4 ? null : 'stone'; })];
  chunks[6] = [sub(1, (b) => { for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) b[I(x, 0, z)] = 'stone'; })];   // window 16..31
  const caps = quadsOf(mesh([writeArea(0, 0, chunks)], 25)).filter((x) => x.flags & M.FLOOR_FLAG);
  assert.ok(caps.some((x) => x.face === 5 && x.v.every((v) => v[0] === 32 * 16)), 'west-facing cap on the neighbour chunk rock');
});

test('the window follows the cut (needsNewWindow)', () => {
  const reg = new M.Registry();
  // window y 16..47, fetched from the surface (y1 320)
  const a = M.parseArea(writeArea(0, 0, one(cave().slice(0, 2)), { y1: 320, depth: 32 }), reg);
  assert.strictEqual(M.needsNewWindow(a, null, 320), false, 'surface view, surface window');
  assert.strictEqual(M.needsNewWindow(a, 40, 320), true, 'cut 40: less than CUT_BELOW blocks below it');
  assert.strictEqual(M.needsNewWindow(a, 16 + M.CUT_BELOW + 1, 320), false, 'enough below the cut');
  assert.strictEqual(M.needsNewWindow(a, 40, 40), false, 'never twice for the same y1');
  assert.strictEqual(M.needsNewWindow(a, null, 40), true, 'back to the surface');
  assert.strictEqual(M.needsNewWindow(a, 100, 40), true, 'cut above the loaded window');
  assert.strictEqual(M.needsNewWindow(a, 45, 40), false, 'cut inside the loaded top subchunk');
  const deep = M.parseArea(writeArea(0, 0, one([sub(-4, (b) => { b[I(0, 0, 0)] = 'stone'; })]), { y1: 320, depth: 32 }), reg);
  assert.strictEqual(M.needsNewWindow(deep, -50, 320), false, 'the window already reaches the bottom of the world');
  const none = M.parseArea(writeArea(0, 0, []), reg);
  assert.strictEqual(M.needsNewWindow(none, 10, 320), false, 'nothing generated here');
});

// A whole section (all 16 chunks): stone up to y 63, dirt 64..70 (the surface at 70), a cave of air at x 20..27,
// z 30..33, y 46..53 of every chunk row it crosses. The server's window for y1: per chunk from the highest subchunk at or
// below y1 that is not only air, down depth blocks (World3D.cs AreaFormat.Encode).
const SURFACE = 70;
const inHole = (wx, wy, wz) => wx >= 20 && wx < 28 && wz >= 30 && wz < 34 && wy >= 46 && wy <= 53;
function serverArea(y1, depth) {
  const chunks = [];
  for (let c = 0; c < 16; c++) {
    const cx = c % 4, cz = Math.floor(c / 4), subs = [];
    for (let sy = Math.min(4, Math.floor(y1 / 16)); sy >= 0 && sy > Math.min(4, Math.floor(y1 / 16)) - (depth || 64) / 16; sy--) {
      subs.push(sub(sy, (b) => {
        for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) for (let y = 0; y < 16; y++) {
          const wx = cx * 16 + x, wz = cz * 16 + z, wy = sy * 16 + y;
          b[I(x, y, z)] = wy > SURFACE || inHole(wx, wy, wz) ? null : wy >= 64 ? 'dirt' : 'stone';
        }
      }));
    }
    chunks[c] = subs;
  }
  return writeArea(0, 0, chunks, { y1, depth: depth || 64 });
}
const holeColumns = 8 * 4;
const area2 = (qs) => qs.reduce((n, x) => {
  const xs = x.v.map((v) => v[0]), zs = x.v.map((v) => v[2]);
  return n + (Math.max(...xs) - Math.min(...xs)) * (Math.max(...zs) - Math.min(...zs)) / 256;
}, 0);

test('cut at 50 under a surface at 70: nothing above 50, the whole layer at 50 as top faces', () => {
  for (const y1 of [320, 50]) {   // the window from the surface, and the window the view fetches for the cut
    const q = quadsOf(mesh([serverArea(y1)], 50));
    assert.ok(q.length > 0, 'faces (y1 ' + y1 + ')');
    const above = q.filter((x) => x.v.some((v) => v[1] > 51 * 16));
    assert.strictEqual(above.length, 0, 'faces above the cut (y1 ' + y1 + '): ' + above.length);
    const tops = q.filter((x) => x.face === 0 && x.v.every((v) => v[1] === 51 * 16) && !(x.flags & M.FLOOR_FLAG));
    assert.strictEqual(area2(tops), 64 * 64 - holeColumns, 'top faces at y 50 cover every solid column (y1 ' + y1 + ')');
    assert.ok(tops.every((x) => x.flags & 8), 'flagged as the cut surface');
    assert.ok(q.some((x) => x.face === 0 && x.v.every((v) => v[1] === 46 * 16)), 'the cave below the cut shows its floor');
  }
});

test('no cut: the surface at 70 is drawn (control for the cut test)', () => {
  const q = quadsOf(mesh([serverArea(320)], null));
  const tops = q.filter((x) => x.face === 0 && x.v.every((v) => v[1] === (SURFACE + 1) * 16));
  assert.strictEqual(area2(tops), 64 * 64);
});

test('slider to the far right and back: the window converges, at most one fetch per step, y1 in range', () => {
  const reg = new M.Registry();
  const fetchArea = (y1) => { assert.ok(y1 >= -64 && y1 <= 320, 'y1 ' + y1); const a = M.parseArea(serverArea(y1), reg); a.requestedY1 = y1; return a; };
  let a = fetchArea(320), total = 0;
  const step = (cut) => {
    let n = 0;
    for (let y1; (y1 = M.refetchY1(a, cut, a.requestedY1)) !== null;) {
      a = fetchArea(y1);
      if (++n > 2) throw new Error('refetch loop at cut ' + cut);
    }
    total += n;
    return n;
  };
  assert.strictEqual(step(40), 1, 'down to 40 (less than CUT_BELOW above the window bottom): the cut window');
  const up = [];
  for (let c = 41; c < 320; c += 7) up.push(step(c));
  up.push(step(319), step(null), step(null));
  assert.ok(up.reduce((x, y) => x + y, 0) <= 1, 'dragging up to the surface fetches once (from the top of the world): ' + up.join(''));
  assert.strictEqual(a.requestedY1, 320);
  assert.strictEqual(step(319), 0, 'one below the right end: the surface window fits');
  assert.strictEqual(step(null), 0);
  assert.ok(total <= 2, 'fetches ' + total);
  assert.strictEqual(M.refetchY1(a, -64, 320), -64, 'the left end');
});

test('benchmark: 256 chunks (16 sections), depth 64', () => {
  const bufs = [];
  let seed = 1;
  const rnd = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; };
  for (let sx = 0; sx < 4; sx++) for (let sz = 0; sz < 4; sz++) {
    const chunks = [];
    for (let c = 0; c < 16; c++) {
      const h = 40 + Math.floor(rnd() * 20);
      chunks[c] = [3, 2, 1, 0].map((sy) => sub(sy, (b) => {
        for (let x = 0; x < 16; x++) for (let z = 0; z < 16; z++) {
          const top = h + Math.round(4 * Math.sin((x + c) / 3) + 3 * Math.cos(z / 4));
          for (let y = 0; y < 16; y++) {
            const wy = sy * 16 + y;
            if (wy > top) b[I(x, y, z)] = wy < 44 ? 'water' : null;
            else if (wy > top - 3) b[I(x, y, z)] = 'dirt';
            else b[I(x, y, z)] = rnd() < 0.02 ? null : 'stone';
          }
        }
      }));
    }
    bufs.push(writeArea(sx, sz, chunks));
  }
  const { reg, areas } = load(bufs);
  const t0 = Date.now();
  let faces = 0;
  for (let sx = 0; sx < 4; sx++) for (let sz = 0; sz < 4; sz++) faces += M.meshSection(areas, reg, sx, sz, null).faces;
  const ms = Date.now() - t0;
  console.log('BENCH 256 chunks: ' + ms + ' ms, ' + faces + ' faces');
  assert.ok(faces > 1000 && faces < 300000, 'faces ' + faces);
  assert.ok(ms < 15000, 'ms ' + ms);
});

console.log('MESH RESULT good=' + good + ' bad=' + bad);
if (!bad) console.log('ALL MESH TESTS PASSED');
process.exit(bad ? 1 : 0);
