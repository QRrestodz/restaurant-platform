# Table QR codes, phone ordering & tablet binding

Table ordering works with three kinds of devices, all using the same `table.html` page and the
same Supabase database:

1. **Tablets on the tables** — the `table-app` APK, no login, bound to a table.
2. **Guests' phones via QR** — one QR code per table printed from the admin dashboard.
3. **Guests' phones via manual entry** — opening `/table.html` directly asks for the table
   number.

The order is always stored with `type = 'dine_in'` and `table_number = <N>`, so it appears in
Admin → Orders under the Dine-in filter with a **Table N** pill, and in the admin phone's
background notifications (`Dine-in · Table N`).

## The table URL

```
<siteUrl>/table.html?table=N
```

- `N` can be a number (`1`, `12`) or a short code (`A3`, `VIP`, `TERRACE-2`) — the QR sheet and
  the table picker accept numbers 1–200 or custom labels like `1,2,3,10,A1`.
- `<siteUrl>` is `brand.json.siteUrl` (e.g. `https://qrrestodz.github.io/smile-food-`). The
  admin page reads it from `brand.js`. If `siteUrl` is still the placeholder
  `https://example.com`, the QR generator falls back to the current admin page origin, so you
  can test on a phone on the same Wi-Fi/LAN; for production set the real `siteUrl` in
  `brand.json` and re-run `apply-brand`, otherwise printed QR codes would point to the wrong
  host.

## Opening the table page

- **With `?table=N`** (QR scan / tablet app): the header shows the **Table N** chip and the
  menu opens immediately for that table. If the page has no valid table, a dialog asks
  “Which table are you at? Enter the number written on your table.” The number can be changed
  any time from the Table chip (picker dialog); it updates the URL (`history.replaceState`),
  so refreshing keeps the table.
- **Without `?table`** (`/table.html`): the guest is asked for the table number (manual
  entry), then the same menu opens.
- The menu shows categories, items with size options and supplements, a cart saved per table in
  `localStorage` (`rp_cart_<table>`), and the order tracking overlay with a status stepper
  (Pending → Approved → Preparing → **Served**). Recent orders for the table are kept in
  `rp_dine_orders_v1`.
- If table ordering is disabled in Admin → Settings (*Table ordering (dine-in)* off, i.e.
  `dine_in_enabled = false`), the page shows that table ordering is closed and the database
  refuses table orders (`DINE_IN_CLOSED`). If *Auto-approve table orders* is on
  (`dine_in_auto_approve = true`), new table orders start **Approved**; by default they arrive
  **Pending** and the admin approves them.

## Printing the QR sheet (admin)

1. Open the admin dashboard (`/admin/`, admin APK, or desktop app) → **Settings**.
2. Find the **Table QR codes** card.
   - **From table / To table** — a range, e.g. `1` to `10` (allowed 1–200, max 60 tables).
   - **Or a custom list of tables** — e.g. `1,2,3,10,A1` (comma / space separated; overrides
     the range).
3. Click **Print QR sheet**. A print layout is generated (3 cards per row, one print-safe
   card per table: table label, QR code, “Scan to order from your table”, restaurant name) and
   the browser/Android/desktop print dialog opens.
   - In the desktop app or browser choose a printer or *Save as PDF*.
   - In the admin Android app, the system Android print dialog opens.
4. Print on A4/A5, cut the cards, optionally laminate, and place one on each table.

Each QR code encodes `<siteUrl>/table.html?table=N` using the bundled `qrcode.min.js` (no
internet/CDN needed once the admin page is loaded). The card under the inputs shows
`Codes point to: <siteUrl>/table.html?table=N` so you can verify the host before printing.

> Print in **Chrome/Edge/Electron** for best results; the print stylesheet hides the dashboard
> and shows only the QR sheet. `window.print()` uses the system print dialog.

### QR troubleshooting

