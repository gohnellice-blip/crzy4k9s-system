-- Tests: client pet profiles, step A (Dec 20). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000993a01', 'TEST Profile', '905-555-9931', 'PROFIL9931'),
  ('10000000-0000-0000-0000-000000993a02', 'TEST Other', '905-555-9932', 'OTHERS9932');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000993a01', '10000000-0000-0000-0000-000000993a01', 'TEST Pip', 'dog'),
  ('20000000-0000-0000-0000-000000993a02', '10000000-0000-0000-0000-000000993a02', 'TEST Fig', 'cat');
insert into public.pet_uploads (client_id, pet_id, kind, path) values
  ('10000000-0000-0000-0000-000000993a01', '20000000-0000-0000-0000-000000993a01', 'photo',
   '10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/mine.jpg');
insert into public.client_reports (pet_id, body, photo_paths, status) values
  ('20000000-0000-0000-0000-000000993a01', 'x', array['10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/report-1.jpg'], 'sent'),
  ('20000000-0000-0000-0000-000000993a01', 'x', array['10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/draft-1.jpg'], 'draft');
create temp table s993 (k text, j jsonb);
grant all on s993 to anon;
create temp table n993 as select count(*) as n from public.staff_notes;
create or replace function pg_temp.save(k text, extra jsonb, code text default 'PROFIL9931', pet text default '20000000-0000-0000-0000-000000993a01') returns void language sql as
  $$ insert into s993 select k, public.site_save_pet_profile(jsonb_build_object('code', code, 'pet', pet) || extra) $$;

set role anon;
select pg_temp.save('all', '{"nickname":"  Pipster ","gotchaDate":"2022-04-03","likes":"Biscuits","relax":"Calm voice","remember":"No chicken treats","traits":["Treat lover","Wiggly"],"gentleSpots":["ears","back_paws"],"banner":"paws","photo":"10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/mine.jpg"}');
select pg_temp.save('likes only', '{"likes":"Squeaky hedgehog"}');
select pg_temp.save('report photo', '{"photo":"10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/report-1.jpg"}');
select pg_temp.save('draft photo', '{"photo":"10000000-0000-0000-0000-000000993a01/20000000-0000-0000-0000-000000993a01/draft-1.jpg"}');
select pg_temp.save('other folder photo', '{"photo":"10000000-0000-0000-0000-000000993a02/20000000-0000-0000-0000-000000993a02/x.jpg"}');
select pg_temp.save('nine traits', '{"traits":["Treat lover","Wiggly","Brave","Senior","Talker","Silly","Diva","Couch potato","Startles easily"]}');  -- up to 8 since round 3
select pg_temp.save('made-up trait', '{"traits":["Sneaky"]}');
select pg_temp.save('bad spot', '{"gentleSpots":["elbow"]}');
select pg_temp.save('bad banner', '{"banner":"pink"}');
select pg_temp.save('future gotcha', '{"gotchaDate":"2099-01-01"}');
select pg_temp.save('someone else''s pet', '{"likes":"hack"}', 'PROFIL9931', '20000000-0000-0000-0000-000000993a02');
select pg_temp.save('bad code', '{"likes":"hack"}', 'ZZZZZZZZZZ');
insert into s993 select 'profile', public.site_profile('PROFIL9931');
reset role;

select pg_temp.check('PP a: saving every part works and returns the page with the new fields',
  (select j ->> 'ok' = 'true' and jsonb_array_length(j -> 'traitChoices') >= 12 from s993 where k = 'all')
  and (select nickname = 'Pipster' and gotcha_date = '2022-04-03' and relax = 'Calm voice' and remember = 'No chicken treats'
       and traits = array['Treat lover', 'Wiggly'] and gentle_spots @> array['ears', 'back_paws'] and banner = 'paws'
       from public.pets where id = '20000000-0000-0000-0000-000000993a01'));
select pg_temp.check('PP b: sending one part leaves the others alone',
  (select likes = 'Squeaky hedgehog' and nickname = 'Pipster' and remember = 'No chicken treats' from public.pets where id = '20000000-0000-0000-0000-000000993a01'));
select pg_temp.check('PP c: a photo from a sent visit summary can be the profile photo; a draft one or another folder cannot',
  (select j ->> 'ok' = 'true' from s993 where k = 'report photo')
  and (select j ->> 'error' = 'photo' from s993 where k = 'draft photo')
  and (select j ->> 'error' = 'photo' from s993 where k = 'other folder photo')
  and (select photo_path like '%report-1.jpg' from public.pets where id = '20000000-0000-0000-0000-000000993a01'));
select pg_temp.check('PP d: the page shows the photo, traits and gentle spots',
  (select p ->> 'photo' like '%report-1.jpg' and p -> 'traits' = '["Treat lover", "Wiggly"]'::jsonb and p ->> 'banner' = 'paws'
     from s993, jsonb_array_elements(j -> 'pets') p where k = 'profile'));
select pg_temp.check('PP e: more than 8 traits (4 before round 3), made-up traits, unknown spots, unknown banners and future gotcha days are refused',
  (select bool_and(j ->> 'ok' = 'false') from s993 where k in ('nine traits', 'made-up trait', 'bad spot', 'bad banner', 'future gotcha')));
select pg_temp.check('PP f: another client''s pet and a wrong link are refused, and that pet is untouched',
  (select j ->> 'error' = 'pet' from s993 where k = 'someone else''s pet')
  and (select j ->> 'error' = 'notfound' from s993 where k = 'bad code')
  and (select likes is null from public.pets where id = '20000000-0000-0000-0000-000000993a02'));
select pg_temp.check('PP g: one quiet staff note for Please remember + gentle spots, none for likes or photos',
  (select count(*) from public.staff_notes) = (select n from n993) + 1
  and exists (select 1 from public.staff_notes where author_id is null and to_id is null
              and body like 'Pet profile updated: TEST Pip%changed Please remember and gentle spots'));
update public.pets set photo_path = 'somewhere/else.jpg' where id = '20000000-0000-0000-0000-000000993a01';
select pg_temp.check('PP h: a photo that is not one of the pet''s own is never handed out',
  (select p ->> 'photo' is null from jsonb_array_elements(public.site_profile('PROFIL9931') -> 'pets') p));
select pg_temp.check('PP i: visitors still cannot read pets directly', not has_table_privilege('anon', 'public.pets', 'select'));
