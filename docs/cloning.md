# Cloning & branding reference

## `scripts/new-restaurant.ps1`

Copies `template\` to `restaurants\<slug>\` and runs `apply-brand.mjs` on the copy.

| parameter | required | meaning |
|-----------|----------|---------|
| `-Slug` | yes | folder name / id, `^[a-z0-9][a-z0-9-]*$` (e.g. `pizza-house`) |
| `-Name` | no* | display name, e.g. `Pizza House` (*taken from `-BrandJson` or "My Restaurant") |
| `-BrandJson <file>` | no | a prepared brand JSON merged over the template's `brand.json` |
| `-SupabaseUrl`, `-SupabaseKey` | no | restaurant's Supabase Project URL + anon/publishable key (default: local mock) |
| `-SiteUrl` | no | public site URL, no trailing `/admin/` (default `https://example.com`) |
| `-Logo <file>` | no | wide logo (PNG/JPG/WebP) → `img/logo.webp` (+ `logo-440.webp`) |
| `-Icon <file>` | no | app icon, square PNG (512×512 preferred) → launcher icons + favicon |
| `-WhatsApp`, `-Phones`, `-OrderPrefix`, `-Currency` | no | contact & order overrides (`Phones`: comma/space separated, e.g. `"0555112233,0661445566"`) |
| `-TaglineEn`, `-TaglineFr`, `-TaglineAr` | no | footer taglines |
| `-Force` | no | delete an existing `restaurants\<slug>\` first |
| `-BuildApps` | no | build customer/admin/table APK + desktop app after cloning |
| `-SkipIcons` | no | skip regenerating PNG icons (faster) |

Examples:

```powershell
# minimal (mock DB; configure brand.json + apply-brand later)
pwsh -File scripts\new-restaurant.ps1 -Slug demo-cafe -Name "Demo Cafe"

# full clone, rebuild everything now
pwsh -File scripts\new-restaurant.ps1 -Slug demo-cafe -Name "Demo Cafe" `
  -SupabaseUrl https://abcd.supabase.co -SupabaseKey sb_publishable_xxx `
  -SiteUrl https://democafe.example.com -Logo .\logo.png -Icon .\icon.png `
  -Phones "0555112233,0661445566" -WhatsApp 213555112233 -OrderPrefix DC -BuildApps

# from a brand file (the Smile Food clone was created this way)
pwsh -File scripts\new-restaurant.ps1 -Slug smile-food -BrandJson .\smile-food.brand.json `
  -Logo "..\smile food\img\logo.webp" -Icon "..\smile food\apple-touch-icon.png"
```

Re-running on an existing slug is refused unless `-Force` is passed (which **deletes** the
clone and rebuilds it from the template). To update an existing clone, edit its `brand.json`
and run `apply-brand.mjs` instead — that keeps built files, keys and custom changes.

## `brand.json`

Lives at the root of each site (`template\brand.json`, `restaurants\<slug>\brand.json`). All
fields are optional; missing/invalid values fall back to defaults.

```jsonc
{
  "slug": "pizza-house",                       // folder id; used for localStorage namespaces, update prefs, package base
  "name": "Pizza House",                        // display name (EN/FR/AR same string)
  "namePascal": "PizzaHouse",                   // derived (APK download names, UA suffix, labels)
  "tagline": {
    "en": "Hot pizza, fast",
    "fr": "Une cuisine généreuse, préparée avec soin",
    "ar": "طعام لذيذ يُحضَّر بعناية"
  },
  "siteUrl": "https://pizzahouse.example.com", // no trailing slash; used for QR codes, app URLs, desktop adminUrl
  "orderPrefix": "PH",                          // order numbers PH-YYMMDD-NNNN (max 8, A-Z0-9; default from initials)
  "currency": "DA",                             // seeded into restaurant_settings; Arabic UI shows دج for DA
  "phones": ["0555112233", "0661445566"],       // digits only; first is the primary; 1st/2nd map to call buttons
  "whatsapp": "213555112233",                   // international digits, no +; default 213 + phone[0] without leading 0
  "logo": { "wide": "img/logo.webp", "icon": "favicon.png" },
  "colors": {
    "primary": "#8f1d2c", "primaryDark": "#64101c", "primaryDeep": "#4b0b13", "primarySoft": "#a82435",
    "accent": "#f0b400", "accentLight": "#ffd23f", "orange": "#ee6f2d", "orangeDark": "#b8470c",
    "cream": "#fbf6ee", "paper": "#fffdf9", "ink": "#2a1a17", "muted": "#7a6860", "line": "#ead9c3"
  },
  "features": { "delivery": true, "pickup": true, "dineIn": true, "dineInAutoApprove": false },
  "supabase": { "url": "https://YOURPROJECT.supabase.co", "key": "sb_publishable_xxx" },
  "android": { "packageBase": "dz.pizzahouse" },            // -> dz.pizzahouse.app | .admin | .table
  "desktop": { "appId": "dz.pizzahouse.dashboard", "productName": "Pizza House Dashboard" },
  "_appliedPhones": ["0555112233", "0661445566"]             // written by apply-brand; used to replace old numbers next time
}
```

