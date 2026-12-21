-- Tests: client check-in (missing details, policies) through the personal link.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-0000000000f1', 'Checkin', '905-555-0199', 'CHECKIN234');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000000f1', '10000000-0000-0000-0000-0000000000f1', 'Fido', 'dog');
set role anon;
select pg_temp.check('a new link needs email, address, emergency contact, and the pet''s breed, weight, age, vet and rabies',
  (select n -> 'client_missing' = '["email", "address", "emergency_contact"]' and n -> 'pets' -> 0 -> 'missing' = '["breed", "weight", "age", "vet", "rabies"]'
     and (n ->> 'policies_needed')::boolean from (select public.site_needs('CHECKIN234') n) x));
select pg_temp.check('a wrong code gets nothing', (select public.site_needs('WRONGCODE1') ->> 'ok') = 'false');
select pg_temp.check('a bad email is refused',
  (select public.site_checkin('{"code":"CHECKIN234","kind":"profile","email":"nope"}') ->> 'error') = 'email');
select public.site_checkin(jsonb_build_object('code', 'CHECKIN234', 'kind', 'profile', 'email', 'a@b.ca', 'address', '1 Main St, Holland Landing ON L9N 1A1', 'emergencyContact', 'Sam 905-555-0100',
  'pets', jsonb_build_array(jsonb_build_object('id', '20000000-0000-0000-0000-0000000000f1', 'breed', 'Beagle', 'weight', '18', 'ageYears', '4', 'vet', 'HLAH', 'rabies', 'yes'))));
select pg_temp.check('details saved: nothing missing any more',
  (select jsonb_array_length(n -> 'pets') = 0 and jsonb_array_length(n -> 'client_missing') = 0 from (select public.site_needs('CHECKIN234') n) x));
select pg_temp.check('another household''s pet can''t be changed',
  (select (public.site_checkin(jsonb_build_object('code', 'CHECKIN234', 'kind', 'profile',
     'pets', jsonb_build_array(jsonb_build_object('id', '20000000-0000-0000-0000-0000000000d1', 'weight', '99')))) ->> 'ok') = 'true'));
select pg_temp.check('policies must all be ticked',
  (select public.site_checkin('{"code":"CHECKIN234","kind":"agree","policies":["Cancellation"],"signedAs":"Checkin","privacy":true}') ->> 'error') = 'policies');
select public.site_checkin('{"code":"CHECKIN234","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],"signedAs":"Checkin","privacy":true}');
select pg_temp.check('after agreeing, policies are no longer needed',
  (select (public.site_needs('CHECKIN234') ->> 'policies_needed')::boolean = false));
reset role;
select pg_temp.check('the other household''s pet weight was not touched',
  (select weight_lbs is distinct from 99 from public.pets where id = '20000000-0000-0000-0000-0000000000d1'));
update public.app_settings set value = to_jsonb('Policies v9 test'::text) where key = 'policy_version';
select pg_temp.check('a new policy version asks everyone again',
  (select (public.site_needs('CHECKIN234') ->> 'policies_needed')::boolean));
update public.app_settings set value = to_jsonb('Policies v2 - 2026-12-03'::text) where key = 'policy_version';
reset role;
select pg_temp.check('check-in saved the address and rabies',
  (select address = '1 Main St, Holland Landing ON L9N 1A1' from public.clients where id = '10000000-0000-0000-0000-0000000000f1')
  and (select rabies_status = 'vaccinated' from public.pet_health where pet_id = '20000000-0000-0000-0000-0000000000f1'));
