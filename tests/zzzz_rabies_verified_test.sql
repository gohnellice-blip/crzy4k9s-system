-- Tests: rabies records staff verify, the "Rabies to verify" list, and the stop at 🔔 Here.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
update public.staff set can_track_others = (display_name = 'Ellice');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day((current_date + 5)::date);
reset request.jwt.claim.sub;
create temp table rv_visit as
  select a.id, a.starts_at from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = current_date + 5
     and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id is not null)
   order by a.starts_at limit 1;
create temp table rv_pet as
  select i.pet_id as id from public.appointment_items i where i.appointment_id = (select id from rv_visit) and i.pet_id is not null limit 1;
grant select on rv_visit, rv_pet to authenticated, anon;
-- Start from nothing on file.
delete from public.pet_uploads where pet_id = (select id from rv_pet);
update public.pet_health set vet_clinic = null, rabies_status = 'unknown', rabies_expires = null,
  rabies_verified_at = null, rabies_verified_by = null, rabies_verified_how = null
 where pet_id in (select i.pet_id from public.appointment_items i where i.appointment_id = (select id from rv_visit));

select pg_temp.check('Nothing on file is "missing"', private.rabies_state((select id from rv_pet)) = 'missing');
insert into public.pet_health (pet_id, rabies_status, vet_clinic) values ((select id from rv_pet), 'vaccinated', 'Test Clinic')
on conflict (pet_id) do update set rabies_status = 'vaccinated', vet_clinic = 'Test Clinic';
select pg_temp.check('A client''s own "yes" is only "to verify"', private.rabies_state((select id from rv_pet)) = 'to_verify');

-- Staff list.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('The pet is on the verify list under its visit',
  exists (select 1 from jsonb_array_elements(public.staff_rabies_queue()) e
           where (e ->> 'pet')::uuid = (select id from rv_pet) and e ->> 'section' = 'visits' and (e ->> 'soon')::boolean
             and e ->> 'clinic' = 'Test Clinic'));

-- The stop at 🔔 Here.
do $$ begin
  perform public.staff_visit_step((select id from rv_visit), 'here');
  raise notice 'FAIL Here is stopped until rabies is verified';
exception when others then
  raise notice '% Here is stopped until rabies is verified', case when sqlerrm like 'RABIES:%' then 'PASS' else 'FAIL' end;
end $$;
select pg_temp.check('Nothing was recorded when stopped', (select arrived_at is null from public.appointments where id = (select id from rv_visit)));

-- Bad checks are refused.
select pg_temp.check('Verifying needs how', not (public.staff_rabies_verify((select id from rv_pet), 'verified', null, current_date + 365) ->> 'ok')::boolean);
select pg_temp.check('Verifying needs a valid-until date', not (public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', null) ->> 'ok')::boolean);
select pg_temp.check('A date already passed is refused', not (public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date - 1) ->> 'ok')::boolean);
select pg_temp.check('A date more than 4 years away is refused', not (public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date + 1600) ->> 'ok')::boolean);
select pg_temp.check('"No record" needs a note', not (public.staff_rabies_verify((select id from rv_pet), 'no_record') ->> 'ok')::boolean);
select pg_temp.check('"No record" with a note is kept', (public.staff_rabies_verify((select id from rv_pet), 'no_record', null, null, 'Clinic has no file') ->> 'ok')::boolean);
select pg_temp.check('"No record" leaves it unverified', private.rabies_state((select id from rv_pet)) = 'to_verify');

-- Valid only until before the visit: expired for that visit.
select public.staff_rabies_verify((select id from rv_pet), 'verified', 'certificate_photo', current_date + 2);
select pg_temp.check('Runs out before the visit = expired for it (first visit since = grace, SH-8)', private.rabies_state((select id from rv_pet), current_date + 5) = 'expired_grace');
select pg_temp.check('Verified today', private.rabies_state((select id from rv_pet)) = 'verified');

-- Verified properly.
select pg_temp.check('Clinic call verifies it',
  (public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date + 365) ->> 'state') = 'verified');
select pg_temp.check('Who and how are kept',
  (select rabies_verified_by = '00000000-0000-0000-0000-00000000000e' and rabies_verified_how = 'clinic_call'
     from public.pet_health where pet_id = (select id from rv_pet)));
select pg_temp.check('Every check is kept', (select count(*) = 3 from public.rabies_checks where pet_id = (select id from rv_pet)));

-- Other pets on the visit too, then Here goes ahead.
select public.staff_rabies_verify(i.pet_id, 'exemption', 'in_person', current_date + 100)
  from public.appointment_items i where i.appointment_id = (select id from rv_visit) and i.pet_id <> (select id from rv_pet);
select pg_temp.check('Here goes ahead once every pet is verified',
  (public.staff_visit_step((select id from rv_visit), 'here') ->> 'arrived_at') is not null);
select pg_temp.check('A verified pet with a visit is off the list',
  not exists (select 1 from jsonb_array_elements(public.staff_rabies_queue()) e where (e ->> 'pet')::uuid = (select id from rv_pet)));
select public.staff_visit_step((select id from rv_visit), 'undo_here');

-- Expiring within 30 days shows in its own section.
select public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date + 10);
select pg_temp.check('Expiring soon is listed',
  exists (select 1 from jsonb_array_elements(public.staff_rabies_queue()) e
           where (e ->> 'pet')::uuid = (select id from rv_pet) and e ->> 'section' = 'expiring'));

-- Not vaccinated stays a stop, whatever was verified before.
update public.pet_health set rabies_status = 'not_vaccinated' where pet_id = (select id from rv_pet);
select pg_temp.check('Not vaccinated wins', private.rabies_state((select id from rv_pet)) = 'not_vaccinated');
select public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date + 365);
reset request.jwt.claim.sub;

-- Clients and visitors can't use any of it.
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ff';
do $$ begin
  perform public.staff_rabies_queue();
  raise notice 'FAIL A non-staff user cannot read the verify list';
exception when others then raise notice 'PASS A non-staff user cannot read the verify list';
end $$;
do $$ begin
  perform public.staff_rabies_verify((select id from rv_pet), 'verified', 'clinic_call', current_date + 365);
  raise notice 'FAIL A non-staff user cannot verify';
exception when others then raise notice 'PASS A non-staff user cannot verify';
end $$;
reset request.jwt.claim.sub;

-- Clean up: remove this test day's visits so later tests have the calendar to themselves.
delete from public.appointments a using public.clients c
 where c.id = a.client_id and c.is_test and (a.starts_at at time zone 'America/Toronto')::date = current_date + 5;
