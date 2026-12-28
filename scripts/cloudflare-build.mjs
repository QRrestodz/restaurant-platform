#!/usr/bin/env node
/* Cloudflare Pages build script.
 *
 * Packages ONLY the public website of a restaurant clone into
 *   cloudflare-dist/<slug>/
 * so Cloudflare Pages can serve the site while the repo keeps dev/, supabase/,
 * android sources, desktop app and docs in GitHub.
 *
 * Cloudflare Pages project settings (Git integration):
 *   Production branch : main
 *   Framework preset : None
 *   Build command     : node scripts/cloudflare-build.mjs
 *   Build output dir  : cloudflare-dist/<slug>
 *
 * Usage:
 *   node scripts/cloudflare-build.mjs                 # default: mega-pizza-jijel
 *   node scripts/cloudflare-build.mjs smile-food      # another clone
 *   node scripts/cloudflare-build.mjs --all           # every restaurant with index.html
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const RESTAURANTS = path.join(ROOT, 'restaurants');
const OUT_ROOT = path.join(ROOT, 'cloudflare-dist');

// Public files served on the website (relative to the clone folder).
const PUBLIC_FILES = [
  'index.html',
  'table.html',
  'brand.js',
  'brand.css',
  'design.css',
  'favicon.png',
  'apple-touch-icon.png',
];
const PUBLIC_DIRS = ['admin', 'fonts', 'img'];

function copyPublicFile(srcDir, dstDir, rel) {
  const src = path.join(srcDir, rel);
  if (!fs.existsSync(src)) return 0;
  const dst = path.join(dstDir, rel);
  fs.mkdirSync(path.dirname(dst), { recursive: true });
  fs.copyFileSync(src, dst);
  return 1;
}

function build(slug) {
  const srcDir = path.join(RESTAURANTS, slug);
  if (!fs.existsSync(path.join(srcDir, 'index.html'))) {
    throw new Error(`No index.html in restaurants/${slug}`);
  }
  const dstDir = path.join(OUT_ROOT, slug);
  fs.rmSync(dstDir, { recursive: true, force: true });
  fs.mkdirSync(dstDir, { recursive: true });

  let files = 0;
  for (const rel of PUBLIC_FILES) files += copyPublicFile(srcDir, dstDir, rel);
  for (const relDir of PUBLIC_DIRS) {
    const src = path.join(srcDir, relDir);
    if (!fs.existsSync(src)) continue;
    fs.cpSync(src, path.join(dstDir, relDir), {
      recursive: true,
      filter: (p) => !/(^|[\\/])(\\.DS_Store|Thumbs\\.db|desktop\\.ini)$/i.test(p),
    });
    files += countFiles(path.join(dstDir, relDir));
  }

  // Built APKs + updater manifests (available once the apps are built).
  const appsDir = path.join(srcDir, 'apps');
  if (fs.existsSync(appsDir)) {
    for (const app of fs.readdirSync(appsDir)) {
      for (const name of ['customer.apk', 'admin.apk', 'table.apk', 'version.json']) {
        files += copyPublicFile(srcDir, dstDir, path.join('apps', app, name));
      }
    }
  }

  const bytes = dirSize(dstDir);
  console.log(`cloudflare-build: restaurants/${slug} -> cloudflare-dist/${slug} (${files} files, ${(bytes / 1024).toFixed(0)} KB)`);
  return dstDir;
}

function countFiles(dir) {
  let n = 0;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    n += e.isDirectory() ? countFiles(path.join(dir, e.name)) : 1;
  }
  return n;
}
function dirSize(dir) {
  let n = 0;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    n += e.isDirectory() ? dirSize(path.join(dir, e.name)) : fs.statSync(path.join(dir, e.name)).size;
  }
  return n;
}

const args = process.argv.slice(2).filter((a) => !a.startsWith('--'));
let slugs = args;
if (process.argv.includes('--all')) {
  slugs = fs.readdirSync(RESTAURANTS).filter((s) => fs.existsSync(path.join(RESTAURANTS, s, 'index.html')));
}
if (!slugs.length) slugs = ['mega-pizza-jijel'];
for (const slug of slugs) build(slug);
