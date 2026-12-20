-- Tests: client scheduling choices on "When do you like to come in?" (Dec 20).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-00000c5c0e01', 'Choices', '905-555-0611', 'CHOICES234');
set role anon;
create temp table r1 as select public.site_onboard(jsonb_build_object('code', 'CHOICES234', 'kind', 'prefs',
  'days', '[{"day": "thu", "when": ["afternoon", "evening", "night"]}]'::jsonb, 'howOften', '4',
  'earliestTime', '17:30', 'firm', true, 'spacing', 'exact', 'holiday', 'next_week')) r;
select pg_temp.check('new times are kept (Afternoon, Evening); made-up ones are dropped',
  (select r -> 'prefs' -> 'days' -> 0 -> 'when' = '["afternoon", "evening"]'::jsonb from r1));
select pg_temp.check('earliest time, how set, spacing and holiday are saved and read back',
  (select r -> 'prefs' ->> 'earliest_time' = '17:30:00' and (r -> 'prefs' ->> 'firm')::boolean
      and r -> 'prefs' ->> 'spacing' = 'exact' and r -> 'prefs' ->> 'holiday' = 'next_week' from r1));
create temp table r2 as select public.site_onboard(jsonb_build_object('code', 'CHOICES234', 'kind', 'prefs',
  'days', '[{"day": "thu", "when": ["after2"]}]'::jsonb, 'howOften', '4')) r;
select pg_temp.check('an older screen that leaves the new answers out doesn''t wipe them; "after2" is still accepted',
  (select r -> 'prefs' ->> 'earliest_time' = '17:30:00' and r -> 'prefs' ->> 'holiday' = 'next_week'
      and r -> 'prefs' -> 'days' -> 0 -> 'when' = '["after2"]'::jsonb from r2));
select pg_temp.check('a time before opening is refused',
  (select public.site_onboard(jsonb_build_object('code', 'CHOICES234', 'kind', 'prefs',
     'days', '[{"day": "thu", "when": ["morning"]}]'::jsonb, 'howOften', '4', 'earliestTime', '06:00')) ->> 'error' = 'time'));
select pg_temp.check('nonsense spacing or holiday is saved as "not said"',
  (select r -> 'prefs' -> 'spacing' = 'null'::jsonb and r -> 'prefs' -> 'holiday' = 'null'::jsonb
     from (select public.site_onboard(jsonb_build_object('code', 'CHOICES234', 'kind', 'prefs',
       'days', '[{"day": "thu", "when": ["morning"]}]'::jsonb, 'howOften', '4', 'spacing', 'monthly', 'holiday', 'skip')) r) x));
reset role;
