# Mega Pizza Jijel — first restaurant on our own platform

Clone of `template\` for **Mega Pizza Jijel**, wired to our new Supabase project
(`rkmwwszskispxkddbuqo`). Created with:

```powershell
pwsh -File scripts\new-restaurant.ps1 -Slug mega-pizza-jijel -Name "Mega Pizza Jijel" `
  -SupabaseUrl https://rkmwwszskispxkddbuqo.supabase.co `
  -SupabaseKey sb_publishable_xb2oCAaG0inOxMkFk2BAgQ_gNSLphMN `
  -OrderPrefix MPJ
```

| | |
|---|---|
| **Brand** | Mega Pizza Jijel (`brand.json`) |
| **Taglines** | EN “Hot pizza, made fresh in Jijel” · FR “Pizza chaude, préparée fraîche à Jijel” · AR “بيتزا ساخنة طازجة من جيجل” |
| **Site URL** | ⚠️ placeholder `https://example.com` — replace with the real hosted URL |
| **Supabase project** | `https://rkmwwszskispxkddbuqo.supabase.co` (publishable key in `brand.json` → `supabase.key`) |
| **Phones** | `0550 50 18 10`, `0795 94 94 47` (printed menu also lists `0654 79 54 26` — not wired yet) |
| **WhatsApp** | `213550501810` (`0550 50 18 10`) |
| **Address** | `RQC7+VX3, Jijel, Algeria` · lat `36.8221375`, lng `5.764921875` (baked in `index.html` + live `restaurant_settings.shop`) |
| **Order prefix** | `MPJ` → numbers like `MPJ-261226-0001` (set in `brand.json` and in the live database) |
| **Currency** | `DA` (Arabic UI shows `دج`) |
| **Design** | Airbnb-inspired design system (see `DESIGN.md` + `design.css`): white canvas, Rausch `#ff385c` primary / `#e00b41` active, ink `#222222`, hairline `#dddddd`, Inter (self-hosted) with Cairo/Amiri for Arabic |
| **Logo / icon** | Temporary typographic wordmark (`img/logo.webp`, `img/logo-440.webp`) + `MP` icons (`favicon.png`, `apple-touch-icon.png`) in the brand colors — replace with the official logo when supplied |
| **Android packages** | `dz.megapizzajijel.app` · `dz.megapizzajijel.admin` · `dz.megapizzajijel.table` |
| **Desktop app** | `Mega Pizza Jijel Dashboard` (`dz.megapizzajijel.dashboard`) |

## Current status

Done:

- Clone created at `restaurants\mega-pizza-jijel\`; `apply-brand.mjs` is idempotent on it
  (second run changes 0 files).
- Database: `template\supabase\install.sql` schema installed on
  `rkmwwszskispxkddbuqo`; an admin Auth user exists and is in `public.admins`.
- Real menu loaded from the printed menu photos into `dev\legacy-data.json`, seed rebuilt
  (`node dev/build-seed.mjs`) and synced to the live database:
  **140 items, 18 categories, 25 groups, 15 supplements, 3 delivery zones, 68 labels**.
  Pizza columns `L / XL / 2xL / 3xL` (plus `XL / 2L / 3L` and `2L / 3L` for the multi-flavour
  pizzas) are supported by `dev/build-seed.mjs`.
- Live `restaurant_settings`: `order_prefix=MPJ`, `whatsapp=213550501810`, `currency=DA`,
  ordering + dine-in enabled, auto-approve off, shop = RQC7+VX3 Jijel (lat/lng above).
- Live smoke test passed through the publishable key: `place_order` created
  `MPJ-261226-0001` (pickup, 300 DA, Pending) and the test order was deleted afterwards.
- **Airbnb-inspired design system applied** (`DESIGN.md`, `design.css`, `brand.json` colors,
  self-hosted Inter in `fonts/`): customer site, table ordering and admin dashboard render on
  white canvas with Rausch CTAs, hairlines, pill controls/categories, 14px cards and the single
  Airbnb shadow tier; Arabic keeps Cairo body + Amiri headings.
- Temporary brand wordmark + `MP` favicon/apple-touch icons created in Rausch/ink.

Not done yet (needs info / assets):

1. **Official logo + app icons** — the current wordmark/icons are a temporary typographic
   design; send the real logo and run `apply-brand.mjs --logo ... --icon ...`.
2. **Delivery zones** — the 3 zones in `dev\legacy-data.json` (`Zone 1/2/3`, fees 300 / 450 / 600 DA)
   are placeholders; confirm real names, fees and the third phone `0654 79 54 26`.
3. **Site URL + hosting** — real public URL (currently `https://example.com`); needed before
   building the APKs and desktop app (start URLs baked at build time) and for table QR codes.
4. **Close signups** on the Supabase project (Auth → Sign In / Providers → Email → *Allow new
   users to sign up* → OFF); the admin account is created manually. The Management API token
   currently in `supabase.token` was rejected, so do this from the dashboard or issue a new PAT.
