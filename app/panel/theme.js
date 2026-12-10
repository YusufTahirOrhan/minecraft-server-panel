// Colour theme of this device, kept in localStorage ("serverPanelTheme"): auto (follows the system's light/dark setting), light,
// dark, or one of the Minecraft-style themes (grass, nether, end). Loaded in <head> before the page is drawn, so it never flashes
// in the wrong colours. Sets <html data-theme> (the theme) and data-scheme (light or dark, the base colours the theme builds on;
// panel.css) and the browser's theme colour, and dispatches "themechange" on document when the theme changes. panel.js offers
// the choice (window.panelTheme).
(function () {
  'use strict';
  var KEY = 'serverPanelTheme';
  // theme -> [scheme, browser bar colour]
  var THEMES = {
    light: ['light', '#2e7d32'],
    dark: ['dark', '#161b18'],
    grass: ['light', '#3b7520'],
    nether: ['dark', '#221110'],
    end: ['dark', '#17142a']
  };
  var media = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
  var unsaved = null;   // the choice made in this page when localStorage could not keep it

  function known(v) { return v === 'auto' || Object.prototype.hasOwnProperty.call(THEMES, v); }

  function stored() {
    var v = null;
    try { v = localStorage.getItem(KEY); } catch (e) { /* not available: follow the system */ }
    return v && v !== 'auto' && known(v) ? v : 'auto';
  }

  function choice() { return unsaved || stored(); }

  function apply() {
    var c = choice();
    var theme = c === 'auto' ? (media && media.matches ? 'dark' : 'light') : c;
    var root = document.documentElement;
    if (root.getAttribute('data-theme') === theme) return;
    root.setAttribute('data-theme', theme);
    root.setAttribute('data-scheme', THEMES[theme][0]);
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', THEMES[theme][1]);
    var e;
    try { e = new Event('themechange'); } catch (x) { e = document.createEvent('Event'); e.initEvent('themechange', false, false); }
    document.dispatchEvent(e);
  }

  window.panelTheme = {
    names: ['auto', 'light', 'dark', 'grass', 'nether', 'end'],
    get: choice,
    set: function (v) {
      if (!known(v)) v = 'auto';
      try {
        if (v === 'auto') localStorage.removeItem(KEY);
        else localStorage.setItem(KEY, v);
      } catch (e) { /* not stored: kept below until the page is reloaded */ }
      unsaved = stored() === v ? null : v;
      apply();
    }
  };

  if (media) {
    if (media.addEventListener) media.addEventListener('change', apply);
    else if (media.addListener) media.addListener(apply);
  }
  // Another tab of the panel changed the theme.
  window.addEventListener('storage', function (e) { if (e.key === KEY) { unsaved = null; apply(); } });
  apply();
})();
