-- =====================================================================
-- Mega Pizza Jijel - ONE-PASTE INSTALL (schema + seed)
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
  ('pizza_sauce', '{"en":"Pizza sauce","fr":"Sauce pizza","ar":"صلصة البيتزا"}'::jsonb, 0),
  ('cheese', '{"en":"Cheese","fr":"Fromage","ar":"جبن"}'::jsonb, 1),
  ('olives', '{"en":"Olives","fr":"Olives","ar":"زيتون"}'::jsonb, 2),
  ('minced_meat', '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, 3),
  ('chicken', '{"en":"Chicken","fr":"Poulet","ar":"دجاج"}'::jsonb, 4),
  ('merguez', '{"en":"Merguez","fr":"Merguez","ar":"مرقاز"}'::jsonb, 5),
  ('bell_peppers', '{"en":"Bell peppers","fr":"Poivrons","ar":"فلفل حلو"}'::jsonb, 6),
  ('mushrooms', '{"en":"Mushrooms","fr":"Champignons","ar":"فطر"}'::jsonb, 7),
  ('tomatoes', '{"en":"Tomatoes","fr":"Tomates","ar":"طماطم"}'::jsonb, 8),
  ('onion', '{"en":"Onion","fr":"Oignon","ar":"بصل"}'::jsonb, 9),
  ('tuna', '{"en":"Tuna","fr":"Thon","ar":"تونة"}'::jsonb, 10),
  ('chili', '{"en":"Hot pepper","fr":"Piment fort","ar":"فلفل حار"}'::jsonb, 11),
  ('shrimp', '{"en":"Shrimp","fr":"Crevettes","ar":"قمرون"}'::jsonb, 12),
  ('smoked_turkey', '{"en":"Smoked turkey","fr":"Dinde fumée","ar":"ديك رومي مدخن"}'::jsonb, 13),
  ('seafood', '{"en":"Seafood","fr":"Fruits de mer","ar":"فواكه البحر"}'::jsonb, 14),
  ('salmon', '{"en":"Salmon","fr":"Saumon","ar":"سلمون"}'::jsonb, 15),
  ('blue_cheese', '{"en":"Blue cheese","fr":"Fromage bleu","ar":"جبن أزرق"}'::jsonb, 16),
  ('camembert', '{"en":"Camembert","fr":"Camembert","ar":"كامامبير"}'::jsonb, 17),
  ('anchovies', '{"en":"Anchovies","fr":"Anchois","ar":"أنشوجة"}'::jsonb, 18),
  ('fresh_cream', '{"en":"Fresh cream","fr":"Crème fraîche","ar":"كريمة طازجة"}'::jsonb, 19),
  ('gruyere', '{"en":"Gruyère sauce","fr":"Sauce gruyère","ar":"صلصة غرويير"}'::jsonb, 20),
  ('mozzarella', '{"en":"Mozzarella","fr":"Mozzarella","ar":"موزاريلا"}'::jsonb, 21),
  ('smoked_salmon', '{"en":"Smoked salmon","fr":"Saumon fumé","ar":"سلمون مدخن"}'::jsonb, 22),
  ('veggies', '{"en":"Vegetables","fr":"Légumes","ar":"خضار"}'::jsonb, 23),
  ('chicken_hash', '{"en":"Minced chicken","fr":"Poulet haché","ar":"دجاج مفروم"}'::jsonb, 24),
  ('fries', '{"en":"French fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, 25),
  ('grated_cheese', '{"en":"Grated cheese","fr":"Fromage râpé","ar":"جبن مبشور"}'::jsonb, 26),
  ('offal', '{"en":"Offal","fr":"Abats","ar":"أحشاء"}'::jsonb, 27),
  ('eggs', '{"en":"Eggs","fr":"Œufs","ar":"بيض"}'::jsonb, 28),
  ('double_cheese', '{"en":"Double cheese","fr":"Double fromage","ar":"جبن مزدوج"}'::jsonb, 29),
  ('meat', '{"en":"Meat","fr":"Viande","ar":"لحم"}'::jsonb, 30),
  ('all_ing', '{"en":"All the ingredients…","fr":"Tous les ingrédients…","ar":"كل المكونات…"}'::jsonb, 31),
  ('melted_cheese', '{"en":"Melted cheese","fr":"Fromage fondu","ar":"جبن ذائب"}'::jsonb, 32),
  ('berbere_cheese', '{"en":"Berber cheese","fr":"Fromage berbère","ar":"جبن بربري"}'::jsonb, 33),
  ('liver', '{"en":"Liver","fr":"Foie","ar":"كبد"}'::jsonb, 34),
  ('chicken_patty', '{"en":"Chicken patty (80 g)","fr":"Steak de poulet (80 g)","ar":"قرص دجاج (80 غ)"}'::jsonb, 35),
  ('lettuce', '{"en":"Lettuce","fr":"Laitue","ar":"خس"}'::jsonb, 36),
  ('caramelized_onion', '{"en":"Caramelized onion","fr":"Oignon caramélisé","ar":"بصل مكرمل"}'::jsonb, 37),
  ('slice', '{"en":"Cheese slice","fr":"Tranche de fromage","ar":"شريحة جبن"}'::jsonb, 38),
  ('burger_sauce', '{"en":"Burger sauce","fr":"Sauce burger","ar":"صلصة برغر"}'::jsonb, 39),
  ('beef_patty', '{"en":"Beef patty (80 g)","fr":"Steak haché de bœuf (80 g)","ar":"قرص لحم بقري مفروم (80 غ)"}'::jsonb, 40),
  ('beef', '{"en":"Beef","fr":"Bœuf","ar":"لحم بقري"}'::jsonb, 41),
  ('spread_cheese', '{"en":"Spread cheese","fr":"Fromage à tartiner","ar":"جبن قابل للدهن"}'::jsonb, 42),
  ('beef_patty_100', '{"en":"Beef patty (100 g)","fr":"Steak haché de bœuf (100 g)","ar":"قرص لحم بقري مفروم (100 غ)"}'::jsonb, 43),
  ('cheddar_sauce', '{"en":"Cheddar sauce","fr":"Sauce cheddar","ar":"صلصة شيدر"}'::jsonb, 44),
  ('gouda', '{"en":"Gouda","fr":"Gouda","ar":"جودة"}'::jsonb, 45),
  ('cheese_sauce', '{"en":"Cheese sauce","fr":"Sauce fromage","ar":"صلصة الجبن"}'::jsonb, 46),
  ('nutella_mordjane', '{"en":"Nutella or Mordjane","fr":"Nutella ou Mordjane","ar":"نوتيلا أو موردجان"}'::jsonb, 47),
  ('fruits_mix', '{"en":"Strawberry, lemon, raspberry, cherry","fr":"Fraise, citron, framboise, cerise","ar":"فراولة، ليمون، توت، كرز"}'::jsonb, 48),
  ('veg_pizza', '{"en":"Vegetarian","fr":"Végétarienne","ar":"نباتية"}'::jsonb, 49),
  ('boisee_poulet', '{"en":"Boisée chicken","fr":"Boisée poulet","ar":"بويزي دجاج"}'::jsonb, 50),
  ('three_cheese', '{"en":"Three cheeses","fr":"Trois fromages","ar":"ثلاثة أجبان"}'::jsonb, 51),
  ('four_cheese', '{"en":"Boisée 4 cheeses","fr":"Boisée 4 fromages","ar":"بويزي 4 أجبان"}'::jsonb, 52),
  ('boisee_dinde', '{"en":"Boisée smoked turkey","fr":"Boisée dinde fumée","ar":"بويزي ديك رومي مدخن"}'::jsonb, 53),
  ('sup_tuna', '{"en":"Tuna","fr":"Thon","ar":"تونة"}'::jsonb, 54),
  ('sup_chicken', '{"en":"Chicken","fr":"Poulet","ar":"دجاج"}'::jsonb, 55),
  ('sup_camembert', '{"en":"Camembert","fr":"Camembert","ar":"كامامبير"}'::jsonb, 56),
  ('sup_turkey', '{"en":"Smoked turkey","fr":"Dinde fumée","ar":"ديك رومي مدخن"}'::jsonb, 57),
  ('sup_meat', '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, 58),
  ('sup_seafood', '{"en":"Seafood","fr":"Fruits de mer","ar":"فواكه البحر"}'::jsonb, 59),
  ('sup_cheese', '{"en":"Cheese","fr":"Fromage","ar":"جبن"}'::jsonb, 60),
  ('sup_salmon', '{"en":"Salmon","fr":"Saumon","ar":"سلمون"}'::jsonb, 61),
  ('sup_mushrooms', '{"en":"Mushrooms","fr":"Champignons","ar":"فطر"}'::jsonb, 62),
  ('sup_gruyere', '{"en":"Gruyère sauce","fr":"Sauce gruyère","ar":"صلصة غرويير"}'::jsonb, 63),
  ('sup_merguez', '{"en":"Merguez","fr":"Merguez","ar":"مرقاز"}'::jsonb, 64),
  ('sup_shrimp', '{"en":"Shrimp","fr":"Crevettes","ar":"قمرون"}'::jsonb, 65),
  ('sup_cheddar', '{"en":"Cheddar","fr":"Cheddar","ar":"شيدر"}'::jsonb, 66),
  ('sup_smoked_chicken', '{"en":"Smoked chicken","fr":"Poulet fumé","ar":"دجاج مدخن"}'::jsonb, 67)
on conflict (key) do nothing;

insert into public.categories (id, "position", emoji, name, note, is_visible, sides_label) values
  ('5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, '🍕', '{"en":"Pizzas","fr":"Pizzas","ar":"بيتزا"}'::jsonb, '{"en":"XL, 2xL and 3xL pizzas: four flavours of your choice — price depends on the topping.","fr":"Pizzas xL, 2xL, 3xL : quatre saveurs au choix — prix selon l''ingrédient.","ar":"بيتزا XL و2xL و3xL: أربع نكهات من اختيارك — السعر حسب المكوّن."}'::jsonb, true, false),
  ('e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 1, '🌮', '{"en":"Tacos","fr":"Tacos","ar":"تاكوس"}'::jsonb, null, true, false),
  ('45d29677-11ea-442f-8cf8-61fd9fcd1d14', 2, '🥟', '{"en":"Soufflés","fr":"Soufflés","ar":"سوفليه"}'::jsonb, null, true, false),
  ('867c23c5-a35e-4698-8215-5a5863e745d4', 3, '🍔', '{"en":"Burgers","fr":"Burgers","ar":"برغر"}'::jsonb, null, true, false),
  ('b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 4, '🧀', '{"en":"Gratins & Poutines","fr":"Gratins & Poutines","ar":"غراتان وبوتين"}'::jsonb, null, true, false),
  ('77d4295d-def5-460e-80af-313865e78f3f', 5, '🍟', '{"en":"Fries","fr":"Frites","ar":"بطاطا مقلية"}'::jsonb, null, true, false),
  ('5058513f-9da7-4035-8a49-69ec706faa89', 6, '🧒', '{"en":"Kids Menu","fr":"Menu enfant","ar":"وجبة الأطفال"}'::jsonb, null, true, false),
  ('eb157e10-cf8b-42d1-8abd-18bf5107d15a', 7, '🥞', '{"en":"Crêpes, Waffles & Pancakes","fr":"Crêpes, Gaufres & Pancakes","ar":"كريب ووافل وبان كيك"}'::jsonb, null, true, false),
  ('014f66ea-ea49-4e05-8e0d-7ceab40cb287', 8, '🍰', '{"en":"Cheesecakes","fr":"Cheesecakes","ar":"تشيز كيك"}'::jsonb, null, true, false),
  ('c9adf017-cea1-4c9d-8a60-f31c03e43d66', 9, '🍮', '{"en":"Tiramisu, Mousses & Baked Desserts","fr":"Tiramisu, Mousses & Desserts au four","ar":"تيراميسو وموس وحلويات الفرن"}'::jsonb, null, true, false),
  ('af2fe77f-f9a7-4883-86f3-9ac2df999dee', 10, '🍓', '{"en":"Fruitella","fr":"Fruitella","ar":"فروتيلا"}'::jsonb, null, true, false),
  ('5c867382-eb6f-45b3-8a15-25ec04dba282', 11, '🍃', '{"en":"Mojitos","fr":"Mojitos","ar":"موهيتو"}'::jsonb, null, true, false),
  ('78397b26-856f-4142-8a70-b9bce0e40f17', 12, '🥛', '{"en":"Milkshakes","fr":"Milkshakes","ar":"ميلك شيك"}'::jsonb, null, true, false),
  ('b73c2388-c7c5-4acf-80c5-d23c9b561d74', 13, '🍹', '{"en":"Mocktails","fr":"Mocktails","ar":"موكتيل"}'::jsonb, null, true, false),
  ('cc51d9b7-42e4-46cf-83d9-dce133847d19', 14, '🧃', '{"en":"Juices & Cocktails","fr":"Jus & Cocktails","ar":"عصائر وكوكتيل"}'::jsonb, null, true, false),
  ('6855d946-836c-471d-8e98-92940a4780df', 15, '🧇', '{"en":"Bubble Waffles","fr":"Bubble Waffles","ar":"بابل وافل"}'::jsonb, null, true, false),
  ('4bc86cac-b3c0-4000-88b0-01040477fabf', 16, '☕', '{"en":"Hot Drinks","fr":"Boissons chaudes","ar":"مشروبات ساخنة"}'::jsonb, null, true, false),
  ('124a7672-ed11-4c7e-824a-60728bbf9ad6', 17, '🥤', '{"en":"Cold Drinks","fr":"Boissons fraîches","ar":"مشروبات باردة"}'::jsonb, null, true, false)
on conflict (id) do nothing;

insert into public.menu_groups (id, category_id, "position", title, columns) values
  ('847dc3ac-0fca-4089-8dd7-1f798a1c017d', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, '{"en":"Base sauce pizza","fr":"Base sauce pizza","ar":"قاعدة صلصة البيتزا"}'::jsonb, '["L","XL","2xL","3xL"]'::jsonb),
  ('81aada01-9bbf-4861-8827-fcfdf0fe52de', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 1, '{"en":"Base crème fraîche","fr":"Base crème fraîche","ar":"قاعدة الكريمة الطازجة"}'::jsonb, '["L","XL","2xL","3xL"]'::jsonb),
  ('3ad922b7-2008-4267-8ade-94f96f1dc172', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 2, '{"en":"1/4 Pizzas (4 flavours)","fr":"1/4 Pizzas (4 saveurs)","ar":"بيتزا 1/4 (4 نكهات)"}'::jsonb, '["XL","2L","3L"]'::jsonb),
  ('9aa97a63-0201-4f13-89a1-b1e0e1752568', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 3, '{"en":"1/8 Pizza (8 flavours)","fr":"1/8 Pizza (8 saveurs)","ar":"بيتزا 1/8 (8 نكهات)"}'::jsonb, '["2L","3L"]'::jsonb),
  ('8410592e-5cd2-4f55-897c-0c427bbb1843', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', 0, null, '[""]'::jsonb),
  ('0e1fad20-f004-4153-897b-2cf20d232940', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', 0, null, '[""]'::jsonb),
  ('cd0fe84b-e43b-4b2d-840d-7ade17079fc5', '867c23c5-a35e-4698-8215-5a5863e745d4', 0, null, '[""]'::jsonb),
  ('4c3a00c4-f886-4571-8d19-900d359538e9', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', 0, null, '[""]'::jsonb),
  ('fbf86e1a-3028-4b2c-8682-4db21586ba37', '77d4295d-def5-460e-80af-313865e78f3f', 0, null, '[""]'::jsonb),
  ('123d7e23-c89d-4a91-85af-3253ef4d4d3e', '5058513f-9da7-4035-8a49-69ec706faa89', 0, null, '[""]'::jsonb),
  ('4729c3b4-f247-44ad-854e-7d48a591886e', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 0, '{"en":"Crêpes","fr":"Crêpes","ar":"كريب"}'::jsonb, '[""]'::jsonb),
  ('5c228f09-e38e-4703-8b46-17bac97ce511', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 1, '{"en":"Waffles","fr":"Gaufres","ar":"وافل"}'::jsonb, '[""]'::jsonb),
  ('ad0c912c-0968-4f86-89ea-b5716b81f7ce', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 2, '{"en":"Pancakes","fr":"Pancakes","ar":"بان كيك"}'::jsonb, '[""]'::jsonb),
  ('0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', 0, null, '[""]'::jsonb),
  ('71324034-421e-4430-8894-dc33e14c044d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 0, '{"en":"Tiramisu","fr":"Tiramisu","ar":"تيراميسو"}'::jsonb, '[""]'::jsonb),
  ('f784b27e-b19b-407a-83d1-ba9d3fee1c83', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 1, '{"en":"Mousses","fr":"Mousses","ar":"موس"}'::jsonb, '[""]'::jsonb),
  ('6f2217d2-8726-4956-8c4a-5f4b3259ee63', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 2, '{"en":"Baked desserts","fr":"Desserts au four","ar":"حلويات الفرن"}'::jsonb, '[""]'::jsonb),
  ('8130aae0-56c7-40ea-80e1-f1f573b79b28', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', 0, null, '[""]'::jsonb),
  ('d931ecfd-b562-4ae1-8818-2b932e413c9a', '5c867382-eb6f-45b3-8a15-25ec04dba282', 0, null, '[""]'::jsonb),
  ('9763fa46-b038-4957-8fae-3ef57d1f9a09', '78397b26-856f-4142-8a70-b9bce0e40f17', 0, null, '[""]'::jsonb),
  ('5ef6c217-6197-4aa6-8fa7-8202cf150b36', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', 0, null, '[""]'::jsonb),
  ('3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', 0, '{"en":"Cocktail & Nature","fr":"Cocktail & Nature","ar":"كوكتيل وطبيعي"}'::jsonb, '[""]'::jsonb),
  ('10ca4f53-f201-44bf-8426-b1c47f730a6d', '6855d946-836c-471d-8e98-92940a4780df', 0, null, '[""]'::jsonb),
  ('87981cf3-c19a-4d45-8971-52967e7c344f', '4bc86cac-b3c0-4000-88b0-01040477fabf', 0, null, '[""]'::jsonb),
  ('9be15924-87e2-4303-85b3-0116170f3479', '124a7672-ed11-4c7e-824a-60728bbf9ad6', 0, '{"en":"Boissons Froides","fr":"Boissons Froides","ar":"مشروبات باردة"}'::jsonb, '[""]'::jsonb)
on conflict (id) do nothing;

insert into public.menu_items (id, category_id, group_id, "position", name, ingredients, prices, is_available, is_visible) values
  ('ef5d38cc-b56d-40a7-8c73-9f25d4d929ea', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 0, '{"en":"Margherita","fr":"Margherita","ar":"مارغريتا"}'::jsonb, '["pizza_sauce","cheese","olives"]'::jsonb, '[350,700,1100,1450]'::jsonb, true, true),
  ('6a39b1b2-0e3a-4049-8aec-4fe3ba33a9fb', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 1, '{"en":"Campione (Minced Meat)","fr":"Campione (Viande hachée)","ar":"كامبيوني (لحم مفروم)"}'::jsonb, '["pizza_sauce","cheese","minced_meat","olives"]'::jsonb, '[550,1000,1300,1950]'::jsonb, true, true),
  ('e3499ba7-a47f-4beb-8710-1f9fde33115c', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 2, '{"en":"Chicken","fr":"Poulet","ar":"دجاج"}'::jsonb, '["pizza_sauce","cheese","chicken","olives"]'::jsonb, '[500,900,1300,1850]'::jsonb, true, true),
  ('dfed2265-3128-4eae-8ef3-7212fa57a091', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 3, '{"en":"Orientale (Sausages)","fr":"Orientale (Saucisses)","ar":"أوريونتال (نقانق)"}'::jsonb, '["pizza_sauce","merguez","cheese","bell_peppers","olives"]'::jsonb, '[550,1000,1400,1950]'::jsonb, true, true),
  ('2d4ac78d-04eb-4ad2-8848-a104cdf4906e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 4, '{"en":"Vegetarian","fr":"Végétarienne","ar":"نباتية"}'::jsonb, '["pizza_sauce","cheese","bell_peppers","mushrooms","tomatoes","onion","olives"]'::jsonb, '[550,1000,1350,1900]'::jsonb, true, true),
  ('1b40c840-32a5-410c-80bb-17cd0b6574f3', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 5, '{"en":"Tuna","fr":"Thon","ar":"تونة"}'::jsonb, '["pizza_sauce","cheese","tuna","olives"]'::jsonb, '[550,1000,1400,2000]'::jsonb, true, true),
  ('b0c41164-d588-4cce-8666-750229b2ad3e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 6, '{"en":"Poulet Maison","fr":"Poulet Maison","ar":"دجاج ميزون"}'::jsonb, '["pizza_sauce","cheese","chicken","onion","chili","olives"]'::jsonb, '[550,950,1500,2050]'::jsonb, true, true),
  ('5fe31824-6d7a-4010-86f5-73a810e8047e', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 7, '{"en":"Shrimps","fr":"Crevettes","ar":"قمرون"}'::jsonb, '["pizza_sauce","cheese","shrimp","olives"]'::jsonb, '[750,1200,1700,2300]'::jsonb, true, true),
  ('85be0164-110d-4de4-8e38-47e985882dfd', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 8, '{"en":"Smoked Turkey","fr":"Dinde fumée","ar":"ديك رومي مدخن"}'::jsonb, '["pizza_sauce","cheese","smoked_turkey","olives"]'::jsonb, '[650,1200,1700,2300]'::jsonb, true, true),
  ('a7b4bd71-079c-4d0b-8b6c-096b4bb550c6', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 9, '{"en":"Seafood","fr":"Fruits de mer","ar":"فواكه البحر"}'::jsonb, '["pizza_sauce","seafood","cheese","olives"]'::jsonb, '[750,1200,1700,2300]'::jsonb, true, true),
  ('bf74d680-f68e-4571-8180-7c931ce19033', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 10, '{"en":"Salmon","fr":"Saumon","ar":"سلمون"}'::jsonb, '["pizza_sauce","cheese","salmon","olives"]'::jsonb, '[800,1450,2000,2600]'::jsonb, true, true),
  ('16c32ee5-f697-4ee4-8145-23820d93619d', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 11, '{"en":"Three 03 Cheeses","fr":"Trois 03 fromages","ar":"ثلاثة أجبان"}'::jsonb, '["pizza_sauce","cheese","blue_cheese","camembert","olives"]'::jsonb, '[600,1100,1500,2100]'::jsonb, true, true),
  ('ca5116ed-a6e9-4296-8427-a5008b3461aa', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '847dc3ac-0fca-4089-8dd7-1f798a1c017d', 12, '{"en":"Aux Anchois","fr":"Aux anchois","ar":"بالأنشوجة"}'::jsonb, '["pizza_sauce","cheese","anchovies","olives"]'::jsonb, '[750,1150,1600,2300]'::jsonb, true, true),
  ('0fa292d4-bc61-4154-8570-cbcbff3f17da', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 0, '{"en":"La Boisée Chicken","fr":"La Boisée Poulet","ar":"لا بويزي دجاج"}'::jsonb, '["fresh_cream","cheese","chicken","bell_peppers","gruyere"]'::jsonb, '[600,1050,1450,2050]'::jsonb, true, true),
  ('7da28fdc-18f9-4f8e-8142-6ae4738c3b4a', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 1, '{"en":"La Boisée Smoked Turkey","fr":"La Boisée Dinde fumée","ar":"لا بويزي ديك رومي مدخن"}'::jsonb, '["fresh_cream","cheese","smoked_turkey","bell_peppers","gruyere"]'::jsonb, '[750,1200,1700,2300]'::jsonb, true, true),
  ('80870df1-8e3a-4f1a-8350-1ea85d9fcdef', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 2, '{"en":"La Boisée Merguez","fr":"La Boisée Merguez","ar":"لا بويزي مرقاز"}'::jsonb, '["fresh_cream","cheese","merguez","bell_peppers","gruyere"]'::jsonb, '[600,1050,1450,2050]'::jsonb, true, true),
  ('4c1521e5-464f-4f5d-8d4d-7c830906f94c', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 3, '{"en":"La Boisée Minced Meat","fr":"La Boisée Viande hachée","ar":"لا بويزي لحم مفروم"}'::jsonb, '["fresh_cream","cheese","minced_meat","bell_peppers","gruyere"]'::jsonb, '[600,1050,1450,2050]'::jsonb, true, true),
  ('a40ecf1c-b053-492c-840f-ecdb88a039e6', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 4, '{"en":"La Boisée 4 Cheeses","fr":"La Boisée 4 fromages","ar":"لا بويزي 4 أجبان"}'::jsonb, '["fresh_cream","cheese","camembert","blue_cheese","mozzarella"]'::jsonb, '[650,1200,1600,2200]'::jsonb, true, true),
  ('c226fa42-5d25-4ccd-8122-6371a98a658b', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 5, '{"en":"La Boisée Maison","fr":"La Boisée Maison","ar":"لا بويزي ميزون"}'::jsonb, '["fresh_cream","cheese","chicken","onion","chili","gruyere"]'::jsonb, '[600,1050,1550,2100]'::jsonb, true, true),
  ('d58e52f8-2441-4f29-8a77-ef3fa7c13500', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 6, '{"en":"La Boisée Shrimp","fr":"La Boisée Crevette","ar":"لا بويزي قمرون"}'::jsonb, '["fresh_cream","cheese","shrimp","bell_peppers","gruyere"]'::jsonb, '[750,1250,1800,2400]'::jsonb, true, true),
  ('e6df4a72-17df-4a28-8441-fe1553b20d52', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 7, '{"en":"La Boisée Smoked Salmon","fr":"La Boisée Saumon fumé","ar":"لا بويزي سلمون مدخن"}'::jsonb, '["fresh_cream","cheese","smoked_salmon","bell_peppers","gruyere"]'::jsonb, '[850,1500,2100,2700]'::jsonb, true, true),
  ('bec6bd82-fb04-4d74-8f58-048787bda08f', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '81aada01-9bbf-4861-8827-fcfdf0fe52de', 8, '{"en":"La Boisée Seafood","fr":"La Boisée Fruits de mer","ar":"لا بويزي فواكه البحر"}'::jsonb, '["fresh_cream","cheese","seafood","bell_peppers","gruyere"]'::jsonb, '[750,1250,1800,2400]'::jsonb, true, true),
  ('41fbda0d-4c9f-44f3-8d89-2aa005fcbfed', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '3ad922b7-2008-4267-8ade-94f96f1dc172', 0, '{"en":"1/4 Pizza 4 Saisons","fr":"1/4 Pizza 4 Saisons","ar":"1/4 بيتزا 4 فصول"}'::jsonb, '["tuna","veg_pizza","boisee_poulet","minced_meat"]'::jsonb, '[1150,1500,2100]'::jsonb, true, true),
  ('b2b3e47c-8986-4a7b-87bf-220928ac0a5c', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '3ad922b7-2008-4267-8ade-94f96f1dc172', 1, '{"en":"1/4 Pizza Royale","fr":"1/4 Pizza Royale","ar":"1/4 بيتزا رويال"}'::jsonb, '["shrimp","smoked_turkey","salmon","three_cheese"]'::jsonb, '[1400,2000,2800]'::jsonb, true, true),
  ('bb7b8fc8-b3db-468e-8909-11f9bf8ebe81', '5f432551-f322-4e3d-859b-0b3f8ee2c096', '9aa97a63-0201-4f13-89a1-b1e0e1752568', 0, '{"en":"1/8 Pizza 8 Saveurs","fr":"1/8 Pizza 8 Saveurs","ar":"1/8 بيتزا 8 نكهات"}'::jsonb, '["boisee_poulet","seafood","four_cheese","boisee_dinde","tuna","salmon","minced_meat","anchovies"]'::jsonb, '[2400,3000]'::jsonb, true, true),
  ('3229f3aa-38cb-4bc0-8d42-236097900c78', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 0, '{"en":"Chicken Tacos","fr":"Tacos Poulet","ar":"تاكوس دجاج"}'::jsonb, '["chicken_hash","fries","grated_cheese","gruyere"]'::jsonb, '[450]'::jsonb, true, true),
  ('9fdcffb4-3d2a-4048-82bd-fa9c967dce2e', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 1, '{"en":"Minced Meat Tacos","fr":"Tacos Viande hachée","ar":"تاكوس لحم مفروم"}'::jsonb, '["minced_meat","fries","grated_cheese","gruyere"]'::jsonb, '[500]'::jsonb, true, true),
  ('dc543608-535a-4adc-881b-b40383390ee8', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 2, '{"en":"Mix Tacos","fr":"Tacos Panaché","ar":"تاكوس مشكل"}'::jsonb, '["chicken","meat","fries","grated_cheese","gruyere"]'::jsonb, '[500]'::jsonb, true, true),
  ('321216de-f986-4b86-8f3e-5125ce60946c', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 3, '{"en":"Liver Tacos","fr":"Tacos Foie","ar":"تاكوس كبد"}'::jsonb, '["offal","fries","grated_cheese","gruyere"]'::jsonb, '[600]'::jsonb, true, true),
  ('7f25f577-13bd-4a4f-8a8c-9ea19431470e', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 4, '{"en":"3-Cheese Minced Meat Tacos","fr":"Tacos Viande hachée 3 fromages","ar":"تاكوس لحم مفروم 3 أجبان"}'::jsonb, '["minced_meat","fries","grated_cheese","camembert","gruyere"]'::jsonb, '[550]'::jsonb, true, true),
  ('918c78f0-b388-4e03-8da7-a981573b73e7', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 5, '{"en":"3-Cheese Chicken Tacos","fr":"Tacos Poulet 3 fromages","ar":"تاكوس دجاج 3 أجبان"}'::jsonb, '["chicken","fries","grated_cheese","camembert","gruyere"]'::jsonb, '[550]'::jsonb, true, true),
  ('e6e3c49b-322f-4a43-8c95-72be5aa107a0', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 6, '{"en":"3-Cheese Mix Tacos","fr":"Tacos 3 fromages panaché","ar":"تاكوس 3 أجبان مشكل"}'::jsonb, '["chicken","minced_meat","fries","grated_cheese","camembert","gruyere"]'::jsonb, '[550]'::jsonb, true, true),
  ('2747f280-de61-43cc-8591-d5a61f159f66', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 7, '{"en":"Special Chicken Tacos","fr":"Tacos Spécial Poulet","ar":"تاكوس خاص بالدجاج"}'::jsonb, '["chicken","fries","eggs","double_cheese","gruyere","veggies"]'::jsonb, '[500]'::jsonb, true, true),
  ('bd25d8f5-308b-45dd-8bf3-a9471fe98571', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 8, '{"en":"Special Meat Tacos","fr":"Tacos Spécial Viande","ar":"تاكوس خاص باللحم"}'::jsonb, '["meat","fries","double_cheese","gruyere","veggies"]'::jsonb, '[500]'::jsonb, true, true),
  ('0f615394-0446-4061-8b22-60905f8dcdf9', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 9, '{"en":"Special Mix Tacos","fr":"Tacos Spécial Panaché","ar":"تاكوس خاص مشكل"}'::jsonb, '["chicken","meat","fries","eggs","double_cheese","gruyere","veggies"]'::jsonb, '[500]'::jsonb, true, true),
  ('c39dc48f-2f5d-43cb-8538-42caba202fd0', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 10, '{"en":"Special Merguez Tacos","fr":"Tacos Spécial Merguez","ar":"تاكوس خاص بالمرقاز"}'::jsonb, '["merguez","fries","grated_cheese","gruyere"]'::jsonb, '[550]'::jsonb, true, true),
  ('7e06c3c4-db81-4880-8b28-d26fe8057b34', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 11, '{"en":"Smoked Turkey Tacos","fr":"Tacos Dinde fumée","ar":"تاكوس ديك رومي مدخن"}'::jsonb, '["smoked_turkey","fries","double_cheese","gruyere"]'::jsonb, '[600]'::jsonb, true, true),
  ('8dc02d89-72f0-4132-87b1-fdee116fca6b', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 12, '{"en":"Royal Tacos","fr":"Tacos Royal","ar":"تاكوس رويال"}'::jsonb, '["shrimp","seafood","double_cheese","gruyere"]'::jsonb, '[700]'::jsonb, true, true),
  ('f7cc0abb-f284-463f-803b-7a9452271820', 'e3bdc959-14fe-4a0d-8f8b-37d53a762ddd', '8410592e-5cd2-4f55-897c-0c427bbb1843', 13, '{"en":"Maxi Tacos","fr":"Tacos Maxi","ar":"تاكوس ماكسي"}'::jsonb, '["all_ing"]'::jsonb, '[850]'::jsonb, true, true),
  ('e1ad68bd-f75e-4706-872b-76e24c6c2244', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 0, '{"en":"Merguez Soufflé","fr":"Soufflé Merguez","ar":"سوفليه مرقاز"}'::jsonb, '["pizza_sauce","cheese","melted_cheese","merguez"]'::jsonb, '[600]'::jsonb, true, true),
  ('76ad1928-22f6-463f-8b25-0f5484747808', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 1, '{"en":"Minced Meat Soufflé","fr":"Soufflé Viande hachée","ar":"سوفليه لحم مفروم"}'::jsonb, '["pizza_sauce","cheese","melted_cheese","minced_meat"]'::jsonb, '[550]'::jsonb, true, true),
  ('522581c9-b163-4ea4-830c-dd3b613b7184', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 2, '{"en":"Tuna Soufflé","fr":"Soufflé au thon","ar":"سوفليه بالتونة"}'::jsonb, '["pizza_sauce","cheese","melted_cheese","tuna"]'::jsonb, '[500]'::jsonb, true, true),
  ('b59c046e-1289-455d-84a7-ac99fd9c510a', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 3, '{"en":"Special Chicken Soufflé","fr":"Soufflé Spécial Poulet","ar":"سوفليه خاص بالدجاج"}'::jsonb, '["fresh_cream","cheese","berbere_cheese","chicken","gruyere"]'::jsonb, '[550]'::jsonb, true, true),
  ('c75077a8-948a-4d54-8ed2-8a75084cc86e', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 4, '{"en":"Special Minced Meat Soufflé","fr":"Soufflé Spécial Viande hachée","ar":"سوفليه خاص باللحم المفروم"}'::jsonb, '["fresh_cream","melted_cheese","minced_meat","gruyere"]'::jsonb, '[600]'::jsonb, true, true),
  ('38f592a5-3ec4-4569-8c93-e1901fb660df', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 5, '{"en":"Special Liver Soufflé","fr":"Soufflé Spécial Foie","ar":"سوفليه خاص بالكبد"}'::jsonb, '["fresh_cream","cheese","melted_cheese","liver","gruyere"]'::jsonb, '[700]'::jsonb, true, true),
  ('cd6cb326-6eea-41ec-8e63-daeb32567aad', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 6, '{"en":"3-Cheese Mix Soufflé","fr":"Soufflé 3 fromages panaché","ar":"سوفليه 3 أجبان مشكل"}'::jsonb, '["fresh_cream","cheese","melted_cheese","chicken","minced_meat","camembert","gruyere"]'::jsonb, '[650]'::jsonb, true, true),
  ('c138c462-6c9e-45a5-8eee-151e35963d7c', '45d29677-11ea-442f-8cf8-61fd9fcd1d14', '0e1fad20-f004-4153-897b-2cf20d232940', 7, '{"en":"Merguez Cream Soufflé","fr":"Soufflé Merguez crème","ar":"سوفليه مرقاز بالكريمة"}'::jsonb, '["fresh_cream","cheese","melted_cheese","merguez"]'::jsonb, '[650]'::jsonb, true, true),
  ('dec285fc-f962-4e68-8a26-0dd270da80cf', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 0, '{"en":"Chees Poulet","fr":"Chees Poulet","ar":"تشيز دجاج"}'::jsonb, '["chicken_patty","lettuce","tomatoes","caramelized_onion","slice","burger_sauce"]'::jsonb, '[400]'::jsonb, true, true),
  ('46210955-8253-4a38-8f76-9919fbb55a64', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 1, '{"en":"Cheese Boeuf","fr":"Cheese Bœuf","ar":"تشيز بقر"}'::jsonb, '["beef_patty","lettuce","tomatoes","slice","burger_sauce"]'::jsonb, '[400]'::jsonb, true, true),
  ('53882719-2cd8-48ff-8130-92f566314be1', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 2, '{"en":"Mixte Burger","fr":"Mixte Burger","ar":"ميكست برغر"}'::jsonb, '["minced_meat","chicken","lettuce","tomatoes","spread_cheese","eggs","caramelized_onion","burger_sauce"]'::jsonb, '[550]'::jsonb, true, true),
  ('613fbd7a-392f-4698-8a63-c2911e41e02b', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 3, '{"en":"Extra Mixte Burger","fr":"Extra Mixte Burger","ar":"إكسترا ميكست برغر"}'::jsonb, '["minced_meat","chicken","lettuce","caramelized_onion","slice","spread_cheese","eggs","burger_sauce"]'::jsonb, '[600]'::jsonb, true, true),
  ('aab9b091-0065-4378-8894-48718979f6dd', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 4, '{"en":"Mega Burger","fr":"Mega Burger","ar":"ميغا برغر"}'::jsonb, '["minced_meat","chicken","lettuce","caramelized_onion","slice","spread_cheese","eggs","burger_sauce"]'::jsonb, '[600]'::jsonb, true, true),
  ('49dae816-71d7-4e1b-84dd-1a4fba3398bf', '867c23c5-a35e-4698-8215-5a5863e745d4', 'cd0fe84b-e43b-4b2d-840d-7ade17079fc5', 5, '{"en":"Black Burger (black bun)","fr":"Black Burger (pain noir)","ar":"بلاك برغر (خبز أسود)"}'::jsonb, '["beef_patty_100","lettuce","tomatoes","spread_cheese","cheddar_sauce","smoked_turkey","gouda","caramelized_onion","cheese_sauce"]'::jsonb, '[750]'::jsonb, true, true),
  ('42a1f742-9fe9-4646-844e-92e20bad6e68', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 0, '{"en":"Chicken Gratin","fr":"Gratin Poulet","ar":"غراتان دجاج"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('8aab323f-d4c9-4b6a-8dc6-cad598decd36', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 1, '{"en":"Minced Meat Gratin","fr":"Gratin Viande hachée","ar":"غراتان لحم مفروم"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('a9278d84-c665-4355-8d90-3b0488227014', 'b788797b-9f03-4d6c-8f78-5d8b9028a9fb', '4c3a00c4-f886-4571-8d19-900d359538e9', 2, '{"en":"Mix Gratin","fr":"Gratin Mixte","ar":"غراتان مشكل"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('42d5333f-2528-4e46-8388-d8273a9738e2', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 0, '{"en":"Spicy Cheddar Fries","fr":"Frite Épicée Cheddar","ar":"بطاطا مقلية حارة بالشيدر"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('d504774f-9bca-4fe7-885f-942881f042c1', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 1, '{"en":"Cheddar Fries","fr":"Frite Cheddar","ar":"بطاطا مقلية بالشيدر"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('bf4448e7-49ee-4631-8863-00c0d493c4ec', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 2, '{"en":"Plain Fries","fr":"Frite Simple","ar":"بطاطا مقلية عادية"}'::jsonb, '[]'::jsonb, '[150]'::jsonb, true, true),
  ('0714fa1c-e97c-4bf1-8614-d09dbadd55cd', '77d4295d-def5-460e-80af-313865e78f3f', 'fbf86e1a-3028-4b2c-8682-4db21586ba37', 3, '{"en":"Spicy Fries","fr":"Frite Épicée","ar":"بطاطا مقلية حارة"}'::jsonb, '[]'::jsonb, '[200]'::jsonb, true, true),
  ('898dda62-5663-4a81-825a-12e2002533ee', '5058513f-9da7-4035-8a49-69ec706faa89', '123d7e23-c89d-4a91-85af-3253ef4d4d3e', 0, '{"en":"Kids Menu","fr":"Menu Enfant","ar":"وجبة الأطفال"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('df9b0218-e9f4-42ab-8743-fb33f108b4f3', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 0, '{"en":"Chocolate Crêpe","fr":"Crêpe Chocolat","ar":"كريب بالشوكولاطة"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('fc8d52f0-3fa2-4e57-8d7d-d629dd0d65e2', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 1, '{"en":"Banana Crêpe","fr":"Crêpe Banane","ar":"كريب بالموز"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('dee2f49c-330d-4fb8-8e3d-4bed9bc6db37', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 2, '{"en":"2-Fruit Crêpe","fr":"Crêpe 2 fruits","ar":"كريب بفاكهتين"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('ab63e150-56c4-44b3-846f-7a3149685f48', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 3, '{"en":"3-Fruit Crêpe","fr":"Crêpe 3 fruits","ar":"كريب بثلاث فواكه"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('ea4f2354-1922-4ebf-833d-8c469aa6fe40', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 4, '{"en":"Mega Crêpe","fr":"Crêpe Mega","ar":"كريب ميغا"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('77a6598f-d8aa-4ece-8742-20061950abbe', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 5, '{"en":"Dubai Crêpe","fr":"Crêpe Dubaï","ar":"كريب دبي"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('185a8d45-c281-45d8-82bc-7e01e50f38df', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '4729c3b4-f247-44ad-854e-7d48a591886e', 6, '{"en":"Crunchy Crêpe","fr":"Crêpe Croustillante","ar":"كريب مقرمش"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('cb509007-b96c-4011-8bc8-b0c9de7895e9', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '5c228f09-e38e-4703-8b46-17bac97ce511', 0, '{"en":"Chocolate Waffle (Nutella-Mordjane)","fr":"Gaufre chocolat (Nutella-Mordjane)","ar":"وافل بالشوكولاطة (نوتيلا-موردجان)"}'::jsonb, '["nutella_mordjane"]'::jsonb, '[400]'::jsonb, true, true),
  ('60b0b15a-aed2-4822-8ffa-0e8c72cbb4e0', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '5c228f09-e38e-4703-8b46-17bac97ce511', 1, '{"en":"Banana Waffle","fr":"Gaufre Banane","ar":"وافل بالموز"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('93844b72-2820-486d-8378-a78d30887cbd', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '5c228f09-e38e-4703-8b46-17bac97ce511', 2, '{"en":"2-Fruit Waffle","fr":"Gaufre 02 fruits","ar":"وافل بفاكهتين"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('8e3b1077-0a2c-43a7-8c67-5ec0c7cf15d6', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '5c228f09-e38e-4703-8b46-17bac97ce511', 3, '{"en":"3-Fruit Waffle","fr":"Gaufre 03 fruits","ar":"وافل بثلاث فواكه"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('f40abb45-f8ad-4333-897c-ec763be5873b', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', '5c228f09-e38e-4703-8b46-17bac97ce511', 4, '{"en":"Mega Waffle","fr":"Gaufre Mega","ar":"وافل ميغا"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('c183743a-b4a9-489c-8540-c9c15d4b49d1', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 0, '{"en":"Chocolate Pancake","fr":"Pancake Chocolat","ar":"بان كيك بالشوكولاطة"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('e42cd161-c41e-4f01-80ea-4b2683bbcfe5', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 1, '{"en":"Banana Pancake","fr":"Pancake Banane","ar":"بان كيك بالموز"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('66b09a50-6464-4617-8a69-e7c845bf06b2', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 2, '{"en":"2-Fruit Pancake","fr":"Pancake 02 fruits","ar":"بان كيك بفاكهتين"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('129612f9-72a9-4323-8b0d-7943c988e3e5', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 3, '{"en":"3-Fruit Pancake","fr":"Pancake 03 fruits","ar":"بان كيك بثلاث فواكه"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('b583b0f7-0e39-476e-83da-d7d222575bc2', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 4, '{"en":"Mega Pancake","fr":"Pancake Mega","ar":"بان كيك ميغا"}'::jsonb, '[]'::jsonb, '[900]'::jsonb, true, true),
  ('3e372d2c-e89a-42fd-82f7-1c6386442c7f', 'eb157e10-cf8b-42d1-8abd-18bf5107d15a', 'ad0c912c-0968-4f86-89ea-b5716b81f7ce', 5, '{"en":"Dubai Pancake","fr":"Pancake Dubaï","ar":"بان كيك دبي"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('e4776287-b02e-4b52-8da2-8e6a73d44b34', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 0, '{"en":"Chocolate Cheesecake (Nutella-Mordjane)","fr":"Cheesecake chocolat (Nutella-Mordjane)","ar":"تشيز كيك بالشوكولاطة (نوتيلا-موردجان)"}'::jsonb, '["nutella_mordjane"]'::jsonb, '[400]'::jsonb, true, true),
  ('e05a0eb6-ede2-4c47-8450-2248471e0b04', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 1, '{"en":"Lotus Cheesecake","fr":"Cheesecake Lotus","ar":"تشيز كيك لوتس"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('a6874f94-da0e-4a9d-8bbb-be1a8055f66d', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 2, '{"en":"Pistachio Cheesecake","fr":"Cheesecake Pistache","ar":"تشيز كيك بالفستق"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('b8066158-b4a3-4681-8055-0837071304e9', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 3, '{"en":"Fruit Cheesecake (strawberry-lemon-raspberry-cherry)","fr":"Cheesecake fruits (fraise-citron-framboise-cerise)","ar":"تشيز كيك بالفواكه (فراولة-ليمون-توت-كرز)"}'::jsonb, '["fruits_mix"]'::jsonb, '[400]'::jsonb, true, true),
  ('ab693e71-75e6-4621-89df-66aa044d1d46', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 4, '{"en":"OREO Cheesecake","fr":"Cheesecake OREO","ar":"تشيز كيك أوريو"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('c2d954db-211f-4162-8775-e9df37a88ae6', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 5, '{"en":"Bueno Cheesecake","fr":"Cheesecake Bueno","ar":"تشيز كيك بوينو"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('6c8d153d-3f83-4a7a-87b5-911501fc7f51', '014f66ea-ea49-4e05-8e0d-7ceab40cb287', '0d034a8f-056d-47d1-8d8b-6dae2eb71c0c', 6, '{"en":"San Sebastian Cheesecake","fr":"Cheesecake San Sebastian","ar":"تشيز كيك سان سيباستيان"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('abe22346-7571-4353-8cbd-bfd6616f9c34', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 0, '{"en":"Classic Tiramisu","fr":"Tiramisu classique","ar":"تيراميسو كلاسيك"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('17735c8f-b08e-4dd3-82a8-982a5cc8f051', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 1, '{"en":"Banana Tiramisu","fr":"Tiramisu Banane","ar":"تيراميسو بالموز"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('cd00f6c6-deff-4ee4-84bf-f97afc660e5d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 2, '{"en":"Chocolate Tiramisu (Nutella-Mordjane)","fr":"Tiramisu chocolat (Nutella-Mordjane)","ar":"تيراميسو بالشوكولاطة (نوتيلا-موردجان)"}'::jsonb, '["nutella_mordjane"]'::jsonb, '[400]'::jsonb, true, true),
  ('beaf1daf-c5f9-4d37-8b31-dae0dc9e1ba2', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 3, '{"en":"Lotus Tiramisu","fr":"Tiramisu Lotus","ar":"تيراميسو لوتس"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('44acdc28-4ab1-4851-85ae-21a008eb373d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '71324034-421e-4430-8894-dc33e14c044d', 4, '{"en":"Pistachio Tiramisu","fr":"Tiramisu Pistache","ar":"تيراميسو بالفستق"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('1b8299ad-784d-48ef-875f-9eb889373b31', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 0, '{"en":"Chocolate Mousse","fr":"Mousse Chocolat","ar":"موس بالشوكولاطة"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('26d80eb6-bfe7-4a62-85a1-8049f6aec06d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 1, '{"en":"Lemon Mousse","fr":"Mousse Citron","ar":"موس بالليمون"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('f17465ad-8f9b-42f9-845d-878ccd563f09', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 2, '{"en":"OREO Mousse","fr":"Mousse OREO","ar":"موس أوريو"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('3a122d0a-3104-4705-8f49-40c62f5b44ee', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 3, '{"en":"Strawberry Mousse","fr":"Mousse Fraise","ar":"موس بالفراولة"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('fb74677a-6ddf-47dd-8c70-14a7eb0fcb88', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 4, '{"en":"Pistachio Mousse","fr":"Mousse Pistache","ar":"موس بالفستق"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('a9ca41fa-db6f-4460-81ff-0a4ce2ff367d', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', 'f784b27e-b19b-407a-83d1-ba9d3fee1c83', 5, '{"en":"Lotus Mousse","fr":"Mousse Lotus","ar":"موس لوتس"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('c14f4331-a704-4786-8ae1-b504d963c359', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '6f2217d2-8726-4956-8c4a-5f4b3259ee63', 0, '{"en":"Crème Brûlée","fr":"Crème Brûlée","ar":"كريم بروليه"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('b0d305ee-aac4-422c-8f49-8d052e5d591c', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '6f2217d2-8726-4956-8c4a-5f4b3259ee63', 1, '{"en":"Chocolate Fondant","fr":"Fondant au chocolat","ar":"فوندان بالشوكولاطة"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('da766f86-065b-4f57-83a9-337fd41bd23c', 'c9adf017-cea1-4c9d-8a60-f31c03e43d66', '6f2217d2-8726-4956-8c4a-5f4b3259ee63', 2, '{"en":"Brownies","fr":"Brownies","ar":"براونيز"}'::jsonb, '[]'::jsonb, '[300]'::jsonb, true, true),
  ('772bf62d-902d-4aaa-85c1-c45e70aba2a7', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', '8130aae0-56c7-40ea-80e1-f1f573b79b28', 0, '{"en":"Fruit Salad","fr":"Salade de fruits","ar":"سلطة فواكه"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('57ba8b2d-7305-4204-8d5e-b51316f20ec4', 'af2fe77f-f9a7-4883-86f3-9ac2df999dee', '8130aae0-56c7-40ea-80e1-f1f573b79b28', 1, '{"en":"Homemade Fruit Salad","fr":"Salade de fruits maison","ar":"سلطة فواكه منزلية"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('4b8607a7-6f2e-418d-8233-abdff56d1afe', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 0, '{"en":"Lemon Mojito","fr":"Mojito Citron","ar":"موهيتو بالليمون"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('0f18f3be-b7c1-4508-8a2d-3bfef7c66bbf', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 1, '{"en":"Virgin Mojito","fr":"Mojito Virgin","ar":"موهيتو فيرجن"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('3e0bcaee-8987-408e-89f4-582fe79c18b0', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 2, '{"en":"Blue Mojito","fr":"Mojito Blue","ar":"موهيتو بلو"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('1e05ca2e-4506-45dd-8147-9ffa0ac6114f', '5c867382-eb6f-45b3-8a15-25ec04dba282', 'd931ecfd-b562-4ae1-8818-2b932e413c9a', 3, '{"en":"Apple Mojito","fr":"Mojito Pomme","ar":"موهيتو بالتفاح"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('c3ddf624-c53d-40a8-8a99-ca381dbc0f15', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 0, '{"en":"Chocolate Milkshake (Nutella-Mordjane)","fr":"Milkshake chocolat (Nutella-Mordjane)","ar":"ميلك شيك بالشوكولاطة (نوتيلا-موردجان)"}'::jsonb, '["nutella_mordjane"]'::jsonb, '[350]'::jsonb, true, true),
  ('e53023e3-03c9-4ec6-8034-0f735a50d79e', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 1, '{"en":"Banana Milkshake","fr":"Milkshake Banane","ar":"ميلك شيك بالموز"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('4cbe9673-ef17-4c67-8eea-62f568fedf81', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 2, '{"en":"Pistachio Milkshake","fr":"Milkshake Pistache","ar":"ميلك شيك بالفستق"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('ad1a7cfe-9189-4067-8038-845fd68b40c1', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 3, '{"en":"OREO Milkshake","fr":"Milkshake OREO","ar":"ميلك شيك أوريو"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('5c79577a-a212-445e-8873-30ff4e416bb3', '78397b26-856f-4142-8a70-b9bce0e40f17', '9763fa46-b038-4957-8fae-3ef57d1f9a09', 4, '{"en":"Lotus Milkshake","fr":"Milkshake Lotus","ar":"ميلك شيك لوتس"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('b941650c-a57f-4c20-8bad-a52096b3bde9', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 0, '{"en":"Bleu Lagoon","fr":"Bleu Lagoon","ar":"بلو لاغون"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('e6fd876a-9b2f-4492-8ce2-d77f9da2d2f7', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 1, '{"en":"Bleu Océan","fr":"Bleu Océan","ar":"بلو أوقيان"}'::jsonb, '[]'::jsonb, '[500]'::jsonb, true, true),
  ('15e53c4f-fae6-43f5-8084-c18bbeba2ce6', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 2, '{"en":"Mongo Colada","fr":"Mongo Colada","ar":"مونغو كولادا"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('47ac2620-3862-4b09-8a39-8bb405de391d', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 3, '{"en":"Tropical Rouge","fr":"Tropical Rouge","ar":"تروبيكال روج"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('7e90e829-bedb-496f-8c66-eb87e5e9d967', 'b73c2388-c7c5-4acf-80c5-d23c9b561d74', '5ef6c217-6197-4aa6-8fa7-8202cf150b36', 4, '{"en":"Sweet Peach","fr":"Sweet Peach","ar":"سويت بيتش"}'::jsonb, '[]'::jsonb, '[600]'::jsonb, true, true),
  ('9ae71efc-105e-46d3-8efc-c19a665e97f8', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 0, '{"en":"Cocktail Juice","fr":"Jus Cocktail","ar":"عصير كوكتيل"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('aff9a8c1-055f-45f8-860b-88bece044feb', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 1, '{"en":"Banana Juice","fr":"Jus Banane","ar":"عصير موز"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('1084acb6-4071-457c-8315-b56def5ec319', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 2, '{"en":"Orange Juice","fr":"Jus d''orange","ar":"عصير برتقال"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('f97a5ba3-85da-4ec4-83bd-ccfcf5aa8e78', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 3, '{"en":"Lemon Juice","fr":"Jus de citron","ar":"عصير ليمون"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('7b2411c9-e10a-46c6-8b88-5fc6900ea132', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 4, '{"en":"Strawberry Juice","fr":"Jus de fraise","ar":"عصير فراولة"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('b0d5a581-07a0-4dfe-8196-c948862d0db1', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 5, '{"en":"Apple Juice","fr":"Jus de pomme","ar":"عصير تفاح"}'::jsonb, '[]'::jsonb, '[350]'::jsonb, true, true),
  ('6de678fb-8d16-4f67-8ecd-904c858eb894', 'cc51d9b7-42e4-46cf-83d9-dce133847d19', '3f10118c-9c81-4c3e-817d-d6f45c1cb6fe', 6, '{"en":"Pineapple Juice","fr":"Jus d''ananas","ar":"عصير أناناس"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('b22502e0-9ce9-4a47-86d9-a7982b3dfae5', '6855d946-836c-471d-8e98-92940a4780df', '10ca4f53-f201-44bf-8426-b1c47f730a6d', 0, '{"en":"Chocolate Bubble Waffle","fr":"Bubble Chocolat","ar":"بابل وافل بالشوكولاطة"}'::jsonb, '[]'::jsonb, '[400]'::jsonb, true, true),
  ('60c18a7b-5048-404e-82c6-f45e69049017', '6855d946-836c-471d-8e98-92940a4780df', '10ca4f53-f201-44bf-8426-b1c47f730a6d', 1, '{"en":"Banana Bubble Waffle","fr":"Bubble Banane","ar":"بابل وافل بالموز"}'::jsonb, '[]'::jsonb, '[450]'::jsonb, true, true),
  ('4009a02b-688a-4d58-86c1-916f672c0f28', '6855d946-836c-471d-8e98-92940a4780df', '10ca4f53-f201-44bf-8426-b1c47f730a6d', 2, '{"en":"Fruit Bubble Waffle","fr":"Bubble Fruits","ar":"بابل وافل بالفواكه"}'::jsonb, '[]'::jsonb, '[550]'::jsonb, true, true),
  ('31d505a4-b0df-437b-8d29-11ef5e5f31c1', '6855d946-836c-471d-8e98-92940a4780df', '10ca4f53-f201-44bf-8426-b1c47f730a6d', 3, '{"en":"House Bubble Waffle","fr":"Bubble Maison","ar":"بابل وافل ميزون"}'::jsonb, '[]'::jsonb, '[750]'::jsonb, true, true),
  ('f86789f7-d479-48ff-8c04-b62878f2b68e', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 0, '{"en":"Herbal Tea","fr":"Thé infusion","ar":"شاي أعشاب"}'::jsonb, '[]'::jsonb, '[150]'::jsonb, true, true),
  ('d8fdb2f8-805e-4e4a-87b1-e280abce6d6c', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 1, '{"en":"Café au lait","fr":"Café au lait","ar":"قهوة بالحليب"}'::jsonb, '[]'::jsonb, '[100]'::jsonb, true, true),
  ('eaf904f8-0646-4739-8260-d1615aac25e9', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 2, '{"en":"Espresso","fr":"Café expresso","ar":"قهوة إسبريسو"}'::jsonb, '[]'::jsonb, '[150]'::jsonb, true, true),
  ('d047f41c-211e-4375-8a09-a0e7000d7e92', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 3, '{"en":"Cappuccino","fr":"Cappuccino","ar":"كابتشينو"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('d74701ba-bd8a-4531-889a-2f52f447f9ef', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 4, '{"en":"Café Crème","fr":"Café crème","ar":"قهوة كريم"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('338255aa-f9e9-4233-8fb5-f8b65b78bccd', '4bc86cac-b3c0-4000-88b0-01040477fabf', '87981cf3-c19a-4d45-8971-52967e7c344f', 5, '{"en":"Hot Chocolate","fr":"Chocolat chaud","ar":"شوكولاطة ساخنة"}'::jsonb, '[]'::jsonb, '[250]'::jsonb, true, true),
  ('ac01a136-3da4-45a5-8ceb-a1fdfd01efbd', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 0, '{"en":"Soft Drink 1L","fr":"Boisson gazeuse 1L","ar":"مشروب غازي 1 لتر"}'::jsonb, '[]'::jsonb, '[150]'::jsonb, true, true),
  ('a74edfea-9efe-4e31-8ebc-9e7be64df483', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 1, '{"en":"Soft Drink 33cl","fr":"Boisson gazeuse 33cl","ar":"مشروب غازي 33 سل"}'::jsonb, '[]'::jsonb, '[80]'::jsonb, true, true),
  ('28ad4339-37d7-4413-8953-54574d710ed4', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 2, '{"en":"Canned Soft Drink","fr":"Boisson gazeuse canette","ar":"مشروب غازي معلب"}'::jsonb, '[]'::jsonb, '[100]'::jsonb, true, true),
  ('2355a3bb-4965-4494-89b0-f80339a803d5', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 3, '{"en":"Juice 1L","fr":"Jus 1L","ar":"عصير 1 لتر"}'::jsonb, '[]'::jsonb, '[150]'::jsonb, true, true),
  ('1cbbd587-13be-47aa-8031-e124397e78f0', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 4, '{"en":"Juice 33cl","fr":"Jus 33cl","ar":"عصير 33 سل"}'::jsonb, '[]'::jsonb, '[80]'::jsonb, true, true),
  ('c0d4054f-b0f5-496b-84f5-bdfbdf2791d1', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 5, '{"en":"Mineral Water 1.5L","fr":"Eau minérale 1.5L","ar":"ماء معدني 1.5 لتر"}'::jsonb, '[]'::jsonb, '[50]'::jsonb, true, true),
  ('3a7f2372-fc35-4f1e-8e60-afd1599ae952', '124a7672-ed11-4c7e-824a-60728bbf9ad6', '9be15924-87e2-4303-85b3-0116170f3479', 6, '{"en":"Mineral Water 0.5L","fr":"Eau minérale 0.5L","ar":"ماء معدني 0.5 لتر"}'::jsonb, '[]'::jsonb, '[30]'::jsonb, true, true)
on conflict (id) do nothing;

insert into public.supplements (id, category_id, "position", name, prices, is_available) values
  ('8a65a296-0ec7-4f92-804c-06e4b7b95198', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 0, '{"en":"Tuna","fr":"Thon","ar":"تونة"}'::jsonb, '[150,200,300,350]'::jsonb, true),
  ('3e1ad4bf-8a5d-4fd7-8d21-13574a169a29', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 1, '{"en":"Chicken","fr":"Poulet","ar":"دجاج"}'::jsonb, '[150,200,300,400]'::jsonb, true),
  ('4e6ffb19-ee29-4ae2-818c-f3d6b7407754', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 2, '{"en":"Camembert","fr":"Camembert","ar":"كامامبير"}'::jsonb, '[150,250,350,450]'::jsonb, true),
  ('c416e1dc-d679-4ae4-805e-c4248ed5e5b8', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 3, '{"en":"Smoked turkey","fr":"Dinde fumée","ar":"ديك رومي مدخن"}'::jsonb, '[200,300,400,500]'::jsonb, true),
  ('0a75782d-5e12-4dc9-8941-ce3bf817e984', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 4, '{"en":"Minced meat","fr":"Viande hachée","ar":"لحم مفروم"}'::jsonb, '[150,200,300,400]'::jsonb, true),
  ('b070b4f9-940d-4ccb-8c7b-5bf3e5296a0a', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 5, '{"en":"Seafood","fr":"Fruits de mer","ar":"فواكه البحر"}'::jsonb, '[200,300,400,500]'::jsonb, true),
  ('ebdf9cc3-2dcb-4ac4-85b9-7c18ecc6ba70', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 6, '{"en":"Cheese","fr":"Fromage","ar":"جبن"}'::jsonb, '[150,200,300,350]'::jsonb, true),
  ('3bc209eb-908a-4723-8250-630ce2135569', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 7, '{"en":"Salmon","fr":"Saumon","ar":"سلمون"}'::jsonb, '[200,300,400,600]'::jsonb, true),
  ('01a89107-c3b5-4685-8f23-466c0cea83de', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 8, '{"en":"Mushrooms","fr":"Champignons","ar":"فطر"}'::jsonb, '[150,200,300,350]'::jsonb, true),
  ('37749d93-33de-4237-8140-fd401d8bd533', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 9, '{"en":"Gruyère sauce","fr":"Sauce gruyère","ar":"صلصة غرويير"}'::jsonb, '[100,150,300,400]'::jsonb, true),
  ('6b687265-6774-4fd0-8b25-3e607aee5f53', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 10, '{"en":"Merguez","fr":"Merguez","ar":"مرقاز"}'::jsonb, '[150,200,300,400]'::jsonb, true),
  ('38f4fba9-7d84-4ef0-8668-ed82b62ebd78', '5f432551-f322-4e3d-859b-0b3f8ee2c096', 11, '{"en":"Shrimp","fr":"Crevettes","ar":"قمرون"}'::jsonb, '[200,300,400,500]'::jsonb, true),
  ('ebd9c246-264d-4f10-8cbb-8fb7ccc056a7', '867c23c5-a35e-4698-8215-5a5863e745d4', 0, '{"en":"Cheddar","fr":"Cheddar","ar":"شيدر"}'::jsonb, '[100]'::jsonb, true),
  ('1562c6f5-1660-4652-8dc4-778311aa34d7', '867c23c5-a35e-4698-8215-5a5863e745d4', 1, '{"en":"Camembert","fr":"Camembert","ar":"كامامبير"}'::jsonb, '[100]'::jsonb, true),
  ('e57cce67-57a9-454b-8e76-1623b8317e57', '867c23c5-a35e-4698-8215-5a5863e745d4', 2, '{"en":"Smoked chicken","fr":"Poulet fumé","ar":"دجاج مدخن"}'::jsonb, '[100]'::jsonb, true)
on conflict (id) do nothing;

insert into public.delivery_zones (id, "position", name, fee, is_active) values
  ('zone1', 0, '{"en":"Zone 1 (town)","fr":"Zone 1 (centre-ville)","ar":"المنطقة 1 (وسط المدينة)"}'::jsonb, 300, true),
  ('zone2', 1, '{"en":"Zone 2","fr":"Zone 2","ar":"المنطقة 2"}'::jsonb, 450, true),
  ('zone3', 2, '{"en":"Zone 3","fr":"Zone 3","ar":"المنطقة 3"}'::jsonb, 600, true)
on conflict (id) do nothing;

insert into public.restaurant_settings (id, shop, whatsapp, currency, ordering_enabled, dine_in_enabled, dine_in_auto_approve, order_prefix) values
  (1, '{"lat":36.8221375,"lng":5.764921875,"url":"","addr":{"en":"RQC7+VX3, Jijel, Algeria","fr":"RQC7+VX3, Jijel, Algérie","ar":"RQC7+VX3، جيجل، الجزائر"}}'::jsonb, '213550501810', 'DA', true, true, false, 'MPJ')
on conflict (id) do nothing;

notify pgrst, 'reload schema';
commit;
