// Static check of the panel UI (port of i18n\ui\denetle.js to the v3 names): ids, dictionary keys, inline style/event attributes.
// Usage: node check-ui.js <app\panel folder>
'use strict';
const fs = require('fs');
const path = require('path');
const K = process.argv[2];
const html = fs.readFileSync(path.join(K, 'index.html'), 'utf8');
const js = fs.readFileSync(path.join(K, 'panel.js'), 'utf8');
let errors = 0;
const fail = (m) => { errors++; console.log('ERROR:', m); };

// Extract the dictionary: evaluate the TEXTS object.
const start = js.indexOf('const TEXTS = {');
const end = js.indexOf('\n  let language = ');
if (start < 0 || end < 0) { console.log('ERROR: TEXTS / language anchors not found'); process.exit(1); }
const TEXTS = new Function(js.slice(start, end).replace('const TEXTS =', 'return'))();
const tr = Object.keys(TEXTS.tr), en = Object.keys(TEXTS.en);
for (const k of tr) if (!(k in TEXTS.en)) fail('missing in en: ' + k);
for (const k of en) if (!(k in TEXTS.tr)) fail('missing in tr: ' + k);
console.log('dictionary keys tr/en:', tr.length, en.length);
// Same placeholders in both languages (string values only)
for (const k of tr) {
  const a = TEXTS.tr[k], b = TEXTS.en[k];
  if (typeof a === 'string' && typeof b === 'string') {
    const pa = (a.match(/\{\w+\}/g) || []).sort().join(), pb = (b.match(/\{\w+\}/g) || []).sort().join();
    if (pa !== pb) fail('placeholders differ: ' + k + ' [' + pa + '] [' + pb + ']');
    if (a.split('**').length % 2 === 0 || b.split('**').length % 2 === 0) fail('unpaired **: ' + k);
  }
}
// HTML keys
const htmlKeys = [...html.matchAll(/data-(?:i18n(?:-rich|-placeholder|-title|-aria-label)?|notification)="([^"]+)"/g)].map((m) => m[1]);
for (const k of new Set(htmlKeys)) if (!(k in TEXTS.tr)) fail('HTML key not in dictionary: ' + k);
// JS t('...') keys
const jsKeys = [...js.slice(end).matchAll(/\bt\('([^']+)'/g)].map((m) => m[1]);
for (const k of new Set(jsKeys)) if (!k.endsWith('.') && !(k in TEXTS.tr)) fail('JS key not in dictionary: ' + k);
// Keys in the form t(cond ? 'a' : 'b'): every quoted string in the code that looks like a dictionary namespace
for (const m of js.slice(end).matchAll(/'([a-z]+\.[A-Za-z0-9.]+)'/g)) {
  const k = m[1];
  if (/^(serverPanelLanguage|sunucuPaneliDil|panel\.)/.test(k) || /\.(js|css|svg|html|json|png|zip)$/.test(k) || k.endsWith('.')) continue;
  jsKeys.push(k);
  if (!(k in TEXTS.tr)) fail('JS string not in dictionary: ' + k);
}
// Keys built from a prefix (values as the panel/server send them)
const prefixes = { 'status.name.': ['off', 'starting', 'running', 'stopping', 'orphaned', 'disconnected'], 'mode.': ['survival', 'creative', 'adventure'],
  'difficulty.': ['peaceful', 'easy', 'normal', 'hard'], 'dimension.': ['0', '1', '2'], 'releaseType.': ['stable', 'preview'],
  'internet.status.': ['off', 'starting', 'on', 'error'],   // tunnel state "connecting" is shown with internet.status.starting
  'geyser.problem.': ['transport', 'address', 'port', 'nxs'],   // Diagnostics.cs GeyserConfig.Warnings
  'rule.': ['showCoordinates', 'keepInventory', 'playersSleepingPercentage', 'doDayLightCycle', 'doWeatherCycle', 'doMobSpawning',
    'mobGriefing', 'pvp', 'doFireTick', 'tntExplodes', 'naturalRegeneration', 'doImmediateRespawn',
    // Java server rules (JAVA_RULES; doDaylightCycle uses the doDayLightCycle text)
    'doInsomnia', 'showDeathMessages', 'announceAdvancements', 'fallDamage', 'fireDamage', 'drowningDamage'] };
for (const [o, l] of Object.entries(prefixes)) for (const x of l) if (!((o + x) in TEXTS.tr)) fail('prefixed key missing: ' + o + x);
// Connection check (app\src\Diagnostics.cs Report): every item the panel can send has a title (diag.<id>), a text per status
// (diag.<id>.<status>) and a status label (diag.status.<status>); the summary has a text per overall result.
const diagFile = path.join(K, '..', 'src', 'Diagnostics.cs');
const diagKeys = [];
if (!fs.existsSync(diagFile)) fail('missing: ' + diagFile);
else {
  const items = [...fs.readFileSync(diagFile, 'utf8').matchAll(/Add\(items, "(\w+)", "(\w+)"/g)];
  if (items.length < 20) fail('connection check items not found in Diagnostics.cs');
  for (const m of items) diagKeys.push('diag.' + m[1], 'diag.' + m[1] + '.' + m[2], 'diag.status.' + m[2]);
  for (const o of ['ok', 'warn', 'fail']) diagKeys.push('diag.overall.' + o);
  for (const k of new Set(diagKeys)) if (!(k in TEXTS.tr)) fail('connection check key missing: ' + k);
  if (!/t\('diag\.fix\.' \+ x\.fix\)/.test(js)) fail('connection check fix buttons not found');
  // Fixes: every fix the panel can offer has a text (diag.fix.<fix>); network and firewall are posted only from the computer
  // (the fix line is data-local and the request is local-only on the panel side).
  const fixes = new Set([...fs.readFileSync(diagFile, 'utf8').matchAll(/Add\(items, "\w+", "\w+",[^\n]*, "(\w+)"\);/g)].map((m) => m[1]));
  if (!fixes.has('network') || !fixes.has('firewall')) fail('connection check fixes network / firewall not found');
  for (const x of fixes) { diagKeys.push('diag.fix.' + x); if (!(('diag.fix.' + x) in TEXTS.tr)) fail('connection check fix text missing: diag.fix.' + x); }
  if (!/<div[^>]*id="diagFix"[^>]*\sdata-local[\s>]/.test(html)) fail('connection fix button not local-only');
  if (!/action\('\/api\/diagnostics\/fix', \{ network: !!network, firewall \}\)/.test(js) || !/if \(!state\.local \|\| \(!network && !firewall\)/.test(js)) fail('connection fix not posted from the computer only');
}
// Unused keys (info)
const used = new Set([...htmlKeys, ...jsKeys, ...diagKeys]);
for (const [o, l] of Object.entries(prefixes)) for (const x of l) used.add(o + x);
const unused = tr.filter((k) => !used.has(k));
console.log('unused keys:', unused.join(', ') || '-');
// Ids
const ids = [...html.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]);
const count = {};
for (const i of ids) count[i] = (count[i] || 0) + 1;
for (const [i, n] of Object.entries(count)) if (n > 1) fail('duplicate id: ' + i);
const jsIds = new Set([...js.matchAll(/\$\('([^']+)'\)/g)].map((m) => m[1]));
for (const i of jsIds) if (!count[i]) fail('$() id not in HTML: ' + i);
const loopIds = [...js.matchAll(/for \(const id of \[([^\]]+)\]\)/g)].flatMap((m) => m[1].match(/'([^']+)'/g).map((x) => x.slice(1, -1)));
for (const i of loopIds) if (!count[i]) fail('loop id missing: ' + i);
console.log('$() id count:', jsIds.size, 'HTML ids:', ids.length);
// Server type (Bedrock / Java): Bedrock-only cards carry data-bedrock; quick commands whose Bedrock form is not valid on the
// Java server have a data-command-java variant; the switch and the Java setup card exist.
const tagOf = (id) => { const m = html.match(new RegExp('<[a-z]+[^>]*\\sid="' + id + '"[^>]*>')); return m ? m[0] : ''; };
for (const id of ['cardInternet', 'cardPacks', 'importWorld']) if (!/\sdata-bedrock[\s>]/.test(tagOf(id))) fail('Bedrock-only part without data-bedrock: ' + id);
// The world map, its settings and the 3D view work for Java worlds too.
for (const id of ['cardMap', 'rowMinimap', 'rowMinimapInterval', 'noteMinimap', 'rowWorld3dPack', 'noteWorld3dAtlas', 'noteWorld3dPack']) if (/\sdata-bedrock[\s>]/.test(tagOf(id))) fail('map part hidden for Java (data-bedrock): ' + id);
if (/s\.view3d\.classList\.toggle\('hidden', !\(!isJava\(\)/.test(js)) fail('3D view button hidden for Java');
for (const id of ['cardJavaSetup', 'allowlistOnlineMode', 'rowPvp']) if (!/\sdata-java[\s>]/.test(tagOf(id))) fail('Java-only part without data-java: ' + id);
for (const id of ['editionSwitch', 'btnEditionBedrock', 'btnEditionJava', 'formJavaSetup', 'javaEula', 'javaMemory', 'btnJavaInstall']) if (!tagOf(id)) fail('missing: ' + id);
for (const m of html.matchAll(/<button[^>]*\sdata-command="([^"]*)"[^>]*>/g)) {
  if (/time set (sunrise|sunset)|effect @/.test(m[1]) && !/\sdata-command-java="[^"]+"/.test(m[0])) fail('quick command without a Java form: ' + m[1]);
}
for (const m of html.matchAll(/\sdata-command-java="([^"]*)"/g)) if (/sunrise|sunset|effect @/.test(m[1])) fail('Bedrock syntax in data-command-java: ' + m[1]);
if (!/href="https:\/\/aka\.ms\/MinecraftEULA"/.test(html)) fail('EULA link missing');
// Bedrock players on the Java server (Geyser): a Java-only card whose switch and update button work only on the computer; Floodgate
// names are accepted in the allow-list and commands only through the prefix the panel reports.
for (const id of ['cardGeyser', 'allowlistGeyser']) if (!/\sdata-java[\s>]/.test(tagOf(id))) fail('Java-only part without data-java: ' + id);
if (!/role="switch"/.test(tagOf('geyserEnabled'))) fail('Geyser switch missing');
if (!/<div[^>]*id="geyserButtons"[^>]*\sdata-local[\s>]/.test(html)) fail('Geyser update button not local-only');
if (!/action\('\/api\/java\/geyser', \{ on \}\)/.test(js)) fail('Geyser switch does not post /api/java/geyser');
// Backup folders: the detected sync folders are fetched only on the server computer, inside the local-only backup folder editor.
if (!/<div[^>]*class="full backup-folders"[^>]*\sdata-local[\s>][\s\S]*?id="syncFolderList"/.test(html)) fail('sync folder checklist not inside the local-only editor');
if (!/if \(state\.local && !state\.syncFolders\) await loadSyncFolders\(\);/.test(js)) fail('sync folders not loaded only on the server computer');
if (!/apiGet\('\/api\/backup-folders\/detect'\)/.test(js)) fail('sync folders not fetched from /api/backup-folders/detect');
// Cloud accounts: buttons only on the server computer; the sign-in link opens without an opener; phones never get the account.
if (!/if \(state\.local && c\.available\) parts\.push\(button\(t\('cloud\.signIn'\)/.test(js)) fail('cloud sign-in button not local-only');
if (!/if \(state\.local\) \{\s*if \(c\.enabled\) parts\.push\(button\(t\('cloud\.uploadNow'\)/.test(js)) fail('cloud account buttons not local-only');
if (!/target: '_blank', rel: 'noopener noreferrer'/.test(js)) fail('sign-in link without noopener');
if (!/const commandNameOk = \(name\) => safeName\(name\) && \(!isJava\(\) \|\| javaNameOk\(name\)\)/.test(js) || !/isJava\(\) \? !javaNameOk\(name\)/.test(js)) fail('Floodgate names not handled in commands / allow-list');
if (!/s\.bedrock\.classList\.toggle\('hidden', !\(isJava\(\) && o\.bedrock\)\)/.test(js)) fail('Bedrock badge for online players missing');
// "Add to Minecraft": the minecraft:// link is built only by joinLink, the Geyser warnings come from the panel's list.
if (!/'minecraft:\/\/\?addExternalServer=' \+ encodeURIComponent\(clean\) \+ '\|' \+ ip \+ ':' \+ port/.test(js)) fail('join link not built by joinLink');
if ((js.match(/'minecraft:\/\//g) || []).length !== 1) fail('minecraft:// link built outside joinLink');
if (!/const GEYSER_PROBLEMS = \['transport', 'address', 'port', 'nxs'\];/.test(js)) fail('Geyser problem codes missing');
for (const m of fs.readFileSync(diagFile, 'utf8').matchAll(/g\.Warnings\.Add\("(\w+)"\)/g)) if (!(('geyser.problem.' + m[1]) in TEXTS.tr)) fail('Geyser problem text missing: ' + m[1]);
if (!/<a[^>]*id="joinLink"/.test(html)) fail('join link missing');
console.log('server type parts checked');
// Inline styles and events
if (/\sstyle\s*=/.test(html)) fail('style= present');
if (/\son[a-z]+\s*=/i.test(html)) fail('on*= present');
if (/<script(?![^>]*\bsrc=)/.test(html)) fail('inline script');
if (/<style/.test(html)) fail('inline style');
if (/\.style\.|setAttribute\('style'|innerHTML|insertAdjacentHTML/.test(js)) fail('JS style/innerHTML');
// 3D view scripts (strict CSP: same-origin worker, no blob:/data: workers, no eval, no inline handlers or styles, no HTML strings)
const w3 = ['world3d-mesh.js', 'world3d-worker.js', 'world3d.js'];
for (const f of w3) {
  const p = path.join(K, f);
  if (!fs.existsSync(p)) { if (f !== 'world3d.js' || /world3d\.js/.test(html)) fail('missing: ' + f); continue; }
  const src = fs.readFileSync(p, 'utf8');
  const code = src.replace(/^\s*\/\/.*$/gm, '');
  if (/blob:|data:text|createObjectURL/.test(code)) fail(f + ': blob:/data: URL');
  if (/\beval\s*\(|new\s+Function\b|\bFunction\s*\(/.test(code)) fail(f + ': eval / new Function');
  if (/setTimeout\s*\(\s*['"`]|setInterval\s*\(\s*['"`]/.test(code)) fail(f + ': string timer');
  if (/\.style\.|setAttribute\(\s*['"](style|on[a-z]+)['"]|innerHTML|outerHTML|insertAdjacentHTML|document\.write/.test(code)) fail(f + ': inline style/handler or HTML string');
  if (/\son[a-z]+\s*=\s*["']/.test(code)) fail(f + ': inline handler attribute');
  if (/WebAssembly/.test(code)) fail(f + ': wasm');
  for (const m of code.matchAll(/importScripts\(([^)]*)\)/g)) if (m[1].trim() !== "'/world3d-mesh.js'") fail(f + ': importScripts ' + m[1]);
  for (const m of code.matchAll(/new\s+Worker\(([^),]*)/g)) if (m[1].trim() !== "'/world3d-worker.js'") fail(f + ': Worker ' + m[1]);
  for (const m of code.matchAll(/fetch\(\s*([^,)]*)/g)) if (!/^'\/api\/world3d/.test(m[1].trim())) fail(f + ': fetch outside /api/world3d: ' + m[1]);
  if (/https?:\/\//.test(code)) fail(f + ': absolute URL');
  if (f === 'world3d.js') {
    for (const m of code.matchAll(/\$\('([^']+)'\)/g)) if (!count[m[1]]) fail(f + ': $() id not in HTML: ' + m[1]);
    for (const m of code.matchAll(/\bt\('([^']+)'/g)) if (!(m[1] in TEXTS.tr)) fail(f + ': key not in dictionary: ' + m[1]);
  }
}
console.log('3D view scripts checked');
console.log(errors ? 'ERROR COUNT ' + errors : 'ALL CHECKS PASSED');
process.exit(errors ? 1 : 0);
