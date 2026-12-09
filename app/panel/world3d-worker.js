// 3D world view worker: fetches areas (GET /api/world3d/area, same origin, the panel's session cookie), keeps them parsed and
// meshes sections (world3d-mesh.js). Buffers go back to the page as transferables. No DOM, no eval, no other origin.
'use strict';
importScripts('/world3d-mesh.js');
const M = self.World3DMesh;
let reg = new M.Registry();
let areas = new Map();
let epoch = 0;   // a reset makes answers of older fetches void

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function load(msg) {
  const my = epoch;
  const q = 'd=0&sx=' + msg.sx + '&sz=' + msg.sz + '&y1=' + msg.y1 + '&depth=' + msg.depth + '&g=' + msg.g + '&a=' + (msg.a || '') + (msg.k ? '&k=' + encodeURIComponent(msg.k) : '');
  let status = 0;
  for (let attempt = 0; attempt < 5; attempt++) {
    let r;
    try {
      r = await fetch('/api/world3d/area?' + q, { credentials: 'same-origin', cache: 'default' });
    } catch (e) {
      status = 0;
      await wait(1000);
      continue;
    }
    status = r.status;
    if (r.status === 429 || r.status === 503) {
      const after = Math.min(10, Math.max(1, parseInt(r.headers.get('Retry-After') || '2', 10) || 2));
      await wait(after * 1000);
      continue;
    }
    if (!r.ok) break;
    const buf = await r.arrayBuffer();
    if (my !== epoch) return;
    try {
      const a = M.parseArea(buf, reg);
      a.requestedY1 = msg.y1;
      areas.set(msg.sx + ',' + msg.sz, a);
      self.postMessage({ op: 'loaded', sx: msg.sx, sz: msg.sz, ok: true, bytes: buf.byteLength, minY: a.minY, maxY: a.maxY, tops: M.chunkTops(a), flags: a.flags, blocks: reg.models.length });
    } catch (e) {
      self.postMessage({ op: 'loaded', sx: msg.sx, sz: msg.sz, ok: false, status: -1, error: String(e && e.message || e) });
    }
    return;
  }
  if (my === epoch) self.postMessage({ op: 'loaded', sx: msg.sx, sz: msg.sz, ok: false, status });
}

function mesh(msg) {
  const a = areas.get(msg.sx + ',' + msg.sz);
  if (!a) { self.postMessage({ op: 'mesh', sx: msg.sx, sz: msg.sz, seq: msg.seq, missing: true }); return; }
  const cut = msg.cut === null || msg.cut === undefined ? null : msg.cut;
  // The window does not fit the cut (too shallow below it, or ending under it): it is meshed anyway (nothing above the cut
  // is ever drawn; missing rock shows as the dark floor) and the page fetches it again with refetch (the y1 to use).
  const y1 = M.refetchY1(a, cut, a.requestedY1);
  const r = M.meshSection(areas, reg, msg.sx, msg.sz, cut);
  self.postMessage({ op: 'mesh', sx: msg.sx, sz: msg.sz, seq: msg.seq, refetch: y1, opaque: r.opaque, cutout: r.cutout, translucent: r.translucent, faces: r.faces, ms: r.ms },
    [r.opaque.buffer, r.cutout.buffer, r.translucent.buffer]);
}

self.onmessage = (e) => {
  const msg = e.data || {};
  if (msg.op === 'reset') { epoch++; reg = new M.Registry(); areas = new Map(); return; }
  if (msg.op === 'load') { load(msg); return; }
  if (msg.op === 'mesh') { mesh(msg); return; }
  if (msg.op === 'drop') { areas.delete(msg.sx + ',' + msg.sz); }
};
