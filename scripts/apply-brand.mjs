#!/usr/bin/env node
/* =====================================================================
 * apply-brand.mjs — applies a restaurant's brand.json to a cloned site.
 *
 * What it does (all idempotent — safe to re-run after editing brand.json
 * or changing a color / phone / URL):
 *   1. normalizes brand.json and regenerates brand.js + brand.css
 *      (--b-* tokens + shared admin dashboard tokens)
 *   2. rewrites the brand name, title, APK download names, WhatsApp text,
 *      theme color and localStorage namespaces in index.html, table.html
 *      and admin/*
 *   3. patches supabase/seed.sql settings (whatsapp, currency, order prefix)
 *      and regenerates supabase/install.sql + supabase/dine-in.sql
 *   4. rewrites the Android apps (package ids, app labels, URLs, Supabase
 *      keys, app name, colors, UA) + desktop-app (package.json, config, icon)
 *   5. optional: installs a logo (--logo) and an icon (--icon) and
 *      regenerates favicon / apple-touch-icon / launcher icons
 *
 * Usage (from anywhere):
 *   node scripts/apply-brand.mjs --dir restaurants/smile-food
 *   node scripts/apply-brand.mjs --dir restaurants/smile-food --logo logo.png --icon icon.png
 *   node scripts/apply-brand.mjs --dir template                 # re-apply template defaults
 *   node scripts/apply-brand.mjs --dir <clone> --name "New Name" --site-url https://... \
 *        --supabase-url https://xxx.supabase.co --supabase-key sb_publishable_...
 * ===================================================================== */
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
function arg(name, def = '') {
  const i = args.indexOf('--' + name);
  if (i < 0) return def;
  const v = args[i + 1];
  return (v === undefined || v.startsWith('--')) ? true : v;
}
function flag(name) { return args.includes('--' + name); }

const DEFAULT_COLORS = {
  primary: '#8f1d2c', primaryDark: '#64101c', primaryDeep: '#4b0b13', primarySoft: '#a82435',
  accent: '#f0b400', accentLight: '#ffd23f', orange: '#ee6f2d', orangeDark: '#b8470c',
  cream: '#fbf6ee', paper: '#fffdf9', ink: '#2a1a17', muted: '#7a6860', line: '#ead9c3'
};
const BRAND_CSS_COLORS = [
  ['primary', '--b-primary'], ['primaryDark', '--b-primary-dark'], ['primaryDeep', '--b-primary-deep'], ['primarySoft', '--b-primary-soft'],
  ['accent', '--b-accent'], ['accentLight', '--b-accent-light'], ['orange', '--b-orange'], ['orangeDark', '--b-orange-dark'],
  ['cream', '--b-cream'], ['paper', '--b-paper'], ['ink', '--b-ink'], ['muted', '--b-muted'], ['line', '--b-line']
];
const ADMIN_TOKENS = {
  '--cr': '--b-primary', '--cr2': '--b-primary-dark', '--ye': '--b-accent', '--or': '--b-orange',
  '--bg': '--b-cream', '--card': '--b-paper', '--ink': '--b-ink', '--mu': '--b-muted', '--ln': '--b-line'
};

const dir = path.resolve(String(arg('dir', process.cwd())));
if (!fs.existsSync(path.join(dir, 'brand.json'))) {
  console.error('brand.json not found in ' + dir + ' (pass --dir <site folder>)');
  process.exit(1);
}
const warnings = [];
function warn(msg) { warnings.push(msg); console.warn('  ! ' + msg); }

/* ---------------- small helpers ---------------- */
const rd = (rel) => fs.readFileSync(path.join(dir, rel), 'utf8');
function wr(rel, s) { fs.writeFileSync(path.join(dir, rel), s); }
function edit(rel, fn) {
  const f = path.join(dir, rel);
  if (!fs.existsSync(f)) { warn('missing file: ' + rel); return false; }
  const before = fs.readFileSync(f, 'utf8');
  const after = fn(before);
  if (after !== before) fs.writeFileSync(f, after);
  return true;
}
const escRe = (s) => String(s).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const jsq = (s) => String(s).replace(/\\/g, '\\\\').replace(/'/g, "\\'");
const jsdq = (s) => JSON.stringify(String(s));                       // JS/JSON double-quoted literal
const javaStr = (s) => String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"');
const htmlEsc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const trimmed = (v) => String(v == null ? '' : v).trim();
const stripSlash = (u) => String(u || '').trim().replace(/\/+$/, '');
const normHex = (h, fb) => {
  let v = trimmed(h);
  if (!v) return fb;
  if (!v.startsWith('#')) v = '#' + v;
  if (/^#[0-9a-fA-F]{3}$/.test(v)) v = '#' + v[1] + v[1] + v[2] + v[2] + v[3] + v[3];
  if (!/^#[0-9a-fA-F]{6}$/.test(v)) return fb;
  return v.toLowerCase();
};
const pascal = (name) => String(name).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^A-Za-z0-9]+/g, ' ').trim().split(/\s+/).filter(Boolean).map((w) => w[0].toUpperCase() + w.slice(1)).join('') || 'Restaurant';
const initials = (name) => {
  const words = String(name).normalize('NFD').replace(/[\u0300-\u036f]/g, '').split(/[^A-Za-z0-9]+/).filter(Boolean);
  let ini = words.slice(0, 4).map((w) => w[0]).join('').toUpperCase();
  if (!ini) ini = 'R';
  return ini;
};
function which(cmd) {
  const r = spawnSync(cmd, ['-version'], { stdio: 'ignore' });
  return r.status === 0;
}
const FFMPEG = (() => {
  if (process.env.FFMPEG && fs.existsSync(process.env.FFMPEG)) return process.env.FFMPEG;
  if (spawnSync('ffmpeg', ['-version'], { stdio: 'ignore' }).status === 0) return 'ffmpeg';
  const link = path.join(process.env.LOCALAPPDATA || '', 'Microsoft', 'WinGet', 'Links', 'ffmpeg.exe');
  if (fs.existsSync(link)) return link;
  return '';
})();
function pwshRun(script, scriptArgs) {
  for (const exe of ['pwsh', 'powershell']) {
    const r = spawnSync(exe, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...scriptArgs], { encoding: 'utf8' });
    if (r.error && r.error.code === 'ENOENT') continue;
    if (r.status !== 0) throw new Error((exe + ' ' + path.basename(script) + ' failed: ' + (r.stderr || r.stdout || '').slice(0, 600)));
    return r.stdout || '';
  }
  throw new Error('PowerShell (pwsh/powershell) not found - needed for icon generation');
}

