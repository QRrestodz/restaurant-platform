# Smile Food — restaurant clone

First client clone of the platform. Same database project as the live Smile Food site, real
Smile Food branding and menu, all four apps built.

| | |
|---|---|
| **Brand** | Smile Food (`brand.json`) |
| **Site URL** | `https://qrrestodz.github.io/smile-food-/` |
| **Supabase project** | `https://wktiaiowiwoiuyejqwgq.supabase.co` (publishable key in `brand.json` → `supabase.key`) |
| **Phones** | `0673455742` (primary) · `0799917014` |
| **WhatsApp** | `213781673388` |
| **Order prefix** | `SF` → numbers like `SF-261225-0001` |
| **Currency** | `DA` (Arabic UI shows `دج`) |
| **Android packages** | `dz.smilefood.app` · `dz.smilefood.admin` · `dz.smilefood.table` |
| **Desktop app** | `Smile Food Dashboard` (`dz.smilefood.dashboard`) |
| **Signing key** | `signing/smilefood-admin.jks` — alias `smilefood`, store/key password `SmileFood-Admin-Keystore-2026` (the **original** Smile Food key) |

The original reference site in `..\..\..\smile food\` is left untouched. This clone is a copy of
`template\` with `brand.json` applied (`scripts/new-restaurant.ps1 -BrandJson … -Logo … -Icon …`)
and the real Smile Food menu imported.

## What is in this folder

```
restaurants/smile-food/
├── index.html, table.html, admin/      branded web app (customer site, table page, dashboard)
├── brand.json, brand.js, brand.css     brand settings + generated theme
├── img/, fonts/, favicon.png, apple-touch-icon.png
├── supabase/
│   ├── install.sql                     schema + real Smile Food menu (fresh project)
│   ├── dine-in.sql                     migration for the EXISTING Smile Food database
│   └── seed.sql                        menu/settings seed only
├── apps/
│   ├── customer-app/customer.apk (+ version.json)
│   ├── admin-app/admin.apk (+ version.json)
│   └── table-app/table.apk (+ version.json)      ← new: table ordering kiosk
├── desktop-app/dist/Smile Food Dashboard-win32-x64/ (+ .zip)   ← built Electron dashboard
├── signing/smilefood-admin.jks         original signing key — BACK THIS UP
├── dev/                                mock server + smoke test (local only, don't deploy)
└── README.md
```

## 1. Database — existing Smile Food project

The live project already has the Smile Food schema. **Do not run `install.sql` on it** (it
would reset the menu/settings seed). Run the migration once instead:

1. Open the Supabase project → **SQL Editor → New query**.
2. Paste the whole of `restaurants\smile-food\supabase\dine-in.sql` and **Run**. It is safe to
   re-run and adds:
   - `restaurant_settings.dine_in_enabled` (default `true`), `dine_in_auto_approve` (default
     `false` → table orders arrive **Pending**), `order_prefix` (default `'ORD'`);
   - `orders.table_number`, `orders.served_at`, the `served` status and the updated
     `place_order` / `update_order_status` / `edit_order` / `track_order` functions;
   - the public `watch_orders` feed used by the admin APK's background alert service.
3. **Set the order prefix** — the migration gives existing rows the default `ORD`. Either open
   Admin → Settings → *Order number prefix* and enter `SF`, or run:
   ```sql
   update public.restaurant_settings set order_prefix = 'SF' where id = 1;
   ```
   Check the WhatsApp number (`213781673388`), currency (`DA`) and coordinates are still
   correct in Settings (the migration does not change them).

A brand-new database (e.g. a test project) uses `supabase\install.sql` instead: it creates the
schema and seeds the real Smile Food menu (93 items, 14 categories) with prefix `SF`, WhatsApp
`213781673388` and currency `DA`.

> Existing announcements tables/functions from the original project are left untouched by
> `dine-in.sql` (it only creates/replaces the order + table-ordering objects).

## 2. Deploy the website

Upload the **contents** of this folder to the `smile-food-` GitHub Pages site so that these
URLs work:

| URL | File |
|-----|------|
| `/` | `index.html` |
| `/table.html?table=N` | `table.html` |
| `/admin/` | `admin/index.html` |
| `/brand.js`, `/brand.css` | generated brand |
| `/apps/customer-app/customer.apk` + `/apps/customer-app/version.json` | customer APK + updater |
| `/apps/admin-app/admin.apk` + `/apps/admin-app/version.json` | admin APK + updater |
| `/apps/table-app/table.apk` | table APK |

Skip `dev/`, `desktop-app/`, `signing/`, `supabase/` on the host. The admin login page links to
`../apps/admin-app/admin.apk` (saved as `SmileFoodAdmin.apk`); the customer site links to
`apps/customer-app/customer.apk` (saved as `SmileFood.apk`).

### Legacy update paths for already-installed apps

The APKs currently installed on customers' and the owner's phones are the **original** Smile
Food builds. They check the old paths:

- `…/customer-app/version.json` → downloads `…/customer-app/SmileFood.apk`
- `…/admin-app/version.json` → downloads `…/admin-app/SmileFoodAdmin.apk`

The rebuilt apps check the new paths (`…/apps/customer-app/version.json` → `customer.apk`,
`…/apps/admin-app/version.json` → `admin.apk`). To let the installed apps auto-update to the
new build, keep the old files in place on the host while you migrate:

```
customer-app/version.json     ← copy of apps/customer-app/version.json
customer-app/SmileFood.apk    ← copy of apps/customer-app/customer.apk
admin-app/version.json        ← copy of apps/admin-app/version.json
admin-app/SmileFoodAdmin.apk  ← copy of apps/admin-app/admin.apk
```

Once the old `version.json` reports the higher versionCode (customer 5, admin 12), the old
apps prompt to update, download the new APK, and install it over themselves — allowed because
the new APKs are signed with the **same original key**. After updating, the new apps poll the
`apps/…` paths, so the legacy copies can be removed once everyone has updated (or simply keep
them in sync with every future release).

## 3. Apps (already built)

| App | Version | Output |
|-----|---------|--------|
| Customer | `5` / `1.4.0` | `apps/customer-app/customer.apk` |
| Admin | `12` / `2.4.0` | `apps/admin-app/admin.apk` |
| Table | `1` / `1.0.0` | `apps/table-app/table.apk` |
| Desktop | — | `desktop-app/dist/Smile Food Dashboard-win32-x64/Smile Food Dashboard.exe` (+ `.zip`) |

Version codes are deliberately **higher than the last original releases** (customer 4 /
1.3.0, admin 11 / 2.3.0) so the rebuilt APKs install as updates over the apps already on
phones. Keep bumping them for every future release (update both `AndroidManifest.xml` and
`version.json`, same values).

Rebuild any app from this folder:

```powershell
pwsh -File apps\customer-app\build.ps1    # -> apps\customer-app\customer.apk
pwsh -File apps\admin-app\build.ps1       # -> apps\admin-app\admin.apk
pwsh -File apps\table-app\build.ps1       # -> apps\table-app\table.apk
pwsh -File desktop-app\build.ps1          # -> desktop-app\dist\Smile Food Dashboard-win32-x64(.zip)
```

All three APKs are signed with `signing\smilefood-admin.jks` (alias `smilefood`, password
`SmileFood-Admin-Keystore-2026`; SHA-256 fingerprint
`32:BC:E0:2C:D7:6D:B1:CE:BF:EC:3B:11:21:89:78:8B:84:56:96:50:9F:3B:4E:A7:B2:BE:E8:63:F0:A9:D8:2B`).
The build scripts already default to it. **Back the keystore up and never regenerate it** —
losing it means installed apps can no longer be updated.

## 4. Table ordering (new)

- **Tablets**: install `apps/table-app/table.apk` on each tablet. First launch asks for the
  table number; or bind in bulk: `adb shell am start -n dz.smilefood.table/.MainActivity --es table 5`.
- **Guests' phones**: Admin → Settings → **Table QR codes** → range (e.g. 1–10) or custom list
  (e.g. `1,2,3,10,A1`) → **Print QR sheet**. Codes point to
  `https://qrrestodz.github.io/smile-food-/table.html?table=N` (the real `siteUrl` is already
  in `brand.json`). Opening `/table.html` without a QR asks for the table number.
