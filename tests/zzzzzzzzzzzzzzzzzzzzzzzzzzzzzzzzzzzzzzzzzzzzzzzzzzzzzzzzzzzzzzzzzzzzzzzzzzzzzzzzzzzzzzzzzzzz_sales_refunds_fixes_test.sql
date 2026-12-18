-- Tests: fixes from stress-testing Sell a product + Refunds (SH-19, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000960a01', 'TEST Keeper', '905-555-9601', 'KEEPIT9601'),
  ('10000000-0000-0000-0000-000000960a02', 'TEST Double', '905-555-9602', 'DOUBLE9602');
create temp table t960 (label text, ok boolean);
create temp table s960 (k text, id uuid);
grant all on t960, s960 to authenticated, anon;
create or replace function pg_temp.prod(n text) returns uuid language sql as $$ select id from public.services where name = n $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
-- 2. Tip bigger than paid over the bill: Mini Balm $8.99 + HST = $10.16, paid $10.16, "tip" $50.
do $$ begin
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))),
          '[{"amount": 10.16, "method": "cash", "tip": 50}]'); insert into t960 values ('a', false);
  exception when others then insert into t960 values ('a', sqlerrm = 'tip_too_big'); end;
end $$;
-- A fitting typed tip still works: paid $12.16, tip $2.
insert into s960 select 'tipok', public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))),
  '[{"amount": 12.16, "method": "cash", "tip": 2}]');
-- 1. A sale on the duplicate record, then merge.
insert into s960 select 'dup', public.staff_sell('10000000-0000-0000-0000-000000960a02', null,
  jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Hydration Spray (take home)'))),
  '[{"amount": 10, "method": "debit"}, {"amount": 10, "method": "debit"}, {"amount": 2.59, "method": "cash"}]');
reset role;
select private.merge_clients('10000000-0000-0000-0000-000000960a01', '10000000-0000-0000-0000-000000960a02');
set role authenticated;
insert into s960 select 'after', public.staff_sell('10000000-0000-0000-0000-000000960a02', null,
  jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))), '[{"amount": 10.16, "method": "cash"}]');
-- 3. Three part refunds of a $10 payment (products 8.85 + HST 1.15): 3.33 + 3.33 + 3.34.
insert into s960 select 'p10', id from public.payments where sale_id = (select id from s960 where k = 'dup') and amount = 10 order by id limit 1;
select public.staff_refund((select id from s960 where k = 'p10'), 3.33, 'debit', 'TEST one');
select public.staff_refund((select id from s960 where k = 'p10'), 3.33, 'debit', 'TEST two');
select public.staff_refund((select id from s960 where k = 'p10'), 3.34, 'debit', 'TEST three');
reset role;

select pg_temp.check('SH19F a: a typed tip bigger than what was paid over the total is refused', (select ok from t960 where label = 'a'));
select pg_temp.check('SH19F b: a tip that fits is still saved ($2)',
  (select tip = 2 and tip_entered from public.payments where sale_id = (select id from s960 where k = 'tipok')));
select pg_temp.check('SH19F c: merging two client records moves their product sales and payments to the kept record',
  (select client_id = '10000000-0000-0000-0000-000000960a01' from public.sales where id = (select id from s960 where k = 'dup'))
  and (select bool_and(client_id = '10000000-0000-0000-0000-000000960a01') from public.payments where sale_id = (select id from s960 where k = 'dup')));
select pg_temp.check('SH19F d: a sale recorded on a merged record lands on the kept one',
  (select client_id = '10000000-0000-0000-0000-000000960a01' from public.sales where id = (select id from s960 where k = 'after'))
  and (select bool_and(client_id = '10000000-0000-0000-0000-000000960a01') from public.payments where sale_id = (select id from s960 where k = 'after')));
select pg_temp.check('SH19F e: three part refunds add up to the payment to the cent (amount, products, HST, tip)',
  (select sum(r.amount) = p.amount and sum(r.products) = p.products and sum(r.hst) = p.hst and sum(r.tip) = p.tip
     from public.refunds r join public.payments p on p.id = r.payment_id
    where p.id = (select id from s960 where k = 'p10') group by p.amount, p.products, p.hst, p.tip));

-- 4. Deleting a refunded payment gives a plain message.
do $$ begin
  begin delete from public.payments where id = (select id from s960 where k = 'p10'); insert into t960 values ('f', false);
  exception when others then insert into t960 values ('f', sqlerrm = 'has_refund'); end;
end $$;
select pg_temp.check('SH19F f: a payment with a refund can''t be deleted (plain "has_refund" message)', (select ok from t960 where label = 'f'));
delete from public.payments where sale_id = (select id from s960 where k = 'after');
select pg_temp.check('SH19F g: a payment with no refund can still be deleted (e.g. e-Transfer undo)',
  not exists (select 1 from public.payments where sale_id = (select id from s960 where k = 'after')));

-- 5. Reports by groomer: refunds take back their share of tips (seller = Ellice here).
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into s960 select 'tipsale', public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))),
  '[{"amount": 14.16, "method": "cash", "tip": 4}]');
create temp table r960 (k text, j jsonb); grant all on r960 to authenticated;
insert into r960 select 'before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
select public.staff_refund((select id from public.payments where sale_id = (select id from s960 where k = 'tipsale')), 14.16, 'cash', 'TEST all back');
insert into r960 select 'after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('SH19F h: a full refund takes the tip back from whoever rang it up',
  (select (select sum((g ->> 'tips')::numeric) from jsonb_array_elements(b.j -> 'by_groomer') g where g ->> 'name' = 'Ellice')
        - (select sum((g ->> 'tips')::numeric) from jsonb_array_elements(a.j -> 'by_groomer') g where g ->> 'name' = 'Ellice') = 4
     from r960 a, r960 b where a.k = 'after' and b.k = 'before'));
