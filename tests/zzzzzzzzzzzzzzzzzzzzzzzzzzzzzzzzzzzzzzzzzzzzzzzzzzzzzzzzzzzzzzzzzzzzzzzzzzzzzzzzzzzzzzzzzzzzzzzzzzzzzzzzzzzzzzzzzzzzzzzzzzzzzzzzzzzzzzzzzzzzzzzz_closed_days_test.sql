-- Tests: closed days block every groomer and stay in step with the list (Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('CD0: next year''s closures are loaded (Easter Monday, Dec 16, Family Day)',
  exists (select 1 from public.closed_days where day = '2027-03-29') and exists (select 1 from public.closed_days where day = '2027-12-16')
  and exists (select 1 from public.closed_days where day = '2028-02-21'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_closed_day_add(date '2029-06-12', 'Test holiday');
reset role;
select pg_temp.check('CD1: adding a day gives every active groomer all-day "Closed:" time off',
  (select count(*) from public.time_off where reason = 'Closed: Test holiday'
     and starts_at = (date '2029-06-12')::timestamp at time zone 'America/Toronto')
  = (select count(*) from public.staff where active and role in ('owner', 'groomer')));
create temp table cd_err (msg text); grant all on cd_err to authenticated, anon;
do $$ begin
  perform private.check_house_rules('00000000-0000-0000-0000-00000000000e',
    ((date '2029-06-12')::timestamp + time '10:00') at time zone 'America/Toronto',
    ((date '2029-06-12')::timestamp + time '10:30') at time zone 'America/Toronto', 'nails');
  insert into cd_err values ('none');
exception when others then insert into cd_err values (sqlerrm); end $$;
select pg_temp.check('CD2: booking that day is refused by the existing rules', (select msg like '%is off that day%' from cd_err));
set role authenticated;
select public.staff_closed_day_remove(date '2029-06-12');
reset role;
select pg_temp.check('CD3: removing the day removes the time off',
  not exists (select 1 from public.time_off where reason = 'Closed: Test holiday'));
-- A day with a booked visit is refused.
set session_replication_role = replica;
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-0000000032c1', 'TEST Closed', '905-555-3201');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000032c1', '10000000-0000-0000-0000-0000000032c1',
   ((date '2029-06-13')::timestamp + time '10:00') at time zone 'America/Toronto',
   ((date '2029-06-13')::timestamp + time '11:00') at time zone 'America/Toronto', 'booked', true);
set session_replication_role = origin;
truncate cd_err;
set role authenticated;
do $$ begin perform public.staff_closed_day_add(date '2029-06-13', 'Clash'); insert into cd_err values ('none');
exception when others then insert into cd_err values (sqlerrm); end $$;
reset role;
select pg_temp.check('CD4: a day with booked visits is refused (use Closed today instead)',
  (select msg like '1 visit(s) are already booked%' from cd_err) and not exists (select 1 from public.closed_days where reason = 'Clash'));
set role anon;
truncate cd_err;
do $$ begin perform 1 from public.closed_days; insert into cd_err values ('none');
exception when others then insert into cd_err values ('denied'); end $$;
reset role;
select pg_temp.check('CD5: clients can''t read the list', (select msg = 'denied' from cd_err));
