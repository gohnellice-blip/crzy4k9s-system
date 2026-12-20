-- Tests: the draft year builder (Dec 20). Nothing is booked or texted; firm first; cats to Shauntra; closed days.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
-- Working hours for the test groomers (the live ones come from a migration).
insert into public.staff_hours (staff_id, weekday, kind, start_time, end_time)
select s.id, d, 'work', '09:00', '20:00' from public.staff s cross join generate_series(1, 6) d
 where s.id in ('00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-00000000000a')
   and not exists (select 1 from public.staff_hours h where h.staff_id = s.id and h.weekday = d);
insert into public.clients (id, first_name, phone) values
  ('10000000-0000-0000-0000-0000000034f1', 'TEST Firm', '905-555-3401'),
  ('10000000-0000-0000-0000-0000000034f2', 'TEST Flex', '905-555-3402'),
  ('10000000-0000-0000-0000-0000000034f3', 'TEST Kitty', '905-555-3403');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000034f1', '10000000-0000-0000-0000-0000000034f1', 'Firmo', 'dog'),
  ('20000000-0000-0000-0000-0000000034f2', '10000000-0000-0000-0000-0000000034f2', 'Flexo', 'dog'),
  ('20000000-0000-0000-0000-0000000034f3', '10000000-0000-0000-0000-0000000034f3', 'Mitts', 'cat');
-- 6 past visits each, 4 weeks apart, 1 hour, last one 3 weeks ago.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-0000000034' || c || k)::uuid, ('10000000-0000-0000-0000-0000000034f' || c)::uuid,
       ((current_date - 21 - 28 * (k - 1)) + time '10:00') at time zone 'America/Toronto',
       ((current_date - 21 - 28 * (k - 1)) + time '11:00') at time zone 'America/Toronto', 'done', true
  from generate_series(1, 3) c, generate_series(1, 6) k;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, ('20000000-0000-0000-0000-0000000034f' || right(a.client_id::text, 1))::uuid,
       case when a.client_id::text like '%f3' then 'Long Haired Feline Full Service' else 'Small Full Service Grooming' end, 80
  from public.appointments a where a.client_id::text like '10000000-0000-0000-0000-0000000034f_';
insert into public.appointment_staff (appointment_id, staff_id)
select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id::text like '10000000-0000-0000-0000-0000000034f_';
set session_replication_role = origin;
-- The firm client: Tuesdays at 10, every 4 weeks, only then.
insert into public.schedule_profiles (client_id, days, times, usual_time, firm, how_often, holiday)
values ('10000000-0000-0000-0000-0000000034f1', '{tue}', '{morning}', '10:00', true, 4, 'same_week');

