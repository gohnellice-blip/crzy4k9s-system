-- Tests: payments record their tip and HST, and the staff money report adds up (SH-5, Dec 18).
-- Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000500a01', 'TEST Reporty', '905-555-5001', 'r@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'REPORT5001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000500a01', '10000000-0000-0000-0000-000000500a01', 'TEST Ledger', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, arrived_at, ready_at) values
  ('30000000-0000-0000-0000-000000500b01', '10000000-0000-0000-0000-000000500a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true, null, null),
  ('30000000-0000-0000-0000-000000500b02', '10000000-0000-0000-0000-000000500a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true, null, null),
  ('30000000-0000-0000-0000-000000500b03', '10000000-0000-0000-0000-000000500a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true,
     now() - interval '70 minutes', now() - interval '10 minutes'),
  ('30000000-0000-0000-0000-000000500b04', '10000000-0000-0000-0000-000000500a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true, null, null),
  ('30000000-0000-0000-0000-000000500b05', '10000000-0000-0000-0000-000000500a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true, null, null),
  ('30000000-0000-0000-0000-000000500b06', '10000000-0000-0000-0000-000000500a01', now() - interval '1 day', now() - interval '1 day' + interval '1 hour', 'booked', true, null, null);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000500b01', '20000000-0000-0000-0000-000000500a01', 'Full groom', 100),
  ('30000000-0000-0000-0000-000000500b02', '20000000-0000-0000-0000-000000500a01', 'Cat groom', 80),
  ('30000000-0000-0000-0000-000000500b03', '20000000-0000-0000-0000-000000500a01', 'Full groom', 200),
  ('30000000-0000-0000-0000-000000500b04', '20000000-0000-0000-0000-000000500a01', 'Bath', 50),
  ('30000000-0000-0000-0000-000000500b05', '20000000-0000-0000-0000-000000500a01', 'Full groom', 100),
  ('30000000-0000-0000-0000-000000500b06', '20000000-0000-0000-0000-000000500a01', 'Full groom', 90);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000500b01', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000500b02', '00000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-000000500b03', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000500b04', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000500b05', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000500b06', '00000000-0000-0000-0000-00000000000e');
-- Shauntra helped 30 of the 60 minutes on visit 3.
insert into public.visit_help (appointment_id, staff_id, started_at, ended_at) values
  ('30000000-0000-0000-0000-000000500b03', '00000000-0000-0000-0000-00000000000a', now() - interval '50 minutes', now() - interval '20 minutes');
set session_replication_role = origin;
insert into public.balances (id, client_id, appointment_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000500c01', '10000000-0000-0000-0000-000000500a01', '30000000-0000-0000-0000-000000500b06', 'cancellation_fee', 56.50, 'test (50 + HST)'),
  ('40000000-0000-0000-0000-000000500c02', '10000000-0000-0000-0000-000000500a01', '30000000-0000-0000-0000-000000500b06', 'late_fee', 22.60, 'test (20 + HST)'),
  ('40000000-0000-0000-0000-000000500c03', '10000000-0000-0000-0000-000000500a01', '30000000-0000-0000-0000-000000500b06', 'late_fee', 10, 'test');

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
-- 1: debit $120 on a $100 groom: bill $113, so $7 is the tip.
select public.close_with_payment('30000000-0000-0000-0000-000000500b01', '[{"amount": 120, "method": "debit"}]');
-- 2: credit $100.40 with a typed $10 tip on an $80 cat groom.
select public.close_with_payment('30000000-0000-0000-0000-000000500b02', '[{"amount": 100.40, "method": "credit", "tip": 10}]');
-- 3: cash $226 on a $200 groom, Shauntra helped half the time.
select public.close_with_payment('30000000-0000-0000-0000-000000500b03', '[{"amount": 226, "method": "cash"}]');
-- 4: e-Transfer $113 for a $50 bath plus the $56.50 cancellation fee (fee HST inside it).
select public.close_with_payment('30000000-0000-0000-0000-000000500b04', '[{"amount": 113, "method": "etransfer"}]',
  array['40000000-0000-0000-0000-000000500c01']::uuid[]);
-- 5: debit $100 on a $100 groom: $13 short.
select public.close_with_payment('30000000-0000-0000-0000-000000500b05', '[{"amount": 100, "method": "debit"}]');
-- A fee paid on its own, and one waived.
select public.staff_fee_paid('40000000-0000-0000-0000-000000500c02', 'cash');
select public.staff_fee_waive('40000000-0000-0000-0000-000000500c03', 'Goodwill');
reset role;
-- The e-Transfer email says $120 came in (a $7 tip): the amount changes, the split follows.
update public.payments set amount = 120 where appointment_id = '30000000-0000-0000-0000-000000500b04';

select pg_temp.check('SH5a: a $7 overpayment on a debit is recorded as the tip, with $13 HST on $100',
  (select services = 100 and hst = 13 and tip = 7 and not tip_entered from public.payments where appointment_id = '30000000-0000-0000-0000-000000500b01'));
select pg_temp.check('SH5b: a typed tip is kept as typed',
  (select services = 80 and hst = 10.40 and tip = 10 and tip_entered from public.payments where appointment_id = '30000000-0000-0000-0000-000000500b02'));
select pg_temp.check('SH5c: a fee on the bill counts its HST inside (6.50 of 56.50) plus 13% on the bath',
  (select services = 50 and fees = 56.50 and hst = 13 from public.payments where appointment_id = '30000000-0000-0000-0000-000000500b04'));
select pg_temp.check('SH5d: when the e-Transfer amount changes, the tip follows ($7)',
  (select tip = 7 from public.payments where appointment_id = '30000000-0000-0000-0000-000000500b04'));
select pg_temp.check('SH5e: an underpayment gets no tip',
  (select tip = 0 and hst = 13 from public.payments where appointment_id = '30000000-0000-0000-0000-000000500b05'));
select pg_temp.check('SH5f: helped 30 of 60 minutes = half the visit to the helper',
  (select share = 0.5 from private.groomer_shares('30000000-0000-0000-0000-000000500b03') where staff_id = '00000000-0000-0000-0000-00000000000a')
  and (select share = 0.5 from private.groomer_shares('30000000-0000-0000-0000-000000500b03') where staff_id = '00000000-0000-0000-0000-00000000000e'));
select pg_temp.check('SH5g: no helper time = the groomer gets the whole visit',
  (select share = 1 from private.groomer_shares('30000000-0000-0000-0000-000000500b01') where staff_id = '00000000-0000-0000-0000-00000000000e'));

-- The report, as Ellice, for yesterday and today, with only this test's money in it.
create temp table r500 (j jsonb);
grant all on r500 to authenticated;
delete from public.payments where client_id <> '10000000-0000-0000-0000-000000500a01'
  and (taken_at at time zone 'America/Toronto')::date >= (now() at time zone 'America/Toronto')::date - 1;
update public.balances set created_at = now() - interval '30 days', resolved_at = now() - interval '30 days'
 where client_id <> '10000000-0000-0000-0000-000000500a01';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into r500 select public.staff_money_report((now() at time zone 'America/Toronto')::date - 1, (now() at time zone 'America/Toronto')::date);
reset role;
select pg_temp.check('SH5h: money in = every payment plus the fee paid on its own ($689.00, 6)',
  (select (j #>> '{money_in,total}')::numeric = 689.00 and (j #>> '{money_in,count}')::int = 6 from r500));
select pg_temp.check('SH5i: by method: debit $220, credit $100.40, cash $248.60, e-Transfer $120',
  (select (j #>> '{money_in,by_method,debit,total}')::numeric = 220 and (j #>> '{money_in,by_method,credit,total}')::numeric = 100.40
      and (j #>> '{money_in,by_method,cash,total}')::numeric = 248.60 and (j #>> '{money_in,by_method,etransfer,total}')::numeric = 120 from r500));
select pg_temp.check('SH5j: services $530 before HST, HST $78.00, tips $24, fees $79.10',
  (select (j #>> '{sales,services}')::numeric = 530 and (j #>> '{sales,hst}')::numeric = 78.00
      and (j #>> '{sales,tips}')::numeric = 24 and (j #>> '{sales,fees}')::numeric = 79.10 from r500));
select pg_temp.check('SH5k: by groomer: Shauntra first ($180, $10 tips), then Ellice ($350, $14 tips)',
  (select j #>> '{by_groomer,0,name}' = 'Shauntra' and (j #>> '{by_groomer,0,services}')::numeric = 180 and (j #>> '{by_groomer,0,tips}')::numeric = 10
      and j #>> '{by_groomer,1,name}' = 'Ellice' and (j #>> '{by_groomer,1,services}')::numeric = 350 and (j #>> '{by_groomer,1,tips}')::numeric = 14 from r500));
select pg_temp.check('SH5l: fees charged $89.10, waived $10',
  (select (j #>> '{fees,charged}')::numeric = 89.10 and (j #>> '{fees,waived}')::numeric = 10 from r500));
select pg_temp.check('SH5m: checks: yesterday''s visit not cashed out, and the $13 short payment',
  (select (j #>> '{checks,not_cashed_out}')::int >= 1
      and j -> 'checks' -> 'not_cashed_out_list' @> '[{"appointment_id": "30000000-0000-0000-0000-000000500b06"}]'
      and j -> 'checks' -> 'underpaid' @> '[{"appointment_id": "30000000-0000-0000-0000-000000500b05"}]'
      and jsonb_array_length(j -> 'checks' -> 'underpaid') = 1 from r500));

-- Staff only.
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000000';
set role authenticated;
create temp table t500 (ok boolean);
do $$ begin
  begin perform public.staff_money_report(current_date, current_date); insert into t500 values (false);
  exception when others then insert into t500 values (sqlerrm = 'not_allowed'); end;
end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('SH5n: someone who isn''t staff can''t open the report', (select ok from t500));
