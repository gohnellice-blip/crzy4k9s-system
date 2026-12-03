-- Tests: who can record Start and Done times.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
update public.staff set can_track_others = (display_name = 'Ellice');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day('2030-02-04');
reset request.jwt.claim.sub;
create temp table cat_appt as
  select ast.appointment_id from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000a'
     and (a.starts_at at time zone 'America/Toronto')::date = '2030-02-04' limit 1;
create temp table dog_appt as
  select ast.appointment_id from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and (a.starts_at at time zone 'America/Toronto')::date = '2030-02-04' limit 1;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
update public.appointment_staff set actual_start = now()
 where appointment_id = (select appointment_id from cat_appt) and staff_id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check('Ellice can start Shauntra''s appointment',
  (select actual_start is not null from public.appointment_staff where appointment_id = (select appointment_id from cat_appt)));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
do $$ begin
  update public.appointment_staff set actual_start = now()
   where appointment_id = (select appointment_id from dog_appt) and staff_id = '00000000-0000-0000-0000-00000000000e';
  raise notice 'FAIL Shauntra cannot start Ellice''s appointment';
exception when others then raise notice 'PASS Shauntra cannot start Ellice''s appointment';
end $$;
update public.appointment_staff set actual_end = now() + interval '1 minute'
 where appointment_id = (select appointment_id from cat_appt) and staff_id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.check('Shauntra can finish her own appointment',
  (select actual_end is not null from public.appointment_staff where appointment_id = (select appointment_id from cat_appt)));
reset request.jwt.claim.sub;
