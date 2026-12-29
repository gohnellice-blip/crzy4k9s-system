-- Tests: clients can move their DaySmart visits online (Dec 29). The visit keeps its price, wording and length.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
do $$ begin perform set_config('app.no_texts', 'on', true); end $$;
update public.booking_rules set active = false where key = 'condense_days';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-0000000d5a01', 'Dayone', '905-555-0771', 'd1@x.ca', '4 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'DAYSMART01'),
  ('10000000-0000-0000-0000-0000000d5a02', 'Daytwo', '905-555-0772', 'd2@x.ca', '4 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'DAYSMART02');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000d5a01', '10000000-0000-0000-0000-0000000d5a01', 'Dogone', 'dog', 'Beagle', 15, '3 years'),
  ('20000000-0000-0000-0000-0000000d5a02', '10000000-0000-0000-0000-0000000d5a02', 'Dogtwo', 'dog', 'Beagle', 15, '3 years'),
  ('20000000-0000-0000-0000-0000000d5a03', '10000000-0000-0000-0000-0000000d5a01', 'Catone', 'cat', 'DSH', 9, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where id::text like '_0000000-0000-0000-0000-0000000d5a0_';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), first_name, true from public.clients where id::text like '_0000000-0000-0000-0000-0000000d5a0_';
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select replace(id::text, '10000000-', '30000000-')::uuid, id, now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done' from public.clients where id::text like '_0000000-0000-0000-0000-0000000d5a0_';
insert into public.appointment_items (appointment_id, pet_id, description)
select id, replace(id::text, '30000000-', '20000000-')::uuid, 'Small Full Service Grooming' from public.appointments where id::text like '30000000-0000-0000-0000-0000000d5a0_';

-- A clear week about a month out: another client's visits either side of a 75-minute gap, and the DaySmart visit (90 minutes).
create temp table dd as select g::date as d, row_number() over (order by g) as n from generate_series(current_date + 25, current_date + 50, interval '1 day') g
 where extract(isodow from g) between 1 and 4
   and not exists (select 1 from public.appointments a where a.status = 'booked' and private.local_date(a.starts_at) = g::date)
   and not exists (select 1 from public.closed_days c where g::date = c.day) limit 2;
grant select on dd to anon;
create temp table seed (id uuid, c uuid, pet uuid, st timestamptz, mins integer, what text, price numeric);
insert into seed select '30000000-0000-0000-0000-0000000d5b01', '10000000-0000-0000-0000-0000000d5a02', '20000000-0000-0000-0000-0000000d5a02', (d + time '10:00') at time zone 'America/Toronto', 60, 'Small Full Service Grooming', 88 from dd where n = 1;
insert into seed select '30000000-0000-0000-0000-0000000d5b02', '10000000-0000-0000-0000-0000000d5a02', '20000000-0000-0000-0000-0000000d5a02', (d + time '12:15') at time zone 'America/Toronto', 60, 'Small Full Service Grooming', 88 from dd where n = 1;
insert into seed select '30000000-0000-0000-0000-0000000d5b03', '10000000-0000-0000-0000-0000000d5a01', '20000000-0000-0000-0000-0000000d5a01', (d + time '11:00') at time zone 'America/Toronto', 90, 'Small  Full Service Grooming', 93 from dd where n = 2;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) select id, c, st, st + make_interval(mins => mins), 'booked', false from seed;
insert into public.appointment_staff (appointment_id, staff_id) select id, '00000000-0000-0000-0000-00000000000e' from seed;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) select id, pet, what, price from seed;

select pg_temp.check('DM1: a DaySmart line stands for a menu service of the same kind of pet, whatever its spacing',
  (select name = 'Haircut Coat, up to 20 lb' from public.services where id = private.daysmart_service('20000000-0000-0000-0000-0000000d5a01', 'Small  Full Service Grooming'))
  and (select name = 'Monthly Nail Trim Program' from public.services where id = private.daysmart_service('20000000-0000-0000-0000-0000000d5a03', 'Feline Nail Trim Program'))
  and private.daysmart_service('20000000-0000-0000-0000-0000000d5a01', 'Long Haired Feline Full Service') is null
  and private.daysmart_service('20000000-0000-0000-0000-0000000d5a01', 'Appointment') is null);

create temp table r (k text, v jsonb); grant all on r to anon;
set local role anon;
insert into r select 'opts', public.site_move_options('DAYSMART01', '30000000-0000-0000-0000-0000000d5b03');
insert into r select 'other', public.site_move_options('DAYSMART02', '30000000-0000-0000-0000-0000000d5b03');
insert into r select 'times', public.site_available_flagged('DAYSMART01', '20000000-0000-0000-0000-0000000d5a01', (select (v -> 'service' ->> 'id')::uuid from r where k = 'opts'),
  (select d from dd where n = 1), 1, false, '30000000-0000-0000-0000-0000000d5b03');
reset role;
select pg_temp.check('DM2: Move opens for a DaySmart visit, with its own name and price',
  (select (v ->> 'ok')::boolean and (v ->> 'keepsPrice')::boolean and (v ->> 'price')::numeric = 93 and v -> 'service' ->> 'name' = 'Small Full Service Grooming' from r where k = 'opts'));
select pg_temp.check('DM3: another client still cannot open it', (select v ->> 'error' = 'noappointment' from r where k = 'other'));
select pg_temp.check('DM4: times are shown, and never the 75-minute gap (the visit is 90 minutes)',
  (select jsonb_array_length(v -> 'days' -> 0 -> 'times') > 0 and not (v -> 'days' -> 0 -> 'times') @> to_jsonb((select d from dd where n = 1)::text || 'T11:00') from r where k = 'times'));
select pg_temp.check('DM5: the estimate shown is the visit''s own price', (select (v -> 'days' -> 0 ->> 'estimate')::numeric = 93 from r where k = 'times'));
set local role anon;
insert into r select 'move', public.site_move(jsonb_build_object('code', 'DAYSMART01', 'ticket', '30000000-0000-0000-0000-0000000d5b03', 'start', (select v -> 'days' -> 0 -> 'times' ->> 0 from r where k = 'times')));
reset role;
select pg_temp.check('DM6: it moves to the time that was shown', (select (v ->> 'ok')::boolean and (v ->> 'fee')::numeric = 0 from r where k = 'move')
  and (select to_char(starts_at at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') from public.appointments where id = '30000000-0000-0000-0000-0000000d5b03') = (select v -> 'days' -> 0 -> 'times' ->> 0 from r where k = 'times'));
select pg_temp.check('DM7: price, wording, length and the empty menu link are all as before',
  (select i.quoted_price = 93 and i.description = 'Small  Full Service Grooming' and i.service_id is null and i.price_rule is null and a.ends_at - a.starts_at = interval '90 minutes'
     from public.appointment_items i join public.appointments a on a.id = i.appointment_id where a.id = '30000000-0000-0000-0000-0000000d5b03'));
update public.appointment_items set description = 'Appointment' where appointment_id = '30000000-0000-0000-0000-0000000d5b03';
select pg_temp.check('DM8: a placeholder line still asks the client to call', public.site_move_options('DAYSMART01', '30000000-0000-0000-0000-0000000d5b03') ->> 'error' = 'call');
rollback;
