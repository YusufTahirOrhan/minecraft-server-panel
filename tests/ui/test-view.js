// Tests of the pure view logic of app\panel\world3d.js (seamless 2D / 3D map): zoom threshold and tilt, camera and
// picking, which sections load for a view, the memory budget, and the 2D ground left around loaded sections.
// Usage: node test-view.js <app\panel folder>
'use strict';
const assert = require('node:assert');
const path = require('path');
const V = require(path.resolve(process.argv[2], 'world3d.js'));
const M = require(path.resolve(process.argv[2], 'world3d-mesh.js'));
let good = 0, bad = 0;
function test(name, f) {
  try { f(); good++; console.log('PASS  ' + name); } catch (e) { bad++; console.log('FAIL  ' + name + ': ' + (e && e.message)); }
}
const near = (a, b, eps, m) => assert.ok(Math.abs(a - b) <= (eps || 1e-6), (m || '') + ' ' + a + ' != ' + b);
const D = V.DESKTOP, P = V.PHONE;
const view = (o) => Object.assign({ cx: 0, cz: 0, ty: 64, scale: 1, yaw: 0, tilt: 0 }, o);

test('zoom threshold: 3D only from the threshold on, the same on phones', () => {
  assert.strictEqual(V.is3d(D.threshold - 0.01, D), false);
  assert.strictEqual(V.is3d(D.threshold, D), true);
  assert.strictEqual(V.is3d(1 / 16, D), false);
  assert.strictEqual(P.threshold, D.threshold);
  assert.ok(D.maxScale > D.threshold * 2, '"3D here" zoom (2 x threshold) is reachable');
  assert.strictEqual(V.clampScale(1000, D), D.maxScale);
  assert.strictEqual(V.clampScale(0, D), D.minScale);
});

test('phone budget is stricter than the computer budget', () => {
  for (const k of ['sections', 'faces', 'depth', 'tiles', 'inflight', 'dpr']) assert.ok(P[k] <= D[k], k);
  assert.ok(P.sections < D.sections && P.faces < D.faces);
});

test('tilt: straight down when zoomed out, tilting more while zooming in', () => {
  near(V.autoPitch(1 / 16, 3), Math.PI / 2, 1e-9, 'far');
  near(V.autoPitch(1.5, 3), Math.PI / 2, 1e-9, 'threshold / 2');
  let last = Math.PI / 2;
  for (const s of [2, 3, 4, 6, 8, 12, 24]) {
    const p = V.autoPitch(s, 3);
    assert.ok(p <= last + 1e-12, 'monotonic at ' + s);
    last = p;
  }
  near(V.autoPitch(12, 3), 60 * Math.PI / 180, 1e-9, 'fully tilted at 4 x threshold');
  near(V.autoPitch(24, 3), 60 * Math.PI / 180, 1e-9, 'no more past it');
});

test('camera: top-down view keeps 2D map scale and north up', () => {
  const c = V.camera(view({ scale: 1 / 4 }), 800, 400, D);
  // a point 100 blocks east of the centre is 25 px right of the middle; north (-z) is up
  const e = V.project(c, 100, 0, 0), n = V.project(c, 0, 0, -100);
  near(e[0], 425, 0.5, 'east x'); near(e[1], 200, 0.5, 'east y');
  near(n[0], 400, 0.5, 'north x'); near(n[1], 175, 0.5, 'north y');
});

test('camera: screenToGround inverts project', () => {
  for (const v of [view({ scale: 0.5 }), view({ scale: 6, yaw: 0.7 }), view({ scale: 16, yaw: -2, tilt: 0.3 })]) {
    const c = V.camera(v, 640, 480, D);
    for (const [x, z] of [[0, 0], [10, -7], [-30, 12]]) {
      const p = V.project(c, x, 0, z);
      const g = V.screenToGround(c, p[0], p[1], 0);
      near(g[0], x, 1e-3, 'x'); near(g[1], z, 1e-3, 'z');
    }
    const mid = V.screenToGround(c, 320, 240, 0);
    near(mid[0], 0, 1e-6, 'centre x'); near(mid[1], 0, 1e-6, 'centre z');
  }
});

