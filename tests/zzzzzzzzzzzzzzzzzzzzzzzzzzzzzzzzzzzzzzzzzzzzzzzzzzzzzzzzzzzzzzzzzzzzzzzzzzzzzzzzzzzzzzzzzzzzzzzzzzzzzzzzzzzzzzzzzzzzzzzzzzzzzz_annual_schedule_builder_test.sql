-- Tests: annual schedule builder round 2 (households back to back, business year, days off, clock changes,
-- days already being worked, client's own days). Fixed dates in 2029 so the clock changes are known
-- (Mar 11 and Nov 4, 2029) and nothing else in the suite is booked near them.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000a5e01', 'Household', '905-555-0161', 'hh@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'HOUSEHLD23');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000a5d01', '10000000-0000-0000-0000-0000000a5e01', 'Dog One', 'dog', 'Poodle', 18, '4 years'),
  ('20000000-0000-0000-0000-0000000a5d02', '10000000-0000-0000-0000-0000000a5e01', 'Dog Two', 'dog', 'Poodle', 25, '4 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values
  ('20000000-0000-0000-0000-0000000a5d01', 'HLAH', 'vaccinated'), ('20000000-0000-0000-0000-0000000a5d02', 'HLAH', 'vaccinated')
on conflict (pet_id) do nothing;
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000a5e01', private.current_policy_version(), private.required_policies(), 'Household', true);
create temp table hh as select
  jsonb_build_array(jsonb_build_object('pet', '20000000-0000-0000-0000-0000000a5d01', 'service', (select id from public.services where name = 'Full Service, up to 20 lb')),
                    jsonb_build_object('pet', '20000000-0000-0000-0000-0000000a5d02', 'service', (select id from public.services where name = 'Full Service, up to 30 lb'))) items,
  (select planned_minutes from public.services where name = 'Full Service, up to 20 lb') m1;
-- Ellice is off all day on the 3rd wanted date (Wed Apr 18, 2029).
insert into public.time_off (staff_id, starts_at, ends_at, reason)
values ('00000000-0000-0000-0000-00000000000e', '2029-04-18 09:00 America/Toronto', '2029-04-18 20:00 America/Toronto', 'Test day off');
grant select on hh to authenticated, anon;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table pv as select public.plan_year_preview_many((select items from hh), '00000000-0000-0000-0000-00000000000e',
  '2029-02-07 11:00 America/Toronto', 5, null, true) r;
create temp table v as select (e ->> 'wanted')::timestamptz w, (e ->> 'proposed')::timestamptz p, e ->> 'how' how, e ->> 'day' dstat, e ->> 'note' note,
  (e -> 'starts' ->> 1)::timestamptz sec2, (e ->> 'offday')::boolean offday
  from pv, jsonb_array_elements(r -> 'visits') e;
select pg_temp.check('the year runs to the end of February (first visit Feb 2029 -> Feb 29, 2030 is not a date: Feb 28, 2030)',
  (select r ->> 'until' = '2030-02-28' from pv) and (select max(private.local_date(w)) <= '2030-02-28' and max(private.local_date(w)) > '2030-01-31' from v));
select pg_temp.check('every 5 weeks: 12 visits (Feb 7, 2029 to Feb 27, 2030), every wanted date is a Wednesday at 11:00 (both clock changes crossed)',
  (select count(*) = 12 and bool_and(extract(dow from w at time zone 'America/Toronto') = 3) and bool_and(private.local_time(w) = '11:00') from v));
select pg_temp.check('visits kept on the wanted date stay at 11:00 across the March and November clock changes',
  (select bool_and(private.local_time(p) = '11:00') from v where how = 'same') and (select count(*) >= 8 from v where how = 'same'));
select pg_temp.check('two dogs go back to back: the second starts when the first is planned to finish (next 15 minutes)',
  (select bool_and(sec2 = p + make_interval(mins => (ceil((select m1 from hh) / 15.0) * 15)::int)) from v where p is not null));
select pg_temp.check('a day off is said and the visit moves off it',
  (select offday and private.local_date(p) <> '2029-04-18' and note like 'Day off:%' from v where private.local_date(w) = '2029-04-18'));
select pg_temp.check('every visit says whether the day is already being worked or would be a new day',
  (select bool_and(dstat in ('working', 'new')) from v where p is not null));
select pg_temp.check('no pet has a schedule yet, so no warning', (select jsonb_array_length(r -> 'existing') = 0 from pv));
reset role;
-- Another client is booked with Ellice on Thu May 24, 2029; nothing on Wed May 23 (the wanted day).
insert into public.clients (id, first_name, phone, email, address, link_code)
values ('10000000-0000-0000-0000-0000000a5e02', 'Thursday', '905-555-0162', 'th@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'THURSDAY23');
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000a5a01', '10000000-0000-0000-0000-0000000a5e02', '2029-05-24 09:00 America/Toronto', '2029-05-24 10:00 America/Toronto', 'booked');
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000a5a01', '00000000-0000-0000-0000-00000000000e');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table pw as select e from jsonb_array_elements(public.plan_year_preview_many((select items from hh), '00000000-0000-0000-0000-00000000000e',
  '2029-02-07 11:00 America/Toronto', 5, null, true) -> 'visits') e where private.local_date((e ->> 'wanted')::timestamptz) = '2029-05-23';
