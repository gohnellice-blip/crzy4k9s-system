-- Tests: the booking menu (paste-in 109).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = to_jsonb('instant_on_plan'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000109a01', 'TEST Menu', '905-555-1091', 'm@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'MENUYY1091');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000109a01', '10000000-0000-0000-0000-000000109a01', 'NewDog', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000109a02', '10000000-0000-0000-0000-000000109a01', 'NewCat', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-000000109a03', '10000000-0000-0000-0000-000000109a01', 'KnownCat', 'cat', 'Tabby', 10, '3 years', 'short_hair');
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-000000109a01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select '10000000-0000-0000-0000-000000109a01', private.current_policy_version(), private.required_policies(), 'Test', true;
-- KnownCat had a combing visit 30 days ago.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000109b01', '10000000-0000-0000-0000-000000109a01', now() - interval '30 days', now() - interval '30 days' + interval '20 minutes', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000109b01', '20000000-0000-0000-0000-000000109a03', id, name, 20 from public.services where name = 'Feline Combing and Deshedding';
set session_replication_role = origin;

select pg_temp.check('109a: the single services (8 brushing/matting + 6 from 112) are marked À la carte',
  (select count(*) = 14 from public.services where visit_type = 'alacarte'));
set role anon;
create temp table r109 as select
  public.site_recommend(jsonb_build_object('code', 'MENUYY1091', 'pet', '20000000-0000-0000-0000-000000109a01', 'want', 'brush')) dog_brush,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1091', 'pet', '20000000-0000-0000-0000-000000109a02', 'want', 'spot')) cat_spot,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1091', 'pet', '20000000-0000-0000-0000-000000109a03', 'want', 'same')) cat_same,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1091', 'pet', '20000000-0000-0000-0000-000000109a01', 'want', 'spot', 'concerns', jsonb_build_array('matting'))) dog_matted,
  public.site_recommend(jsonb_build_object('code', 'MENUYY1091', 'pet', '20000000-0000-0000-0000-000000109a01', 'want', 'ebb')) dog_ebb,
  public.site_booking_options('MENUYY1091') opts;
reset role;
select pg_temp.check('109b: À la carte for a new-to-us dog: Brushing / Combing, starting at $15, last spot of the day (books instantly)',
  (select dog_brush -> 'service' ->> 'name' = 'Brushing / Combing' and (dog_brush -> 'service' ->> 'price')::numeric = 15
          and dog_brush ->> 'rule' = 'end_of_day' and (dog_brush ->> 'instant')::boolean from r109));
select pg_temp.check('109c: À la carte for a new-to-us cat: Feline Small Area Matting Removal ($60), a request',
  (select cat_spot -> 'service' ->> 'name' = 'Feline Small Area Matting Removal' and (cat_spot -> 'service' ->> 'price')::numeric = 60
          and cat_spot ->> 'rule' = 'request' and not (cat_spot ->> 'instant')::boolean from r109));
select pg_temp.check('109d: "Same as last time" works for À la carte: a known cat gets Feline Combing and Deshedding, instantly',
  (select cat_same -> 'service' ->> 'name' = 'Feline Combing and Deshedding' and (cat_same ->> 'instant')::boolean from r109)
  and (select bool_or(p ->> 'lastService' = 'Feline Combing and Deshedding') from r109, jsonb_array_elements(opts -> 'pets') p));
select pg_temp.check('109e: À la carte + "more than a small area is matted": still bookable, Full service suggested, not a flag',
  (select (dog_matted ->> 'suggestFull')::boolean and jsonb_array_length(dog_matted -> 'flags') = 0 and dog_matted ->> 'outcome' = 'book' from r109));
select pg_temp.check('109f: a small short-coat dog asking for Everything but the bath ($99) is told Full service may suit better ($65.99)',
  (select (dog_ebb -> 'cheaperFull' ->> 'price')::numeric = 65.99 and dog_ebb -> 'cheaperFull' ->> 'name' = 'Short Coat, up to 20 lb'
          and (dog_ebb -> 'service' ->> 'price')::numeric = 99 from r109));
select pg_temp.check('109g: the Price check text ends with the new line',
  private.price_check_text('Sam', 'Pip', current_date + 10, 4, current_date + 5, 32, 59) like '%Reply to let us know what works best for you, or with any questions.');