test('sections for a view: only visible ones, nearest first, capped by the budget', () => {
  const v = view({ cx: 1000, cz: -500, scale: 4 });
  const c = V.camera(v, 800, 400, D);
  const w = V.wantedSections(v, c, D);
  assert.ok(w.length > 0 && w.length <= D.sections);
  const d = (s) => Math.hypot(s[0] * 64 + 32 - v.cx, s[1] * 64 + 32 - v.cz);
  for (let i = 1; i < w.length; i++) assert.ok(d(w[i - 1]) <= d(w[i]) + 1e-9, 'sorted by distance');
  assert.deepStrictEqual(w[0], [Math.floor(1000 / 64), Math.floor(-500 / 64)], 'the centre section first');
  // the view is about 200 x 100 blocks: nothing far outside it
  for (const s of w) assert.ok(Math.abs(s[0] * 64 + 32 - v.cx) < 200 && Math.abs(s[1] * 64 + 32 - v.cz) < 150, 'visible: ' + s);
  const tight = V.wantedSections(v, c, Object.assign({}, D, { sections: 3 }));
  assert.deepStrictEqual(tight, w.slice(0, 3), 'budget keeps the nearest');
});

test('sections for a tilted, rotated view stay bounded', () => {
  const v = view({ scale: 3, tilt: 50 * Math.PI / 180, yaw: 1 });
  const w = V.wantedSections(v, V.camera(v, 1920, 1080, D), D);
  assert.ok(w.length <= D.sections);
  for (const s of w) assert.ok(Math.abs(s[0]) <= 25 && Math.abs(s[1]) <= 25, 'within the reach square');
});

test('memory budget: least recently used dropped first, wanted ones never', () => {
  const list = [];
  for (let i = 0; i < 10; i++) list.push({ key: 'k' + i, faces: 1000, used: i });
  const L = { sections: 6, faces: 1e9 };
  assert.deepStrictEqual(V.evictList(list, new Set(['k0', 'k1']), L), ['k2', 'k3', 'k4', 'k5']);
  assert.deepStrictEqual(V.evictList(list, new Set(), { sections: 20, faces: 7500 }), ['k0', 'k1', 'k2']);
  assert.deepStrictEqual(V.evictList(list, new Set(list.map((x) => x.key)), { sections: 2, faces: 0 }), [], 'all wanted: nothing dropped');
  assert.deepStrictEqual(V.evictList(list, new Set(), { sections: 10, faces: 10000 }), [], 'within budget');
});

test('2D ground around loaded sections: no overlap, full cover', () => {
  const hidden = new Map([[0, [0, 2]], [3, [5]], [9, [1]]]);   // sz -> [sx]
  const rects = V.groundRects(0, 0, 512, 512, hidden);
  let area = 0;
  for (const [x0, z0, x1, z1] of rects) { assert.ok(x1 > x0 && z1 > z0); area += (x1 - x0) * (z1 - z0); }
  assert.strictEqual(area, 512 * 512 - 3 * 64 * 64, 'tile minus the 3 loaded sections inside it (sz 9 is outside)');
  const inside = (x, z) => rects.filter(([a, b, c, d]) => x >= a && x < c && z >= b && z < d).length;
  for (let x = 0; x < 512; x += 16) for (let z = 0; z < 512; z += 16) {
    const sx = Math.floor(x / 64), sz = Math.floor(z / 64);
    const h = (hidden.get(sz) || []).includes(sx);
    assert.strictEqual(inside(x + 1, z + 1), h ? 0 : 1, 'cell ' + x + ',' + z);
  }
  assert.ok(rects.length <= 8, 'merged: ' + rects.length);
  assert.deepStrictEqual(V.groundRects(-512, -512, 0, 0, hidden), [[-512, -512, 0, 0]], 'tile without loaded sections: one quad');
  assert.deepStrictEqual(V.groundRects(0, 0, 512, 512, new Map()), [[0, 0, 512, 512]]);
});

test('2D ground of a coarse tile stays small', () => {
  const hidden = new Map();
  for (let sz = 0; sz < 6; sz++) hidden.set(sz, [0, 1, 2, 3, 4, 5]);
  const rects = V.groundRects(0, 0, 8192, 8192, hidden);   // level 4 tile
  assert.ok(rects.length <= 6 + 1, 'quads: ' + rects.length);
});

test('tile level follows the zoom like the canvas map', () => {
  assert.strictEqual(V.tileLevel(8), 0);
  assert.strictEqual(V.tileLevel(1), 0);
  assert.strictEqual(V.tileLevel(0.5), 1);
  assert.strictEqual(V.tileLevel(1 / 16), 4);
  assert.strictEqual(V.tileLevel(1 / 64), 4);
});

test('chunk tops: highest non-air block per chunk', () => {
  // one chunk with a block at y 37 (subchunk 2, local 5), others empty
  const reg = new M.Registry();
  const area = { chunks: [] };
  for (let c = 0; c < 16; c++) area.chunks.push([]);
  const b = new Uint16Array(4096); b[(3 << 8) | (4 << 4) | 5] = 1;
  const low = new Uint16Array(4096); low[0] = 1;
  area.chunks[6] = [{ y: 2, blocks: b }, { y: 1, blocks: low }];
  const tops = M.chunkTops(area);
  assert.strictEqual(tops[6], 37);
  assert.strictEqual(tops[0], null);
  assert.ok(reg);
});

