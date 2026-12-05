-- Tests: confirm mode (emails double-check e-Transfers recorded at pickup).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ee001', 'Ivy', 'Thorne', '905-555-0501', 'IVYTHORNE2'),
  ('10000000-0000-0000-0000-0000000ee002', 'Max', 'Vale', '905-555-0502', 'MAXVALEMA2'),
  ('10000000-0000-0000-0000-0000000ee003', 'Lu', 'Park', '905-555-0503', 'LUPARKLUP2');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000ee001', '10000000-0000-0000-0000-0000000ee001', now() - interval '1 day', now() - interval '1 day' + interval '1 hour', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ee002', '10000000-0000-0000-0000-0000000ee002', now() - interval '1 day', now() - interval '1 day' + interval '1 hour', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ee003', '10000000-0000-0000-0000-0000000ee003', now() - interval '9 days', now() - interval '9 days' + interval '1 hour', 'booked', 'staff', true);
insert into public.appointment_items (appointment_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000ee001', 'Full groom', 100), ('30000000-0000-0000-0000-0000000ee002', 'Full groom', 100),
  ('30000000-0000-0000-0000-0000000ee003', 'Full groom', 100);
-- confirm mode began before these were closed
update private.settings set value = (now() - interval '30 days')::text where key = 'etransfer_confirm_since';

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.close_with_payment('30000000-0000-0000-0000-0000000ee001', '[{"amount": 113, "method": "etransfer"}]');
select public.close_with_payment('30000000-0000-0000-0000-0000000ee002', '[{"amount": 113, "method": "etransfer"}]');
select public.close_with_payment('30000000-0000-0000-0000-0000000ee003', '[{"amount": 113, "method": "etransfer"}]');
reset role;
update public.payments set taken_at = now() - interval '9 days' where appointment_id = '30000000-0000-0000-0000-0000000ee003';

select public.etransfers_incoming((select value from private.settings where key = 'etransfer_secret'), jsonb_build_array(
  jsonb_build_object('id', 'c1', 'at', now(), 'amount', 130, 'sender', 'IVY M THORNE'),
  jsonb_build_object('id', 'c2', 'at', now(), 'amount', 40, 'sender', 'MAX VALE')));
select pg_temp.check('an email confirms an e-Transfer recorded at pickup, updates the amount and notes the tip',
  (select status = 'confirmed' and tip = 17 and reviewed_at is not null from public.etransfers where id = 'c1')
  and (select amount = 130 and verified_at is not null and note like '%Confirmed by Interac%recorded $113.00, received $130.00%'
         from public.payments where appointment_id = '30000000-0000-0000-0000-0000000ee001'));
select pg_temp.check('a short amount for a visit closed as e-Transfer waits to be checked and says why',
  (select status = 'check' and note like 'Doesn''t match: the visit on % was closed as e-Transfer for $113.00 with tax' from public.etransfers where id = 'c2'));
select pg_temp.check('a visit closed as e-Transfer with no email after 7 days shows as not received',
  exists (select 1 from public.etransfers_not_received where appointment_id = '30000000-0000-0000-0000-0000000ee003')
  and not exists (select 1 from public.etransfers_not_received where appointment_id = '30000000-0000-0000-0000-0000000ee002'));

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_etransfer_still_owed((select id from public.payments where appointment_id = '30000000-0000-0000-0000-0000000ee003'));
create temp table sc as select public.staff_etransfer_scorecard() as s;
reset role;
select pg_temp.check('"Still owed" moves it to the client''s balance and off the list',
  not exists (select 1 from public.payments where appointment_id = '30000000-0000-0000-0000-0000000ee003')
  and exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000ee003' and amount = 113 and status = 'open' and reason like '%never arrived')
  and not exists (select 1 from public.etransfers_not_received where appointment_id = '30000000-0000-0000-0000-0000000ee003'));
select pg_temp.check('the scorecard counts confirmed and mismatched e-Transfers',
  (select (s ->> 'confirmed')::int >= 1 and (s ->> 'mismatch')::int >= 1 from sc));
