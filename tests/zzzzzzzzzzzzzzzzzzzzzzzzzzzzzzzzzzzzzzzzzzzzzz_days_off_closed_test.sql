\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;

-- A free weekday far ahead (no bookings for Ellice).
create temp table off84 as select d from generate_series(current_date + 40, current_date + 60, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 5
   and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and private.local_date(a.starts_at) = x.d)
 order by d limit 1;
create temp table off84b as select d from generate_series(current_date + 61, current_date + 80, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 5
   and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and private.local_date(a.starts_at) = x.d)
 order by d limit 1;

-- Bug 1: a DaySmart-style day off (9 am - 7 pm) closes the whole day, 7-8 pm included.
insert into public.time_off (staff_id, starts_at, ends_at, reason)
select '00000000-0000-0000-0000-00000000000e', (d + time '09:00') at time zone 'America/Toronto', (d + time '19:00') at time zone 'America/Toronto', 'Time block (from DaySmart)' from off84;
do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000e',
    ((select d from off84) + time '19:00') at time zone 'America/Toronto', ((select d from off84) + time '19:10') at time zone 'America/Toronto', 'nails', false);
  raise notice 'FAIL 84a: 7 pm on a 9-7 day off is refused';
exception when others then
  raise notice '% 84a: 7 pm on a 9-7 day off is refused', case when sqlerrm like '%off that day%' then 'PASS' else 'FAIL (' || sqlerrm || ')' end;
end $$;
select pg_temp.check('84b: clients see no times at all on a day off',
  (select count(*) = 0 from off84, private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from off84)) t));
select pg_temp.check('84c: staff see no times on a day off either (unless they book outside the rules)',
  (select count(*) = 0 from off84, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from off84)) t));
delete from public.time_off where reason = 'Time block (from DaySmart)';

-- A short personal block (1 hour) does not close the day and does not open it.
insert into public.time_off (staff_id, starts_at, ends_at, reason)
select '00000000-0000-0000-0000-00000000000e', (d + time '13:00') at time zone 'America/Toronto', (d + time '14:00') at time zone 'America/Toronto', 'Dentist' from off84;
select pg_temp.check('84e: a 1-hour personal block leaves an empty day empty (at most its first time, nothing beside the block)',
  (select count(*) <= 1 and coalesce(bool_and(private.local_time(t) not in ('14:00', '12:45', '12:30')), true) from off84, private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from off84)) t));
delete from public.time_off where reason = 'Dentist';

-- Bug 2: a personal appointment (staff's own personal client) never opens a day.
insert into public.clients (id, first_name, last_name, phone) values ('10000000-0000-0000-0000-0000000084a1', 'Personal', 'Ellice', '+19055550184');
update public.staff set personal_client_id = '10000000-0000-0000-0000-0000000084a1' where id = '00000000-0000-0000-0000-00000000000e';
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000084a1', '10000000-0000-0000-0000-0000000084a1', (d + time '11:00') at time zone 'America/Toronto', (d + time '11:30') at time zone 'America/Toronto', 'booked' from off84b;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000084a1', '00000000-0000-0000-0000-00000000000e');
select pg_temp.check('84f: a day with only a personal appointment is still an empty day (at most one first time, not times beside it)',
  (select count(*) <= 1 from off84b, private.client_starts('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from off84b)) t));
select pg_temp.check('84g: the personal appointment still blocks its own time',
  not exists (select 1 from off84b, private.starts_for('20000000-0000-0000-0000-0000000000c5', (select id from public.services where name = 'Nail Trim, single'), (select d from off84b)) t
               where t = (d + time '11:00') at time zone 'America/Toronto'));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000084a1';
update public.staff set personal_client_id = null where id = '00000000-0000-0000-0000-00000000000e';
delete from public.clients where id = '10000000-0000-0000-0000-0000000084a1';

select pg_temp.check('84h: declined text is warm and invites a new time or a text',
  (select value ->> 'declined' from public.app_settings where key = 'text_templates') like 'Hi {first}, we''re sorry, we can''t fit {pets} in on {day} at {time}. {message}Please pick another date and time: {link} or reply here and we''ll get back to you as soon as we can.%');
