# Architecture

A clone is a self-contained static website + apps that talks **only** to its own Supabase
project. There is no server of our own and no shared backend between restaurants.

```
                    ┌──────────────────────────── Supabase project (one per restaurant) ─┐
 Customer phone ──► index.html  ──place_order / track_order──────────────────────────────► │  Postgres + RLS
                   (online orders, WhatsApp/call)                                          │  tables: labels, categories,
 Table phone   ──► table.html?table=N ──place_order (type=dine_in)──────────────────────► │  menu_groups, menu_items,
 (QR / manual)     (dine-in menu, cart, track)                                              │  supplements, delivery_zones,
 Table tablet  ──► table-app (WebView → table.html?table=N)                                 │  restaurant_settings, orders,
                   bound to a table, no login                                               │  order_items, admins,
                    │                                                                      │  api_rate_limits
 Admin phone   ──► admin-app (WebView → /admin/) ──Auth + orders/menu/settings───────────► │  RPCs: place_order, track_order,
                    │  OrderWatchService ──watch_orders (3 s)──────────────────────────────► │  edit_order, update_order_status,
 Admin PC      ──► desktop-app (Electron → /admin/)                                        │  delete_orders/trash_*, watch_orders
 Admin browser ──► /admin/                                                                  │
                    └──────────────────────────────────────────────────────────────────────┘
```

## Components

### Customer site — `index.html`
Single-page storefront in EN / FR / AR (full RTL for Arabic):

- Reads the menu, labels, supplements, delivery zones and settings from Supabase
  (`restaurant_settings` etc.); also embeds the menu built in `dev/legacy-data.json` as an
  instant/offline fallback.
- Cart, checkout (`place_order`), order tracking (`track_order` with a per-order token stored
  on the device), order history in `localStorage` namespaced by slug (`<slug>-orders-v1`).
- WhatsApp ordering text (`*Brand — …*`) and call buttons using `brand.phones` /
  `brand.whatsapp`; delivery fee by zone; pickup and (if enabled) dine-in entry points.
- “Get our Android app” download card pointing at `apps/customer-app/customer.apk`.

### Table ordering page — `table.html`
Standalone page for guests at a table and for the table tablet app:

- Table number comes from `?table=N`, or from the page's **Table** chip (picker dialog when the
  URL has none). A phone opening `/table.html` without a table is asked for the table number.
- Shows the live menu with size options and supplements, persists the cart per table
  (`rp_cart_<table>`), sends the order with `place_order { type: 'dine_in', table_number }`
  (no name/phone needed), and tracks it with a status stepper (pending → approved →
  preparing → served).
- Same brand header (logo, name), 3 languages (EN/FR/AR + RTL), live polling, and
  `window.AndroidApp.setTable(v)` so the tablet app stores the table when changed in the page.
- `brand.features.dineIn` and the database switch `dine_in_enabled` can close table ordering
  without touching the page HTML.

### Admin dashboard — `admin/`
Static SPA loaded from `/admin/` (and wrapped by the admin APK and the Electron desktop app):

- **Auth:** Supabase email/password (`admins` table + `is_admin()`); session in
  `localStorage` (`<slug>-admin-session-v1`).
- **Orders board:** all channels in one list with channel chips and filters (Delivery /
  Pick-up / Dine-in, status, search by number/name/table); approve, reject, start preparing,
  out for delivery, delivered, **Mark served**, print receipt (`window.print()`), WhatsApp
  message to the customer (hidden when there is no phone number), auto-refresh and sound /
  browser notification for new orders (suppressed inside the Android app where the native
  service alerts).
- **Menu editor:** categories, groups, items, prices, supplements, availability, images —
  writes directly to Supabase as an admin.
- **Settings:** shop info / WhatsApp / currency / coordinates / map URL, ordering switch,
  dine-in switch, **auto-approve table orders**, order number prefix, delivery zones,
  **table QR code print sheet** (bundled `qrcode.min.js`, no CDN needed).

### Android apps — `apps/`
All three are plain WebView shells (no Gradle, no third-party libs) built by each app's
`build.ps1` with `aapt2` + `javac` + `d8` + `zipalign` + `apksigner`, signed by the shared
clone key `restaurants/<slug>/signing/android.jks`.

