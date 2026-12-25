-- =====================================================================
-- Smile Food - ONE-PASTE INSTALL (schema + seed)
-- Paste this WHOLE file in Supabase -> SQL Editor -> Run.
-- It creates the tables, security rules and functions, then loads the
-- menu in supabase/seed.sql. Safe to re-run.
-- (Same as running schema.sql then seed.sql.)
-- =====================================================================

-- =====================================================================
-- Restaurant platform — Supabase schema (menu, orders, admin dashboard, table ordering)
-- Run this ONCE in Supabase → SQL Editor, then run seed.sql.
-- Safe to re-run: tables/policies/functions are created idempotently and
-- existing data (orders, edited menu) is never dropped.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------

-- Users allowed to open the admin dashboard (rows are added manually, see
-- SETUP-GUIDE.md — creating an Auth user does NOT grant admin by itself).
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Ingredient / detail labels shown under dish names. `key` is referenced by
-- menu_items.ingredients (e.g. "chk" -> chicken / poulet / دجاج).
create table if not exists public.labels (
  key text primary key,
  name jsonb not null,                -- {en, fr, ar}
  position int not null default 0
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  position int not null default 0,
  emoji text not null default '🍽',
  name jsonb not null,                -- {en, fr, ar}
  note jsonb,                         -- {en, fr, ar} or null
  is_visible boolean not null default true,
  sides_label boolean not null default false, -- true = "Sides" instead of "Supplements"
  created_at timestamptz not null default now()
);

-- A group is a block of dishes inside a category that share the same size
-- columns (e.g. one table for "Soup", one for "Bourak"; or M/L/XL sizes).
create table if not exists public.menu_groups (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  position int not null default 0,
  title jsonb,                        -- {en, fr, ar} or null
  columns jsonb not null default '[""]'::jsonb check (jsonb_typeof(columns) = 'array'),
  created_at timestamptz not null default now()
);
create index if not exists menu_groups_category_idx on public.menu_groups (category_id, position);

create table if not exists public.menu_items (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  group_id uuid not null references public.menu_groups(id) on delete cascade,
  position int not null default 0,
  name jsonb not null,                -- {en, fr, ar}
  ingredients jsonb not null default '[]'::jsonb check (jsonb_typeof(ingredients) = 'array'),
  prices jsonb not null check (jsonb_typeof(prices) = 'array'), -- [300] or [500, 900, 1500]
  is_available boolean not null default true,
  is_visible boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists menu_items_group_idx on public.menu_items (group_id, position);
create index if not exists menu_items_category_idx on public.menu_items (category_id);

-- Category-level extras (supplements / sides). `prices` is usually one number
-- ([200]) but can vary by dish size, e.g. [100, 150, 200].
create table if not exists public.supplements (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id) on delete cascade,
  position int not null default 0,
  name jsonb not null,
  prices jsonb not null default '[0]'::jsonb check (jsonb_typeof(prices) = 'array'),
  is_available boolean not null default true
);
create index if not exists supplements_category_idx on public.supplements (category_id, position);

create table if not exists public.delivery_zones (
  id text primary key,
  position int not null default 0,
  name jsonb not null,
  fee numeric(10,2) not null default 0 check (fee >= 0),
  is_active boolean not null default true
);

create table if not exists public.restaurant_settings (
  id int primary key default 1 check (id = 1),
  shop jsonb not null default '{"lat":null,"lng":null,"url":"","addr":{"en":"","fr":"","ar":""}}'::jsonb,
  whatsapp text not null default '',
  currency text not null default 'DA',
  ordering_enabled boolean not null default true,        -- online orders (delivery / pickup)
  dine_in_enabled boolean not null default true,         -- table (dine-in) orders
  dine_in_auto_approve boolean not null default false,   -- true = table orders start approved
  order_prefix text not null default 'ORD',              -- order numbers: PREFIX-YYMMDD-NNNN
  updated_at timestamptz not null default now()
);

create sequence if not exists public.order_number_seq;

create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','preparing','out_for_delivery','delivered','served')),
  type text not null check (type in ('delivery','pickup','dine_in')),
  table_number text,
  customer_name text not null,
  customer_phone text not null,
  address text,
  location_lat double precision,
  location_lng double precision,
  zone_id text,
  zone_name jsonb,
  delivery_fee numeric(10,2) not null default 0 check (delivery_fee >= 0),
  subtotal numeric(10,2) not null check (subtotal >= 0),
  total numeric(10,2) not null check (total >= 0),
  notes text,
  language text not null default 'en' check (language in ('en','fr','ar')),
  status_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  approved_at timestamptz,
  preparing_at timestamptz,
  out_for_delivery_at timestamptz,
  delivered_at timestamptz,
  served_at timestamptz,
  rejected_at timestamptz
);
create index if not exists orders_created_at_idx on public.orders (created_at desc);
create index if not exists orders_status_idx on public.orders (status);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  item_id uuid references public.menu_items(id) on delete set null,
  position int not null default 0,
  name jsonb not null,                -- snapshot of the dish name
  size_label text,                    -- "M" / "L" / "XL" / null (single size)
  base_price numeric(10,2) not null check (base_price >= 0),
  supplements jsonb not null default '[]'::jsonb, -- [{id, name:{en,fr,ar}, price}]
  unit_price numeric(10,2) not null check (unit_price >= 0),
  qty int not null check (qty > 0 and qty <= 99),
  line_total numeric(10,2) not null check (line_total >= 0)
);
create index if not exists order_items_order_idx on public.order_items (order_id, position);

-- ---------------------------------------------------------------------
-- Helper functions
-- ---------------------------------------------------------------------

-- Normalise an Algerian phone number to 0XXXXXXXXX
-- ("+213 781 673 388" -> "0781673388").
create or replace function public.norm_phone(raw text)
returns text
language sql
immutable
as $$
  select regexp_replace(
           regexp_replace(coalesce(raw, ''), '[^0-9+]', '', 'g'),
           '^(\+|00)?213', '0');
$$;

-- True when the caller is a signed-in user listed in public.admins.
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------

alter table public.admins enable row level security;
alter table public.labels enable row level security;
alter table public.categories enable row level security;
alter table public.menu_groups enable row level security;
alter table public.menu_items enable row level security;
alter table public.supplements enable row level security;
alter table public.delivery_zones enable row level security;
alter table public.restaurant_settings enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- labels: everyone reads, admins write
drop policy if exists labels_read on public.labels;
create policy labels_read on public.labels
  for select to anon, authenticated using (true);
drop policy if exists labels_write on public.labels;
create policy labels_write on public.labels
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- categories: the public sees visible ones, admins see and edit everything
drop policy if exists categories_read on public.categories;
create policy categories_read on public.categories
  for select to anon, authenticated
  using (is_visible or public.is_admin());
drop policy if exists categories_write on public.categories;
create policy categories_write on public.categories
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- groups
drop policy if exists menu_groups_read on public.menu_groups;
create policy menu_groups_read on public.menu_groups
  for select to anon, authenticated
  using (
    public.is_admin()
    or exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
  );
drop policy if exists menu_groups_write on public.menu_groups;
create policy menu_groups_write on public.menu_groups
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- items (is_available = "sold out" is still shown to customers, is_visible = hidden)
drop policy if exists menu_items_read on public.menu_items;
create policy menu_items_read on public.menu_items
  for select to anon, authenticated
  using (
    public.is_admin()
    or (
      is_visible
      and exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
    )
  );
drop policy if exists menu_items_write on public.menu_items;
create policy menu_items_write on public.menu_items
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- supplements
drop policy if exists supplements_read on public.supplements;
create policy supplements_read on public.supplements
  for select to anon, authenticated
  using (
    public.is_admin()
    or exists (select 1 from public.categories c where c.id = category_id and c.is_visible)
  );
drop policy if exists supplements_write on public.supplements;
create policy supplements_write on public.supplements
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- delivery zones
drop policy if exists delivery_zones_read on public.delivery_zones;
create policy delivery_zones_read on public.delivery_zones
  for select to anon, authenticated
  using (is_active or public.is_admin());
drop policy if exists delivery_zones_write on public.delivery_zones;
create policy delivery_zones_write on public.delivery_zones
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- restaurant settings
drop policy if exists restaurant_settings_read on public.restaurant_settings;
create policy restaurant_settings_read on public.restaurant_settings
  for select to anon, authenticated using (true);
drop policy if exists restaurant_settings_write on public.restaurant_settings;
create policy restaurant_settings_write on public.restaurant_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- orders: only admins can read them; customers create them through place_order()
drop policy if exists orders_read on public.orders;
create policy orders_read on public.orders
  for select to authenticated using (public.is_admin());
drop policy if exists order_items_read on public.order_items;
create policy order_items_read on public.order_items
  for select to authenticated using (public.is_admin());

