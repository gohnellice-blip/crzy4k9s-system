-- Tests: instant cancel for clients (paste-in 99).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-0000000099a1', 'TEST Canny', '905-555-0991', 'c1@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'CANCEL9901'),
  ('10000000-0000-0000-0000-0000000099a2', 'TEST Other', '905-555-0992', 'c2@x.ca', '2 Main St, Holland Landing ON L9N 1A1', 'CANCEL9902');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000099a1', '10000000-0000-0000-0000-0000000099a1', 'Canny', 'dog'),
  ('20000000-0000-0000-0000-0000000099a2', '10000000-0000-0000-0000-0000000099a2', 'Other', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000099b1', '10000000-0000-0000-0000-0000000099a1', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000099b2', '10000000-0000-0000-0000-0000000099a1', now() + interval '30 hours', now() + interval '31 hours', 'booked', true),
  ('30000000-0000-0000-0000-0000000099b3', '10000000-0000-0000-0000-0000000099a2', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, ('20000000-0000-0000-0000-0000000099a' || right(a.client_id::text, 1))::uuid, 'Full groom', 100
  from public.appointments a where a.client_id::text like '10000000-0000-0000-0000-0000000099a_';
insert into public.appointment_staff (appointment_id, staff_id)
select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id::text like '10000000-0000-0000-0000-0000000099a_';
set session_replication_role = origin;

set role anon;
create temp table c99a as select public.site_cancel_preview('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b1"}') r;
select pg_temp.check('99a: 5 days ahead: no fee shown',
  (select (r ->> 'ok')::boolean and (r ->> 'fee')::numeric = 0 and (r ->> 'percent')::int = 0 from c99a));
select pg_temp.check('99b: no tick = not cancelled',
  public.site_cancel('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b1","fee":0}') ->> 'error' = 'acknowledge');
select pg_temp.check('99c: a client can''t cancel someone else''s visit',
  public.site_cancel('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b3","fee":0,"acknowledged":true}') ->> 'error' = 'noappointment');
create temp table c99d as select public.site_cancel('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b1","fee":0,"acknowledged":true}') r;
reset role;
select pg_temp.check('99d: 48 h+ cancels at once, no fee, logged as cancelled by the client',
  (select (r ->> 'ok')::boolean from c99d)
  and (select status = 'cancelled' and cancel_reason = 'Cancelled online by client' from public.appointments where id = '30000000-0000-0000-0000-0000000099b1')
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000099b1')
  and exists (select 1 from public.requests where appointment_id = '30000000-0000-0000-0000-0000000099b1' and status = 'done' and details ->> 'by_staff' = 'false'));
select pg_temp.check('99e: the groomer gets a note on the staff Home',
  exists (select 1 from public.staff_notes where to_id = '00000000-0000-0000-0000-00000000000e' and body like 'Cancelled online: TEST Canny · Canny ·%no fee'));
select pg_temp.check('99f: the cancel text is queued',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000099b1' and template = 'cancelled'));

set role anon;
create temp table c99g as select public.site_cancel_preview('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b2"}') r;
select pg_temp.check('99g: 30 hours ahead: the exact 50% fee is shown',
  (select (r ->> 'percent')::int = 50 and (r ->> 'fee')::numeric > 0 and not (r ->> 'pass')::boolean from c99g));
select pg_temp.check('99h: accepting a different amount is refused (fee_changed), nothing cancelled',
  public.site_cancel('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b2","fee":0,"acknowledged":true}') ->> 'error' = 'fee_changed');
create temp table c99i as select public.site_cancel(jsonb_build_object('code', 'CANCEL9901', 'ticket', '30000000-0000-0000-0000-0000000099b2',
  'fee', (select (r ->> 'fee')::numeric from c99g), 'acknowledged', true)) r;
reset role;
select pg_temp.check('99i: accepting the shown fee cancels it and puts the fee on their account',
  (select (r ->> 'ok')::boolean and (r ->> 'fee')::numeric > 0 and r -> 'pet_ids' ? '20000000-0000-0000-0000-0000000099a1' from c99i)
  and exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000099b2'
               and status = 'open' and kind = 'cancellation_fee' and amount = (select (r ->> 'fee')::numeric from c99i)));
set role anon;
select pg_temp.check('99j: a visit already cancelled can''t be cancelled again',
  public.site_cancel_preview('{"code":"CANCEL9901","ticket":"30000000-0000-0000-0000-0000000099b2"}') ->> 'error' = 'noappointment');
reset role;
-- Staff Cancel still works the same through the one engine.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.cancel_appointment('30000000-0000-0000-0000-0000000099b3', 0, 'Test: staff');
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('99k: staff Cancel still works (no fee 5 days out, logged by staff)',
  (select status = 'cancelled' from public.appointments where id = '30000000-0000-0000-0000-0000000099b3')
  and exists (select 1 from public.requests where appointment_id = '30000000-0000-0000-0000-0000000099b3' and details ->> 'by_staff' = 'true'));
