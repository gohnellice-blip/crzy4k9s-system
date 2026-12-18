-- Tests: goodwill visits are recorded at Cash out and show in the report (SH-18 step 1, Dec 18).
-- Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000900a01', 'TEST Goodwill', '905-555-9001', 'g@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'GOODW9001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000900a01', '10000000-0000-0000-0000-000000900a01', 'TEST Kindly', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000900b01', '10000000-0000-0000-0000-000000900a01', now(), now() + interval '90 minutes', 'booked', true),
  ('30000000-0000-0000-0000-000000900b02', '10000000-0000-0000-0000-000000900a01', now(), now() + interval '60 minutes', 'booked', true),
  ('30000000-0000-0000-0000-000000900b03', '10000000-0000-0000-0000-000000900a01', now(), now() + interval '60 minutes', 'booked', true),
  ('30000000-0000-0000-0000-000000900b04', '10000000-0000-0000-0000-000000900a01', now(), now() + interval '60 minutes', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000900b01', '20000000-0000-0000-0000-000000900a01', 'Full groom', 120),
  ('30000000-0000-0000-0000-000000900b02', '20000000-0000-0000-0000-000000900a01', 'Bath', 60),
  ('30000000-0000-0000-0000-000000900b03', '20000000-0000-0000-0000-000000900a01', 'Bath', 60),
  ('30000000-0000-0000-0000-000000900b04', '20000000-0000-0000-0000-000000900a01', 'Bath', 60);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000900b01', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000900b02', '00000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-000000900b03', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000900b04', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;

create temp table r900 (k text, r jsonb);
create temp table t900 (k text, ok boolean);
grant all on r900, t900 to authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into r900 select 'before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
-- 1: program visit, $120 groom at an agreed $20 + HST = $22.60, paid by debit.
select public.close_with_payment('30000000-0000-0000-0000-000000900b01', '[{"amount": 22.60, "method": "debit"}]', '{}',
  '{"reason": "program", "charged": 20}');
-- 2: care case, free, nothing paid.
select public.close_with_payment('30000000-0000-0000-0000-000000900b02', '[]', '{}', '{"reason": "care_case", "charged": 0}');
-- 3: refused: price over the full value; 4: refused: "Other" with no note; 5: refused: unknown reason.
do $$ begin perform public.close_with_payment('30000000-0000-0000-0000-000000900b03', '[]', '{}', '{"reason": "program", "charged": 61}');
  insert into t900 values ('over', false); exception when others then insert into t900 values ('over', sqlerrm = 'goodwill_price'); end $$;
do $$ begin perform public.close_with_payment('30000000-0000-0000-0000-000000900b03', '[]', '{}', '{"reason": "other", "charged": 0}');
  insert into t900 values ('note', false); exception when others then insert into t900 values ('note', sqlerrm = 'goodwill_note'); end $$;
do $$ begin perform public.close_with_payment('30000000-0000-0000-0000-000000900b03', '[]', '{}', '{"reason": "friends", "charged": 0}');
  insert into t900 values ('reason', false); exception when others then insert into t900 values ('reason', sqlerrm = 'goodwill_reason'); end $$;
-- 6: an ordinary visit still works with the old 3-argument call.
select public.close_with_payment('30000000-0000-0000-0000-000000900b04', '[{"amount": 67.80, "method": "cash"}]', '{}');
insert into r900 select 'after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;

select pg_temp.check('G1: program visit writes a goodwill row at full value $120, charged $20',
  exists (select 1 from public.goodwill where appointment_id = '30000000-0000-0000-0000-000000900b01'
           and full_value = 120 and charged = 20 and reason = 'program' and recorded_by = '00000000-0000-0000-0000-00000000000e'));
select pg_temp.check('G2: the visit lines keep their full price',
  (select final_price from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000900b01') = 120);
select pg_temp.check('G3: the payment splits at the agreed price: services $20, HST $2.60, no tip',
  exists (select 1 from public.payments where appointment_id = '30000000-0000-0000-0000-000000900b01'
           and services = 20 and hst = 2.60 and tip = 0));
select pg_temp.check('G4: free care case: visit done, goodwill row charged $0, no payment',
  (select status from public.appointments where id = '30000000-0000-0000-0000-000000900b02') = 'done'
  and exists (select 1 from public.goodwill where appointment_id = '30000000-0000-0000-0000-000000900b02' and charged = 0 and full_value = 60)
  and not exists (select 1 from public.payments where appointment_id = '30000000-0000-0000-0000-000000900b02'));
select pg_temp.check('G5: price over the full value is refused', (select ok from t900 where k = 'over'));
select pg_temp.check('G6: "Other" needs a note', (select ok from t900 where k = 'note'));
select pg_temp.check('G7: unknown reason is refused', (select ok from t900 where k = 'reason'));
select pg_temp.check('G8: a refused goodwill cash out leaves the visit booked and writes nothing',
  (select status from public.appointments where id = '30000000-0000-0000-0000-000000900b03') = 'booked'
  and not exists (select 1 from public.goodwill where appointment_id = '30000000-0000-0000-0000-000000900b03'));
select pg_temp.check('G9: an ordinary visit has no goodwill row',
  not exists (select 1 from public.goodwill where appointment_id = '30000000-0000-0000-0000-000000900b04'));

-- Report: the change between before and after is just these visits.
with b as (select r from r900 where k = 'before'), a as (select r from r900 where k = 'after')
select pg_temp.check('G10: report goodwill adds 2 visits, full value $180, charged $20, given $160, 150 minutes',
  ((select r from a) #>> '{goodwill,count}')::int - ((select r from b) #>> '{goodwill,count}')::int = 2
  and ((select r from a) #>> '{goodwill,full_value}')::numeric - ((select r from b) #>> '{goodwill,full_value}')::numeric = 180
  and ((select r from a) #>> '{goodwill,charged}')::numeric - ((select r from b) #>> '{goodwill,charged}')::numeric = 20
  and ((select r from a) #>> '{goodwill,given}')::numeric - ((select r from b) #>> '{goodwill,given}')::numeric = 160
  and ((select r from a) #>> '{goodwill,minutes}')::numeric - ((select r from b) #>> '{goodwill,minutes}')::numeric = 150);
with a as (select r from r900 where k = 'after')
select pg_temp.check('G11: by reason lists program ($100 given) and care case ($60 given)',
  exists (select 1 from jsonb_array_elements((select r from a) -> 'goodwill' -> 'by_reason') x
           where x ->> 'reason' = 'program' and (x ->> 'given')::numeric >= 100)
  and exists (select 1 from jsonb_array_elements((select r from a) -> 'goodwill' -> 'by_reason') x
           where x ->> 'reason' = 'care_case' and (x ->> 'given')::numeric >= 60));
with a as (select r from r900 where k = 'after')
select pg_temp.check('G12: by groomer credits Shauntra and Ellice',
  (select count(*) from jsonb_array_elements((select r from a) -> 'goodwill' -> 'by_groomer') x
    where x ->> 'name' in ('Shauntra', 'Ellice')) = 2);
with b as (select r from r900 where k = 'before'), a as (select r from r900 where k = 'after')
select pg_temp.check('G13: sales count what was charged: services +$80 ($20 goodwill + $60 ordinary)',
  ((select r from a) #>> '{sales,services}')::numeric - ((select r from b) #>> '{sales,services}')::numeric = 80);
with a as (select r from r900 where k = 'after')
select pg_temp.check('G14: the goodwill visit is not listed as short-paid',
  not exists (select 1 from jsonb_array_elements((select r from a) -> 'checks' -> 'underpaid') x
               where x ->> 'appointment_id' = '30000000-0000-0000-0000-000000900b01'));