-- ---------------------------------------------------------------------
-- place_order: customer checkout (callable by anyone, validates everything
-- and recomputes every price from the database — client prices are ignored)
-- ---------------------------------------------------------------------
create or replace function public.place_order(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_settings public.restaurant_settings;
  v_type text;
  v_name text;
  v_phone text;
  v_addr text;
  v_notes text;
  v_lang text;
  v_lat double precision;
  v_lng double precision;
  v_zone public.delivery_zones;
  v_fee numeric(10,2) := 0;
  v_subtotal numeric(10,2) := 0;
  v_total numeric(10,2);
  v_item record;
  v_sup record;
  v_line record;
  v_items jsonb;
  v_sups jsonb;
  v_sup_ids jsonb;
  v_sup_id text;
  v_sup_price numeric(10,2);
  v_sup_idx int;
  v_count int := 0;
  v_variant int;
  v_qty int;
  v_base numeric(10,2);
  v_unit numeric(10,2);
  v_line_total numeric(10,2);
  v_label text;
  v_order_id uuid := gen_random_uuid();
  v_number text;
  v_now timestamptz := now();
  v_order_items jsonb := '[]'::jsonb;
begin
  select * into v_settings from public.restaurant_settings where id = 1;
  if not found or not v_settings.ordering_enabled then
    raise exception 'ORDERING_CLOSED' using errcode = 'P0001';
  end if;

  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  v_type := coalesce(p->>'type', 'delivery');
  if v_type not in ('delivery', 'pickup') then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  v_name := btrim(coalesce(p->>'name', ''));
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    raise exception 'NAME' using errcode = 'P0001';
  end if;

  v_phone := public.norm_phone(p->>'phone');
  if v_phone !~ '^0[567][0-9]{8}$' then
    raise exception 'PHONE' using errcode = 'P0001';
  end if;

  v_notes := nullif(btrim(coalesce(p->>'notes', '')), '');
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'NOTES' using errcode = 'P0001';
  end if;

  v_lang := coalesce(p->>'language', 'en');
  if v_lang not in ('en', 'fr', 'ar') then
    v_lang := 'en';
  end if;

  if v_type = 'delivery' then
    v_addr := nullif(btrim(coalesce(p->>'address', '')), '');
    if char_length(v_addr) > 300 then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    begin
      v_lat := (p->'location'->>'lat')::double precision;
      v_lng := (p->'location'->>'lng')::double precision;
    exception when others then
      v_lat := null;
      v_lng := null;
    end;
    if v_lat is not null and (v_lat < -90 or v_lat > 90) then v_lat := null; end if;
    if v_lng is not null and (v_lng < -180 or v_lng > 180) then v_lng := null; end if;
    if v_lat is null or v_lng is null then
      v_lat := null;
      v_lng := null;
    end if;
    if v_addr is null and v_lat is null then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    select * into v_zone
      from public.delivery_zones z
     where z.id = p->>'zone_id' and z.is_active;
    if not found then
      raise exception 'ZONE' using errcode = 'P0001';
    end if;
    v_fee := v_zone.fee;
  end if;

  v_items := p->'items';
  if v_items is null or jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) = 0 then
    raise exception 'EMPTY' using errcode = 'P0001';
  end if;
  if jsonb_array_length(v_items) > 60 then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  for v_line in
    select value, ordinality from jsonb_array_elements(v_items) with ordinality
  loop
    if jsonb_typeof(v_line.value) <> 'object' then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;
    begin
      v_variant := coalesce((v_line.value->>'variant')::int, 0);
      v_qty := coalesce((v_line.value->>'qty')::int, 0);
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_qty < 1 or v_qty > 99 then
      raise exception 'QTY' using errcode = 'P0001';
    end if;

    select i.id, i.category_id, i.name, i.prices,
           i.is_available, i.is_visible as item_visible,
           g.columns
      into v_item
      from public.menu_items i
      join public.menu_groups g on g.id = i.group_id
      join public.categories c on c.id = i.category_id
     where i.id::text = coalesce(v_line.value->>'item_id', '')
       and c.is_visible;
    if not found or not v_item.item_visible then
      raise exception 'ITEM_NOT_FOUND' using errcode = 'P0001';
    end if;
    if not v_item.is_available then
      raise exception 'ITEM_UNAVAILABLE' using errcode = 'P0001';
    end if;
    if v_variant < 0 or v_variant >= jsonb_array_length(v_item.prices) then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    begin
      v_base := (v_item.prices ->> v_variant)::numeric;
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_base is null or v_base < 0 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    v_unit := v_base;
    v_sups := '[]'::jsonb;
    v_sup_ids := coalesce(v_line.value->'supplements', '[]'::jsonb);
    if jsonb_typeof(v_sup_ids) <> 'array' or jsonb_array_length(v_sup_ids) > 20 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    for v_sup_id in select jsonb_array_elements_text(v_sup_ids) loop
      select s.id, s.name, s.prices
        into v_sup
        from public.supplements s
       where s.id::text = v_sup_id
         and s.category_id = v_item.category_id
         and s.is_available;
      if not found then
        raise exception 'SUPPLEMENT_NOT_FOUND' using errcode = 'P0001';
      end if;
      v_sup_idx := least(v_variant, jsonb_array_length(v_sup.prices) - 1);
      begin
        v_sup_price := (v_sup.prices ->> v_sup_idx)::numeric;
      exception when others then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end;
      if v_sup_price is null or v_sup_price < 0 then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end if;
      v_unit := v_unit + v_sup_price;
      v_sups := v_sups || jsonb_build_array(jsonb_build_object(
        'id', v_sup.id, 'name', v_sup.name, 'price', v_sup_price));
    end loop;

    if jsonb_array_length(v_item.prices) > 1 then
      v_label := nullif(coalesce(v_item.columns ->> v_variant, ''), '');
    else
      v_label := null;
    end if;

    v_line_total := v_unit * v_qty;
    v_subtotal := v_subtotal + v_line_total;

    v_order_items := v_order_items || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.id,
      'position', v_count,
      'name', v_item.name,
      'size_label', v_label,
      'base_price', v_base,
      'supplements', v_sups,
      'unit_price', v_unit,
      'qty', v_qty,
      'line_total', v_line_total
    ));
    v_count := v_count + 1;
  end loop;

  v_total := v_subtotal + v_fee;
  v_number := 'SF-'
    || to_char(v_now at time zone 'Africa/Algiers', 'YYMMDD')
    || '-' || lpad(nextval('public.order_number_seq')::text, 4, '0');

  insert into public.orders (
    id, order_number, status, type, customer_name, customer_phone,
    address, location_lat, location_lng, zone_id, zone_name,
    delivery_fee, subtotal, total, notes, language, created_at, updated_at
  ) values (
    v_order_id, v_number, 'pending', v_type, v_name, v_phone,
    v_addr, v_lat, v_lng,
    case when v_type = 'delivery' then v_zone.id else null end,
    case when v_type = 'delivery' then v_zone.name else null end,
    v_fee, v_subtotal, v_total, v_notes, v_lang, v_now, v_now
  );

  insert into public.order_items (
    order_id, item_id, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v_order_id, x.item_id, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_order_items) as x(
      item_id uuid, position int, name jsonb, size_label text,
      base_price numeric, supplements jsonb, unit_price numeric,
      qty int, line_total numeric
    );

  return jsonb_build_object(
    'id', v_order_id,
    'order_number', v_number,
    'status', 'pending',
    'subtotal', v_subtotal,
    'delivery_fee', v_fee,
    'total', v_total,
    'created_at', v_now
  );
end;
$$;

-- ---------------------------------------------------------------------
-- track_order: customer order tracking (needs order number + phone)
-- ---------------------------------------------------------------------
create or replace function public.track_order(p_number text, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_items jsonb;
begin
  select * into v
    from public.orders o
   where upper(o.order_number) = upper(btrim(coalesce(p_number, '')))
     and o.customer_phone = public.norm_phone(p_phone);
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'name', oi.name,
           'size_label', oi.size_label,
           'supplements', oi.supplements,
           'qty', oi.qty,
           'unit_price', oi.unit_price,
           'line_total', oi.line_total
         ) order by oi.position), '[]'::jsonb)
    into v_items
    from public.order_items oi
   where oi.order_id = v.id;

  return jsonb_build_object(
    'order_number', v.order_number,
    'status', v.status,
    'type', v.type,
    'customer_name', v.customer_name,
    'address', v.address,
    'zone_name', v.zone_name,
    'delivery_fee', v.delivery_fee,
    'subtotal', v.subtotal,
    'total', v.total,
    'notes', v.notes,
    'status_note', v.status_note,
    'created_at', v.created_at,
    'approved_at', v.approved_at,
    'preparing_at', v.preparing_at,
    'out_for_delivery_at', v.out_for_delivery_at,
    'delivered_at', v.delivered_at,
    'rejected_at', v.rejected_at,
    'items', v_items
  );
end;
$$;

-- ---------------------------------------------------------------------
-- update_order_status: admin action with enforced workflow
--   pending -> approved | rejected
--   approved -> preparing | rejected
--   preparing -> out_for_delivery (delivery only) | delivered (pickup only) | served (dine_in only) | rejected
--   out_for_delivery -> delivered
-- ---------------------------------------------------------------------
create or replace function public.update_order_status(
  p_order_id uuid,
  p_status text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_now timestamptz := now();
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;

  select * into v from public.orders where id = p_order_id for update;
  if not found then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;

  if not (
       (v.status = 'pending'          and p_status in ('approved', 'rejected'))
    or (v.status = 'approved'         and p_status in ('preparing', 'rejected'))
    or (v.status = 'preparing'        and (
          p_status = 'rejected'
          or (p_status = 'out_for_delivery' and v.type = 'delivery')
          or (p_status = 'delivered' and v.type = 'pickup')
          or (p_status = 'served' and v.type = 'dine_in')
       ))
    or (v.status = 'out_for_delivery' and p_status = 'delivered')
  ) then
    raise exception 'BAD_TRANSITION' using errcode = 'P0001';
  end if;

  update public.orders set
    status = p_status,
    updated_at = v_now,
    approved_at        = case when p_status = 'approved'         then v_now else approved_at end,
    preparing_at       = case when p_status = 'preparing'        then v_now else preparing_at end,
    out_for_delivery_at = case when p_status = 'out_for_delivery' then v_now else out_for_delivery_at end,
    delivered_at       = case when p_status = 'delivered'        then v_now else delivered_at end,
    served_at          = case when p_status = 'served'           then v_now else served_at end,
    rejected_at        = case when p_status = 'rejected'         then v_now else rejected_at end,
    status_note        = case when p_status = 'rejected'
                              then nullif(left(btrim(coalesce(p_note, '')), 300), '')
                              else null end
  where id = p_order_id
  returning * into v;

  return jsonb_build_object('id', v.id, 'status', v.status, 'updated_at', v.updated_at);
end;
$$;

-- ---------------------------------------------------------------------
-- delete_orders: admin-only history cleanup (same as supabase/order-delete.sql)
--   p_ids = explicit ids, or p_since = delete created_at >= timestamp, or p_all = true.
--   p_preview = true only counts what would be deleted (returns count + active).
-- ---------------------------------------------------------------------
create or replace function public.delete_orders(
  p_ids uuid[] default null,
  p_since timestamptz default null,
  p_all boolean default false,
  p_preview boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
  v_active integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;

  if p_ids is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where id = any(p_ids);
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders where id = any(p_ids);
  elsif p_all then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders;
  elsif p_since is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where created_at >= p_since;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    delete from public.orders where created_at >= p_since;
  else
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- ---------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------
grant usage on schema public to anon, authenticated;

grant select on public.labels, public.categories, public.menu_groups,
  public.menu_items, public.supplements, public.delivery_zones,
  public.restaurant_settings to anon, authenticated;

grant insert, update, delete on public.labels, public.categories,
  public.menu_groups, public.menu_items, public.supplements,
  public.delivery_zones to authenticated;
grant update on public.restaurant_settings to authenticated;

-- Orders are written only through place_order() / update_order_status();
-- admins can read them through the API.
revoke all on public.admins, public.orders, public.order_items from anon, authenticated;
grant select on public.orders, public.order_items to authenticated;

revoke execute on function public.is_admin() from public;
revoke execute on function public.place_order(jsonb) from public;
revoke execute on function public.track_order(text, text) from public;
revoke execute on function public.update_order_status(uuid, text, text) from public;
revoke execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) from public;
grant execute on function public.norm_phone(text) to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.place_order(jsonb) to anon, authenticated;
grant execute on function public.track_order(text, text) to anon, authenticated;
grant execute on function public.update_order_status(uuid, text, text) to authenticated;
grant execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) to authenticated;

notify pgrst, 'reload schema';

-- New-order push notifications for the Android admin app: public.watch_orders is defined below (also included in dine-in.sql for older databases).

-- =====================================================================
-- ORDER SAFETY UPGRADE (same as supabase/order-safety.sql)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. New columns + indexes
-- ---------------------------------------------------------------------
alter table public.orders add column if not exists track_token text;
alter table public.orders add column if not exists client_ref uuid;
alter table public.orders add column if not exists deleted_at timestamptz;
alter table public.orders add column if not exists edited_at timestamptz;
alter table public.orders add column if not exists edit_count int not null default 0;