/* =====================================================================
 * 1. brand.json: merge CLI overrides, normalize, derive ids
 * ===================================================================== */
console.log('apply-brand: ' + dir);
let brand = JSON.parse(rd('brand.json'));

// --brand-json <file>: use another brand.json as base (merged over the current one)
const baseFile = arg('brand-json');
if (baseFile) {
  const bf = path.resolve(String(baseFile));
  if (!fs.existsSync(bf)) { console.error('brand json not found: ' + bf); process.exit(1); }
  brand = Object.assign({}, brand, JSON.parse(fs.readFileSync(bf, 'utf8')));
}

// phones previously applied to this clone (used to find-and-replace old numbers when phones change)
const prevPhones = (Array.isArray(brand._appliedPhones) && brand._appliedPhones.length ? brand._appliedPhones : ['0600000000', '0600000001']).map(String);

const cliSlug = arg('slug'); if (cliSlug) brand.slug = cliSlug;
const cliName = arg('name'); if (cliName) brand.name = cliName;
const cliSite = arg('site-url'); if (cliSite) brand.siteUrl = cliSite;
const cliSbUrl = arg('supabase-url'); const cliSbKey = arg('supabase-key');
const cliPrefix = arg('order-prefix'); const cliCurrency = arg('currency');
const cliWhatsapp = arg('whatsapp'); const cliPhones = arg('phones');
const cliTagEn = arg('tagline-en'); const cliTagFr = arg('tagline-fr'); const cliTagAr = arg('tagline-ar');

brand.name = trimmed(brand.name) || 'My Restaurant';
let slug = trimmed(brand.slug).toLowerCase().replace(/[^a-z0-9-]+/g, '-').replace(/^-+|-+$/g, '');
if (!slug) slug = 'restaurant';
brand.slug = slug;
const name = brand.name;
const namePascal = pascal(name);
const slugKey = slug.replace(/-/g, '_');

brand.namePascal = namePascal;

// taglines
brand.tagline = brand.tagline || {};
if (cliTagEn) brand.tagline.en = cliTagEn;
if (cliTagFr) brand.tagline.fr = cliTagFr;
if (cliTagAr) brand.tagline.ar = cliTagAr;
brand.tagline.en = trimmed(brand.tagline.en) || 'Good food, made with care';
brand.tagline.fr = trimmed(brand.tagline.fr) || 'Une cuisine généreuse, préparée avec soin';
brand.tagline.ar = trimmed(brand.tagline.ar) || 'طعام لذيذ يُحضَّر بعناية';

