-- Tests: simpler policies (Dec 21). Senior pets and Matted pets only when they apply; per-pet OKs. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  begin execute stmt; raise notice 'FAIL %', label;
  exception when others then raise notice 'PASS %', label; end;
end $$;
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000e', 'e@example.ca') on conflict (id) do nothing;
insert into public.staff (id, display_name, role, receives_requests) values ('00000000-0000-0000-0000-00000000000e', 'Ellice', 'owner', true)
on conflict (id) do nothing;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-dec21a0c0001', 'TEST Pol', 'One', '905-555-0391', 'PETPOL0001'),
  ('10000000-0000-0000-0000-dec21a0c0002', 'TEST Pol', 'Two', '905-555-0392', 'PETPOL0002');
insert into public.pets (id, client_id, name, species, birth_date, age_note) values
  ('20000000-0000-0000-0000-dec21a0c0001', '10000000-0000-0000-0000-dec21a0c0001', 'TEST Old Dog', 'dog', current_date - interval '9 years', null),
  ('20000000-0000-0000-0000-dec21a0c0002', '10000000-0000-0000-0000-dec21a0c0001', 'TEST Young Dog', 'dog', current_date - interval '3 years', null),
  ('20000000-0000-0000-0000-dec21a0c0003', '10000000-0000-0000-0000-dec21a0c0001', 'TEST Cat Nine', 'cat', current_date - interval '9 years', null),
  ('20000000-0000-0000-0000-dec21a0c0004', '10000000-0000-0000-0000-dec21a0c0002', 'TEST Cat Band', 'cat', null, '8 - 13 YEARS'),
  ('20000000-0000-0000-0000-dec21a0c0005', '10000000-0000-0000-0000-dec21a0c0002', 'TEST Cat Under', 'cat', null, '8 - 13 YEARS (under 11)'),
  ('20000000-0000-0000-0000-dec21a0c0006', '10000000-0000-0000-0000-dec21a0c0002', 'TEST Dog About', 'dog', null, 'About 8.5 years (owner, Dec 2026)');
-- Family one signed everyone's policies (the 7) at the current version.
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-dec21a0c0001', private.current_policy_version(), private.required_policies(), 'TEST Pol One', true);

select pg_temp.check('PO a: everyone''s list no longer holds Senior pets or Matted pets (7 left)',
  cardinality(private.required_policies()) = 7 and not ('Senior pets' = any (private.required_policies()))
  and not ('Matted pets' = any (private.required_policies())));
select pg_temp.check('PO c: seniors: dog 9 yes, dog 3 no, cat 9 no (cats from 11), cat 8-13 yes unless "under 11", "about 8.5 years" dog yes',
  private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0001') and not private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0002')
  and not private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0003') and private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0004')
  and not private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0005') and private.pet_is_senior('20000000-0000-0000-0000-dec21a0c0006'));

create temp table s994 (k text, j jsonb);
grant all on s994 to anon, authenticated;
set role anon;
insert into s994 select 'needs1', public.site_pet_policies('PETPOL0001');
insert into s994 select 'needs2', public.site_pet_policies('PETPOL0002');
insert into s994 select 'site_needs1', public.site_needs('PETPOL0001');
reset role;
select pg_temp.check('PO d: a family that signed the 7 is not asked to sign policies again',
  (select j ->> 'policies_needed' = 'false' from s994 where k = 'site_needs1'));
select pg_temp.check('PO e: only the senior dog is asked for Senior pets in family one; no Matted pets yet',
  (select jsonb_array_length(j -> 'needs') = 1 and j -> 'needs' -> 0 ->> 'pet' = '20000000-0000-0000-0000-dec21a0c0001'
          and j -> 'needs' -> 0 ->> 'policy' = 'Senior pets' from s994 where k = 'needs1'));
select pg_temp.check('PO f: family two: the band cat and the "about 8.5" dog are asked, the "under 11" cat is not',
  (select jsonb_array_length(j -> 'needs') = 2 from s994 where k = 'needs2'));

