-- Tests: a visit with more than one pet or service moves online, all together (Dec 29).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
do $$ begin perform set_config('app.no_texts', 'on', true); end $$;
update public.booking_rules set active = false where key = 'condense_days';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-0000000e5a01', 'Several', '905-555-0781', 's1@x.ca', '4 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'SEVERAL001'),
  ('10000000-0000-0000-0000-0000000e5a02', 'Anchor', '905-555-0782', 's2@x.ca', '4 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'SEVERAL002');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000e5a01', '10000000-0000-0000-0000-0000000e5a01', 'Rexa', 'dog', 'Beagle', 15, '3 years'),
  ('20000000-0000-0000-0000-0000000e5a03', '10000000-0000-0000-0000-0000000e5a01', 'Miloa', 'dog', 'Beagle', 15, '3 years'),
  ('20000000-0000-0000-0000-0000000e5a02', '10000000-0000-0000-0000-0000000e5a02', 'Anca', 'dog', 'Beagle', 15, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where id::text like '_0000000-0000-0000-0000-0000000e5a0_';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), first_name, true from public.clients where id::text like '_0000000-0000-0000-0000-0000000e5a0_';
create temp table g as select id, name, category from public.services where name = 'Haircut Coat, up to 20 lb';
grant select on g to anon;
-- Both dogs were groomed 10 days ago.
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-0000000e5a01', '10000000-0000-0000-0000-0000000e5a01', now() - interval '10 days', now() - interval '10 days' + interval '2 hours', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description)
select '30000000-0000-0000-0000-0000000e5a01', p.id, g.id, g.name from public.pets p, g where p.client_id = '10000000-0000-0000-0000-0000000e5a01';
create temp table dd as select g::date as d, row_number() over (order by g) as n from generate_series(current_date + 14, current_date + 40, interval '1 day') g
 where extract(isodow from g) between 1 and 4
   and not exists (select 1 from public.appointments a where a.status = 'booked' and private.local_date(a.starts_at) = g::date)
   and not exists (select 1 from public.closed_days c where g::date = c.day) limit 2;
grant select on dd to anon;
-- Day 1: someone else's visits with a 120-minute gap between them. Day 2: the two dogs' 150-minute visit.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000e5b01'::uuid, '10000000-0000-0000-0000-0000000e5a02'::uuid, (d + time '10:00') at time zone 'America/Toronto', (d + time '11:00') at time zone 'America/Toronto', 'booked' from dd where n = 1
union all select '30000000-0000-0000-0000-0000000e5b02', '10000000-0000-0000-0000-0000000e5a02', (d + time '13:00') at time zone 'America/Toronto', (d + time '14:00') at time zone 'America/Toronto', 'booked' from dd where n = 1
union all select '30000000-0000-0000-0000-0000000e5b03', '10000000-0000-0000-0000-0000000e5a01', (d + time '11:00') at time zone 'America/Toronto', (d + time '13:30') at time zone 'America/Toronto', 'booked' from dd where n = 2;
insert into public.appointment_staff (appointment_id, staff_id) select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where id::text like '30000000-0000-0000-0000-0000000e5b0_';
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select a.id, '20000000-0000-0000-0000-0000000e5a02', g.id, g.name, 100 from public.appointments a, g where a.id::text like '30000000-0000-0000-0000-0000000e5b01' or a.id::text like '30000000-0000-0000-0000-0000000e5b02';
-- One DaySmart line (no menu service) and one menu line, plus a DaySmart extra.
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-0000000e5b03', '20000000-0000-0000-0000-0000000e5a03', g.id, g.name, private.price_for('20000000-0000-0000-0000-0000000e5a03', g.id, 0) from g;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000e5b03', '20000000-0000-0000-0000-0000000e5a01', 'Small  Full Service Grooming', 93),
  ('30000000-0000-0000-0000-0000000e5b03', '20000000-0000-0000-0000-0000000e5a01', 'Add Nail Buffing', 12);
create temp table before as select id, quoted_price, description, service_id from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000e5b03';
create temp table r (k text, v jsonb); grant all on r to anon;
set local role anon;
insert into r select 'opts', public.site_move_options('SEVERAL001', '30000000-0000-0000-0000-0000000e5b03');
insert into r select 'other', public.site_move_options('SEVERAL002', '30000000-0000-0000-0000-0000000e5b03');
insert into r select 'times', public.site_available_flagged('SEVERAL001', (select (v -> 'pet' ->> 'id')::uuid from r where k = 'opts'), (select (v -> 'service' ->> 'id')::uuid from r where k = 'opts'),
  (select d from dd where n = 1), 1, false, '30000000-0000-0000-0000-0000000e5b03');
