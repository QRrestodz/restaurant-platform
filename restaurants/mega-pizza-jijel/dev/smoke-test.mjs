// End-to-end smoke test against the local mock server (dev/mock-server.mjs).
// Usage:  node dev/mock-server.mjs   (in one terminal)
//         node dev/smoke-test.mjs     (in another)
// Tests the table-ordering (dine-in) flow, the online flow, admin status
// transitions and the watch feed used by the admin Android app.
const BASE = process.env.BASE || 'http://localhost:54321';
const ANON = 'mock-anon-key';
let pass = 0, fail = 0;
function ok(cond, label, extra) {
  if (cond) { pass++; console.log('  ok   ' + label); }
  else { fail++; console.log('  FAIL ' + label + (extra !== undefined ? '  -> ' + JSON.stringify(extra) : '')); }
}
async function req(method, path, body, token) {
  const res = await fetch(BASE + path, {
    method,
    headers: { apikey: ANON, Authorization: 'Bearer ' + (token || ANON), 'Content-Type': 'application/json', Prefer: 'return=representation' },
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  const text = await res.text();
  let data = null; try { data = text ? JSON.parse(text) : null; } catch (e) {}
  return { status: res.status, data, text };
}
const rpc = (fn, args, token) => req('POST', '/rest/v1/rpc/' + fn, args, token);
const order = async (p) => (await rpc('place_order', { p })).data;
let item, sup, zone;
const uuid = () => crypto.randomUUID();

async function main() {
  await req('POST', '/__mock/reset');
  const settings0 = (await req('GET', '/rest/v1/restaurant_settings?select=order_prefix')).data[0] || {};
  const PREFIX = String(settings0.order_prefix || 'ORD').trim().toUpperCase();
  console.log('1. static pages + brand.js');
  {
    const b = await req('GET', '/brand.js');
    ok(b.status === 200 && b.text.includes('window.BRAND') && b.text.includes('RESTAURANT_CONFIG'), 'brand.js is served with mock Supabase override');
    const t = await req('GET', '/table.html');
    ok(t.status === 200 && t.text.includes('place_order') && t.text.includes('dine_in'), 'table.html served');
    ok((await req('GET', '/')).status === 200, 'index.html served');
    ok((await req('GET', '/admin/')).status === 200, 'admin served');
    ok((await req('GET', '/admin/qrcode.min.js')).status === 200, 'bundled QR library served');
  }
  console.log('2. menu + order');
  {
    const items = (await req('GET', '/rest/v1/menu_items?select=*&is_available=eq.true')).data;
    item = items.find((i) => Array.isArray(i.prices) && i.prices.length > 1) || items[0];
    const sups = (await req('GET', '/rest/v1/supplements?select=*&category_id=eq.' + item.category_id)).data;
    sup = sups[0] || null;
    zone = (await req('GET', '/rest/v1/delivery_zones?select=*')).data[0];
    ok(!!item && !!zone, 'seed data present');

    const ref = uuid();
    const o1 = await order({ type: 'dine_in', table_number: '5', language: 'en', items: [{ item_id: item.id, variant: 1, qty: 2, supplements: sup ? [sup.id] : [] }], hp: '', client_ref: ref });
    ok(o1 && o1.order_number && o1.order_number.startsWith(PREFIX + '-'), 'dine-in order number uses order_prefix (' + PREFIX + '-)', o1);
    ok(o1.status === 'pending', 'dine-in arrives pending by default');
    ok(o1.table_number === '5', 'table_number stored');
    ok(/^[0-9a-f]{64}$/.test(o1.track_token || ''), 'track token issued');
    const o1b = await order({ type: 'dine_in', table_number: '5', items: [{ item_id: item.id, variant: 1, qty: 2, supplements: sup ? [sup.id] : [] }], hp: '', client_ref: ref });
    ok(o1b.id === o1.id, 'client_ref makes checkout idempotent');

    const bad = await rpc('place_order', { p: { type: 'dine_in', table_number: '<x>', items: [{ item_id: item.id, qty: 1 }], hp: '' } });
    ok(bad.status >= 400 && /TABLE/.test(bad.data.message || ''), 'bad table number rejected (TABLE)', bad.data);
    const empty = await rpc('place_order', { p: { type: 'dine_in', table_number: '5', items: [], hp: '' } });
    ok(empty.status >= 400, 'empty order rejected');

    const tr = (await rpc('track_order', { p_token: o1.track_token })).data;
    ok(tr && tr.status === 'pending' && tr.table_number === '5', 'track_order returns table_number');
    ok(tr.customer_name === 'Table 5', 'name defaults to "Table N"');
    ok(tr.items && tr.items.length === 1 && tr.items[0].qty === 2, 'track_order returns items');
    ok(tr.can_edit === true, 'dine-in editable while pending');
  }
  console.log('3. admin login + watch feed + workflow');
  let token;
  {
    const lg = await req('POST', '/auth/v1/token?grant_type=password', { email: 'admin@myrestaurant.test', password: 'myrestaurant123' });
    token = lg.data && lg.data.access_token;
    ok(!!token, 'admin login works');

    const orders = (await req('GET', '/rest/v1/orders?select=*,order_items(*)&deleted_at=is.null&order=created_at.desc', undefined, token)).data;
    const o = orders.find((x) => x.order_number && x.order_number.startsWith(PREFIX + '-'));
    ok(!!o, 'admin can read orders');
    ok(o && o.customer_phone === '' && o.table_number === '5', 'admin sees empty phone + table number for dine-in');
    const w = (await rpc('watch_orders', { p_since: new Date(Date.now() - 60000).toISOString() }, token)).data;
    const wo = w && w.orders && w.orders.find((x) => x.order_number === o.order_number);
    ok(!!wo && wo.type === 'dine_in' && wo.table_number === '5', 'watch_orders includes type + table_number', w);

    const anonWatch = await rpc('watch_orders', { p_since: new Date(Date.now() - 60000).toISOString() });
    ok(anonWatch.status === 200 && anonWatch.data && Array.isArray(anonWatch.data.orders), 'watch_orders works with the publishable key (admin APK background watcher)');
    ok(anonWatch.text.indexOf('Sara') < 0 && anonWatch.text.indexOf('customer_phone') < 0 && anonWatch.text.indexOf('address') < 0, 'watch feed leaks no customer name / phone / address');

    const s1 = await rpc('update_order_status', { p_order_id: o.id, p_status: 'approved' }, token);
    ok(s1.status === 200 && s1.data.status === 'approved', 'pending -> approved');
    const badS = await rpc('update_order_status', { p_order_id: o.id, p_status: 'served' }, token);
    ok(badS.status >= 400 && /BAD_TRANSITION/.test(badS.data.message || ''), 'approved -> served refused (BAD_TRANSITION)');
    ok((await rpc('update_order_status', { p_order_id: o.id, p_status: 'preparing' }, token)).data.status === 'preparing', 'approved -> preparing');
    const noDeliver = await rpc('update_order_status', { p_order_id: o.id, p_status: 'delivered' }, token);
    ok(noDeliver.status >= 400, 'preparing -> delivered refused for dine_in');
    ok((await rpc('update_order_status', { p_order_id: o.id, p_status: 'served' }, token)).data.status === 'served', 'preparing -> served');
    const tr = (await rpc('track_order', { p_token: o.track_token })).data;
    ok(tr.status === 'served' && !!tr.served_at && tr.can_edit === false, 'track_order shows served + served_at, not editable after');
    const after = await rpc('update_order_status', { p_order_id: o.id, p_status: 'preparing' }, token);
    ok(after.status >= 400, 'served is final');
  }
  console.log('4. settings switches');
  {
    await req('PATCH', '/rest/v1/restaurant_settings?id=eq.1', { dine_in_enabled: false }, token);
    const closed = await rpc('place_order', { p: { type: 'dine_in', table_number: '7', items: [{ item_id: item.id, qty: 1 }], hp: '' } });
    ok(closed.status >= 400 && /DINE_IN_CLOSED/.test(closed.data.message || ''), 'dine_in_enabled=false closes table ordering (DINE_IN_CLOSED)', closed.data);
    const onlineOk = await order({ type: 'pickup', name: 'Test Guest', phone: '0555123456', items: [{ item_id: item.id, variant: 0, qty: 1 }], hp: '' });
    ok(onlineOk && onlineOk.status === 'pending', 'online pickup unaffected by the dine-in switch');
    await req('PATCH', '/rest/v1/restaurant_settings?id=eq.1', { dine_in_enabled: true, dine_in_auto_approve: true, order_prefix: 'tbl' }, token);
    const auto = await order({ type: 'dine_in', table_number: 'A3', items: [{ item_id: item.id, qty: 1 }], hp: '' });
    ok(auto.status === 'approved' && auto.table_number === 'A3', 'auto-approve: table order starts approved');
    ok(String(auto.order_number).startsWith('TBL-'), 'order prefix change applies (sanitised upper-case)');
    const row = (await req('GET', '/rest/v1/orders?select=*&id=eq.' + auto.id, undefined, token)).data[0];
    ok(!!row.approved_at, 'approved_at set on auto-approved order');
    ok((await rpc('update_order_status', { p_order_id: auto.id, p_status: 'preparing' }, token)).data.status === 'preparing', 'auto-approved: approved -> preparing');
    await req('PATCH', '/rest/v1/restaurant_settings?id=eq.1', { dine_in_auto_approve: false, order_prefix: PREFIX }, token);
  }
  console.log('5. online delivery flow still intact');
  {
    const o = await order({ type: 'delivery', name: 'Delivery Guest', phone: '0661234567', address: 'Rue 1, Jijel', zone_id: zone.id, items: [{ item_id: item.id, variant: 0, qty: 1 }], hp: '' });
    ok(o && o.status === 'pending' && o.delivery_fee === Number(zone.fee), 'delivery order priced with zone fee', o);
    const noPhone = await rpc('place_order', { p: { type: 'delivery', name: 'Bad Phone', phone: '123', address: 'x', zone_id: zone.id, items: [{ item_id: item.id, qty: 1 }], hp: '' } });
    ok(noPhone.status >= 400 && /PHONE/.test(noPhone.data.message || ''), 'online order still requires a valid phone (PHONE)');
  }
  console.log('\n' + pass + ' passed, ' + fail + ' failed');
  process.exit(fail ? 1 : 0);
}
main().catch((e) => { console.error('smoke test crashed:', e); process.exit(2); });
