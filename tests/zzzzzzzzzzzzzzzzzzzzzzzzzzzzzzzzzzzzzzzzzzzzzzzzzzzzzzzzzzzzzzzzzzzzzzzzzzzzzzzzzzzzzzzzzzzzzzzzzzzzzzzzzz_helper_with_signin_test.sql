-- Tests: with "client sign-in required" ON, the text helper and the staff screens still see a client's real sign-up state.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keep_set as select key, value from public.app_settings where key in ('client_login_required', 'texting', 'client_booking');
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
update public.app_settings set value = value || '{"enabled": true, "test_only": false}'::jsonb where key = 'texting';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent, is_test) values
  ('44000000-0000-0000-0000-0000000000c1', 'TEST Signin Done', '905-555-0441', 'd@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'SIGNINDON2', true, true),
  ('44000000-0000-0000-0000-0000000000c2', 'TEST Signin Gaps', '905-555-0442', null, null, null, 'SIGNINGAP2', true, true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('44000000-0000-0000-0000-0000000000b1', '44000000-0000-0000-0000-0000000000c1', 'TEST Hazel', 'dog', 'Beagle', 20, '3 years'),
  ('44000000-0000-0000-0000-0000000000b2', '44000000-0000-0000-0000-0000000000c2', 'TEST Gap', 'dog', null, null, null);
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('44000000-0000-0000-0000-0000000000b1', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('44000000-0000-0000-0000-0000000000c1', private.current_policy_version(), private.required_policies(), 'TEST Signin Done', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('44000000-0000-0000-0000-0000000000a1', '44000000-0000-0000-0000-0000000000c1', now() - interval '30 days', now() - interval '30 days' + interval '30 minutes', 'done'),
  ('44000000-0000-0000-0000-0000000000a2', '44000000-0000-0000-0000-0000000000c2', now() - interval '30 days', now() - interval '30 days' + interval '30 minutes', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select a, p, id, name, 20 from public.services, (values
  ('44000000-0000-0000-0000-0000000000a1'::uuid, '44000000-0000-0000-0000-0000000000b1'::uuid),
  ('44000000-0000-0000-0000-0000000000a2'::uuid, '44000000-0000-0000-0000-0000000000b2'::uuid)) v(a, p) where name = 'Nail Trim, single';

update public.app_settings set value = 'true'::jsonb where key = 'client_login_required';

set role service_role;
select public.texts_incoming('+19055550441', 'Hi! Can you see TEST Hazel tuesday for nails?', 'HS-1');
select public.texts_incoming('+19055550442', 'Hi! Can you see TEST Gap tuesday for nails?', 'HS-2');
reset role;
select pg_temp.check('HS a: a fully signed-up client who texts to book is not told "we need a few more details"',
  not exists (select 1 from public.messages where client_id = '44000000-0000-0000-0000-0000000000c1' and template = 'helper_needs_details')
  and exists (select 1 from public.messages where client_id = '44000000-0000-0000-0000-0000000000c1' and direction = 'outgoing' and template like 'helper_%'));
select pg_temp.check('HS b: a client with real gaps is still asked for their details',
  exists (select 1 from public.messages where client_id = '44000000-0000-0000-0000-0000000000c2' and template = 'helper_needs_details'));

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.check('HS c: staff see the finished client as finished, and the one with gaps as not finished',
  (select details_ok and policies_ok from public.staff_onboarding() where client_id = '44000000-0000-0000-0000-0000000000c1')
  and (select not coalesce(details_ok, false) from public.staff_onboarding() where client_id = '44000000-0000-0000-0000-0000000000c2'));
reset role;

set request.jwt.claim.sub = '44000000-0000-0000-0000-0000000000ff';
set role authenticated;
select pg_temp.check('HS d: someone signed in as a different person still cannot open this client by link',
  public.site_needs('SIGNINDON2') ->> 'error' = 'notfound');
reset role;
reset request.jwt.claim.sub;
set role anon;
select pg_temp.check('HS e: a visitor with only the link, not signed in, is still refused',
  public.site_needs('SIGNINDON2') ->> 'error' = 'notfound');
reset role;

update public.app_settings s set value = k.value from keep_set k where k.key = s.key;
