# Go-live checklist (new restaurant)

Everything is static + Supabase, so the only services involved are: a Supabase project
(database + auth), a static web host, and the build machine for the apps.

## 0. What you need

- A free [Supabase](https://supabase.com) account (one **new project per restaurant**).
- A static host (GitHub Pages, Netlify, Cloudflare Pages, any web server) and the final site
  URL, e.g. `https://pizzahouse.example.com` or `https://user.github.io/pizza-house/`.
  The URL must allow paths under it (`/admin/`, `/apps/...`), so a project sub-path works too.
- For the APKs: **JDK 17+** and the Android SDK with `platforms;android-34` +
  `build-tools;35.0.0` (by default the build scripts look in
  `$env:TEMP\android-build\sdk`, or pass `-Sdk <path>`).
- For the desktop app: **Node.js 20+** (the first build downloads Electron ~100 MB).
- Logo (wide, transparent PNG/WebP/JPG) and a square app icon (512×512 PNG, ideally with the
  emblem filling the square — the icon generator also accepts a wide wordmark and crops its
  left emblem).

## 1. Create the clone

```powershell
cd restaurant-platform
pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Name "Pizza House" `
     -SupabaseUrl https://YOURPROJECT.supabase.co -SupabaseKey sb_publishable_XXXX `
     -SiteUrl https://pizzahouse.example.com `
     -Phones "0555112233,0661445566" -WhatsApp 213555112233 -OrderPrefix PH `
     -TaglineEn "Hot pizza, fast" -Logo .\logo.png -Icon .\icon.png
```

(You can pass the Supabase values later instead — the clone starts in mock mode until you
edit `brand.json` and re-run `node scripts\apply-brand.mjs --dir restaurants\pizza-house`.)

This creates `restaurants\pizza-house\` with:

- `brand.json` — the restaurant's settings (name, colors, phones, Supabase, URLs, ids);
- the branded site (`index.html`, `table.html`, `admin/`), generated `brand.js` / `brand.css`;
- `supabase/install.sql`, `supabase/dine-in.sql`, `supabase/seed.sql` (with the restaurant's
  WhatsApp number, currency and order prefix in `restaurant_settings`);
- Android apps under `apps\{customer,admin,table}-app\` with package ids
  `dz.<slug>.app`, `dz.<slug>.admin`, `dz.<slug>.table` and the new colors/URLs;
- `desktop-app/` configured with the product name + `adminUrl`.

## 2. Database (Supabase)

> First time creating a Supabase project? The same steps with every click and SQL snippet are
> in [supabase-from-zero.md](supabase-from-zero.md).

1. Create the project (choose the region closest to Algeria / your users; set a database
   password and keep it safe). Wait until the database is ready.
2. Open **SQL Editor → New query**, paste the whole of
   `restaurants\pizza-house\supabase\install.sql`, **Run**. It runs in one transaction and
   creates the schema, RLS policies, RPCs, rate limits and the demo menu (`notify pgrst`
   reloads the API cache).
   - Re-running is safe (idempotent).
   - The demo menu is a starter — replace it in Admin → Menu (or edit `dev/legacy-data.json`,
     run `node dev/build-seed.mjs`, and upload the new menu in Supabase).
3. Create the admin login: **Authentication → Users → Add user** (email + password, confirm
   the user). Then in SQL Editor register that user as an admin:
   ```sql
   insert into public.admins (user_id)
   select id from auth.users where email = 'owner@example.com'
   on conflict do nothing;
   ```
   (Only users listed in `public.admins` can log in to `/admin/`; keep **Allow new users to
   sign up** disabled in Authentication → Providers → Email.)
4. Copy the project's **Project URL** and **anon / publishable key** from **Project Settings →
   API** (or the "Connect" dialog). Never use the `service_role` / secret key in the website or
   apps.

> Already have an older Smile Food-style database? Run `supabase/dine-in.sql` once instead of
> `install.sql` — it adds table ordering, `served`, order prefix, the settings columns and the
> new `watch_orders`. See [restaurants/smile-food/README.md](../restaurants/smile-food/README.md).

## 3. Check `brand.json`

Open `restaurants\pizza-house\brand.json` and confirm:

```json
"siteUrl": "https://pizzahouse.example.com",
"supabase": { "url": "https://YOURPROJECT.supabase.co", "key": "sb_publishable_XXXX" },
"colors": { "primary": "#...", "accent": "#...", ... },
"features": { "delivery": true, "pickup": true, "dineIn": true, "dineInAutoApprove": false }
```

If you changed anything, apply it:

```powershell
node scripts\apply-brand.mjs --dir restaurants\pizza-house
```

This regenerates `brand.js`/`brand.css`, the pages, seed SQL, Android constants and desktop
config. (`brand.features.dineInAutoApprove` is only the default for generated files — the live
switch is Admin → Settings → *Auto-approve table orders*, stored in the database.)

## 4. Deploy the website

Upload the **contents** of `restaurants\pizza-house\` to the host so that these URLs work:

- `https://<site>/` → `index.html` (customer site)
- `https://<site>/table.html?table=5` → table ordering
- `https://<site>/admin/` → `admin/index.html`
- `https://<site>/brand.js`, `brand.css`, `fonts/`, `img/`, `favicon.png`,
  `apple-touch-icon.png`
- `https://<site>/apps/customer-app/customer.apk` + `version.json`
- `https://<site>/apps/admin-app/admin.apk` + `version.json`
- `https://<site>/apps/table-app/table.apk` + `version.json` (no update check for table app)

You can skip `dev/`, `desktop-app/`, `signing/` and `supabase/` on the web host (keep them
locally). On GitHub Pages / Netlify / Cloudflare Pages just point the publish directory at the
clone folder (root = clone folder, not a subfolder).

## 5. Build the apps

```powershell
pwsh -File restaurants\pizza-house\apps\customer-app\build.ps1   # -> apps\customer-app\customer.apk
pwsh -File restaurants\pizza-house\apps\admin-app\build.ps1      # -> apps\admin-app\admin.apk
pwsh -File restaurants\pizza-house\apps\table-app\build.ps1      # -> apps\table-app\table.apk
pwsh -File restaurants\pizza-house\desktop-app\build.ps1         # -> desktop-app\dist\...zip
```

- The first APK build creates the signing key `restaurants\pizza-house\signing\android.jks`
  (alias `restaurant`, password `Restaurant-Android-Key-2026`, stored in `build.ps1`). **Back
  it up.** Every future update of the three apps must be signed with the same key, or phones
  will refuse to install over the old app. The key is shared by all three apps of this clone
  and unique per clone.
- After building, upload the new `apps\*\*.apk` and `version.json` files to the host (the APKs
  served by the site are the ones the in-app updater downloads).
- Build all of them + the desktop app in one shot with
  `new-restaurant.ps1 ... -BuildApps`.

## 6. Install on devices

**Customer app (optional):** share `https://<site>/apps/customer-app/customer.apk` (the
website's welcome card links to it, saved as `<Name>.apk`).

**Admin phone (recommended for the owner / cashier):**
1. Install `apps/admin-app/admin.apk` (saved from `/admin/` login page as `<Name>Admin.apk`).
2. Open it once, log in, **Allow** notifications (Android 13+), and allow background running
   when the system asks; on Xiaomi/Huawei/Oppo/Vivo/Samsung enable **Autostart**.
3. The first launch posts a test alert. Swipe the app away, place a test order and confirm the
   notification arrives within ~3 s. Details: `apps/admin-app/README.md`.

**Admin PC (optional):** unzip `desktop-app\dist\<Product>-win32-x64.zip` anywhere and run
`<Product>.exe` (or create a shortcut). It opens the same `/admin/` dashboard in its own window.

**Tablets (dine-in):**
1. Install `apps/table-app/table.apk` on each tablet.
2. On first launch enter the table number, or bind by ADB:
   `adb shell am start -n dz.pizzahouse.table/.MainActivity --es table 5`
   (the page's Table button also works and writes the number back into the app).
3. Start it (it runs full-screen, screen stays on). See [qr-codes.md](qr-codes.md).

**Guests' phones (dine-in):** print the table QR sheet from Admin → Settings → **Table QR
codes** (choose range e.g. 1–10 or a custom list like `1,2,3,VIP`), print, and put one card
on each table. A guest scanning it lands on `table.html?table=N`; opening `table.html` without
a QR also asks for the table number.

## 7. Admin first-run settings

Log in at `https://<site>/admin/` (or in the desktop / admin phone app) and check **Settings**:

- Shop name address, map link, coordinates, currency, WhatsApp number (international digits,
  no `+`, e.g. `213555112233`).
- **Ordering enabled** (online) and **Dine-in** switch; **Auto-approve table orders** (default
  off → table orders arrive *Pending* and wait for approval).
- **Order number prefix** (e.g. `PH`, default from `brand.json.orderPrefix`; numbers look like
  `PH-261224-0001`).
- Delivery zones and fees.
- Menu: categories / items / prices / supplements (`demo` content until you edit it).

## 8. Go-live smoke test

- [ ] Customer site loads in all 3 languages; menu comes from Supabase; logo + name correct.
- [ ] Place a delivery order → appears in Admin → Orders (Delivery) with correct fee; approve →
      start preparing → out for delivery → delivered; customer tracking updates.
- [ ] Place a pick-up order → flows through to delivered.
- [ ] Open `table.html?table=3` on a phone: table chip shows 3, order arrives Pending with
      *Table 3*; approve → start preparing → **Mark served**; the table page stepper shows
      Served; the order can’t be edited after served.
- [ ] Disable *Dine-in* in Settings → table page shows closed / refuses orders; re-enable.
- [ ] Enable *Auto-approve table orders* → new table order arrives already Approved.
- [ ] Admin phone: notification for a new online order and a new table order (with table
      number) while the app is swiped away; test alert works.
- [ ] Desktop app opens the dashboard; printing the QR sheet opens the print dialog with one
      card per table.
- [ ] APK links on the site download the new apps; the admin/customer apps show the update
      dialog when `version.json` has a higher versionCode.
- [ ] Optional local regression: `cd restaurants\pizza-house; node dev\mock-server.mjs` +
      `node dev\smoke-test.mjs` (mock DB, doesn't touch production).

## Updating a live restaurant later

- **Site / menu / settings:** edit in Admin or redeploy the changed static files (menu and
  settings live in Supabase; no redeploy needed for those).
- **Brand / phone / URL / Supabase change:** edit `brand.json` → run `apply-brand.mjs` →
  redeploy site + rebuild apps that embed the URL/key (customer/admin/table `MainActivity`,
  admin `WatchApi`, desktop config).
- **App update:** bump `versionCode`/`versionName` in the app's `AndroidManifest.xml` **and**
  `version.json` (same values, update `notes`), build, upload the APK + `version.json` to the
  same paths. Installed customer/admin apps then prompt users to update. The table app has no
  in-app updater — reinstall over it (same key, data kept) or use your MDM.
