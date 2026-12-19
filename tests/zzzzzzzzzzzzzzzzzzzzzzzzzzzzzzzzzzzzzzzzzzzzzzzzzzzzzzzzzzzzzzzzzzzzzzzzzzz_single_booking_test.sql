create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = to_jsonb('instant_on_plan'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000112a01', 'TEST Single', '905-555-1121', 'm@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'MENUYY1121');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000112a01', '10000000-0000-0000-0000-000000112a01', 'NewDog', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000112a02', '10000000-0000-0000-0000-000000112a01', 'NewCat', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-000000112a03', '10000000-0000-0000-0000-000000112a01', 'KnownCat', 'cat', 'Tabby', 10, '3 years', 'short_hair');
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-000000112a01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select '10000000-0000-0000-0000-000000112a01', private.current_policy_version(), private.required_policies(), 'Test', true;
-- KnownCat had a combing visit 30 days ago.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000112b01', '10000000-0000-0000-0000-000000112a01', now() - interval '30 days', now() - interval '30 days' + interval '20 minutes', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000112b01', '20000000-0000-0000-0000-000000112a03', id, name, 20 from public.services where name = 'Feline Combing and Deshedding';
set session_replication_role = origin;
set role anon;
create temp table r112 as select
  public.site_recommend(jsonb_build_object('code', 'MENUYY1121', 'pet', '20000000-0000-0000-0000-000000112a01', 'want', 'paw')) dog_paw,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1121', 'pet', '20000000-0000-0000-0000-000000112a02', 'want', 'eyetrim')) cat_eye,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1121', 'pet', '20000000-0000-0000-0000-000000112a03', 'want', 'ears')) cat_ears;
reset role;
select pg_temp.check('112b: new dog books a paw tidy, last spot of the day', (select dog_paw -> 'service' ->> 'name' = 'Impawfect Paw Tidy' and dog_paw ->> 'rule' = 'end_of_day' from r112));
select pg_temp.check('112c: new cat eye trim is a request', (select cat_eye -> 'service' ->> 'name' = 'Eye Trim' and cat_eye ->> 'rule' = 'request' from r112));
select pg_temp.check('112d: known cat books ear cleaning instantly', (select cat_ears ->> 'rule' = 'instant' from r112));
select pg_temp.check('112e: every bookable single service has a groomer for each species it covers',
  not exists (select 1 from public.services s cross join (values ('dog'), ('cat')) x(sp)
               where s.visit_type = 'alacarte' and s.online_bookable and s.species in (x.sp, 'any')
                 and not exists (select 1 from private.groomers_for(s.id, x.sp))));
select pg_temp.check('112f: open times are offered for a paw tidy',
  (select public.site_available('MENUYY1121', '20000000-0000-0000-0000-000000112a03',
     (select id from public.services where name = 'Impawfect Paw Tidy'), current_date + 1, 21)::text ~ '[0-9]{2}:[0-9]{2}'));
