// Tests of the colour themes: app\panel\theme.js (choice, stored per device, system light/dark, browser colour, "themechange")
// run against a small stand-in for the browser, and app\panel\panel.css (every theme has its colours, nothing follows
// prefers-color-scheme directly any more, the dark sets hang on data-scheme) and index.html (theme.js loads in <head>).
// Usage: node test-theme.js <app\panel folder>
'use strict';
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const dir = process.argv[2];
const code = fs.readFileSync(path.join(dir, 'theme.js'), 'utf8');
const css = fs.readFileSync(path.join(dir, 'panel.css'), 'utf8').replace(/\r\n/g, '\n');
const html = fs.readFileSync(path.join(dir, 'index.html'), 'utf8').replace(/\r\n/g, '\n');

let good = 0, bad = 0;
function test(name, f) {
  try { f(); good++; console.log('PASS  ' + name); } catch (e) { bad++; console.log('FAIL  ' + name + ': ' + (e && e.message)); }
}

// A page with theme.js loaded: { window, root, meta, events, media, store, storage(event) }.
function page(opts) {
  opts = opts || {};
  const attrs = {};
  const root = { getAttribute: (k) => (k in attrs ? attrs[k] : null), setAttribute: (k, v) => { attrs[k] = String(v); }, attrs };
  const meta = { content: '#2e7d32', setAttribute(k, v) { if (k === 'content') this.content = v; } };
  const events = [];
  const docListeners = {};
  const media = { matches: !!opts.dark, listeners: [], addEventListener(type, f) { this.listeners.push(f); } };
  const store = Object.assign({}, opts.stored || {});
  const localStorage = opts.noStorage
    ? { getItem() { throw new Error('denied'); }, setItem() { throw new Error('denied'); }, removeItem() { throw new Error('denied'); } }
    : { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); }, removeItem: (k) => { delete store[k]; } };
  const winListeners = {};
  const document = {
    documentElement: root,
    querySelector: (s) => (s === 'meta[name="theme-color"]' ? meta : null),
    addEventListener: (t, f) => { (docListeners[t] = docListeners[t] || []).push(f); },
    dispatchEvent: (e) => { events.push(e.type); (docListeners[e.type] || []).forEach((f) => f(e)); return true; }
  };
  class Event { constructor(type) { this.type = type; } }
  const window = {
    matchMedia: (q) => { assert.strictEqual(q, '(prefers-color-scheme: dark)'); return media; },
    addEventListener: (t, f) => { (winListeners[t] = winListeners[t] || []).push(f); }
  };
  const ctx = vm.createContext({ window, document, localStorage, Event });
  vm.runInContext(code, ctx);
  return {
    window, root, meta, events, media, store,
    flipSystem(dark) { media.matches = dark; media.listeners.forEach((f) => f()); },
    storage(key) { (winListeners.storage || []).forEach((f) => f({ key })); }
  };
}

test('auto follows the system: light', () => {
  const p = page();
  assert.strictEqual(p.root.attrs['data-theme'], 'light');
  assert.strictEqual(p.root.attrs['data-scheme'], 'light');
  assert.strictEqual(p.window.panelTheme.get(), 'auto');
  assert.deepStrictEqual(p.events, ['themechange']);
});

test('auto follows the system: dark, and switches when the system does', () => {
  const p = page({ dark: true });
  assert.strictEqual(p.root.attrs['data-theme'], 'dark');
  assert.strictEqual(p.meta.content, '#161b18');
  p.flipSystem(false);
  assert.strictEqual(p.root.attrs['data-theme'], 'light');
  assert.strictEqual(p.events.length, 2);
});