Notes:

- **Colors** generate `brand.css` (`--b-primary`, `--b-accent`, `--b-cream`, …) and the shared
  admin dashboard tokens (`--cr`, `--cr2`, `--ye`, `--or`, `--bg`, `--card`, `--ink`, `--mu`,
  `--ln`). `brand.css` is loaded by `index.html`, `table.html`, and `admin/index.html`
  (admin loads it after `admin.css`). Android builds also take `primary`, `cream`, `accentLight`,
  `ink`, `muted` for the splash/offline page and notification colour.
- **Phone replacement:** `apply-brand` rewrites every occurrence of the template defaults
  `0600000000` / `0600000001` (or of the numbers previously written in `_appliedPhones`) with
  the new `phones[0]` / `phones[1]` — call buttons + `tel:` links + footer text + JS call sheets
  + WhatsApp example hint. Changing phones later = edit `brand.json.phones` and re-run
  `apply-brand`; don't remove `_appliedPhones`.
- **Android `packageBase`:** must be a valid lower-case Java package prefix. When `--slug` is
  passed (always via `new-restaurant.ps1`) it defaults to `dz.<slug without dashes>`; pass a
  custom `android.packageBase` in `brand.json` (and don't pass `--slug` on later re-runs) if
  you want a different one. Changing it moves the Java sources, rewrites manifests,
  `BootReceiver.ACTION_WATCHDOG`, build script certificate name and app READMEs.
- **Features:** `delivery` / `pickup` / `dineIn` shape `window.BRAND.features` (the site shows
  the matching channel buttons); the actual online toggles in production live in
  `restaurant_settings` and are edited in Admin → Settings.
- **Supabase:** while `url` is `http://localhost:54321` and `key` is `mock-anon-key` the clone
  runs only against `dev/mock-server.mjs`. Set a real project URL + publishable key to go live.
- **Desktop:** `desktop.productName` names the exe/window/tray tooltip; `desktop.appId` is the
  Windows AppUserModelID. `apply-brand` also writes `desktop-app/desktop.config.json`
  (`adminUrl = siteUrl + "/admin/"`) and `desktop-app/package.json`.

## `scripts/apply-brand.mjs`

```
node scripts/apply-brand.mjs --dir <site folder> [options]
```

Run from anywhere; `--dir` defaults to the current folder. It is **idempotent** and never
needs the template. Options:

| option | effect |
|--------|--------|
| `--dir <path>` | site folder containing `brand.json` |
| `--slug`, `--name`, `--site-url`, `--supabase-url`, `--supabase-key`, `--phones`, `--whatsapp`, `--order-prefix`, `--currency`, `--tagline-en`, `--tagline-fr`, `--tagline-ar` | override `brand.json` fields before applying (persisted) |
| `--brand-json <file>` | merge another brand JSON over the current one (before the overrides above) |
| `--logo <file>` | install logo: copies/encodes `img/logo.webp` + `img/logo-440.webp` (WebP conversion needs `ffmpeg`; without it the file is copied in its own format and the pages point to it) |
| `--icon <file>` | install icon source into the 3 apps + desktop app, then regenerate icons |
| `--skip-icons` | don't run `make-icons.ps1` (keeps existing PNG icons; the icon source is still replaced if `--icon` was given) |

What it touches (see [architecture.md](architecture.md#brand-pipeline) for details):

- `brand.json`, `brand.js`, `brand.css`
- `index.html`, `table.html`, `admin/index.html`, `admin/app.js`, `admin/i18n.js`,
  `admin/settings.js`, `admin/menu.js`
- `supabase/seed.sql`, `supabase/install.sql`, `supabase/dine-in.sql`, `dev/mock/seed.json`
- `apps/<app>/AndroidManifest.xml`, `src/<package>/*.java`, `build.ps1`, `README.md`
- `desktop-app/package.json`, `desktop-app/desktop.config.json`

### Logo and icon

- **Logo** (`brand.logo.wide`, default `img/logo.webp`): wide transparent image shown in the
  hero/header of `index.html` and `table.html`. Recommended ≈ 880×234 (4:1-ish) WebP/PNG.
  `--logo` deletes old `img/logo*` files, converts with ffmpeg (`libwebp`, q82) and creates
  `img/logo-440.webp`.
- **Icon** (`--icon`): square PNG (512×512) with the emblem/logo filling the square; replaces
  `tools/icon-source.png` (customer/admin/table apps) and `desktop-app/tools/icon.png`. Then
  `make-icons.ps1` (PowerShell + System.Drawing, no external tools) writes:
  `res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png` (48…192 px),
  `tools/icon-512.png`, the site `favicon.png` and `apple-touch-icon.png`. The desktop icon is
  taken from the admin app's `icon-512.png`.
  If the source is **not square** (aspect outside 0.95–1.05), `make-icons.ps1` treats it as a
  legacy wide wordmark and crops the left 24.5% × 82.5% emblem onto cream — fine for
  wordmark-style logos, but for best results supply a square icon.

### SQL regeneration

`apply-brand` patches the `restaurant_settings` insert in `supabase/seed.sql` (whatsapp,
currency, prefix), mirrors the settings into `dev/mock/seed.json`, then runs
`node dev/build-sql.mjs` in the clone to rebuild `install.sql` (schema + seed) and
`dine-in.sql` (schema migration without seed). If you edit the menu seed
(`dev/legacy-data.json` + `node dev/build-seed.mjs`) re-run `apply-brand` afterwards so the
settings patch is applied again (build-seed writes the template defaults).

## Typical workflows

**Change a color / phone / name on an existing clone**

```powershell
# edit restaurants\pizza-house\brand.json
node scripts\apply-brand.mjs --dir restaurants\pizza-house
# redeploy the site; rebuild APKs only if Android URL/colors/name changed
```

**Change the Supabase project**

Set `supabase.url` + `supabase.key` in `brand.json` → `apply-brand` (updates `brand.js`,
`WatchApi.java`, `seed.sql`) → redeploy site + rebuild the admin APK (embeds the URL/key).
Then run `install.sql` on the new project.

**Update the menu seed**

Put your menu into `restaurants\<slug>\dev\legacy-data.json` (same structure as the demo:
`T` translations, `C` categories, `SHOP`, `ZONES`) → `node dev\build-seed.mjs` →
`node ..\..\scripts\apply-brand.mjs --dir . --skip-icons` → run `supabase\seed.sql` (or
`install.sql`) on a fresh database.

**Start over**

```powershell
pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Force -BrandJson .\pizza-house.brand.json
```

## Known limits / notes

- `apply-brand` only rewrites phone numbers it knows about (template defaults + previous
  `_appliedPhones`); custom numbers typed directly into a page are not tracked.
- `table.html` and the static customer menu show currency from `brand.currency` in the built-in
  fallback; the live UI uses the value from `restaurant_settings.currency` (edit in Admin →
  Settings). Arabic text shows `دج` for `DA` in the static strings.
- The demo menu shipped in `template` and in new clones is a generic fast-food menu (Burgers,
  Tacos, Pizzas, Machawi…) — replace it with the restaurant's real menu before launch.
- The template's `dev/`, `apps/*/tools/icon-source.png` and placeholder logo are demo assets.