reset role;
select pg_temp.check('MS1: Move opens for two pets and an extra: both named, every line listed, one total',
  (select (v ->> 'ok')::boolean and v -> 'pet' ->> 'name' like '%Rexa%' and v -> 'pet' ->> 'name' like '%Miloa%' and jsonb_array_length(v -> 'lines') = 3
          and (v ->> 'price')::numeric = (select sum(quoted_price) from before) from r where k = 'opts'));
select pg_temp.check('MS2: another client still cannot open it', (select v ->> 'error' = 'noappointment' from r where k = 'other'));
select pg_temp.check('MS3: times are shown, and never the 2-hour gap (the visit is 2.5 hours)',
  (select jsonb_array_length(v -> 'days' -> 0 -> 'times') > 0 and not (v -> 'days' -> 0 -> 'times') @> to_jsonb((select d from dd where n = 1)::text || 'T11:00') from r where k = 'times'));
select pg_temp.check('MS4: a late move raises only the menu line, by its own rule; DaySmart lines and extras keep their price',
  (select (mp ->> 'price')::numeric - (mp ->> 'current')::numeric
          = private.price_for('20000000-0000-0000-0000-0000000e5a03', (select id from g), private.days_late_for('20000000-0000-0000-0000-0000000e5a03', current_date + 100))
          - private.price_for('20000000-0000-0000-0000-0000000e5a03', (select id from g), coalesce(private.days_late_for('20000000-0000-0000-0000-0000000e5a03', (select d from dd where n = 2)), 0))
          and (mp ->> 'price')::numeric > (mp ->> 'current')::numeric and mp ->> 'timing' is not null
     from (select private.move_price('30000000-0000-0000-0000-0000000e5b03', current_date + 100) mp) x));
set local role anon;
insert into r select 'move', public.site_move(jsonb_build_object('code', 'SEVERAL001', 'ticket', '30000000-0000-0000-0000-0000000e5b03', 'start', (select v -> 'days' -> 0 -> 'times' ->> 0 from r where k = 'times'),
  'price', (select v -> 'days' -> 0 -> 'estimate' from r where k = 'times')));
reset role;
select pg_temp.check('MS5: the whole visit moves to the time shown, same length, still one visit',
  (select (v ->> 'ok')::boolean from r where k = 'move')
  and (select to_char(starts_at at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') = (select v -> 'days' -> 0 -> 'times' ->> 0 from r where k = 'times') and ends_at - starts_at = interval '150 minutes'
         from public.appointments where id = '30000000-0000-0000-0000-0000000e5b03'));
select pg_temp.check('MS6: every line is still there, and the total is what the client was shown',
  (select count(*) = 3 and sum(i.quoted_price) = (select (v -> 'days' -> 0 ->> 'estimate')::numeric from r where k = 'times')
     from public.appointment_items i join before b on b.id = i.id and b.description = i.description and b.service_id is not distinct from i.service_id));
-- Two groomers on the visit: both have to be free.
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000e5b03', '00000000-0000-0000-0000-00000000000a');
insert into public.time_off (staff_id, starts_at, ends_at) select '00000000-0000-0000-0000-00000000000a', (d + time '07:00') at time zone 'America/Toronto', (d + time '21:00') at time zone 'America/Toronto' from dd where n = 2;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000e5b04', '10000000-0000-0000-0000-0000000e5a02', (d + time '10:00') at time zone 'America/Toronto', (d + time '11:00') at time zone 'America/Toronto', 'booked' from dd where n = 2;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000e5b04', '00000000-0000-0000-0000-00000000000e');
do $$ begin perform set_config('crzy.moving', '30000000-0000-0000-0000-0000000e5b03', true); end $$;
select pg_temp.check('MS7: a visit with both groomers is never offered a day one of them is off',
  not exists (select 1 from private.move_starts('30000000-0000-0000-0000-0000000e5b03', (select d from dd where n = 2))));
do $$ begin perform set_config('crzy.moving', '', true); end $$;
update public.appointment_items set description = 'Appointment' where appointment_id = '30000000-0000-0000-0000-0000000e5b03' and description in ('Small  Full Service Grooming');
select pg_temp.check('MS8: a pet with no service we know still means a call', public.site_move_options('SEVERAL001', '30000000-0000-0000-0000-0000000e5b03') ->> 'error' = 'call');
rollback;
