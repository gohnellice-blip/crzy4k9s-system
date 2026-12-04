-- Tests: Plan the year.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000000c5', 'Planner', '905-555-0195', 'pl@x.ca', '6 Main St', 'Sam, 905-555-0100', 'PLANNER234');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000c5', '10000000-0000-0000-0000-0000000000c5', 'Biscuit', 'dog', 'Bichon', 15, '4 years');
create temp table svc as select id from public.services where name = 'Full Service, up to 20 lb';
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
