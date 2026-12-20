-- Tests: scheduling profile per client + suggestion from past visits (Dec 19).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
-- true when the statement is refused (any error)
create or replace function pg_temp.try(q text) returns boolean language plpgsql as
  $$ begin execute q; return false; exception when others then return true; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-0000005c9e01', 'Profile', '905-555-0182', 'pf@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'PROFILE234'),
  ('10000000-0000-0000-0000-0000005c9e02', 'Nohistory', '905-555-0183', 'nh@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'NOHIST2345');
insert into public.pets (id, client_id, name, species, breed, weight_lbs) values
  ('20000000-0000-0000-0000-0000005c9d01', '10000000-0000-0000-0000-0000005c9e01', 'Dog Prof', 'dog', 'Poodle', 18);
-- Six visits on Mondays at 3:30 PM, 4 weeks apart, plus one Saturday morning, and one visit 2 years ago (too old to count).
create temp table mon as select date_trunc('week', current_date)::date as d;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select ('30000000-0000-0000-0000-0005c9a000' || lpad(g::text, 2, '0'))::uuid, '10000000-0000-0000-0000-0000005c9e01',
       ((select d from mon) - 28 * g + time '15:30') at time zone 'America/Toronto',
       ((select d from mon) - 28 * g + time '16:30') at time zone 'America/Toronto', 'done'
  from generate_series(1, 6) g
union all select '30000000-0000-0000-0000-0005c9a00007'::uuid, '10000000-0000-0000-0000-0000005c9e01'::uuid,
       ((select d from mon) - 28 * 7 + 5 + time '10:00') at time zone 'America/Toronto',
       ((select d from mon) - 28 * 7 + 5 + time '11:00') at time zone 'America/Toronto', 'done'
union all select '30000000-0000-0000-0000-0005c9a00008'::uuid, '10000000-0000-0000-0000-0000005c9e01'::uuid,
       ((select d from mon) - 730 + time '09:00') at time zone 'America/Toronto',
       ((select d from mon) - 730 + time '10:00') at time zone 'America/Toronto', 'done';
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-0005c9a000' || lpad(g::text, 2, '0'))::uuid, '20000000-0000-0000-0000-0000005c9d01',
       (select id from public.services where name = 'Haircut Coat, up to 20 lb'), 'Haircut Coat, up to 20 lb', 109.99
  from generate_series(1, 8) g;
insert into public.appointment_staff (appointment_id, staff_id)
select ('30000000-0000-0000-0000-0005c9a000' || lpad(g::text, 2, '0'))::uuid, '00000000-0000-0000-0000-00000000000e'
  from generate_series(1, 8) g;
grant select on mon to authenticated;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table sg as select public.staff_schedule_suggest('10000000-0000-0000-0000-0000005c9e01') r;
select pg_temp.check('suggestion counts the 7 visits from the last 18 months (not the one 2 years ago)',
  (select (r ->> 'visits')::int = 7 from sg));
select pg_temp.check('suggestion: usually Monday at 3:30 PM, afternoon (3 to 5)',
  (select r ->> 'topDay' = 'mon' and r ->> 'usualTime' = '15:30' and r -> 'times' = '["afternoon"]'::jsonb from sg));
select pg_temp.check('no "can''t arrive before" suggested when they have come in the morning too',
  (select r -> 'earliestTime' = 'null'::jsonb from sg));
select pg_temp.check('suggestion: only Monday makes the days list (one Saturday in 7 is under 20%)',
  (select r -> 'days' = '["mon"]'::jsonb and (r ->> 'saturdays')::int = 1 from sg));
select pg_temp.check('suggestion: every 4 weeks, worked out from the pet''s own visits',
  (select (r ->> 'howOften')::int = 4 and (r -> 'pets' -> 0 ->> 'weeks')::int = 4 and (r -> 'pets' -> 0 ->> 'name') = 'Dog Prof' from sg));
select pg_temp.check('6 of 7 on the same day and time = looks firm',
  (select (r ->> 'looksFirm')::boolean from sg));
select pg_temp.check('a client with no visits gets visits = 0 and nothing else guessed',
  (select (r ->> 'visits')::int = 0 and r -> 'topDay' is null from (select public.staff_schedule_suggest('10000000-0000-0000-0000-0000005c9e02') r) x));

insert into public.schedule_profiles (client_id, days, times, usual_time, firm, how_often, spacing, holiday, set_dates, notes, updated_by)
values ('10000000-0000-0000-0000-0000005c9e01', '{mon}', '{afternoon,evening}', '15:30', true, 4, 'exact', 'next_week', '{}', 'School pick-up first', null);
select pg_temp.check('staff can save a profile; who and when are filled in by the database',
  (select updated_by = '00000000-0000-0000-0000-00000000000e' and firm and holiday = 'next_week'
     from public.schedule_profiles where client_id = '10000000-0000-0000-0000-0000005c9e01'));
select pg_temp.check('the old "after3" and anything outside morning / midday / afternoon / evening are refused',
  (select pg_temp.try($$update public.schedule_profiles set times = '{after3}' where client_id = '10000000-0000-0000-0000-0000005c9e01'$$)));
select pg_temp.check('"can''t arrive before" 5:30 PM can be saved',
  (select pg_temp.try($$update public.schedule_profiles set earliest_time = '17:30' where client_id = '10000000-0000-0000-0000-0000005c9e01'$$) = false));
select pg_temp.check('Sunday is refused (closed)',
  (select pg_temp.try($$update public.schedule_profiles set days = '{sun}' where client_id = '10000000-0000-0000-0000-0000005c9e01'$$)));
select pg_temp.check('every 8 weeks is refused (2 to 6 only)',
  (select pg_temp.try($$update public.schedule_profiles set how_often = 8 where client_id = '10000000-0000-0000-0000-0000005c9e01'$$)));
select pg_temp.check('saving a staff profile doesn''t fill in the client''s own preferences (their sign-up screen still shows)',
  not exists (select 1 from public.client_preferences where client_id = '10000000-0000-0000-0000-0000005c9e01'));

reset role;
reset request.jwt.claim.sub;
set role anon;
select pg_temp.check('clients and the public can''t read profiles',
  (select pg_temp.try($$select count(*) from public.schedule_profiles$$)));
select pg_temp.check('clients and the public can''t ask for a suggestion',
  (select pg_temp.try($$select public.staff_schedule_suggest('10000000-0000-0000-0000-0000005c9e01')$$)));
reset role;
