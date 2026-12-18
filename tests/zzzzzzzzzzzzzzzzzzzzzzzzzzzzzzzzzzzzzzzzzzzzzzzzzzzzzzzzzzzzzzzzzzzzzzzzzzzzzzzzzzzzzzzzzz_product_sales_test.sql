-- Tests: selling a product with no grooming visit (SH-19 part 1, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000700a01', 'TEST Shop', 'Client', '905-555-7001', 's@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'SHOPPE7001');
create temp table t700 (label text, ok boolean);
create temp table r700 (k text, j jsonb);
create temp table s700 (k text, id uuid);
grant all on t700, r700, s700 to authenticated, anon;
create or replace function pg_temp.prod(n text) returns uuid language sql as
  $$ select id from public.services where name = n $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra rings these up
set role authenticated;
insert into r700 select 'before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
do $$ begin
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', (select id from public.services where category <> 'retail' limit 1))),
          '[{"amount": 100, "method": "cash"}]'); insert into t700 values ('a', false);
  exception when others then insert into t700 values ('a', sqlerrm = 'not_a_product'); end;
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))),
          '[{"amount": 5, "method": "cash"}]'); insert into t700 values ('b', false);
  exception when others then insert into t700 values ('b', sqlerrm = 'short'); end;
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'), 'price', 5)),
          '[{"amount": 10, "method": "cash"}]'); insert into t700 values ('c', false);
  exception when others then insert into t700 values ('c', sqlerrm = 'price_reason_needed'); end;
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)'))),
          '[{"amount": 20, "method": "amex"}]'); insert into t700 values ('d', false);
  exception when others then insert into t700 values ('d', sqlerrm = 'bad_method'); end;
end $$;
-- Walk-in: a Mini Balm $8.99 + 2 Soos $39.98 = $48.97, HST $6.37, total $55.34. Paid $60 cash: $4.66 tip.
insert into s700 select 'walkin', public.staff_sell(null, '  TEST Passer-by ',
  jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Mini Balm (take home)')),
                    jsonb_build_object('service_id', pg_temp.prod('Soos Rescue Cream (take home)'), 'qty', 2)),
  '[{"amount": 60, "method": "cash"}]');
-- A client: Triple Oil at a staff price of $25 (reason given), HST $3.25, total $28.25. Debit $20 + Visa $10.25, typed $2 tip.
insert into s700 select 'client', public.staff_sell('10000000-0000-0000-0000-000000700a01', 'ignored for clients',
  jsonb_build_array(jsonb_build_object('service_id', pg_temp.prod('Triple Oil, 1 oz (take home)'), 'price', 25, 'reason', 'TEST open bottle')),
  '[{"amount": 20, "method": "debit", "tip": 2}, {"amount": 10.25, "method": "visa"}]');
insert into r700 select 'after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;

select pg_temp.check('SH19 a: only take-home products can be sold', (select ok from t700 where label = 'a'));
select pg_temp.check('SH19 b: a product sale must be paid in full', (select ok from t700 where label = 'b'));
select pg_temp.check('SH19 c: a price that differs from the menu needs a reason', (select ok from t700 where label = 'c'));
select pg_temp.check('SH19 d: a card type we don''t take is refused', (select ok from t700 where label = 'd'));
select pg_temp.check('SH19 e: the walk-in sale keeps its name, no client, and who sold it',
  (select client_id is null and walk_in_name = 'TEST Passer-by' and sold_by = '00000000-0000-0000-0000-00000000000a'
     from public.sales where id = (select id from s700 where k = 'walkin')));
select pg_temp.check('SH19 f: walk-in payment: products $48.97, HST $6.37, tip $4.66, no services or fees',
  (select count(*) = 1 and sum(products) = 48.97 and sum(hst) = 6.37 and sum(tip) = 4.66 and sum(services) = 0 and sum(fees) = 0
          and bool_and(client_id is null) and bool_and(appointment_id is null) and bool_and(not tip_entered)
     from public.payments where sale_id = (select id from s700 where k = 'walkin')));
select pg_temp.check('SH19 g: split over two payments adds up exactly (products $25, HST $3.25, typed tip $2)',
  (select count(*) = 2 and sum(amount) = 30.25 and sum(products) = 25 and sum(hst) = 3.25 and sum(tip) = 2 and bool_and(tip_entered)
          and bool_and(client_id = '10000000-0000-0000-0000-000000700a01')
     from public.payments where sale_id = (select id from s700 where k = 'client')));
select pg_temp.check('SH19 h: the staff price and its reason are kept next to the menu price',
  (select price = 25 and menu_price = 29.99 and price_reason = 'TEST open bottle' from public.sale_items
    where sale_id = (select id from s700 where k = 'client')));
select pg_temp.check('SH19 i: a client sale ignores the walk-in name',
  (select walk_in_name is null from public.sales where id = (select id from s700 where k = 'client')));

