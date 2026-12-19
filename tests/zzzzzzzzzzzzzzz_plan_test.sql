-- Tests: Plan the year.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000000c5', 'Planner', '905-555-0195', 'pl@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'PLANNER234');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000c5', '10000000-0000-0000-0000-0000000000c5', 'Biscuit', 'dog', 'Bichon', 15, '4 years');
create temp table svc as select id from public.services where name = 'Haircut Coat, up to 20 lb';
create temp table grm as select staff_id as id from private.groomers_for((select id from svc), 'dog') where role = 'lead' limit 1;
-- First visit: a Tuesday at 10:00, about 3 weeks out.
create temp table first as select ((current_date + 21 + ((2 - extract(dow from current_date + 21)::integer + 7) % 7))::timestamp + time '10:00') at time zone 'America/Toronto' as t;
grant select on svc, grm, first to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table pv as select public.plan_year_preview('20000000-0000-0000-0000-0000000000c5', (select id from svc), (select id from grm), (select t from first), 6, 9) r;
select pg_temp.check('a year of 6-weekly visits is proposed (9 visits)', (select jsonb_array_length(r) = 9 from pv));
select pg_temp.check('visits are 6 weeks apart, same weekday and time when open',
  (select count(*) >= 7 from pv, jsonb_array_elements(r) e where e ->> 'proposed' = e ->> 'wanted'));
select pg_temp.check('every proposed time passes the booking rules',
  (select bool_and(e ->> 'proposed' is not null) from pv, jsonb_array_elements(r) e));
create temp table sv as select public.plan_year_save('20000000-0000-0000-0000-0000000000c5', (select id from svc), (select id from grm), 6,
  (select array_agg((e ->> 'proposed')::timestamptz) from pv, jsonb_array_elements(r) e), false) r;
reset role;
reset request.jwt.claim.sub;
grant select on sv to anon;
set role anon;
select pg_temp.check('the client sees the plan to approve, with all visits',
  (select jsonb_array_length(r -> 'plans' -> 0 -> 'visits') = 9 and r -> 'plans' -> 0 ->> 'pet' = 'Biscuit'
     from (select public.site_plans('PLANNER234') r) x));
select pg_temp.check('another client can''t answer it',
  (select public.site_plan_answer(jsonb_build_object('code', 'ACCOUNT234', 'plan', (select r ->> 'plan' from sv), 'approve', true)) ->> 'error') = 'plan');
reset role;
-- Someone takes the 3rd visit's time before the client approves.
create temp table third as select starts_at from public.schedule_plan_items where plan_id = (select (r ->> 'plan')::uuid from sv) order by starts_at offset 2 limit 1;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000000c5', '10000000-0000-0000-0000-0000000000a7', (select starts_at from third), (select starts_at from third) + interval '2 hours', 'booked');
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000000c5', (select id from grm));
grant select on third to anon;
set role anon;
create temp table ans as select public.site_plan_answer(jsonb_build_object('code', 'PLANNER234', 'plan', (select r ->> 'plan' from sv), 'approve', true)) r;
select pg_temp.check('approving books every visit; a taken one moves to the closest open time',
  (select (r ->> 'booked')::int = 9 and (r ->> 'moved')::int = 1 and (r ->> 'missed')::int = 0 from ans));
reset role;
select pg_temp.check('9 appointments now on the books for Biscuit, priced on-plan',
  (select count(*) = 9 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
    where i.pet_id = '20000000-0000-0000-0000-0000000000c5' and a.status = 'booked' and i.quoted_price is not null));
select pg_temp.check('staff are told it was approved (and about the moved visit)',
  exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000c5' and details ->> 'summary' like 'Approved the pre-booked schedule: 9 visits booked, 1 moved%'));
set role anon;
select pg_temp.check('no plans left waiting', (select jsonb_array_length(public.site_plans('PLANNER234') -> 'plans') = 0));

-- Snug client times and limited Saturdays (step 27).
reset role;
select pg_temp.check('address check: a real address passes, "1 Main" and a street with no town don''t (postal code optional since Dec 6)',
  private.valid_address('45 Grist Mill Rd, Holland Landing ON L9N 1A1') and not private.valid_address('1 Main')
  and not private.valid_address('45 Grist Mill Rd'));
create temp table busy_day as select private.local_date(min(a.starts_at)) as d
  from public.appointments a join public.appointment_items i on i.appointment_id = a.id
 where i.pet_id = '20000000-0000-0000-0000-0000000000c5' and a.status = 'booked' and extract(dow from private.local_date(a.starts_at)) between 1 and 5;
select pg_temp.check('no gaps: on a day with a booking, clients only see times touching it',
  (select bool_and(exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                            where a.status in ('booked', 'done') and (a.ends_at between t - interval '15 minutes' and t
                                   or a.starts_at between t + interval '30 minutes' and t + interval '4 hours')))
     from busy_day, private.client_starts('20000000-0000-0000-0000-0000000000c5',
            (select id from public.services where name = 'Nail Trim, single'), (select d from busy_day)) t));
