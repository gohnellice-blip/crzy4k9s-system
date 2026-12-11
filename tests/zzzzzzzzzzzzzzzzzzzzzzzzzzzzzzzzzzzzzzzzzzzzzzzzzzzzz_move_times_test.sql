-- Tests: Move shows the open times (paste-in 91).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day('2031-05-13');
reset request.jwt.claim.sub;
create temp table mt_appt as
  select ast.appointment_id as id, a.starts_at from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = '2031-05-13' order by a.starts_at limit 1;
grant select on mt_appt to authenticated, anon;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table mt_times as select * from public.staff_move_times((select id from mt_appt), '2031-05-13');
create temp table mt_any as select * from public.staff_move_times((select id from mt_appt), '2031-05-13', true);
select pg_temp.check('91a: Move lists open times on the day', (select count(*) > 0 from mt_times));
select pg_temp.check('91b: the current time is not offered', not exists (select 1 from mt_times t where t.staff_move_times = (select starts_at from mt_appt)));
select pg_temp.check('91c: outside the rules shows at least as many times', (select count(*) from mt_any) >= (select count(*) from mt_times));
select pg_temp.check('91d: rules are back on after listing', coalesce(current_setting('crzy.skip_rules', true), '') <> 'on');
do $$ declare t timestamptz := (select min(staff_move_times) from mt_times); begin
  perform public.move_appointment((select id from mt_appt), t);
  raise notice 'PASS 91e: a listed time really can be booked by Move';
exception when others then raise notice 'FAIL 91e: a listed time really can be booked by Move (%)', sqlerrm;
end $$;
reset request.jwt.claim.sub;
set role anon;
do $$ begin
  perform public.staff_move_times((select id from mt_appt), '2031-05-13');
  raise notice 'FAIL 91f: visitors cannot list move times';
exception when others then raise notice 'PASS 91f: visitors cannot list move times';
end $$;
reset role;