-- The report: compare today before and after the two sales.
select pg_temp.check('SH19 j: money in +$90.25 over 3 payments, products +$73.97, HST +$9.62, tips +$6.66',
  (select (a.j #>> '{money_in,total}')::numeric - (b.j #>> '{money_in,total}')::numeric = 90.25
      and (a.j #>> '{money_in,count}')::int - (b.j #>> '{money_in,count}')::int = 3
      and (a.j #>> '{sales,products}')::numeric - (b.j #>> '{sales,products}')::numeric = 73.97
      and (a.j #>> '{sales,hst}')::numeric - (b.j #>> '{sales,hst}')::numeric = 9.62
      and (a.j #>> '{sales,tips}')::numeric - (b.j #>> '{sales,tips}')::numeric = 6.66
      and (a.j #>> '{sales,visits}')::int = (b.j #>> '{sales,visits}')::int
      and (a.j #>> '{sales,product_sales}')::int - (b.j #>> '{sales,product_sales}')::int = 2
     from r700 a, r700 b where a.k = 'after' and b.k = 'before'));
select pg_temp.check('SH19 k: Products by type includes the sales; Shauntra gets the tips she rang up',
  (select coalesce((a.j #>> '{by_kind,retail}')::numeric, 0) - coalesce((b.j #>> '{by_kind,retail}')::numeric, 0) = 73.97
      and (select coalesce(sum((g ->> 'tips')::numeric), 0) from jsonb_array_elements(a.j -> 'by_groomer') g where g ->> 'name' = 'Shauntra')
        - (select coalesce(sum((g ->> 'tips')::numeric), 0) from jsonb_array_elements(b.j -> 'by_groomer') g where g ->> 'name' = 'Shauntra') = 6.66
     from r700 a, r700 b where a.k = 'after' and b.k = 'before'));
select pg_temp.check('SH19 l: every-payment list shows "product_sale", the walk-in name and the seller',
  (select count(*) = 3 and bool_and(p ->> 'what' = 'product_sale') and bool_and(p ->> 'groomer' = 'Shauntra')
          and count(*) filter (where p ->> 'client' = 'TEST Passer-by') = 1 and count(*) filter (where p ->> 'client' = 'TEST Shop Client') = 2
     from r700 a, jsonb_array_elements(a.j -> 'payments') p where a.k = 'after' and p ->> 'sale_id' is not null));

-- Safety
do $$ begin
  begin insert into public.payments (amount, method) values (10, 'cash'); insert into t700 values ('m', false);
  exception when check_violation then insert into t700 values ('m', true); end;
  begin insert into public.payments (client_id, appointment_id, sale_id, amount, method)
          select client_id, (select id from public.appointments limit 1), id, 10, 'cash' from public.sales where id = (select id from s700 where k = 'client');
        insert into t700 values ('n', false);
  exception when check_violation then insert into t700 values ('n', true); end;
end $$;
select pg_temp.check('SH19 m: a payment with no client and no sale is refused', (select ok from t700 where label = 'm'));
select pg_temp.check('SH19 n: a payment can''t belong to a visit and a sale at once', (select ok from t700 where label = 'n'));
set role anon;
do $$ begin
  begin perform public.staff_sell(null, null, '[]', '[]'); insert into t700 values ('o', false);
  exception when others then insert into t700 values ('o', true); end;
end $$;
reset role;
select pg_temp.check('SH19 o: the public can''t record a sale', (select ok from t700 where label = 'o'));
set request.jwt.claim.sub = '20000000-0000-0000-0000-00000000c11e';
set role authenticated;
do $$ begin
  begin perform public.staff_sell(null, null, '[]', '[]'); insert into t700 values ('p', false);
  exception when others then insert into t700 values ('p', sqlerrm = 'not_allowed'); end;
end $$;
insert into t700 select 'q', count(*) = 0 from public.sales;
reset role;
select pg_temp.check('SH19 p: a signed-in client can''t record a sale', (select ok from t700 where label = 'p'));
select pg_temp.check('SH19 q: a signed-in client can''t see sales', (select ok from t700 where label = 'q'));

-- Undo: today's sale yes, an older one no (that's a refund).
update public.sales set sold_at = now() - interval '3 days' where id = (select id from s700 where k = 'client');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_undo_sale((select id from s700 where k = 'walkin'));
do $$ begin
  begin perform public.staff_undo_sale((select id from s700 where k = 'client')); insert into t700 values ('r', false);
  exception when others then insert into t700 values ('r', sqlerrm = 'too_late'); end;
end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('SH19 r: today''s mistake can be undone (sale and payment gone)',
  (select not exists (select 1 from public.sales where id = (select id from s700 where k = 'walkin'))
      and not exists (select 1 from public.payments where sale_id = (select id from s700 where k = 'walkin'))));
select pg_temp.check('SH19 s: an older sale can''t be undone', (select ok from t700 where label = 'r'));
