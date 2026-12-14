-- 113: rebooking rules.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as $$
begin raise notice '% %', case when coalesce(ok, false) then 'PASS' else 'FAIL' end, label; end $$;
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-000000113a01', 'TEST Rebook', '905-555-1130');
insert into public.pets (id, client_id, name, species, weight_lbs)
select ('20000000-0000-0000-0000-000000113a0' || n)::uuid, '10000000-0000-0000-0000-000000113a01', 'R' || n, 'dog', 15 from generate_series(1, 3) n;
create temp table s113 as select
  (select id from public.services where name = 'Short Coat, up to 20 lb') groom,
  (select id from public.services where name = 'Nail Trim, single') single,
  (now() at time zone 'America/Toronto')::date today;
grant select on s113 to authenticated;
-- R1: groom 70 days ago, nail trim 10 days ago. R2: groom booked for today. R3: three nail visits, 40 days apart.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-000000113b0' || n)::uuid, '10000000-0000-0000-0000-000000113a01',
       now() - make_interval(days => ago), now() - make_interval(days => ago) + interval '30 minutes', st, true
  from (values (1, 70, 'done'), (2, 10, 'done'), (3, 0, 'booked'), (4, 80, 'done'), (5, 40, 'done'), (6, 0, 'booked')) v(n, ago, st);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000113b01'::uuid, '20000000-0000-0000-0000-000000113a01'::uuid, null::uuid, 'Small Full Service Grooming', 80
union all select '30000000-0000-0000-0000-000000113b02'::uuid, '20000000-0000-0000-0000-000000113a01'::uuid, single, 'Nail Trim, single', 44 from s113
union all select '30000000-0000-0000-0000-000000113b03'::uuid, '20000000-0000-0000-0000-000000113a02'::uuid, groom, 'Short Coat, up to 20 lb', 60 from s113
union all select ('30000000-0000-0000-0000-000000113b0' || n)::uuid, '20000000-0000-0000-0000-000000113a03'::uuid, single, 'Nail Trim, single', 44 from s113, generate_series(4, 6) n;
set session_replication_role = origin;

select pg_temp.check('113a: a nail trim does not restart the 6-week clock (DaySmart groom 70 days ago = 28 days late)',
  private.days_late_for('20000000-0000-0000-0000-000000113a01'::uuid, (select today from s113)) = 28);
select pg_temp.check('113b: staff rebooking counts the visit already on the calendar (6 weeks on = 0, 7 = 7 days late)',
  private.staff_days_late('20000000-0000-0000-0000-000000113a02'::uuid, (select today + 42 from s113)) = 0
  and private.staff_days_late('20000000-0000-0000-0000-000000113a02'::uuid, (select today + 49 from s113)) = 7);
select pg_temp.check('113c: the program is Puppies & Kittens 2 and the 8-week nail plan is retired',
  (select count(*) = 2 from public.services where name like 'Puppies & Kittens 2, %')
  and not (select active from public.services where name = 'Nail Trim, up to 8-week plan'));
select pg_temp.check('113d: Shauntra can do everything', (select bool_and(can_track_others) from public.staff where active));
do $$ begin
  insert into public.schedule_plans (client_id, pet_id, service_id, interval_weeks, status)
  select '10000000-0000-0000-0000-000000113a01', '20000000-0000-0000-0000-000000113a01'::uuid, groom, 8, 'proposed' from s113;
  perform pg_temp.check('113e: no 8-week full service plan', false);
exception when others then perform pg_temp.check('113e: no 8-week full service plan', sqlerrm like '%6 weeks or less%'); end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
create temp table e113 as select
  public.staff_estimate('20000000-0000-0000-0000-000000113a02', groom, today + 42) on_time,
  public.staff_estimate('20000000-0000-0000-0000-000000113a02', groom, today + 84) late from s113;
select pg_temp.check('113f: the estimate follows the date; last price comes with it',
  (select (on_time ->> 'daysLate')::int = 0 and (late ->> 'daysLate')::int = 42 and (on_time ->> 'lastPrice')::numeric = 60
      and (late ->> 'price')::numeric > (on_time ->> 'price')::numeric from e113));
create temp table b113 as select public.staff_book('20000000-0000-0000-0000-000000113a02'::uuid, groom,
  ((today + 400)::timestamp + time '10:00') at time zone 'America/Toronto', 0, 0, null, null, 60, true) id from s113;
select pg_temp.check('113g: booking saves the price on the screen',
  (select quoted_price = 60 from public.appointment_items where appointment_id = (select id from b113)));
reset role;

update public.appointments set status = 'done' where id = '30000000-0000-0000-0000-000000113b06';
select pg_temp.check('113h: late two visits in a row = one card, nothing else changes',
  (select count(*) = 1 from public.requests where details ->> 'lateTwice' = '20000000-0000-0000-0000-000000113a03' and not done));

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', false);
select public.staff_help('30000000-0000-0000-0000-000000113b03', true);
select public.staff_help('30000000-0000-0000-0000-000000113b03', false);
reset role;
select pg_temp.check('113i: a helped tap stopped within a minute saves nothing',
  (select count(*) = 0 from public.visit_help where appointment_id = '30000000-0000-0000-0000-000000113b03'));
insert into public.visit_help (appointment_id, staff_id, recorded_by, started_at, ended_at)
values ('30000000-0000-0000-0000-000000113b03', '00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-00000000000e', now() - interval '9 minutes', now());
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select public.staff_help_remove('30000000-0000-0000-0000-000000113b03', '00000000-0000-0000-0000-00000000000e');
reset role;
select pg_temp.check('113j: Shauntra can remove anyone''s helped time',
  (select count(*) = 0 from public.visit_help where appointment_id = '30000000-0000-0000-0000-000000113b03'));
