-- Tests: onboarding stops early when rabies isn't up to date.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, link_code) values ('10000000-0000-0000-0000-0000000000f7', 'Rabies', 'RABIES2345');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000000f7', '10000000-0000-0000-0000-0000000000f7', 'Pip', 'dog'),
  ('20000000-0000-0000-0000-0000000000f8', '10000000-0000-0000-0000-0000000000f7', 'Pop', 'cat');
select pg_temp.check('rabies unknown: both pets asked, rabies status shown, not blocked',
  (select jsonb_array_length(n -> 'pets') = 2 and not (n ->> 'rabies_blocked')::boolean
          and (select bool_and(e ->> 'rabies' = 'unknown') from jsonb_array_elements(n -> 'pet_names') e)
     from (select public.site_needs('RABIES2345') n) x));
select public.site_checkin('{"code": "RABIES2345", "kind": "profile", "pets": [{"id": "20000000-0000-0000-0000-0000000000f7", "rabies": "no"}]}'::jsonb);
select pg_temp.check('one pet "No": that pet is not asked anything more; the other still is; not blocked',
  (select jsonb_array_length(n -> 'pets') = 1 and n -> 'pets' -> 0 ->> 'name' = 'Pop' and not (n ->> 'rabies_blocked')::boolean
     from (select public.site_needs('RABIES2345') n) x));
select public.site_checkin('{"code": "RABIES2345", "kind": "profile", "pets": [{"id": "20000000-0000-0000-0000-0000000000f8", "rabies": "no"}]}'::jsonb);
select pg_temp.check('every pet "No": blocked, nothing more asked about the pets',
  (select (n ->> 'rabies_blocked')::boolean and jsonb_array_length(n -> 'pets') = 0
     from (select public.site_needs('RABIES2345') n) x));
select public.site_checkin('{"code": "RABIES2345", "kind": "profile", "pets": [{"id": "20000000-0000-0000-0000-0000000000f8", "rabies": "vet_note"}]}'::jsonb);
select pg_temp.check('a vet''s note counts: no longer blocked',
  (select not (n ->> 'rabies_blocked')::boolean from (select public.site_needs('RABIES2345') n) x));
