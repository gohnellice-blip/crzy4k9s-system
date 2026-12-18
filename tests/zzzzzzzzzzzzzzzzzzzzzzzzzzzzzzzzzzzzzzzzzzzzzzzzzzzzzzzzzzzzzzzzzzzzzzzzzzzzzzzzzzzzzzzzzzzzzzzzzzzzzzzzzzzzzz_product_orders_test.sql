-- Tests: take-home shop, order for pickup (SH-27 step 3, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql security definer as $$ select id from public.services where name = n $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000991a01', 'TEST Shopper', '905-555-9911', 'SHOPPR9911'),
  ('10000000-0000-0000-0000-000000991a02', 'TEST Other', '905-555-9912', 'OTHERS9912');
create temp table s991 (k text, j jsonb);
create temp table t991 (label text, ok boolean);
grant all on s991, t991 to authenticated, anon;
create or replace function pg_temp.order1(k text, items jsonb, pay text default 'pickup', code text default 'SHOPPR9911') returns void language sql as
  $$ insert into s991 select k, public.site_shop_order(jsonb_build_object('code', code, 'items', items, 'pay', pay, 'note', 'TEST note')) $$;
create or replace function pg_temp.one(n text, q int) returns jsonb language sql as
  $$ select jsonb_build_array(jsonb_build_object('service', pg_temp.svc(n), 'qty', q)) $$;

select pg_temp.check('PO a: the switch is off after the migration; no menu line or price changed',
  (select value::text = 'false' from public.app_settings where key = 'product_orders')
  and (select count(*) = 5 from public.services where category = 'retail')
  and (select base_price = 19.99 from public.services where name = 'Soos Rescue Cream (take home)'));
set role anon;
insert into s991 select 'off_list', public.site_shop('SHOPPR9911');
select pg_temp.order1('off_order', pg_temp.one('Mini Balm (take home)', 1));
do $$ begin
  begin perform 1 from public.product_orders; insert into t991 values ('anon_table', false); exception when others then insert into t991 values ('anon_table', true); end;
  begin perform 1 from public.product_order_items; insert into t991 values ('anon_items', false); exception when others then insert into t991 values ('anon_items', true); end;
  begin perform public.staff_product_orders(); insert into t991 values ('anon_staff', false); exception when others then insert into t991 values ('anon_staff', true); end;
  begin perform public.staff_product_order_set(gen_random_uuid(), 'ready'); insert into t991 values ('anon_set', false); exception when others then insert into t991 values ('anon_set', true); end;
end $$;
reset role;
select pg_temp.check('PO b: while off, the shop and ordering are refused and nothing is saved',
  (select j ->> 'error' = 'off' from s991 where k = 'off_list') and (select j ->> 'error' = 'off' from s991 where k = 'off_order')
  and (select count(*) = 0 from public.product_orders where client_id = '10000000-0000-0000-0000-000000991a01'));
select pg_temp.check('PO c: visitors cannot read the order tables or use the staff steps', (select bool_and(ok) and count(*) = 4 from t991));

update public.app_settings set value = 'true' where key = 'product_orders';
set role anon;
insert into s991 select 'list', public.site_shop('SHOPPR9911');
insert into s991 select 'nocode', public.site_shop('NOSUCHCODE');
select pg_temp.order1('o1', jsonb_build_array(jsonb_build_object('service', pg_temp.svc('Mini Balm (take home)'), 'qty', 2),
                                               jsonb_build_object('service', pg_temp.svc('Soos Rescue Cream (take home)'), 'qty', 1)), 'etransfer');
select pg_temp.order1('bad_service', pg_temp.one('Spa Upgrade', 1));
select pg_temp.order1('bad_photo', pg_temp.one('Themed Photo Package (take home)', 1));
select pg_temp.order1('bad_qty', pg_temp.one('Mini Balm (take home)', 21));
select pg_temp.order1('bad_pay', pg_temp.one('Mini Balm (take home)', 1), 'card');
select pg_temp.order1('empty', '[]'::jsonb);
select pg_temp.order1('dupe', jsonb_build_array(jsonb_build_object('service', pg_temp.svc('Mini Balm (take home)'), 'qty', 1),
                                                 jsonb_build_object('service', pg_temp.svc('Mini Balm (take home)'), 'qty', 1)));
insert into s991 select 'after', public.site_shop('SHOPPR9911');
insert into s991 select 'other_sees', public.site_shop('OTHERS9912');
insert into s991 select 'other_cancel', public.site_shop_cancel(jsonb_build_object('code', 'OTHERS9912', 'order', (select j -> 'order' ->> 'id' from s991 where k = 'o1')));
reset role;
select pg_temp.check('PO d: the shop lists the four take-home products with prices, not the photo package or services',
  (select (j ->> 'ok')::boolean and jsonb_array_length(j -> 'items') = 4 and jsonb_array_length(j -> 'orders') = 0 from s991 where k = 'list')
  and (select count(*) filter (where x ->> 'name' = 'Mini Balm (take home)' and (x ->> 'price')::numeric = 8.99) = 1
          and count(*) filter (where x ->> 'name' like 'Themed Photo%') = 0
     from s991, jsonb_array_elements(j -> 'items') x where k = 'list'));
select pg_temp.check('PO e: an unknown link code gets nothing', (select j ->> 'error' = 'notfound' from s991 where k = 'nocode'));
select pg_temp.check('PO f: an order saves its lines at the menu price, the pay choice and the note; subtotal $37.97',
  (select (j ->> 'ok')::boolean and j -> 'order' ->> 'status' = 'asked' and j -> 'order' ->> 'pay' = 'etransfer'
          and (j -> 'order' ->> 'subtotal')::numeric = 37.97 and jsonb_array_length(j -> 'order' -> 'items') = 2 from s991 where k = 'o1')
  and (select count(*) = 2 and sum(qty) = 3 from public.product_order_items i join public.product_orders o on o.id = i.order_id
        where o.client_id = '10000000-0000-0000-0000-000000991a01'));
select pg_temp.check('PO g: a service, the photo package, a bad quantity, a bad pay choice, an empty order and a doubled line are all refused',
  (select count(*) = 5 from s991 where k in ('bad_service', 'bad_photo', 'bad_qty', 'bad_pay', 'dupe') and j ->> 'error' = 'bad')
  and (select j ->> 'error' = 'empty' from s991 where k = 'empty')
  and (select count(*) = 1 from public.product_orders where client_id = '10000000-0000-0000-0000-000000991a01'));
select pg_temp.check('PO h: no money is recorded by an order',
  (select count(*) = 0 from public.sales where client_id = '10000000-0000-0000-0000-000000991a01')
  and (select count(*) = 0 from public.payments where client_id = '10000000-0000-0000-0000-000000991a01'));
select pg_temp.check('PO i: the client sees their own order; another client does not and cannot cancel it',
  (select jsonb_array_length(j -> 'orders') = 1 from s991 where k = 'after')
  and (select jsonb_array_length(j -> 'orders') = 0 from s991 where k = 'other_sees')
  and (select j ->> 'error' = 'bad' from s991 where k = 'other_cancel'));

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra
set role authenticated;
insert into s991 select 'staff_list', public.staff_product_orders();
insert into s991 select 'ready', public.staff_product_order_set((select (j -> 'order' ->> 'id')::uuid from s991 where k = 'o1'), 'ready', 'TEST on the shelf');
reset role;
select pg_temp.check('PO j: staff see the open order with the client and phone, and that the switch is on',
  (select (j ->> 'on')::boolean and jsonb_array_length(j -> 'orders') >= 1 from s991 where k = 'staff_list')
  and (select count(*) = 1 from s991, jsonb_array_elements(j -> 'orders') x where k = 'staff_list' and x ->> 'client' = 'TEST Shopper' and x ->> 'phone' = '905-555-9911'));
select pg_temp.check('PO k: staff mark it ready, with a note', (select j ->> 'status' = 'ready' and j ->> 'staff_note' = 'TEST on the shelf' from s991 where k = 'ready'));
set role anon;
insert into s991 select 'late_cancel', public.site_shop_cancel(jsonb_build_object('code', 'SHOPPR9911', 'order', (select j -> 'order' ->> 'id' from s991 where k = 'o1')));
select pg_temp.order1('o2', pg_temp.one('Hydration Spray (take home)', 1));
insert into s991 select 'cancel2', public.site_shop_cancel(jsonb_build_object('code', 'SHOPPR9911', 'order', (select j -> 'order' ->> 'id' from s991 where k = 'o2')));
reset role;
select pg_temp.check('PO l: the client cannot cancel once it is ready, but can cancel one still asked',
  (select j ->> 'error' = 'staff' from s991 where k = 'late_cancel') and (select (j ->> 'ok')::boolean from s991 where k = 'cancel2')
  and (select status = 'cancelled' from public.product_orders where id = (select (j -> 'order' ->> 'id')::uuid from s991 where k = 'o2')));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into s991 select 'picked', public.staff_product_order_set((select (j -> 'order' ->> 'id')::uuid from s991 where k = 'o1'), 'picked_up');
do $$ begin
  begin perform public.staff_product_order_set((select (j -> 'order' ->> 'id')::uuid from s991 where k = 'o1'), 'cancelled'); insert into t991 values ('closed', false);
  exception when others then insert into t991 values ('closed', true); end;
end $$;
reset role;
select pg_temp.check('PO m: staff mark it picked up (by whom is kept); a closed order cannot be moved again',
  (select j ->> 'status' = 'picked_up' from s991 where k = 'picked')
  and (select closed_by = '00000000-0000-0000-0000-00000000000a' and closed_at is not null from public.product_orders where id = (select (j -> 'order' ->> 'id')::uuid from s991 where k = 'o1'))
  and (select ok from t991 where label = 'closed'));
set role anon;
select pg_temp.order1('m1', pg_temp.one('Mini Balm (take home)', 1));
select pg_temp.order1('m2', pg_temp.one('Mini Balm (take home)', 1));
select pg_temp.order1('m3', pg_temp.one('Mini Balm (take home)', 1));
select pg_temp.order1('m4', pg_temp.one('Mini Balm (take home)', 1));
reset role;
select pg_temp.check('PO n: at most three open orders at a time', (select j ->> 'error' = 'too_many' from s991 where k = 'm4')
  and (select (j ->> 'ok')::boolean from s991 where k = 'm3'));
delete from public.product_orders where client_id in ('10000000-0000-0000-0000-000000991a01', '10000000-0000-0000-0000-000000991a02');
update public.app_settings set value = 'false' where key = 'product_orders';
