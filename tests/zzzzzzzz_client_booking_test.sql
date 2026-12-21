-- Tests: smart client booking from the personal link.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000000b7', 'Booker', '905-555-0177', 'b@b.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam 905-555-0100', 'BOOKER2345');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000b7', '10000000-0000-0000-0000-0000000000b7', 'Bo', 'dog', 'Beagle', 15, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-0000000000b7', 'HLAH', 'vaccinated');
-- 110: Bo was groomed here a month ago, so the times don't depend on other tests' bookings (new pets only get a last spot).
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-0000000000b7', '10000000-0000-0000-0000-0000000000b7', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-0000000000b7', '20000000-0000-0000-0000-0000000000b7', id, name, base_price from public.services where name = 'Haircut Coat, up to 20 lb';
set session_replication_role = origin;
create temp table svc as select id from public.services where name = 'Haircut Coat, up to 20 lb';
update public.services set online_bookable = true where id = (select id from svc);
reset role;
update public.booking_rules set active = false where key = 'condense_days';  -- (paste-in 85; back on at the end)
grant select on svc to anon;
set role anon;
select pg_temp.check('booking waits until policies are agreed',
  (select public.site_booking_options('BOOKER2345') ->> 'error') = 'checkin');
select public.site_checkin('{"code":"BOOKER2345","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],"signedAs":"Booker","privacy":true}');
select pg_temp.check('the dog gets dog services that fit its weight',
  (select exists (select 1 from jsonb_array_elements(public.site_booking_options('BOOKER2345') -> 'pets' -> 0 -> 'services') s where s ->> 'name' = 'Haircut Coat, up to 20 lb')));
grant select on svc to anon;
create temp table days as select public.site_available('BOOKER2345', '20000000-0000-0000-0000-0000000000b7', (select id from svc), current_date + 1, 7) r;
select pg_temp.check('open times come back day by day',
  (select (r ->> 'ok')::boolean and jsonb_array_length(r -> 'days') = 7 from days));
-- Look 4 weeks ahead (110): other tests book relative to the clock, so one week can be full at some hours of the day.
create temp table pick as select d ->> 'date' as day, d -> 'times' ->> 0 as t
  from generate_series(1, 22, 7) w, jsonb_array_elements(public.site_available('BOOKER2345', '20000000-0000-0000-0000-0000000000b7', (select id from svc), current_date + w, 7) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 order by d ->> 'date' limit 1;
select pg_temp.check('there is at least one open time in the next 4 weeks', (select count(*) = 1 from pick));
create temp table res as select public.site_book(jsonb_build_object('code', 'BOOKER2345', 'pet', '20000000-0000-0000-0000-0000000000b7',
  'service', (select id from svc), 'start', (select t from pick))) r;
select pg_temp.check('with "approve" mode it is a request, waiting for Ellice', (select r ->> 'status' = 'requested' from res));
select pg_temp.check('a time that isn''t offered is refused',
  (select public.site_book(jsonb_build_object('code', 'BOOKER2345', 'pet', '20000000-0000-0000-0000-0000000000b7',
     'service', (select id from svc), 'start', (select day from pick) || 'T03:00')) ->> 'error') = 'taken');
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.answer_client_booking((select id from public.requests where client_id = '10000000-0000-0000-0000-0000000000b7' and kind = 'appointment'), true, 'See you then!');
select pg_temp.check('Ellice approves: it is booked and the client sees her message',
  (select a.status = 'booked' from public.appointments a where a.client_id = '10000000-0000-0000-0000-0000000000b7' and a.starts_at > now())
  and (select status = 'approved' and message_to_client = 'See you then!' from public.requests where client_id = '10000000-0000-0000-0000-0000000000b7'));
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
-- Instant only once the pet has been seen: count the approved visit as done.
update public.appointments set status = 'done' where client_id = '10000000-0000-0000-0000-0000000000b7';
set role anon;
-- 105: the times a pet sees change once it's known (no longer last-spot only), so look again.
create temp table days2 as select public.site_available('BOOKER2345', '20000000-0000-0000-0000-0000000000b7', (select id from svc), current_date + 1, 7) r;
create temp table res2 as select public.site_book(jsonb_build_object('code', 'BOOKER2345', 'pet', '20000000-0000-0000-0000-0000000000b7',
  'service', (select id from svc), 'start', (select d -> 'times' ->> 0 from days2, jsonb_array_elements(r -> 'days') d
                                             where jsonb_array_length(d -> 'times') > 0 and d ->> 'date' > (select day from pick) limit 1))) r;
select pg_temp.check('with "instant" mode it books straight away', (select r ->> 'status' = 'booked' from res2));
reset role;
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
update public.booking_rules set active = true where key = 'condense_days';
