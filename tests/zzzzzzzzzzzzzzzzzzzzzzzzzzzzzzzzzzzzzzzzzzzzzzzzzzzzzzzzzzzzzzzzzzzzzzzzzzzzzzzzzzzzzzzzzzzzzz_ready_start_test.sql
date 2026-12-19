-- Tests: 🐾 Ready asks when you started (Dec 19, Option C).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
update public.staff set can_track_others = (display_name = 'Ellice');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day('2031-06-16');
reset request.jwt.claim.sub;
create temp table rs as
  select ast.appointment_id as id from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and (a.starts_at at time zone 'America/Toronto')::date = '2031-06-16' order by a.starts_at limit 2;
grant select on rs to authenticated, anon;
create temp table rs1 as select id from rs order by id limit 1;
create temp table rs2 as select id from rs where id <> (select id from rs1);
grant select on rs1, rs2 to authenticated, anon;
-- Move them into the past so a start before now is possible.
update public.appointments set starts_at = now() - interval '5 hours', ends_at = now() - interval '4 hours' where id = (select id from rs1);
update public.appointments set starts_at = now() - interval '2 hours', ends_at = now() - interval '1 hour' where id = (select id from rs2);
-- Visit 1: rabies NOT verified -> Ready stops.
update public.pet_health set rabies_status = null, rabies_expires = null, rabies_verified_at = null
 where pet_id in (select pet_id from public.appointment_items where appointment_id = (select id from rs1));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
do $$ begin
  perform public.staff_ready_start((select id from rs1), null, null);
  raise notice 'FAIL Ready stops when rabies is not verified';
exception when others then
  raise notice '% Ready stops when rabies is not verified', case when sqlerrm like 'RABIES:%' then 'PASS' else 'FAIL' end;
end $$;
select pg_temp.check('Stopped Ready saved nothing', (select arrived_at is null and ready_at is null from public.appointments where id = (select id from rs1)));
select public.staff_rabies_override((select id from rs1), 'vet confirmed by phone');
select public.staff_ready_start((select id from rs1), null, null);
select pg_temp.check('After override, Ready on time = booked start',
  (select arrived_at = starts_at and ready_at is not null from public.appointments where id = (select id from rs1)));
select pg_temp.check('Groomer clock = booked start to ready',
  (select actual_start = (select starts_at from public.appointments where id = (select id from rs1)) and actual_end is not null
     from public.appointment_staff where appointment_id = (select id from rs1) and staff_id = '00000000-0000-0000-0000-00000000000e'));
-- Visit 2: verified, started 30 min late with a reason.
reset request.jwt.claim.sub;
insert into public.pet_health (pet_id, rabies_status, rabies_expires, rabies_verified_at, rabies_verified_how)
select i.pet_id, 'vaccinated', date '2032-01-01', now(), 'in_person' from public.appointment_items i
 where i.appointment_id = (select id from rs2) and i.pet_id is not null
on conflict (pet_id) do update set rabies_status = 'vaccinated', rabies_expires = date '2032-01-01', rabies_verified_at = now(), rabies_verified_how = 'in_person';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
do $$ begin
  perform public.staff_ready_start((select id from rs2), now() + interval '5 minutes', null);
  raise notice 'FAIL A start after now is refused';
exception when others then raise notice 'PASS A start after now is refused';
end $$;
select public.staff_ready_start((select id from rs2), (select starts_at + interval '30 minutes' from public.appointments where id = (select id from rs2)), '  client late  ');
select pg_temp.check('Late start saved with its reason',
  (select arrived_at = starts_at + interval '30 minutes' and start_reason = 'client late' from public.appointments where id = (select id from rs2)));
select pg_temp.check('Ready time set (pickup/ready text hang off it)', (select ready_at is not null from public.appointments where id = (select id from rs2)));
-- Fix times: change the start and the reason; null reason keeps it; '' clears it.
select public.staff_fix_visit_times((select id from rs2), (select starts_at + interval '15 minutes' from public.appointments where id = (select id from rs2)),
  (select ready_at from public.appointments where id = (select id from rs2)), null, null);
select pg_temp.check('Fix times with no reason keeps the reason', (select start_reason = 'client late' from public.appointments where id = (select id from rs2)));
select public.staff_fix_visit_times((select id from rs2), (select arrived_at from public.appointments where id = (select id from rs2)),
  (select ready_at from public.appointments where id = (select id from rs2)), null, 'cleanup break');
select pg_temp.check('Fix times changes the reason', (select start_reason = 'cleanup break' from public.appointments where id = (select id from rs2)));
select public.staff_visit_step((select id from rs2), 'undo_here');
select pg_temp.check('Undo the start clears the reason', (select arrived_at is null and start_reason is null from public.appointments where id = (select id from rs2)));
-- Shauntra can't do Ready on Ellice's visit.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
do $$ begin
  perform public.staff_ready_start((select id from rs2), null, null);
  raise notice 'FAIL Shauntra cannot tap Ready on Ellice''s visit';
exception when others then raise notice 'PASS Shauntra cannot tap Ready on Ellice''s visit';
end $$;
reset request.jwt.claim.sub;
