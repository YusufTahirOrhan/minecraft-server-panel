// 3D world view: MSW3 area reader and mesher. Pure functions (no DOM, no network): used by world3d-worker.js (importScripts)
// and by the tests in node (module.exports). Block models come from the server (World3D.cs BlockResolver); this file only knows
// the generic shapes.
//
// Vertex (16 bytes): int16 x, y, z (1/16 block; x, z relative to the section's corner, y absolute), int16 unused,
// uint16 atlas slot (0xFFFF: flat colour), uint8 face (0 up, 1 down, 2 north, 3 south, 4 east, 5 west, 6 cross),
// uint8 flags (bits 0..1 corner for cross quads, bit 2 rotate the texture 90 degrees, bit 3 cut surface,
// bit 4 floor cap at the bottom of the loaded window),
// uint8 r, g, b, light (face shade x ambient occlusion). Four vertices per quad (0 1 2, 0 2 3).
'use strict';
(function (root) {
  const SHAPE = { CUBE: 0, SLAB_BOTTOM: 1, SLAB_TOP: 2, STAIRS: 3, CROSS: 4, LIQUID: 5, THIN: 6, POST: 7, TORCH: 8, BOX: 9, INVISIBLE: 10 };
  const LAYER = { OPAQUE: 0, CUTOUT: 1, TRANSLUCENT: 2, INVISIBLE: 3 };
  const FLAG = { OCCLUDES: 1, UPSIDE_DOWN: 2, EMISSIVE: 4 };
  const NO_TEX = 0xFFFF;
  const SOLID = 0xFFFF;              // volume cell below the loaded window: unknown, treated as solid rock, never drawn
  const SECTION = 64, SIDE = 66;     // a section is 64 x 64 blocks; the volume adds a 1-block border from the neighbours
  const SHADE = [1.0, 0.5, 0.8, 0.8, 0.65, 0.65, 0.9];
  const AO = [0.55, 0.7, 0.85, 1.0];
  const FLOOR = 0x26262b, FLOOR_FLAG = 16;   // dark cap at the bottom of the loaded window (vertex flags bit 4)

  // Face corners in a unit cube, counter-clockwise from outside.
  const CORNERS = [
    [[0, 1, 0], [0, 1, 1], [1, 1, 1], [1, 1, 0]],
    [[0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1]],
    [[1, 0, 0], [0, 0, 0], [0, 1, 0], [1, 1, 0]],
    [[0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1]],
    [[1, 0, 1], [1, 0, 0], [1, 1, 0], [1, 1, 1]],
    [[0, 0, 0], [0, 0, 1], [0, 1, 1], [0, 1, 0]]
  ];
  const NORMAL = [[0, 1, 0], [0, -1, 0], [0, 0, -1], [0, 0, 1], [1, 0, 0], [-1, 0, 0]];

  // ------------------------------------------------------------------ area reader
  // Global block registry shared by every area of a view: palette entry (name + states) -> id; models by id.
  function Registry() { this.ids = new Map(); this.models = []; }
  Registry.prototype.add = function (m) {
    const k = m.name;
    let id = this.ids.get(k);
    if (id === undefined) {
      id = this.models.length;
      if (id >= 0xFFFE) throw new Error('too many blocks');
      const br = m.name.indexOf('[');
      m.group = br < 0 ? m.name : m.name.slice(0, br);
      this.models.push(m);
      this.ids.set(k, id);
    }
    return id;
  };

  function wordCount(bits) { if (!bits) return 0; const per = Math.floor(32 / bits); return Math.ceil(4096 / per); }

  // MSW3 body -> { sx, sz, y1, depth, flags, generation, atlas, chunks[16]: [{ y, blocks: Uint16Array(4096), water }] } with
  // block values = registry id + 1 (0 = air or another invisible block).
  function parseArea(buf, reg) {
    const dv = new DataView(buf instanceof ArrayBuffer ? buf : buf.buffer, buf.byteOffset || 0, buf.byteLength);
    let p = 0;
    const u8 = () => dv.getUint8(p++);
    const u16 = () => { const v = dv.getUint16(p, true); p += 2; return v; };
    const magic = String.fromCharCode(u8(), u8(), u8(), u8());
    if (magic !== 'MSW3') throw new Error('not an MSW3 area');
    const a = { version: u16(), flags: u16() };
    if (a.version !== 1) throw new Error('MSW3 version ' + a.version);
    a.sx = dv.getInt32(p, true); a.sz = dv.getInt32(p + 4, true); p += 8;
    a.y1 = dv.getInt16(p, true); p += 2;
    a.depth = u16();
    a.generation = dv.getUint32(p, true); p += 4;
    let key = '';
    for (let i = 0; i < 12; i++) { const c = u8(); if (c) key += String.fromCharCode(c); }
    a.atlas = key || null;
    const n = u16();
    const map = new Uint16Array(n);
    const dec = new TextDecoder();
    for (let i = 0; i < n; i++) {
      const m = { shape: u8(), layer: u8(), rot: u8(), flags: u8(), tex: [] };
      for (let f = 0; f < 6; f++) m.tex.push(u16());
      m.colour = dv.getUint32(p, true); p += 4;
      const len = u16();
      m.name = dec.decode(new Uint8Array(dv.buffer, dv.byteOffset + p, len)); p += len;
      map[i] = m.shape === SHAPE.INVISIBLE ? 0 : reg.add(m) + 1;   // air and other invisible blocks are 0
    }
    const layer = () => {
      const bits = u8(), ln = u16();
      const ids = new Uint16Array(ln);
      for (let i = 0; i < ln; i++) { const g = u16(); ids[i] = g < n ? map[g] : 0; }
      const out = new Uint16Array(4096);
      if (bits === 0) { out.fill(ln ? ids[0] : 0); return out; }
      const per = Math.floor(32 / bits), words = wordCount(bits), mask = (2 ** bits) - 1;
      let idx = 0;
      for (let w = 0; w < words; w++) {
        const word = dv.getUint32(p, true); p += 4;
        for (let k = 0; k < per && idx < 4096; k++) {
          const v = (word >>> (k * bits)) & mask;
          out[idx++] = v < ln ? ids[v] : ids[0] || 0;
        }
      }
      return out;
    };
    a.chunks = [];
    a.minY = Infinity; a.maxY = -Infinity;
    for (let c = 0; c < 16; c++) {
      const count = u8();
      const subs = [];
      for (let s = 0; s < count; s++) {
        const y = dv.getInt8(p++), f = u8();
        const sub = { y, blocks: layer(), water: null };
        if (f & 1) sub.water = layer();
        subs.push(sub);
        a.minY = Math.min(a.minY, y * 16); a.maxY = Math.max(a.maxY, y * 16 + 15);
      }
      a.chunks.push(subs);
    }
    if (p !== dv.byteLength) throw new Error('MSW3 trailing bytes');
    return a;
  }

  // Lowest loaded block of the chunks that have data (Infinity if none).
  function windowBottom(a) {
    let b = -Infinity;
    for (const subs of a.chunks) if (subs.length) b = Math.max(b, Math.min(...subs.map((s) => s.y * 16)));
    return b === -Infinity ? Infinity : b;
  }

  // Highest non-air block per chunk (16, row-major like a.chunks); null for a chunk without data. The map view keeps its
  // camera at the ground under the centre with these.
  function chunkTops(a) {
    return a.chunks.map((subs) => {
      let best = null;
      for (const s of subs) {
        if (best !== null && s.y * 16 + 15 <= best) continue;
        const b = s.blocks;
        for (let i = 0; i < 4096; i++) {
          if (b[i] === 0) continue;
          const y = s.y * 16 + (i & 15);
          if (best === null || y > best) best = y;
        }
      }
      return best;
    });
  }

  // A cut below the loaded window of some chunk: the area must be fetched again with y1 = cut.
  function cutBelowWindow(a, cut) { return cut < windowBottom(a) && a.chunks.some((s) => s.length > 0); }

  // Blocks the window should reach below an underground cut, so that caves under the cut show to a useful depth.
  const CUT_BELOW = 32, MIN_Y = -64, MAX_Y = 320;

  // Whether area a (fetched with y1 = requestedY1) must be fetched again for this cut (null: surface view). The new fetch
  // uses y1 = cut (or MAX_Y for the surface). Never asks twice for the same y1, so a depth reduced by the server's body cap
  // cannot loop.
  function needsNewWindow(a, cut, requestedY1) {
    if (!a.chunks.some((s) => s.length > 0)) return false;
    const want = cut === null || cut === undefined ? MAX_Y : cut;
    if (requestedY1 === want) return false;
    if (cut === null || cut === undefined) return requestedY1 < MAX_Y;
    if (requestedY1 < cut) return a.maxY < cut;   // the window ends below the cut: the blocks up to the cut are missing
    const bottom = windowBottom(a);
    return bottom > MIN_Y && bottom > cut - CUT_BELOW;
  }

  // The y1 to fetch area a again with for this cut, or null if its window fits. A window that ends below the cut (the cut
  // moved up) is fetched from the top of the world: that window fits every higher cut as well (no fetch per slider step
  // on the way up) and the surface view; only if it then reaches too little below the cut is it fetched with y1 = cut.
  // So a cut needs at most two fetches per area, and y1 always stays within MIN_Y..MAX_Y.
  function refetchY1(a, cut, requestedY1) {
    if (!needsNewWindow(a, cut, requestedY1)) return null;
    if (cut === null || cut === undefined) return MAX_Y;
    if (requestedY1 < cut && requestedY1 < MAX_Y) return MAX_Y;
    return Math.max(MIN_Y, Math.min(MAX_Y, cut));
  }

  // ------------------------------------------------------------------ mesher
  function Out() { this.buf = new ArrayBuffer(16 * 1024); this.i16 = new Int16Array(this.buf); this.u16 = new Uint16Array(this.buf); this.quads = 0; }
  Out.prototype.grow = function () {
    const b = new ArrayBuffer(this.buf.byteLength * 2);
    new Uint8Array(b).set(new Uint8Array(this.buf));
    this.buf = b; this.i16 = new Int16Array(b); this.u16 = new Uint16Array(b);
  };
  // corners: 4 x [x, y, z] in 1/16 block; light: 4 values 0..255.
  Out.prototype.quad = function (c, slot, face, flags, colour, light) {
    if ((this.quads + 1) * 64 > this.buf.byteLength) this.grow();
    let o = this.quads * 32;
    const r = (colour >>> 16) & 255, g = (colour >>> 8) & 255, b = colour & 255;
    for (let k = 0; k < 4; k++, o += 8) {
      this.i16[o] = c[k][0]; this.i16[o + 1] = c[k][1]; this.i16[o + 2] = c[k][2]; this.i16[o + 3] = 0;
      this.u16[o + 4] = slot;
      this.u16[o + 5] = face | ((flags | (face === 6 ? k : 0)) << 8);
      this.u16[o + 6] = r | (g << 8);
      this.u16[o + 7] = b | (light[k] << 8);
    }
    this.quads++;
  };
  Out.prototype.result = function () { return { buffer: this.buf.slice(0, this.quads * 64), quads: this.quads }; };

  // Builds the volume of section (sx, sz) from the loaded areas (Map "sx,sz" -> area): block ids + 1, water layer, below the
  // window SOLID, above it and in unloaded neighbours air. cut: blocks above it are air (null: no cut).
  function volume(areas, sx, sz, cut) {
    const a = areas.get(sx + ',' + sz);
    if (!a || !isFinite(a.minY)) return null;
    let top = a.maxY;
    if (cut !== null && cut !== undefined) top = Math.min(top, cut);
    const yLo = a.minY - 1, H = top - yLo + 2;       // one solid layer below, one air layer above
    if (H < 3) return null;
    const N = SIDE * SIDE * H;
    const vol = new Uint16Array(N), water = new Uint16Array(N);
    const x0 = sx * SECTION - 1, z0 = sz * SECTION - 1;
    // Chunks touching the volume: this section's 16 and the border rows of the 8 neighbours.
    for (let cz = sz * 4 - 1; cz <= sz * 4 + 4; cz++) {
      for (let cx = sx * 4 - 1; cx <= sx * 4 + 4; cx++) {
        const ax = Math.floor(cx / 4), az = Math.floor(cz / 4);
        const area = areas.get(ax + ',' + az);
        if (!area) continue;
        const subs = area.chunks[(cz - az * 4) * 4 + (cx - ax * 4)];
        const lx0 = Math.max(0, cx * 16 - x0), lx1 = Math.min(SIDE - 1, cx * 16 + 15 - x0);
        const lz0 = Math.max(0, cz * 16 - z0), lz1 = Math.min(SIDE - 1, cz * 16 + 15 - z0);
        if (lx0 > lx1 || lz0 > lz1) continue;
        let bottom = Infinity;
        for (const s of subs) bottom = Math.min(bottom, s.y * 16);
        if (bottom !== Infinity) {
          const yb = Math.min(bottom, top + 1) - 1;   // solid below the chunk's window
          for (let y = yLo; y <= yb; y++) {
            const ly = y - yLo;
            for (let lz = lz0; lz <= lz1; lz++) vol.fill(SOLID, (ly * SIDE + lz) * SIDE + lx0, (ly * SIDE + lz) * SIDE + lx1 + 1);
          }
        }
        for (const s of subs) {
          const ya = Math.max(s.y * 16, yLo), yb = Math.min(s.y * 16 + 15, top);
          for (let y = ya; y <= yb; y++) {
            const ly = y - yLo, by = y - s.y * 16;
            for (let lz = lz0; lz <= lz1; lz++) {
              const bz = (lz + z0) - cz * 16, row = (ly * SIDE + lz) * SIDE;
              for (let lx = lx0; lx <= lx1; lx++) {
                const bi = (((lx + x0) - cx * 16) << 8) | (bz << 4) | by;
                vol[row + lx] = s.blocks[bi];
                if (s.water) water[row + lx] = s.water[bi];
              }
            }
          }
        }
      }
    }
    return { vol, water, H, yLo, top, natural: a.maxY, x0, z0 };
  }

  // Per id lookup tables (index = id + 1; 0 = air, SOLID handled by the callers).
  function tables(reg) {
    const n = reg.models.length + 1;
    const t = { shape: new Uint8Array(n), layer: new Uint8Array(n), occl: new Uint8Array(n), group: new Int32Array(n), liquid: new Uint8Array(n) };
    t.shape[0] = SHAPE.INVISIBLE; t.layer[0] = LAYER.INVISIBLE; t.group[0] = -1;
    const groups = new Map();
    reg.models.forEach((m, i) => {
      const v = i + 1;
      t.shape[v] = m.shape; t.layer[v] = m.layer; t.occl[v] = (m.flags & FLAG.OCCLUDES) ? 1 : 0;
      if (!groups.has(m.group)) groups.set(m.group, groups.size);
      t.group[v] = groups.get(m.group);
      t.liquid[v] = m.shape === SHAPE.LIQUID ? 1 : 0;
    });
    // Flowing and still water (and lava) join.
    for (let v = 1; v < n; v++) {
      const g = reg.models[v - 1].group;
      if (/water$/.test(g)) t.group[v] = groups.get('water') !== undefined ? groups.get('water') : t.group[v];
      if (/lava$/.test(g)) t.group[v] = groups.get('lava') !== undefined ? groups.get('lava') : t.group[v];
    }
    return t;
  }

  function boxes(m) {
    const h = ((m.flags >> 4) & 15) + 1;
    switch (m.shape) {
      case SHAPE.SLAB_BOTTOM: return [[0, 0, 0, 16, 8, 16]];
      case SHAPE.SLAB_TOP: return [[0, 8, 0, 16, 16, 16]];
      case SHAPE.STAIRS: {
        const up = (m.flags & FLAG.UPSIDE_DOWN) !== 0, d = m.rot & 3;
        const slab = up ? [0, 8, 0, 16, 16, 16] : [0, 0, 0, 16, 8, 16];
        const y0 = up ? 0 : 8, y1 = up ? 8 : 16;
        const back = [[0, y0, 8, 16, y1, 16], [0, y0, 0, 8, y1, 16], [0, y0, 0, 16, y1, 8], [8, y0, 0, 16, y1, 16]][d];
        return [slab, back];
      }
      case SHAPE.THIN: return [[0, 0, 0, 16, h, 16]];
      case SHAPE.POST: return [[6, 0, 6, 10, 16, 10]];
      case SHAPE.TORCH: return [[6, 0, 6, 10, 10, 10]];
      case SHAPE.BOX: return [[1, 0, 1, 15, h, 15]];
      default: return [[0, 0, 0, 16, 16, 16]];
    }
  }

  function texFlags(m, face) {
    const axis = (m.rot >> 2) & 3;
    if (axis === 1 && face <= 3) return 4;
    if (axis === 2 && (face === 4 || face === 5)) return 4;
    return 0;
  }

  // Meshes section (sx, sz). Returns { opaque, cutout, translucent: { buffer, quads }, faces, ms }.
  function meshSection(areas, reg, sx, sz, cut) {
    const t0 = Date.now();
    const V = volume(areas, sx, sz, cut);
    const empty = () => new Out().result();
    if (!V) return { opaque: empty(), cutout: empty(), translucent: empty(), faces: 0, ms: 0 };
    const T = tables(reg), models = reg.models;
    const { vol, water, H, yLo, top } = V;
    const N = vol.length, S2 = SIDE * SIDE;
    const OFF = [S2, -S2, -SIDE, SIDE, 1, -1];
    const passable = (v) => v !== SOLID && !T.occl[v];
    const occludes = (v) => v === SOLID || T.occl[v] === 1;
    // Visibility: flood fill through non-occluding cells from the top layer and the side border.
    const reached = new Uint8Array(N);
    const queue = new Int32Array(N);
    let qh = 0, qt = 0;
    const seed = (i) => { if (!reached[i] && passable(vol[i])) { reached[i] = 1; queue[qt++] = i; } };
    for (let ly = 0; ly < H; ly++) {
      for (let k = 0; k < SIDE; k++) {
        seed((ly * SIDE + 0) * SIDE + k); seed((ly * SIDE + SIDE - 1) * SIDE + k);
        seed((ly * SIDE + k) * SIDE + 0); seed((ly * SIDE + k) * SIDE + SIDE - 1);
      }
    }
    for (let i = (H - 1) * S2; i < N; i++) seed(i);
    while (qh < qt) {
      const i = queue[qh++];
      const lx = i % SIDE, lz = ((i / SIDE) | 0) % SIDE, ly = (i / S2) | 0;
      if (ly < H - 1) seed(i + S2);
      if (ly > 0) seed(i - S2);
      if (lz > 0) seed(i - SIDE);
      if (lz < SIDE - 1) seed(i + SIDE);
      if (lx < SIDE - 1) seed(i + 1);
      if (lx > 0) seed(i - 1);
    }
    const out = [new Out(), new Out(), new Out()];
    // Greedy masks for opaque full-cube faces without occlusion: per face, slices along its normal.
    const greedy = [];
    for (let f = 0; f < 6; f++) greedy.push(new Int32Array(SECTION * SECTION * H));
    const cutActive = cut !== null && cut !== undefined && cut < V.natural;
    const ao = [0, 0, 0, 0];

    const cellAo = (i, f, light, shade) => {
      // Corners of the face: the cells next to the neighbour cell in the face plane.
      const n = i + OFF[f], cs = CORNERS[f], nr = NORMAL[f];
      let all = true;
      for (let k = 0; k < 4; k++) {
        const c = cs[k];
        const dx = nr[0] !== 0 ? 0 : (c[0] ? 1 : -1), dy = nr[1] !== 0 ? 0 : (c[1] ? 1 : -1), dz = nr[2] !== 0 ? 0 : (c[2] ? 1 : -1);
        let d1, d2;   // the two directions in the face plane
        if (nr[0] !== 0) { d1 = dy * S2; d2 = dz * SIDE; } else if (nr[1] !== 0) { d1 = dx; d2 = dz * SIDE; } else { d1 = dx; d2 = dy * S2; }
        const o1 = occludes(vol[n + d1]) ? 1 : 0, o2 = occludes(vol[n + d2]) ? 1 : 0, oc = occludes(vol[n + d1 + d2]) ? 1 : 0;
        ao[k] = o1 && o2 ? 0 : 3 - (o1 + o2 + oc);
        if (ao[k] !== 3) all = false;
        light[k] = Math.round(255 * shade * AO[ao[k]]);
      }
      return all;
    };

    const light4 = [0, 0, 0, 0];
    const flat = (shade) => { const l = Math.round(255 * shade); light4[0] = light4[1] = light4[2] = light4[3] = l; return light4; };
    const corners = (f, b, lx, ly, lz) => {
      // b: box [x0, y0, z0, x1, y1, z1] in 1/16; corner coordinates in 1/16, x/z relative to the section corner, y absolute.
      const bx = (lx - 1) * 16, by = (ly + yLo) * 16, bz = (lz - 1) * 16;
      return CORNERS[f].map((c) => [bx + (c[0] ? b[3] : b[0]), by + (c[1] ? b[4] : b[1]), bz + (c[2] ? b[5] : b[2])]);
    };
    let faces = 0;

    for (let ly = 1; ly < H - 1; ly++) {
      for (let lz = 1; lz <= SECTION; lz++) {
        for (let lx = 1; lx <= SECTION; lx++) {
          const i = (ly * SIDE + lz) * SIDE + lx;
          const v = vol[i], w = water[i];
          if (v === SOLID) continue;
          const shape = T.shape[v];
          const isCutTop = cutActive && ly + yLo === cut;
          if (v !== 0 && shape !== SHAPE.INVISIBLE && shape !== SHAPE.LIQUID) {
            const m = models[v - 1];
            const emissive = (m.flags & FLAG.EMISSIVE) !== 0;
            if (shape === SHAPE.CUBE) {
              for (let f = 0; f < 6; f++) {
                const n = i + OFF[f];
                if (!reached[n]) continue;
                const nv = vol[n];
                if (m.layer !== LAYER.OPAQUE && nv !== 0 && nv !== SOLID && T.group[nv] === T.group[v] && T.shape[nv] === SHAPE.CUBE) continue;
                const flags = texFlags(m, f) | (isCutTop && f === 0 ? 8 : 0);
                const all = cellAo(i, f, light4, emissive ? 1 : SHADE[f]);
                if (m.layer === LAYER.OPAQUE && all && !emissive) {
                  // greedy candidate: slice index along the normal, cell in the plane
                  let s, u, q;
                  if (f <= 1) { s = ly; u = lx - 1; q = lz - 1; } else if (f <= 3) { s = lz - 1; u = lx - 1; q = ly; } else { s = lx - 1; u = lz - 1; q = ly; }
                  greedy[f][s * (f <= 1 ? SECTION * SECTION : SECTION * H) + q * SECTION + u] = (v | (flags << 16)) + 1;
                } else {
                  out[m.layer].quad(corners(f, [0, 0, 0, 16, 16, 16], lx, ly, lz), m.tex[f], f, flags, m.colour, light4);
                  faces++;
                }
              }
            } else if (shape === SHAPE.CROSS) {
              const bx = (lx - 1) * 16, by = (ly + yLo) * 16, bz = (lz - 1) * 16;
              const l = flat(emissive ? 1 : SHADE[6]);
              const tex = m.tex[2];
              out[LAYER.CUTOUT].quad([[bx, by, bz], [bx + 16, by, bz + 16], [bx + 16, by + 16, bz + 16], [bx, by + 16, bz]], tex, 6, 0, m.colour, l);
              out[LAYER.CUTOUT].quad([[bx + 16, by, bz], [bx, by, bz + 16], [bx, by + 16, bz + 16], [bx + 16, by + 16, bz]], tex, 6, 0, m.colour, l);
              faces += 2;
            } else {
              const layer = m.layer === LAYER.OPAQUE ? LAYER.CUTOUT : m.layer;   // partial shapes do not hide what is behind them
              for (const b of boxes(m)) {
                for (let f = 0; f < 6; f++) {
                  const onBorder = [b[4] === 16, b[1] === 0, b[2] === 0, b[5] === 16, b[3] === 16, b[0] === 0][f];
                  if (onBorder && occludes(vol[i + OFF[f]])) continue;
                  out[layer].quad(corners(f, b, lx, ly, lz), m.tex[f], f, texFlags(m, f) | (isCutTop && f === 0 ? 8 : 0), m.colour, flat(emissive ? 1 : SHADE[f]));
                  faces++;
                }
              }
            }
          }
          // Liquid: the block itself or the waterlog layer.
          const lv = shape === SHAPE.LIQUID ? v : (w && T.shape[w] === SHAPE.LIQUID && !T.occl[v] ? w : 0);
          if (lv) {
            const m = models[lv - 1];
            const g = T.group[lv];
            const same = (j) => { const a = vol[j], b = water[j]; return (a !== SOLID && a !== 0 && T.liquid[a] && T.group[a] === g) || (b !== 0 && T.liquid[b] && T.group[b] === g); };
            const h = same(i + S2) ? 16 : 14;
            const emissive = (m.flags & FLAG.EMISSIVE) !== 0;
            const layer = m.layer === LAYER.OPAQUE ? LAYER.OPAQUE : LAYER.TRANSLUCENT;
            for (let f = 0; f < 6; f++) {
              const n = i + OFF[f];
              if (same(n)) continue;
              const nv = vol[n];
              if (f === 0) { if (occludes(nv)) continue; } else if (!(nv === 0 && reached[n])) continue;
              out[layer].quad(corners(f, [0, 0, 0, 16, h, 16], lx, ly, lz), m.tex[f], f, isCutTop && f === 0 ? 8 : 0, m.colour, flat(emissive ? 1 : SHADE[f]));
              faces++;
            }
          }
        }
      }
    }

    // Floor of the loaded window: the unknown rock below it (SOLID) is never drawn as blocks, but where a cave or a cut
    // reaches it, its top (and, above the lowest layer, its sides) get a dark cap, so the view never shows the sky through
    // the bottom of the window.
    for (let ly = 0; ly < H - 1; ly++) {
      for (let lz = 1; lz <= SECTION; lz++) {
        for (let lx = 1; lx <= SECTION; lx++) {
          const i = (ly * SIDE + lz) * SIDE + lx;
          if (vol[i] !== SOLID) continue;
          for (let f = 0; f < 6; f++) {
            if (f === 1 || (f > 1 && ly === 0)) continue;
            const n = i + OFF[f];
            if (!reached[n]) continue;
            out[LAYER.OPAQUE].quad(corners(f, [0, 0, 0, 16, 16, 16], lx, ly, lz), NO_TEX, f, FLOOR_FLAG, FLOOR, flat(SHADE[f]));
            faces++;
          }
        }
      }
    }

    // Greedy merge of the candidates (same block, same face, same flags, no occlusion).
    for (let f = 0; f < 6; f++) {
      const g = greedy[f];
      const slices = f <= 1 ? H : SECTION, W = SECTION, Q = f <= 1 ? SECTION : H, plane = W * Q;
      for (let s = 0; s < slices; s++) {
        const base = s * plane;
        for (let q = 0; q < Q; q++) {
          for (let u = 0; u < W;) {
            const key = g[base + q * W + u];
            if (!key) { u++; continue; }
            let w = 1;
            while (u + w < W && g[base + q * W + u + w] === key) w++;
            let h = 1;
            outer: while (q + h < Q) {
              for (let k = 0; k < w; k++) if (g[base + (q + h) * W + u + k] !== key) break outer;
              h++;
            }
            for (let dq = 0; dq < h; dq++) g.fill(0, base + (q + dq) * W + u, base + (q + dq) * W + u + w);
            const v = (key - 1) & 0xFFFF, flags = (key - 1) >>> 16, m = models[v - 1];
            // box covering w x h cells starting at the cell (u, q) of slice s
            let lx, ly, lz, b;
            if (f <= 1) { lx = u + 1; lz = q + 1; ly = s; b = [0, 0, 0, w * 16, 16, h * 16]; } else if (f <= 3) { lx = u + 1; lz = s + 1; ly = q; b = [0, 0, 0, w * 16, h * 16, 16]; } else { lx = s + 1; lz = u + 1; ly = q; b = [0, 0, 0, 16, h * 16, w * 16]; }
            out[LAYER.OPAQUE].quad(corners(f, b, lx, ly, lz), m.tex[f], f, flags, m.colour, flat(SHADE[f]));
            faces++;
            u += w;
          }
        }
      }
    }
    return { opaque: out[0].result(), cutout: out[1].result(), translucent: out[2].result(), faces, ms: Date.now() - t0, top: V.top };
  }

  const api = { SHAPE, LAYER, FLAG, NO_TEX, FLOOR_FLAG, CUT_BELOW, Registry, parseArea, wordCount, chunkTops, windowBottom, cutBelowWindow, needsNewWindow, refetchY1, meshSection, volume };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.World3DMesh = api;
})(typeof self !== 'undefined' ? self : this);
