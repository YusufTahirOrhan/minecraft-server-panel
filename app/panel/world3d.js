// 3D world view: WebGL2 renderer, camera and controls for the dialog #world3dDialog. Areas are fetched and meshed by
// world3d-worker.js; textures come from the atlas the panel built from the user's own copy of the resource pack (if any),
// otherwise the blocks are drawn in flat map colours. Opened by panel.js: World3D.open({ x, z, t }).
// Strict CSP: no inline styles (sizes go through classes and canvas attributes), no eval, same-origin worker only.
'use strict';
(function () {
  const $ = (id) => document.getElementById(id);
  const NO_TEX = 0xFFFF;
  const phone = window.matchMedia && window.matchMedia('(pointer: coarse)').matches;
  const LIMITS = phone ? { grid: 3, depth: 48, dpr: 1.5, faces: 120000, msaa: false } : { grid: 4, depth: 64, dpr: 2, faces: 300000, msaa: true };
  const MIN_Y = -64, MAX_Y = 320;

  let t = (k) => k;
  let gl = null, canvas = null, worker = null;
  let prog = null, indexBuffer = null, indexQuads = 0, texArray = null, texLayers = 0;
  let info = null;                    // GET /api/world3d
  let atlas = null;                   // { key, data: ImageData, slots: Map(slot -> layer) }
  const sections = new Map();         // "sx,sz" -> { sx, sz, state, mesh: { opaque, cutout, translucent }, faces, y1 }
  const cam = { tx: 0, ty: 64, tz: 0, yaw: Math.PI / 4, pitch: 60 * Math.PI / 180, dist: 120 };
  let cut = null, cutTimer = 0, seq = 0, frame = 0, lost = false, open = false, buildMs = [], lastFrameMs = 0;

  // ------------------------------------------------------------------ matrices (column-major)
  function perspective(fovy, aspect, near, far) {
    const f = 1 / Math.tan(fovy / 2), nf = 1 / (near - far);
    return new Float32Array([f / aspect, 0, 0, 0, 0, f, 0, 0, 0, 0, (far + near) * nf, -1, 0, 0, 2 * far * near * nf, 0]);
  }
  function lookAt(e, c, up) {
    let zx = e[0] - c[0], zy = e[1] - c[1], zz = e[2] - c[2];
    let l = Math.hypot(zx, zy, zz); zx /= l; zy /= l; zz /= l;
    let xx = up[1] * zz - up[2] * zy, xy = up[2] * zx - up[0] * zz, xz = up[0] * zy - up[1] * zx;
    l = Math.hypot(xx, xy, xz); xx /= l; xy /= l; xz /= l;
    const yx = zy * xz - zz * xy, yy = zz * xx - zx * xz, yz = zx * xy - zy * xx;
    return new Float32Array([xx, yx, zx, 0, xy, yy, zy, 0, xz, yz, zz, 0,
      -(xx * e[0] + xy * e[1] + xz * e[2]), -(yx * e[0] + yy * e[1] + yz * e[2]), -(zx * e[0] + zy * e[1] + zz * e[2]), 1]);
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

  // ------------------------------------------------------------------ GL setup
  const VS = `#version 300 es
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
  const FS = `#version 300 es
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

  function shader(type, src) {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) || 'shader');
    return s;
  }

  function setupGl() {
    prog = gl.createProgram();
    gl.attachShader(prog, shader(gl.VERTEX_SHADER, VS));
    gl.attachShader(prog, shader(gl.FRAGMENT_SHADER, FS));
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog) || 'program');
    indexBuffer = null; indexQuads = 0;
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
      const v = q * 4, o = q * 6;
      a[o] = v; a[o + 1] = v + 1; a[o + 2] = v + 2; a[o + 3] = v; a[o + 4] = v + 2; a[o + 5] = v + 3;
    }
    if (!indexBuffer) indexBuffer = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, a, gl.STATIC_DRAW);
    indexQuads = n;
    for (const s of sections.values()) if (s.mesh) for (const k of ['opaque', 'cutout', 'translucent']) if (s.mesh[k]) { gl.bindVertexArray(s.mesh[k].vao); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer); }
    gl.bindVertexArray(null);
  }

  // Atlas slot -> texture array layer (uploaded on first use). Without an atlas, or when the array is full: flat colour.
  let mipDirty = false;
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
    for (let o = 4; o < u16.length; o += 8) if (u16[o] !== NO_TEX) u16[o] = layerOf(u16[o]);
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
    if (!s.mesh || !gl) { s.mesh = null; return; }
    for (const k of ['opaque', 'cutout', 'translucent']) {
      const m = s.mesh[k];
      if (m) { gl.deleteVertexArray(m.vao); gl.deleteBuffer(m.vbo); }
    }
    s.mesh = null;
  }

  // ------------------------------------------------------------------ sections
  const keyOf = (sx, sz) => sx + ',' + sz;
  function wanted() {
    const n = LIMITS.grid, cx = Math.floor(cam.tx / 64), cz = Math.floor(cam.tz / 64);
    const lo = -Math.floor((n - 1) / 2), list = [];
    for (let dz = lo; dz < lo + n; dz++) for (let dx = lo; dx < lo + n; dx++) list.push([cx + dx, cz + dz]);
    return list;
  }

  function y1For() { return cut === null ? MAX_Y : cut; }

  function load(sx, sz) {
    const k = keyOf(sx, sz);
    let s = sections.get(k);
    if (!s) { s = { sx, sz, state: 'loading', mesh: null, faces: 0, y1: y1For() }; sections.set(k, s); }
    s.state = 'loading';
    s.y1 = y1For();
    worker.postMessage({ op: 'load', sx, sz, y1: s.y1, depth: LIMITS.depth, g: info.generation || 0, a: info.atlas ? info.atlas.key : '' });
    status();
  }

  function update() {
    if (!open || !worker) return;
    const want = wanted(), keep = new Set(want.map(([x, z]) => keyOf(x, z)));
    for (const [k, s] of sections) {
      if (keep.has(k)) continue;
      freeMesh(s);
      sections.delete(k);
      worker.postMessage({ op: 'drop', sx: s.sx, sz: s.sz });
    }
    for (const [x, z] of want) if (!sections.has(keyOf(x, z))) load(x, z);
  }

  function remesh(s) {
    s.seq = ++seq;
    worker.postMessage({ op: 'mesh', sx: s.sx, sz: s.sz, cut, seq: s.seq });
  }

  function onWorker(e) {
    const m = e.data || {};
    const s = sections.get(keyOf(m.sx, m.sz));
    if (!s) return;
    if (m.op === 'loaded') {
      if (!m.ok) { s.state = m.status === 404 ? 'empty' : 'error'; s.status = m.status; status(); return; }
      // Opened without a height (map centre): look at the top of the first loaded section around the target.
      if (!cam.placedY && isFinite(m.maxY)) { cam.ty = m.maxY - 12; cam.placedY = true; draw(); }
      s.state = 'meshing';
      remesh(s);
      // the neighbours' borders change with this area
      for (const [dx, dz] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const n = sections.get(keyOf(s.sx + dx, s.sz + dz));
        if (n && (n.state === 'ready' || n.state === 'meshing')) remesh(n);
      }
      return;
    }
    if (m.op === 'mesh') {
      if (m.seq !== s.seq || m.missing) return;
      if (m.refetch) { load(s.sx, s.sz); return; }
      if (lost || !gl) return;
      freeMesh(s);
      s.mesh = { opaque: upload(m.opaque), cutout: upload(m.cutout), translucent: upload(m.translucent) };
      s.faces = m.faces;
      s.state = 'ready';
      buildMs.push(m.ms);
      status();
      draw();
    }
  }

  // ------------------------------------------------------------------ drawing
  function resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, LIMITS.dpr);
    const w = Math.max(1, Math.round(canvas.clientWidth * dpr)), h = Math.max(1, Math.round(canvas.clientHeight * dpr));
    if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
  }

  function draw() { if (!frame && open && !lost) frame = requestAnimationFrame(paint); }

  function paint() {
    frame = 0;
    if (!gl || lost || document.hidden) return;
    const t0 = performance.now();
    resize();
    if (mipDirty) { gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray); gl.generateMipmap(gl.TEXTURE_2D_ARRAY); mipDirty = false; }
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0.62, 0.78, 0.92, 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.useProgram(prog);
    const eye = [Math.sin(cam.yaw) * Math.cos(cam.pitch) * cam.dist, Math.sin(cam.pitch) * cam.dist, Math.cos(cam.yaw) * Math.cos(cam.pitch) * cam.dist];
    const proj = perspective(30 * Math.PI / 180, canvas.width / canvas.height, 1, cam.dist * 4 + 600);
    const mvp = multiply(proj, lookAt(eye, [0, 0, 0], [0, 1, 0]));
    gl.uniformMatrix4fv(gl.getUniformLocation(prog, 'uMvp'), false, mvp);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D_ARRAY, texArray);
    gl.uniform1i(gl.getUniformLocation(prog, 'uTex'), 0);
    gl.uniform1f(gl.getUniformLocation(prog, 'uCut'), cut === null ? -10000 : cut);
    const uOrigin = gl.getUniformLocation(prog, 'uOrigin'), uPass = gl.getUniformLocation(prog, 'uPass');
    const list = [...sections.values()].filter((s) => s.mesh);
    const origin = (s) => gl.uniform3f(uOrigin, s.sx * 64 - cam.tx, -cam.ty, s.sz * 64 - cam.tz);
    const pass = (p, k, order) => {
      gl.uniform1i(uPass, p);
      for (const s of order) {
        const m = s.mesh[k];
        if (!m) continue;
        origin(s);
        gl.bindVertexArray(m.vao);
        gl.drawElements(gl.TRIANGLES, m.quads * 6, gl.UNSIGNED_INT, 0);
      }
    };
    gl.enable(gl.DEPTH_TEST);
    gl.depthMask(true);
    gl.disable(gl.BLEND);
    gl.enable(gl.CULL_FACE);
    pass(0, 'opaque', list);
    gl.disable(gl.CULL_FACE);
    pass(1, 'cutout', list);
    // translucent: far sections first, no depth writes
    const ex = cam.tx + eye[0], ez = cam.tz + eye[2];
    const far = list.slice().sort((a, b) => Math.hypot(b.sx * 64 + 32 - ex, b.sz * 64 + 32 - ez) - Math.hypot(a.sx * 64 + 32 - ex, a.sz * 64 + 32 - ez));
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthMask(false);
    pass(2, 'translucent', far);
    gl.depthMask(true);
    gl.bindVertexArray(null);
    lastFrameMs = performance.now() - t0;
  }

  // ------------------------------------------------------------------ UI
  function status() {
    if (!open) return;
    const all = [...sections.values()];
    const ready = all.filter((s) => s.state === 'ready' || s.state === 'empty').length;
    const faces = all.reduce((n, s) => n + (s.faces || 0), 0);
    const parts = [];
    if (ready < all.length) parts.push(t('world3d.loading', { done: ready, total: all.length }));
    parts.push(t('world3d.stats', { sections: all.filter((s) => s.state === 'ready').length, faces: faces.toLocaleString() }));
    if (faces > LIMITS.faces) parts.push(t('world3d.tooMany'));
    const err = all.find((s) => s.state === 'error');
    if (err) parts.push(t('world3d.error', { status: err.status || '?' }));
    $('world3dStatus').textContent = parts.join(' · ');
    const slider = $('world3dCut');
    $('world3dCutValue').textContent = cut === null ? t('world3d.surface') : t('world3d.underground', { y: cut });
    slider.setAttribute('aria-valuetext', $('world3dCutValue').textContent);
  }

  function note() {
    let text = t('world3d.fresh');
    if (!info.atlas) text += ' ' + (info.building ? t('world3d.building') : t('world3d.flat'));
    $('world3dNote').textContent = text;
  }

  function setCut(v) {
    const next = v >= MAX_Y ? null : v;
    if (next === cut) return;
    cut = next;
    status();
    draw();
    clearTimeout(cutTimer);
    cutTimer = setTimeout(() => {
      for (const s of sections.values()) {
        if (s.state === 'empty' || s.state === 'error' || s.state === 'loading') continue;
        remesh(s);   // the worker asks for a new fetch when the window does not fit the cut (world3d-mesh.js needsNewWindow)
      }
    }, 150);
  }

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

  function bind() {
    const pointers = new Map();
    const point = (e) => { const r = canvas.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
    const pan = (dx, dy) => {
      const s = cam.dist / (canvas.clientHeight || 600) * 1.1;
      // right on screen = (cos yaw, -sin yaw) on the ground, up on screen = away from the camera = (-sin yaw, -cos yaw)
      const c = Math.cos(cam.yaw), n = Math.sin(cam.yaw), k = s / Math.sin(cam.pitch);
      cam.tx += -c * dx * s - n * dy * k;
      cam.tz += n * dx * s - c * dy * k;
      update();
      draw();
    };
    const rotate = (dx, dy) => {
      cam.yaw -= dx * 0.008;
      cam.pitch = Math.min(75, Math.max(50, cam.pitch * 180 / Math.PI + dy * 0.2)) * Math.PI / 180;
      draw();
    };
    const zoom = (f) => { cam.dist = Math.min(400, Math.max(24, cam.dist * f)); draw(); };
    canvas.addEventListener('contextmenu', (e) => e.preventDefault());
    canvas.addEventListener('pointerdown', (e) => {
      canvas.setPointerCapture(e.pointerId);
      pointers.set(e.pointerId, { p: point(e), rot: e.button === 2 || e.shiftKey });
    });
    canvas.addEventListener('pointermove', (e) => {
      const before = pointers.get(e.pointerId);
      if (!before) return;
      const now = point(e);
      if (pointers.size === 1) {
        if (before.rot) rotate(now.x - before.p.x, now.y - before.p.y); else pan(now.x - before.p.x, now.y - before.p.y);
      } else if (pointers.size === 2) {
        const other = [...pointers.entries()].find(([id]) => id !== e.pointerId)[1].p;
        const d0 = Math.hypot(before.p.x - other.x, before.p.y - other.y), d1 = Math.hypot(now.x - other.x, now.y - other.y);
        if (d0 > 0 && d1 > 0) zoom(d0 / d1);
      }
      before.p = now;
    });
    const end = (e) => pointers.delete(e.pointerId);
    canvas.addEventListener('pointerup', end);
    canvas.addEventListener('pointercancel', end);
    canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      const dy = e.deltaMode === 1 ? e.deltaY * 33 : e.deltaY;
      zoom(Math.min(2, Math.max(0.5, Math.exp(dy * 0.0015))));
    }, { passive: false });
    canvas.addEventListener('keydown', (e) => {
      const k = e.key;
      if (k === 'ArrowLeft') pan(40, 0); else if (k === 'ArrowRight') pan(-40, 0);
      else if (k === 'ArrowUp') pan(0, 40); else if (k === 'ArrowDown') pan(0, -40);
      else if (k === '+' || k === '=') zoom(0.8); else if (k === '-' || k === '_') zoom(1.25);
      else if (k === 'q' || k === 'Q') turn(1); else if (k === 'e' || k === 'E') turn(-1);
      else return;
      e.preventDefault();
    });
    const turn = (d) => { cam.yaw += d * Math.PI / 2; draw(); };
    $('btnWorld3dLeft').addEventListener('click', () => turn(1));
    $('btnWorld3dRight').addEventListener('click', () => turn(-1));
    $('btnWorld3dClose').addEventListener('click', () => $('world3dDialog').close());
    $('world3dDialog').addEventListener('close', close);
    $('world3dCut').addEventListener('input', (e) => setCut(Number(e.target.value)));
    canvas.addEventListener('webglcontextlost', (e) => {
      e.preventDefault();
      lost = true;
      $('world3dStatus').textContent = t('world3d.lost');
    });
    canvas.addEventListener('webglcontextrestored', () => {
      lost = false;
      try { setupGl(); } catch (err) { $('world3dStatus').textContent = t('world3d.noWebgl'); return; }
      for (const s of sections.values()) { s.mesh = null; if (s.state === 'ready') remesh(s); }
    });
    document.addEventListener('visibilitychange', () => { if (!document.hidden) draw(); });
    if (typeof ResizeObserver === 'function') new ResizeObserver(() => draw()).observe(canvas);
  }

  let bound = false;
  async function openView(o) {
    t = o.t || t;
    const dialog = $('world3dDialog');
    canvas = $('world3dCanvas');
    if (!bound) { bind(); bound = true; }
    if (!dialog.open) dialog.showModal();
    open = true;
    $('world3dNote').textContent = '';
    if (!gl) {
      gl = canvas.getContext('webgl2', { antialias: LIMITS.msaa, alpha: false, powerPreference: 'default' });
      if (!gl) { $('world3dStatus').textContent = t('world3d.noWebgl'); return; }
      try { setupGl(); } catch (e) { gl = null; $('world3dStatus').textContent = t('world3d.noWebgl') + ' (' + e.message + ')'; return; }
    }
    const r = await fetch('/api/world3d', { credentials: 'same-origin', cache: 'no-store' });
    info = await r.json();
    note();
    try { await loadAtlas(); } catch (e) { atlas = null; }
    if (!worker) {
      worker = new Worker('/world3d-worker.js');
      worker.addEventListener('message', onWorker);
    }
    worker.postMessage({ op: 'reset' });
    for (const s of sections.values()) freeMesh(s);
    sections.clear();
    if (atlas) setupGl();   // a fresh texture array for this atlas
    cam.tx = Math.floor(Number(o.x) || 0) + 0.5;
    cam.tz = Math.floor(Number(o.z) || 0) + 0.5;
    cam.placedY = o.y != null && Number.isFinite(Number(o.y));
    cam.ty = cam.placedY ? Number(o.y) : 64;
    cam.yaw = Math.PI / 4; cam.pitch = 60 * Math.PI / 180; cam.dist = phone ? 90 : 120;
    cut = null;
    $('world3dCut').value = String(MAX_Y);
    status();
    update();
    canvas.focus();
    draw();
  }

  function close() {
    open = false;
    if (worker) { worker.terminate(); worker = null; }
    for (const s of sections.values()) freeMesh(s);
    sections.clear();
  }

  // Ground height under the camera target follows the loaded data roughly: the target y is kept from the opening point.
  window.World3D = {
    open: (o) => { openView(o).catch((e) => { $('world3dStatus').textContent = t('world3d.error', { status: e && e.message ? e.message : '?' }); }); },
    // Diagnostics for the maintainer (console): loaded sections, faces, mesh times, and fps over n frames drawn back to back.
    stats: () => ({ sections: [...sections.values()].filter((s) => s.state === 'ready').length, faces: [...sections.values()].reduce((n, s) => n + (s.faces || 0), 0),
      meshMs: buildMs.slice(), lastFrameMs, atlasLayers: atlas ? atlas.slots.size : 0 }),
    // The current view as a PNG blob (drawn and read in the same task).
    capture: () => { if (!gl) return Promise.resolve(null); paint(); return new Promise((resolve) => canvas.toBlob(resolve, 'image/png')); },
    // Frames per second the scene could be drawn at: n frames back to back, each waited for (one pixel read back).
    fps: (n) => {
      if (!gl) return 0;
      const px = new Uint8Array(4), count = n || 60, t0 = performance.now();
      for (let i = 0; i < count; i++) { cam.yaw += 0.01; paint(); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); }
      cam.yaw -= 0.01 * count;
      draw();
      return Math.round(1000 * count / (performance.now() - t0));
    }
  };
})();
