-- Tests: SH-25 Touch-Up Visit (nails, eyes, ears between grooms, $25 plus HST, one per grooming cycle,
-- pets on a full-service annual schedule only).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
-- Tara: dog on a 6-week full-service schedule, groomed 2 weeks ago. Ned: groomed, no schedule.
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-000000025a01', 'Tara', '905-555-0901', 't@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'TOUCHUPAA1', true),
  ('10000000-0000-0000-0000-000000025a02', 'Ned',  '905-555-0902', 'n@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'TOUCHUPBB2', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-000000025a01', '10000000-0000-0000-0000-000000025a01', 'Dot', 'dog', 'Shih Tzu', 14, '5 years'),
  ('20000000-0000-0000-0000-000000025a02', '10000000-0000-0000-0000-000000025a02', 'Max', 'dog', 'Poodle', 12, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status, rabies_expires, rabies_verified_at, rabies_verified_how) values
  ('20000000-0000-0000-0000-000000025a01', 'HLAH', 'vaccinated', current_date + 300, now(), 'clinic_call'),
  ('20000000-0000-0000-0000-000000025a02', 'HLAH', 'vaccinated', current_date + 300, now(), 'clinic_call');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), first_name, true from public.clients
 where id in ('10000000-0000-0000-0000-000000025a01', '10000000-0000-0000-0000-000000025a02');
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  select c, now() - interval '14 days', now() - interval '14 days' + interval '1 hour', 'done', true
    from unnest(array['10000000-0000-0000-0000-000000025a01', '10000000-0000-0000-0000-000000025a02']::uuid[]) c returning id, client_id)
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select v.id, case when v.client_id = '10000000-0000-0000-0000-000000025a01' then '20000000-0000-0000-0000-000000025a01'::uuid
                  else '20000000-0000-0000-0000-000000025a02'::uuid end, s.id, s.name, 99
  from v, public.services s where s.name = 'Full Service, up to 20 lb';

select pg_temp.check('the Touch-Up Visit is on the menu at $25, bookable online, with a groomer for dogs and cats',
  (select base_price = 25 and online_bookable and active and category = 'nails' from public.services where id = private.touch_up_service())
  and exists (select 1 from private.groomers_for(private.touch_up_service(), 'dog'))
  and exists (select 1 from private.groomers_for(private.touch_up_service(), 'cat')));
select pg_temp.check('Then Some is unchanged ($32 / $59)',
  (select base_price = 32 and alacarte_price = 59 from public.services where name ilike 'Nail Trim and Then Some%'));
select pg_temp.check('no full-service schedule: not eligible',
  private.touch_up_status('20000000-0000-0000-0000-000000025a01') = 'no_schedule');

-- Tara's 6-week full-service schedule (approved, still running).
insert into public.schedule_plans (id, client_id, pet_id, service_id, interval_weeks, status)
select '40000000-0000-0000-0000-000000025c01', '10000000-0000-0000-0000-000000025a01', '20000000-0000-0000-0000-000000025a01', s.id, 6, 'approved'
  from public.services s where s.name = 'Full Service, up to 20 lb';
insert into public.schedule_plan_items (plan_id, starts_at)
select '40000000-0000-0000-0000-000000025c01', now() + make_interval(days => 28 + 42 * k) from generate_series(0, 6) k;
-- Ned has a nail plan only (not full service): still not eligible.
insert into public.schedule_plans (client_id, pet_id, service_id, interval_weeks, status)
select '10000000-0000-0000-0000-000000025a02', '20000000-0000-0000-0000-000000025a02', s.id, 4, 'approved'
  from public.services s where s.name = 'Nail Trim, 4-week plan';
insert into public.schedule_plan_items (plan_id, starts_at)
select pl.id, now() + interval '10 days' from public.schedule_plans pl where pl.pet_id = '20000000-0000-0000-0000-000000025a02';

select pg_temp.check('on a 6-week full-service schedule and groomed: eligible',
  private.touch_up_status('20000000-0000-0000-0000-000000025a01') = 'ok');
