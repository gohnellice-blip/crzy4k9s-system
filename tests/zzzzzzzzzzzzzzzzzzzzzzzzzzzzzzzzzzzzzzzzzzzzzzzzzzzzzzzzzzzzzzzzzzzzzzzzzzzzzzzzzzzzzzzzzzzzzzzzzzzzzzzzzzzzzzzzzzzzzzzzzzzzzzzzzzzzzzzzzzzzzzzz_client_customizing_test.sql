-- Tests: client customizing (Dec 21): finishing touches, how we like the cut, what we call you, saved pickup people. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, auth_user_id) values
  ('10000000-0000-0000-0000-000000996a01', 'TEST Custom', '905-555-9961', 'CUSTM99610', null),
  ('10000000-0000-0000-0000-000000996a02', 'TEST Other', '905-555-9962', 'OTHER99620', null);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000996a01', '10000000-0000-0000-0000-000000996a01', 'TEST Moss', 'dog'),
  ('20000000-0000-0000-0000-000000996a02', '10000000-0000-0000-0000-000000996a02', 'TEST Fig', 'cat');
insert into public.pet_uploads (client_id, pet_id, kind, path) values
  ('10000000-0000-0000-0000-000000996a01', '20000000-0000-0000-0000-000000996a01', 'photo',
   '10000000-0000-0000-0000-000000996a01/20000000-0000-0000-0000-000000996a01/cut.jpg');
create temp table s996 (k text, j jsonb);
grant all on s996 to anon, authenticated;
create temp table n996 as select count(*) as n from public.staff_notes;
create or replace function pg_temp.fin(k text, extra jsonb) returns void language sql as
  $$ insert into s996 select k, public.site_save_pet_finish(jsonb_build_object('code', 'CUSTM99610', 'pet', '20000000-0000-0000-0000-000000996a01') || extra) $$;

set role anon;
select pg_temp.fin('touches', '{"bandana":"no","scent":"free"}');
select pg_temp.fin('bad bandana', '{"bandana":"maybe"}');
select pg_temp.fin('bad scent', '{"scent":"lavender"}');
select pg_temp.fin('cut', '{"cutPhoto":"10000000-0000-0000-0000-000000996a01/20000000-0000-0000-0000-000000996a01/cut.jpg","cutNote":"  short body, fluffy ears  "}');
select pg_temp.fin('not their photo', '{"cutPhoto":"10000000-0000-0000-0000-000000996a02/20000000-0000-0000-0000-000000996a02/x.jpg"}');
insert into s996 select 'other pet', public.site_save_pet_finish('{"code":"CUSTM99610","pet":"20000000-0000-0000-0000-000000996a02","bandana":"yes"}');
reset role;
select pg_temp.check('CC a: bandana and scent choices save',
  (select j ->> 'ok' = 'true' from s996 where k = 'touches')
  and (select finish_bandana = 'no' and finish_scent = 'free' from public.pets where id = '20000000-0000-0000-0000-000000996a01'));
select pg_temp.check('CC b: unknown choices are refused and change nothing',
  (select bool_and(j ->> 'ok' = 'false') from s996 where k in ('bad bandana', 'bad scent'))
  and (select finish_bandana = 'no' and finish_scent = 'free' from public.pets where id = '20000000-0000-0000-0000-000000996a01'));
select pg_temp.check('CC c: the cut photo must be one of the pet''s own photos; the note is tidied',
  (select j ->> 'ok' = 'true' from s996 where k = 'cut')
  and (select j ->> 'ok' = 'false' from s996 where k = 'not their photo')
  and (select cut_note = 'short body, fluffy ears' and cut_photo_path like '%/cut.jpg' from public.pets where id = '20000000-0000-0000-0000-000000996a01'));
select pg_temp.check('CC d: a family can''t change another family''s pet',
  (select j ->> 'ok' = 'false' from s996 where k = 'other pet')
  and (select finish_bandana is null from public.pets where id = '20000000-0000-0000-0000-000000996a02'));
select pg_temp.check('CC e: the page hands back the choices',
  (select j -> 'pets' -> 0 ->> 'bandana' = 'no' and j -> 'pets' -> 0 ->> 'scent' = 'free' and j -> 'pets' -> 0 ->> 'cutPhoto' like '%/cut.jpg'
     and j -> 'pets' -> 0 ->> 'cutNote' = 'short body, fluffy ears' from s996 where k = 'cut'));
select pg_temp.check('CC f: staff get one quiet note per change (touches, then cut)',
  (select count(*) from public.staff_notes) - (select n from n996) = 2
  and exists (select 1 from public.staff_notes where body like 'Pet profile updated: TEST Moss%finishing touches'));

set role anon;
select pg_temp.fin('clear', '{"bandana":"","cutPhoto":""}');
insert into s996 select 'call me', public.site_save_call_me('{"code":"CUSTM99610","callMe":"  Sam  "}');
insert into s996 select 'people', public.site_save_pickup_people('{"code":"CUSTM99610","people":[{"name":" Grandma ","phone":"905-555-0101"},{"name":"Neighbour","phone":"(905) 555-0102"}]}');
insert into s996 select 'bad phone', public.site_save_pickup_people('{"code":"CUSTM99610","people":[{"name":"Uncle","phone":"123"}]}');
insert into s996 select 'no name', public.site_save_pickup_people('{"code":"CUSTM99610","people":[{"name":"","phone":"905-555-0103"}]}');
insert into s996 select 'too many', public.site_save_pickup_people('{"code":"CUSTM99610","people":[{"name":"a","phone":"9055550101"},{"name":"b","phone":"9055550102"},{"name":"c","phone":"9055550103"},{"name":"d","phone":"9055550104"},{"name":"e","phone":"9055550105"}]}');
insert into s996 select 'nobody', public.site_save_call_me('{"code":"NOPE00000","callMe":"x"}');
reset role;
select pg_temp.check('CC g: an empty choice clears it (no preference)',
  (select finish_bandana is null and finish_scent = 'free' and cut_photo_path is null from public.pets where id = '20000000-0000-0000-0000-000000996a01'));
select pg_temp.check('CC h: what we call you saves, tidied, and shows on the page',
  (select call_me = 'Sam' from public.clients where id = '10000000-0000-0000-0000-000000996a01')
  and (select j ->> 'callMe' = 'Sam' from s996 where k = 'call me'));
select pg_temp.check('CC i: saved pickup people save (up to 4, real mobile numbers, names needed)',
  (select jsonb_array_length(pickup_people) = 2 and pickup_people -> 0 ->> 'name' = 'Grandma' from public.clients where id = '10000000-0000-0000-0000-000000996a01')
  and (select bool_and(j ->> 'ok' = 'false') from s996 where k in ('bad phone', 'no name', 'too many', 'nobody'))
  and (select jsonb_array_length(j -> 'pickupPeople') = 2 from s996 where k = 'people'));