select pg_temp.check('condensed days: Wed May 23 has nothing booked, so the visit goes to Thursday, already being worked',
  (select private.local_date((e ->> 'proposed')::timestamptz) = '2029-05-24' and e ->> 'day' = 'working' and e ->> 'note' like 'Moved to Thursday%' from pw));
create temp table pn as select e from jsonb_array_elements(public.plan_year_preview_many((select items from hh), '00000000-0000-0000-0000-00000000000e',
  '2029-02-07 11:00 America/Toronto', 5, null, false) -> 'visits') e where private.local_date((e ->> 'wanted')::timestamptz) = '2029-05-23';
select pg_temp.check('switched off: the visit stays on Wednesday and is marked a new day',
  (select (e ->> 'proposed')::timestamptz = '2029-05-23 11:00 America/Toronto' and e ->> 'day' = 'new' from pn));
reset role;
insert into public.client_preferences (client_id, days, how_often) values ('10000000-0000-0000-0000-0000000a5e01', '[{"day": "wed", "when": ["morning"]}]', '5')
on conflict (client_id) do update set days = excluded.days, how_often = excluded.how_often;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table pc as select e from jsonb_array_elements(public.plan_year_preview_many((select items from hh), '00000000-0000-0000-0000-00000000000e',
  '2029-02-07 11:00 America/Toronto', 5, null, true) -> 'visits') e where private.local_date((e ->> 'wanted')::timestamptz) = '2029-05-23';
select pg_temp.check('a client who only ticked Wednesday is never moved to Thursday to fill a day',
  (select private.local_date((e ->> 'proposed')::timestamptz) = '2029-05-23' from pc));
-- Save both dogs' lists (as the screen does) and send them to the client.
create temp table s1 as select public.plan_year_save('20000000-0000-0000-0000-0000000a5d01', (select (items -> 0 ->> 'service')::uuid from hh), '00000000-0000-0000-0000-00000000000e', 5,
  (select array_agg(p order by p) from v where p is not null), false) r;
create temp table s2 as select public.plan_year_save('20000000-0000-0000-0000-0000000a5d02', (select (items -> 1 ->> 'service')::uuid from hh), '00000000-0000-0000-0000-00000000000e', 5,
  (select array_agg(sec2 order by p) from v where p is not null), false) r;
select pg_temp.check('a second schedule for the same pets is warned about',
  (select jsonb_array_length(public.plan_year_preview_many((select items from hh), '00000000-0000-0000-0000-00000000000e', '2029-02-07 11:00 America/Toronto', 5) -> 'existing') = 2));
reset role;
grant select on s1, s2 to anon;
set role anon;
create temp table a1 as select public.site_plan_answer(jsonb_build_object('code', 'HOUSEHLD23', 'plan', (select r ->> 'plan' from s1), 'approve', true)) r;
create temp table a2 as select public.site_plan_answer(jsonb_build_object('code', 'HOUSEHLD23', 'plan', (select r ->> 'plan' from s2), 'approve', true)) r;
select pg_temp.check('the client approves both: every visit booked exactly as shown, none moved',
  (select (r ->> 'moved')::int = 0 and (r ->> 'missed')::int = 0 from a1) and (select (r ->> 'moved')::int = 0 and (r ->> 'missed')::int = 0 from a2));
reset role;
select pg_temp.check('the second dog''s visit starts right after the first dog''s, same groomer, every time',
  (select count(*) = (select count(*) from v where p is not null) from public.appointments a1
     join public.appointment_items i1 on i1.appointment_id = a1.id and i1.pet_id = '20000000-0000-0000-0000-0000000a5d01'
     join public.appointments a2 on a2.client_id = a1.client_id and a2.starts_at = a1.starts_at + make_interval(mins => (ceil((select m1 from hh) / 15.0) * 15)::int)
     join public.appointment_items i2 on i2.appointment_id = a2.id and i2.pet_id = '20000000-0000-0000-0000-0000000a5d02'
    where a1.status = 'booked' and a2.status = 'booked'));
select pg_temp.check('booked visits are priced on schedule (base price, no Catch-up)',
  (select bool_and(i.quoted_price = s.base_price) from public.appointment_items i join public.appointments a on a.id = i.appointment_id
     join public.services s on s.id = i.service_id where a.client_id = '10000000-0000-0000-0000-0000000a5e01'));
set role anon;
do $$ begin
  perform public.plan_year_preview_many('[{"pet":"20000000-0000-0000-0000-0000000a5d01","service":"20000000-0000-0000-0000-0000000a5d01"}]', null, now(), 5);
  raise notice 'FAIL clients can''t run the builder';
exception when others then raise notice 'PASS clients can''t run the builder';
end $$;
reset role;
