-- Tests: SH-8 rabies booking stop (switch), override at Here, young pets, expired grace, 4-month reminder.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
update public.staff set can_track_others = (display_name = 'Ellice');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day((current_date + 13)::date);
reset request.jwt.claim.sub;
create temp table rs_visit as
  select a.id, a.starts_at from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = current_date + 13
     and a.status = 'booked'
     and (select count(distinct i.pet_id) from public.appointment_items i where i.appointment_id = a.id) = 1
   order by a.starts_at limit 1;
create temp table rs_pet as
  select i.pet_id as id from public.appointment_items i where i.appointment_id = (select id from rs_visit) and i.pet_id is not null limit 1;
grant select on rs_visit, rs_pet to authenticated, anon;
delete from public.pet_uploads where pet_id = (select id from rs_pet);
update public.pets set birth_date = null, age_note = null where id = (select id from rs_pet);
insert into public.pet_health (pet_id) values ((select id from rs_pet)) on conflict (pet_id) do nothing;
update public.pet_health set vet_clinic = null, rabies_status = 'unknown', rabies_expires = null,
  rabies_verified_at = null, rabies_verified_by = null, rabies_verified_how = null,
  first_vaccines_said_at = null, first_vaccines_verified_at = null where pet_id = (select id from rs_pet);

select pg_temp.check('SH8: the stop is off when merged', not private.rabies_stop_on());
select pg_temp.check('SH8: nothing on file = missing', private.rabies_state((select id from rs_pet), current_date + 13) = 'missing');

-- Staff booking: off = no rabies stop; on = stops without a reason.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
do $$ begin
  perform public.staff_book((select id from rs_pet), gen_random_uuid(), now() + interval '20 days', 0, 0, null, null, null, false, null);
  raise notice 'PASS SH8: switched off, staff booking has no rabies stop';
exception when others then
  raise notice '% SH8: switched off, staff booking has no rabies stop', case when sqlerrm like 'RABIES_BOOK:%' then 'FAIL' else 'PASS' end;
end $$;
update public.app_settings set value = 'true' where key = 'rabies_booking_stop';
do $$ begin
  perform public.staff_book((select id from rs_pet), gen_random_uuid(), now() + interval '20 days', 0, 0, null, null, null, false, null);
  raise notice 'FAIL SH8: switched on, no rabies info stops a staff booking';
exception when others then
  raise notice '% SH8: switched on, no rabies info stops a staff booking', case when sqlerrm like 'RABIES_BOOK:%' then 'PASS' else 'FAIL' end;
end $$;
do $$ begin
  perform public.staff_book((select id from rs_pet), gen_random_uuid(), now() + interval '20 days', 0, 0, null, null, null, false, 'Vet confirmed by phone');
  raise notice 'FAIL SH8: an override reason gets past the rabies stop (then other checks)';
exception when others then
  raise notice '% SH8: an override reason gets past the rabies stop (then other checks)', case when sqlerrm like 'RABIES_BOOK:%' then 'FAIL' else 'PASS' end;
end $$;
update public.app_settings set value = 'false' where key = 'rabies_booking_stop';

-- Here: stopped, then overridden for this visit with a reason.
do $$ begin
  perform public.staff_visit_step((select id from rs_visit), 'here');
  raise notice 'FAIL SH8: Here stops with no rabies info';
exception when others then
  raise notice '% SH8: Here stops with no rabies info', case when sqlerrm like 'RABIES:%' then 'PASS' else 'FAIL' end;
end $$;
select pg_temp.check('SH8: an override needs a reason', not (public.staff_rabies_override((select id from rs_visit), '  ') ->> 'ok')::boolean);
select pg_temp.check('SH8: override with a reason is accepted', (public.staff_rabies_override((select id from rs_visit), 'Certificate seen, copy to follow') ->> 'ok')::boolean);
select pg_temp.check('SH8: the override is kept with who and why',
  exists (select 1 from public.rabies_overrides where appointment_id = (select id from rs_visit) and stage = 'here'
            and by_staff = '00000000-0000-0000-0000-00000000000e' and reason like 'Certificate seen%' and state = 'missing'));
select pg_temp.check('SH8: Here goes ahead after the override',
  (public.staff_visit_step((select id from rs_visit), 'here') ->> 'arrived_at') is not null);
select public.staff_visit_step((select id from rs_visit), 'undo_here');
select pg_temp.check('SH8: the visit stays flagged after an override', private.rabies_flagged(private.rabies_state((select id from rs_pet), current_date + 13)));
delete from public.rabies_overrides where appointment_id = (select id from rs_visit);

