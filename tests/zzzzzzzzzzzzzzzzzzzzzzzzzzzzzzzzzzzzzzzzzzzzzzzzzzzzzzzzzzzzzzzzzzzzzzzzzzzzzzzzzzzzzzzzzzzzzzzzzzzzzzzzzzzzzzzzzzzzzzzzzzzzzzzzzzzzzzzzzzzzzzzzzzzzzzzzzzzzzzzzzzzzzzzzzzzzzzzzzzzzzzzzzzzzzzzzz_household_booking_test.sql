-- Tests: household booking (Dec 20): pick every pet, then one time; same groomer = one visit back to back.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-000000001a01', 'TEST House', '905-555-0181', 'house@example.com', '1 Main St, Holland Landing ON L9N 1A1', 'Sam 905-555-0100', 'HOUSE12345');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-000000001a01', '10000000-0000-0000-0000-000000001a01', 'TEST One', 'dog', 'Beagle', 15, '3 years'),
  ('20000000-0000-0000-0000-000000001a02', '10000000-0000-0000-0000-000000001a01', 'TEST Two', 'dog', 'Beagle', 16, '4 years'),
  ('20000000-0000-0000-0000-000000001a03', '10000000-0000-0000-0000-000000001a01', 'TEST Three', 'cat', 'DSH', 9, '5 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values
  ('20000000-0000-0000-0000-000000001a01', 'HLAH', 'vaccinated'), ('20000000-0000-0000-0000-000000001a02', 'HLAH', 'vaccinated'),
  ('20000000-0000-0000-0000-000000001a03', 'HLAH', 'vaccinated');
-- All three were in a month ago, so they're known pets (new pets only get a last spot).
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-000000001a01', '10000000-0000-0000-0000-000000001a01', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000001a01', p, s.id, s.name, s.base_price
  from unnest(array['20000000-0000-0000-0000-000000001a01', '20000000-0000-0000-0000-000000001a02']::uuid[]) p, public.services s where s.name = 'Nail Trim, single';
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000001a01', '20000000-0000-0000-0000-000000001a03', s.id, s.name, s.base_price from public.services s where s.name = 'Nail Trim, single';
set session_replication_role = origin;
update public.booking_rules set active = false where key = 'condense_days';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
create temp table hsvc as select id from public.services where name = 'Nail Trim, single';
create temp table hres (k text, r jsonb);
grant select, insert on hsvc, hres to anon;
set role anon;
select public.site_checkin('{"code":"HOUSE12345","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],"signedAs":"House","privacy":true}');
create or replace function pg_temp.dogs() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('pet', '20000000-0000-0000-0000-000000001a01', 'service', (select id from hsvc)),
                           jsonb_build_object('pet', '20000000-0000-0000-0000-000000001a02', 'service', (select id from hsvc))) $$;
insert into hres select 'one', public.site_household_times(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs() -> 0 || '[]'::jsonb));
insert into hres select 'dup', public.site_household_times(jsonb_build_object('code', 'HOUSE12345', 'pets',
  jsonb_build_array(pg_temp.dogs() -> 0, pg_temp.dogs() -> 0)));
-- Look 4 weeks ahead: other tests book relative to the clock.
create temp table hpick as select d ->> 'date' as day, d -> 'times' ->> 0 as t
  from generate_series(1, 22, 7) w,
       jsonb_array_elements(public.site_household_times(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs(), 'from', current_date + w)) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 order by d ->> 'date' limit 1;
insert into hres select 'times', public.site_household_times(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs(), 'from', current_date + 1, 'days', 1));
insert into hres select 'notoffered', public.site_book_household(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs(),
  'start', (select day from hpick) || 'T03:00'));
insert into hres select 'book', public.site_book_household(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs(), 'start', (select t from hpick)));
insert into hres select 'again', public.site_book_household(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.dogs(), 'start', (select t from hpick)));
reset role;
select pg_temp.check('HB a: one pet, or the same pet twice, is not a household booking',
  (select r ->> 'error' = 'bad' from hres where k = 'one') and (select r ->> 'error' = 'bad' from hres where k = 'dup'));
select pg_temp.check('HB b: times come back with each pet''s groomer and estimate, and a total',
  (select (r ->> 'ok')::boolean and jsonb_array_length(r -> 'pets') = 2 and r -> 'pets' -> 0 ->> 'groomer' is not null
          and (r ->> 'estimate')::numeric = (r -> 'pets' -> 0 ->> 'estimate')::numeric + (r -> 'pets' -> 1 ->> 'estimate')::numeric from hres where k = 'times'));
