-- Tests: pet rules for instant booking (paste-in 104, step 6).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000104a01', 'TEST Rulesy', '905-555-1041', 'r@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'RULESY1041');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000104a01', '10000000-0000-0000-0000-000000104a01', 'Known', 'dog', 'Beagle', 15, 'OVER 13 YEARS', 'short'),
  ('20000000-0000-0000-0000-000000104a02', '10000000-0000-0000-0000-000000104a01', 'Newbie', 'dog', 'Beagle', 15, '3 years', null),
  ('20000000-0000-0000-0000-000000104a03', '10000000-0000-0000-0000-000000104a01', 'Kitty', 'cat', 'Persian', 9, '4 years', null),
  ('20000000-0000-0000-0000-000000104a04', '10000000-0000-0000-0000-000000104a01', 'Nailer', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000104a05', '10000000-0000-0000-0000-000000104a01', 'Biggie', 'dog', 'Lab', 75, '3 years', 'short');
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-000000104a01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-000000104a01', private.current_policy_version(), private.required_policies(), 'Test', true);
create temp table s104 as select
  (select id from public.services where name = 'Short Coat, up to 20 lb') groom,
  (select id from public.services where name = 'Nail Trim, single') nails,
  (select id from public.services where category = 'consult' and base_price = 0 order by sort_order limit 1) consult,
  (select id from public.services where name = 'Puppy or Kitten Program, up to 8 months') program;
update public.services set online_bookable = true where id = (select groom from s104);
update public.booking_rules set active = false where key = 'condense_days';
update public.app_settings set value = to_jsonb('instant_on_plan'::text) where key = 'client_booking';
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000104b01', '10000000-0000-0000-0000-000000104a01', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-000000104b02', '10000000-0000-0000-0000-000000104a01', now() - interval '10 days', now() - interval '10 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-000000104b03', '10000000-0000-0000-0000-000000104a01', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000104b01', '20000000-0000-0000-0000-000000104a01', (select groom from s104), 'Groom', 80),
  ('30000000-0000-0000-0000-000000104b02', '20000000-0000-0000-0000-000000104a04', (select nails from s104), 'Nails', 20),
  ('30000000-0000-0000-0000-000000104b03', '20000000-0000-0000-0000-000000104a05', (select groom from s104), 'Groom', 120);
set session_replication_role = origin;
grant select on s104 to anon;

-- The one rule helper.
select pg_temp.check('104a: consultations and puppy/kitten programs are always instant; nails for a new pet too',
  private.booking_rule('20000000-0000-0000-0000-000000104a02', (select consult from s104), current_date + 5, null) ->> 'mode' = 'instant'
  and private.booking_rule('20000000-0000-0000-0000-000000104a02', (select program from s104), current_date + 5, null) ->> 'mode' = 'instant'
  and private.booking_rule('20000000-0000-0000-0000-000000104a02', (select nails from s104), current_date + 5, null) ->> 'mode' = 'instant');
select pg_temp.check('104b: a pet we know, groom 12 weeks or less after the last (here 11 weeks) = instant',
  private.booking_rule('20000000-0000-0000-0000-000000104a01', (select groom from s104), current_date + 57, null) ->> 'mode' = 'instant');
select pg_temp.check('104c: a pet we know, more than 12 weeks = end-of-day slot',
  (select r ->> 'mode' = 'end_of_day' and r ->> 'why' = 'over12'
     from private.booking_rule('20000000-0000-0000-0000-000000104a01', (select groom from s104), current_date + 70, null) r));
select pg_temp.check('104d: new to us, groomed in the last 12 weeks = end-of-day; more than 12 weeks / never = request',
  private.booking_rule('20000000-0000-0000-0000-000000104a02', (select groom from s104), current_date + 5, 'within12') ->> 'why' = 'new'
  and private.booking_rule('20000000-0000-0000-0000-000000104a02', (select groom from s104), current_date + 5, 'never') ->> 'mode' = 'request');
select pg_temp.check('104e: a nails-only regular booking their first groom with us = end-of-day slot',
  private.booking_rule('20000000-0000-0000-0000-000000104a04', (select groom from s104), current_date + 5, null) ->> 'why' = 'first_groom');

-- The questions.
set role anon;
create or replace function pg_temp.rec(extra jsonb) returns jsonb language sql as
  $$ select public.site_recommend(jsonb_build_object('code', 'RULESY1041') || extra) $$;
select pg_temp.check('104f: a senior we know: no senior flag, books instantly',
  (select r ->> 'outcome' = 'book' and jsonb_array_length(r -> 'flags') = 0 and (r ->> 'instant')::boolean and not (r ->> 'newToUs')::boolean
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-000000104a01","want":"full","coat":"short"}') r));
select pg_temp.check('104g: a dog over 60 lb we know isn''t sent to a consult for size',
  (select not coalesce(r -> 'reasons' ? 'big', false) from pg_temp.rec('{"pet":"20000000-0000-0000-0000-000000104a05","want":"full","coat":"short"}') r));
select pg_temp.check('104h: a matted cat = a look first',
  (select r ->> 'outcome' = 'look' and r -> 'reasons' ? 'matted_cat'
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-000000104a03","want":"full","coat":"long_hair","lastGroom":"within8","concerns":["matting"]}') r));
select pg_temp.check('104i: new to us, groomed within 12 weeks: bookable, end-of-day, not instant yet, free meet & greet offered',
  (select r ->> 'outcome' = 'book' and (r ->> 'newToUs')::boolean and r ->> 'rule' = 'end_of_day' and not (r ->> 'instant')::boolean
          and r -> 'consult' ->> 'id' is not null
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-000000104a02","want":"full","coat":"short","lastGroom":"within12"}') r));
select pg_temp.check('104j: a pet we know who ticks something new is still a request (flag)',
  (select r ->> 'outcome' = 'book' and r -> 'flags' ? 'nervous' and not (r ->> 'instant')::boolean
     from pg_temp.rec('{"pet":"20000000-0000-0000-0000-000000104a01","want":"full","coat":"short","concerns":["nervous"]}') r));

-- Booking.
create temp table t104 as
  select (select d -> 'times' ->> 0 from jsonb_array_elements(public.site_available('RULESY1041', '20000000-0000-0000-0000-000000104a02',
            (select consult from s104), current_date + 1, 14) -> 'days') d where jsonb_array_length(d -> 'times') > 0 order by d ->> 'date' limit 1) consult_t,
         (select d -> 'times' ->> 0 from jsonb_array_elements(public.site_available('RULESY1041', '20000000-0000-0000-0000-000000104a02',
            (select groom from s104), current_date + 1, 14) -> 'days') d where jsonb_array_length(d -> 'times') > 0 order by d ->> 'date' desc limit 1) groom_t;
create temp table b104 as select
  public.site_book(jsonb_build_object('code', 'RULESY1041', 'pet', '20000000-0000-0000-0000-000000104a02', 'service', (select consult from s104),
    'start', (select consult_t from t104))) consult_r,
  public.site_book(jsonb_build_object('code', 'RULESY1041', 'pet', '20000000-0000-0000-0000-000000104a02', 'service', (select groom from s104),
    'start', (select groom_t from t104), 'lastGroom', 'within12')) groom_r;
reset role;
select pg_temp.check('104k: a brand-new pet''s free consultation books instantly',
  (select consult_r ->> 'status' = 'booked' from b104));
select pg_temp.check('104l: a new-to-us groom is a request until step 7, labelled "last spot of the day"',
  (select groom_r ->> 'status' = 'requested' from b104)
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-000000104a01'
               and details ->> 'booked' like 'Waiting for approval (new to us: give them the last spot of the day)'));
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
update public.booking_rules set active = true where key = 'condense_days';
