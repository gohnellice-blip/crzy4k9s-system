-- Tests: pet profiles round 3 (Dec 20): banners + colours, gentle spot details, grouped words (up to 8), bio, family card. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, auth_user_id) values
  ('10000000-0000-0000-0000-000000995a01', 'TEST Round', '905-555-9951', 'ROUND99510', null);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000995a01', '10000000-0000-0000-0000-000000995a01', 'TEST Fern', 'dog');
create temp table s995 (k text, j jsonb);
grant all on s995 to anon, authenticated;
create temp table n995 as select count(*) as n from public.staff_notes;
create or replace function pg_temp.save(k text, extra jsonb) returns void language sql as
  $$ insert into s995 select k, public.site_save_pet_profile(jsonb_build_object('code', 'ROUND99510', 'pet', '20000000-0000-0000-0000-000000995a01') || extra) $$;
create or replace function pg_temp.card(k text, extra jsonb) returns void language sql as
  $$ insert into s995 select k, public.site_save_family_card(jsonb_build_object('code', 'ROUND99510') || extra) $$;

select pg_temp.check('R3 a: a pet set up before keeps its banner, in red, with no details or bio',
  (select banner = 'spots' and banner_colour = 'red' and gentle_notes = '[]'::jsonb and bio is null from public.pets where id = '20000000-0000-0000-0000-000000995a01'));