select pg_temp.check('HB c: there is a household time for two dogs in the next 4 weeks', (select count(*) = 1 from hpick));
select pg_temp.check('HB d: a time that isn''t offered is refused', (select r ->> 'error' = 'taken' from hres where k = 'notoffered'));
select pg_temp.check('HB e: two dogs with one groomer = ONE visit, back to back, both pets on it',
  (select (r ->> 'ok')::boolean and (r ->> 'visits')::int = 1 and r ->> 'status' = 'booked' from hres where k = 'book')
  and (select count(*) = 1 from public.appointments where client_id = '10000000-0000-0000-0000-000000001a01' and status = 'booked')
  and (select count(*) = 2 and count(distinct i.pet_id) = 2
              and max(extract(epoch from (a.ends_at - a.starts_at)) / 60) = sum(i.planned_minutes)
         from public.appointments a join public.appointment_items i on i.appointment_id = a.id
        where a.client_id = '10000000-0000-0000-0000-000000001a01' and a.status = 'booked'));
select pg_temp.check('HB f: one booking text and one request naming both pets',
  (select count(*) = 1 from public.messages m join public.appointments a on a.id = m.appointment_id
    where a.client_id = '10000000-0000-0000-0000-000000001a01' and a.status = 'booked')
  and (select count(*) = 1 and bool_and(details ->> 'pet' like '%TEST One%' and details ->> 'pet' like '%TEST Two%' and (details ->> 'household')::boolean)
         from public.requests where client_id = '10000000-0000-0000-0000-000000001a01' and kind = 'appointment'));
select pg_temp.check('HB g: the same time again is refused, and nothing half-booked is left',
  (select (r ->> 'ok')::boolean is not true from hres where k = 'again')
  and (select count(*) = 1 from public.appointments where client_id = '10000000-0000-0000-0000-000000001a01' and status = 'booked'));

-- A dog and a cat: different groomers, same start, one visit each (so each groomer's share stays right).
set role anon;
create or replace function pg_temp.mixed() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('pet', '20000000-0000-0000-0000-000000001a01', 'service', (select id from hsvc)),
                           jsonb_build_object('pet', '20000000-0000-0000-0000-000000001a03', 'service', (select id from hsvc))) $$;
-- Make Shauntra's day a working day: a neighbour's cat visit ends right when the dog's first time starts (3+ weeks out).
create temp table dpick as select d ->> 'date' as day, d -> 'times' ->> 0 as t
  from generate_series(22, 50, 7) w,
       jsonb_array_elements(public.site_available('HOUSE12345', '20000000-0000-0000-0000-000000001a01', (select id from hsvc), current_date + w, 7) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 and extract(dow from (d ->> 'date')::date) between 1 and 6 order by d ->> 'date' limit 1;
reset role;
set session_replication_role = replica;
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-000000001a09', 'TEST Neighbour', '905-555-0189', 'NEIGH12345');
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-000000001a09', '10000000-0000-0000-0000-000000001a09',
       (t::timestamp - interval '1 hour') at time zone 'America/Toronto', t::timestamp at time zone 'America/Toronto', 'booked' from dpick;
insert into public.appointment_staff (appointment_id, staff_id)
select '30000000-0000-0000-0000-000000001a09', id from public.staff where display_name = 'Shauntra' and exists (select 1 from dpick);
set session_replication_role = origin;
set role anon;
create temp table mpick as select d ->> 'date' as day, d -> 'times' ->> 0 as t
  from dpick, jsonb_array_elements(public.site_household_times(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.mixed(), 'from', dpick.day, 'days', 1)) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 limit 1;
insert into hres select 'mixed', public.site_book_household(jsonb_build_object('code', 'HOUSE12345', 'pets', pg_temp.mixed(), 'start', (select t from mpick)))
 where exists (select 1 from mpick);
reset role;
select pg_temp.check('HB h: a dog and a cat start at the same time as two visits, one per groomer',
  exists (select 1 from mpick) and (
    (select (r ->> 'ok')::boolean and (r ->> 'visits')::int = 2 from hres where k = 'mixed')
    and (select count(*) = 2 and count(distinct starts_at) = 1 and count(*) filter (where notes like '%Same trip as%') = 1
           from public.appointments where client_id = '10000000-0000-0000-0000-000000001a01' and status = 'booked'
            and starts_at = ((select t from mpick)::timestamp at time zone 'America/Toronto'))));
select pg_temp.check('HB i: visitors cannot call the household helpers directly',
  not has_function_privilege('anon', 'private.household_starts(jsonb, date)', 'execute')
  and has_function_privilege('anon', 'public.site_book_household(jsonb)', 'execute'));

update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
update public.booking_rules set active = true where key = 'condense_days';
