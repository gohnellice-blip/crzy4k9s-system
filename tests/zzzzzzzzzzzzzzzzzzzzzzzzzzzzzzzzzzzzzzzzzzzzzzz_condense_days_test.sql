\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.booking_rules set active = false where key = 'short_visits_beside';  -- tested in its own file (89)
-- A weekday E (20-45 days out) where Ellice has nothing within 2 weeks either side.
create temp table e85 as
select x.d from generate_series(current_date + 20, current_date + 45, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 4
   and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and a.status in ('booked', 'done')
                      and private.local_date(a.starts_at) between x.d - 14 and x.d + 14)
   and not exists (select 1 from public.time_off o where o.staff_id = '00000000-0000-0000-0000-00000000000e'
                      and private.local_date(o.starts_at) between x.d - 14 and x.d + 14)
 order by 1 limit 1;
select pg_temp.check('85 set-up: found a quiet stretch for Ellice', (select count(*) = 1 from e85));
update public.staff set empty_day_start = '11:00' where id = '00000000-0000-0000-0000-00000000000e';
create temp table nail85 as select id from public.services where name = 'Nail Trim, single';

select pg_temp.check('85a: with no working day nearby, an empty day offers one time, not before Ellice''s 11 am',
  (select count(*) = 1 and bool_and(private.local_time(t) >= '11:00')
     from e85, nail85, private.client_starts('20000000-0000-0000-0000-0000000000c5', nail85.id, e85.d) t));

-- A real client booking 1 day later (13:00-14:00) with room beside it.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000085a1', '10000000-0000-0000-0000-0000000000c5',
       (d + 1 + time '13:00') at time zone 'America/Toronto', (d + 1 + time '14:00') at time zone 'America/Toronto', 'booked' from e85;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000085a1', '00000000-0000-0000-0000-00000000000e');
select pg_temp.check('85b: the working day next door has times',
  (select count(*) > 0 from e85, nail85, private.client_starts('20000000-0000-0000-0000-0000000000c5', nail85.id, e85.d + 1) t));
select pg_temp.check('85c: so the empty day offers nothing (condensing)',
  (select count(*) = 0 from e85, nail85, private.client_starts('20000000-0000-0000-0000-0000000000c5', nail85.id, e85.d) t));
select pg_temp.check('85d: staff can still book the empty day',
  (select count(*) > 0 from e85, nail85, private.starts_for('20000000-0000-0000-0000-0000000000c5', nail85.id, e85.d) t));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000085a1';

-- Personal appointment 11:00-11:30 for Ellice: 30 min travel each side by default.
insert into public.clients (id, first_name, last_name, phone) values ('10000000-0000-0000-0000-0000000085b1', 'Personal', 'Ellice', '+19055550185');
update public.staff set personal_client_id = '10000000-0000-0000-0000-0000000085b1' where id = '00000000-0000-0000-0000-00000000000e';
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000085b1', '10000000-0000-0000-0000-0000000085b1',
       (d + time '11:00') at time zone 'America/Toronto', (d + time '11:30') at time zone 'America/Toronto', 'booked' from e85;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000085b1', '00000000-0000-0000-0000-00000000000e');
do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000e',
    ((select d from e85) + time '11:30') at time zone 'America/Toronto', ((select d from e85) + time '12:30') at time zone 'America/Toronto', 'groom', false);
  raise notice 'FAIL 85e: right after a personal appt is travel time';
exception when others then
  raise notice '% 85e: right after a personal appt is travel time', case when sqlerrm like '%away from the salon%' then 'PASS' else 'FAIL (' || sqlerrm || ')' end;
end $$;
do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000e',
    ((select d from e85) + time '12:00') at time zone 'America/Toronto', ((select d from e85) + time '13:00') at time zone 'America/Toronto', 'groom', false);
  raise notice 'PASS 85f: once back (30 min after), bookings are fine';
exception when others then raise notice 'FAIL 85f: once back, bookings are fine (%)', sqlerrm;
end $$;
update public.appointments set away_after_min = 0 where id = '30000000-0000-0000-0000-0000000085b1';
do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000e',
    ((select d from e85) + time '11:30') at time zone 'America/Toronto', ((select d from e85) + time '12:30') at time zone 'America/Toronto', 'groom', false);
  raise notice 'PASS 85g: travel time can be changed per appointment (none after)';
exception when others then raise notice 'FAIL 85g: travel time can be changed (%)', sqlerrm;
end $$;
delete from public.appointments where id = '30000000-0000-0000-0000-0000000085b1';
update public.staff set personal_client_id = null where id = '00000000-0000-0000-0000-00000000000e';
delete from public.clients where id = '10000000-0000-0000-0000-0000000085b1';
update public.booking_rules set active = false where key = 'condense_days';
select pg_temp.check('85h: condensing can be switched off (booking_rules condense_days)',
  (select count(*) >= 1 from e85, nail85, private.client_starts('20000000-0000-0000-0000-0000000000c5', nail85.id, e85.d) t));
update public.booking_rules set active = true where key = 'condense_days';
update public.staff set empty_day_start = null where id = '00000000-0000-0000-0000-00000000000e';
reset role;
update public.booking_rules set active = true where key = 'short_visits_beside';
