-- Tests: after 3 PM a full groom must be short and follow straight on from another visit (Dec 19).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
-- The error message check_slot raises ('' when the time is allowed).
create or replace function pg_temp.why(st uuid, a timestamptz, mins int, cat text) returns text language plpgsql as
  $$ begin perform private.check_slot(st, a, a + make_interval(mins => mins), cat, false); return '';
     exception when others then return sqlerrm; end $$;
reset role;
create temp table grm as select staff_id as id from private.groomers_for((select id from public.services where name = 'Haircut Coat, up to 20 lb'), 'dog') where role = 'lead' limit 1;
-- A Tuesday about 5 weeks out.
create temp table dy as select (current_date + 35 + ((2 - extract(dow from current_date + 35)::integer + 7) % 7))::date d;
create or replace function pg_temp.at(hhmm text) returns timestamptz language sql as
  $$ select ((select d from dy) + hhmm::time) at time zone 'America/Toronto' $$;
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-0000001a7e01', 'Latepick', '905-555-0621', 'LATEPICK23');
select pg_temp.check('rule is on: 3 PM, 90 minutes, follows within 15 minutes',
  (select value ->> 'after' = '15:00' and (value ->> 'maxMinutes')::int = 90 from public.app_settings where key = 'late_full_groom'));
select pg_temp.check('a groom starting at 2 PM on an empty afternoon is fine (before 3 PM)',
  pg_temp.why((select id from grm), pg_temp.at('14:00'), 120, 'groom') not like 'After %');
select pg_temp.check('a 60-minute groom at 3:30 PM with nothing before it is refused',
  pg_temp.why((select id from grm), pg_temp.at('15:30'), 60, 'groom') like 'After 3:00 PM, a full groom is booked only if%');
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-0000001a7a01', '10000000-0000-0000-0000-0000001a7e01', pg_temp.at('14:00'), pg_temp.at('15:30'), 'booked');
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000001a7a01', (select id from grm));
select pg_temp.check('right after a visit that ends at 3:30, a 60-minute bath at 3:30 is allowed',
  pg_temp.why((select id from grm), pg_temp.at('15:30'), 60, 'bath_tidy') not like 'After %');
select pg_temp.check('starting 15 minutes after it (3:45) still counts as following on',
  pg_temp.why((select id from grm), pg_temp.at('15:45'), 60, 'groom') not like 'After %');
select pg_temp.check('starting 30 minutes after it (4:00) is a gap: refused',
  pg_temp.why((select id from grm), pg_temp.at('16:00'), 60, 'groom') like 'After %');
select pg_temp.check('a 120-minute groom right after it is too long: refused',
  pg_temp.why((select id from grm), pg_temp.at('15:30'), 120, 'groom') like 'After %');
select pg_temp.check('nail trims after 3 PM are not affected',
  pg_temp.why((select id from grm), pg_temp.at('16:30'), 15, 'nails') not like 'After %');
grant select on grm, dy to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select set_config('crzy.skip_rules', 'on', false);
select pg_temp.check('staff "Book anyway" can still put a long groom at 4 PM',
  pg_temp.why((select id from grm), pg_temp.at('16:00'), 120, 'groom') not like 'After %');
select set_config('crzy.skip_rules', '', false);
reset role;
reset request.jwt.claim.sub;
