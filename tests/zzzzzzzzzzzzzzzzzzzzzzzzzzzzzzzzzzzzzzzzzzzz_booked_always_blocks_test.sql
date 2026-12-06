-- Tests: paste-in 82 (imported "allowed to overlap" bookings still block open times).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table d82 as select (current_date + 20 + ((1 - extract(dow from current_date + 20)::int + 7) % 7))::date as d;  -- a Monday 3+ weeks out
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-0000000082a1', 'Rae', '905-555-0821', 'RAERAERA82');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000082a1', '10000000-0000-0000-0000-0000000082a1', 'Bolt', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap)
select '30000000-0000-0000-0000-0000000082a1', '10000000-0000-0000-0000-0000000082a1',
       (d + time '13:00') at time zone 'America/Toronto', (d + time '14:00') at time zone 'America/Toronto', 'booked', 'daysmart', true from d82;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000082a1', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
select pg_temp.check('a booking imported as "allowed to overlap" still blocks its time in open times',
  not exists (select 1 from d82, private.starts_for('20000000-0000-0000-0000-0000000082a1',
                (select id from public.services where name = 'Nail Trim, single'), d, '00000000-0000-0000-0000-00000000000e') t
               where private.local_time(t) >= '13:00' and private.local_time(t) < '14:00'));
