-- Tests: products at cash out, Visa / Mastercard, and the fuller report (SH-5 part 2, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000600a01', 'TEST Prod', 'Buyer', '905-555-6001', 'p@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'PRODUC6001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000600a01', '10000000-0000-0000-0000-000000600a01', 'TEST Shelf', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000600b01', '10000000-0000-0000-0000-000000600a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000600b01', '20000000-0000-0000-0000-000000600a01', 'Full groom', 100);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000600b01', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
insert into public.balances (id, client_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000600c01', '10000000-0000-0000-0000-000000600a01', 'late_fee', 22.60, 'test (20 + HST)');

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
create temp table t600 (label text, ok boolean);
grant all on t600 to authenticated;
do $$ begin
  begin perform public.staff_add_product('30000000-0000-0000-0000-000000600b01',
          (select id from public.services where category <> 'retail' limit 1), 1); insert into t600 values ('a', false);
  exception when others then insert into t600 values ('a', sqlerrm = 'not_a_product'); end;
  begin perform public.staff_fee_paid('40000000-0000-0000-0000-000000600c01', 'amex'); insert into t600 values ('b', false);
  exception when others then insert into t600 values ('b', sqlerrm = 'bad_method'); end;
end $$;
select public.staff_add_product('30000000-0000-0000-0000-000000600b01',
  (select id from public.services where name = 'Soos Rescue Cream (take home)'), 2);
-- Groom $100 + 2 creams $39.98 = $139.98, with HST $158.18. Paid $160 on Visa: $1.82 tip.
select public.close_with_payment('30000000-0000-0000-0000-000000600b01', '[{"amount": 160, "method": "visa"}]');
select public.staff_fee_paid('40000000-0000-0000-0000-000000600c01', 'mastercard');
reset role;

select pg_temp.check('SH5p a: only take-home products can be added as products', (select ok from t600 where label = 'a'));
select pg_temp.check('SH5p b: a card type we don''t take is refused', (select ok from t600 where label = 'b'));
select pg_temp.check('SH5p c: two creams are two $19.99 lines, with no time added',
  (select count(*) = 2 and sum(quoted_price) = 39.98 and bool_and(planned_minutes is null) from public.appointment_items
    where appointment_id = '30000000-0000-0000-0000-000000600b01' and description like 'Soos%')
  and (select ends_at - starts_at = interval '1 hour' from public.appointments where id = '30000000-0000-0000-0000-000000600b01'));
select pg_temp.check('SH5p d: the payment keeps products apart: services $100, products $39.98, HST $18.20, tip $1.82',
  (select method = 'visa' and services = 100 and products = 39.98 and hst = 18.20 and tip = 1.82
     from public.payments where appointment_id = '30000000-0000-0000-0000-000000600b01'));

create temp table r600 (j jsonb);
grant all on r600 to authenticated;
delete from public.payments where client_id <> '10000000-0000-0000-0000-000000600a01'
  and (taken_at at time zone 'America/Toronto')::date >= (now() at time zone 'America/Toronto')::date;
update public.balances set resolved_at = now() - interval '30 days', created_at = now() - interval '30 days'
 where client_id <> '10000000-0000-0000-0000-000000600a01';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into r600 select public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('SH5p e: the report shows products, Visa and Mastercard',
  (select (j #>> '{sales,products}')::numeric = 39.98 and (j #>> '{sales,services}')::numeric = 100
      and (j #>> '{money_in,by_method,visa,total}')::numeric = 160 and (j #>> '{money_in,by_method,mastercard,total}')::numeric = 22.60 from r600));
select pg_temp.check('SH5p f: by service type puts the creams under retail',
  (select (j #>> '{by_kind,retail}')::numeric = 39.98 from r600));
select pg_temp.check('SH5p g: every payment is listed, the fee paid on its own too, with the client''s name',
  (select jsonb_array_length(j -> 'payments') = 2
      and j -> 'payments' @> '[{"client": "TEST Prod Buyer", "method": "visa", "groomer": "Ellice"}]'
      and j -> 'payments' @> '[{"what": "fee:late_fee", "method": "mastercard", "hst": 2.60}]' from r600));
select pg_temp.check('SH5p h: day by day adds up to money in ($182.60)',
  (select (j #>> '{by_day,0,received}')::numeric = 182.60 and (j #>> '{money_in,total}')::numeric = 182.60 from r600));
