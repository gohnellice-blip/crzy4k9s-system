-- Tests: lesson interest from Skin School posts (Dec 21). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-dec21ce50001', 'TEST Lesson', 'Client', '905-555-0471', 'LESSON0001');
create temp table lr (k text, r jsonb);
grant all on lr to anon;
set role anon;
insert into lr select 'client', public.site_lesson_interest('{"code":"LESSON0001","topic":"Brushing and combing","formats":["virtual","bogus"]}');
insert into lr select 'again', public.site_lesson_interest('{"code":"LESSON0001","topic":"Brushing and combing","formats":["in_person"]}');
insert into lr select 'nocon', public.site_lesson_interest('{"topic":"Nail trims at home","formats":["guides"],"species":["cat"],"firstName":"Visitor","contact":"v@example.ca","consent":false}');
insert into lr select 'con', public.site_lesson_interest('{"topic":"Nail trims at home","species":["dog"],"firstName":"Visitor","contact":"v2@example.ca","consent":true,"consentText":"Yes"}');
insert into lr select 'notopic', public.site_lesson_interest('{"topic":"  "}');
reset role;
select pg_temp.check('LI a: a signed-in client is saved on their account, once per topic, last pick wins',
  (select (r ->> 'client')::boolean from lr where k = 'client')
  and (select count(*) = 1 and bool_and(formats = array['in_person']) from public.lesson_interest where client_id = '10000000-0000-0000-0000-dec21ce50001'));
select pg_temp.check('LI b: staff get one quiet note for the client',
  (select count(*) = 1 from public.staff_notes where body like 'Interested in lessons: TEST Lesson Client (Brushing and combing)%'));
select pg_temp.check('LI c: a visitor without the consent tick: the vote is kept, no name or contact',
  exists (select 1 from public.lesson_interest where topic = 'Nail trims at home' and client_id is null and not consent
          and contact is null and first_name is null and species = array['cat'] and formats = array['guides']));
select pg_temp.check('LI d: a visitor with the tick: contact and the consent wording are kept',
  exists (select 1 from public.lesson_interest where contact = 'v2@example.ca' and consent and consent_text = 'Yes'));
select pg_temp.check('LI e: no topic is refused',
  (select not (r ->> 'ok')::boolean from lr where k = 'notopic'));
set role anon;
select pg_temp.check('LI f: visitors cannot read the list',
  not has_table_privilege('anon', 'public.lesson_interest', 'select'));
reset role;
select pg_temp.check('LI g: contact details can never be stored without consent',
  (select count(*) = 0 from public.lesson_interest where contact is not null and not consent and client_id is null));
