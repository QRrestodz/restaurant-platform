# Supabase from zero (new restaurant)

Complete walkthrough to create a brand-new Supabase project for a restaurant and connect a
fresh clone to it. No prior database, no SQL knowledge needed — just copy/paste.

> One Supabase project **per restaurant**. Never share a project between two restaurants.

## 1. Create the project (Supabase dashboard)

1. Go to <https://supabase.com> → sign in → **New project** (create an organization first if
   asked — "Personal" is fine).
2. Fill in:
   - **Project name**: the restaurant slug, e.g. `pizza-house`.
   - **Database password**: click **Generate a password** and save it somewhere safe (you only
     need it for direct database access; the website/apps never use it).
   - **Region**: the closest to Algeria — **Paris (eu-west-3)** or **Frankfurt (eu-central-1)**.
   - **Plan**: Free.
3. Click **Create new project** and wait until the dashboard says the project is ready
   (~1–2 minutes).

## 2. Create the clone (so you have the SQL file)

From `restaurant-platform\`:

```powershell
pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Name "Pizza House" `
  -SiteUrl https://pizzahouse.example.com -OrderPrefix PH `
  -Phones "0555112233,0661445566" -WhatsApp 213555112233 `
  -Logo .\logo.png -Icon .\icon.png
```

This creates `restaurants\pizza-house\` with `supabase\install.sql` already carrying the
restaurant's WhatsApp number, currency and order prefix in the seed.

(You can also pass `-SupabaseUrl` and `-SupabaseKey` now if you already copied them in step 5;
otherwise the clone starts in mock mode until you set them in `brand.json`.)

## 3. Install the database

1. In the Supabase dashboard open **SQL Editor → New query**.
2. Open `restaurants\pizza-house\supabase\install.sql` in a text editor, copy the **whole**
   file, paste it into the editor.
3. Click **Run**. Expect **"Success. No rows returned"**.

`install.sql` is one transaction (schema + demo menu seed, ~100 KB) and creates:

- **Tables:** `admins`, `labels`, `categories`, `menu_groups`, `menu_items`, `supplements`,
  `delivery_zones`, `restaurant_settings`, `orders`, `order_items`, `api_rate_limits`;
- **Row Level Security** policies on every table (public read for menu/settings, admin-only
  writes, orders via RPCs only);
- **Functions (RPCs):** `place_order`, `track_order`, `edit_order`, `update_order_status`,
  `delete_orders`, `trash_list`, `trash_restore`, `trash_delete`, `trash_empty`,
  `purge_trash`, `watch_orders`, `price_order_items`, `norm_phone`, `is_admin`,
  `request_ip`, `rate_limit_hit`;
- **Grants** (`place_order`/`track_order`/`watch_orders` callable with the publishable key,
  admin RPCs only for authenticated users);
- **Seed:** demo menu (Burgers / Tacos / Pizzas / Machawi…, 93 items, 14 categories), 3 delivery
  zones, and the single `restaurant_settings` row (`id = 1`) with the clone's WhatsApp,
  currency and order prefix;
- `notify pgrst, 'reload schema'` at the end so the REST API picks everything up immediately.

Safe to re-run: tables/policies/functions use `if not exists` / `create or replace`, seed
inserts use `on conflict do nothing`, and existing orders or edited menu are never dropped.

**Later menu changes:** edit `restaurants\pizza-house\dev\legacy-data.json`, then from the
clone folder run:

```powershell
node dev\build-seed.mjs
node ..\..\scripts\apply-brand.mjs --dir .
# paste supabase\seed.sql in SQL Editor → Run (on a fresh DB, or to add missing seed rows)
```

## 4. Create the admin login

Only users listed in `public.admins` can open `/admin/`.

1. **Authentication → Users → Add user → Create new user**:
   - email: the owner's / manager's email,
   - password: choose a strong one,
   - enable **Auto Confirm User** (so no confirmation email is needed).
2. Register that user as an admin — SQL Editor:

   ```sql
   insert into public.admins (user_id)
   select id from auth.users where email = 'owner@example.com'
   on conflict do nothing;
   ```

3. Verify:

   ```sql
   select u.email, (a.user_id is not null) as is_admin
   from auth.users u
   left join public.admins a on a.user_id = u.id
   order by u.created_at;
   ```

   Every dashboard user must show `is_admin = true`. For more staff, repeat step 1 then the
   `insert` with their email.

4. Turn off public signups: **Authentication → Sign In / Providers → Email** (wording varies
   by dashboard version: *Allow new users to sign up* / *Enable sign ups*) → **OFF**. Keep the
   Email provider enabled for password login. Forgot password: reset it from the Users tab.

## 5. Copy the URL + publishable key

1. **Project Settings → API** (or the **Connect** button): copy
   - **Project URL** — `https://<project-ref>.supabase.co`
   - **API key**: the **publishable** key `sb_publishable_…` (the legacy `anon` JWT key also
     works). **Never** use the `service_role` / secret key in the website or apps — the
     publishable key is public by design and the database rules protect the data.
