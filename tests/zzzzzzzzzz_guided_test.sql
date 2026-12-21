-- Tests: checked details, guided booking questions, add a pet, call me.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-0000000000e9', 'Guide', '123', 'GUIDED2345');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000e9', '10000000-0000-0000-0000-0000000000e9', 'Gus', 'dog', 'Shih Tzu', 14, '4 years'),
  ('20000000-0000-0000-0000-0000000000ed', '10000000-0000-0000-0000-0000000000e9', 'Duke', 'dog', 'Lab', 60, 'OVER 13 YEARS'),
  ('20000000-0000-0000-0000-0000000000ee', '10000000-0000-0000-0000-0000000000e9', 'Ace', 'dog', 'Lab', 20, '6 MONTHS - 8 YEARS'),
  ('20000000-0000-0000-0000-0000000000ea', '10000000-0000-0000-0000-0000000000e9', 'Bigs', 'dog', 'Bernese', 90, '3 years'),
  ('20000000-0000-0000-0000-0000000000eb', '10000000-0000-0000-0000-0000000000e9', 'Pip', 'dog', 'Poodle', 6, '4 months'),
  ('20000000-0000-0000-0000-0000000000ec', '10000000-0000-0000-0000-0000000000e9', 'Mia', 'cat', 'Persian', 9, '15 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-0000000000e9';
set role anon;

-- Phone numbers are checked.
select pg_temp.check('a made-up phone number on file is asked for again',
  (select public.site_needs('GUIDED2345') -> 'client_missing' ? 'phone'));
select pg_temp.check('a 7-digit phone is refused',
  (select public.site_checkin('{"code":"GUIDED2345","kind":"profile","phone":"555-0123"}') ->> 'error') = 'phone');
select pg_temp.check('an emergency contact with a bad phone is refused',
  (select public.site_checkin('{"code":"GUIDED2345","kind":"profile","phone":"9055550111","emergencyName":"Sam","emergencyPhone":"12"}') ->> 'error') = 'emergency_phone');
reset role;
select pg_temp.check('a refused form saves nothing (phone still the old one)',
  (select phone = '123' from public.clients where id = '10000000-0000-0000-0000-0000000000e9'));
set role anon;
select public.site_checkin('{"code":"GUIDED2345","kind":"profile","phone":"+1 (905) 555-0111","email":"g@g.ca","address":"2 Main St, Holland Landing ON L9N 1A1","emergencyName":"Sam Smith","emergencyPhone":"905.555.0100"}');
reset role;
select pg_temp.check('good numbers are saved neatly',
  (select phone = '905-555-0111' and alternate_contact = 'Sam Smith, 905-555-0100' from public.clients where id = '10000000-0000-0000-0000-0000000000e9'));
set role anon;
select public.site_checkin('{"code":"GUIDED2345","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],"signedAs":"Guide","privacy":true}');
select pg_temp.check('check-in complete: booking opens',
  (select (public.site_booking_options('GUIDED2345') ->> 'ok')::boolean));

-- The questions pick the service.
create or replace function pg_temp.rec(extra jsonb) returns jsonb language sql as
  $$ select public.site_recommend(jsonb_build_object('code', 'GUIDED2345') || extra) $$;
select pg_temp.check('full groom, haircut coat, 14 lb → Full Service up to 20 lb',
  (select r -> 'service' ->> 'name' = 'Haircut Coat, up to 20 lb'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"full","coat":"full","lastGroom":"under2"}') r));
reset role;
select pg_temp.check('the coat answer is remembered on the pet',
  (select coat_type = 'full' from public.pets where id = '20000000-0000-0000-0000-0000000000e9'));
set role anon;
select pg_temp.check('bath & tidy, 14 lb → Bath and Tidy up to 20 lb',
  (select r -> 'service' ->> 'name' = 'Bath and Tidy, up to 20 lb'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"bath","coat":"full","lastGroom":"within12"}') r));
select pg_temp.check('nails with no recent nail visit → single nail trim',
  (select r -> 'service' ->> 'name' = 'Nail Trim, single' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"nails"}') r));
select pg_temp.check('everything but the bath, 14 lb dog → Extraordinaire up to 40 lb',
  (select r -> 'service' ->> 'name' = 'Everything but the bath, dog up to 40 lb' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"ebb"}') r));
select pg_temp.check('not sure + "freshen up" → bath & tidy',
  (select r -> 'service' ->> 'name' = 'Bath and Tidy, up to 20 lb'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"unsure","help":"fresh","coat":"full","lastGroom":"under2"}') r));
select pg_temp.check('4-month puppy asking for a groom → Puppy/Kitten Program up to 5 months',
  (select r -> 'service' ->> 'name' = 'Puppies & Kittens 2, up to 5 months'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000eb","want":"full","coat":"curly_dense"}') r));

-- Any doubt → a look first.
select pg_temp.check('matting → can still book; matting comes to us as a flag',
  (select r ->> 'outcome' = 'book' and r -> 'flags' ? 'matting'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"full","coat":"full","lastGroom":"under2","concerns":["matting"]}') r));
select pg_temp.check('skin concerns → can book nails, flagged for us',
  (select r ->> 'outcome' = 'book' and r -> 'flags' ? 'skin'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"nails","concerns":["skin"]}') r));
select pg_temp.check('dog over 50 lb → no online service yet, so a look first',
  (select r ->> 'outcome' = 'look' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ea","want":"bath","coat":"shedding","lastGroom":"under2"}') r));
select pg_temp.check('over 13 years → bookable, flagged senior',
  (select r -> 'flags' ? 'senior' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ec","want":"full","coat":"long_hair","lastGroom":"under2"}') r));
select pg_temp.check('104: new to us, last groom over 4 months → consult first',
  (select r ->> 'outcome' = 'look' and r -> 'reasons' ? 'long_new' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"full","coat":"full","lastGroom":"over4"}') r));
select pg_temp.check('"I''d rather talk to someone" → look first, free meet & greet and the $95 specialist consultation',
  (select r -> 'reasons' ? 'talk' and r -> 'consult' ->> 'name' = 'Meet & Greet, complimentary' and (r -> 'specialist' ->> 'price')::numeric = 95 and (r -> 'specialist' ->> 'minutes')::int = 45 from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"unsure","help":"talk"}') r));
select pg_temp.check('another household''s pet gets nothing',
  (select pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000b7","want":"nails"}') ->> 'error') = 'pet');

-- Add a pet.
select pg_temp.check('a new pet without rabies vaccination is not added',
  (select public.site_add_pet('{"code":"GUIDED2345","name":"Rex","species":"dog","breed":"Beagle","weight":"25","ageYears":"2","vet":"HLAH","rabies":"no"}') ->> 'error') = 'rabies');
select pg_temp.check('a new pet missing its weight is refused',
  (select public.site_add_pet('{"code":"GUIDED2345","name":"Rex","species":"dog","breed":"Beagle","ageYears":"2","vet":"HLAH","rabies":"yes"}') ->> 'error') = 'missing');
create temp table newpet as select public.site_add_pet('{"code":"GUIDED2345","name":"Rex","species":"dog","breed":"Beagle","weight":"25","ageYears":"2","vet":"HLAH","rabies":"yes"}') r;
select pg_temp.check('a complete new pet is added', (select (r ->> 'ok')::boolean and r -> 'pet' ->> 'name' = 'Rex' from newpet));
reset role;
select pg_temp.check('staff get a note about the new pet, and its vet is saved',
  (select exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000e9' and kind = 'other' and details ->> 'notes' like '%Rex%'))
  and (select vet_clinic = 'HLAH' and rabies_status = 'vaccinated' from public.pet_health where pet_id = (select (r -> 'pet' ->> 'id')::uuid from newpet)));
-- 104: a new-to-us pet booking nails only books instantly (it used to wait as a first visit).
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
grant select on newpet to anon;
set role anon;
create temp table nails as select pg_temp.rec(jsonb_build_object('pet', (select r -> 'pet' ->> 'id' from newpet), 'want', 'nails')) r;
create temp table slot as select d -> 'times' ->> 0 as t
  from jsonb_array_elements(public.site_available('GUIDED2345', (select (r -> 'pet' ->> 'id')::uuid from newpet),
         (select (r -> 'service' ->> 'id')::uuid from nails), current_date + 1, 7) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 limit 1;
create temp table first as select public.site_book(jsonb_build_object('code', 'GUIDED2345', 'pet', (select r -> 'pet' ->> 'id' from newpet),
  'service', (select r -> 'service' ->> 'id' from nails), 'start', (select t from slot), 'answers', 'Nails only · nothing new')) r;
select pg_temp.check('104: a new-to-us pet booking nails only books instantly',
  (select r ->> 'status' = 'booked' from first));
reset role;
select pg_temp.check('staff see the client''s answers on the request',
  (select details ->> 'answers' = 'Nails only · nothing new' and details ->> 'booked' = 'Booked instantly online'
     from public.requests where client_id = '10000000-0000-0000-0000-0000000000e9' and kind = 'appointment'));
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';

-- One-tap call request.
set role anon;
select public.site_call_me('{"code":"GUIDED2345","pet":"Gus","answers":"Full groom · matting"}');
select public.site_call_me('{"code":"GUIDED2345","pet":"Gus","answers":"Full groom · matting"}');
reset role;
select pg_temp.check('call request carries the answers and phone, and a double tap makes just one',
  (select count(*) = 1 and bool_and(details ->> 'answers' = 'Full groom · matting' and details ->> 'phone' = '905-555-0111')
     from public.requests where client_id = '10000000-0000-0000-0000-0000000000e9' and kind = 'callback'));

-- Intake age/weight ranges, rabies, "does not want" (step 21).
set role anon;
select pg_temp.check('"6 MONTHS - 8 YEARS" is an adult, not a puppy (gets a real groom, not the Program)',
  (select r -> 'service' ->> 'name' = 'Short Coat, up to 20 lb'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ee","want":"full","coat":"short","lastGroom":"under2"}') r));
select pg_temp.check('"OVER 13 YEARS" counts as a senior',
  (select r -> 'flags' ? 'senior' from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ed","want":"bath","coat":"short","lastGroom":"under2"}') r));
reset role;
update public.pet_health set rabies_status = 'not_vaccinated' where pet_id = '20000000-0000-0000-0000-0000000000e9';
set role anon;
select pg_temp.check('a pet with no rabies vaccination can''t be booked online',
  (select pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"nails"}') ->> 'error') = 'rabies');
reset role;
update public.pet_health set rabies_status = 'vaccinated' where pet_id = '20000000-0000-0000-0000-0000000000e9';
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
set role anon;
create temp table gusn as select pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"nails"}') r;
create temp table gslot as select d -> 'times' ->> 0 as t
  from jsonb_array_elements(public.site_available('GUIDED2345', '20000000-0000-0000-0000-0000000000e9',
         (select (r -> 'service' ->> 'id')::uuid from gusn), current_date + 1, 7) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 limit 1;
select public.site_book(jsonb_build_object('code', 'GUIDED2345', 'pet', '20000000-0000-0000-0000-0000000000e9',
  'service', (select r -> 'service' ->> 'id' from gusn), 'start', (select t from gslot), 'dontWant', 'No shave please'));
reset role;
select pg_temp.check('"anything you don''t want" lands on the pet''s staff notes',
  (select exists (select 1 from public.pet_care_notes where pet_id = '20000000-0000-0000-0000-0000000000e9'
                    and kind = 'owner_does_not_want' and body = 'No shave please')));

-- Clearer questions (paste-in 98): each split tick is its own flag; "Over 10 weeks ago" counts as a long time.
reset role;
set role anon;
select pg_temp.check('98a: new lump, has bitten, medication and "something different" each come back as their own flag (still bookable)',
  (select r ->> 'outcome' = 'book' and r -> 'flags' ? 'lump' and r -> 'flags' ? 'bite' and r -> 'flags' ? 'meds' and r -> 'flags' ? 'different'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"full","coat":"full","lastGroom":"within8","concerns":["lump","bite","meds","different"]}') r));
select pg_temp.check('98b/104: new to us + "Over 10 weeks ago" = consult first',
  (select r -> 'reasons' ? 'long_new'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ee","want":"full","coat":"full","lastGroom":"over10"}') r));
select pg_temp.check('98c: "Within the last 8 weeks" with nothing ticked has no flags',
  (select r ->> 'outcome' = 'book' and jsonb_array_length(r -> 'flags') = 0
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000e9","want":"full","coat":"full","lastGroom":"within8"}') r));
reset role;
set role anon;
select pg_temp.check('99l/104: new to us + "More than 12 weeks" = consult first',
  (select r -> 'reasons' ? 'long_new'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-0000000000ee","want":"full","coat":"full","lastGroom":"over12"}') r));
reset role;