set role anon;
select pg_temp.save('look', '{"banner":"peekcat","bannerColour":"teal","bio":"  Hi, I''m Fern!  "}');
select pg_temp.save('bad banner', '{"banner":"tiger"}');
select pg_temp.save('pink', '{"bannerColour":"pink"}');
select pg_temp.save('rainbow', '{"bannerColour":"rainbow"}');
reset role;
select pg_temp.check('R3 b: any banner fits any pet (a cat banner on a dog), new colours save, bio is tidied',
  (select j ->> 'ok' = 'true' from s995 where k = 'look')
  and (select banner = 'peekcat' and bio = 'Hi, I''m Fern!' from public.pets where id = '20000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 c: unknown banners and colours are refused; pink is a family''s choice and saves',
  (select bool_and(j ->> 'ok' = 'false') from s995 where k in ('bad banner', 'rainbow'))
  and (select j ->> 'ok' = 'true' from s995 where k = 'pink')
  and (select banner = 'peekcat' and banner_colour = 'pink' from public.pets where id = '20000000-0000-0000-0000-000000995a01'));

-- Gentle spot details
set role anon;
select pg_temp.save('marks', '{"gentleMarks":["134|214|back_paws","296|66|ears"],"gentleNotes":[{"side":"left","why":["chewing","sore"],"since":"new","note":"  since the snow "},{"side":"both","why":[],"since":"always","note":""}]}');
select pg_temp.save('marks again', '{"gentleMarks":["134|214|back_paws","296|66|ears"],"gentleNotes":[{"side":"left","why":["chewing","sore"],"since":"new","note":"since the snow"},{"side":"both","why":[],"since":"always","note":""}]}');
select pg_temp.save('bad why', '{"gentleMarks":["134|214|back_paws"],"gentleNotes":[{"side":"left","why":["arthritis"]}]}');
select pg_temp.save('bad side', '{"gentleMarks":["134|214|back_paws"],"gentleNotes":[{"side":"up"}]}');
insert into s995 select 'page', public.site_profile('ROUND99510');
reset role;
select pg_temp.check('R3 d: each mark keeps its side, what was noticed, since when and a tidied note',
  (select j ->> 'ok' = 'true' from s995 where k = 'marks')
  and (select gentle_notes -> 0 ->> 'side' = 'left' and gentle_notes -> 0 -> 'why' @> '["chewing","sore"]' and gentle_notes -> 0 ->> 'since' = 'new'
        and gentle_notes -> 0 ->> 'note' = 'since the snow' and gentle_notes -> 1 ->> 'side' = 'both' and jsonb_array_length(gentle_notes) = 2
       from public.pets where id = '20000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 e: made-up reasons (a diagnosis word) and unknown sides are refused',
  (select bool_and(j ->> 'ok' = 'false') from s995 where k in ('bad why', 'bad side'))
  and (select jsonb_array_length(gentle_notes) = 2 from public.pets where id = '20000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 f: one staff note when the details change, none when saved again the same',
  (select count(*) from public.staff_notes) = (select n from n995) + 1);
select pg_temp.check('R3 g: the page hands back details, bio, colour, word groups and the family card',
  (select p -> 'gentleNotes' -> 0 ->> 'side' = 'left' and p ->> 'bio' = 'Hi, I''m Fern!' and p ->> 'bannerColour' = 'pink'
     and jsonb_array_length(j -> 'traitGroups') = 5 and j -> 'card' ->> 'banner' = 'spots' and j -> 'card' ->> 'colour' = 'red'
   from s995, jsonb_array_elements(j -> 'pets') p where k = 'page'));

-- Marks without details still save (details left blank); old gentleSpots saves clear the details.
set role anon;
select pg_temp.save('no notes', '{"gentleMarks":["134|214|back_paws"]}');
reset role;
select pg_temp.check('R3 h: marks sent without details save with blank details',
  (select gentle_notes = '[{"side":"","why":[],"since":"","note":""}]'::jsonb from public.pets where id = '20000000-0000-0000-0000-000000995a01'));

-- Personality: up to 8, grouped list, species words
set role anon;
select pg_temp.save('eight', '{"traits":["Treat lover","Nervous of dryers","Velcro pet","Senior","Wiggly","Likes it quiet","Brave","Puppy energy"]}');
select pg_temp.save('nine', '{"traits":["Treat lover","Nervous of dryers","Velcro pet","Senior","Wiggly","Likes it quiet","Brave","Puppy energy","Silly"]}');
select pg_temp.save('kitten on a dog', '{"traits":["Kitten energy"]}');
reset role;
select pg_temp.check('R3 i: up to 8 words save in the order picked',
  (select j ->> 'ok' = 'true' from s995 where k = 'eight')
  and (select traits[1] = 'Treat lover' and traits[8] = 'Puppy energy' and cardinality(traits) = 8 from public.pets where id = '20000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 j: 9 words, or a cat-only word on a dog, are refused',
  (select bool_and(j ->> 'ok' = 'false') from s995 where k in ('nine', 'kitten on a dog')));
select pg_temp.check('R3 k: the flat list holds every grouped word, including the original 12',
  (select value @> '["Treat lover","Shy at first","Wiggly","Talker","Senior","Velcro pet","Loves a towel dry","Nervous of dryers","Brave","Couch potato","Puppy energy","Likes to watch"]'::jsonb
     and jsonb_array_length(value) = 51 from public.app_settings where key = 'pet_traits'));

-- Family card
insert into storage.buckets (id, name) values ('pet-uploads', 'pet-uploads') on conflict do nothing;
insert into storage.objects (bucket_id, name) values ('pet-uploads', '10000000-0000-0000-0000-000000995a01/family/f.jpg');
set role anon;
select pg_temp.card('card', '{"banner":"hearts","colour":"plum","name":"  The Fern crew  "}');
select pg_temp.card('card photo', '{"photo":"10000000-0000-0000-0000-000000995a01/family/f.jpg"}');
select pg_temp.card('missing photo', '{"photo":"10000000-0000-0000-0000-000000995a01/family/nope.jpg"}');
select pg_temp.card('other family', '{"photo":"10000000-0000-0000-0000-000000000000/family/f.jpg"}');
select pg_temp.card('bad colour', '{"colour":"rainbow"}');
insert into s995 select 'nobody', public.site_save_family_card('{"code":"NOPE00000","banner":"hearts"}');
insert into s995 select 'page2', public.site_profile('ROUND99510');
reset role;
select pg_temp.check('R3 l: the family card saves banner, colour, a tidied name and a photo from their own folder',
  (select bool_and(j ->> 'ok' = 'true') from s995 where k in ('card', 'card photo'))
  and (select card_banner = 'hearts' and card_colour = 'plum' and card_name = 'The Fern crew' and card_photo_path like '%/family/f.jpg'
       from public.clients where id = '10000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 m: a missing photo, another family''s folder, an unknown colour and an unknown code are refused',
  (select bool_and(j ->> 'ok' = 'false') from s995 where k in ('missing photo', 'other family', 'bad colour', 'nobody'))
  and (select card_colour = 'plum' from public.clients where id = '10000000-0000-0000-0000-000000995a01'));
select pg_temp.check('R3 n: the page hands back the family card with its photo',
  (select j -> 'card' ->> 'name' = 'The Fern crew' and j -> 'card' ->> 'photo' like '%/family/f.jpg' from s995 where k = 'page2'));
