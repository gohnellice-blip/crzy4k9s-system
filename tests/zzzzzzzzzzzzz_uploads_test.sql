-- Tests: vet-contact policy, notes & photos, rabies proof, call my vet.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a7', 'up@x.ca');
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, auth_user_id)
values ('10000000-0000-0000-0000-0000000000a7', 'Uploader', '905-555-0197', 'up@x.ca', '5 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'UPLOAD2345', '00000000-0000-0000-0000-0000000000a7');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000000a7', '10000000-0000-0000-0000-0000000000a7', 'Pixel', 'dog', 'Pug', 18, '2 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-0000000000a7', 'HLAH', 'vet_note');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000000a7', 'Policies v1 - 2026-11-29',
        array['Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care'], 'Uploader', true);
set role anon;
select pg_temp.check('the new vet-contact policy means everyone agrees again',
  (select (public.site_needs('UPLOAD2345') ->> 'policies_needed')::boolean));
select pg_temp.check('agreeing without the vet-contact policy is refused',
  (select public.site_checkin('{"code":"UPLOAD2345","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care"],"signedAs":"Uploader","privacy":true}') ->> 'error') = 'policies');
select public.site_checkin('{"code":"UPLOAD2345","kind":"agree","policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],"signedAs":"Uploader","privacy":true}');
select pg_temp.check('agreeing to every policy works', (select (public.site_needs('UPLOAD2345') ->> 'policies_needed')::boolean = false));
select pg_temp.check('a note can be sent with just the link',
  (select public.site_add_upload('{"code":"UPLOAD2345","pet":"20000000-0000-0000-0000-0000000000a7","kind":"note","note":"Red spot on left ear"}') ->> 'ok') = 'true');
select pg_temp.check('a photo needs a proper sign-in',
  (select public.site_add_upload('{"code":"UPLOAD2345","pet":"20000000-0000-0000-0000-0000000000a7","kind":"photo","path":"10000000-0000-0000-0000-0000000000a7/20000000-0000-0000-0000-0000000000a7/a.jpg"}') ->> 'error') = 'signin');
reset role;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a7';
select pg_temp.check('signed in: a photo from someone else''s folder is refused',
  (select public.site_add_upload('{"code":"UPLOAD2345","pet":"20000000-0000-0000-0000-0000000000a7","kind":"photo","path":"10000000-0000-0000-0000-0000000000b7/x/a.jpg"}') ->> 'error') = 'path');
select pg_temp.check('signed in: a photo from their own folder is saved',
  (select public.site_add_upload('{"code":"UPLOAD2345","pet":"20000000-0000-0000-0000-0000000000a7","kind":"photo","path":"10000000-0000-0000-0000-0000000000a7/20000000-0000-0000-0000-0000000000a7/a.jpg","note":"Here"}') ->> 'ok') = 'true');
select public.site_add_upload('{"code":"UPLOAD2345","pet":"20000000-0000-0000-0000-0000000000a7","kind":"vet_call"}');
select pg_temp.check('they see what they sent, newest first',
  (select jsonb_array_length(r -> 'items') = 3 and (r ->> 'signedIn')::boolean from (select public.site_uploads('UPLOAD2345') r) x));
-- Storage folder rules.
insert into storage.objects (bucket_id, name) values ('pet-uploads', '10000000-0000-0000-0000-0000000000a7/20000000-0000-0000-0000-0000000000a7/b.jpg');
select pg_temp.check('storage: a client can put files in their own folder', true);
do $$ begin
  insert into storage.objects (bucket_id, name) values ('pet-uploads', '10000000-0000-0000-0000-0000000000b7/x/b.jpg');
  raise notice 'FAIL storage: a client can''t put files in someone else''s folder';
exception when insufficient_privilege then raise notice 'PASS storage: a client can''t put files in someone else''s folder';
end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('staff get "call their vet" with the clinic name',
  exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000000a7' and details ->> 'notes' like 'Please call HLAH to confirm Pixel%'));
