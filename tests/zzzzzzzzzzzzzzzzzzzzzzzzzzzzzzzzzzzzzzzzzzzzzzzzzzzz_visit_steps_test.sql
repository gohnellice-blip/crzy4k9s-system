-- Tests: 🔔 Here / 🐾 Ready / picked up / 🤝 helped (paste-in 90).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
update public.staff set can_track_others = (display_name = 'Ellice');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day('2031-05-12');
reset request.jwt.claim.sub;
create temp table vs_cat as
  select ast.appointment_id as id from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000a'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = '2031-05-12' order by a.starts_at limit 1;
create temp table vs_dog as
  select ast.appointment_id as id from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = '2031-05-12' order by a.starts_at limit 1;
grant select on vs_cat, vs_dog to authenticated, anon;
-- Rabies is verified for these pets (the stop at 🔔 Here is tested in zzz..._rabies_verified_test.sql).
insert into public.pet_health (pet_id, rabies_status, rabies_expires, rabies_verified_at, rabies_verified_how)
select i.pet_id, 'vaccinated', date '2032-01-01', now(), 'in_person' from public.appointment_items i
 where i.appointment_id in (select id from vs_cat union select id from vs_dog) and i.pet_id is not null
on conflict (pet_id) do update set rabies_status = 'vaccinated', rabies_expires = date '2032-01-01',
  rabies_verified_at = now(), rabies_verified_how = 'in_person';

-- Shauntra: Here on her own visit.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.staff_visit_step((select id from vs_cat), 'here');
select pg_temp.check('Here records arrival', (select arrived_at is not null from public.appointments where id = (select id from vs_cat)));
select pg_temp.check('Here starts the groomer clock',
  (select actual_start is not null and actual_end is null from public.appointment_staff where appointment_id = (select id from vs_cat) and staff_id = '00000000-0000-0000-0000-00000000000a'));
select pg_temp.check('Tapping Here twice keeps the first time',
  (select (public.staff_visit_step((select id from vs_cat), 'here')->>'arrived_at')::timestamptz = arrived_at from public.appointments where id = (select id from vs_cat)));
-- Shauntra can't tap Here on Ellice's visit.
do $$ begin
  perform public.staff_visit_step((select id from vs_dog), 'here');
  raise notice 'FAIL Shauntra cannot tap Here on Ellice''s visit';
exception when others then raise notice 'PASS Shauntra cannot tap Here on Ellice''s visit';
end $$;
-- Ready a minute later.
reset request.jwt.claim.sub;
update public.appointments set arrived_at = arrived_at - interval '60 minutes' where id = (select id from vs_cat);
update public.appointment_staff set actual_start = actual_start - interval '60 minutes' where appointment_id = (select id from vs_cat);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.staff_visit_step((select id from vs_cat), 'ready');
select pg_temp.check('Ready records ready time', (select ready_at is not null from public.appointments where id = (select id from vs_cat)));
select pg_temp.check('Ready stops the groomer clock (about 60 min)',
  (select round(extract(epoch from actual_end - actual_start) / 60) = 60 from public.appointment_staff where appointment_id = (select id from vs_cat) and staff_id = '00000000-0000-0000-0000-00000000000a'));

-- 🤝 Ellice helps on Shauntra's visit (nails), then stops.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_help((select id from vs_cat), true);
select pg_temp.check('Helped starts a helper clock',
  (select count(*) = 1 from public.visit_help where appointment_id = (select id from vs_cat) and staff_id = '00000000-0000-0000-0000-00000000000e' and ended_at is null));
select public.staff_help((select id from vs_cat), true);
select pg_temp.check('Tapping Helped on twice keeps one clock',
  (select count(*) = 1 from public.visit_help where appointment_id = (select id from vs_cat)));
select pg_temp.check('Test setup: two separate visits', (select id from vs_cat) is not null and (select id from vs_dog) is not null);
update public.visit_help set started_at = started_at - interval '3 minutes' where appointment_id = (select id from vs_cat);
select public.staff_help((select id from vs_cat), false);
select pg_temp.check('Helped off stops the clock',
  (select ended_at is not null from public.visit_help where appointment_id = (select id from vs_cat)));
select pg_temp.check('Helping does not make Ellice the groomer',
  (select count(*) = 1 from public.appointment_staff where appointment_id = (select id from vs_cat) and staff_id = '00000000-0000-0000-0000-00000000000a'));
do $$ begin
  perform public.staff_help((select id from vs_dog), true);
  raise notice 'FAIL Helped on your own visit is refused';
exception when others then raise notice 'PASS Helped on your own visit is refused';
end $$;
-- Shauntra helps on Ellice's visit; she can't record help for Ellice.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.staff_help((select id from vs_dog), true);
select pg_temp.check('Shauntra can record her own help on Ellice''s visit',
  (select count(*) = 1 from public.visit_help where appointment_id = (select id from vs_dog) and staff_id = '00000000-0000-0000-0000-00000000000a'));
do $$ begin
  perform public.staff_help((select id from vs_cat), true, '00000000-0000-0000-0000-00000000000e');
  raise notice 'FAIL Shauntra cannot record help for Ellice';
exception when others then raise notice 'PASS Shauntra cannot record help for Ellice';
end $$;

-- Picked up: cash out on the same day after Ready.
reset request.jwt.claim.sub;
update public.appointments set ready_at = now() - interval '5 minutes', arrived_at = now() - interval '65 minutes' where id = (select id from vs_cat);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select public.close_with_payment((select id from vs_cat), '[{"amount": 50, "method": "etransfer"}]');
select pg_temp.check('Cash out after Ready records picked up',
  (select picked_up_at is not null from public.appointments where id = (select id from vs_cat)));
-- Fix times afterwards (Ellice for her own dog visit, forgot to tap).
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_fix_visit_times((select id from vs_dog), '2031-05-12 09:35-05', '2031-05-12 10:50-05', '2031-05-12 11:05-05');
select pg_temp.check('Fix times saves arrival, ready, picked up',
  (select arrived_at = '2031-05-12 09:35-05' and ready_at = '2031-05-12 10:50-05' and picked_up_at = '2031-05-12 11:05-05'
     from public.appointments where id = (select id from vs_dog)));
select pg_temp.check('Fix times sets the groomer clock too',
  (select actual_start = '2031-05-12 09:35-05' and actual_end = '2031-05-12 10:50-05'
     from public.appointment_staff where appointment_id = (select id from vs_dog) and staff_id = '00000000-0000-0000-0000-00000000000e'));
do $$ begin
  perform public.staff_fix_visit_times((select id from vs_dog), '2031-05-12 11:00-05', '2031-05-12 10:00-05', null);
  raise notice 'FAIL Ready before Here is refused';
exception when others then raise notice 'PASS Ready before Here is refused';
end $$;
select public.staff_visit_step((select id from vs_dog), 'undo_here');
select pg_temp.check('Undo Here clears the visit times',
  (select arrived_at is null and ready_at is null and picked_up_at is null from public.appointments where id = (select id from vs_dog)));
reset request.jwt.claim.sub;
set role anon;
do $$ begin
  perform 1 from public.visit_help limit 1;
  raise notice 'FAIL Visitors cannot read help records';
exception when others then raise notice 'PASS Visitors cannot read help records';
end $$;
reset role;
update public.staff set can_track_others = true;