select pg_temp.check('no gaps: staff still see every open time',
  (select count(*) from busy_day, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from busy_day)) t)
  > (select count(*) from busy_day, private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from busy_day)) t));
update public.app_settings set value = '[]'::jsonb where key = 'open_saturdays';  -- (paste-in 79 opens real Saturdays)
create temp table sat as select current_date + 7 + ((6 - extract(dow from current_date + 7)::integer + 7) % 7) as d;
select pg_temp.check('Saturdays are closed unless listed',
  (select count(*) = 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from sat)) t));
update public.app_settings set value = jsonb_build_array(jsonb_build_object('date', (select d from sat), 'from', '10:00', 'to', '13:00')) where key = 'open_saturdays';
select pg_temp.check('a listed Saturday opens only inside its times',
  (select count(*) > 0 and bool_and(private.local_time(t) >= '10:00' and private.local_time(t) < '13:00')
     from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from sat)) t));
select pg_temp.check('no full service on Saturdays, even a listed one',
  (select count(*) = 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), (select d from sat)) t));
update public.app_settings set value = '[]'::jsonb where key = 'open_saturdays';

-- Step 28: 50-60 lb dogs book online, over 60 consult; flags need the tick; groomer told about new clients.
reset role;
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000c6', '10000000-0000-0000-0000-0000000000c5', 'Moose', 'dog', 'Lab', 55, '4 years'),
  ('20000000-0000-0000-0000-0000000000c7', '10000000-0000-0000-0000-0000000000c5', 'Tank', 'dog', 'Mastiff', 70, '4 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values
  ('20000000-0000-0000-0000-0000000000c6', 'HLAH', 'vaccinated'), ('20000000-0000-0000-0000-0000000000c7', 'HLAH', 'vaccinated');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-0000000000c5', 'HLAH', 'vaccinated')
on conflict (pet_id) do update set vet_clinic = 'HLAH', rabies_status = 'vaccinated';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000000c5', private.current_policy_version(), private.required_policies(), 'Planner', true);
set role anon;
select pg_temp.check('a 55 lb dog books the over-50 service online',
  (select r -> 'service' ->> 'name' = 'Short Coat, over 50 lb'
     from (select public.site_recommend('{"code":"PLANNER234","pet":"20000000-0000-0000-0000-0000000000c6","want":"full","coat":"short","lastGroom":"under2"}') r) x));
select pg_temp.check('a 70 lb dog needs a consult first',
  (select r ->> 'outcome' = 'look' and r -> 'reasons' ? 'big'
     from (select public.site_recommend('{"code":"PLANNER234","pet":"20000000-0000-0000-0000-0000000000c7","want":"full","coat":"short","lastGroom":"under2"}') r) x));
select pg_temp.check('a flagged result also offers the free consultation',
  (select r -> 'consult' ->> 'name' = 'Meet & Greet, complimentary'
     from (select public.site_recommend('{"code":"PLANNER234","pet":"20000000-0000-0000-0000-0000000000c6","want":"full","coat":"short","lastGroom":"under2","concerns":["matting"]}') r) x));
create temp table mo as select public.site_recommend('{"code":"PLANNER234","pet":"20000000-0000-0000-0000-0000000000c6","want":"nails"}') r;
create temp table mslot as select d -> 'times' ->> 0 as t
  from jsonb_array_elements(public.site_available('PLANNER234', '20000000-0000-0000-0000-0000000000c6', (select (r -> 'service' ->> 'id')::uuid from mo), current_date + 1, 14) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 limit 1;
select pg_temp.check('a flagged booking without the pricing tick is refused',
  (select public.site_book(jsonb_build_object('code', 'PLANNER234', 'pet', '20000000-0000-0000-0000-0000000000c6',
     'service', (select r -> 'service' ->> 'id' from mo), 'start', (select t from mslot), 'flagged', true)) ->> 'error') = 'acknowledge');
select public.site_book(jsonb_build_object('code', 'PLANNER234', 'pet', '20000000-0000-0000-0000-0000000000c6',
  'service', (select r -> 'service' ->> 'id' from mo), 'start', (select t from mslot), 'flagged', true, 'acknowledged', true));
reset role;
select pg_temp.check('the groomer gets a "new client booked" message (first visit for Moose)',
  exists (select 1 from public.staff_notes where body like '🆕 New client booked online:%Moose%' and to_id is not null));
update public.app_settings set value = jsonb_build_array(jsonb_build_object('date', (select d from sat), 'from', '09:00', 'to', '17:00')) where key = 'open_saturdays';
select pg_temp.check('Saturday: bath & tidy blocked, nails allowed',
  (select count(*) = 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Bath and Tidy, up to 20 lb'), (select d from sat)) t)
  and (select count(*) > 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from sat)) t));
update public.app_settings set value = '[]'::jsonb where key = 'open_saturdays';

-- Step 29: a Saturday with nail trims already booked is a nail day.
reset role;
select pg_temp.check('an empty Saturday is still closed',
  (select count(*) = 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from sat)) t));
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000000c7', '10000000-0000-0000-0000-0000000000c5',
        ((select d from sat)::timestamp + time '10:00') at time zone 'America/Toronto', ((select d from sat)::timestamp + time '10:15') at time zone 'America/Toronto', 'booked');
