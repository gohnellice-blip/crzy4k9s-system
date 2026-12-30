-- Tests: a person checks every automatic e-Transfer match; Undo puts everything back.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ed001', 'Tess', 'Quill', '905-555-0401', 'TESSQUILL2');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000ed001', '10000000-0000-0000-0000-0000000ed001', 'Mochi', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000ed001', '10000000-0000-0000-0000-0000000ed001', now() - interval '1 day', now() - interval '1 day' + interval '1 hour', 'booked', 'staff', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000ed001', '20000000-0000-0000-0000-0000000ed001', 'Full groom', 100);
select public.etransfers_incoming((select value from private.settings where key = 'etransfer_secret'), jsonb_build_array(
  jsonb_build_object('id', 'r1', 'at', now(), 'amount', 120, 'sender', 'ROB QUILL'),
  jsonb_build_object('id', 'r2', 'at', now(), 'amount', 50, 'sender', 'NOBODY HERE')));
select pg_temp.check('an automatic match closes the visit but waits for a person to check it',
  (select status = 'matched' and reviewed_at is null and payment_id is not null and learned_name from public.etransfers where id = 'r1')
  and (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-0000000ed001'));

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';  -- Ellice
select public.staff_etransfer_undo('r1');
reset role;
select pg_temp.check('Undo removes the payment, reopens the visit, forgets the name and puts the e-Transfer back to check',
  (select status = 'check' and appointment_id is null and payment_id is null from public.etransfers where id = 'r1')
  and not exists (select 1 from public.payments where appointment_id = '30000000-0000-0000-0000-0000000ed001')
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000ed001')
  and (select bool_and(final_price is null) from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000ed001')
  and (select not ('ROB QUILL' = any (payer_names)) from public.clients where id = '10000000-0000-0000-0000-0000000ed001'));

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_etransfer_assign('r1', '30000000-0000-0000-0000-0000000ed001');
reset role;
select pg_temp.check('a match made by a person counts as already checked',
  (select status = 'matched' and reviewed_at is not null from public.etransfers where id = 'r1'));
update public.etransfers set reviewed_at = null where id = 'r1';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_etransfer_ok('r1');
reset role;
select pg_temp.check('"Looks right" marks it checked', (select reviewed_at is not null from public.etransfers where id = 'r1'));

-- An e-Transfer that arrived before its visit was loaded gets matched later.
reset role;
-- (DaySmart visits from before the cash out start date are left alone, so start from last month here.)
update public.app_settings set value = to_jsonb((current_date - 30)::text) where key = 'cash_out_from';
select public.etransfers_incoming((select value from private.settings where key = 'etransfer_secret'),
  jsonb_build_array(jsonb_build_object('id', 'r3', 'at', now(), 'amount', 60, 'sender', 'ZED WREN')));
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ed002', 'Zed', 'Wren', '905-555-0402', 'ZEDWRENZE2');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000ed002', '10000000-0000-0000-0000-0000000ed002', now() - interval '2 days', now() - interval '2 days' + interval '1 hour', 'booked', 'daysmart', true);
insert into public.appointment_items (appointment_id, description, quoted_price) values ('30000000-0000-0000-0000-0000000ed002', 'Nails', 50);
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table retry_n as select public.staff_etransfer_retry() as n;
select pg_temp.check('"Try matching again" matches an e-Transfer whose visit was loaded later', (select n >= 1 from retry_n));
reset role;
select pg_temp.check('...and it waits for a person to check it',
  (select status = 'matched' and reviewed_at is null from public.etransfers where id = 'r3'));
