-- Tests: late arrival rule (Dec 6): $20 if we fit them in; 50% late cancellation if we can't.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, created_at) values
  ('10000000-0000-0000-0000-0000000fa101', 'Lou', '905-555-0911', 'LOULOULOU2', now() - interval '30 days');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000fa101', '10000000-0000-0000-0000-0000000fa101', 'Dot', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-0000000fa101', '10000000-0000-0000-0000-0000000fa101', now() - interval '15 minutes', now() + interval '1 hour', 'booked', true, now() - interval '20 days'),
  ('30000000-0000-0000-0000-0000000fa102', '10000000-0000-0000-0000-0000000fa101', now() - interval '25 minutes', now() + interval '1 hour', 'booked', true, now() - interval '20 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000fa101', '20000000-0000-0000-0000-0000000fa101', 'Groom', 120),
  ('30000000-0000-0000-0000-0000000fa102', '20000000-0000-0000-0000-0000000fa101', 'Groom', 120);
reset role;
create or replace function pg_temp.client_try() returns boolean language plpgsql as $$
begin
  perform public.staff_late_arrival('30000000-0000-0000-0000-0000000fa101', true); return false;
exception when insufficient_privilege then return true; end $$;
set role authenticated;
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c1';
select pg_temp.check('only staff can record a late arrival', pg_temp.client_try());
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_late_arrival('30000000-0000-0000-0000-0000000fa101', true);
select pg_temp.check('fit them in: $20 late fee, visit still booked',
  (select amount = 22.60 and kind = 'late_fee' from public.balances where appointment_id = '30000000-0000-0000-0000-0000000fa101')
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000fa101'));
select pg_temp.check('the $20 is only added once',
  (public.staff_late_arrival('30000000-0000-0000-0000-0000000fa101', true) ->> 'error') = 'already');
select public.staff_late_arrival('30000000-0000-0000-0000-0000000fa102', false);
select pg_temp.check('couldn''t fit them in: cancelled with a 50% late cancellation fee, no cancel text',
  (select status = 'cancelled' from public.appointments where id = '30000000-0000-0000-0000-0000000fa102')
  and (select amount = 67.80 and kind = 'cancellation_fee' from public.balances where appointment_id = '30000000-0000-0000-0000-0000000fa102')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000fa102'));
reset role;
select pg_temp.check('running-late reply explains the 20-minute rule ($20 if we fit them in, 50% if not)',
  (select value ->> 'late' like '%$20 + HST if we can still fit you in%' and value ->> 'late' like '%50%%' from public.app_settings where key = 'helper_templates'));
