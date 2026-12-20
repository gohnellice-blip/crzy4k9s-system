-- Tests: pet profiles round 2 (Dec 20): client's own gentle marks + profile photo upload. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, auth_user_id) values
  ('10000000-0000-0000-0000-000000994a01', 'TEST Marks', '905-555-9941', 'MARKS99410', null);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000994a01', '10000000-0000-0000-0000-000000994a01', 'TEST Moss', 'cat');
create temp table s994 (k text, j jsonb);
grant all on s994 to anon, authenticated;
create temp table n994 as select count(*) as n from public.staff_notes;
create or replace function pg_temp.save(k text, extra jsonb) returns void language sql as
  $$ insert into s994 select k, public.site_save_pet_profile(jsonb_build_object('code', 'MARKS99410', 'pet', '20000000-0000-0000-0000-000000994a01') || extra) $$;

set role anon;
select pg_temp.save('marks', '{"gentleMarks":["330|80|ears","150|214|back_paws","322|76|ears"]}');
select pg_temp.save('same marks', '{"gentleMarks":["330|80|ears","150|214|back_paws","322|76|ears"]}');
select pg_temp.save('bad area', '{"gentleMarks":["10|10|elbow"]}');
select pg_temp.save('off picture', '{"gentleMarks":["999|10|ears"]}');
select pg_temp.save('junk', '{"gentleMarks":["ears"]}');
select pg_temp.save('thirteen', '{"gentleMarks":["1|1|ears","2|1|ears","3|1|ears","4|1|ears","5|1|ears","6|1|ears","7|1|ears","8|1|ears","9|1|ears","10|1|ears","11|1|ears","12|1|ears","13|1|ears"]}');
insert into s994 select 'page', public.site_profile('MARKS99410');
reset role;

select pg_temp.check('PM a: marks save in tap order and the area words are worked out from them',
  (select j ->> 'ok' = 'true' from s994 where k = 'marks')
  and (select gentle_marks = array['330|80|ears', '150|214|back_paws', '322|76|ears'] and gentle_spots = array['ears', 'back_paws']
       from public.pets where id = '20000000-0000-0000-0000-000000994a01'));
select pg_temp.check('PM b: the page hands back the marks',
  (select p -> 'gentleMarks' = '["330|80|ears", "150|214|back_paws", "322|76|ears"]'::jsonb from s994, jsonb_array_elements(j -> 'pets') p where k = 'page'));
select pg_temp.check('PM c: unknown areas, spots off the picture, junk and more than 12 marks are refused',
  (select bool_and(j ->> 'ok' = 'false') from s994 where k in ('bad area', 'off picture', 'junk', 'thirteen'))
  and (select cardinality(gentle_marks) = 3 from public.pets where id = '20000000-0000-0000-0000-000000994a01'));
select pg_temp.check('PM d: one staff note when marks change, none when the same marks are saved again',
  (select count(*) from public.staff_notes) = (select n from n994) + 1);

-- Old page sending gentleSpots: becomes marks at the usual place on the outline.
set role anon;
select pg_temp.save('old page', '{"gentleSpots":["tail","neck"]}');
reset role;
select pg_temp.check('PM e: an old-style save still works and places marks on the outline',
  (select gentle_spots @> array['tail', 'neck'] and cardinality(gentle_spots) = 2 and cardinality(gentle_marks) = 2
          and gentle_marks @> array['98|166|tail'] from public.pets where id = '20000000-0000-0000-0000-000000994a01'));

-- Profile photo upload: signed-in only, own folder, not tied to a visit, can be chosen as the profile photo.
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-000000994a01', '10000000-0000-0000-0000-000000994a01', now() + interval '3 days', now() + interval '3 days 1 hour', 'booked');
insert into public.appointment_items (appointment_id, pet_id) values ('30000000-0000-0000-0000-000000994a01', '20000000-0000-0000-0000-000000994a01');
set role anon;
insert into s994 select 'not signed in', public.site_add_upload('{"code":"MARKS99410","pet":"20000000-0000-0000-0000-000000994a01","kind":"profile_photo","path":"10000000-0000-0000-0000-000000994a01/20000000-0000-0000-0000-000000994a01/p.jpg"}');
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-000000994a01', 'marks994@x.ca');
update public.clients set auth_user_id = '00000000-0000-0000-0000-000000994a01' where id = '10000000-0000-0000-0000-000000994a01';
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000994a01';
set role authenticated;
insert into s994 select 'upload', public.site_add_upload('{"code":"MARKS99410","pet":"20000000-0000-0000-0000-000000994a01","kind":"profile_photo","path":"10000000-0000-0000-0000-000000994a01/20000000-0000-0000-0000-000000994a01/p.jpg","note":"hi"}');
insert into s994 select 'wrong folder', public.site_add_upload('{"code":"MARKS99410","pet":"20000000-0000-0000-0000-000000994a01","kind":"profile_photo","path":"10000000-0000-0000-0000-000000000000/x/p.jpg"}');
select pg_temp.save('use it', '{"photo":"10000000-0000-0000-0000-000000994a01/20000000-0000-0000-0000-000000994a01/p.jpg"}');
insert into s994 select 'uploads', public.site_uploads('MARKS99410');
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('PM g: a profile photo needs a proper sign-in and their own folder',
  (select j ->> 'error' = 'signin' from s994 where k = 'not signed in')
  and (select j ->> 'error' = 'path' from s994 where k = 'wrong folder')
  and (select j ->> 'ok' = 'true' from s994 where k = 'upload'));
select pg_temp.check('PM h: the profile photo is not added to the next visit, keeps no note, and makes no staff request',
  (select appointment_id is null and note is null from public.pet_uploads where pet_id = '20000000-0000-0000-0000-000000994a01' and kind = 'profile_photo')
  and not exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-000000994a01'));
select pg_temp.check('PM i: the uploaded photo can be picked as the profile photo and is handed back on the page',
  (select j ->> 'ok' = 'true' from s994 where k = 'use it')
  and (select p ->> 'photo' like '%/p.jpg' from jsonb_array_elements(public.site_profile('MARKS99410') -> 'pets') p));