2. Put both values into `restaurants\pizza-house\brand.json` (`supabase.url`, `supabase.key`)
   and apply:

   ```powershell
   node scripts\apply-brand.mjs --dir restaurants\pizza-house
   ```

   or in one command:

   ```powershell
   node scripts\apply-brand.mjs --dir restaurants\pizza-house `
     --supabase-url https://<project-ref>.supabase.co --supabase-key sb_publishable_XXXX
   ```

   This updates `brand.js` (site, table page, admin), `WatchApi.java` (admin APK), the seed
   settings (`install.sql` / `dine-in.sql`) and the desktop config. Rebuild the apps afterwards
   if they were already built.

## 6. Verify the database

In SQL Editor:

```sql
-- settings: your prefix / WhatsApp / currency, dine-in on, auto-approve off
select order_prefix, whatsapp, currency, ordering_enabled,
       dine_in_enabled, dine_in_auto_approve
from public.restaurant_settings where id = 1;

-- seed counts (demo: 93 items, 14 categories, 3 zones)
select (select count(*) from public.menu_items) as items,
       (select count(*) from public.categories) as categories,
       (select count(*) from public.delivery_zones) as zones;

-- RPCs present
select proname
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('place_order','track_order','edit_order','update_order_status',
                  'watch_orders','delete_orders','trash_list','trash_restore',
                  'trash_delete','trash_empty','purge_trash')
order by proname;
```

## 7. Deploy and first run

1. Upload the clone's contents to the static host so `/`, `/table.html`, `/admin/` and
   `/apps/...` are reachable (see [go-live.md](go-live.md) §4).
2. Open `https://<site>/admin/` and log in with the user from step 4. If login works, the
   project URL/key in `brand.json` are correct.
3. **Settings**: shop info, coordinates, map link, delivery zones, WhatsApp, currency, order
   prefix, dine-in switches; then **Menu**: replace the demo menu with the real one.
4. Place a test order (delivery + `table.html?table=3`), approve/prepare/serve it in the
   dashboard, check the admin phone gets the alert.
5. **Table QR codes** (Admin → Settings) — codes use `brand.json.siteUrl`; set the real URL
   before printing.
6. Build the apps (`apps\*\build.ps1`, `desktop-app\build.ps1`) and install them (see
   [go-live.md](go-live.md) §5–6).

## Optional: automate project creation (Supabase Management API)

If you prefer creating projects from the command line, you need a **personal access token**
(<https://supabase.com/dashboard/account/tokens>) and an organization id. Then:

```powershell
$h = @{ Authorization = "Bearer $env:SUPABASE_ACCESS_TOKEN"; 'Content-Type' = 'application/json' }
Invoke-RestMethod -Method Post -Uri 'https://api.supabase.com/v1/projects' -Headers $h -Body (@{
  name = 'pizza-house'; organization_id = 'YOUR_ORG_ID'; region = 'eu-west-3';
  db_pass = 'A-STRONG-DB-PASSWORD'; plan = 'free'
} | ConvertTo-Json)
```

The SQL steps (3–4) still need the SQL Editor, or a direct Postgres connection (`psql` /
`psycopg`) using the database password. The dashboard route above is simpler for a one-off.