| App | Package | Start URL | Extras |
|-----|---------|-----------|--------|
| `customer-app` | `<pkgBase>.app` | `<siteUrl>/` | full-screen WebView, dialer/WhatsApp/maps links, offline page with retry, in-app update check (`apps/customer-app/version.json` → `customer.apk`) |
| `admin-app` | `<pkgBase>.admin` | `<siteUrl>/admin/` | plus `OrderWatchService` + `WatchApi` (polls `watch_orders` every 3 s with the publishable key), high-priority notifications, boot receiver, 15-minute watchdog, test-alert / test-sound, in-app updates |
| `table-app` | `<pkgBase>.table` | `<siteUrl>/table.html?table=N` | **no login**; table number bound on first launch (native dialog) or with `am start --es table 5`; immutable/persisted in `SharedPreferences` (`restaurant_table` / `bound_table`) and pushed to the page via `AndroidApp`; immersive screen-on mode; back navigates in the page, double back exits |

### Desktop dashboard — `desktop-app/`
Electron main process (`main.js`) loading `<siteUrl>/admin/` from `brand.json` / `desktop.config.json`:

- branded window title / icon / app id (`brand.desktop.*`), remembered window bounds, single
  instance, optional tray (`tray`), optional close-to-tray, optional auto-launch, fullscreen/kiosk
  options for the config; external links open in the default browser; notifications allowed;
  `window.print()` opens the system print dialog; clean offline error page with retry.
- Packaged by `build.ps1` with `@electron/packager` into `dist/<Product>-win32-x64/` and a `.zip`
  (product name from `brand.json` → `desktop.productName`).
- `RESTAURANT_ADMIN_URL` env var overrides the URL (useful with the mock server).

## Brand pipeline

`brand.json` is the single source of truth. `scripts/apply-brand.mjs` reads it and:

1. **Generates** `brand.js` (`window.BRAND` + `window.RESTAURANT_CONFIG` for Supabase) and
   `brand.css` (`--b-*` tokens + shared admin tokens `--cr`, `--bg`, `--ink`, …). All pages load
   `brand.js` (and `brand.css` after `admin.css`). The old global name `RESTAURANT_CONFIG` is
   used everywhere (index.html, table.html, admin/app.js, mock server).
2. **Web pages:** titles, brand headings, logo alt, APK download names, WhatsApp order text,
   page title JS, static menu taglines + currency (`دج` for Arabic when currency is `DA`),
   phone numbers everywhere (call buttons, `tel:` links, footers, JS call sheets) via a
   previous-phones map stored in `brand.json._appliedPhones`, WhatsApp number, localStorage
   keys (`<slug>-orders-v1`, `<slug>-edit-v1`, `<slug>-admin-*`), `<meta name="theme-color">`.
3. **Admin i18n:** WhatsApp order message text (EN/FR/AR) and the WhatsApp example hint.
4. **SQL:** patches `supabase/seed.sql` settings (whatsapp, currency, order prefix), syncs
   `dev/mock/seed.json` for local preview, and regenerates `supabase/install.sql` +
   `supabase/dine-in.sql` with `dev/build-sql.mjs`.
5. **Android:** moves each app's source under the new package (`dz.<slug>.app|admin|table`),
   rewrites package declarations and fully-qualified references, manifest `package`/label,
   `START_URL`, `HOME_HOST`, `HOME_PREFIX`, `APP_NAME`, `VERSION_URL`, `APK_URL`,
   `UPDATE_PREFS`, UA suffix, offline-page colours/text, `WatchApi` Supabase URL + key,
   notification title/colour, `build.ps1` certificate name, README paths/names.
6. **Desktop:** `desktop-app/package.json` (name, productName, description, author) and
   `desktop.config.json` (`adminUrl = siteUrl + /admin/`).
7. **Icons / logo:** `--logo` installs `img/logo.webp` (+ `logo-440.webp`) and points the static
   `<img src>` at it; `--icon` replaces `tools/icon-source.png` / `desktop-app/tools/icon.png`
   and runs each app's `make-icons.ps1` to regenerate launcher icons, `icon-512.png`, site
   favicon and apple-touch-icon.

## Database (Supabase)