- Table orders arrive **Pending** by default (Admin → Settings → *Auto-approve table orders* to
  change); final dine-in status is **Mark served**.
- Details: [docs/qr-codes.md](../../docs/qr-codes.md).

## 5. Admin first-run checks

Admin: `https://qrrestodz.github.io/smile-food-/admin/` (or the admin APK / desktop app).
Check **Settings**: shop info, WhatsApp `213781673388`, currency `DA`, order prefix `SF`,
dine-in on, auto-approve off, delivery zones; and the real menu is present (it comes from the
existing database).

## 6. Known gap vs. the original Smile Food apps

The original Smile Food site/apps include an **Announcements / area offers** feature:

- admin tab **Messages** (`admin/messages.js`, i18n keys, CSS);
- `supabase/customer-messages.sql` (tables/RPCs for announcements and area offers);
- customer app background watcher `AlertApi.java`, `CustomerAlertService.java`,
  `CustomerBootReceiver.java` plus `POST_NOTIFICATIONS`, location, foreground-service and
  boot permissions (and the admin app's location permission for the area-message form).

That feature is **not part of the platform template yet**, so the rebuilt customer/admin APKs
in this folder do **not** include announcements/area offers (the original project's database
objects are untouched). If Smile Food still uses announcements, keep the original customer
and admin APKs installed until the feature is ported into the template — ask and it can be
ported (the clone would then be rebuilt with the same key and a higher versionCode).

## 7. Brand / menu maintenance

From the platform root (`restaurant-platform\`):

```powershell
# change colors/phones/text in brand.json, then:
node scripts\apply-brand.mjs --dir restaurants\smile-food
# (does not change Android versionCodes)

# real menu edits: edit dev\legacy-data.json, then:
cd restaurants\smile-food
node dev\build-seed.mjs          # regenerates supabase\seed.sql + dev\mock\seed.json
node ..\..\scripts\apply-brand.mjs --dir .   # re-applies Smile Food settings (WA/prefix/currency)
# then run supabase\seed.sql or install.sql on a fresh database
```

## 8. Local preview (mock database, does not touch production)

```powershell
cd restaurants\smile-food
$env:PORT = '54322'; node dev\mock-server.mjs     # http://localhost:54322 (admin@myrestaurant.test / myrestaurant123)
# second terminal:
$env:BASE = 'http://localhost:54322'; node dev\smoke-test.mjs   # 38 checks
```

Mock mode is local only: the served `/brand.js` is overridden with the mock URL/key, while
`brand.json` keeps the real Supabase project.