create temp table yd_before as select (select count(*) from public.appointments) appts, (select count(*) from public.messages) msgs;
grant select on yd_before to authenticated;
create temp table yd (k text, v jsonb); grant all on yd to authenticated, anon;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into yd select 'start', public.staff_year_draft_start(make_date(extract(year from now())::int + 1, 3, 1));
reset role;
select pg_temp.check('YD1: the firm household comes before the flexible one in the same tier, the cat goes to Shauntra',
  (select u1.rank < u2.rank and u1.firm and not u2.firm and u1.tier = u2.tier
     from public.schedule_draft_units u1, public.schedule_draft_units u2
    where u1.draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start') and u2.draft_id = u1.draft_id
      and u1.client_id = '10000000-0000-0000-0000-0000000034f1' and u2.client_id = '10000000-0000-0000-0000-0000000034f2')
  and (select staff_id = '00000000-0000-0000-0000-00000000000a' from public.schedule_draft_units
        where draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start') and client_id = '10000000-0000-0000-0000-0000000034f3'));
-- Close the firm client's first wanted Tuesday, to test the holiday move.
insert into public.closed_days (day, reason)
select first_date, 'Test closure' from public.schedule_draft_units
 where draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start') and client_id = '10000000-0000-0000-0000-0000000034f1'
on conflict (day) do nothing;
set role authenticated;
do $$ declare r jsonb; n int := 0; begin
  loop
    r := public.staff_year_draft_step((select (v ->> 'draft')::uuid from yd where k = 'start'));
    n := n + 1;
    exit when (r ->> 'left')::int = 0 or n > 200;
  end loop;
  insert into yd values ('steps', to_jsonb(n));
end $$;
insert into yd select 'report', public.staff_year_draft_report((select (v ->> 'draft')::uuid from yd where k = 'start'));
reset role;
select pg_temp.check('YD2: the draft finishes and is ready',
  (select status = 'ready' from public.schedule_drafts where id = (select (v ->> 'draft')::uuid from yd where k = 'start')));
select pg_temp.check('YD3: nothing was booked and nothing was texted',
  (select appts = (select count(*) from public.appointments) and msgs = (select count(*) from public.messages) from yd_before));
select pg_temp.check('YD4: the firm client: every visit on a Tuesday at 10:00, 8+ placed in the year (others clash with test bookings)',
  (select count(*) between 8 and 14
          and bool_and(extract(dow from private.local_date(starts_at)) = 2 and private.local_time(starts_at) = '10:00')
     from public.schedule_draft_visits where draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start')
      and client_id = '10000000-0000-0000-0000-0000000034f1' and starts_at is not null and how <> 'holiday'));
select pg_temp.check('YD5: their closed Tuesday moved to another day that same week',
  (select how = 'holiday' and date_trunc('week', private.local_date(starts_at)) = date_trunc('week', wanted)
          and private.local_date(starts_at) <> wanted
     from public.schedule_draft_visits where draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start')
      and client_id = '10000000-0000-0000-0000-0000000034f1' order by wanted limit 1));
select pg_temp.check('YD6: no two draft visits overlap for the same groomer',
  not exists (select 1 from public.schedule_draft_visits a join public.schedule_draft_visits b
                on a.draft_id = b.draft_id and a.id < b.id and a.staff_id = b.staff_id
               and a.starts_at < b.ends_at and b.starts_at < a.ends_at
             where a.draft_id = (select (v ->> 'draft')::uuid from yd where k = 'start')));
select pg_temp.check('YD7: no draft visit lands on a closed day or a Sunday',
  not exists (select 1 from public.schedule_draft_visits v
               where v.draft_id = (select (v2 ->> 'draft')::uuid from yd y(k2, v2) where k2 = 'start') and v.starts_at is not null
                 and (extract(dow from private.local_date(v.starts_at)) = 0
                      or exists (select 1 from public.closed_days c where c.day = private.local_date(v.starts_at)))));
select pg_temp.check('YD8: the report has groomer totals, a problem list and a gap list',
  (select jsonb_typeof(v -> 'perGroomer') = 'array' and jsonb_typeof(v -> 'problems') = 'array'
          and jsonb_typeof(v -> 'gapDays') = 'array' and (v ->> 'visits')::int > 30 from yd where k = 'report'));
select pg_temp.check('YD9: the flexible client and the cat are back to back with others, not alone on empty days, where they can be',
  (select count(*) filter (where n = 1) <= count(*) / 2 from (
     select private.local_date(v.starts_at) d, v.staff_id, count(*) over (partition by private.local_date(v.starts_at), v.staff_id) n
       from public.schedule_draft_visits v where v.draft_id = (select (v2 ->> 'draft')::uuid from yd y(k2, v2) where k2 = 'start')
        and v.starts_at is not null) z));
set role anon;
truncate yd;
do $$ begin perform 1 from public.schedule_draft_visits; insert into yd values ('anon', '"read"');
exception when others then insert into yd values ('anon', '"denied"'); end $$;
reset role;
select pg_temp.check('YD10: clients can''t read drafts', (select v = '"denied"' from yd where k = 'anon'));
