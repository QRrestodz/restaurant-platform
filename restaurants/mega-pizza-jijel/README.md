# Mega Pizza Jijel — first restaurant on our own platform

Clone of `template\` for **Mega Pizza Jijel**, wired to our new Supabase project
(`rkmwwszkispxkddbuqo`). Created with:

```powershell
pwsh -File scripts\new-restaurant.ps1 -Slug mega-pizza-jijel -Name "Mega Pizza Jijel" `
  -SupabaseUrl https://rkmwwszkispxkddbuqo.supabase.co `
  -SupabaseKey sb_publishable_xb2oCAaG0inOxMkFk2BAgQ_gNSLphMN `
  -OrderPrefix MPJ
```

| | |
|---|---|
| **Brand** | Mega Pizza Jijel (`brand.json`) |
| **Taglines** | EN “Hot pizza, made fresh in Jijel” · FR “Pizza chaude, préparée fraîche à Jijel” · AR “بيتزا ساخنة طازجة من جيجل” |
| **Site URL** | ⚠️ placeholder `https://example.com` — replace with the real hosted URL |
| **Supabase project** | `https://rkmwwszkispxkddbuqo.supabase.co` (publishable key in `brand.json` → `supabase.key`) |
| **Phones** | ⚠️ template placeholders `0600000000`, `0600000001` |
| **WhatsApp** | ⚠️ template placeholder `213600000000` |
| **Order prefix** | `MPJ` → numbers like `MPJ-261226-0001` (set in `brand.json` and in the live database) |
| **Currency** | `DA` (Arabic UI shows `دج`) |
| **Colors** | ⚠️ template defaults (`#8f1d2c` primary, `#f0b400` accent) |
| **Logo / icon** | ⚠️ template placeholders (`img/logo.webp`, `favicon.png`, app icons) |
| **Android packages** | `dz.megapizzajijel.app` · `dz.megapizzajijel.admin` · `dz.megapizzajijel.table` |
| **Desktop app** | `Mega Pizza Jijel Dashboard` (`dz.megapizzajijel.dashboard`) |

## Current status

Done:

- Clone created at `restaurants\mega-pizza-jijel\`; `apply-brand.mjs` is idempotent on it
  (second run changes 0 files).
- Database: `template\supabase\install.sql` schema + demo seed installed on
  `rkmwwszkispxkddbuqo`; an admin Auth user exists and is in `public.admins`.
- Live `restaurant_settings.order_prefix` set to `MPJ`.
- Live smoke test passed through the publishable key: `place_order` created
  `MPJ-261226-0001` (pickup, 300 DA, Pending) and the test order was deleted afterwards.
- Menu/categories/zones: currently the generic demo menu (93 items) — the placeholder for the
  real Mega Pizza Jijel menu.

Not done yet (needs info / assets):

1. **Real brand assets** — logo (wide, transparent PNG/WebP) + square app icon, brand colors.
2. **Contact details** — real phone number(s) and WhatsApp number.
3. **Real menu** — replace the demo menu in `dev\legacy-data.json`, rebuild the seed, then
   load it into the live database.
4. **Site URL + hosting** — real public URL; needed before building the APKs and desktop app
   (their start URLs are baked in at build time) and for table QR codes.
5. **Close signups** on the Supabase project (Auth → Sign In / Providers → Email → *Allow new
   users to sign up* → OFF); the admin account is created manually.
6. **Build the apps** — customer / admin / table APKs + desktop dashboard (none built yet).
7. Change the temporary admin password (kept in `C:\Users\XPRISTO\.config\opencode\secrets\restaurant-platform.json`).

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

Upload the contents of this folder (root = clone folder) to static hosting. Skip `dev\`,
`desktop-app\`, `signing\`, `supabase\` on the host. Expected URLs:

| URL | File |
|-----|------|
| `/` | `index.html` |
| `/table.html?table=N` | `table.html` (phone dine-in via QR or manual table number) |
| `/admin/` | `admin/index.html` |
| `/brand.js`, `/brand.css` | generated brand |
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