insert into public.appointment_items (appointment_id, pet_id, service_id, description)
select '30000000-0000-0000-0000-0000000000c7', '20000000-0000-0000-0000-0000000000c6', id, name from public.services where name = 'Nail Trim, single';
insert into public.appointment_staff (appointment_id, staff_id)
select '30000000-0000-0000-0000-0000000000c7', staff_id from private.groomers_for((select id from public.services where name = 'Nail Trim, single'), 'dog') where role = 'lead' limit 1;
select pg_temp.check('a Saturday with nail trims booked opens for nails, inside 10:00-4:00 only',
  (select count(*) > 0 and bool_and(private.local_time(t) >= '10:00' and private.local_time(t) < '16:00')
     from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from sat)) t));
select pg_temp.check('…but still no full service that day',
  (select count(*) = 0 from sat, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), (select d from sat)) t));

-- Step 30: minimum notice and same-day booking.
reset role;
select pg_temp.check('no client time is sooner than the notice (3 h nails)',
  (select coalesce(bool_and(t >= now() + interval '3 hours'), true)
     from private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (now() at time zone 'America/Toronto')::date) t));
select pg_temp.check('full service needs 24 hours'' notice',
  (select coalesce(bool_and(t >= now() + interval '24 hours'), true)
     from private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), (now() at time zone 'America/Toronto')::date + 1) t));
create temp table nsvc as select id from public.services where name = 'Nail Trim, single';
grant select on nsvc to anon;
set role anon;
select pg_temp.check('open times can include today',
  (select (r -> 'days' -> 0 ->> 'date')::date = (now() at time zone 'America/Toronto')::date
     from (select public.site_available('PLANNER234', '20000000-0000-0000-0000-0000000000c6', (select id from nsvc), current_date - 1, 2) r) x));
reset role;

-- Step 33: kept prices.
reset role;
insert into public.pet_kept_prices (pet_id, kind, price) values ('20000000-0000-0000-0000-0000000000c5', 'groom', 99), ('20000000-0000-0000-0000-0000000000c5', 'bath_tidy', 88)
on conflict (pet_id, kind) do update set price = excluded.price;
select pg_temp.check('kept price replaces the menu price (Biscuit: $99 full groom, $88 bath & tidy)',
  private.price_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), 0) = 99
  and private.price_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Bath and Tidy, up to 20 lb'), 0) = 88);
select pg_temp.check('catch-up timing still adds on top of a kept price',
  private.price_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), 14) > 99);
select pg_temp.check('nails are not affected by kept prices',
  private.price_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), 0)
  = public.quote_price((select id from public.services where name = 'Nail Trim, single'), 0, 0));
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000000c8', '10000000-0000-0000-0000-0000000000c5', now() + interval '30 days', now() + interval '31 days', 'requested');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-0000000000c8', '20000000-0000-0000-0000-0000000000c5', id, name, base_price from public.services where name = 'Haircut Coat, up to 20 lb';
select pg_temp.check('a newly booked full groom line uses the kept price',
  (select quoted_price between 99 and 200 and quoted_price <> (select base_price from public.services where name = 'Haircut Coat, up to 20 lb')
     from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000000c8'));