alter table public.order_items add column if not exists variant int not null default 0;

-- 256-bit random token (2 x UUIDv4 = 32 random bytes = 64 hex chars).
create or replace function public.new_track_token()
returns text
language sql
volatile
set search_path = ''
as $$
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
$$;

update public.orders
   set track_token = public.new_track_token()
 where track_token is null or track_token = '';

alter table public.orders alter column track_token set default public.new_track_token();
alter table public.orders alter column track_token set not null;

create unique index if not exists orders_track_token_key on public.orders (track_token);
create unique index if not exists orders_client_ref_key on public.orders (client_ref)
  where client_ref is not null and deleted_at is null;
create index if not exists orders_deleted_at_idx on public.orders (deleted_at)
  where deleted_at is not null;
create index if not exists orders_phone_idx on public.orders (customer_phone, created_at desc);

-- ---------------------------------------------------------------------
-- 2. Rate limiting
-- ---------------------------------------------------------------------
create table if not exists public.api_rate_limits (
  bucket text primary key,
  window_start timestamptz not null default now(),
  count int not null default 0,
  expires_at timestamptz not null default now()
);
alter table public.api_rate_limits enable row level security;
revoke all on public.api_rate_limits from public, anon, authenticated;

-- Best-effort client IP from the proxy headers Supabase/PostgREST exposes.
create or replace function public.request_ip()
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_headers jsonb;
  v_xff text;
  v_ip text;
begin
  begin
    v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    v_headers := null;
  end;
  if v_headers is not null then
    v_xff := nullif(btrim(coalesce(v_headers->>'x-forwarded-for', '')), '');
    if v_xff is not null then
      -- reverse proxies append the real client IP at the end of the list
      v_ip := nullif(btrim(regexp_replace(v_xff, '^.*,', '')), '');
    end if;
    if v_ip is null then
      v_ip := nullif(btrim(coalesce(v_headers->>'cf-connecting-ip', v_headers->>'x-real-ip', '')), '');
    end if;
  end if;
  return coalesce(nullif(btrim(coalesce(v_ip, '')), ''), 'unknown');
end;
$$;

-- Counts one hit in the bucket for the current window and raises RATE_LIMITED
-- when the limit is exceeded. Internal only (not callable through the API).
create or replace function public.rate_limit_hit(p_bucket text, p_max int, p_window_secs int)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  insert into public.api_rate_limits as rl (bucket, window_start, count, expires_at)
  values (p_bucket, now(), 1, now() + make_interval(secs => p_window_secs))
  on conflict (bucket) do update set
    count = case
              when rl.window_start <= now() - make_interval(secs => p_window_secs) then 1
              else rl.count + 1
            end,
    window_start = case
              when rl.window_start <= now() - make_interval(secs => p_window_secs) then now()
              else rl.window_start
            end,
    expires_at = now() + make_interval(secs => p_window_secs)
  returning rl.count into v_count;
  if v_count > p_max then
    raise exception 'RATE_LIMITED' using errcode = 'P0001';
  end if;
  if random() < 0.02 then
    delete from public.api_rate_limits where expires_at < now() - interval '1 hour';
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Trash (3-day recycle bin)
-- ---------------------------------------------------------------------
create or replace function public.purge_trash()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  delete from public.orders
   where deleted_at is not null
     and deleted_at < now() - interval '3 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- Admin-only: delete_orders now MOVES orders to the trash (soft delete).
