-- Tests: my details, visits & balance, same as last time, earlier time, pet gone.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000000d9', 'Acct', '905-555-0190', 'acct@x.ca', '3 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'ACCOUNT234');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-0000000000d9', '10000000-0000-0000-0000-0000000000d9', 'Rufus', 'dog', 'Shih Tzu', 18, '5 years', 'full'),
  ('20000000-0000-0000-0000-0000000000da', '10000000-0000-0000-0000-0000000000d9', 'Old Tom', 'cat', 'DSH', 10, '18 years', null);
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-0000000000d9';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000000d9', private.current_policy_version(), private.required_policies(), 'Acct', true);
-- A past visit: Full Service up to 20 lb, paid $120.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000000d9', '10000000-0000-0000-0000-0000000000d9', now() - interval '30 days', now() - interval '30 days' + interval '2 hours', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, final_price)
select '30000000-0000-0000-0000-0000000000d9', '20000000-0000-0000-0000-0000000000d9', id, name, 109.99, 120 from public.services where name = 'Haircut Coat, up to 20 lb';
insert into public.payments (appointment_id, client_id, amount, method) values ('30000000-0000-0000-0000-0000000000d9', '10000000-0000-0000-0000-0000000000d9', 120, 'debit');
insert into public.balances (client_id, kind, amount, reason) values ('10000000-0000-0000-0000-0000000000d9', 'cancellation_fee', 55, 'Less than 48 hours notice');
set role anon;
select pg_temp.check('my details: what we have on file, with pets',
  (select r ->> 'address' = '3 Main St, Holland Landing ON L9N 1A1' and jsonb_array_length(r -> 'pets') = 2 from (select public.site_profile('ACCOUNT234') r) x));
select pg_temp.check('updating details: a bad phone is refused',
  (select public.site_update_profile('{"code":"ACCOUNT234","phone":"12"}') ->> 'error') = 'phone');
select public.site_update_profile('{"code":"ACCOUNT234","phone":"905 555 0191","pets":[{"id":"20000000-0000-0000-0000-0000000000d9","weight":"24"}]}');
reset role;
select pg_temp.check('updating details: saved, and staff get a note of what changed',
  (select phone = '905-555-0191' from public.clients where id = '10000000-0000-0000-0000-0000000000d9')
  and (select weight_lbs = 24 from public.pets where id = '20000000-0000-0000-0000-0000000000d9')
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000d9' and details ->> 'notes' like 'Updated their details online: phone; Rufus (weight)%'));
set role anon;
select pg_temp.check('visit history shows the visit, the service and what was paid',
  (select r -> 'visits' -> 0 -> 'items' -> 0 ->> 'service' = 'Haircut Coat, up to 20 lb' and (r -> 'visits' -> 0 ->> 'paid')::numeric = 120
     from (select public.site_history('ACCOUNT234') r) x));
select pg_temp.check('open balance shows (late cancellation fee $55)',
  (select (r ->> 'balance')::numeric = 55 and r -> 'balanceItems' -> 0 ->> 'what' = 'Late cancellation fee' from (select public.site_history('ACCOUNT234') r) x));
select pg_temp.check('booking options name last time''s service',
  (select p ->> 'lastService' = 'Haircut Coat, up to 20 lb' from jsonb_array_elements(public.site_booking_options('ACCOUNT234') -> 'pets') p where p ->> 'name' = 'Rufus'));
select pg_temp.check('same as last time, but Rufus now weighs 24 lb → Full Service up to 30 lb',
  (select r -> 'service' ->> 'name' = 'Haircut Coat, up to 30 lb'
     from (select public.site_recommend('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000d9","want":"same","concerns":[]}') r) x));
select pg_temp.check('same as last time with matting: bookable, flagged',
  (select r -> 'flags' ? 'matting'
     from (select public.site_recommend('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000d9","want":"same","concerns":["matting"]}') r) x));
select pg_temp.check('no last time on record → asks the questions instead',
  (select public.site_recommend('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000da","want":"same"}') ->> 'error') = 'nosame');
create temp table rs as select public.site_recommend('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000d9","want":"same","concerns":[]}') r;
create temp table sl as select d -> 'times' ->> 0 as t
  from jsonb_array_elements(public.site_available('ACCOUNT234', '20000000-0000-0000-0000-0000000000d9', (select (r -> 'service' ->> 'id')::uuid from rs), current_date + 1, 7) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 limit 1;
select public.site_book(jsonb_build_object('code', 'ACCOUNT234', 'pet', '20000000-0000-0000-0000-0000000000d9',
  'service', (select r -> 'service' ->> 'id' from rs), 'start', (select t from sl), 'earlier', true, 'feesOk', true));
reset role;
select pg_temp.check('"tell me if an earlier time opens" reaches staff',
  (select details ->> 'earlier' like 'Yes%' from public.requests where client_id = '10000000-0000-0000-0000-0000000000d9' and kind = 'appointment'));
set role anon;
select pg_temp.check('another client''s pet can''t be marked as gone',
  (select public.site_pet_gone('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000b7","reason":"passed_away"}') ->> 'error') = 'pet');
select public.site_pet_gone('{"code":"ACCOUNT234","pet":"20000000-0000-0000-0000-0000000000da","reason":"passed_away"}');
select pg_temp.check('a pet who has passed stops showing for booking and check-in',
  (select not exists (select 1 from jsonb_array_elements(public.site_booking_options('ACCOUNT234') -> 'pets') p where p ->> 'name' = 'Old Tom')));
reset role;
select pg_temp.check('staff get a gentle note, and the pet is marked passed away',
  (select status = 'passed_away' from public.pets where id = '20000000-0000-0000-0000-0000000000da')
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000d9' and details ->> 'notes' like 'Old Tom has passed away%'));
