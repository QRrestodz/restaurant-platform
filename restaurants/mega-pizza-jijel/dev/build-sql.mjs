// Generates supabase/install.sql (= schema.sql + seed.sql) and keeps the
// dine-in migration (supabase/dine-in.sql) in sync with schema.sql.
// Usage: node dev/build-sql.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..');
const sql = path.join(root, 'supabase');
const schema = fs.readFileSync(path.join(sql, 'schema.sql'), 'utf8');
const seed = fs.readFileSync(path.join(sql, 'seed.sql'), 'utf8');

const brand = JSON.parse(fs.readFileSync(path.join(root, 'brand.json'), 'utf8'));

// ---- install.sql ----
const install =
`-- =====================================================================
-- ${brand.name} - ONE-PASTE INSTALL (schema + seed)
-- Paste this WHOLE file in Supabase -> SQL Editor -> Run.
-- It creates the tables, security rules and functions, then loads the
-- menu in supabase/seed.sql. Safe to re-run.
-- (Same as running schema.sql then seed.sql.)
-- =====================================================================

` + schema.replace(/^\s+/, '') + '\n\n' + seed.replace(/^\s+/, '');
fs.writeFileSync(path.join(sql, 'install.sql'), install.replace(/\r\n/g, '\n'));

// ---- dine-in.sql (migration for databases created before dine-in support) ----
function lastFunction(name) {
  const re = new RegExp('create or replace function public\\.' + name + '\\([\\s\\S]*?\\n\\$\\$;', 'g');
  const all = schema.match(re);
  if (!all || !all.length) throw new Error('function not found: ' + name);
  return all[all.length - 1];
}
const parts = ['place_order', 'track_order', 'update_order_status', 'watch_orders'].map(lastFunction);
const migration =
`-- =====================================================================
-- ${brand.name} - dine-in (table ordering) migration
-- Run this ONCE in the Supabase SQL Editor on a database that was created
-- with an older schema.sql (before table ordering existed). Fresh installs
-- that ran the current install.sql / schema.sql already have everything.
-- Safe to re-run.
-- =====================================================================
begin;

-- 1. settings: dine-in switches + order number prefix
alter table public.restaurant_settings
  add column if not exists dine_in_enabled boolean not null default true,
  add column if not exists dine_in_auto_approve boolean not null default false,
  add column if not exists order_prefix text not null default 'ORD';

-- 2. orders: table number, served timestamp, new type/status values
alter table public.orders
  add column if not exists table_number text,
  add column if not exists served_at timestamptz;

alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders add constraint orders_status_check
  check (status in ('pending','approved','rejected','preparing','out_for_delivery','delivered','served'));

alter table public.orders drop constraint if exists orders_type_check;
alter table public.orders add constraint orders_type_check
  check (type in ('delivery','pickup','dine_in'));

-- 3. functions (same definitions as schema.sql)
${parts.join('\n\n')}

-- 4. privileges (unchanged signatures, re-stated for clarity)
revoke all on function public.place_order(jsonb) from public, anon, authenticated;
grant execute on function public.place_order(jsonb) to anon, authenticated;
revoke all on function public.track_order(text) from public, anon, authenticated;
grant execute on function public.track_order(text) to anon, authenticated;
revoke all on function public.update_order_status(uuid, text, text) from public, anon, authenticated;
grant execute on function public.update_order_status(uuid, text, text) to authenticated;
revoke all on function public.watch_orders(timestamptz) from public, anon, authenticated;
grant execute on function public.watch_orders(timestamptz) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
`;
fs.writeFileSync(path.join(sql, 'dine-in.sql'), migration.replace(/\r\n/g, '\n'));
console.log('build-sql: wrote install.sql + dine-in.sql');