test('cut slider: the right end is the surface, values stay in the world range', () => {
  assert.strictEqual(V.cutOf(320), null);
  assert.strictEqual(V.cutOf('320'), null);
  assert.strictEqual(V.cutOf(400), null);
  assert.strictEqual(V.cutOf(NaN), null);
  assert.strictEqual(V.cutOf(319), 319);
  assert.strictEqual(V.cutOf(50), 50);
  assert.strictEqual(V.cutOf(-64), -64);
  assert.strictEqual(V.cutOf(-100), -64);
});

test('under a cut the 2D surface map is never drawn and 3D loads at any zoom', () => {
  assert.strictEqual(V.showsGround(null), true);
  assert.strictEqual(V.showsGround(50), false);
  assert.strictEqual(V.showsGround(319), false);
  assert.strictEqual(V.loads3d(1 / 16, D, 50), true);
  assert.strictEqual(V.loads3d(1 / 16, D, null), false);
  assert.strictEqual(V.loads3d(D.threshold, D, null), true);
});

test('the Nether and the End (flat): only the 2D map, at any zoom and cut', () => {
  for (const scale of [1 / 16, D.threshold, D.maxScale]) {
    assert.strictEqual(V.loads3d(scale, D, null, true), false);
    assert.strictEqual(V.loads3d(scale, D, 50, true), false);
  }
  assert.strictEqual(V.showsGround(50, true), true);
  assert.strictEqual(V.showsGround(null, true), true);
  assert.strictEqual(V.loads3d(D.threshold, D, null, false), true);
  assert.strictEqual(V.showsGround(50, false), false);
});

const run = (s, seconds, fps) => { const dt = 1 / (fps || 60); let moving = true, t = 0, frames = 0; for (; t < seconds && moving; t += dt) { moving = V.yawStep(s, dt); frames++; } return { moving, frames }; };

test('rotation: a tap eases to a quarter turn without overshoot, then stops', () => {
  const s = { yaw: 0, goal: Math.PI / 2, dir: 0, vel: 0 };
  let last = 0;
  const steps = [];
  for (let i = 0; i < 6; i++) { V.yawStep(s, 1 / 60); assert.ok(s.yaw >= last && s.yaw <= Math.PI / 2 + 1e-9, 'monotonic, no overshoot'); steps.push(s.yaw - last); last = s.yaw; }
  assert.ok(steps[0] < Math.PI / 4, 'not a snap: first frame ' + steps[0]);
  const r = run(s, 2);
  assert.strictEqual(r.moving, false, 'stops (render on demand)');
  near(s.yaw, Math.PI / 2, 1e-9);
  assert.strictEqual(s.goal, null);
});

test('rotation: holding turns continuously at about 90 degrees per second, eased in and out', () => {
  const s = { yaw: 0, goal: null, dir: -1, vel: 0 };
  V.yawStep(s, 1 / 60);
  assert.ok(Math.abs(s.vel) < V.SPIN / 2, 'eased start');
  for (let i = 0; i < 119; i++) assert.strictEqual(V.yawStep(s, 1 / 60), true, 'moving while held');
  near(s.vel, -V.SPIN, V.SPIN * 0.01, 'full speed');
  near(s.yaw, -V.SPIN * 2, V.SPIN * 0.25, 'two seconds held');
  const before = s.yaw;
  s.dir = 0;
  V.yawStep(s, 1 / 60);
  assert.ok(Math.abs(s.vel) > 0, 'eased stop, not instant');
  const r = run(s, 3);
  assert.strictEqual(r.moving, false, 'comes to rest');
  assert.ok(s.yaw < before && before - s.yaw < V.SPIN * 0.5, 'coasts a little: ' + (before - s.yaw));
  const big = { yaw: 0, goal: null, dir: 1, vel: 0 };
  V.yawStep(big, 5);
  assert.ok(big.yaw <= V.SPIN * 0.1 + 1e-9, 'a long pause between frames does not jump');
  const slow = { yaw: 0, goal: Math.PI / 2, dir: 0, vel: 0 };
  V.yawStep(slow, 0.1);
  assert.ok(slow.yaw < Math.PI / 2 * 0.8, 'a tap still eases at 10 frames per second: ' + slow.yaw);
});

console.log('VIEW RESULT good=' + good + ' bad=' + bad);
if (!bad) console.log('ALL VIEW TESTS PASSED');
process.exit(bad ? 1 : 0);