- **QR points to the wrong address** → `brand.json.siteUrl` is wrong or still `example.com`.
  Fix it, run `node scripts\apply-brand.mjs --dir restaurants\<slug>`, redeploy, then print
  again.
- **“QR code library not loaded”** → `admin/qrcode.min.js` is missing from the deploy. Upload
  the whole `admin/` folder.
- **“Enter table numbers from 1 to 200…”** → the custom list has an empty/invalid token or
  too many entries (max 60).
- **Code scans but the page is blank / 404** → the hosting URL must include `table.html`
  relative to the site root (`<siteUrl>/table.html`). If the site is hosted in a sub-path
  (e.g. GitHub Pages `/smile-food-/`), `siteUrl` must include that sub-path.

## Guest phone without a QR code

Share `<siteUrl>/table.html` (or a link on the site if you add one). The guest enters the
table number in the dialog and continues. The customer site's welcome screen also has an
**Order at table** button (shown while `features.dineIn` is true in `brand.js`) that opens
`table.html`.

## Table tablet app (`apps/table-app/table.apk`)

The tablet app is a kiosk-style WebView for tablets placed on the tables:

- **No login, no table picker on start** once bound. First launch shows a native dialog
  “Which table is this tablet for?”; the value is saved on the device
  (`SharedPreferences`: `restaurant_table` / `bound_table`).
- **Change the table later** in any of these ways:
  1. Tap the **Table** chip at the top of the menu page and enter the new number — the page
     calls `AndroidApp.setTable(v)` and the app saves it for next launch, and the page opens
     `?table=V`.
  2. From the page chip when the app's stored table is missing.
  3. Provision in bulk with ADB / MDM (no UI interaction needed):
     ```powershell
     adb shell am start -n dz.<slug>.table/.MainActivity --es table 5
     # e.g. for Smile Food:  -n dz.smilefood.table/.MainActivity --es table 5
     ```
     The activity reads the `table` string extra and stores it; if the app is already running
     the page receives the new table.
- **Kiosk behaviour:** immersive full-screen (system bars hidden), screen kept on
  (`FLAG_KEEP_SCREEN_ON`), back button navigates inside the menu page, double-press back
  exits, external links open in the browser, offline page with *Try again*.
- **Install & bind a batch of tablets:**
  ```powershell
  adb install -r restaurants\<slug>\apps\table-app\table.apk
  for ($t = 1; $t -le 8; $t++) {
    if ($t -gt 1) { adb -s <serial-of-tablet-$t> install -r ...\table.apk }
    adb -s <serial-of-tablet-$t> shell am start -n dz.<slug>.table/.MainActivity --es table $t
  }
  ```
  (With one tablet connected at a time, omit `-s <serial>`.) The tablet opens
  `<siteUrl>/table.html?table=<t>` and remembers the table across reboots/app restarts.
- The table app **has no in-app auto-update** (unlike customer/admin). To update it, install
  the new `table.apk` over the old one (`adb install -r ...`, same signing key → data kept) or
  push it through your MDM.
- The app embeds only `START_URL`, `HOME_HOST`, `HOME_PREFIX` and `APP_NAME` (from
  `brand.json` via `apply-brand`); the menu, prices, settings and branding come from the
  website and Supabase, so menu changes appear on all tablets immediately.

## Quick test on your own phone

1. Run the mock server locally (`cd restaurants\<slug>; node dev\mock-server.mjs`). On a phone
   connected to the same Wi-Fi use `http://<PC-IP>:54321/table.html?table=3` (the mock binds
   localhost by default — use a tunnel or deploy to a staging URL to test from a phone against
   a real host).
2. Or after deploying: scan a table QR with the phone camera → browser opens
   `<siteUrl>/table.html?table=N` → add items → **Send order** → order shows
   `Pending` (or `Approved` with auto-approve) → approve/start preparing/mark served in the
   admin → the phone updates to **Served** within a few seconds.
