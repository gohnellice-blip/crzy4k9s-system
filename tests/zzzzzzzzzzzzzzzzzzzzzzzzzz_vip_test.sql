-- Tests: VIP perks (free visit, life happens pass, gifts, birthdays).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000fa001', 'Vera', '905-555-0801', 'v@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'VERAVERAV2', true),
  ('10000000-0000-0000-0000-0000000fa002', 'Nell', '905-555-0802', 'n@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'NELLNELLN2', true);
-- The one-time courtesy (first short-notice change in 12 months) is already used by these clients,
-- so the checks below still test the fee rules themselves.
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap)
select c, now() - interval '90 days', now() - interval '90 days' + interval '1 hour', 'cancelled', 'staff', true
  from unnest(array['10000000-0000-0000-0000-0000000fa001', '10000000-0000-0000-0000-0000000fa002']::uuid[]) c;
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source)
select a.id, a.client_id, 'moved', now() - interval '92 days', 10, 'staff' from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000fa001', '10000000-0000-0000-0000-0000000fa002']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.balances (client_id, appointment_id, kind, amount, status, reason, resolved_at)
select a.client_id, a.id, 'cancellation_fee', 1, 'waived', 'One-time courtesy: used earlier (test set-up)', now() from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000fa001', '10000000-0000-0000-0000-0000000fa002']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, birth_date) values
  ('20000000-0000-0000-0000-0000000fa001', '10000000-0000-0000-0000-0000000fa001', 'Pip', 'dog', 'Shih Tzu', 14, '5 years',
     ((now() at time zone 'America/Toronto')::date - interval '5 years')::date),
  ('20000000-0000-0000-0000-0000000fa002', '10000000-0000-0000-0000-0000000fa002', 'Tux', 'dog', 'Poodle', 12, '3 years', null);
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values
  ('20000000-0000-0000-0000-0000000fa001', 'HLAH', 'vaccinated'), ('20000000-0000-0000-0000-0000000fa002', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), first_name, true from public.clients
 where id in ('10000000-0000-0000-0000-0000000fa001', '10000000-0000-0000-0000-0000000fa002');
-- Vera: 6 grooms every 6 weeks (a VIP). Nell: 1 groom.
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  select '10000000-0000-0000-0000-0000000fa001', now() - make_interval(days => 42 * n - 10), now() - make_interval(days => 42 * n - 10) + interval '1 hour', 'done', true
    from generate_series(1, 6) n returning id)
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select v.id, '20000000-0000-0000-0000-0000000fa001', s.id, s.name, 99 from v, public.services s where s.name = 'Haircut Coat, up to 20 lb';
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  values ('10000000-0000-0000-0000-0000000fa002', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true) returning id)
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select v.id, '20000000-0000-0000-0000-0000000fa002', s.id, s.name, 99 from v, public.services s where s.name = 'Haircut Coat, up to 20 lb';

set role anon;
select pg_temp.check('a VIP sees the new name, 5 perks (115) with the gift choice, and a free visit ready for each pet',
  (select (r ->> 'member')::boolean and r ->> 'name' = 'VIP: Very Important Pets' and jsonb_array_length(r -> 'perks') = 5
          and r -> 'perks' ? 'A yearly gift of your choice: a reversible bandana or a paw balm application'
          and r -> 'pets' -> 0 ->> 'free_visit' = 'ok' and r ->> 'service' is not null
     from (select public.site_rewards('VERAVERAV2') r) x));
select pg_temp.check('a non-member gets no free visit',
  (select not (r ->> 'member')::boolean and jsonb_array_length(r -> 'pets') = 0 from (select public.site_rewards('NELLNELLN2') r) x));
reset role;

create temp table vip_slot as
select t as starts, private.vip_service() as svc from generate_series(1, 21) n
  cross join lateral private.client_starts('20000000-0000-0000-0000-0000000fa001', private.vip_service(), (now() at time zone 'America/Toronto')::date + n) t
 limit 2;