select pg_temp.check('a nail plan alone is not a full-service schedule',
  private.touch_up_status('20000000-0000-0000-0000-000000025a02') = 'no_schedule');

create temp table tu_slot as
select t as starts from generate_series(1, 21) n
  cross join lateral private.client_starts('20000000-0000-0000-0000-000000025a01', private.touch_up_service(), (now() at time zone 'America/Toronto')::date + n) t
 limit 2;
grant select on tu_slot to anon;
set role anon;
select pg_temp.check('the client screen sees which pets can have one, and the $25 price',
  (select r ->> 'ok' = 'true' and (r ->> 'price')::numeric = 25 and r -> 'pets' -> 0 ->> 'status' = 'ok' from (select public.site_touch_up('TOUCHUPAA1') r) x)
  and (select r -> 'pets' -> 0 ->> 'status' = 'no_schedule' from (select public.site_touch_up('TOUCHUPBB2') r) x));
select pg_temp.check('a pet without a full-service schedule cannot book it online',
  (select r ->> 'error' = 'touch_up' from (select public.site_book(jsonb_build_object('code', 'TOUCHUPBB2', 'pet', '20000000-0000-0000-0000-000000025a02',
     'service', private_svc, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select starts, (select (public.site_touch_up('TOUCHUPAA1') ->> 'service')::uuid) private_svc from tu_slot limit 1) s) x));
select pg_temp.check('an eligible pet books it online, instantly, at $25',
  (select r ->> 'ok' = 'true' and r ->> 'status' = 'booked' and (r ->> 'estimate')::numeric = 25
     from (select public.site_book(jsonb_build_object('code', 'TOUCHUPAA1', 'pet', '20000000-0000-0000-0000-000000025a01',
     'service', svc, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select starts, (public.site_touch_up('TOUCHUPAA1') ->> 'service')::uuid svc from tu_slot limit 1) s) x));
select pg_temp.check('only one per grooming cycle',
  (select r ->> 'error' = 'touch_up' and r ->> 'status' = 'used'
     from (select public.site_book(jsonb_build_object('code', 'TOUCHUPAA1', 'pet', '20000000-0000-0000-0000-000000025a01',
     'service', svc, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select starts, (public.site_touch_up('TOUCHUPAA1') ->> 'service')::uuid svc from tu_slot offset 1 limit 1) s) x));
reset role;
select pg_temp.check('the booked item is $25 with no Catch-up / Reset note, and no perk',
  exists (select 1 from public.appointment_items i where i.pet_id = '20000000-0000-0000-0000-000000025a01'
           and i.service_id = private.touch_up_service() and i.quoted_price = 25 and i.notes is null and i.perk is null));
-- A new groom starts a new cycle.
update public.appointments a set starts_at = now() - interval '5 days', ends_at = now() - interval '5 days' + interval '30 minutes', status = 'done'
  from public.appointment_items i where i.appointment_id = a.id and i.pet_id = '20000000-0000-0000-0000-000000025a01'
   and i.service_id = private.touch_up_service();
select pg_temp.check('a Touch-Up done since the last groom still counts as used',
  private.touch_up_status('20000000-0000-0000-0000-000000025a01') = 'used');
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  values ('10000000-0000-0000-0000-000000025a01', now() - interval '1 hour', now() - interval '10 minutes', 'done', true) returning id)
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select v.id, '20000000-0000-0000-0000-000000025a01', s.id, s.name, 99 from v, public.services s where s.name = 'Full Service, up to 20 lb';
select pg_temp.check('after the next groom, a new Touch-Up opens',
  private.touch_up_status('20000000-0000-0000-0000-000000025a01') = 'ok');
select pg_temp.check('Breath Spray is dogs only, with no cat groomer',
  (select species from public.services where name = 'Breath Spray') = 'dog'
  and not exists (select 1 from public.service_staff ss join public.services s on s.id = ss.service_id
                   where s.name = 'Breath Spray' and ss.pet_species = 'cat'));