// URLs
brand.siteUrl = stripSlash(brand.siteUrl) || 'https://example.com';
if (!/^https?:\/\//i.test(brand.siteUrl)) { warn('siteUrl has no http(s):// - prefixing https://'); brand.siteUrl = 'https://' + brand.siteUrl; }
let siteUrl = brand.siteUrl;
const siteHost = (() => { try { return new URL(siteUrl).hostname; } catch (e) { return siteUrl.replace(/^https?:\/\//i, '').split('/')[0]; } })();

// supabase
brand.supabase = brand.supabase || {};
if (cliSbUrl) brand.supabase.url = trimmed(cliSbUrl);
if (cliSbKey) brand.supabase.key = trimmed(cliSbKey);
brand.supabase.url = stripSlash(brand.supabase.url) || 'http://localhost:54321';
brand.supabase.key = trimmed(brand.supabase.key) || 'mock-anon-key';

// order prefix / currency / phones
if (cliPrefix) brand.orderPrefix = cliPrefix;
let prefix = trimmed(brand.orderPrefix).toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);
if (!prefix) prefix = initials(name).replace(/[^A-Z0-9]/g, '').slice(0, 4) || 'ORD';
brand.orderPrefix = prefix;
if (cliCurrency) brand.currency = cliCurrency;
brand.currency = trimmed(brand.currency) || 'DA';

if (cliPhones) brand.phones = String(cliPhones).split(/[,;\s]+/).filter(Boolean);
if (!Array.isArray(brand.phones) || !brand.phones.length) brand.phones = ['0600000000'];
brand.phones = brand.phones.map((p) => String(p).replace(/[^\d+]/g, '')).filter(Boolean);
if (!brand.phones.length) brand.phones = ['0600000000'];
if (cliWhatsapp) brand.whatsapp = cliWhatsapp;
brand.whatsapp = String(brand.whatsapp || '').replace(/\D/g, '') || ('213' + brand.phones[0].replace(/^0/, ''));
brand._appliedPhones = brand.phones.slice();

// colors
brand.colors = brand.colors || {};
for (const k of Object.keys(DEFAULT_COLORS)) brand.colors[k] = normHex(brand.colors[k], DEFAULT_COLORS[k]);
const C = brand.colors;

// Replaces every phone number previously applied to the site (template defaults 0600000000 /
// 0600000001, or the numbers from the last run stored in brand.json._appliedPhones) with the
// new brand.phones, keeping the 1st number -> phones[0], 2nd -> phones[1], etc.
function replacePhones(s) {
  const map = new Map();
  const add = (from, to) => { if (from && !map.has(from)) map.set(from, to); };
  prevPhones.forEach((p, i) => add(p, brand.phones[i] || brand.phones[0]));
  add('0600000000', brand.phones[0]);
  add('0600000001', brand.phones[1] || brand.phones[0]);
  const pairs = [...map.entries()].sort((a, b) => b[0].length - a[0].length);
  for (const [from, to] of pairs) {
    if (from === to) continue;
    s = s.replace(new RegExp('(?<!\\d)' + escRe(from) + '(?!\\d)', 'g'), () => to);
  }
  return s;
}

// features
brand.features = Object.assign({ delivery: true, pickup: true, dineIn: true, dineInAutoApprove: false }, brand.features || {});

// android ids
brand.android = brand.android || {};
let pkgBase = trimmed(brand.android.packageBase).toLowerCase();
if (cliSlug || !pkgBase || !/^[a-z][a-z0-9]*(\.[a-z][a-z0-9_]*)+$/.test(pkgBase)) pkgBase = 'dz.' + (slug.replace(/-/g, '') || 'restaurant');
if (!/^[a-z][a-z0-9]*(\.[a-z][a-z0-9_]*)+$/.test(pkgBase)) { warn('android.packageBase "' + pkgBase + '" is not a valid Android package prefix - using dz.' + slug.replace(/-/g, '')); pkgBase = 'dz.' + (slug.replace(/-/g, '') || 'restaurant'); }
brand.android.packageBase = pkgBase;
const PKG = { customer: pkgBase + '.app', admin: pkgBase + '.admin', table: pkgBase + '.table' };

// desktop ids
brand.desktop = Object.assign({}, brand.desktop || {});
if (cliSlug || !trimmed(brand.desktop.appId) || brand.desktop.appId === 'dz.restaurantplatform.dashboard') brand.desktop.appId = pkgBase + '.dashboard';
if (!trimmed(brand.desktop.productName) || ((cliSlug || cliName) && brand.desktop.productName === 'My Restaurant Dashboard')) brand.desktop.productName = name + ' Dashboard';
brand.desktop.appId = trimmed(brand.desktop.appId) || (pkgBase + '.dashboard');
brand.desktop.productName = trimmed(brand.desktop.productName) || (name + ' Dashboard');

// logo (may be replaced by --logo further down)
brand.logo = Object.assign({ wide: 'img/logo.webp', icon: 'favicon.png' }, brand.logo || {});
if (!fs.existsSync(path.join(dir, brand.logo.wide))) brand.logo.wide = 'img/logo.webp';

fs.writeFileSync(path.join(dir, 'brand.json'), JSON.stringify(brand, null, 2) + '\n');

/* =====================================================================
 * logo & icon (installed before brand.js/css are generated)
 * ===================================================================== */
const logoArg = arg('logo');
if (logoArg && logoArg !== true) {
  const src = path.resolve(String(logoArg));
  if (!fs.existsSync(src)) { console.error('logo not found: ' + src); process.exit(1); }
  const ext = path.extname(src).toLowerCase();
  const imgDir = path.join(dir, 'img');
  fs.mkdirSync(imgDir, { recursive: true });
  for (const old of fs.readdirSync(imgDir)) if (/^logo(-440)?\.(webp|png|jpe?g)$/i.test(old)) fs.unlinkSync(path.join(imgDir, old));
  let wide = 'img/logo.webp';
  if (ext === '.webp') {
    fs.copyFileSync(src, path.join(imgDir, 'logo.webp'));
  } else if (FFMPEG) {
    let r = spawnSync(FFMPEG, ['-hide_banner', '-loglevel', 'error', '-y', '-i', src, '-c:v', 'libwebp', '-q:v', '82', path.join(imgDir, 'logo.webp')], { encoding: 'utf8' });
    if (r.status !== 0) { warn('ffmpeg logo conversion failed (' + (r.stderr || '').slice(0, 120) + ') - copying as img/logo' + ext); fs.copyFileSync(src, path.join(imgDir, 'logo' + ext)); wide = 'img/logo' + ext; }
    else spawnSync(FFMPEG, ['-hide_banner', '-loglevel', 'error', '-y', '-i', src, '-vf', 'scale=440:-1', '-c:v', 'libwebp', '-q:v', '82', path.join(imgDir, 'logo-440.webp')], { stdio: 'ignore' });
  } else {
    fs.copyFileSync(src, path.join(imgDir, 'logo' + ext)); wide = 'img/logo' + ext;
    warn('ffmpeg not found - logo copied as ' + wide + ' (install ffmpeg to get WebP)');
  }
  brand.logo.wide = wide;
  brand.logo.icon = 'favicon.png';
  fs.writeFileSync(path.join(dir, 'brand.json'), JSON.stringify(brand, null, 2) + '\n');
  console.log('  logo installed -> ' + wide);
}
// make sure the static pages point to brand.logo.wide when it is not the default webp (e.g. png fallback)
if (brand.logo.wide !== 'img/logo.webp') {
  for (const rel of ['index.html', 'table.html']) edit(rel, (s) => s.split('img/logo.webp').join(brand.logo.wide));
}

const iconArg = arg('icon');
let iconInstalled = false;
if (iconArg && iconArg !== true) {
  const src = path.resolve(String(iconArg));
  if (!fs.existsSync(src)) { console.error('icon not found: ' + src); process.exit(1); }
  for (const app of ['customer-app', 'admin-app', 'table-app']) {
    const toolsDir = path.join(dir, 'apps', app, 'tools');
    fs.mkdirSync(toolsDir, { recursive: true });
    fs.copyFileSync(src, path.join(toolsDir, 'icon-source.png'));
  }
  fs.mkdirSync(path.join(dir, 'desktop-app', 'tools'), { recursive: true });
  fs.copyFileSync(src, path.join(dir, 'desktop-app', 'tools', 'icon.png'));
  iconInstalled = true;
  console.log('  icon source installed into the 3 apps + desktop-app');
}
if (!flag('skip-icons')) {
  for (const app of ['customer-app', 'admin-app', 'table-app']) {
    const script = path.join(dir, 'apps', app, 'tools', 'make-icons.ps1');
    const source = path.join(dir, 'apps', app, 'tools', 'icon-source.png');
    if (!fs.existsSync(script) || !fs.existsSync(source)) continue;
    try {
      pwshRun(script, ['-Source', source, '-ResDir', path.join(dir, 'apps', app, 'res'), '-RootDir', dir]);
      if (app === 'admin-app') fs.copyFileSync(path.join(dir, 'apps', app, 'tools', 'icon-512.png'), path.join(dir, 'desktop-app', 'tools', 'icon.png'));
      console.log('  icons regenerated: ' + app);
    } catch (e) { warn(e.message); }
  }
}

/* =====================================================================
 * 2. brand.js + brand.css (generated)
 * ===================================================================== */
{
  const tag = (k) => jsdq(brand.tagline[k]);
  const bjs = `/* ${name} - brand configuration (generated from brand.json; do not edit by hand,
 * change brand.json and run scripts/apply-brand.mjs or scripts/new-restaurant.ps1). */
(function () {
  var BRAND = {
    slug: ${jsdq(slug)},
    name: ${jsdq(name)},
    namePascal: ${jsdq(namePascal)},
    tagline: { en: ${tag('en')}, fr: ${tag('fr')}, ar: ${tag('ar')} },
    siteUrl: ${jsdq(siteUrl)},
    orderPrefix: ${jsdq(prefix)},
    currency: ${jsdq(brand.currency)},
    phones: ${JSON.stringify(brand.phones)},
    whatsapp: ${jsdq(brand.whatsapp)},
    logo: { wide: ${jsdq(brand.logo.wide)}, icon: ${jsdq(brand.logo.icon)} },
    colors: {
      primary: ${jsdq(C.primary)}, primaryDark: ${jsdq(C.primaryDark)}, primaryDeep: ${jsdq(C.primaryDeep)}, primarySoft: ${jsdq(C.primarySoft)},
      accent: ${jsdq(C.accent)}, accentLight: ${jsdq(C.accentLight)}, orange: ${jsdq(C.orange)}, orangeDark: ${jsdq(C.orangeDark)},
      cream: ${jsdq(C.cream)}, paper: ${jsdq(C.paper)}, ink: ${jsdq(C.ink)}, muted: ${jsdq(C.muted)}, line: ${jsdq(C.line)}
    },
    features: ${JSON.stringify({ delivery: !!brand.features.delivery, pickup: !!brand.features.pickup, dineIn: !!brand.features.dineIn, dineInAutoApprove: !!brand.features.dineInAutoApprove })},
    supabase: { url: ${jsdq(brand.supabase.url)}, key: ${jsdq(brand.supabase.key)} },
    android: { packageBase: ${jsdq(pkgBase)}, app: ${jsdq(PKG.customer)}, admin: ${jsdq(PKG.admin)}, table: ${jsdq(PKG.table)} },
    desktop: { appId: ${jsdq(brand.desktop.appId)}, productName: ${jsdq(brand.desktop.productName)} }
  };
  window.BRAND = BRAND;
  window.RESTAURANT_CONFIG = { SUPABASE_URL: BRAND.supabase.url, SUPABASE_ANON_KEY: BRAND.supabase.key };
  try {
    var m = document.querySelector('meta[name="theme-color"]');
    if (m && BRAND.colors && BRAND.colors.primary) m.setAttribute('content', BRAND.colors.primary);
  } catch (e) {}
})();
`;
  wr('brand.js', bjs);

  const lines = [];
  lines.push(`/* ${name} - generated brand theme (from brand.json; do not edit by hand). */`);
  lines.push(':root {');
  for (const [key, cssVar] of BRAND_CSS_COLORS) lines.push(`  ${cssVar}: ${C[key]};`);
  lines.push('  /* shared dashboard tokens (admin.css declares the same names) */');
  for (const [k, v] of Object.entries(ADMIN_TOKENS)) lines.push(`  ${k}: var(${v});`);
  lines.push('}');
  const bcss = lines.join('\n') + '\n';
  // verify required tokens
  for (const [, cssVar] of BRAND_CSS_COLORS) if (!bcss.includes(cssVar + ':')) throw new Error('brand.css missing token ' + cssVar);
  for (const k of Object.keys(ADMIN_TOKENS)) if (!bcss.includes('  ' + k + ': var(')) throw new Error('brand.css missing admin token ' + k);
  wr('brand.css', bcss);
  console.log('  brand.js + brand.css generated');
}

/* =====================================================================
 * 3. web pages: index.html, table.html, admin/*
 * ===================================================================== */
// theme color in all three html files
for (const rel of ['index.html', 'table.html', 'admin/index.html']) {
  edit(rel, (s) => s.replace(/(<meta name="theme-color" content=")[^"]*(")/i, (m, a, b) => a + C.primary + b));
}

// ---------- index.html ----------
{
  const [tEn, tFr, tAr] = [brand.tagline.en, brand.tagline.fr, brand.tagline.ar].map(jsq);
  edit('index.html', (s) => {
    s = s.replace(/<title>[^<]*<\/title>/, () => '<title>' + htmlEsc(name) + '</title>');
    s = s.replace(/(<img class="(?:wlogo|logo)" alt=")[^"]*(")/g, (m, a, b) => a + htmlEsc(name) + b);
    s = s.replace(/<h1>[^<]*<\/h1>/, () => '<h1>' + htmlEsc(name) + '</h1>');
    s = s.replace(/(<a class="wb g wapk" href="apps\/customer-app\/customer\.apk" download=")[^"]*(")/, (m, a, b) => a + namePascal + '.apk' + b);
    // WhatsApp order text + page title
    s = s.replace(/(const A=\[`\*)[^*]+( — \$\{u\.msg\}\*`)/, (m, a, b) => a + name.replace(/`/g, '').replace(/\$\{/g, '$\\{') + b);
    s = s.replace(/(document\.title=')[^']*('\+\(L===)/, (m, a, b) => a + jsq(name) + b);
    // static taglines (EN/FR/AR) and currency in the built-in menu block
    let tagI = 0;
    const currencyAr = brand.currency.toUpperCase() === 'DA' ? 'دج' : brand.currency;
    const tags = [[brand.tagline.en, brand.currency], [brand.tagline.fr, brand.currency], [brand.tagline.ar, currencyAr]];
    s = s.replace(/(cur:')([^']*)(' *, *tag:')([^']*)(')/g, (m, a1, cur, a2, tag, b) => {
      const t = tags[Math.min(tagI++, 2)];
      return a1 + jsq(t[1]) + a2 + jsq(t[0]) + b;
    });
    // phone numbers everywhere (call buttons, tel: links, footer text, JS call sheets)
    s = replacePhones(s);
    // WhatsApp fallback number
    s = s.replace(/(let WA=')[0-9]+(')/, (m, a, b) => a + brand.whatsapp + b);
    // localStorage namespaces
    s = s.replace(/(const EDK=')[^']*(')/, (m, a, b) => a + slug + '-edit-v1' + b);
    s = s.replace(/(lastKey:')[^']*(')/, (m, a, b) => a + slug + '-orders-v1' + b);
    // console warning prefix (offline fallback)
    s = s.replace(/(console\.warn\(')[^':]*(: online menu unavailable)/, (m, a, b) => a + jsq(name) + b);
    return s;
  });
}

// ---------- table.html ----------
edit('table.html', (s) => {
  s = s.replace(/<title>[^<]*<\/title>/, () => '<title>' + htmlEsc(name) + ' — Table ordering</title>');
  s = s.replace(/(<b id="bname">)[^<]*(<\/b>)/, (m, a, b) => a + htmlEsc(name) + b);
  s = s.replace(/var BRANDS = \{ en: '[^']*', fr: '[^']*', ar: '[^']*' \};/, () => "var BRANDS = { en: '" + jsq(name) + "', fr: '" + jsq(name) + "', ar: '" + jsq(name) + "' };");
  s = s.replace(/(var nm = \(B\.name && typeof B\.name === 'string'\) \? B\.name : ')[^']*(';)/, (m, a, b) => a + jsq(name) + b);
  s = replacePhones(s);
  s = s.replace(/(url\("tel:)[0-9]+(")/g, (m, a, b) => a + brand.phones[0] + b);
  return s;
});

// ---------- admin/index.html ----------
edit('admin/index.html', (s) => {
  s = s.replace(/<title>[^<]*<\/title>/, () => '<title>' + htmlEsc(name) + ' — Admin</title>');
  s = s.replace(/(<h1 class="login-logo">)[^<]*(<\/h1>)/, (m, a, b) => a + htmlEsc(name) + b);
  s = s.replace(/(<span class="brand-name">)[^<]*(<\/span>)/, (m, a, b) => a + htmlEsc(name) + b);
  s = s.replace(/(download=")[^"]*(")/, (m, a, b) => a + namePascal + 'Admin.apk' + b);
  return s;
});

// ---------- admin/app.js ----------
edit('admin/app.js', (s) => {
  s = s.replace(/^ \* [^\n]*? — admin dashboard/gm, () => ' * ' + name + ' — admin dashboard');
  s = s.replace(/inside the [^\n]*? Admin Android app/g, () => 'inside the ' + name + ' Admin Android app');
  s = s.replace(/(function brandName\(\) \{ return \(window\.BRAND && window\.BRAND\.name\) \|\| ')[^']*('; \})/, (m, a, b) => a + jsq(name) + b);
  s = s.replace(/const (SK|LK|SDK|TK|OSK|OTK) = '[^']*-admin-(session-v1|lang|sound|tab|order-sort|order-type)';/g, (m, v, k) => "const " + v + " = '" + slug + '-admin-' + k + "';");
  return s;
});

// ---------- admin/i18n.js, settings.js, menu.js ----------
edit('admin/i18n.js', (s) => {
  s = s.replace(/^\/\* [^\n]*? [\u2014\u2013-] admin dashboard translations/gm, () => '/* ' + name + ' \u2014 admin dashboard translations');
  s = s.replace(/(waMsg: 'Hello \{name\}, this is )[^']*( about your order \{number\}:\\n',)/g, (m, a, b) => a + jsq(name) + b);
  s = s.replace(/(waMsg: 'Bonjour \{name\}, c’est )[^']*( au sujet de votre commande \{number\} :\\n',)/g, (m, a, b) => a + jsq(name) + b);
  s = s.replace(/(waMsg: 'مرحباً \{name\}، معكم )[^']*( بخصوص طلبكم \{number\}:\\n',)/g, (m, a, b) => a + jsq(name) + b);
  // "Example: 213..." hint under the WhatsApp field in Settings
  s = s.replace(/(fWaHint: '[^0-9']*?)[0-9]+(')/g, (m, a, b) => a + brand.whatsapp + b);
  return s;
});
edit('admin/settings.js', (s) => s.replace(/^ \* [^\n]*? — admin dashboard/gm, () => ' * ' + name + ' — admin dashboard'));
edit('admin/menu.js', (s) => s.replace(/^ \* [^\n]*? — admin dashboard/gm, () => ' * ' + name + ' — admin dashboard'));

/* =====================================================================
 * 4. supabase/seed.sql settings + install.sql / dine-in.sql
 * ===================================================================== */
{
  const seedRel = 'supabase/seed.sql';
  if (fs.existsSync(path.join(dir, seedRel))) {
    edit(seedRel, (s) => {
      // insert into ... restaurant_settings (id, shop, whatsapp, currency, ... order_prefix) values
      //   (1, '{...}'::jsonb, '213...', 'DA', ..., 'ORD')
      // (1, '{...}'::jsonb, '213...', 'DA', true, true, false, 'ORD')
      const re = /(insert into public\.restaurant_settings \([^)]*\) values\s*\n\s*\(1,\s*'[^\n]*?'::jsonb,\s*')([^']*)(' *,) *'([^']*)'((?: *, *(?:true|false))*) *, *'([^']*)'(\))/;
      if (!re.test(s)) { warn('restaurant_settings insert in seed.sql did not match the expected shape - whatsapp/currency/prefix not patched'); return s; }
      return s.replace(re, (m, a, wa, b, cur, bools, pref, end) => a + brand.whatsapp + b + ' ' + "'" + jsq(brand.currency) + "'" + bools + ", '" + jsq(prefix) + "'" + end);
    });
  }
  // dev/mock/seed.json: keep the local mock database settings in sync (local preview / smoke test)
  const mockRel = 'dev/mock/seed.json';
  if (fs.existsSync(path.join(dir, mockRel))) {
    try {
      const j = JSON.parse(rd(mockRel));
      const s = Array.isArray(j.restaurant_settings) ? j.restaurant_settings[0] : null;
      if (s) {
        s.whatsapp = brand.whatsapp;
        s.currency = brand.currency;
        s.order_prefix = prefix;
        wr(mockRel, JSON.stringify(j, null, 1) + '\n');
      }
    } catch (e) { warn('could not update dev/mock/seed.json: ' + e.message); }
  }
  // regenerate install.sql + dine-in.sql
  const buildSql = path.join(dir, 'dev', 'build-sql.mjs');
  if (fs.existsSync(buildSql)) {
    const r = spawnSync(process.execPath, [buildSql], { cwd: dir, encoding: 'utf8' });
    if (r.status !== 0) warn('dev/build-sql.mjs failed: ' + (r.stderr || r.stdout || '').slice(0, 300));
    else console.log('  install.sql + dine-in.sql regenerated');
  }
}

/* =====================================================================
 * 5. Android apps
 * ===================================================================== */
function movePackage(appDir, newPkg) {
  const srcRoot = path.join(appDir, 'src');
  if (!fs.existsSync(srcRoot)) return null;
  const man = fs.readFileSync(path.join(appDir, 'AndroidManifest.xml'), 'utf8');
  const pm = man.match(/package="([^"]+)"/);
  const oldPkg = pm ? pm[1] : null;
  if (!oldPkg) return null;

  // Find where MainActivity actually lives (it may differ from the manifest package if a
  // previous run moved the folder but not the manifest, or vice versa).
  const findMain = (p) => {
    for (const ent of fs.readdirSync(p, { withFileTypes: true })) {
      const fp = path.join(p, ent.name);
      if (ent.isDirectory()) { const f = findMain(fp); if (f) return f; }
      else if (ent.name === 'MainActivity.java') return fp;
    }
    return null;
  };
  const main = findMain(srcRoot);
  if (!main) return null;
  const currentDir = path.dirname(main);
  const newDir = path.join(srcRoot, ...newPkg.split('.'));
  if (path.resolve(currentDir) !== path.resolve(newDir)) {
    fs.mkdirSync(path.dirname(newDir), { recursive: true });
    if (fs.existsSync(newDir)) fs.rmSync(newDir, { recursive: true, force: true });
    fs.renameSync(currentDir, newDir);
    // clean up now-empty parent folders (keep srcRoot)
    for (let d = path.dirname(currentDir); d.length > srcRoot.length && d.startsWith(srcRoot); d = path.dirname(d)) {
      try { if (fs.readdirSync(d).length === 0) fs.rmdirSync(d); else break; } catch (e) { break; }
    }
  }

  // Rewrite the package declaration + any fully-qualified references to the old package
  // (e.g. ACTION_WATCHDOG constants) in every Java file. Also fix files left behind with a
  // stale package under this app's source tree.
  const pkgs = new Set([oldPkg]);
  const walk = (p) => {
    for (const ent of fs.readdirSync(p, { withFileTypes: true })) {
      const fp = path.join(p, ent.name);
      if (ent.isDirectory()) walk(fp);
      else if (ent.name.endsWith('.java')) {
        let t = fs.readFileSync(fp, 'utf8');
        const d = t.match(/^package ([^;]+);/m);
        if (d) pkgs.add(d[1].trim());
        const orig = t;
        for (const pkg of pkgs) if (pkg !== newPkg) t = t.split(pkg).join(newPkg);
        if (t !== orig || (d && d[1].trim() !== newPkg)) {
          t = t.replace(/^package [^;]+;/m, 'package ' + newPkg + ';');
          fs.writeFileSync(fp, t);
        }
      }
    }
  };
  walk(srcRoot);

  // Manifests + READMEs: package attribute and fully-qualified names
  for (const rel of ['AndroidManifest.xml', 'README.md']) {
    const f = path.join(appDir, rel);
    if (!fs.existsSync(f)) continue;
    let t = fs.readFileSync(f, 'utf8');
    for (const pkg of pkgs) {
      if (pkg !== newPkg) t = t.split(pkg).join(newPkg);
    }
    t = t.split('src/' + oldPkg.split('.').join('/')).join('src/' + newPkg.split('.').join('/'));
    t = t.split('src\\' + oldPkg.split('.').join('\\')).join('src\\' + newPkg.split('.').join('\\'));
    fs.writeFileSync(f, t);
  }
  return newPkg;
}

function applyAndroid(appName, key) {
  const appDir = path.join(dir, 'apps', appName);
  if (!fs.existsSync(appDir)) { warn('missing app folder: apps/' + appName); return; }
  const newPkg = PKG[key];
  const label = key === 'customer' ? name : (name + (key === 'admin' ? ' Admin' : ' Table'));
  const startUrl = key === 'customer' ? (siteUrl + '/') : key === 'admin' ? (siteUrl + '/admin/') : (siteUrl + '/table.html');
  const homePrefix = key === 'admin' ? (siteUrl + '/admin/') : (siteUrl + '/');
  const apkName = key === 'customer' ? 'customer.apk' : key === 'admin' ? 'admin.apk' : 'table.apk';

  // manifest: label
  edit('apps/' + appName + '/AndroidManifest.xml', (s) => {
    s = s.replace(/package="[^"]*"/, 'package="' + newPkg + '"');
    s = s.replace(/android:label="[^"]*"/, () => 'android:label="' + htmlEsc(label) + '"');
    return s;
  });
  movePackage(appDir, newPkg);

  const pkgPath = newPkg.split('.').join('/');
  const rel = 'apps/' + appName + '/src/' + pkgPath + '/MainActivity.java';
  if (!fs.existsSync(path.join(dir, rel))) { warn('MainActivity not found for ' + appName + ' at ' + rel); return; }

  edit(rel, (s) => {
    const setC = (src, cname, val) => {
      const re = new RegExp('(' + cname + '\\s*=\\s*")[^"]*(";)');
      return re.test(src) ? src.replace(re, (m, a, b) => a + javaStr(val) + b) : src;
    };
    s = setC(s, 'START_URL', startUrl);
    s = setC(s, 'HOME_HOST', siteHost);
    s = setC(s, 'HOME_PREFIX', homePrefix);
    s = setC(s, 'APP_NAME', label);
    if (key !== 'table') {
      s = setC(s, 'VERSION_URL', siteUrl + '/apps/' + appName + '/version.json');
      s = setC(s, 'APK_URL', siteUrl + '/apps/' + appName + '/' + apkName);
      s = setC(s, 'UPDATE_PREFS', slugKey + (key === 'admin' ? '_admin_update' : '_update'));
    }
    // UA suffix
    s = s.replace(/(setUserAgentString\(s\.getUserAgentString\(\) \+ " )[^"]*(" \+ appVersionName\(\)\);)/, (m, a, b) => a + javaStr(namePascal + (key === 'customer' ? 'App' : key === 'admin' ? 'AdminApp' : 'TableApp')) + b);
    // offline text
    s = s.replace(/(Could not reach the )[^<]*( menu\.<br>)/, (m, a, b) => a + htmlEsc(name) + b);
    // brand name in the other native strings/comments ("<Name> Admin on.", job name, header comment)
    s = s.split('My Restaurant').join(name);
    // comment header URL
    s = s.replace(/(\* Loads )https?:\/\/[^\s]*?(\/admin\/ in a WebView)/, (m, a, b) => a + siteUrl + b);
    // colors
    s = s.replace(/(web\.setBackgroundColor\(Color\.parseColor\(")#[0-9a-fA-F]{6}("\)\);)/, (m, a, b) => a + C.cream + b);
    s = s.replace(/(setStatusBarColor\(Color\.parseColor\(")#[0-9a-fA-F]{6}("\)\);)/, (m, a, b) => a + C.primary + b);
    s = s.replace(/(<style>html,body\{margin:0;height:100%;background:)#[0-9a-fA-F]{6}(;color:)#[0-9a-fA-F]{6}(;)/, (m, a, b, c) => a + C.cream + b + C.ink + c);
    s = s.replace(/(h1\{font-size:21px;margin:0 0 10px;color:)#[0-9a-fA-F]{6}(\})/, (m, a, b) => a + C.primary + b);
    s = s.replace(/(p\{color:)#[0-9a-fA-F]{6}(;font-size:15px;)/, (m, a, b) => a + C.muted + b);
    s = s.replace(/(button\{background:)#[0-9a-fA-F]{6}(;color:)#[0-9a-fA-F]{3,6}(;border:0;)/, (m, a, b, c) => a + C.primary + b + C.accentLight + c);
    // thread names
    s = s.replace(/"[a-z0-9_-]*-admin-update-check"/g, '"' + slug + '-admin-update-check"');
    s = s.replace(/"[a-z0-9_-]*-update-check"/g, '"' + slug + '-update-check"');
    return s;
  });

  if (key === 'admin') {
    const wrel = 'apps/admin-app/src/' + pkgPath + '/WatchApi.java';
    edit(wrel, (s) => {
      s = s.replace(/(static final String SUPABASE_URL = ")[^"]*(";)/, (m, a, b) => a + javaStr(brand.supabase.url) + b);
      s = s.replace(/(static final String SUPABASE_KEY = ")[^"]*(";)/, (m, a, b) => a + javaStr(brand.supabase.key) + b);
      return s;
    });
    const orel = 'apps/admin-app/src/' + pkgPath + '/OrderWatchService.java';
    edit(orel, (s) => {
      s = s.split('My Restaurant').join(name); // service description + any remaining title/comment
      s = s.replace(/(\.setContentTitle\(")[^"]*("\)\s*\n\s*\.setContentText\(text\))/, (m, a, b) => a + javaStr(label) + b);
      s = s.replace(/\.setColor\(0xFF[0-9A-Fa-f]{6}\)/, () => '.setColor(0xFF' + C.primary.replace('#', '').toUpperCase() + ')');
      return s;
    });
  }

  // README: brand name, URL, package name and source path
  edit('apps/' + appName + '/README.md', (s) => {
    s = s.replace(/src[\\/][A-Za-z0-9_\\/.-]*MainActivity\.java/g, 'src/' + pkgPath + '/MainActivity.java');
    s = s.replace(/\bdz\.restaurantplatform\.[a-z_]+/g, newPkg);
    s = s.split('https://example.com').join(siteUrl);
    s = s.split('MyRestaurantAdmin').join(namePascal + 'Admin');
    s = s.split('MyRestaurant').join(namePascal);
    s = s.split('My Restaurant').join(name);
    return s;
  });

  // build.ps1: keytool dname + header comment
  edit('apps/' + appName + '/build.ps1', (s) => {
    s = s.replace(/# Builds \S+\.apk/, () => '# Builds ' + apkName);
    s = s.replace(/-dname '[^']*'/, () => "-dname 'CN=" + name.replace(/['\r\n]/g, '') + ', OU=Apps, O=' + name.replace(/['\r\n]/g, '') + ", C=DZ'");
    return s;
  });
  console.log('  android: ' + appName + ' -> ' + newPkg + ' (' + label + ')');
}
applyAndroid('customer-app', 'customer');
applyAndroid('admin-app', 'admin');
applyAndroid('table-app', 'table');

/* =====================================================================
 * 6. desktop-app
 * ===================================================================== */
{
  edit('desktop-app/package.json', (s) => {
    const j = JSON.parse(s);
    j.name = slug + '-dashboard';
    j.productName = brand.desktop.productName;
    j.description = name + ' - desktop dashboard (orders, menu, settings).';
    j.author = name;
    return JSON.stringify(j, null, 2) + '\n';
  });
  edit('desktop-app/desktop.config.json', (s) => {
    const j = JSON.parse(s);
    j.adminUrl = siteUrl + '/admin/';
    return JSON.stringify(j, null, 2) + '\n';
  });
}

/* =====================================================================
 * summary
 * ===================================================================== */
console.log('');
console.log('Brand applied: ' + name + ' (' + slug + ')');
console.log('  site URL      : ' + siteUrl);
console.log('  supabase      : ' + brand.supabase.url + (brand.supabase.key === 'mock-anon-key' ? '   [mock key - replace before going live]' : ''));
console.log('  order prefix  : ' + prefix + '   currency: ' + brand.currency + '   whatsapp: ' + brand.whatsapp + '   phones: ' + brand.phones.join(', '));
console.log('  colors        : primary ' + C.primary + ', accent ' + C.accent + ', cream ' + C.cream);
console.log('  android       : ' + PKG.customer + ' | ' + PKG.admin + ' | ' + PKG.table);
console.log('  desktop       : ' + brand.desktop.productName + ' (' + brand.desktop.appId + ')');
if (brand.supabase.url.includes('localhost') || brand.supabase.key === 'mock-anon-key') {
  console.log('  NOTE: this clone currently uses the LOCAL MOCK database (dev/mock-server.mjs) - set real Supabase URL/key in brand.json and re-run.');
}
if (warnings.length) console.log('  warnings      : ' + warnings.length);