test('a chosen theme is stored, applied with its scheme and browser colour, and ignores the system', () => {
  const p = page();
  p.window.panelTheme.set('nether');
  assert.strictEqual(p.store.serverPanelTheme, 'nether');
  assert.strictEqual(p.root.attrs['data-theme'], 'nether');
  assert.strictEqual(p.root.attrs['data-scheme'], 'dark');
  assert.strictEqual(p.meta.content, '#221110');
  assert.strictEqual(p.window.panelTheme.get(), 'nether');
  p.flipSystem(true);
  assert.strictEqual(p.root.attrs['data-theme'], 'nether');
  p.window.panelTheme.set('grass');
  assert.strictEqual(p.root.attrs['data-scheme'], 'light');
  p.window.panelTheme.set('end');
  assert.strictEqual(p.root.attrs['data-scheme'], 'dark');
});

test('a stored theme is used on the next visit; "auto" removes it', () => {
  const p = page({ stored: { serverPanelTheme: 'end' } });
  assert.strictEqual(p.root.attrs['data-theme'], 'end');
  p.window.panelTheme.set('auto');
  assert.ok(!('serverPanelTheme' in p.store));
  assert.strictEqual(p.root.attrs['data-theme'], 'light');
});

test('unknown stored or chosen values mean auto', () => {
  const p = page({ stored: { serverPanelTheme: 'rainbow' }, dark: true });
  assert.strictEqual(p.root.attrs['data-theme'], 'dark');
  assert.strictEqual(p.window.panelTheme.get(), 'auto');
  p.window.panelTheme.set('__proto__');
  assert.strictEqual(p.window.panelTheme.get(), 'auto');
  assert.ok(!('serverPanelTheme' in p.store));
});

test('without localStorage the choice still applies to the page', () => {
  const p = page({ noStorage: true });
  assert.strictEqual(p.root.attrs['data-theme'], 'light');
  p.window.panelTheme.set('grass');
  assert.strictEqual(p.root.attrs['data-theme'], 'grass');
  assert.strictEqual(p.window.panelTheme.get(), 'grass');
});

test('another tab changing the theme is followed; no event when nothing changes', () => {
  const p = page();
  p.store.serverPanelTheme = 'nether';
  p.storage('serverPanelTheme');
  assert.strictEqual(p.root.attrs['data-theme'], 'nether');
  const n = p.events.length;
  p.storage('serverPanelTheme');
  p.storage('other');
  assert.strictEqual(p.events.length, n);
});

test('the theme list matches the CSS: every named theme has its block, dark sets hang on data-scheme', () => {
  const p = page();
  const names = p.window.panelTheme.names;
  assert.strictEqual(JSON.stringify(names.slice(0, 3)), '["auto","light","dark"]');
  for (const n of names.slice(3)) assert.ok(css.includes(':root[data-theme="' + n + '"] {'), 'no CSS block for ' + n);
  assert.ok(!css.includes('prefers-color-scheme'), 'panel.css still uses prefers-color-scheme');
  assert.ok((css.match(/:root\[data-scheme="dark"\] \{/g) || []).length >= 2, 'dark colour sets on data-scheme');
  // Every variable a theme sets exists in the base set.
  const base = css.slice(css.indexOf(':root {'), css.indexOf('}', css.indexOf(':root {')));
  for (const n of names.slice(3)) {
    const start = css.indexOf(':root[data-theme="' + n + '"] {');
    const block = css.slice(start, css.indexOf('}', start));
    for (const m of block.matchAll(/(--[a-z-]+):/g)) assert.ok(base.includes(m[1] + ':'), n + ' sets an unknown variable ' + m[1]);
  }
});

test('index.html loads theme.js in <head>, before the style sheet', () => {
  const head = html.slice(0, html.indexOf('</head>'));
  const s = head.indexOf('<script src="/theme.js"></script>'), c = head.indexOf('<link rel="stylesheet" href="/panel.css">');
  assert.ok(s > 0 && c > s, 'theme.js must be in <head> before panel.css');
  assert.ok(html.includes('id="selectTheme"'), 'theme choice in the page');
});

console.log('THEME RESULT good=' + good + ' bad=' + bad);
console.log(bad ? 'THEME TESTS FAILED' : 'ALL THEME TESTS PASSED');
process.exit(bad ? 1 : 0);
