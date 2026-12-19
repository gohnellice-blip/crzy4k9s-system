-- Tests: clients moving an appointment.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000000c3', 'Mover', '905-555-0193', 'm@x.ca', '4 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'MOVERS2345');
-- The one-time courtesy (first short-notice change in 12 months) is already used by these clients,
-- so the checks below still test the fee rules themselves.
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap)
select c, now() - interval '90 days', now() - interval '90 days' + interval '1 hour', 'cancelled', 'staff', true
  from unnest(array['10000000-0000-0000-0000-0000000000c3']::uuid[]) c;
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source)
select a.id, a.client_id, 'moved', now() - interval '92 days', 10, 'staff' from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000000c3']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.balances (client_id, appointment_id, kind, amount, status, reason, resolved_at)
select a.client_id, a.id, 'cancellation_fee', 1, 'waived', 'One-time courtesy: used earlier (test set-up)', now() from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000000c3']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000c3', '10000000-0000-0000-0000-0000000000c3', 'Milo', 'dog', 'Beagle', 20, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-0000000000c3', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000000c3', private.current_policy_version(), private.required_policies(), 'Mover', true);
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
update public.booking_rules set active = false where key = 'condense_days';  -- (paste-in 85; turned back on at the end)
-- seen before, so instant booking works
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-0000000000c3', '10000000-0000-0000-0000-0000000000c3', now() - interval '40 days', now() - interval '40 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description)
select '30000000-0000-0000-0000-0000000000c3', '20000000-0000-0000-0000-0000000000c3', id, name from public.services where name = 'Nail Trim, single';
set role anon;
create temp table svc as select (public.site_recommend('{"code":"MOVERS2345","pet":"20000000-0000-0000-0000-0000000000c3","want":"nails"}') -> 'service' ->> 'id')::uuid as id;
-- Look 5 to 47 days ahead (three 14-day windows): around holidays a single window can be all closed days.
create temp table days as select d ->> 'date' as day, d -> 'times' as times
  from generate_series(5, 33, 14) w,
       jsonb_array_elements(public.site_available('MOVERS2345', '20000000-0000-0000-0000-0000000000c3', (select id from svc), current_date + w, 14) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0;
create temp table b as select public.site_book(jsonb_build_object('code', 'MOVERS2345', 'pet', '20000000-0000-0000-0000-0000000000c3',
  'service', (select id from svc), 'start', (select times ->> 0 from days order by day limit 1))) r;
select pg_temp.check('booked (to move it next)', (select r ->> 'status' = 'booked' from b));
reset role;
create temp table appt as select id, starts_at from public.appointments where client_id = '10000000-0000-0000-0000-0000000000c3' and status = 'booked';
grant select on appt, days to anon;
set role anon;
select pg_temp.check('move options: same pet and service, plenty of notice',
  (select r -> 'pet' ->> 'name' = 'Milo' and r ->> 'notice' = 'ok' from (select public.site_move_options('MOVERS2345', (select id from appt)) r) x));
select pg_temp.check('another client can''t move it',
  (select public.site_move_options('ACCOUNT234', (select id from appt)) ->> 'ok') = 'false');
select pg_temp.check('a time that isn''t open is refused',
  (select public.site_move(jsonb_build_object('code', 'MOVERS2345', 'ticket', (select id from appt), 'start', (select day from days order by day limit 1) || 'T03:00')) ->> 'error') = 'taken');
-- Pick the move target from what's open NOW (after the booking), never the booked time itself.
-- (Before: "first time of the last open day", which is the booked time when only one day is open,
--  e.g. in the weeks around holidays: the test then failed depending on the date.)
create temp table target as select t from generate_series(5, 33, 14) w, jsonb_array_elements(public.site_available('MOVERS2345', '20000000-0000-0000-0000-0000000000c3',
    (select id from svc), current_date + w, 14) -> 'days') d, jsonb_array_elements_text(d -> 'times') t
  where t <> (select times ->> 0 from days order by day limit 1) order by t desc limit 1;
select pg_temp.check('there is another open time to move to', exists (select 1 from target));
create temp table mv0 as select public.site_move(jsonb_build_object('code', 'MOVERS2345', 'ticket', (select id from appt),
  'start', (select t from target))) r;
-- 110: a higher estimate for the new day is shown and agreed first (prices only change with the client's OK).
create temp table mv as select case when r ->> 'error' = 'price'
  then public.site_move(jsonb_build_object('code', 'MOVERS2345', 'ticket', (select id from appt), 'start', (select t from target), 'price', r ->> 'price'))
  else r end r from mv0;
select pg_temp.check('moved to an open time', (select (r ->> 'ok')::boolean and not (r ->> 'shortNotice')::boolean from mv));
reset role;
select pg_temp.check('the same appointment moved (not cancelled), and staff can see it',
  (select count(*) = 1 and bool_and(a.starts_at <> appt.starts_at and a.status = 'booked') from public.appointments a, appt
    where a.client_id = '10000000-0000-0000-0000-0000000000c3' and a.status <> 'done' and a.starts_at > now() - interval '80 days')   -- not the courtesy set-up row
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000c3' and details ->> 'summary' like 'Moved from %'));
-- Short notice: needs the fee acknowledged, and goes to staff.
update public.appointments set starts_at = now() + interval '20 hours', ends_at = now() + interval '21 hours'
 where id = (select id from appt);
set role anon;
select pg_temp.check('under 48 hours: must agree to the exact fee first (110: the cancel rule, 100% + HST under 24 h)',
  (select r ->> 'error' = 'fee' and (r ->> 'feePercent')::int = 100 and (r ->> 'fee')::numeric > 0
     from (select public.site_move(jsonb_build_object('code', 'MOVERS2345', 'ticket', (select id from appt),
             'start', (select times ->> 0 from days order by day limit 1))) r) x));
select pg_temp.check('move options say it''s under 24 hours',
  (select public.site_move_options('MOVERS2345', (select id from appt)) ->> 'notice') = 'under24');
reset role;
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
reset role;
update public.booking_rules set active = true where key = 'condense_days';
