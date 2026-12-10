-- Tests: paste-in 89 (short visits sit beside the day; left-alone warning; move outside the rules).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
-- true if the slot is allowed for Ellice
create or replace function pg_temp.ok(s timestamptz, mins integer, cat text, ex uuid default null) returns boolean language plpgsql as
  $$ begin perform private.check_slot('00000000-0000-0000-0000-00000000000e', s, s + make_interval(mins => mins), cat, false, ex); return true;
     exception when others then return false; end $$;
reset role;
update public.booking_rules set active = false where key = 'condense_days';
update public.staff set nail_weekdays = '{}' where id = '00000000-0000-0000-0000-00000000000e';
create temp table d89 as
select x.d from generate_series(current_date + 20, current_date + 45, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 2 and 4
   and not exists (select 1 from public.appointments a where private.local_date(a.starts_at) between x.d - 1 and x.d + 1)
   and not exists (select 1 from public.time_off o where private.local_date(o.starts_at) between x.d - 1 and x.d + 1)
 order by 1 limit 1;
select pg_temp.check('89 set-up: found a quiet day', (select count(*) = 1 from d89));
create temp table at89 as select (d + time '13:00') at time zone 'America/Toronto' g, d from d89;

select pg_temp.check('89a: a nail trim can''t open an empty day',
  not pg_temp.ok((select g from at89) + interval '2 hours', 10, 'nails'));
update public.staff set nail_weekdays = array[extract(dow from (select d from d89))::int] where id = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('89b: …but it can on a nail day',
  pg_temp.ok((select g from at89) + interval '2 hours', 10, 'nails'));
update public.staff set nail_weekdays = '{}' where id = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('89c: a full groom can still open an empty day (staff)',
  pg_temp.ok((select g from at89), 66, 'groom'));

-- Ellice grooms 1:00-2:06.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000089a1', '10000000-0000-0000-0000-0000000000c5', g, g + interval '66 minutes', 'booked' from at89;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000089a1', '00000000-0000-0000-0000-00000000000e');
insert into public.appointment_items (appointment_id, pet_id, service_id)
select '30000000-0000-0000-0000-0000000089a1', '20000000-0000-0000-0000-0000000000c5', id from public.services where name = 'Full Service, up to 20 lb';

select pg_temp.check('89d: a nail trim within 30 min of the groom is fine (2:20)',
  pg_temp.ok((select g from at89) + interval '80 minutes', 10, 'nails'));
select pg_temp.check('89e: …but not on its own hours later (5:00)',
  not pg_temp.ok((select g from at89) + interval '4 hours', 10, 'nails'));
select pg_temp.check('89f: anything 45 min or less counts as short (a 30-min visit at 5:00 is blocked)',
  not pg_temp.ok((select g from at89) + interval '4 hours', 30, 'groom'));

-- A personal appointment at 4:30 doesn't make 5:00 "beside" anything.
insert into public.clients (id, first_name, last_name, phone) values ('10000000-0000-0000-0000-0000000089b1', 'Personal', 'Ellice', '+19055550189');
update public.staff set personal_client_id = '10000000-0000-0000-0000-0000000089b1' where id = '00000000-0000-0000-0000-00000000000e';
insert into public.appointments (id, client_id, starts_at, ends_at, status, away_before_min, away_after_min)
select '30000000-0000-0000-0000-0000000089b1', '10000000-0000-0000-0000-0000000089b1', g + interval '3 hours', g + interval '3 hours 10 minutes', 'booked', 0, 0 from at89;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000089b1', '00000000-0000-0000-0000-00000000000e');
select pg_temp.check('89g: personal time doesn''t count as a booking to sit beside',
  not pg_temp.ok((select g from at89) + interval '3 hours 20 minutes', 10, 'nails'));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000089b1';
update public.staff set personal_client_id = null where id = '00000000-0000-0000-0000-00000000000e';

update public.booking_rules set active = false where key = 'short_visits_beside';
select pg_temp.check('89h: the rule can be switched off (booking_rules short_visits_beside)',
  pg_temp.ok((select g from at89) + interval '4 hours', 10, 'nails'));
update public.booking_rules set active = true where key = 'short_visits_beside';

-- Staff books a nail trim at 2:20 (beside the groom).
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table n89 as select public.book_appointment('20000000-0000-0000-0000-0000000000c5',
  (select id from public.services where name = 'Nail Trim, single'), (select g from at89) + interval '80 minutes') id;
select pg_temp.check('89i: staff booked the nail trim beside the groom', (select id is not null from n89));
select pg_temp.check('89j: moving the groom away warns that the nail trim is left on its own',
  exists (select 1 from public.staff_left_alone('30000000-0000-0000-0000-0000000089a1') x where x.appointment_id = (select id from n89)));
select pg_temp.check('89k: the nail trim itself leaves nothing alone',
  not exists (select 1 from public.staff_left_alone((select id from n89))));
do $$ begin
  perform public.move_appointment((select id from n89), (select g from at89) + interval '4 hours');
  raise notice 'FAIL 89l: moving the nail trim to 5:00 on its own is blocked';
exception when others then
  raise notice '% 89l: moving the nail trim to 5:00 on its own is blocked', case when sqlerrm like 'Booking rule: short visits%' then 'PASS' else 'FAIL' end;
end $$;
select public.move_appointment_anyway((select id from n89), (select g from at89) + interval '4 hours');
select pg_temp.check('89m: …but staff can move it outside the rules (and it''s noted)',
  (select private.local_time(starts_at) = '17:00' and notes like '%Moved ignoring booking rules%' from public.appointments where id = (select id from n89)));
reset request.jwt.claim.sub;
set role anon;
do $$ begin
  perform public.staff_left_alone('30000000-0000-0000-0000-0000000089a1');
  raise notice 'FAIL 89n: visitors can''t use the left-alone check';
exception when others then raise notice 'PASS 89n: visitors can''t use the left-alone check';
end $$;
reset role;
delete from public.appointments where id in ('30000000-0000-0000-0000-0000000089a1', (select id from n89));
update public.booking_rules set active = true where key = 'condense_days';
