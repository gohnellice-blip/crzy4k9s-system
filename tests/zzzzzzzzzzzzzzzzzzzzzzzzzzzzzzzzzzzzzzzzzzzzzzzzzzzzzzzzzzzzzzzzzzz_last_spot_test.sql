-- Tests: the end-of-day rule (paste-in 105, step 7).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.booking_rules set active = false where key = 'short_visits_beside';  -- tested in its own file (89)
update public.booking_rules set active = false where key = 'condense_days';
update public.app_settings set value = to_jsonb('instant_on_plan'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000105a01', 'TEST Lasty', '905-555-1051', 'l@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'LASTYY1051'),
  ('10000000-0000-0000-0000-000000105a02', 'TEST Missy', '905-555-1052', 'm@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'MISSYY1052'),
  ('10000000-0000-0000-0000-000000105a03', 'TEST Other', '905-555-1053', null, null, null, null);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000105a01', '10000000-0000-0000-0000-000000105a01', 'Regular', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000105a02', '10000000-0000-0000-0000-000000105a01', 'Freshie', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000105a03', '10000000-0000-0000-0000-000000105a02', 'Missed', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000105a04', '10000000-0000-0000-0000-000000105a03', 'Filler', 'dog', 'Beagle', 15, '3 years', 'short');
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where id::text like '20000000-0000-0000-0000-000000105a0%';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), 'Test', true from public.clients
 where id in ('10000000-0000-0000-0000-000000105a01', '10000000-0000-0000-0000-000000105a02');
create temp table s105 as select
  (select id from public.services where name = 'Short Coat, up to 20 lb') groom,
  (select id from public.services where name = 'Nail Trim, single') nails,
  (select id from public.services where category = 'consult' and base_price = 0 order by sort_order limit 1) consult;
update public.services set online_bookable = true where id = (select groom from s105);
-- A quiet weekday for Ellice, 20-45 days out.
create temp table d105 as
select x.d from generate_series(current_date + 20, current_date + 45, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 4
   and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and a.status in ('booked', 'done')
                      and private.local_date(a.starts_at) between x.d - 1 and x.d + 1)
   and not exists (select 1 from public.time_off o where o.staff_id = '00000000-0000-0000-0000-00000000000e'
                      and private.local_date(o.starts_at) between x.d - 1 and x.d + 1)
 order by 1 limit 1;
select pg_temp.check('105 set-up: found a quiet day', (select count(*) = 1 from d105));
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000105b01', '10000000-0000-0000-0000-000000105a01', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-000000105b02', '10000000-0000-0000-0000-000000105a02', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000105b01', '20000000-0000-0000-0000-000000105a01', (select groom from s105), 'Groom', 70),
  ('30000000-0000-0000-0000-000000105b02', '20000000-0000-0000-0000-000000105a03', (select groom from s105), 'Groom', 70);
-- Ellice's day: one client groom 11:00-13:00.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-000000105b03', '10000000-0000-0000-0000-000000105a03',
       (d + time '11:00') at time zone 'America/Toronto', (d + time '13:00') at time zone 'America/Toronto', 'booked' from d105;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-000000105b03', '00000000-0000-0000-0000-00000000000e');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
  values ('30000000-0000-0000-0000-000000105b03', '20000000-0000-0000-0000-000000105a04', (select groom from s105), 'Groom', 70);
-- Missy has 2 missed visits in the last 12 months.
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source) values
  ('30000000-0000-0000-0000-000000105b02', '10000000-0000-0000-0000-000000105a02', 'no_show', now() - interval '40 days', 0, 'staff'),
  ('30000000-0000-0000-0000-000000105b02', '10000000-0000-0000-0000-000000105a02', 'cancelled', now() - interval '30 days', 10, 'client');
set session_replication_role = origin;

select pg_temp.check('105a: who is last-spot only: new-to-us groom yes; regular on plan no; consult no; 2+ missed visits yes (even nails)',
  (select private.last_spot_only('20000000-0000-0000-0000-000000105a02', groom, d) and not private.last_spot_only('20000000-0000-0000-0000-000000105a01', groom, d)
          and not private.last_spot_only('20000000-0000-0000-0000-000000105a02', consult, d)
          and private.last_spot_only('20000000-0000-0000-0000-000000105a03', nails, d) from s105, d105));
select pg_temp.check('105b: a regular on plan still sees a time before the 11:00 groom',
  (select bool_or(private.local_time(t) < '11:00') from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a01', groom, d) t));
select pg_temp.check('105c: a new-to-us pet only sees times after Ellice''s last booking (1:00 or later)',
  (select count(*) > 0 and bool_and(private.local_time(t) >= '13:00') from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a02', groom, d) t));
select pg_temp.check('105d: a new-to-us pet never opens an empty day',
  (select count(*) = 0 from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a02', groom, d + 1) t));
select pg_temp.check('105e: 2+ missed visits: nails only at the end of the day too',
  (select count(*) > 0 and bool_and(private.local_time(t) >= '13:00') from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a03', nails, d) t));

-- The new-to-us pet books its last spot: instant, marked last_spot.
create temp table st105 as select to_char(min(t) at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') st
  from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a02', groom, d) t;
grant select on s105, d105, st105 to anon, authenticated;
set role anon;
create temp table b105 as select public.site_book(jsonb_build_object('code', 'LASTYY1051', 'pet', '20000000-0000-0000-0000-000000105a02',
  'service', (select groom from s105), 'lastGroom', 'within12', 'start', (select st from st105))) r;
reset role;
select pg_temp.check('105f: the new-to-us groom books instantly into the last spot',
  (select r ->> 'status' = 'booked' from b105)
  and exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-000000105a01' and status = 'booked' and last_spot)
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-000000105a01'
               and details ->> 'booked' = 'Booked instantly online (last spot of the day)'));
select pg_temp.check('105g: one last-spot booking per groomer per day: the 2+ missed client now gets nothing that day',
  (select count(*) = 0 from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a03', nails, d) t));
select pg_temp.check('105h: the regular on plan still sees times that day',
  (select count(*) > 0 from s105, d105, private.client_starts('20000000-0000-0000-0000-000000105a01', groom, d) t));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('105i: staff "why not online" explains the last-spot rule',
  (select public.staff_why_not('20000000-0000-0000-0000-000000105a03', nails, d, '16:30', '00000000-0000-0000-0000-00000000000e') ->> 'online' like '%last spot of the day%' from s105, d105));
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('105j: the recommendation calls a new-to-us groom (within 12 weeks) instant now',
  (select (public.site_recommend(jsonb_build_object('code', 'LASTYY1051', 'pet', '20000000-0000-0000-0000-000000105a02', 'want', 'full', 'coat', 'short', 'lastGroom', 'within8')) ->> 'instant')::boolean));

update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
update public.booking_rules set active = true where key = 'condense_days';
update public.booking_rules set active = true where key = 'short_visits_beside';
