-- Tests: staff edit client contact + pet facts (paste-in 94).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, email, address, alternate_contact, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000094a1', 'TEST Edit', 'Me', '905-555-0941', 'e1@x.ca', '1 Main St, Holland Landing ON L9N 1A1', null, true, 'EDITME9401'),
  ('10000000-0000-0000-0000-0000000094a2', 'TEST Stopped', null, '905-555-0942', null, null, null, false, 'EDITME9402');
update public.clients set text_stopped_at = now() - interval '3 days' where id = '10000000-0000-0000-0000-0000000094a2';
insert into public.pets (id, client_id, name, species, breed, weight_lbs) values
  ('20000000-0000-0000-0000-0000000094a1', '10000000-0000-0000-0000-0000000094a1', 'Edity', 'dog', 'Poodle', 20);

-- Not staff: refused.
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000009401';
set role authenticated;
do $$ begin
  perform public.staff_update_client('10000000-0000-0000-0000-0000000094a1', '{"phone":"905-555-0000"}');
  perform pg_temp.check('94a: a non-staff caller can''t edit a client', false);
exception when others then perform pg_temp.check('94a: a non-staff caller can''t edit a client', sqlstate = '42501'); end $$;
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
create temp table r94b as select public.staff_update_client('10000000-0000-0000-0000-0000000094a1',
     '{"phone":"(905) 555 1234","address":"9 New Rd, Holland Landing ON L9N 1A1"}') as r;
select pg_temp.check('94b: staff change the phone + address; the phone is tidied to 905-555-1234',
  (select (r ->> 'changed')::int = 2 from r94b)
  and (select phone = '905-555-1234' and address like '9 New Rd%' and email = 'e1@x.ca' from public.clients where id = '10000000-0000-0000-0000-0000000094a1'));
select pg_temp.check('94c: each change is written down with old -> new and who',
  exists (select 1 from public.detail_changes where client_id = '10000000-0000-0000-0000-0000000094a1'
           and field = 'Phone' and old_value = '905-555-0941' and new_value = '905-555-1234'
           and by_staff = '00000000-0000-0000-0000-00000000000e'));
select pg_temp.check('94d: a bad phone is refused with a plain message, nothing saved',
  (public.staff_update_client('10000000-0000-0000-0000-0000000094a1', '{"phone":"555-12"}') ->> 'error') = 'phone'
  and (select phone from public.clients where id = '10000000-0000-0000-0000-0000000094a1') = '905-555-1234');
select pg_temp.check('94e: an emergency contact with the client''s own number is refused',
  (public.staff_update_client('10000000-0000-0000-0000-0000000094a1', '{"alternate_contact":"Sam 905-555-1234"}') ->> 'error') = 'emergency');
select pg_temp.check('94f: texts can''t be switched back on for someone who replied STOP',
  (public.staff_update_client('10000000-0000-0000-0000-0000000094a2', '{"text_consent":true}') ->> 'error') = 'stopped'
  and not (select text_consent from public.clients where id = '10000000-0000-0000-0000-0000000094a2'));
select pg_temp.check('94g: saving the same values again records nothing new',
  (public.staff_update_client('10000000-0000-0000-0000-0000000094a1', '{"phone":"905-555-1234"}') ->> 'changed')::int = 0);

create temp table r94h as select public.staff_update_pet('20000000-0000-0000-0000-0000000094a1',
     '{"weight_lbs":"22.5","vet_clinic":"Holland Vet","rabies_status":"vaccinated","rabies_expires":"2028-03-01"}') as r;
select pg_temp.check('94h: staff change weight, vet and rabies (pet_health row made)',
  (select (r ->> 'changed')::int = 4 from r94h)
  and (select weight_lbs = 22.5 from public.pets where id = '20000000-0000-0000-0000-0000000094a1')
  and exists (select 1 from public.pet_health where pet_id = '20000000-0000-0000-0000-0000000094a1'
               and vet_clinic = 'Holland Vet' and rabies_status = 'vaccinated' and rabies_expires = '2028-03-01'));
select pg_temp.check('94i: a weight of 900 lb is refused',
  (public.staff_update_pet('20000000-0000-0000-0000-0000000094a1', '{"weight_lbs":"900"}') ->> 'error') = 'weight');
select pg_temp.check('94j: a birthday in the future is refused',
  (public.staff_update_pet('20000000-0000-0000-0000-0000000094a1', jsonb_build_object('birth_date', (current_date + 5)::text)) ->> 'error') = 'birth');
select pg_temp.check('94k: a date that isn''t a date gets a plain message',
  (public.staff_update_pet('20000000-0000-0000-0000-0000000094a1', '{"rabies_expires":"next spring"}') ->> 'error') = 'format');
select pg_temp.check('94l: pet changes are written down under the client and the pet',
  (select count(*) from public.detail_changes where pet_id = '20000000-0000-0000-0000-0000000094a1'
     and client_id = '10000000-0000-0000-0000-0000000094a1') = 4);
reset role;
-- Clients can't read the record.
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000009401';
set role authenticated;
select pg_temp.check('94m: a non-staff user sees no detail changes', (select count(*) from public.detail_changes) = 0);
reset role;