5. **Build the apps** — customer / admin / table APKs + desktop dashboard (none built yet).
6. Change the temporary admin password (kept in `C:\Users\XPRISTO\.config\opencode\secrets\restaurant-platform.json`).
7. Optional: the welcome screen shows an "Android app" card before the APKs exist — hide it or
   ship the APKs once the site URL is live.

## Updating the brand later

From the platform root (`restaurant-platform\`):

```powershell
# edit restaurants\mega-pizza-jijel\brand.json (phones, whatsapp, siteUrl, colors, taglines...)
node scripts\apply-brand.mjs --dir restaurants\mega-pizza-jijel
# or pass overrides directly, e.g.:
node scripts\apply-brand.mjs --dir restaurants\mega-pizza-jijel `
  --site-url https://your.site/mega-pizza-jijel --phones "0555112233,0661445566" `
  --whatsapp 213555112233 --logo .\logo.png --icon .\icon.png
```

- The live `restaurant_settings` row (WhatsApp, order prefix, currency, dine-in toggles, shop
  address) is edited in **Admin → Settings**, or via the service-role key used during setup.
- Re-running `apply-brand.mjs` regenerates `brand.js` / `brand.css`, the SQL seed and
  `desktop-app\desktop.config.json`; rebuild the APKs + desktop app afterwards if the site URL,
  name, colors or package ids changed.

## Build the apps (once site URL / logo are set)

```powershell
pwsh -File apps\customer-app\build.ps1    # -> apps\customer-app\customer.apk
pwsh -File apps\admin-app\build.ps1       # -> apps\admin-app\admin.apk
pwsh -File apps\table-app\build.ps1       # -> apps\table-app\table.apk
pwsh -File desktop-app\build.ps1          # -> desktop-app\dist\Mega Pizza Jijel Dashboard-win32-x64(.zip)
```

The first APK build generates `signing\android.jks` (shared by the 3 apps of this clone) —
**back it up**; every future update must be signed with the same key.

## Deploying the site

### Cloudflare Pages (Git integration — recommended)

The platform repo keeps everything (menu sources, SQL, Android/desktop sources) in GitHub;
Cloudflare Pages serves only the public website built by `scripts\cloudflare-build.mjs`
(copies `index.html`, `table.html`, `brand.*`, `design.css`, `admin\`, `fonts\`, `img\`, icons
and any built APKs into `cloudflare-dist\<slug>\`; excludes `dev\`, `supabase\`,
`desktop-app\`, `apps\...\src`, `signing\`).

Cloudflare dashboard → **Workers & Pages → Create → Pages → Connect to Git** →
authorize the Cloudflare Pages GitHub app for `QRrestodz/restaurant-platform` → select it:

| Setting | Value |
|---|---|
| Project name | `mega-pizza-jijel` → `https://mega-pizza-jijel.pages.dev` |
| Production branch | `main` |
| Framework preset | `None` |
| Build command | `node scripts/cloudflare-build.mjs` |
| Build output directory | `cloudflare-dist/mega-pizza-jijel` |
| Root directory | *(leave empty — repo root)* |

Every push to `main` rebuilds and redeploys automatically. Preview it locally with
`node scripts\cloudflare-build.mjs` then serve `cloudflare-dist\mega-pizza-jijel`.
After the first deploy, put the `*.pages.dev` URL into `brand.json` → `siteUrl` and run
`node scripts/apply-brand.mjs --dir restaurants/mega-pizza-jijel --skip-icons` before building
the APKs / desktop app.

### Any static host

Upload the contents of this folder (root = clone folder) to static hosting. Skip `dev\`,
`desktop-app\`, `signing\`, `supabase\` on the host. Expected URLs:

| URL | File |
|-----|------|
| `/` | `index.html` |
| `/table.html?table=N` | `table.html` (phone dine-in via QR or manual table number) |
| `/admin/` | `admin/index.html` |
| `/brand.js`, `/brand.css` | generated brand |
| `/design.css`, `/fonts/`, `/img/`, `/favicon.png`, `/apple-touch-icon.png` | design layer, self-hosted fonts, logo/icons |
| `/apps/customer-app/customer.apk` + `version.json` | customer APK + updater |
| `/apps/admin-app/admin.apk` + `version.json` | admin APK + updater |
| `/apps/table-app/table.apk` + `version.json` | table APK + updater |

Table QR codes are printed from **Admin → Settings → Table QR codes** and point to
`<siteUrl>/table.html?table=N`.

## Local preview

- With the live Supabase project, serve this folder with any static server, e.g.
  `python -m http.server 8080` → customer `http://localhost:8080/`, table
  `http://localhost:8080/table.html?table=5`, admin `http://localhost:8080/admin/`.
- Mock mode (no live DB calls): the mock server overrides `/brand.js` with the mock URL/key;
  see `docs\cloning.md`.