-- Young pets: clinic + first vaccines.
update public.pets set birth_date = current_date - 60 where id = (select id from rs_pet);
select pg_temp.check('SH8: 4-month date from the birth date', private.pet_four_months((select id from rs_pet)) = (current_date - 60 + interval '4 months')::date);
select pg_temp.check('SH8: young with nothing = missing', private.rabies_state((select id from rs_pet), current_date + 13) = 'missing');
select pg_temp.check('SH8: first vaccines need a clinic', not (public.staff_first_vaccines((select id from rs_pet), 'said') ->> 'ok')::boolean);
select pg_temp.check('SH8: owner says first vaccines done', (public.staff_first_vaccines((select id from rs_pet), 'said', null, 'Test Clinic') ->> 'state') = 'young_to_verify');
do $$ begin
  perform public.staff_visit_step((select id from rs_visit), 'here');
  raise notice 'FAIL SH8: young, not confirmed: Here stops';
exception when others then
  raise notice '% SH8: young, not confirmed: Here stops', case when sqlerrm like 'RABIES:%' then 'PASS' else 'FAIL' end;
end $$;
select pg_temp.check('SH8: confirming needs how', not (public.staff_first_vaccines((select id from rs_pet), 'verified') ->> 'ok')::boolean);
select pg_temp.check('SH8: staff confirm = young_ok', (public.staff_first_vaccines((select id from rs_pet), 'verified', 'clinic_call') ->> 'state') = 'young_ok');
select pg_temp.check('SH8: young_ok is not flagged', not private.rabies_flagged(private.rabies_state((select id from rs_pet), current_date + 13)));
select pg_temp.check('SH8: young and confirmed: Here goes ahead',
  (public.staff_visit_step((select id from rs_visit), 'here') ->> 'arrived_at') is not null);
select public.staff_visit_step((select id from rs_visit), 'undo_here');
select pg_temp.check('SH8: from 4 months the adult rules apply (clinic on file = to verify)',
  private.rabies_state((select id from rs_pet), current_date + 70) = 'to_verify');
select pg_temp.check('SH8: not turning 4 months within 2 weeks yet = no reminder',
  not exists (select 1 from jsonb_array_elements(public.staff_rabies_queue()) e where (e ->> 'pet')::uuid = (select id from rs_pet) and e ->> 'section' = 'turning4'));
update public.pets set birth_date = (current_date - interval '4 months' + interval '10 days')::date where id = (select id from rs_pet);
update public.appointments set status = 'cancelled' where id = (select id from rs_visit);
select pg_temp.check('SH8: turning 4 months in 10 days = reminder',
  exists (select 1 from jsonb_array_elements(public.staff_rabies_queue()) e where (e ->> 'pet')::uuid = (select id from rs_pet)
            and e ->> 'section' = 'turning4' and (e ->> 'soon')::boolean));
update public.appointments set status = 'booked' where id = (select id from rs_visit);
update public.pets set birth_date = null where id = (select id from rs_pet);
select pg_temp.check('SH8: no age on file = adult rules', private.rabies_state((select id from rs_pet), current_date + 13) = 'to_verify');

-- Expired: grace for the first visit after it runs out, then not.
select public.staff_rabies_verify((select id from rs_pet), 'verified', 'clinic_call', current_date + 2);
select pg_temp.check('SH8: first visit after it runs out = grace', private.rabies_state((select id from rs_pet), current_date + 13) = 'expired_grace');
select pg_temp.check('SH8: grace can be groomed', private.rabies_can_groom('expired_grace'));
select pg_temp.check('SH8: grace is still flagged', private.rabies_flagged('expired_grace'));
update public.appointments set status = 'done' where id = (select id from rs_visit);
select pg_temp.check('SH8: grace visits default to 2', private.rabies_grace_visits() = 2);
select pg_temp.check('SH8: one visit used, the second is still grace', private.rabies_state((select id from rs_pet), current_date + 20) = 'expired_grace');
update public.app_settings set value = '1' where key = 'rabies_grace_visits';
select pg_temp.check('SH8: with 1 grace visit, the visit after it = expired', private.rabies_state((select id from rs_pet), current_date + 20) = 'expired');
select pg_temp.check('SH8: expired after the grace visits is still only a notice (can groom, flagged)', private.rabies_can_groom('expired') and private.rabies_flagged('expired'));
update public.app_settings set value = '2' where key = 'rabies_grace_visits';
update public.appointments set status = 'booked' where id = (select id from rs_visit);
reset request.jwt.claim.sub;

-- Clients can't override.
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
do $$ begin
  perform public.staff_rabies_override((select id from rs_visit), 'please');
  raise notice 'FAIL SH8: a non-staff user cannot override';
exception when others then raise notice 'PASS SH8: a non-staff user cannot override';
end $$;
reset request.jwt.claim.sub;

delete from public.appointments a using public.clients c
 where c.id = a.client_id and c.is_test and (a.starts_at at time zone 'America/Toronto')::date = current_date + 13;
