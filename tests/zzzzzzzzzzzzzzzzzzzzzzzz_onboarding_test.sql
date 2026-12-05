-- Tests: onboarding (welcome tour + booking preferences) and the staff list.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ef001', 'Nora', 'Pike', '905-555-0601', 'NORAPIKEN2');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000ef001', '10000000-0000-0000-0000-0000000ef001', 'Mittens', 'cat'),
  ('20000000-0000-0000-0000-0000000ef002', '10000000-0000-0000-0000-0000000ef001', 'Rex', 'dog');
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('10000000-0000-0000-0000-0000000ef001', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', 'daysmart', true);

set role anon;
select pg_temp.check('a client starts with the welcome and preferences to do',
  (select (n ->> 'welcome_needed')::boolean and (n ->> 'prefs_needed')::boolean and jsonb_array_length(n -> 'pet_names') = 2
     from (select public.site_needs('NORAPIKEN2') n) x));
select pg_temp.check('the welcome is remembered',
  (select not (r ->> 'welcome_needed')::boolean from (select public.site_onboard('{"code": "NORAPIKEN2", "kind": "welcome"}') r) x));
select pg_temp.check('preferences need at least one day and how often',
  (select r ->> 'error' = 'days' from (select public.site_onboard('{"code": "NORAPIKEN2", "kind": "prefs", "days": [], "howOften": "4"}') r) x)
  and (select r ->> 'error' = 'often' from (select public.site_onboard('{"code": "NORAPIKEN2", "kind": "prefs", "days": [{"day": "tue", "when": ["morning"]}], "howOften": "5"}') r) x));
select public.site_onboard(jsonb_build_object('code', 'NORAPIKEN2', 'kind', 'prefs',
  'days', '[{"day": "tue", "when": ["morning", "nonsense"]}, {"day": "sun", "when": ["morning"]}, {"day": "fri", "when": ["after2"]}]'::jsonb,
  'howOften', '4', 'sameGroomer', true, 'earlierOk', true,
  'alternate', '["20000000-0000-0000-0000-0000000ef001", "20000000-0000-0000-0000-00000000dead"]'::jsonb, 'notes', 'Fridays after school'));
reset role;
select pg_temp.check('preferences are saved cleanly (no Sundays, no made-up times, only their own pets)',
  (select days = '[{"day": "tue", "when": ["morning"]}, {"day": "fri", "when": ["after2"]}]'::jsonb
          and how_often = '4' and earlier_ok and alternate = '["20000000-0000-0000-0000-0000000ef001"]'::jsonb
     from public.client_preferences where client_id = '10000000-0000-0000-0000-0000000ef001'));

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table ob as select * from public.staff_onboarding();
reset role;
select pg_temp.check('staff see each active client''s onboarding progress',
  (select welcomed and prefs_ok and not details_ok and next_visit is not null from ob where client_id = '10000000-0000-0000-0000-0000000ef001'));
select pg_temp.check('the public site cannot read preferences directly', not has_table_privilege('anon', 'public.client_preferences', 'select'));