grant select on vip_slot to anon;
set role anon;
select pg_temp.check('a non-member cannot book a free visit',
  (select r ->> 'error' = 'vip' from (select public.site_book(jsonb_build_object('code', 'NELLNELLN2', 'pet', '20000000-0000-0000-0000-0000000fa002',
     'service', svc, 'vip', true, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select * from vip_slot limit 1) s) x));
select pg_temp.check('a VIP books the free visit online at $0',
  (select r ->> 'ok' = 'true' and (r ->> 'estimate')::numeric = 0 and r ->> 'service' = 'VIP complimentary Touch-Up Visit (nails, eyes, ears)'
     from (select public.site_book(jsonb_build_object('code', 'VERAVERAV2', 'pet', '20000000-0000-0000-0000-0000000fa001',
     'service', svc, 'vip', true, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select * from vip_slot limit 1) s) x));
select pg_temp.check('only one free visit between grooms',
  (select r ->> 'error' = 'vip' from (select public.site_book(jsonb_build_object('code', 'VERAVERAV2', 'pet', '20000000-0000-0000-0000-0000000fa001',
     'service', svc, 'vip', true, 'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r
     from (select * from vip_slot offset 1 limit 1) s) x)
  and (select r -> 'pets' -> 0 ->> 'free_visit' = 'used' from (select public.site_rewards('VERAVERAV2') r) x));
reset role;
select pg_temp.check('the free visit is marked as a perk at $0, with the dog''s usual groomer',
  exists (select 1 from public.appointment_items i join public.appointment_staff s on s.appointment_id = i.appointment_id
            join public.staff st on st.id = s.staff_id
           where i.pet_id = '20000000-0000-0000-0000-0000000fa001' and i.perk = 'vip_visit' and i.quoted_price = 0 and st.display_name = 'Ellice'));
select pg_temp.check('free visits never count for or against the streak',
  (private.client_rewards('10000000-0000-0000-0000-0000000fa001') ->> 'kept')::int = 6);

-- Life happens pass: a VIP's late cancel is forgiven once a year
create temp table vip_appt (id uuid);
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  values ('10000000-0000-0000-0000-0000000fa001', now() + interval '20 hours', now() + interval '21 hours', 'booked', true) returning id)
insert into vip_appt select id from v;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select (select id from vip_appt), '20000000-0000-0000-0000-0000000fa001', s.id, s.name, 50 from public.services s where s.name = 'Ear Cleaning';  -- 107: a one-price service (nail prices now follow the year-plan rule)
grant select on vip_appt to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('VIP pass: the preview shows no fee for a late cancel',
  (select fee_amount = 0 from public.cancellation_preview((select id from vip_appt))));
select public.cancel_appointment((select id from vip_appt), 0, 'Sick');
reset role;
select pg_temp.check('VIP pass: recorded as a waived fee, and the cancel text says the pass covered it',
  exists (select 1 from public.balances where appointment_id = (select id from vip_appt) and status = 'waived' and amount = 56.50 and reason like 'VIP life happens pass%')
  and not exists (select 1 from public.balances where appointment_id = (select id from vip_appt) and status = 'open')
  and exists (select 1 from public.messages where appointment_id = (select id from vip_appt) and template = 'cancelled'
              and body like '%Your Life Happens Pass covers the late-cancellation fee%'));
select pg_temp.check('VIP pass: used, so it is not ready again for a year',
  not (private.client_rewards('10000000-0000-0000-0000-0000000fa001') ->> 'pass_ready')::boolean);

-- Staff: gifts and reports
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff see the yearly gift and report as due',
  (select (r -> 'pets' -> 0 ->> 'gift_due')::boolean and (r -> 'pets' -> 0 ->> 'report_due')::boolean
     from (select public.staff_rewards('10000000-0000-0000-0000-0000000fa001') r) x));
select public.staff_vip_given('20000000-0000-0000-0000-0000000fa001', 'gift_bandana');
select public.staff_vip_bandanas(false);
select pg_temp.check('after a gift is given it is not due; bandanas off changes the perk wording',
  (select not (r -> 'pets' -> 0 ->> 'gift_due')::boolean and (r -> 'pets' -> 0 ->> 'report_due')::boolean
          and r -> 'perks' ? 'A yearly paw balm application' from (select public.staff_rewards('10000000-0000-0000-0000-0000000fa001') r) x));
select public.staff_vip_bandanas(true);
reset role;
select pg_temp.check('the public site cannot read what gifts were given',
  not has_table_privilege('anon', 'public.vip_perks_given', 'select'));

-- Birthdays
select private.queue_vip_birthdays();
select private.queue_vip_birthdays();
select pg_temp.check('a VIP pet''s birthday text goes out once',
  (select count(*) from public.messages where client_id = '10000000-0000-0000-0000-0000000fa001' and template = 'vip_birthday'
     and body like 'Happy birthday, Pip 🎂%') = 1);
reset role;
