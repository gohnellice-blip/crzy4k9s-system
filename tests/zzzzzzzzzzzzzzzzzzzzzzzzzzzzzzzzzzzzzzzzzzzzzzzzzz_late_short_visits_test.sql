\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.staff set online_end_by = '18:00', online_end_flex = true where id = '00000000-0000-0000-0000-00000000000e';
update public.staff set online_end_by = '16:00', online_end_flex = false where id = '00000000-0000-0000-0000-00000000000a';
update public.booking_rules set active = false where key = 'condense_days';
create temp table d88 as
select x.d from generate_series(current_date + 20, current_date + 45, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 4
   and not exists (select 1 from public.appointments a where private.local_date(a.starts_at) between x.d - 1 and x.d + 1)
   and not exists (select 1 from public.time_off o where private.local_date(o.starts_at) between x.d - 1 and x.d + 1)
 order by 1 limit 1;
select pg_temp.check('88 set-up: found a quiet day', (select count(*) = 1 from d88));
create temp table n88 as select id from public.services where name = 'Nail Trim, single';
create temp table pp88 as select id from public.services where name = 'Puppy or Kitten Program, up to 5 months';
-- Ellice grooms 16:30-18:00 (the day's last pickup is 6 pm).
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000088a1', '10000000-0000-0000-0000-0000000000c5',
       (d + time '16:30') at time zone 'America/Toronto', (d + time '18:00') at time zone 'America/Toronto', 'booked' from d88;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000088a1', '00000000-0000-0000-0000-00000000000e');
insert into public.appointment_items (appointment_id, pet_id, service_id)
select '30000000-0000-0000-0000-0000000088a1', '20000000-0000-0000-0000-0000000000c5', id from public.services where name = 'Full Service, up to 20 lb';

select pg_temp.check('88a: a nail trim right after the last groom (ends 6:10) is offered online',
  exists (select 1 from d88, n88, private.client_starts('20000000-0000-0000-0000-0000000000c5', n88.id, d88.d) t
           where t = (d88.d + time '18:00') at time zone 'America/Toronto'));
create temp table e88 as select ((select d from d88) + time '18:00') at time zone 'America/Toronto' s;
select pg_temp.check('88b: up to 30 min after the last pickup is fine; later is not',
  private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88) + interval '20 minutes', (select s from e88) + interval '30 minutes',
                        '20000000-0000-0000-0000-0000000000c5', (select id from n88))
  and not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88) + interval '30 minutes', (select s from e88) + interval '40 minutes',
                        '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
-- A nail trim booked 6:00-6:10 doesn't push the line later (no chaining to 8 pm).
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000088a2', '10000000-0000-0000-0000-0000000000c5', s, s + interval '10 minutes', 'booked' from e88;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000088a2', '00000000-0000-0000-0000-00000000000e');
insert into public.appointment_items (appointment_id, pet_id, service_id) select '30000000-0000-0000-0000-0000000088a2', '20000000-0000-0000-0000-0000000000c5', id from n88;
select pg_temp.check('88c: short visits don''t chain the day later',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88) + interval '30 minutes', (select s from e88) + interval '40 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000088a2';
select pg_temp.check('88d: not for a longer visit (puppy program)',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88), (select s from e88) + interval '60 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from pp88)));
select set_config('crzy.flagged', 'yes', false);
select pg_temp.check('88e: not for flagged answers',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88), (select s from e88) + interval '10 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
select set_config('crzy.flagged', '', false);
update public.pets set estimate_hold = 'test' where id = '20000000-0000-0000-0000-0000000000c5';
select pg_temp.check('88f: not with an estimate pending',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88), (select s from e88) + interval '10 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
update public.pets set estimate_hold = null where id = '20000000-0000-0000-0000-0000000000c5';
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000088a3', '10000000-0000-0000-0000-0000000000c5', (d - 60 + time '10:00') at time zone 'America/Toronto', (d - 60 + time '10:10') at time zone 'America/Toronto', 'done' from d88;
insert into public.appointment_items (appointment_id, pet_id, service_id) select '30000000-0000-0000-0000-0000000088a3', '20000000-0000-0000-0000-0000000000c5', id from n88;
select pg_temp.check('88g: not when overdue (Catch-up / Reset)',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid], (select s from e88), (select s from e88) + interval '10 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000088a3';
select pg_temp.check('88h: Shauntra keeps her 4 pm, even for short visits',
  not private.online_end_ok(array['00000000-0000-0000-0000-00000000000a'::uuid], (select s from e88), (select s from e88) + interval '10 minutes',
                            '20000000-0000-0000-0000-0000000000c5', (select id from n88)));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000088a1';
update public.staff set online_end_by = null, online_end_flex = false;
update public.booking_rules set active = true where key = 'condense_days';