Full schema is in `template/supabase/schema.sql`; `install.sql` = schema + demo seed in one
transaction (`dev/build-sql.mjs`). `dine-in.sql` is the idempotent upgrade for databases
created from the older Smile Food schema.

**Tables:** `admins` (auth user ids allowed to administer), `labels` (supplement groups),
`categories`, `menu_groups` (size groups per category, e.g. M/L/XL), `menu_items` (prices
jsonb, options, visibility), `supplements`, `delivery_zones` (fee/order/active),
`restaurant_settings` (single row id=1: shop jsonb, whatsapp, currency, ordering_enabled,
dine_in_enabled, dine_in_auto_approve, order_prefix), `orders` (+ `table_number`, `served_at`),
`order_items`, `api_rate_limits` (anti-spam).

**Order types & statuses**

- `type`: `delivery` | `pickup` | `dine_in`.
- `status`: `pending` → `approved` → `preparing` → (`out_for_delivery` for delivery →
  `delivered`), (`delivered` for pickup), (`served` for dine_in); `rejected` from pending /
  approved / preparing. `served` and `delivered` are final. The transition rules are enforced
  inside `update_order_status` (admin-only via `is_admin()`).
- Dine-in orders are created `approved` automatically when `dine_in_auto_approve = true`,
  otherwise `pending` for the admin to approve. If `dine_in_enabled = false`, table orders are
  refused with `DINE_IN_CLOSED`.
- Order numbers: `<PREFIX>-YYMMDD-NNNN` (prefix sanitised upper-case, max 8 chars, default `ORD`;
  date in Africa/Algiers timezone).

**RPCs**

- `place_order(p jsonb)` — validates items/prices/zones server-side (`price_order_items`),
  rate limits, requires phone for delivery/pickup, requires `table_number` for dine_in, returns
  the order (and tracking token/number). Public (`anon`).
- `track_order(p_token)` — customer tracking with the per-order token; returns public status
  fields only. `edit_order(p_token, p jsonb)` lets the customer adjust while still pending.
- `update_order_status(order_id, status, note)` — admin only, enforces transitions.
- `delete_orders` / `trash_list` / `trash_restore` / `trash_delete` / `trash_empty` — admin
  history management. `purge_trash()` — housekeeping.
- `watch_orders(p_since timestamptz default null)` — feed for the admin Android app. Granted to
  `anon, authenticated` intentionally: the APK poller holds only the publishable key. It
  returns `now_ms` plus at most 30 orders created after `p_since` within the last 24 h with
  **only** `order_number, total, type, table_number, currency, created_ms` (no name, phone or
  address), and excludes deleted orders.
- `norm_phone`, `is_admin`, `request_ip` / `rate_limit_hit` — helpers.

**Security model**

- RLS on every table: public read for menu/settings; writes for menu/settings only by an admin
  (`is_admin()` checks the JWT's `sub` against `admins`); `orders` / `order_items` readable by
  admins; customers only through the RPCs (security definer functions with
  `set search_path = public`), never direct table access.
- `place_order` has per-IP rate limiting (`api_rate_limits`) and server-side price calculation.
- Only the publishable key is ever shipped in the site and apps.

## Local development (`dev/`)

- `node dev/mock-server.mjs` — serves the site **and** an in-memory Supabase imitation
  (`/rest/v1/*`, Auth, RPCs, `/brand.js` overriding the URL/key to the mock) on
  `http://localhost:54321`. Data resets on restart. Admin login `admin@myrestaurant.test` /
  `myrestaurant123`. `MOCK_STATIC_ONLY=1` serves the site in offline/WhatsApp mode.
- `node dev/smoke-test.mjs` — 38 end-to-end checks (static pages, brand.js, online order +
  pricing + validation, dine-in order + idempotency + closed/auto-approve switches, status
  transitions incl. served finality, settings/prefix, delivery regression, anon `watch_orders`
  + PII-leak check).
- `node dev/build-seed.mjs` — regenerates `supabase/seed.sql` + `dev/mock/seed.json` from
  `dev/legacy-data.json` (menu data). `node dev/build-sql.mjs` — bundles `install.sql` +
  `dine-in.sql`.
- `dev/mock-server.mjs` is dev-only: never deploy `dev/` to production hosting (the clone
  script copies it for convenience, but the deployed site doesn't need it).