create or replace function public.delete_orders(
  p_ids uuid[] default null,
  p_since timestamptz default null,
  p_all boolean default false,
  p_preview boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
  v_active integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  perform public.purge_trash();

  if p_ids is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null and id = any(p_ids);
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null and id = any(p_ids);
  elsif p_all then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null;
  elsif p_since is not null then
    if p_preview then
      select count(*), count(*) filter (where status in ('pending', 'approved', 'preparing', 'out_for_delivery'))
        into v_count, v_active
        from public.orders
        where deleted_at is null and created_at >= p_since;
      return jsonb_build_object('count', v_count, 'active', v_active);
    end if;
    update public.orders set deleted_at = now(), updated_at = now()
     where deleted_at is null and created_at >= p_since;
  else
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- Admin-only: items currently in the trash (also triggers the 3-day purge).
create or replace function public.trash_list()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  perform public.purge_trash();

  select coalesce(jsonb_agg(
           to_jsonb(o) || jsonb_build_object(
             'order_items', coalesce((
               select jsonb_agg(to_jsonb(i) order by i.position)
                 from public.order_items i
                where i.order_id = o.id
             ), '[]'::jsonb)
           ) order by o.deleted_at desc
         ), '[]'::jsonb)
    into v
    from public.orders o
   where o.deleted_at is not null;

  return jsonb_build_object('orders', v, 'retention_days', 3);
end;
$$;

-- Admin-only: restore orders from the trash.
create or replace function public.trash_restore(p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('restored', 0);
  end if;
  perform public.purge_trash();
  update public.orders
     set deleted_at = null,
         updated_at = now(),
         client_ref = null
   where deleted_at is not null and id = any(p_ids);
  get diagnostics v_count = row_count;
  return jsonb_build_object('restored', v_count);
end;
$$;

-- Admin-only: permanently delete the selected orders from the trash.
create or replace function public.trash_delete(p_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('deleted', 0);
  end if;
  perform public.purge_trash();
  delete from public.orders
   where deleted_at is not null and id = any(p_ids);
  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- Admin-only: permanently empty the trash.
create or replace function public.trash_empty()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer := 0;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = 'P0001';
  end if;
  perform public.purge_trash();
  delete from public.orders where deleted_at is not null;
  get diagnostics v_count = row_count;
  return jsonb_build_object('deleted', v_count);
end;
$$;

-- ---------------------------------------------------------------------
-- 4. Order item pricing (shared by place_order and edit_order)
--    Recomputes every price from the database; client prices are ignored.
-- ---------------------------------------------------------------------
create or replace function public.price_order_items(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_item record;
  v_sup record;
  v_line record;
  v_sups jsonb;
  v_sup_ids jsonb;
  v_sup_id text;
  v_sup_price numeric(10,2);
  v_sup_idx int;
  v_count int := 0;
  v_variant int;
  v_qty int;
  v_base numeric(10,2);
  v_unit numeric(10,2);
  v_line_total numeric(10,2);
  v_label text;
  v_out jsonb := '[]'::jsonb;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'EMPTY' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_items) > 60 then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  for v_line in
    select value, ordinality from jsonb_array_elements(p_items) with ordinality
  loop
    if jsonb_typeof(v_line.value) <> 'object' then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;
    begin
      v_variant := coalesce((v_line.value->>'variant')::int, 0);
      v_qty := coalesce((v_line.value->>'qty')::int, 0);
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_qty < 1 or v_qty > 99 then
      raise exception 'QTY' using errcode = 'P0001';
    end if;

    select i.id, i.category_id, i.name, i.prices,
           i.is_available, i.is_visible as item_visible,
           g.columns
      into v_item
      from public.menu_items i
      join public.menu_groups g on g.id = i.group_id
      join public.categories c on c.id = i.category_id
     where i.id::text = coalesce(v_line.value->>'item_id', '')
       and c.is_visible;
    if not found or not v_item.item_visible then
      raise exception 'ITEM_NOT_FOUND' using errcode = 'P0001';
    end if;
    if not v_item.is_available then
      raise exception 'ITEM_UNAVAILABLE' using errcode = 'P0001';
    end if;
    if v_variant < 0 or v_variant >= jsonb_array_length(v_item.prices) then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    begin
      v_base := (v_item.prices ->> v_variant)::numeric;
    exception when others then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end;
    if v_base is null or v_base < 0 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    v_unit := v_base;
    v_sups := '[]'::jsonb;
    v_sup_ids := coalesce(v_line.value->'supplements', '[]'::jsonb);
    if jsonb_typeof(v_sup_ids) <> 'array' or jsonb_array_length(v_sup_ids) > 20 then
      raise exception 'BAD_REQUEST' using errcode = 'P0001';
    end if;

    for v_sup_id in select jsonb_array_elements_text(v_sup_ids) loop
      select s.id, s.name, s.prices
        into v_sup
        from public.supplements s
       where s.id::text = v_sup_id
         and s.category_id = v_item.category_id
         and s.is_available;
      if not found then
        raise exception 'SUPPLEMENT_NOT_FOUND' using errcode = 'P0001';
      end if;
      v_sup_idx := least(v_variant, jsonb_array_length(v_sup.prices) - 1);
      begin
        v_sup_price := (v_sup.prices ->> v_sup_idx)::numeric;
      exception when others then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end;
      if v_sup_price is null or v_sup_price < 0 then
        raise exception 'BAD_REQUEST' using errcode = 'P0001';
      end if;
      v_unit := v_unit + v_sup_price;
      v_sups := v_sups || jsonb_build_array(jsonb_build_object(
        'id', v_sup.id, 'name', v_sup.name, 'price', v_sup_price));
    end loop;

    if jsonb_array_length(v_item.prices) > 1 then
      v_label := nullif(coalesce(v_item.columns ->> v_variant, ''), '');
    else
      v_label := null;
    end if;

    v_line_total := v_unit * v_qty;

    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'item_id', v_item.id,
      'variant', v_variant,
      'position', v_count,
      'name', v_item.name,
      'size_label', v_label,
      'base_price', v_base,
      'supplements', v_sups,
      'unit_price', v_unit,
      'qty', v_qty,
      'line_total', v_line_total
    ));
    v_count := v_count + 1;
  end loop;

  return v_out;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. place_order: same API + token, idempotency, honeypot, rate limits
-- ---------------------------------------------------------------------
create or replace function public.place_order(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_settings public.restaurant_settings;
  v_type text;
  v_name text;
  v_phone text;
  v_addr text;
  v_notes text;
  v_lang text;
  v_lat double precision;
  v_lng double precision;
  v_zone public.delivery_zones;
  v_fee numeric(10,2) := 0;
  v_subtotal numeric(10,2);
  v_total numeric(10,2);
  v_order_id uuid := gen_random_uuid();
  v_number text;
  v_now timestamptz := now();
  v_order_items jsonb;
  v_token text := public.new_track_token();
  v_ref uuid;
  v_ip text;
  v_existing public.orders;
  v_pending int;
  v_rejected int;
  v_table text;
  v_is_dine boolean;
  v_status text := 'pending';
  v_prefix text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  -- honeypot: real customers never fill this hidden field
  if coalesce(p->>'hp', '') <> '' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;

  -- idempotency key: the same checkout retried (or double-tapped) returns the
  -- original order instead of creating a duplicate.
  begin
    v_ref := nullif(btrim(coalesce(p->>'client_ref', '')), '')::uuid;
  exception when others then
    v_ref := null;
  end;
  if v_ref is not null then
    select * into v_existing
      from public.orders
     where client_ref = v_ref and deleted_at is null
     limit 1;
    if found then
      return jsonb_build_object(
        'id', v_existing.id,
        'order_number', v_existing.order_number,
        'status', v_existing.status,
        'subtotal', v_existing.subtotal,
        'delivery_fee', v_existing.delivery_fee,
        'total', v_existing.total,
        'created_at', v_existing.created_at,
        'track_token', v_existing.track_token
      );
    end if;
  end if;

  perform public.purge_trash();

  v_ip := public.request_ip();

  select * into v_settings from public.restaurant_settings where id = 1;
  if not found then
    raise exception 'ORDERING_CLOSED' using errcode = 'P0001';
  end if;

  v_type := coalesce(p->>'type', 'delivery');
  if v_type not in ('delivery', 'pickup', 'dine_in') then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;
  v_is_dine := (v_type = 'dine_in');

  if v_is_dine then
    -- table (dine-in) orders have their own switch
    if not v_settings.dine_in_enabled then
      raise exception 'DINE_IN_CLOSED' using errcode = 'P0001';
    end if;
  else
    if not v_settings.ordering_enabled then
      raise exception 'ORDERING_CLOSED' using errcode = 'P0001';
    end if;
  end if;

  if v_is_dine then
    -- anti-flood for table orders: guests often share the restaurant Wi-Fi
    -- (one public IP), so the bucket is separate and much more generous.
    perform public.rate_limit_hit('order:dine-ip:' || v_ip, 60, 600);

    v_table := btrim(coalesce(p->>'table_number', ''));
    if v_table !~ '^[0-9A-Za-z _#-]{1,12}$' then
      raise exception 'TABLE' using errcode = 'P0001';
    end if;

    v_name := btrim(coalesce(p->>'name', ''));
    if v_name = '' then
      v_name := 'Table ' || v_table;
    end if;
    if char_length(v_name) < 2 or char_length(v_name) > 80 then
      raise exception 'NAME' using errcode = 'P0001';
    end if;

    -- phone is optional for dine-in
    v_phone := public.norm_phone(p->>'phone');
    if v_phone !~ '^0[567][0-9]{8}$' then
      v_phone := '';
    end if;
    if v_phone <> '' then
      perform public.rate_limit_hit('order:phone-burst:' || v_phone, 1, 20);
      perform public.rate_limit_hit('order:phone:' || v_phone, 5, 600);
    end if;

    if v_settings.dine_in_auto_approve then
      v_status := 'approved';
    end if;
  else
    -- anti-flood: at most 12 online orders per IP every 10 minutes
    perform public.rate_limit_hit('order:ip:' || v_ip, 12, 600);

    v_name := btrim(coalesce(p->>'name', ''));
    if char_length(v_name) < 2 or char_length(v_name) > 80 then
      raise exception 'NAME' using errcode = 'P0001';
    end if;

    v_phone := public.norm_phone(p->>'phone');
    if v_phone !~ '^0[567][0-9]{8}$' then
      raise exception 'PHONE' using errcode = 'P0001';
    end if;

    -- anti-spam per phone number: 1 order / 20 s, 5 / 10 min, max 3 active
    perform public.rate_limit_hit('order:phone-burst:' || v_phone, 1, 20);
    perform public.rate_limit_hit('order:phone:' || v_phone, 5, 600);

    select count(*) into v_pending
      from public.orders
     where customer_phone = v_phone
       and deleted_at is null
       and status in ('pending', 'approved', 'preparing', 'out_for_delivery');
    if v_pending >= 3 then
      raise exception 'TOO_MANY_ORDERS' using errcode = 'P0001';
    end if;

    select count(*) into v_rejected
      from public.orders
     where customer_phone = v_phone
       and deleted_at is null
       and status = 'rejected'
       and created_at > now() - interval '24 hours';
    if v_rejected >= 4 then
      raise exception 'ORDER_BLOCKED' using errcode = 'P0001';
    end if;
  end if;

  v_notes := nullif(btrim(coalesce(p->>'notes', '')), '');
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'NOTES' using errcode = 'P0001';
  end if;

  v_lang := coalesce(p->>'language', 'en');
  if v_lang not in ('en', 'fr', 'ar') then
    v_lang := 'en';
  end if;

  if v_type = 'delivery' then
    v_addr := nullif(btrim(coalesce(p->>'address', '')), '');
    if char_length(v_addr) > 300 then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    begin
      v_lat := (p->'location'->>'lat')::double precision;
      v_lng := (p->'location'->>'lng')::double precision;
    exception when others then
      v_lat := null;
      v_lng := null;
    end;
    if v_lat is not null and (v_lat < -90 or v_lat > 90) then v_lat := null; end if;
    if v_lng is not null and (v_lng < -180 or v_lng > 180) then v_lng := null; end if;
    if v_lat is null or v_lng is null then
      v_lat := null;
      v_lng := null;
    end if;
    if v_addr is null and v_lat is null then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    select * into v_zone
      from public.delivery_zones z
     where z.id = p->>'zone_id' and z.is_active;
    if not found then
      raise exception 'ZONE' using errcode = 'P0001';
    end if;
    v_fee := v_zone.fee;
  end if;

  v_order_items := public.price_order_items(p->'items');
  select coalesce(sum((x->>'line_total')::numeric), 0)
    into v_subtotal
    from jsonb_array_elements(v_order_items) x;
  v_total := v_subtotal + v_fee;

  v_prefix := upper(regexp_replace(coalesce(v_settings.order_prefix, ''), '[^A-Za-z0-9]', '', 'g'));
  if v_prefix = '' then
    v_prefix := 'ORD';
  elsif char_length(v_prefix) > 8 then
    v_prefix := left(v_prefix, 8);
  end if;

  v_number := v_prefix || '-'
    || to_char(v_now at time zone 'Africa/Algiers', 'YYMMDD')
    || '-' || lpad(nextval('public.order_number_seq')::text, 4, '0');

  begin
    insert into public.orders (
      id, order_number, status, type, table_number, customer_name, customer_phone,
      address, location_lat, location_lng, zone_id, zone_name,
      delivery_fee, subtotal, total, notes, language, created_at, updated_at,
      approved_at, track_token, client_ref
    ) values (
      v_order_id, v_number, v_status, v_type,
      case when v_is_dine then v_table else null end,
      v_name, v_phone,
      v_addr, v_lat, v_lng,
      case when v_type = 'delivery' then v_zone.id else null end,
      case when v_type = 'delivery' then v_zone.name else null end,
      v_fee, v_subtotal, v_total, v_notes, v_lang, v_now, v_now,
      case when v_status = 'approved' then v_now else null end,
      v_token, v_ref
    );
  exception when unique_violation then
    if v_ref is not null then
      select * into v_existing
        from public.orders
       where client_ref = v_ref and deleted_at is null
       limit 1;
      if found then
        return jsonb_build_object(
          'id', v_existing.id,
          'order_number', v_existing.order_number,
          'status', v_existing.status,
          'subtotal', v_existing.subtotal,
          'delivery_fee', v_existing.delivery_fee,
          'total', v_existing.total,
          'created_at', v_existing.created_at,
          'track_token', v_existing.track_token
        );
      end if;
    end if;
    raise;
  end;

  insert into public.order_items (
    order_id, item_id, variant, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v_order_id, x.item_id, x.variant, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_order_items) as x(
      item_id uuid, variant int, position int, name jsonb, size_label text,
      base_price numeric, supplements jsonb, unit_price numeric,
      qty int, line_total numeric
    );

  return jsonb_build_object(
    'id', v_order_id,
    'order_number', v_number,
    'status', v_status,
    'type', v_type,
    'table_number', case when v_is_dine then v_table else null end,
    'subtotal', v_subtotal,
    'delivery_fee', v_fee,
    'total', v_total,
    'created_at', v_now,
    'track_token', v_token
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 6. track_order: now takes ONLY the secret tracking token
-- ---------------------------------------------------------------------
drop function if exists public.track_order(text, text);

create or replace function public.track_order(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_items jsonb;
  v_token text := lower(btrim(coalesce(p_token, '')));
begin
  perform public.rate_limit_hit('track:ip:' || public.request_ip(), 40, 60);

  if v_token !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  perform public.rate_limit_hit('track:tok:' || v_token, 30, 60);

  if random() < 0.05 then
    perform public.purge_trash();
  end if;

  select * into v
    from public.orders o
   where o.track_token = v_token
     and o.deleted_at is null;
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', oi.item_id,
           'variant', oi.variant,
           'name', oi.name,
           'size_label', oi.size_label,
           'supplements', oi.supplements,
           'qty', oi.qty,
           'unit_price', oi.unit_price,
           'line_total', oi.line_total
         ) order by oi.position), '[]'::jsonb)
    into v_items
    from public.order_items oi
   where oi.order_id = v.id;

  return jsonb_build_object(
    'order_number', v.order_number,
    'status', v.status,
    'type', v.type,
    'table_number', v.table_number,
    'customer_name', v.customer_name,
    'address', v.address,
    'zone_id', v.zone_id,
    'zone_name', v.zone_name,
    'delivery_fee', v.delivery_fee,
    'subtotal', v.subtotal,
    'total', v.total,
    'notes', v.notes,
    'status_note', v.status_note,
    'created_at', v.created_at,
    'updated_at', v.updated_at,
    'edited_at', v.edited_at,
    'edit_count', v.edit_count,
    'approved_at', v.approved_at,
    'preparing_at', v.preparing_at,
    'out_for_delivery_at', v.out_for_delivery_at,
    'delivered_at', v.delivered_at,
    'served_at', v.served_at,
    'rejected_at', v.rejected_at,
    'can_edit', v.status in ('pending', 'approved', 'preparing'),
    'items', v_items
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 7. edit_order: customer edits their own order using the tracking token
--    Allowed while status is pending / approved / preparing.
-- ---------------------------------------------------------------------
create or replace function public.edit_order(p_token text, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v public.orders;
  v_token text := lower(btrim(coalesce(p_token, '')));
  v_type text;
  v_addr text;
  v_notes text;
  v_lat double precision;
  v_lng double precision;
  v_zone public.delivery_zones;
  v_fee numeric(10,2) := 0;
  v_items jsonb;
  v_subtotal numeric(10,2);
  v_total numeric(10,2);
  v_now timestamptz := now();
begin
  perform public.rate_limit_hit('edit:ip:' || public.request_ip(), 20, 600);

  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'BAD_REQUEST' using errcode = 'P0001';
  end if;
  if v_token !~ '^[0-9a-f]{64}$' then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  perform public.rate_limit_hit('edit:tok:' || v_token, 15, 600);

  select * into v
    from public.orders
   where track_token = v_token
     and deleted_at is null
   for update;
  if not found then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  if v.status not in ('pending', 'approved', 'preparing') then
    raise exception 'NOT_EDITABLE' using errcode = 'P0001';
  end if;

  v_type := v.type;
  v_notes := nullif(btrim(coalesce(p->>'notes', '')), '');
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'NOTES' using errcode = 'P0001';
  end if;

  v_addr := null;
  v_lat := null;
  v_lng := null;
  if v_type = 'delivery' then
    v_addr := nullif(btrim(coalesce(p->>'address', '')), '');
    if v_addr is not null and char_length(v_addr) > 300 then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    begin
      v_lat := (p->'location'->>'lat')::double precision;
      v_lng := (p->'location'->>'lng')::double precision;
    exception when others then
      v_lat := null;
      v_lng := null;
    end;
    if v_lat is not null and (v_lat < -90 or v_lat > 90) then v_lat := null; end if;
    if v_lng is not null and (v_lng < -180 or v_lng > 180) then v_lng := null; end if;
    if v_lat is null or v_lng is null then
      v_lat := null;
      v_lng := null;
    end if;
    -- Missing pieces fall back to what the order already has.
    if v_addr is null then
      v_addr := v.address;
    end if;
    if v_lat is null then
      v_lat := v.location_lat;
      v_lng := v.location_lng;
    end if;
    if v_addr is null and v_lat is null then
      raise exception 'ADDRESS' using errcode = 'P0001';
    end if;
    select * into v_zone
      from public.delivery_zones z
     where z.id = coalesce(nullif(p->>'zone_id', ''), v.zone_id)
       and z.is_active;
    if not found then
      raise exception 'ZONE' using errcode = 'P0001';
    end if;
    v_fee := v_zone.fee;
  end if;

  v_items := public.price_order_items(p->'items');
  select coalesce(sum((x->>'line_total')::numeric), 0)
    into v_subtotal
    from jsonb_array_elements(v_items) x;
  v_total := v_subtotal + v_fee;

  update public.orders set
    address = v_addr,
    location_lat = v_lat,
    location_lng = v_lng,
    zone_id = case when v_type = 'delivery' then v_zone.id else null end,
    zone_name = case when v_type = 'delivery' then v_zone.name else null end,
    delivery_fee = v_fee,
    subtotal = v_subtotal,
    total = v_total,
    notes = v_notes,
    edited_at = v_now,
    edit_count = coalesce(edit_count, 0) + 1,
    updated_at = v_now
  where id = v.id
  returning * into v;

  delete from public.order_items where order_id = v.id;
  insert into public.order_items (
    order_id, item_id, variant, position, name, size_label,
    base_price, supplements, unit_price, qty, line_total
  )
  select v.id, x.item_id, x.variant, x.position, x.name, x.size_label,
         x.base_price, x.supplements, x.unit_price, x.qty, x.line_total
    from jsonb_to_recordset(v_items) as x(
      item_id uuid, variant int, position int, name jsonb, size_label text,
      base_price numeric, supplements jsonb, unit_price numeric,
      qty int, line_total numeric
    );

  return jsonb_build_object(
    'order_number', v.order_number,
    'status', v.status,
    'subtotal', v.subtotal,
    'delivery_fee', v.delivery_fee,
    'total', v.total,
    'notes', v.notes,
    'edited_at', v.edited_at,
    'edit_count', v.edit_count,
    'can_edit', true
  );
end;
$$;

-- ---------------------------------------------------------------------
-- 8. New-order feed: ignore orders that are in the trash
-- ---------------------------------------------------------------------
create or replace function public.watch_orders(p_since timestamptz default null)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'now_ms', (extract(epoch from now()) * 1000)::bigint,
    'orders', coalesce((
      select jsonb_agg(x.j order by x.created_ms)
      from (
        select
          jsonb_build_object(
            'order_number', t.order_number,
            'total', t.total,
            'type', t.type,
            'table_number', t.table_number,
            'currency', t.currency,
            'created_ms', t.created_ms
          ) as j,
          t.created_ms
        from (
          select
            o.order_number,
            o.total,
            o.type,
            o.table_number,
            coalesce((select s.currency from public.restaurant_settings s limit 1), 'DA') as currency,
            (extract(epoch from o.created_at) * 1000)::bigint as created_ms
          from public.orders o
          where p_since is not null
            and o.created_at > p_since
            and o.created_at > now() - interval '24 hours'
            and o.deleted_at is null
          order by o.created_at desc
          limit 30
        ) t
      ) x
    ), '[]'::jsonb)
  );
$$;

-- ---------------------------------------------------------------------
-- 9. Privileges
-- ---------------------------------------------------------------------
revoke all on function public.new_track_token() from public, anon, authenticated;
revoke all on function public.request_ip() from public, anon, authenticated;
revoke all on function public.rate_limit_hit(text, int, int) from public, anon, authenticated;
revoke all on function public.purge_trash() from public, anon, authenticated;
revoke all on function public.price_order_items(jsonb) from public, anon, authenticated;

revoke all on function public.place_order(jsonb) from public, anon, authenticated;
revoke all on function public.update_order_status(uuid, text, text) from public, anon, authenticated;
revoke all on function public.watch_orders(timestamptz) from public, anon, authenticated;
revoke all on function public.track_order(text) from public, anon, authenticated;
revoke all on function public.edit_order(text, jsonb) from public, anon, authenticated;
revoke all on function public.delete_orders(uuid[], timestamptz, boolean, boolean) from public, anon, authenticated;
revoke all on function public.trash_list() from public, anon, authenticated;
revoke all on function public.trash_restore(uuid[]) from public, anon, authenticated;
revoke all on function public.trash_delete(uuid[]) from public, anon, authenticated;
revoke all on function public.trash_empty() from public, anon, authenticated;

grant execute on function public.place_order(jsonb) to anon, authenticated;
grant execute on function public.track_order(text) to anon, authenticated;
grant execute on function public.edit_order(text, jsonb) to anon, authenticated;
grant execute on function public.update_order_status(uuid, text, text) to authenticated;
grant execute on function public.watch_orders(timestamptz) to anon, authenticated;
grant execute on function public.delete_orders(uuid[], timestamptz, boolean, boolean) to authenticated;
grant execute on function public.trash_list() to authenticated;
grant execute on function public.trash_restore(uuid[]) to authenticated;
grant execute on function public.trash_delete(uuid[]) to authenticated;
grant execute on function public.trash_empty() to authenticated;

notify pgrst, 'reload schema';



-- =====================================================================
-- Demo menu — initial data
-- Generated by dev/build-seed.mjs from the menu originally hard-coded in
-- index.html. Run this ONCE after schema.sql (Supabase SQL Editor).
-- Uses fixed ids + "on conflict do nothing", so re-running it never
-- overwrites changes made later from the admin dashboard.
-- =====================================================================
begin;

insert into public.labels (key, name, "position") values
  ('tom', '{"en":"Tomato sauce","fr":"Sauce tomate","ar":"صلصة الطماطم"}'::jsonb, 0),
  ('ched', '{"en":"cheddar","fr":"cheddar","ar":"شيدر"}'::jsonb, 1),
  ('ol', '{"en":"olive","fr":"olives","ar":"زيتون"}'::jsonb, 2),
  ('anch', '{"en":"anchovies","fr":"anchois","ar":"أنشوجة"}'::jsonb, 3),
  ('veg', '{"en":"vegetables","fr":"légumes","ar":"خضار"}'::jsonb, 4),
  ('mush', '{"en":"mushroom","fr":"champignons","ar":"فطر"}'::jsonb, 5),
  ('chk', '{"en":"chicken","fr":"poulet","ar":"دجاج"}'::jsonb, 6),
  ('smk', '{"en":"smoked chicken","fr":"poulet fumé","ar":"دجاج مدخّن"}'::jsonb, 7),
  ('mrg', '{"en":"merguez","fr":"merguez","ar":"نقانق المرقاز"}'::jsonb, 8),
  ('tuna', '{"en":"tuna","fr":"thon","ar":"تونة"}'::jsonb, 9),
  ('mince', '{"en":"minced meat","fr":"viande hachée","ar":"لحم مفروم"}'::jsonb, 10),
  ('egg', '{"en":"eggs","fr":"œufs","ar":"بيض"}'::jsonb, 11),
  ('m3', '{"en":"3 meats","fr":"3 viandes","ar":"ثلاثة أنواع من اللحوم"}'::jsonb, 12),
  ('c3', '{"en":"3 cheeses","fr":"3 fromages","ar":"ثلاثة أنواع من الجبن"}'::jsonb, 13),
  ('rice', '{"en":"rice","fr":"riz","ar":"أرز"}'::jsonb, 14),
  ('corn', '{"en":"corn","fr":"maïs","ar":"ذرة"}'::jsonb, 15),
  ('tmt', '{"en":"tomato","fr":"tomate","ar":"طماطم"}'::jsonb, 16),
  ('peas', '{"en":"peas","fr":"petits pois","ar":"بازلاء"}'::jsonb, 17),
  ('mayo', '{"en":"mayonnaise","fr":"mayonnaise","ar":"مايونيز"}'::jsonb, 18),
  ('fus', '{"en":"fusilli pasta","fr":"pâtes fusilli","ar":"معكرونة فوزيلي"}'::jsonb, 19),
  ('cher', '{"en":"cherry tomato","fr":"tomates cerises","ar":"طماطم كرزية"}'::jsonb, 20),
  ('gher', '{"en":"gherkins","fr":"cornichons","ar":"مخلل الخيار"}'::jsonb, 21),
  ('bol', '{"en":"black olives","fr":"olives noires","ar":"زيتون أسود"}'::jsonb, 22),
  ('ch', '{"en":"cheese","fr":"fromage","ar":"جبن"}'::jsonb, 23),
  ('rom', '{"en":"romaine lettuce","fr":"laitue romaine","ar":"خس روماني"}'::jsonb, 24),
  ('bread', '{"en":"bread","fr":"pain","ar":"خبز"}'::jsonb, 25),
  ('single', '{"en":"(single size)","fr":"(taille unique)","ar":"(مقاس واحد)"}'::jsonb, 26),
  ('meat', '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, 27),
  ('ws', '{"en":"White sauce","fr":"Sauce blanche","ar":"صلصة بيضاء"}'::jsonb, 28),
  ('cheeses', '{"en":"Cheeses","fr":"Fromages","ar":"جبن"}'::jsonb, 29),
  ('cs', '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, 30),
  ('cso', '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, 31),
  ('egs', '{"en":"Egg","fr":"Œuf","ar":"بيضة"}'::jsonb, 32),
  ('gr', '{"en":"Gratinée","fr":"Gratinée","ar":"تغطية بالجبن المذوّب"}'::jsonb, 33),
  ('red', '{"en":"Red cheese","fr":"Fromage rouge","ar":"جبن أحمر"}'::jsonb, 34),
  ('gru', '{"en":"Gruyère cheese","fr":"Gruyère","ar":"جبن غرويير"}'::jsonb, 35),
  ('cam', '{"en":"Camembert cheese","fr":"Camembert","ar":"جبن كامومبير"}'::jsonb, 36),
  ('sal', '{"en":"Salad","fr":"Salade","ar":"سلطة"}'::jsonb, 37),
  ('fr', '{"en":"Fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, 38),
  ('ri', '{"en":"Rice","fr":"Riz","ar":"أرز"}'::jsonb, 39),
  ('mi', '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, 40)
on conflict (key) do nothing;

insert into public.categories (id, "position", emoji, name, note, is_visible, sides_label) values
  ('5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, '🍕', '{"en":"Pizza","fr":"Pizza","ar":"بيتزا"}'::jsonb, '{"en":"Sizes: M / L / XL. Margherita, Napolitaine and Végétarienne come in a single size.","fr":"Tailles : M / L / XL. La Margherita, la Napolitaine et la Végétarienne existent en une seule taille.","ar":"المقاسات: M / L / XL. تتوفر مارغريتا ونابوليتانا والنباتية بمقاس واحد."}'::jsonb, true, false),
  ('e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 1, '🍔', '{"en":"Burgers","fr":"Burgers","ar":"برغر"}'::jsonb, null, true, false),
  ('45d29677-11ea-442f-8cf8-61fd9fcd1d14', 2, '🥪', '{"en":"Sandwiches","fr":"Sandwichs","ar":"ساندويتشات"}'::jsonb, null, true, false),
  ('867c23c5-a35e-4698-8215-5a5863e745d4', 3, '🌯', '{"en":"Tacos","fr":"Tacos","ar":"تاكوس"}'::jsonb, null, true, false),
  ('b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 4, '🥟', '{"en":"Soufflet","fr":"Soufflet","ar":"سوفليه"}'::jsonb, null, true, false),
  ('77d4295d-def5-460e-80af-313865e78f3f', 5, '🍗', '{"en":"Chicken dishes","fr":"Plats à base de poulet","ar":"أطباق الدجاج"}'::jsonb, null, true, false),
  ('5058513f-9da7-4035-8a49-69ec706faa89', 6, '🥩', '{"en":"Meat dishes","fr":"Plats à base de viande","ar":"أطباق اللحوم"}'::jsonb, null, true, false),
  ('eb157e10-cf8b-42d1-8abd-18bf5107d15a', 7, '🍝', '{"en":"Pastas","fr":"Pâtes","ar":"المعكرونة"}'::jsonb, null, true, false),
  ('014f66ea-ea49-4e05-8e0d-7ceab40cb287', 8, '🧀', '{"en":"Gratin","fr":"Gratins","ar":"غراتان"}'::jsonb, null, true, true),
  ('c9adf017-cea1-4c9d-8a60-f31c03e43d66', 9, '🍲', '{"en":"Hot starters","fr":"Entrées chaudes","ar":"مقبلات ساخنة"}'::jsonb, null, true, false),
  ('af2fe77f-f9a7-4883-86f3-9ac2df999dee', 10, '🥗', '{"en":"Cold starters","fr":"Entrées froides","ar":"مقبلات باردة"}'::jsonb, null, true, false),
  ('5c867382-eb6f-45b3-8a15-25ec04dba282', 11, '🍰', '{"en":"Desserts","fr":"Desserts","ar":"الحلويات"}'::jsonb, null, true, false),
  ('78397b26-856f-4142-8a70-b9bce0e40f17', 12, '🧃', '{"en":"Juices","fr":"Jus","ar":"العصائر"}'::jsonb, null, true, false),
  ('b73c2388-c7c5-4acf-80c5-d23c9b561d74', 13, '🥤', '{"en":"Drinks","fr":"Boissons","ar":"المشروبات"}'::jsonb, null, true, false)
on conflict (id) do nothing;

insert into public.menu_groups (id, category_id, "position", title, columns) values
  ('847dc3ac-0fca-4089-8dd7-1f798a1c017d', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, null, '["M","L","XL"]'::jsonb),
  ('8410592e-5cd2-4f55-897c-0c427bbb1843', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 0, null, '[""]'::jsonb),
  ('0e1fad20-f004-4153-897b-2cf20d232940', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', 0, null, '[""]'::jsonb),
  ('cd0fe84b-e43b-4b2d-840d-7ade17079fc5', '867c23c5-a35e-4698-8215-5a5863e745d4', 0, null, '["M","L","XL"]'::jsonb),
  ('4c3a00c4-f886-4571-8d19-900d359538e9', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 0, null, '[""]'::jsonb),
  ('fbf86e1a-3028-4b2c-8682-4db21586ba37', '77d4295d-def5-460e-80af-313865e78f3f', 0, null, '[""]'::jsonb),
  ('123d7e23-c89d-4a91-85af-3253ef4d4d3e', '5058513f-9da7-4035-8a49-69ec706faa89', 0, null, '[""]'::jsonb),
  ('4729c3b4-f247-44ad-854e-7d48a591886e', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 0, null, '[""]'::jsonb),
  ('0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', 0, null, '[""]'::jsonb),
  ('71324034-421e-4430-8894-dc33e14c044d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 0, '{"en":"Soup","fr":"Soupes","ar":"الشوربات"}'::jsonb, '[""]'::jsonb),
  ('f784b27e-b19b-407a-83d1-ba9d3fee1c83', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 1, '{"en":"Bourak (2 pieces)","fr":"Bourak (2 pièces)","ar":"بوراك (قطعتان)"}'::jsonb, '[""]'::jsonb),
  ('8130aae0-56c7-40ea-80e1-f1f573b79b28', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', 0, null, '[""]'::jsonb),
  ('d931ecfd-b562-4ae1-8818-2b932e413c9a', '5c867382-eb6f-45b3-8a15-25ec04dba282', 0, null, '[""]'::jsonb),
  ('c7eea21c-aba9-49c0-8b0f-b511e392fa75', '5c867382-eb6f-45b3-8a15-25ec04dba282', 1, '{"en":"Crêpes","fr":"Crêpes","ar":"الكريب"}'::jsonb, '["Mordjane","Nutella"]'::jsonb),
  ('9763fa46-b038-4957-8fae-3ef57d1f9a09', '78397b26-856f-4142-8a70-b9bce0e40f17', 0, null, '[""]'::jsonb),
  ('5ef6c217-6197-4aa6-8fa7-8202cf150b36', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', 0, null, '[""]'::jsonb)
on conflict (id) do nothing;

insert into public.menu_items (id, category_id, group_id, "position", name, ingredients, prices, is_available, is_visible) values
  ('ef5d38cc-b56d-40a7-8c73-9f25d4d929ea', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 0, '{"en":"Margherita","fr":"Margherita","ar":"Margherita"}'::jsonb, '["tom","ched","ol"]'::jsonb, '[300]'::jsonb, true, true),
  ('6a39b1b2-0e3a-4049-8aec-4fe3ba33a9fb', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 1, '{"en":"Napolitaine","fr":"Napolitaine","ar":"Napolitaine"}'::jsonb, '["tom","ched","ol","anch"]'::jsonb, '[350]'::jsonb, true, true),
  ('e3499ba7-a47f-4beb-8710-1f9fde33115c', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 2, '{"en":"Végétarienne","fr":"Végétarienne","ar":"Végétarienne"}'::jsonb, '["tom","ched","ol","veg","mush"]'::jsonb, '[400]'::jsonb, true, true),
  ('dfed2265-3128-4eae-8ef3-7212fa57a091', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 3, '{"en":"Poulet","fr":"Poulet","ar":"Poulet"}'::jsonb, '["tom","ched","ol","chk"]'::jsonb, '[500,900,1500]'::jsonb, true, true),
  ('2d4ac78d-04eb-4ad2-8848-a104cdf4906e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 4, '{"en":"Poulet Fumé","fr":"Poulet Fumé","ar":"Poulet Fumé"}'::jsonb, '["tom","ched","ol","smk"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('1b40c840-32a5-410c-80bb-17cd0b6574f3', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 5, '{"en":"Poulet Marine","fr":"Poulet Marine","ar":"Poulet Marine"}'::jsonb, '["tom","ched","ol","chk"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('b0c41164-d588-4cce-8666-750229b2ad3e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 6, '{"en":"Constantina","fr":"Constantina","ar":"Constantina"}'::jsonb, '["tom","ched","ol","mrg"]'::jsonb, '[550,1000,1650]'::jsonb, true, true),
  ('5fe31824-6d7a-4010-86f5-73a810e8047e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 7, '{"en":"Thon","fr":"Thon","ar":"Thon"}'::jsonb, '["tom","ched","ol","tuna"]'::jsonb, '[600,1100,1800]'::jsonb, true, true),
  ('85be0164-110d-4de4-8e38-47e985882dfd', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 8, '{"en":"Calzon","fr":"Calzon","ar":"Calzon"}'::jsonb, '["tom","ched","ol","mince","egg"]'::jsonb, '[650,1200,1950]'::jsonb, true, true),
  ('a7b4bd71-079c-4d0b-8b6c-096b4bb550c6', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 9, '{"en":"3 Saisons","fr":"3 Saisons","ar":"3 Saisons"}'::jsonb, '["tom","ched","ol","m3"]'::jsonb, '[700,1300,2100]'::jsonb, true, true),
  ('bf74d680-f68e-4571-8180-7c931ce19033', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 10, '{"en":"3 Fromages","fr":"3 Fromages","ar":"3 Fromages"}'::jsonb, '["tom","ol","c3"]'::jsonb, '[750,1400,1250]'::jsonb, true, true),
  ('16c32ee5-f697-4ee4-8145-23820d93619d', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 11, '{"en":"4 Saisons","fr":"4 Saisons","ar":"4 Saisons"}'::jsonb, '["tom","ched","ol","chk","mince","tuna","mrg"]'::jsonb, '[800,1500,2400]'::jsonb, true, true),
  ('3229f3aa-38cb-4bc0-8d42-236097900c78', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 0, '{"en":"Burger Poulet Haché","fr":"Burger Poulet Haché","ar":"Burger Poulet Haché"}'::jsonb, '[]'::jsonb, '[200]'::jsonb, true, true),
  ('9fdcffb4-3d2a-4048-82bd-fa9c967dce2e', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 1, '{"en":"Burger Poulet Pané","fr":"Burger Poulet Pané","ar":"Burger Poulet Pané"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('dc543608-535a-4adc-881b-b40383390ee8', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 2, '{"en":"Burger Viande Hachée","fr":"Burger Viande Hachée","ar":"Burger Viande Hachée"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('321216de-f986-4b86-8f3e-5125ce60946c', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 3, '{"en":"Big Mac","fr":"Big Mac","ar":"Big Mac"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('7f25f577-13bd-4a4f-8a8c-9ea19431470e', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 4, '{"en":"Burger Smile","fr":"Burger Smile","ar":"Burger Smile"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('e1ad68bd-f75e-4706-872b-76e24c6c2244', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 0, '{"en":"Chawarma","fr":"Chawarma","ar":"Chawarma"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('76ad1928-22f6-463f-8b25-0f5484747808', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 1, '{"en":"Poulet Mariné","fr":"Poulet Mariné","ar":"Poulet Mariné"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('522581c9-b163-4ea4-830c-dd3b613b7184', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 2, '{"en":"Poulet Haché","fr":"Poulet Haché","ar":"Poulet Haché"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('b59c046e-1289-455d-84a7-ac99fd9c510a', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 3, '{"en":"Kebab Poulet","fr":"Kebab Poulet","ar":"Kebab Poulet"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('c75077a8-948a-4d54-8ed2-8a75084cc86e', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 4, '{"en":"Merguez","fr":"Merguez","ar":"Merguez"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('38f592a5-3ec4-4569-8c93-e1901fb660df', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 5, '{"en":"Sandwich Abats","fr":"Sandwich Abats","ar":"Sandwich Abats"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('cd6cb326-6eea-41ec-8e63-daeb32567aad', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 6, '{"en":"Kebab Viande","fr":"Kebab Viande","ar":"Kebab Viande"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('dec285fc-f962-4e68-8a26-0dd270da80cf', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 0, '{"en":"Tacos Chawarma","fr":"Tacos Chawarma","ar":"Tacos Chawarma"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('46210955-8253-4a38-8f76-9919fbb55a64', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 1, '{"en":"Tacos Poulet Haché","fr":"Tacos Poulet Haché","ar":"Tacos Poulet Haché"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('53882719-2cd8-48ff-8130-92f566314be1', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 2, '{"en":"Tacos aux Abats","fr":"Tacos aux Abats","ar":"Tacos aux Abats"}'::jsonb, '[]'::jsonb, '[400,600,850]'::jsonb, true, true),
  ('613fbd7a-392f-4698-8a63-c2911e41e02b', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 3, '{"en":"Tacos Viande Hachée","fr":"Tacos Viande Hachée","ar":"Tacos Viande Hachée"}'::jsonb, '[]'::jsonb, '[450,650,950]'::jsonb, true, true),
  ('aab9b091-0065-4378-8894-48718979f6dd', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 4, '{"en":"Tacos Mixte","fr":"Tacos Mixte","ar":"Tacos Mixte"}'::jsonb, '[]'::jsonb, '[450,650,950]'::jsonb, true, true),
  ('49dae816-71d7-4e1b-84dd-1a4fba3398bf', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 5, '{"en":"Tacos Smile","fr":"Tacos Smile","ar":"Tacos Smile"}'::jsonb, '["single"]'::jsonb, '[600]'::jsonb, true, true),
  ('42a1f742-9fe9-4646-844e-92e20bad6e68', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 0, '{"en":"Soufflet Poulet","fr":"Soufflet Poulet","ar":"Soufflet Poulet"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('8aab323f-d4c9-4b6a-8dc6-cad598decd36', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 1, '{"en":"Soufflet Thon","fr":"Soufflet Thon","ar":"Soufflet Thon"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('a9278d84-c665-4355-8d90-3b0488227014', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 2, '{"en":"Soufflet Viande Hachée","fr":"Soufflet Viande Hachée","ar":"Soufflet Viande Hachée"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('f0f14b94-49e8-4319-8c28-ffa458b6ca5d', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 3, '{"en":"Soufflet Merguez","fr":"Soufflet Merguez","ar":"Soufflet Merguez"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('93d0d18b-6268-44cc-8760-9a503f15d112', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 4, '{"en":"Soufflet Mixte","fr":"Soufflet Mixte","ar":"Soufflet Mixte"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('3dd76478-f8d6-4958-867e-125427bf6eb7', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 5, '{"en":"Soufflet 3 Fromages","fr":"Soufflet 3 Fromages","ar":"Soufflet 3 Fromages"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('42d5333f-2528-4e46-8388-d8273a9738e2', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 0, '{"en":"Plat Chawarma","fr":"Plat Chawarma","ar":"Plat Chawarma"}'::jsonb, '[]'::jsonb, '[650]'::jsonb, true, true),
  ('d504774f-9bca-4fe7-885f-942881f042c1', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 1, '{"en":"Plat Escalope Grillé","fr":"Plat Escalope Grillé","ar":"Plat Escalope Grillé"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('bf4448e7-49ee-4631-8863-00c0d493c4ec', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 2, '{"en":"Plat Kebab Poulet","fr":"Plat Kebab Poulet","ar":"Plat Kebab Poulet"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('0714fa1c-e97c-4bf1-8614-d09dbadd55cd', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 3, '{"en":"Plat Cuisses Poulet Mariné","fr":"Plat Cuisses Poulet Mariné","ar":"Plat Cuisses Poulet Mariné"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('3e810641-ecca-4adc-8659-394308d9760d', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 4, '{"en":"Plat Poulet à la Malinaise","fr":"Plat Poulet à la Malinaise","ar":"Plat Poulet à la Malinaise"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('8170c778-7d0a-46fd-86ce-343465290ab9', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 5, '{"en":"Plat Poulet Mariné","fr":"Plat Poulet Mariné","ar":"Plat Poulet Mariné"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('41324af8-7b56-4232-8512-d16cb0887640', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 6, '{"en":"Plat Abats","fr":"Plat Abats","ar":"Plat Abats"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('8c31bab7-d63c-43b4-8b9d-1274956cc535', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 7, '{"en":"Plat Poulet à la Crème","fr":"Plat Poulet à la Crème","ar":"Plat Poulet à la Crème"}'::jsonb, '[]'::jsonb, '[850]'::jsonb, true, true),
  ('6a47e7c7-9c79-443a-8ecf-b02bf17738af', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 8, '{"en":"Plat Cordon Bleu","fr":"Plat Cordon Bleu","ar":"Plat Cordon Bleu"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('898dda62-5663-4a81-825a-12e2002533ee', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 0, '{"en":"Plat Kebab Viande","fr":"Plat Kebab Viande","ar":"Plat Kebab Viande"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('05533aca-2459-4e3a-8033-f331ad4fda25', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 1, '{"en":"Plat Steak à Cheval","fr":"Plat Steak à Cheval","ar":"Plat Steak à Cheval"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('50829c19-6c77-4188-8d51-6ef9c8e8f632', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 2, '{"en":"Plat Entrecôte de Bœuf","fr":"Plat Entrecôte de Bœuf","ar":"Plat Entrecôte de Bœuf"}'::jsonb, '[]'::jsonb, '[1300]'::jsonb, true, true),
  ('a83bd436-bdfb-4ccb-8232-9b608eb359d0', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 3, '{"en":"Machawi Smile Food (2 people)","fr":"Machawi Smile Food (2 personnes)","ar":"مشاوي سمايل فود (لشخصين)"}'::jsonb, '[]'::jsonb, '[2500]'::jsonb, true, true),
  ('4b31a9ad-4ee2-41a8-8e86-1d14178b2821', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 4, '{"en":"Machawi Smile Food (3 people)","fr":"Machawi Smile Food (3 personnes)","ar":"مشاوي سمايل فود (لثلاثة أشخاص)"}'::jsonb, '[]'::jsonb, '[3500]'::jsonb, true, true),
  ('14696661-93a2-4c0a-8c6b-06057670bff6', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 5, '{"en":"Machawi Smile Food (family)","fr":"Machawi Smile Food (familiale)","ar":"مشاوي سمايل فود (للعائلة)"}'::jsonb, '[]'::jsonb, '[5000]'::jsonb, true, true),
  ('df9b0218-e9f4-42ab-8743-fb33f108b4f3', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 0, '{"en":"Macaronie Thon Rouge","fr":"Macaronie Thon Rouge","ar":"Macaronie Thon Rouge"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('fc8d52f0-3fa2-4e57-8d7d-d629dd0d65e2', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 1, '{"en":"Farfalle Poulet","fr":"Farfalle Poulet","ar":"Farfalle Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('dee2f49c-330d-4fb8-8e3d-4bed9bc6db37', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 2, '{"en":"Tagliatelles au Poulet","fr":"Tagliatelles au Poulet","ar":"Tagliatelles au Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('e4776287-b02e-4b52-8da2-8e6a73d44b34', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 0, '{"en":"Gratin Poulet","fr":"Gratin Poulet","ar":"Gratin Poulet"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('e05a0eb6-ede2-4c47-8450-2248471e0b04', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 1, '{"en":"Gratin Viande Hachée","fr":"Gratin Viande Hachée","ar":"Gratin Viande Hachée"}'::jsonb, '[]'::jsonb, '[650]'::jsonb, true, true),
  ('a6874f94-da0e-4a9d-8bbb-be1a8055f66d', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 2, '{"en":"Gratin Mixte","fr":"Gratin Mixte","ar":"Gratin Mixte"}'::jsonb, '[]'::jsonb, '[700]'::jsonb, true, true),
  ('b8066158-b4a3-4681-8055-0837071304e9', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 3, '{"en":"Gratin Crevettes","fr":"Gratin Crevettes","ar":"Gratin Crevettes"}'::jsonb, '[]'::jsonb, '[1000]'::jsonb, true, true),
  ('abe22346-7571-4353-8cbd-bfd6616f9c34', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 0, '{"en":"Crème Légumes","fr":"Crème Légumes","ar":"Crème Légumes"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('17735c8f-b08e-4dd3-82a8-982a5cc8f051', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 1, '{"en":"Soupe de Poulet au Fromage","fr":"Soupe de Poulet au Fromage","ar":"Soupe de Poulet au Fromage"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('cd00f6c6-deff-4ee4-84bf-f97afc660e5d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 2, '{"en":"Soupe de Poisson","fr":"Soupe de Poisson","ar":"Soupe de Poisson"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('1b8299ad-784d-48ef-875f-9eb889373b31', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 0, '{"en":"Chicken + Cheese","fr":"Poulet + Fromage","ar":"دجاج + جبن"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('26d80eb6-bfe7-4a62-85a1-8049f6aec06d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 1, '{"en":"Minced Meat + Cheese","fr":"Viande Hachée + Fromage","ar":"لحم مفروم + جبن"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('f17465ad-8f9b-42f9-845d-878ccd563f09', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 2, '{"en":"Shrimp","fr":"Crevettes","ar":"جمبري"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('772bf62d-902d-4aaa-85c1-c45e70aba2a7', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', '8130aae0-56c7-40ea-80e1-f1f573b79b28', 0, '{"en":"Salade de Riz","fr":"Salade de Riz","ar":"Salade de Riz"}'::jsonb, '["rice","corn","tuna","egg","tmt","peas","mayo"]'::jsonb, '[350]'::jsonb, true, true),
  ('57ba8b2d-7305-4204-8d5e-b51316f20ec4', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', '8130aae0-56c7-40ea-80e1-f1f573b79b28', 1, '{"en":"Salade Variée","fr":"Salade Variée","ar":"Salade Variée"}'::jsonb, '["fus","cher","tuna","gher","bol","egg","corn","ch"]'::jsonb, '[450]'::jsonb, true, true),
  ('4ed83d58-3a65-4734-85c6-ebe2c21b1424', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', '8130aae0-56c7-40ea-80e1-f1f573b79b28', 2, '{"en":"Salade César","fr":"Salade César","ar":"Salade César"}'::jsonb, '["rom","chk","bread","ch","cher","mayo"]'::jsonb, '[600]'::jsonb, true, true),
  ('4b8607a7-6f2e-418d-8233-abdff56d1afe', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 0, '{"en":"Cheese Cake","fr":"Cheese Cake","ar":"Cheese Cake"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('0f18f3be-b7c1-4508-8a2d-3bfef7c66bbf', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 1, '{"en":"Crème Brûlée","fr":"Crème Brûlée","ar":"Crème Brûlée"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('3e0bcaee-8987-408e-89f4-582fe79c18b0', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 2, '{"en":"Tiramisu","fr":"Tiramisu","ar":"Tiramisu"}'::jsonb, '[]'::jsonb, '[200]'::jsonb, true, true),
  ('c687c344-d06e-4f47-8d06-ba717bccc885', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 0, '{"en":"Simple","fr":"Simple","ar":"Simple"}'::jsonb, '[]'::jsonb, '[250,300]'::jsonb, true, true),
  ('43941527-0bc0-49ad-85ed-bd3ff9977302', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 1, '{"en":"Banane","fr":"Banane","ar":"Banane"}'::jsonb, '[]'::jsonb, '[350,450]'::jsonb, true, true),
  ('a086fd54-0fe1-4b19-8a16-0f1a89c399db', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 2, '{"en":"Ananas","fr":"Ananas","ar":"Ananas"}'::jsonb, '[]'::jsonb, '[350,450]'::jsonb, true, true),
  ('22eca963-7fc9-4c43-8eb1-76a6a55e1c36', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 3, '{"en":"Fraise","fr":"Fraise","ar":"Fraise"}'::jsonb, '[]'::jsonb, '[400,450]'::jsonb, true, true),
  ('e0305098-0d6a-4730-8c8c-1f079ebc4301', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 4, '{"en":"Noisette","fr":"Noisette","ar":"Noisette"}'::jsonb, '[]'::jsonb, '[450,500]'::jsonb, true, true),
  ('8c6a6747-a255-4a65-86ef-1a984ba4e89e', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 5, '{"en":"2 Fruits","fr":"2 Fruits","ar":"2 Fruits"}'::jsonb, '[]'::jsonb, '[400,500]'::jsonb, true, true),
  ('cc816fd5-5698-4610-89e5-26c157054c88', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 6, '{"en":"3 Fruits","fr":"3 Fruits","ar":"3 Fruits"}'::jsonb, '[]'::jsonb, '[450,550]'::jsonb, true, true),
  ('5053a8f8-6bbd-4eda-8cdc-f8de0e566186', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'c7eea21c-aba9-49c0-8b0f-b511e392fa75', 7, '{"en":"Spécial","fr":"Spécial","ar":"Spécial"}'::jsonb, '[]'::jsonb, '[550,650]'::jsonb, true, true),
  ('c3ddf624-c53d-40a8-8a99-ca381dbc0f15', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 0, '{"en":"Jus Fraise","fr":"Jus Fraise","ar":"Jus Fraise"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('e53023e3-03c9-4ec6-8034-0f735a50d79e', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 1, '{"en":"Jus Banane","fr":"Jus Banane","ar":"Jus Banane"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('4cbe9673-ef17-4c67-8eea-62f568fedf81', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 2, '{"en":"Jus Orange","fr":"Jus Orange","ar":"Jus Orange"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('ad1a7cfe-9189-4067-8038-845fd68b40c1', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 3, '{"en":"Jus Citron","fr":"Jus Citron","ar":"Jus Citron"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('5c79577a-a212-445e-8873-30ff4e416bb3', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 4, '{"en":"Jus Mojito","fr":"Jus Mojito","ar":"Jus Mojito"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('f3fc95b0-44fd-4284-8bbd-c3f01a92cbf1', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 5, '{"en":"Jus Cocktail","fr":"Jus Cocktail","ar":"Jus Cocktail"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('b941650c-a57f-4c20-8bad-a52096b3bde9', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 0, '{"en":"Boisson Gazeuse","fr":"Boisson Gazeuse","ar":"Boisson Gazeuse"}'::jsonb, '["1 L"]'::jsonb, '[150]'::jsonb, true, true),
  ('e6fd876a-9b2f-4492-8ce2-d77f9da2d2f7', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 1, '{"en":"Jus","fr":"Jus","ar":"Jus"}'::jsonb, '["1 L"]'::jsonb, '[150]'::jsonb, true, true),
  ('15e53c4f-fae6-43f5-8084-c18bbeba2ce6', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 2, '{"en":"Canette Coca","fr":"Canette Coca","ar":"Canette Coca"}'::jsonb, '["25 cl"]'::jsonb, '[100]'::jsonb, true, true),
  ('47ac2620-3862-4b09-8a39-8bb405de391d', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 3, '{"en":"Boisson Coca","fr":"Boisson Coca","ar":"Boisson Coca"}'::jsonb, '["50 cl"]'::jsonb, '[90]'::jsonb, true, true),
  ('7e90e829-bedb-496f-8c66-eb87e5e9d967', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 4, '{"en":"Boisson Coca","fr":"Boisson Coca","ar":"Boisson Coca"}'::jsonb, '["33 cl"]'::jsonb, '[70]'::jsonb, true, true),
  ('662a7643-fec9-415a-8a45-5ab1ee70421c', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 5, '{"en":"Boisson Gazeuse","fr":"Boisson Gazeuse","ar":"Boisson Gazeuse"}'::jsonb, '["33 cl"]'::jsonb, '[60]'::jsonb, true, true),
  ('446a87fa-2277-4cdf-8ad9-533c0b7c4cdd', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 6, '{"en":"Jus","fr":"Jus","ar":"Jus"}'::jsonb, '["33 cl"]'::jsonb, '[70]'::jsonb, true, true),
  ('87eb7c89-07e0-469b-87c0-c0f8906b6e28', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 7, '{"en":"Eau Minérale","fr":"Eau Minérale","ar":"Eau Minérale"}'::jsonb, '["1.5 L"]'::jsonb, '[50]'::jsonb, true, true),
  ('d3e44820-e56d-4f00-8bab-f28dc0f7af85', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 8, '{"en":"Eau Minérale","fr":"Eau Minérale","ar":"Eau Minérale"}'::jsonb, '["0.5 L"]'::jsonb, '[30]'::jsonb, true, true)
on conflict (id) do nothing;

insert into public.supplements (id, category_id, "position", name, prices, is_available) values
  ('8a65a296-0ec7-4f92-804c-06e4b7b95198', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[200]'::jsonb, true),
  ('3e1ad4bf-8a5d-4fd7-8d21-13574a169a29', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 1, '{"en":"White sauce","fr":"Sauce blanche","ar":"صلصة بيضاء"}'::jsonb, '[100]'::jsonb, true),
  ('4e6ffb19-ee29-4ae2-818c-f3d6b7407754', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 2, '{"en":"Cheeses","fr":"Fromages","ar":"جبن"}'::jsonb, '[200]'::jsonb, true),
  ('a14e1529-9612-42b8-8b1d-497483f1f1c1', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 0, '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, '[200]'::jsonb, true),
  ('ffac021d-201e-4749-860f-46e59ad088af', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[200]'::jsonb, true),
  ('54679bd5-f948-4148-8a7f-1fd2e13e3428', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[100]'::jsonb, true),
  ('74094848-eaca-432e-8c17-b495c72b084c', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 3, '{"en":"Egg","fr":"Œuf","ar":"بيضة"}'::jsonb, '[50]'::jsonb, true),
  ('4d94432e-dad1-412a-8cac-6ab898e9e582', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[200]'::jsonb, true),
  ('cc8c3c16-2ccc-4251-8c9e-cd30d2191535', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[150]'::jsonb, true),
  ('e763cdf6-a8fb-42d2-8861-23d14e5437f0', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[100]'::jsonb, true),
  ('ebd9c246-264d-4f10-8cbb-8fb7ccc056a7', '867c23c5-a35e-4698-8215-5a5863e745d4', 0, '{"en":"Gratinée","fr":"Gratinée","ar":"تغطية بالجبن المذوّب"}'::jsonb, '[100,150,200]'::jsonb, true),
  ('1562c6f5-1660-4652-8dc4-778311aa34d7', '867c23c5-a35e-4698-8215-5a5863e745d4', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[100,150,200]'::jsonb, true),
  ('e57cce67-57a9-454b-8e76-1623b8317e57', '867c23c5-a35e-4698-8215-5a5863e745d4', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[50]'::jsonb, true),
  ('678a5b9c-28d6-4d37-809c-8d47d375038b', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 0, '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, '[150]'::jsonb, true),
  ('aca9e189-7377-4769-88a6-26d5b77bc68c', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 1, '{"en":"Cheeses (cheddar, rouge, gruyère)","fr":"Fromages (cheddar, rouge, gruyère)","ar":"جبن (شيدر، أحمر، غرويير)"}'::jsonb, '[150]'::jsonb, true),
  ('39ea887f-27e6-4614-8bf2-6f033dc14de8', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 2, '{"en":"Cheese sauce","fr":"Sauce fromagère","ar":"صلصة الجبن"}'::jsonb, '[50]'::jsonb, true),
  ('082ab3d1-4253-42c9-8198-90552aa8d39a', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 0, '{"en":"Red cheese","fr":"Fromage rouge","ar":"جبن أحمر"}'::jsonb, '[200]'::jsonb, true),
  ('ffc74ecf-3f86-4f8c-8a0c-89b40d583ca0', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 1, '{"en":"Gruyère cheese","fr":"Gruyère","ar":"جبن غرويير"}'::jsonb, '[200]'::jsonb, true),
  ('b52993cb-4403-41d6-8046-99da4e57b045', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 2, '{"en":"Camembert cheese","fr":"Camembert","ar":"جبن كامومبير"}'::jsonb, '[150]'::jsonb, true),
  ('056a7b77-8068-4163-83ae-bcb1cd666a15', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', 0, '{"en":"Salad","fr":"Salade","ar":"سلطة"}'::jsonb, '[100]'::jsonb, true),
  ('dc18d073-8627-441b-88f2-eee8bd6e034d', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', 1, '{"en":"Fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, '[100]'::jsonb, true),
  ('1979ffbc-72fe-476a-80a0-1b9b91179a95', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', 2, '{"en":"Rice","fr":"Riz","ar":"أرز"}'::jsonb, '[150]'::jsonb, true)
on conflict (id) do nothing;

insert into public.delivery_zones (id, "position", name, fee, is_active) values
  ('jijel', 0, '{"en":"Jijel (town)","fr":"Jijel (ville)","ar":"جيجل (المدينة)"}'::jsonb, 300, true),
  ('mez', 1, '{"en":"Mezghitane / Haraten","fr":"Mezghitane / Haraten","ar":"مزغيطان / حراتن"}'::jsonb, 450, true),
  ('far', 2, '{"en":"El Aouana / Taher / Kaous","fr":"El Aouana / Taher / Kaous","ar":"العوانة / الطاهير / قاوس"}'::jsonb, 600, true)
on conflict (id) do nothing;

insert into public.restaurant_settings (id, shop, whatsapp, currency, ordering_enabled, dine_in_enabled, dine_in_auto_approve, order_prefix) values
  (1, '{"lat":36.8063112,"lng":5.7488661,"url":"https://maps.app.goo.gl/yCwh8jLaycnybaS99","addr":{"en":"","fr":"","ar":""}}'::jsonb, '213781673388', 'DA', true, true, false, 'SF')
on conflict (id) do nothing;

notify pgrst, 'reload schema';
commit;