-- Staff ask for a matting OK on the young dog.
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
insert into s994 select 'ask', public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0002', 'Matted pets');
insert into s994 select 'ask again', public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0002', 'Matted pets');
insert into s994 select 'flags', public.staff_pet_policy_flags(array['20000000-0000-0000-0000-dec21a0c0001', '20000000-0000-0000-0000-dec21a0c0002', '20000000-0000-0000-0000-dec21a0c0003']::uuid[]);
select pg_temp.refused('PO g: an unknown policy can''t be asked', $$select public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0002', 'Pricing')$$);
reset role;
select pg_temp.check('PO h: asking twice keeps one open ask, shown as waiting, by Ellice',
  (select count(*) = 1 from public.pet_policy_requests where pet_id = '20000000-0000-0000-0000-dec21a0c0002' and done_at is null)
  and (select p ->> 'state' = 'waiting' and p ->> 'asked_by' = 'Ellice' from s994, jsonb_array_elements(j -> 'policies') p
        where k = 'ask again' and p ->> 'policy' = 'Matted pets'));
select pg_temp.check('PO i: Day list flags: senior dog (Senior pets) + young dog (Matted pets), not the 9-year-old cat',
  (select jsonb_array_length(j) = 2 and j @> '[{"pet":"20000000-0000-0000-0000-dec21a0c0001","policy":"Senior pets"},{"pet":"20000000-0000-0000-0000-dec21a0c0002","policy":"Matted pets"}]'::jsonb
     from s994 where k = 'flags'));

-- The family OKs both on their page.
set role anon;
insert into s994 select 'no tick', public.site_agree_pet_policy('{"code":"PETPOL0001","pet":"20000000-0000-0000-0000-dec21a0c0002","policy":"Matted pets"}');
insert into s994 select 'other pet', public.site_agree_pet_policy('{"code":"PETPOL0001","pet":"20000000-0000-0000-0000-dec21a0c0004","policy":"Senior pets","agree":true}');
insert into s994 select 'bad policy', public.site_agree_pet_policy('{"code":"PETPOL0001","pet":"20000000-0000-0000-0000-dec21a0c0002","policy":"Pricing","agree":true}');
insert into s994 select 'matted ok', public.site_agree_pet_policy('{"code":"PETPOL0001","pet":"20000000-0000-0000-0000-dec21a0c0002","policy":"Matted pets","agree":true,"signedAs":"TEST Pol One"}');
insert into s994 select 'senior ok', public.site_agree_pet_policy('{"code":"PETPOL0001","pet":"20000000-0000-0000-0000-dec21a0c0001","policy":"Senior pets","agree":true,"signedAs":"TEST Pol One"}');
reset role;
select pg_temp.check('PO j: no tick, another family''s pet, and a policy that isn''t per-pet are refused',
  (select j ->> 'error' = 'agree' from s994 where k = 'no tick') and (select j ->> 'error' = 'pet' from s994 where k = 'other pet')
  and (select j ->> 'error' = 'policy' from s994 where k = 'bad policy'));
select pg_temp.check('PO k: each OK is a signature row: name, version, the one policy, the pet, the time; the ask closes',
  (select count(*) = 2 from public.agreements where client_id = '10000000-0000-0000-0000-dec21a0c0001' and pet_id is not null
     and signed_as = 'TEST Pol One' and policy_version = private.current_policy_version() and cardinality(policies) = 1 and signed_at is not null)
  and (select done_how = 'agreed' from public.pet_policy_requests where pet_id = '20000000-0000-0000-0000-dec21a0c0002'));
select pg_temp.check('PO l: nothing left to ask family one',
  (select jsonb_array_length(j -> 'needs') = 0 from s994 where k = 'senior ok'));

-- A main agreement that already holds Senior pets (signed v3.8 before this change) covers every pet.
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-dec21a0c0002', private.current_policy_version(),
        private.required_policies() || array['Matted pets', 'Senior pets'], 'TEST Pol Two', true);
set role anon;
insert into s994 select 'needs2 after', public.site_pet_policies('PETPOL0002');
reset role;
select pg_temp.check('PO m: families who already signed all 9 under v3.8 are not asked for Senior pets again',
  (select jsonb_array_length(j -> 'needs') = 0 from s994 where k = 'needs2 after'));

-- Salon tablet + taking an ask back.
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0004', 'Matted pets');
select pg_temp.refused('PO n: the tablet OK needs the family member''s name', $$select public.staff_record_pet_policy('20000000-0000-0000-0000-dec21a0c0004', 'Matted pets', ' ')$$);
insert into s994 select 'tablet', public.staff_record_pet_policy('20000000-0000-0000-0000-dec21a0c0004', 'Matted pets', 'TEST Pol Two');
select public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0005', 'Matted pets');
insert into s994 select 'withdraw', public.staff_withdraw_pet_policy('20000000-0000-0000-0000-dec21a0c0005', 'Matted pets');
reset role;
select pg_temp.check('PO o: the tablet OK is saved "(in salon)" and the ask closes; a withdrawn ask closes without a signature',
  exists (select 1 from public.agreements where pet_id = '20000000-0000-0000-0000-dec21a0c0004' and signed_as = 'TEST Pol Two (in salon)')
  and (select p ->> 'state' = 'on_file' from s994, jsonb_array_elements(j -> 'policies') p where k = 'tablet' and p ->> 'policy' = 'Matted pets')
  and (select done_how = 'withdrawn' from public.pet_policy_requests where pet_id = '20000000-0000-0000-0000-dec21a0c0005')
  and not exists (select 1 from public.agreements where pet_id = '20000000-0000-0000-0000-dec21a0c0005'));

set role anon;
select pg_temp.refused('PO p: visitors can''t ask for OKs or read the asks',
  $$select public.staff_ask_pet_policy('20000000-0000-0000-0000-dec21a0c0002', 'Matted pets')$$);
select pg_temp.refused('PO q: visitors can''t read pet_policy_requests', $$select count(*) from public.pet_policy_requests$$);
reset role;
