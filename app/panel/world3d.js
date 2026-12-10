// World map renderer (WebGL2) for the map card: one view in which the 2D map tiles are a ground plane and, once zoomed in
// past a threshold, the 3D sections of the world (64 x 64 blocks, fetched and meshed by world3d-worker.js) are drawn
// where they are loaded. Zooming out again keeps the loaded sections in 3D and shows the 2D map around them; the camera
// looks straight down when zoomed out and tilts a little while zooming in. Textures come from the atlas the panel built
// from the user's own copy of the resource pack (if any); otherwise blocks are drawn in flat map colours.
// panel.js calls World3D.attach({ ... }) for the map canvas; without WebGL2 attach returns null and the canvas 2D map
// stays. The view logic at the top is pure and tested in node (tests\ui\test-view.js through module.exports).
// Strict CSP: no inline styles (sizes through classes and canvas attributes), no eval, same-origin worker only.
'use strict';
(function (root) {
  const deg = Math.PI / 180;
  const SECTION = 64, MIN_Y = -64, MAX_Y = 320, SEA = 63, NO_TEX = 0xFFFF;
  const FOV = 30 * deg, TILE = 512, LEVELS = 4;
  const MIN_PITCH = 35 * deg, MAX_PITCH = 89.9 * deg, TILT = 30 * deg, MAX_USER_TILT = 50 * deg;
  // threshold: px per block from which 3D sections load; sections/faces: memory budget (least recently used sections
  // beyond it are dropped); tiles: 2D tile textures kept; inflight: area requests at a time.
  const DESKTOP = { threshold: 3, minScale: 1 / 16, maxScale: 24, sections: 32, faces: 600000, depth: 64, dpr: 2, msaa: true, tiles: 40, inflight: 3 };
  const PHONE = { threshold: 3, minScale: 1 / 16, maxScale: 24, sections: 12, faces: 160000, depth: 48, dpr: 1.5, msaa: false, tiles: 20, inflight: 2 };
  const FADE_MS = 350;

  // ------------------------------------------------------------------ view logic (pure)
  // Camera pitch for a zoom: straight down when zoomed out, tilting by up to TILT between threshold / 2 and threshold x 4.
  function autoPitch(scale, threshold) {
    const a = Math.log2(threshold / 2), b = Math.log2(threshold * 4);
    let k = (Math.log2(Math.max(scale, 1e-9)) - a) / (b - a);
    k = Math.min(1, Math.max(0, k));
    k = k * k * (3 - 2 * k);
    return 90 * deg - TILT * k;
  }

  // Past the threshold, 3D sections load for the visible area.
  function is3d(scale, limits) { return scale >= limits.threshold; }

  function clampScale(scale, limits) { return Math.min(limits.maxScale, Math.max(limits.minScale, scale)); }

  // 2D tile level for a zoom (level l: 2^l regions of 512 blocks per tile side), as the canvas map.
  function tileLevel(scale) { return Math.max(0, Math.min(LEVELS, Math.floor(Math.log2(1 / scale)))); }

  function perspective(fovy, aspect, near, far) {
    const f = 1 / Math.tan(fovy / 2), nf = 1 / (near - far);
    return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (far + near) * nf, -1, 0, 0, 2 * far * near * nf, 0]);
  }
  function multiply(a, b) {
    const o = new Float32Array(16);
    for (let i = 0; i < 4; i++) for (let j = 0; j < 4; j++) {
      let s = 0;
      for (let k = 0; k < 4; k++) s += a[k * 4 + j] * b[i * 4 + k];
      o[i * 4 + j] = s;
    }
    return o;
  }

  // Camera of view v = { cx, cz, ty, scale (CSS px per block at the target), yaw, tilt } on a w x h CSS px canvas.
  // Positions are relative to the target (cx, ty, cz); yaw 0 = north up, as the 2D map.
  function camera(v, w, h, limits) {
    const pitch = Math.min(MAX_PITCH, Math.max(MIN_PITCH, autoPitch(v.scale, limits.threshold) - (v.tilt || 0)));
    const dist = h / (2 * Math.tan(FOV / 2) * v.scale);
    const cp = Math.cos(pitch), sp = Math.sin(pitch), sy = Math.sin(v.yaw || 0), cy = Math.cos(v.yaw || 0);
    const back = [sy * cp, sp, cy * cp], right = [cy, 0, -sy];
    const up = [back[1] * right[2] - back[2] * right[1], back[2] * right[0] - back[0] * right[2], back[0] * right[1] - back[1] * right[0]];
    const eye = back.map((c) => c * dist);
    const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    const view = new Float32Array([right[0], up[0], back[0], 0, right[1], up[1], back[1], 0, right[2], up[2], back[2], 0,
      -dot(right, eye), -dot(up, eye), -dot(back, eye), 1]);
    const near = Math.max(0.5, dist * 0.08), far = dist * 6 + 1200;
    return { w, h, pitch, dist, eye, back, right, up, mvp: multiply(perspective(FOV, w / h, near, far), view) };
  }

  // Ground point [x, z] (relative to the target) under the CSS pixel (px, py) on the plane y = plane (relative); null if
  // the ray does not reach it.
  function screenToGround(c, px, py, plane) {
    const th = Math.tan(FOV / 2), ax = (2 * px / c.w - 1) * th * (c.w / c.h), ay = (1 - 2 * py / c.h) * th;
    const d = [0, 1, 2].map((k) => c.right[k] * ax + c.up[k] * ay - c.back[k]);
    if (d[1] > -1e-6) return null;
    const t = ((plane || 0) - c.eye[1]) / d[1];
    return [c.eye[0] + d[0] * t, c.eye[2] + d[2] * t];
  }

  // CSS pixel of a point relative to the target; null behind the camera.
  function project(c, x, y, z) {
    const m = c.mvp;
    const cw = m[3] * x + m[7] * y + m[11] * z + m[15];
    if (cw <= 1e-6) return null;
    const cx = (m[0] * x + m[4] * y + m[8] * z + m[12]) / cw, cy = (m[1] * x + m[5] * y + m[9] * z + m[13]) / cw;
    return [(cx + 1) / 2 * c.w, (1 - cy) / 2 * c.h];
  }

  // The visible part of the plane: the 4 screen corners on it (relative), clockwise from the top left.
  function footprint(c, plane) {
    return [[0, 0], [c.w, 0], [c.w, c.h], [0, c.h]].map(([x, y]) => {
      const p = screenToGround(c, x, y, plane);
      if (p) return p;
      // (cannot happen with the pitch limits; stays finite anyway)
      const k = c.dist * 4;
      return [-c.back[0] * k, -c.back[2] * k];
    });
  }

  function insidePolygon(poly, x, z) {
    let inside = false;
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const [xi, zi] = poly[i], [xj, zj] = poly[j];
      if ((zi > z) !== (zj > z) && x < (xj - xi) * (z - zi) / (zj - zi) + xi) inside = !inside;
    }
    return inside;
  }
  function distanceToPolygon(poly, x, z) {
    let best = Infinity;
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const [ax, az] = poly[j], [bx, bz] = poly[i];
      const dx = bx - ax, dz = bz - az, l = dx * dx + dz * dz;
      const t = l ? Math.min(1, Math.max(0, ((x - ax) * dx + (z - az) * dz) / l)) : 0;
      best = Math.min(best, Math.hypot(ax + dx * t - x, az + dz * t - z));
    }
    return best;
  }

  // Sections [sx, sz] that touch the visible area, nearest to the centre first, at most limits.sections.
  function wantedSections(v, c, limits) {
    const poly = footprint(c, 0).map(([x, z]) => [x + v.cx, z + v.cz]);
    const xs = poly.map((p) => p[0]), zs = poly.map((p) => p[1]);
    // the far edge of a tilted view can reach a long way: never look further than a fixed square around the centre
    const reach = SECTION * 24;
    const x0 = Math.floor(Math.max(Math.min(...xs), v.cx - reach) / SECTION), x1 = Math.floor(Math.min(Math.max(...xs), v.cx + reach) / SECTION);
    const z0 = Math.floor(Math.max(Math.min(...zs), v.cz - reach) / SECTION), z1 = Math.floor(Math.min(Math.max(...zs), v.cz + reach) / SECTION);
    const half = SECTION * Math.SQRT1_2, list = [];
    for (let sz = z0; sz <= z1; sz++) {
      for (let sx = x0; sx <= x1; sx++) {
        const mx = sx * SECTION + SECTION / 2, mz = sz * SECTION + SECTION / 2;
        if (!insidePolygon(poly, mx, mz) && distanceToPolygon(poly, mx, mz) > half) continue;
        list.push([sx, sz, Math.hypot(mx - v.cx, mz - v.cz)]);
      }
    }
    list.sort((a, b) => a[2] - b[2]);
    return list.slice(0, limits.sections).map(([sx, sz]) => [sx, sz]);
  }

  // Memory budget: keys of loaded sections to drop (least recently used first, never a wanted one) so that at most
  // limits.sections sections and limits.faces faces stay. list: [{ key, faces, used }].
  function evictList(list, wanted, limits) {
    let count = list.length, faces = list.reduce((n, s) => n + (s.faces || 0), 0);
    const drop = [];
    for (const s of list.filter((x) => !wanted.has(x.key)).sort((a, b) => a.used - b.used)) {
      if (count <= limits.sections && faces <= limits.faces) break;
      drop.push(s.key);
      count--;
      faces -= s.faces || 0;
    }
    return drop;
  }

  // Parts of the ground rectangle [x0, x1) x [z0, z1) not covered by hidden sections (Map sz -> [sx, ...]): whole-width
  // bands between rows with hidden sections, and runs between the hidden sections in those rows.
  function groundRects(x0, z0, x1, z1, hidden) {
    const out = [];
    let band = z0;
    if (hidden && hidden.size) {
      for (let r = Math.floor(z0 / SECTION), r1 = Math.ceil(z1 / SECTION) - 1; r <= r1; r++) {
        const row = hidden.get(r);
        if (!row) continue;
        const inRow = row.filter((sx) => sx * SECTION < x1 && (sx + 1) * SECTION > x0).sort((a, b) => a - b);
        if (!inRow.length) continue;
        const rz0 = Math.max(z0, r * SECTION), rz1 = Math.min(z1, (r + 1) * SECTION);
        if (rz0 > band) out.push([x0, band, x1, rz0]);
        let x = x0;
        for (const sx of inRow) {
          const a = Math.max(x0, sx * SECTION);
          if (a > x) out.push([x, rz0, a, rz1]);
          x = Math.max(x, Math.min(x1, (sx + 1) * SECTION));
        }
        if (x < x1) out.push([x, rz0, x1, rz1]);
        band = rz1;
      }
    }
    if (band < z1) out.push([x0, band, x1, z1]);
    return out;
  }

  // Underground view (a cut below the top of the world): every block above the cut is gone everywhere in view, so 3D
  // sections load at any zoom and the 2D map (the surface) is never drawn; outside the loaded sections the view stays empty.
  // flat: the map shows a dimension without a 3D view (the Nether, the End): only the 2D map, at any zoom and cut.
  function loads3d(scale, limits, cut, flat) { return flat ? false : cut !== null && cut !== undefined ? true : is3d(scale, limits); }
  function showsGround(cut, flat) { return !!flat || cut === null || cut === undefined; }

  // Slider value -> cut: the right end (and anything past it, or not a number) is the surface view (null), the rest is
  // clamped to the world's block range.
  function cutOf(value) {
    const v = Math.round(Number(value));
    if (!Number.isFinite(v) || v >= MAX_Y) return null;
    return Math.max(MIN_Y, v);
  }

  // Smooth rotation (Q / E, the rotate buttons). s: { yaw, goal (yaw a tap eases to, or null), dir (-1, 0, 1 while a key
  // or button is held), vel (rad/s) }. Holding turns at SPIN with eased start and stop; a tap eases to goal. Advances s by
  // dt seconds; returns whether it is still moving (the view draws frames only while it is).
  const SPIN = 90 * deg, SPIN_EASE = 0.15, TAP_EASE = 0.09, TAP_MS = 200;
  function yawStep(s, dt) {
    dt = Math.min(Math.max(dt, 0), 0.1);
    s.vel += (s.dir * SPIN - s.vel) * (1 - Math.exp(-dt / SPIN_EASE));   // the same easing at any frame rate
    if (!s.dir && Math.abs(s.vel) < 0.002) s.vel = 0;
    s.yaw += s.vel * dt;
    if (s.goal !== null) {
      const d = s.goal - s.yaw;
      if (Math.abs(d) < 0.001) { s.yaw = s.goal; s.goal = null; } else s.yaw += d * (1 - Math.exp(-dt / TAP_EASE));
    }
    return s.goal !== null || s.dir !== 0 || s.vel !== 0;
  }

  const logic = { DESKTOP, PHONE, SECTION, SEA, MIN_Y, MAX_Y, SPIN, TAP_MS, autoPitch, is3d, loads3d, showsGround, cutOf, yawStep, clampScale,
    tileLevel, camera, screenToGround, project, footprint, wantedSections, evictList, groundRects };
  if (typeof module !== 'undefined' && module.exports) { module.exports = logic; return; }

  // ------------------------------------------------------------------ browser part
  const BLOCK_VS = `#version 300 es
layout(location = 0) in ivec3 aPos;
layout(location = 1) in uint aSlot;
layout(location = 2) in uvec2 aFace;
layout(location = 3) in vec4 aCol;
uniform mat4 uMvp;
uniform vec3 uOrigin;
out vec3 vLocal;
out vec4 vCol;
out vec2 vCross;
flat out uint vSlot;
flat out uint vFace;
flat out uint vFlags;
void main() {
  vec3 p = vec3(aPos) / 16.0;
  vLocal = p;
  vCol = aCol;
  vSlot = aSlot;
  vFace = aFace.x;
  vFlags = aFace.y;
  uint k = aFace.y & 3u;
  vCross = vec2(k == 1u || k == 2u ? 1.0 : 0.0, k < 2u ? 1.0 : 0.0);
  gl_Position = uMvp * vec4(p + uOrigin, 1.0);
}`;
  const BLOCK_FS = `#version 300 es
precision highp float;
precision highp sampler2DArray;
uniform sampler2DArray uTex;
uniform int uPass;
uniform float uCut;
in vec3 vLocal;
in vec4 vCol;
in vec2 vCross;
flat in uint vSlot;
flat in uint vFace;
flat in uint vFlags;
out vec4 outColor;
void main() {
  vec2 uv;
  if (vFace <= 1u) uv = vLocal.xz;
  else if (vFace == 2u) uv = vec2(-vLocal.x, -vLocal.y);
  else if (vFace == 3u) uv = vec2(vLocal.x, -vLocal.y);
  else if (vFace == 4u) uv = vec2(-vLocal.z, -vLocal.y);
  else if (vFace == 5u) uv = vec2(vLocal.z, -vLocal.y);
  else uv = vCross;
  if ((vFlags & 4u) != 0u) uv = uv.yx;
  vec4 c;
  if (vSlot == 65535u) {
    c = vec4(vCol.rgb, uPass == 2 ? 0.65 : 1.0);
  } else {
    vec2 f = vFace == 6u ? clamp(uv, 0.0, 0.999) : fract(uv);
    // Gradients scaled down: one mip level sharper than the default, so block textures stay readable from further away.
    c = textureGrad(uTex, vec3(f, float(vSlot)), dFdx(uv) * 0.5, dFdy(uv) * 0.5);
    if (uPass == 1 && c.a < 0.5) discard;
    if (uPass == 0) c.a = 1.0;
    if (uPass == 2) c.a = max(c.a, 0.45);
  }
  float light = vCol.a;
  // Underground view: the cut surface keeps full brightness; what lies below it darkens with depth, so caves read as
  // depth instead of a flat picture. The floor cap of the window (flag 16) is dark anyway.
  if (uCut > -1000.0) light *= 1.0 - 0.5 * clamp((uCut + 1.0 - vLocal.y) / 40.0, 0.0, 1.0);
  outColor = vec4(c.rgb * light, c.a);
}`;
  const GROUND_VS = `#version 300 es
layout(location = 0) in vec3 aPos;
layout(location = 1) in vec2 aUv;
uniform mat4 uMvp;
out vec2 vUv;
void main() {
  vUv = aUv;
  gl_Position = uMvp * vec4(aPos, 1.0);
}`;
  const GROUND_FS = `#version 300 es
precision highp float;
uniform sampler2D uTile;
uniform float uDim;
uniform float uAlpha;
uniform vec3 uBg;
in vec2 vUv;
out vec4 outColor;
void main() {
  // parts of a tile that were never drawn (no chunks) are transparent: the background shows there
  vec4 c = texture(uTile, vUv);
  outColor = vec4(mix(uBg, c.rgb * uDim, c.a), uAlpha);
}`;

  function parseColour(s, fallback) {
    s = String(s || '').trim();
    let m = /^#([0-9a-f]{6})$/i.exec(s);
    if (m) { const n = parseInt(m[1], 16); return [(n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255]; }
    m = /^rgba?\(\s*([\d.]+)[ ,]+([\d.]+)[ ,]+([\d.]+)/i.exec(s);
    if (m) return [m[1] / 255, m[2] / 255, m[3] / 255];
    return fallback;
  }

  let instance = null;

  // o: { canvas, overlay (2D canvas for player markers), map ({ cx, cz, scale }, shared with panel.js), t, tileUrl(level,
  // x, z) -> URL or null, players() -> [{ name, position }], heat() -> heatmap cells or null, playerColour(name), redraw() (asks panel.js for a frame),
  // onStatus({ text, note }), flat() -> true while the map shows a dimension without a 3D view (only the 2D tiles are drawn) }
  function attach(o) {
    if (instance) return instance.api;
    const phone = window.matchMedia && window.matchMedia('(pointer: coarse)').matches;
    const L = phone ? PHONE : DESKTOP;
    const canvas = o.canvas, map = o.map;
    const gl = canvas.getContext('webgl2', { antialias: L.msaa, alpha: false, powerPreference: 'default' });
    if (!gl) return null;
    const t = (k, x) => o.t(k, x);

    let blockProg = null, groundProg = null, indexBuffer = null, indexQuads = 0, texArray = null, texLayers = 0, groundVao = null, groundVbo = null;
    let worker = null, info = null, infoKey = null, infoPending = null, atlas = null, lost = false, mipDirty = false;
    let cut = null, cutTimer = 0, seq = 0, ty = SEA, tilt = 0, lastFrameMs = 0, lastWant = [];
    const spin = { yaw: 0, goal: null, dir: 0, vel: 0 };   // yaw and its smooth rotation (yawStep)
    let spinAt = 0, pressAt = 0, pressBase = 0;
    let loadStart = 0, loadMs = null, bg = [0.97, 0.98, 0.97], bgAt = 0;
    const meshMs = [];
    const sections = new Map();   // "sx,sz" -> { sx, sz, key, state, mesh, faces, used, readyAt, tops, y1, seq, status }
    const tiles = new Map();      // URL -> { tex, ready, img }; insertion order = least recently used first

    // ---------------------------------------------------------------- GL setup
    function shader(type, src) {
      const s = gl.createShader(type);
      gl.shaderSource(s, src);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) || 'shader');
      return s;
    }
    function program(vs, fs) {
      const p = gl.createProgram();
      gl.attachShader(p, shader(gl.VERTEX_SHADER, vs));
      gl.attachShader(p, shader(gl.FRAGMENT_SHADER, fs));
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p) || 'program');
      p.u = (name) => gl.getUniformLocation(p, name);
      return p;
    }
    function setupGl() {
      blockProg = program(BLOCK_VS, BLOCK_FS);
      groundProg = program(GROUND_VS, GROUND_FS);
      indexBuffer = null; indexQuads = 0;
      texArray = null;
      makeTexArray();
      groundVao = gl.createVertexArray();
      groundVbo = gl.createBuffer();
      gl.bindVertexArray(groundVao);
      gl.bindBuffer(gl.ARRAY_BUFFER, groundVbo);
      gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
      gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 12);
      gl.bindVertexArray(null);
      tiles.clear();
    }
    // The block texture array (a fresh one for each atlas; layers are filled on first use).
    function makeTexArray() {
      if (texArray && !lost) gl.deleteTexture(texArray);
      texLayers = Math.min(gl.getParameter(gl.MAX_ARRAY_TEXTURE_LAYERS), 1024);
      texArray = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray);
      gl.texStorage3D(gl.TEXTURE_2D_ARRAY, 5, gl.RGBA8, 16, 16, texLayers);
      gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MIN_FILTER, gl.NEAREST_MIPMAP_LINEAR);
      gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MAX_LEVEL, 3);
      gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      if (atlas) { atlas.slots = new Map(); atlas.next = 0; }
    }

    function ensureIndex(quads) {
      if (quads <= indexQuads) return;
      let n = Math.max(4096, indexQuads);
      while (n < quads) n *= 2;
      const a = new Uint32Array(n * 6);
      for (let q = 0; q < n; q++) {
        const v = q * 4, i = q * 6;
        a[i] = v; a[i + 1] = v + 1; a[i + 2] = v + 2; a[i + 3] = v; a[i + 4] = v + 2; a[i + 5] = v + 3;
      }
      if (!indexBuffer) indexBuffer = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, a, gl.STATIC_DRAW);
      indexQuads = n;
      for (const s of sections.values()) if (s.mesh) for (const k of ['opaque', 'cutout', 'translucent']) if (s.mesh[k]) { gl.bindVertexArray(s.mesh[k].vao); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer); }
      gl.bindVertexArray(null);
    }

    // Atlas slot -> texture array layer (uploaded on first use). Without an atlas, or when the array is full: flat colour.
    function layerOf(slot) {
      if (!atlas || !atlas.data) return NO_TEX;
      let l = atlas.slots.get(slot);
      if (l !== undefined) return l;
      if (atlas.next >= texLayers || slot >= atlas.count) { atlas.slots.set(slot, NO_TEX); return NO_TEX; }
      l = atlas.next++;
      const px = new Uint8Array(16 * 16 * 4), d = atlas.data.data, w = atlas.data.width;
      const x0 = (slot % 64) * 16, y0 = Math.floor(slot / 64) * 16;
      for (let y = 0; y < 16; y++) px.set(d.subarray(((y0 + y) * w + x0) * 4, ((y0 + y) * w + x0 + 16) * 4), y * 64);
      gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray);
      gl.texSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, l, 16, 16, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
      atlas.slots.set(slot, l);
      mipDirty = true;
      return l;
    }

    function upload(part) {
      if (!part || !part.quads) return null;
      const u16 = new Uint16Array(part.buffer);
      for (let i = 4; i < u16.length; i += 8) if (u16[i] !== NO_TEX) u16[i] = layerOf(u16[i]);
      ensureIndex(part.quads);
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      const vbo = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
      gl.bufferData(gl.ARRAY_BUFFER, part.buffer, gl.STATIC_DRAW);
      gl.enableVertexAttribArray(0); gl.vertexAttribIPointer(0, 3, gl.SHORT, 16, 0);
      gl.enableVertexAttribArray(1); gl.vertexAttribIPointer(1, 1, gl.UNSIGNED_SHORT, 16, 8);
      gl.enableVertexAttribArray(2); gl.vertexAttribIPointer(2, 2, gl.UNSIGNED_BYTE, 16, 10);
      gl.enableVertexAttribArray(3); gl.vertexAttribPointer(3, 4, gl.UNSIGNED_BYTE, true, 16, 12);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer);
      gl.bindVertexArray(null);
      return { vao, vbo, quads: part.quads };
    }

    function freeMesh(s) {
      if (s.mesh && !lost) {
        for (const k of ['opaque', 'cutout', 'translucent']) {
          const m = s.mesh[k];
          if (m) { gl.deleteVertexArray(m.vao); gl.deleteBuffer(m.vbo); }
        }
      }
      s.mesh = null;
    }

    // ---------------------------------------------------------------- 2D tiles as textures
    function tile(level, x, z, load) {
      const url = o.tileUrl(level, x, z);
      if (!url) return null;
      let e = tiles.get(url);
      if (e) { tiles.delete(url); tiles.set(url, e); return e; }
      if (!load) return null;
      e = { tex: null, ready: false, img: new Image() };
      e.img.decoding = 'async';
      e.img.addEventListener('load', () => {
        if (lost || tiles.get(url) !== e) return;
        e.tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, e.tex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, e.img);
        gl.generateMipmap(gl.TEXTURE_2D);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        e.ready = true;
        e.img.removeAttribute('src');
        e.img = null;
        o.redraw();
      });
      e.img.src = url;
      tiles.set(url, e);
      return e;
    }
    function trimTiles(keep) {
      while (tiles.size > Math.max(L.tiles, keep)) {
        const [url, e] = tiles.entries().next().value;
        if (e.tex && !lost) gl.deleteTexture(e.tex);
        if (e.img) e.img.removeAttribute('src');
        tiles.delete(url);
      }
    }

    // ---------------------------------------------------------------- sections
    const keyOf = (sx, sz) => sx + ',' + sz;

    function ensureWorker() {
      if (worker) return;
      worker = new Worker('/world3d-worker.js');
      worker.addEventListener('message', onWorker);
    }

    function y1For() { return cut === null ? MAX_Y : cut; }

    function load(s, y1) {
      s.state = 'loading';
      s.y1 = y1 === undefined || y1 === null ? y1For() : y1;
      s.refetch = null;
      if (!loadStart) loadStart = performance.now();
      worker.postMessage({ op: 'load', sx: s.sx, sz: s.sz, y1: s.y1, depth: L.depth, g: info.generation || 0, a: info.atlas ? info.atlas.key : '', k: info.key || '' });
    }

    function drop(s) {
      freeMesh(s);
      sections.delete(s.key);
      if (worker) worker.postMessage({ op: 'drop', sx: s.sx, sz: s.sz });
    }

    // Wanted sections for the current view: queued nearest first, the budget kept by dropping the least recently used.
    function update3d(cam, v) {
      if (!info || !info.enabled || !info.world) return;
      ensureWorker();
      const want = wantedSections(v, cam, L), keys = new Set(want.map(([x, z]) => keyOf(x, z)));
      const now = performance.now();
      for (const k of keys) { const s = sections.get(k); if (s) s.used = now; }
      for (const s of [...sections.values()]) if (s.state === 'queued' && !keys.has(s.key)) sections.delete(s.key);
      for (const k of evictList([...sections.values()].filter((s) => s.state !== 'queued'), keys, L)) drop(sections.get(k));
      const faces = [...sections.values()].reduce((n, s) => n + (s.faces || 0), 0);
      for (const [sx, sz] of want) {
        const k = keyOf(sx, sz);
        if (sections.has(k)) continue;
        if (sections.size >= L.sections || faces > L.faces) break;
        sections.set(k, { sx, sz, key: k, state: 'queued', mesh: null, faces: 0, used: now, readyAt: 0, tops: null, y1: MAX_Y, seq: 0, refetch: null });
      }
      lastWant = want;
      pump();
    }

    function pump() {
      let inflight = 0;
      for (const s of sections.values()) if (s.state === 'loading') inflight++;
      for (const [sx, sz] of lastWant) {
        if (inflight >= L.inflight) break;
        const s = sections.get(keyOf(sx, sz));
        if (!s) continue;
        if (s.state === 'queued') { load(s); inflight++; } else if (s.refetch !== null && s.refetch !== undefined && s.state !== 'loading') { load(s, s.refetch); inflight++; }
      }
      status();
    }

    function remesh(s) {
      s.seq = ++seq;
      worker.postMessage({ op: 'mesh', sx: s.sx, sz: s.sz, cut, seq: s.seq });
    }

    function onWorker(e) {
      const m = e.data || {};
      const s = sections.get(keyOf(m.sx, m.sz));
      if (!s) { if (m.op === 'loaded' && m.ok && worker) worker.postMessage({ op: 'drop', sx: m.sx, sz: m.sz }); return; }
      if (m.op === 'loaded') {
        if (!m.ok) { s.state = m.status === 404 ? 'empty' : 'error'; s.status = m.status; pump(); return; }
        s.tops = m.tops || null;
        s.state = 'meshing';
        remesh(s);
        // the neighbours' borders change with this area
        for (const [dx, dz] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
          const n = sections.get(keyOf(s.sx + dx, s.sz + dz));
          if (n && (n.state === 'ready' || n.state === 'meshing')) remesh(n);
        }
        pump();
        return;
      }
      if (m.op === 'mesh') {
        if (m.seq !== s.seq || m.missing) return;
        // The window does not fit the cut: the mesh (already cut) is shown and the area fetched again (queued like other
        // loads, at most L.inflight at a time) with the y1 the worker named. A section already loading is meshed again
        // when that answer arrives.
        s.refetch = m.refetch !== undefined && s.state !== 'loading' ? m.refetch : null;
        if (s.refetch !== null) setTimeout(pump, 0);
        if (lost) return;
        freeMesh(s);
        s.mesh = { opaque: upload(m.opaque), cutout: upload(m.cutout), translucent: upload(m.translucent) };
        s.faces = m.faces;
        if (s.state !== 'loading') s.state = 'ready';
        if (!s.readyAt) s.readyAt = performance.now();   // the 2D map over it fades once, on its first mesh
        meshMs.push(m.ms);
        if (meshMs.length > 200) meshMs.shift();
        if (loadStart && ![...sections.values()].some((x) => x.state === 'queued' || x.state === 'loading' || x.state === 'meshing')) {
          loadMs = Math.round(performance.now() - loadStart);
          loadStart = 0;
        }
        status();
        o.redraw();
      }
    }

    function resetSections() {
      for (const s of sections.values()) freeMesh(s);
      sections.clear();
      if (worker) worker.postMessage({ op: 'reset' });
    }

    // ---------------------------------------------------------------- snapshot info and atlas
    async function loadAtlas() {
      atlas = null;
      if (!info.atlas || !info.atlas.key) return;
      const img = new Image();
      img.decoding = 'async';
      img.src = '/api/world3d/atlas?a=' + encodeURIComponent(info.atlas.key);
      await img.decode();
      const c = document.createElement('canvas');
      c.width = img.naturalWidth; c.height = img.naturalHeight;
      const g = c.getContext('2d', { willReadFrequently: true });
      g.drawImage(img, 0, 0);
      atlas = { key: info.atlas.key, data: g.getImageData(0, 0, c.width, c.height), count: info.atlas.count || (c.width / 16) * (c.height / 16), slots: new Map(), next: 0 };
    }

    // Called by panel.js with the map's state time: a new map run may mean a new snapshot (generation) or atlas.
    function snapshot(key) {
      if (key === infoKey || infoPending) return;
      infoPending = (async () => {
        try {
          const r = await fetch('/api/world3d', { credentials: 'same-origin', cache: 'no-store' });
          if (!r.ok) return;
          const next = await r.json();
          const changed = !info || next.generation !== info.generation || next.key !== info.key || (next.atlas && next.atlas.key) !== (info.atlas && info.atlas.key);
          info = next;
          infoKey = key;
          if (changed) {
            try { await loadAtlas(); } catch (e) { atlas = null; }
            resetSections();
            if (!lost) makeTexArray();
          }
          status();
          o.redraw();
        } catch (e) { /* asked again with the next map state */ } finally { infoPending = null; }
      })();
    }

    // ---------------------------------------------------------------- drawing
    function view() { return { cx: map.cx, cz: map.cz, ty, scale: map.scale, yaw: spin.yaw, tilt }; }
    function size() { return [canvas.clientWidth, canvas.clientHeight]; }
    function isFlat() { return !!(o.flat && o.flat()); }
    function planeY() { return cut === null || isFlat() ? SEA : Math.min(cut, SEA); }

    // Camera height: the ground under the centre (top of the loaded chunk there), never above the cut.
    function groundGoal() {
      if (isFlat()) return SEA;
      const sx = Math.floor(map.cx / SECTION), sz = Math.floor(map.cz / SECTION);
      const s = sections.get(keyOf(sx, sz));
      let y = null;
      if (s && s.tops && s.state === 'ready') {
        const c = Math.floor((map.cz - sz * SECTION) / 16) * 4 + Math.floor((map.cx - sx * SECTION) / 16);
        y = s.tops[c];
      }
      if (y === null || y === undefined) y = is3d(map.scale, L) ? ty : SEA;
      if (cut !== null) y = Math.min(y, cut);
      return y;
    }

    function resize(w, h) {
      const dpr = Math.min(window.devicePixelRatio || 1, L.dpr);
      const W = Math.max(1, Math.round(w * dpr)), H = Math.max(1, Math.round(h * dpr));
      if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
      if (o.overlay && (o.overlay.width !== W || o.overlay.height !== H)) { o.overlay.width = W; o.overlay.height = H; }
      return dpr;
    }

    function render() {
      if (lost || document.hidden) return;
      const [w, h] = size();
      if (!w || !h) return;
      const t0 = performance.now();
      const dpr = resize(w, h);
      map.scale = clampScale(map.scale, L);
      const goal = groundGoal();
      let again = false;
      if (Math.abs(goal - ty) > 0.3) { ty += (goal - ty) * 0.25; again = true; } else ty = goal;
      if (spin.goal !== null || spin.dir || spin.vel) {
        if (yawStep(spin, spinAt ? (t0 - spinAt) / 1000 : 0)) again = true;
        spinAt = t0;
      } else spinAt = 0;
      const v = view(), cam = camera(v, w, h, L), flat = isFlat();
      if (loads3d(map.scale, L, cut, flat)) update3d(cam, v);
      if (t0 - bgAt > 2000) { bg = parseColour(getComputedStyle(document.documentElement).getPropertyValue('--input-bg'), bg); bgAt = t0; }
      if (mipDirty) { gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray); gl.generateMipmap(gl.TEXTURE_2D_ARRAY); mipDirty = false; }
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.clearColor(bg[0], bg[1], bg[2], 1);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      const ready = flat ? [] : [...sections.values()].filter((s) => s.mesh);
      const ground = showsGround(cut, flat);
      const fading = ground ? ready.filter((s) => t0 - s.readyAt < FADE_MS) : [];
      if (fading.length) again = true;
      // 3D: opaque
      gl.enable(gl.DEPTH_TEST);
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.enable(gl.CULL_FACE);
      blockPass(cam, 0, 'opaque', ready);
      gl.disable(gl.CULL_FACE);
      // 2D ground where no section is loaded (never under a cut: the map shows the surface)
      const visible = ground ? groundPass(cam, v, ready) : [];
      // 3D: cutout, then translucent far to near without depth writes
      blockPass(cam, 1, 'cutout', ready);
      const ex = map.cx + cam.eye[0], ez = map.cz + cam.eye[2];
      const far = ready.slice().sort((a, b) => Math.hypot(b.sx * 64 + 32 - ex, b.sz * 64 + 32 - ez) - Math.hypot(a.sx * 64 + 32 - ex, a.sz * 64 + 32 - ez));
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      blockPass(cam, 2, 'translucent', far);
      // sections that just arrived: the 2D map over them fades out
      if (fading.length) fadePass(cam, visible, fading, t0);
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.bindVertexArray(null);
      players(cam, dpr);
      lastFrameMs = performance.now() - t0;
      if (again) o.redraw();
    }

    function sectionTop(s) {
      let top = -Infinity;
      if (s.tops) for (const y of s.tops) if (y !== null && y > top) top = y;
      return top === -Infinity ? MAX_Y : top;
    }

    function blockPass(cam, pass, k, list) {
      gl.useProgram(blockProg);
      gl.uniformMatrix4fv(blockProg.u('uMvp'), false, cam.mvp);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray);
      gl.uniform1i(blockProg.u('uTex'), 0);
      gl.uniform1i(blockProg.u('uPass'), pass);
      const uOrigin = blockProg.u('uOrigin'), uCut = blockProg.u('uCut');
      for (const s of list) {
        const m = s.mesh[k];
        if (!m) continue;
        // depth darkening only where the cut goes through the ground: a cut above a section's highest block leaves its
        // surface as it is (no dark landscape while the slider is near the top)
        gl.uniform1f(uCut, cut === null || cut >= sectionTop(s) ? -10000 : cut);
        gl.uniform3f(uOrigin, s.sx * SECTION - map.cx, -ty, s.sz * SECTION - map.cz);
        gl.bindVertexArray(m.vao);
        gl.drawElements(gl.TRIANGLES, m.quads * 6, gl.UNSIGNED_INT, 0);
      }
    }

    // Visible tiles of the 2D map: [{ level, x, z, span, e (texture entry), u0, v0, du (sub-rectangle of a coarser
    // tile standing in while the right one loads) }].
    function visibleTiles(cam, v) {
      const plane = planeY() - ty;
      const poly = footprint(cam, plane).map(([x, z]) => [x + v.cx, z + v.cz]);
      const xs = poly.map((p) => p[0]), zs = poly.map((p) => p[1]);
      let level = tileLevel(map.scale), span, x0, x1, z0, z1;
      for (;; level++) {
        span = TILE * 2 ** level;
        x0 = Math.floor(Math.min(...xs) / span); x1 = Math.floor(Math.max(...xs) / span);
        z0 = Math.floor(Math.min(...zs) / span); z1 = Math.floor(Math.max(...zs) / span);
        if ((x1 - x0 + 1) * (z1 - z0 + 1) <= 36 || level >= LEVELS) break;
      }
      const list = [];
      for (let z = z0; z <= z1 && list.length < 64; z++) {
        for (let x = x0; x <= x1 && list.length < 64; x++) {
          const e = tile(level, x, z, true);
          if (!e) continue;
          if (e.ready) { list.push({ x0: x * span, z0: z * span, span, e, u0: 0, v0: 0, du: 1 }); continue; }
          for (let up = level + 1; up <= LEVELS; up++) {
            const k = 2 ** (up - level), px = Math.floor(x / k), pz = Math.floor(z / k);
            const p = tile(up, px, pz, false);
            if (!p || !p.ready) continue;
            list.push({ x0: x * span, z0: z * span, span, e: p, u0: (x - px * k) / k, v0: (z - pz * k) / k, du: 1 / k });
            break;
          }
        }
      }
      trimTiles((x1 - x0 + 1) * (z1 - z0 + 1) + 8);
      return list;
    }

    function drawGround(cam, quads, dim, alpha) {
      // quads: [{ e, rects: [[x0, z0, x1, z1]], t: tile entry from visibleTiles }]
      let n = 0;
      for (const q of quads) n += q.rects.length;
      if (!n) return;
      const plane = planeY() - ty, f = new Float32Array(n * 6 * 5);
      let i = 0;
      const ranges = [];
      for (const q of quads) {
        const first = i / 5, T = q.t;
        for (const [a, b, c, d] of q.rects) {
          const u = (x) => T.u0 + (x - T.x0) / T.span * T.du, w = (z) => T.v0 + (z - T.z0) / T.span * T.du;
          const pts = [[a, b], [a, d], [c, d], [a, b], [c, d], [c, b]];
          for (const [x, z] of pts) { f[i++] = x - map.cx; f[i++] = plane; f[i++] = z - map.cz; f[i++] = u(x); f[i++] = w(z); }
        }
        ranges.push([q.e.tex, first, i / 5 - first]);
      }
      gl.useProgram(groundProg);
      gl.uniformMatrix4fv(groundProg.u('uMvp'), false, cam.mvp);
      gl.uniform1f(groundProg.u('uDim'), dim);
      gl.uniform1f(groundProg.u('uAlpha'), alpha);
      gl.uniform3f(groundProg.u('uBg'), bg[0], bg[1], bg[2]);
      gl.uniform1i(groundProg.u('uTile'), 1);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindVertexArray(groundVao);
      gl.bindBuffer(gl.ARRAY_BUFFER, groundVbo);
      gl.bufferData(gl.ARRAY_BUFFER, f, gl.DYNAMIC_DRAW);
      for (const [tex, first, count] of ranges) {
        gl.bindTexture(gl.TEXTURE_2D, tex);
        gl.drawArrays(gl.TRIANGLES, first, count);
      }
      gl.activeTexture(gl.TEXTURE0);
    }

    function groundPass(cam, v, ready) {
      const hidden = new Map();
      for (const s of ready) {
        const row = hidden.get(s.sz);
        if (row) row.push(s.sx); else hidden.set(s.sz, [s.sx]);
      }
      const quads = visibleTiles(cam, v).map((T) => ({ e: T.e, t: T, rects: groundRects(T.x0, T.z0, T.x0 + T.span, T.z0 + T.span, hidden) }));
      drawGround(cam, quads, 1, 1);
      return quads.map((q) => q.t);
    }

    function fadePass(cam, tilesNow, fading, now) {
      gl.disable(gl.DEPTH_TEST);
      for (const s of fading) {
        const x0 = s.sx * SECTION, z0 = s.sz * SECTION;
        const T = tilesNow.find((x) => x0 >= x.x0 && x0 < x.x0 + x.span && z0 >= x.z0 && z0 < x.z0 + x.span);
        if (!T) continue;
        drawGround(cam, [{ e: T.e, t: T, rects: [[x0, z0, x0 + SECTION, z0 + SECTION]] }], 1, 1 - (now - s.readyAt) / FADE_MS);
      }
      gl.enable(gl.DEPTH_TEST);
    }

    // Players: dot, a tick for the direction they face (Bedrock yaw: 0 = south (+Z), 90 = west (-X)) and the name.
    function players(cam, dpr) {
      const c = o.overlay;
      if (!c) return;
      const g = c.getContext('2d');
      g.setTransform(dpr, 0, 0, dpr, 0, 0);
      g.clearRect(0, 0, cam.w, cam.h);
      g.font = '600 12px system-ui, sans-serif';
      g.lineJoin = 'round';
      const three = loads3d(map.scale, L, cut, isFlat());
      // Heatmap overlay (panel.js: o.heat() -> { cell, max, cells: [[cx, cz, seconds]], colours, level }): cells on the ground
      // plane, under the player dots. A cell whose centre is far off screen is skipped.
      const heat = o.heat ? o.heat() : null;
      if (heat) {
        g.globalAlpha = 0.65;
        const plane = planeY() - ty, n = heat.cell;
        for (const [cx, cz, v] of heat.cells) {
          const x0 = cx * n - map.cx, z0 = cz * n - map.cz;
          const mid = project(cam, x0 + n / 2, plane, z0 + n / 2);
          if (!mid || mid[0] < -200 || mid[1] < -200 || mid[0] > cam.w + 200 || mid[1] > cam.h + 200) continue;
          const pts = [[x0, z0], [x0 + n, z0], [x0 + n, z0 + n], [x0, z0 + n]].map(([x, z]) => project(cam, x, plane, z));
          if (pts.some((p) => !p)) continue;
          g.beginPath();
          g.moveTo(pts[0][0], pts[0][1]);
          for (let i = 1; i < 4; i++) g.lineTo(pts[i][0], pts[i][1]);
          g.closePath();
          g.fillStyle = heat.colours[heat.level(v, heat.max) - 1];
          g.fill();
        }
        g.globalAlpha = 1;
      }
      for (const p of o.players()) {
        const x = Number(p.position.x), z = Number(p.position.z), py = Number(p.position.y);
        const y = three && Number.isFinite(py) ? py : planeY();
        const at = project(cam, x - map.cx, y - ty, z - map.cz);
        if (!at || at[0] < -50 || at[1] < -50 || at[0] > cam.w + 50 || at[1] > cam.h + 50) continue;
        const colour = o.playerColour(p.name);
        const a = Number(p.position.yaw) * deg;
        if (Number.isFinite(a)) {
          const ahead = project(cam, x - Math.sin(a) * 4 - map.cx, y - ty, z + Math.cos(a) * 4 - map.cz);
          if (ahead) {
            const dx = ahead[0] - at[0], dy = ahead[1] - at[1], l = Math.hypot(dx, dy) || 1;
            g.beginPath();
            g.moveTo(at[0], at[1]);
            g.lineTo(at[0] + dx / l * 13, at[1] + dy / l * 13);
            g.lineWidth = 3;
            g.strokeStyle = colour;
            g.stroke();
          }
        }
        g.beginPath();
        g.arc(at[0], at[1], 6, 0, Math.PI * 2);
        g.fillStyle = colour;
        g.fill();
        g.lineWidth = 2;
        g.strokeStyle = '#ffffff';
        g.stroke();
        g.lineWidth = 3;
        g.strokeStyle = 'rgba(0, 0, 0, .65)';
        g.strokeText(p.name, at[0] + 10, at[1] + 4);
        g.fillStyle = '#ffffff';
        g.fillText(p.name, at[0] + 10, at[1] + 4);
      }
    }

    // ---------------------------------------------------------------- status
    function status() {
      if (isFlat()) { o.onStatus({ text: '', note: '' }); return; }
      const all = [...sections.values()];
      const parts = [];
      if (all.length) {
        const busy = all.filter((s) => s.state === 'queued' || s.state === 'loading' || s.state === 'meshing').length;
        if (busy) parts.push(t('world3d.loading', { done: all.length - busy, total: all.length }));
        const faces = all.reduce((n, s) => n + (s.faces || 0), 0);
        parts.push(t('world3d.stats', { sections: all.filter((s) => s.state === 'ready').length, faces: faces.toLocaleString() }));
        if (faces > L.faces) parts.push(t('world3d.tooMany'));
        const err = all.find((s) => s.state === 'error');
        if (err) parts.push(t('world3d.error', { status: err.status || '?' }));
      }
      let note = '';
      if (info && (all.length || is3d(map.scale, L))) {
        note = t('world3d.fresh');
        if (!info.atlas) note += ' ' + (info.building ? t('world3d.building') : t('world3d.flat'));
      }
      o.onStatus({ text: parts.join(' · '), note });
    }

    // ---------------------------------------------------------------- controls (called by panel.js)
    function ground(px, py) { const [w, h] = size(); return screenToGround(camera(view(), w, h, L), px, py, 0); }
    function pan(dx, dy) {
      const [w, h] = size();
      const p = ground(w / 2 - dx, h / 2 - dy);
      if (!p) return;
      map.cx += p[0];
      map.cz += p[1];
    }
    function zoomAt(f, px, py) {
      const [w, h] = size();
      if (px == null) { px = w / 2; py = h / 2; }
      const before = ground(px, py);
      map.scale = clampScale(map.scale * f, L);
      const after = ground(px, py);
      if (before && after) { map.cx += before[0] - after[0]; map.cz += before[1] - after[1]; }
    }
    function rotate(dx, dy) {
      spin.goal = null;
      spin.yaw -= dx * 0.008;
      tilt = Math.min(MAX_USER_TILT, Math.max(0, tilt - dy * 0.2 * deg));
    }
    // A quarter turn, eased (rotate buttons, a tap of Q / E).
    function turn(d) {
      spin.goal = (spin.goal === null ? spin.yaw : spin.goal) + d * Math.PI / 2;
      o.redraw();
    }
    // Q / E or a rotate button pressed (d = 1 left, -1 right) and released: held, the view turns continuously; a short
    // press is a quarter turn. Key repeats of the same direction are ignored.
    function spinStart(d) {
      if (spin.dir === d) return;
      pressBase = spin.goal === null ? spin.yaw : spin.goal;
      pressAt = performance.now();
      spin.goal = null;
      spin.dir = d;
      o.redraw();
    }
    function spinEnd(d0) {
      if (!spin.dir || (d0 && spin.dir !== d0)) return;
      const d = spin.dir;
      spin.dir = 0;
      if (performance.now() - pressAt < TAP_MS) { spin.vel = 0; spin.goal = pressBase + d * Math.PI / 2; }
      o.redraw();
    }
    function setCut(v) {
      const next = cutOf(v);
      if (next === cut) return;
      cut = next;
      clearTimeout(cutTimer);
      cutTimer = setTimeout(() => {
        for (const s of sections.values()) if (s.state === 'ready' || s.state === 'meshing') remesh(s);
      }, 150);
      o.redraw();
    }

    canvas.addEventListener('webglcontextlost', (e) => {
      e.preventDefault();
      lost = true;
      o.onStatus({ text: t('world3d.lost'), note: '' });
    });
    canvas.addEventListener('webglcontextrestored', () => {
      lost = false;
      try { setupGl(); } catch (err) { return; }
      for (const s of sections.values()) { s.mesh = null; if (s.state === 'ready') remesh(s); }
      o.redraw();
    });

    try { setupGl(); } catch (e) { return null; }

    const api = {
      limits: L, render, pan, zoomAt, rotate, turn, spinStart, spinEnd, setCut, snapshot,
      is3d: () => is3d(map.scale, L),
      // "3D here": a zoom at which the visible area is drawn in 3D.
      zoomTo3d: () => { map.scale = clampScale(Math.max(map.scale, L.threshold * 2), L); },
      // Diagnostics for the maintainer (console): sections, faces, estimated GPU memory, mesh and load times.
      stats: () => {
        const all = [...sections.values()];
        const quads = all.reduce((n, s) => n + (s.mesh ? ['opaque', 'cutout', 'translucent'].reduce((m, k) => m + (s.mesh[k] ? s.mesh[k].quads : 0), 0) : 0), 0);
        const tileCount = [...tiles.values()].filter((e) => e.ready).length;
        return { sections: all.filter((s) => s.state === 'ready').length, pending: all.filter((s) => s.state !== 'ready' && s.state !== 'empty' && s.state !== 'error').length,
          faces: all.reduce((n, s) => n + (s.faces || 0), 0), meshMB: Math.round(quads * 64 / 1048576 * 10) / 10,
          tiles: tileCount, tileMB: Math.round(tileCount * TILE * TILE * 4 * 4 / 3 / 1048576), atlasLayers: atlas ? atlas.slots.size : 0,
          meshMs: meshMs.slice(), loadMs, lastFrameMs, scale: map.scale, threshold: L.threshold, cut, yaw: spin.yaw, limits: L };
      },
      // The current view as a PNG blob (drawn and read in the same task).
      capture: () => { render(); return new Promise((resolve) => canvas.toBlob(resolve, 'image/png')); },
      // Frames per second the view could be drawn at: n frames back to back, each waited for (one pixel read back).
      fps: (n) => {
        const px = new Uint8Array(4), count = n || 60, t0 = performance.now();
        for (let i = 0; i < count; i++) { spin.yaw += 0.002; render(); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); }
        spin.yaw -= 0.002 * count;
        o.redraw();
        return Math.round(1000 * count / (performance.now() - t0));
      }
    };
    instance = { api };
    return api;
  }

  root.World3D = {
    attach,
    stats: () => (instance ? instance.api.stats() : null),
    fps: (n) => (instance ? instance.api.fps(n) : 0),
    capture: () => (instance ? instance.api.capture() : Promise.resolve(null))
  };
})(typeof self !== 'undefined' ? self : this);
