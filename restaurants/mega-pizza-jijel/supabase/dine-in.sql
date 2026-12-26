-- =====================================================================
-- Mega Pizza Jijel - dine-in (table ordering) migration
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
