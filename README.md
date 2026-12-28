# Restaurant Platform — white-label ordering (website + 3 APKs + desktop)

A cloneable, white-label multi-restaurant ordering platform. Every restaurant gets its own
copy of the folder, its own **Supabase project**, its own domain, and four branded apps —
all flowing into one admin dashboard:

| Channel | Where customers order | Where it lands |
|---------|-----------------------|----------------|
| **Delivery** | customer site `index.html` (WhatsApp / online order) | Admin → Orders (Delivery) |
| **Pick-up** | customer site `index.html` | Admin → Orders (Pick-up) |
| **Dine-in** | **tablet app** on the table (`table.html?table=N`, no login) **or** phone via the table QR / `table.html` (manual table number) | Admin → Orders (Dine-in, table pill) |

```
restaurant-platform/
├── template/                  ← brand-neutral template ("My Restaurant"), copy this
├── restaurants/
│   ├── smile-food/            ← first client clone (Smile Food branding, real menu, built APKs + desktop)
│   └── mega-pizza-jijel/      ← our first restaurant (Supabase project rkmwwszkispxkddbuqo; real menu + design applied, site URL/apps pending)
├── scripts/
│   ├── new-restaurant.ps1     ← copy template → restaurants/<slug> + apply brand + optional builds
│   └── apply-brand.mjs        ← apply brand.json to a site (web + Android + desktop + seed + icons)
└── docs/
    ├── architecture.md        ← how it works (data model, channels, apps, security)
    ├── supabase-from-zero.md  ← create a new Supabase project + install the database from scratch
    ├── go-live.md             ← step-by-step launch checklist for a new restaurant
    ├── cloning.md             ← new-restaurant.ps1 + brand.json reference
    └── qr-codes.md            ← table QR codes, phone ordering, tablet binding
```

## Quick start (local preview, no Supabase needed)

```powershell
cd template
node dev/mock-server.mjs          # http://localhost:54321 — customer site, table page, admin (mock DB)
# in a second terminal:
node dev/smoke-test.mjs           # end-to-end checks: online, dine-in, admin workflow, settings, watch feed
```

- Customer site: <http://localhost:54321/>
- Table ordering: <http://localhost:54321/table.html?table=5>
- Admin: <http://localhost:54321/admin/> — login `admin@myrestaurant.test` / `myrestaurant123`

## Create a new restaurant

```powershell
pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Name "Pizza House" `
     -SupabaseUrl https://xxxx.supabase.co -SupabaseKey sb_publishable_xxx `
     -SiteUrl https://pizzahouse.example.com -Logo .\logo.png -Icon .\icon.png
```

That creates `restaurants\pizza-house\` with the brand applied to the site, admin, Android
apps (`dz.pizzahouse.*`), desktop app and SQL seed. Then follow
[docs/go-live.md](docs/go-live.md). Add `-BuildApps` to build the APKs + desktop app in the
same run. All options: [docs/cloning.md](docs/cloning.md).

To change something later, edit `restaurants/<slug>/brand.json` and run:

```powershell
node scripts\apply-brand.mjs --dir restaurants\<slug>
```

## What gets built

| App | Folder | Output | Notes |
|-----|--------|--------|-------|
| Customer Android APK | `apps/customer-app/` | `customer.apk` | WebView of the site; links to `/apps/customer-app/customer.apk` |
| Admin Android APK | `apps/admin-app/` | `admin.apk` | Admin dashboard + background new-order alerts (polls `watch_orders`, no Firebase) |
| Table Android APK | `apps/table-app/` | `table.apk` | No login; bound to a table number; tablet kiosk |
| Windows desktop dashboard | `desktop-app/` | `dist/<Product> -win32-x64/` (+ `.zip`) | Electron wrapper around the admin dashboard |
| SQL | `supabase/` | `install.sql` (new DB) · `dine-in.sql` (migration for an older DB) | Schema + demo menu; safe to re-run |

Build scripts:

```powershell
pwsh -File restaurants\<slug>\apps\customer-app\build.ps1    # JDK 17+ and Android SDK android-34 + build-tools 35
pwsh -File restaurants\<slug>\apps\admin-app\build.ps1
pwsh -File restaurants\<slug>\apps\table-app\build.ps1
pwsh -File restaurants\<slug>\desktop-app\build.ps1          # Node 20+; downloads Electron on first run
```

## Key rules

- **One Supabase project per restaurant.** Each clone has its own `brand.json` → `supabase.url` /
  `supabase.key`, its own `install.sql`, and the Android apps hard-code that project in
  `WatchApi.java` / `brand.js`. Nothing is shared between restaurants.
- **Brand lives in `brand.json`.** `brand.js` + `brand.css` and all branded strings are
  generated from it by `scripts/apply-brand.mjs` (don't edit `brand.js`/`brand.css` by hand).
- **Template is mock-mode by default** (`http://localhost:54321` + `mock-anon-key`). A clone
  gets the real Supabase URL/key passed to `new-restaurant.ps1` (or edited in `brand.json`).
- **The public key is public.** Only the anon/publishable key ever goes into the site/apps —
  never a `service_role` / secret key.
- **Table orders** arrive as Pending unless *Auto-approve table orders* is enabled in Admin →
  Settings (`dine_in_auto_approve`). Dine-in has its own final status **Served**.
- **Background alerts feed** (`watch_orders`) is callable with the publishable key and
  returns only order number, total, type, table number, currency and time — no customer data.

## Restaurants

| Slug | Brand | Status |
|------|-------|--------|
| `smile-food` | Smile Food (`dz.smilefood.*`, `https://qrrestodz.github.io/smile-food-/`) | Cloned with real Smile Food menu + branding; APKs and desktop app built; DB migration `dine-in.sql` ready to run on the existing project — see [restaurants/smile-food/README.md](restaurants/smile-food/README.md) |
| `mega-pizza-jijel` | Mega Pizza Jijel (`dz.megapizzajijel.*`) | **In progress** — wired to our own Supabase project `rkmwwszkispxkddbuqo`; schema installed, prefix `MPJ`, real menu (140 items / 18 categories) + phones/WhatsApp/address synced live, Airbnb-inspired design layer applied (`DESIGN.md` + `design.css`), temporary wordmark/icons. Pending: official logo, delivery-zone confirmation, site URL/hosting, app builds — see [restaurants/mega-pizza-jijel/README.md](restaurants/mega-pizza-jijel/README.md) |
| `template` | My Restaurant (placeholder) | Template / local mock DB |

The original reference site in `..\smile food\` is left untouched.
