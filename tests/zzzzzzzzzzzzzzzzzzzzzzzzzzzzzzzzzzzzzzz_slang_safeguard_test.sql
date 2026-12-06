-- Tests: paste-in 76 (typo/slang safeguard, "can I come tmrw", nobody left hanging).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
select pg_temp.check('slang and typos become plain words',
  private.text_normalize('Can u c me tmrw pls') = 'can you c me tomorrow please'
  and private.text_normalize('r u open 2day?') = 'are you open today?'
  and private.text_normalize('wat r ur hrs') = 'what are your hours'
  and private.text_normalize('Can I bring pup tomotrow for a nail trim?') = 'can i bring pup tomorrow for a nail trim?'
  and private.text_normalize('any appts avail weds') = 'any appointments available wednesday'
  and private.text_normalize('im running late') = 'im running late');
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000076a1', 'Kai', '905-555-0761', true, 'KAIKAIKA76');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000076a1', '10000000-0000-0000-0000-0000000076a1', 'Mochi', 'dog');
select public.texts_incoming('+19055550761', 'Can I come tmrw', 'AC76a');
select pg_temp.check('"Can I come tmrw" is a booking question: the helper answers (not treated as a pickup question)',
  exists (select 1 from public.messages where phone = '+19055550761' and direction = 'outgoing' and template like 'helper_%'));
select public.texts_incoming('+19055550761', 'blah blah something else', 'AC76b');
select public.texts_incoming('+19055550761', 'and one more odd thing', 'AC76c');
select pg_temp.check('something the helper can''t answer gets the hello first...',
  (select count(*) from public.messages where phone = '+19055550761' and template in ('after_hours', 'busy')) = 1);
select pg_temp.check('...then a short "passed along" instead of silence (only once in 3 hours)',
  (select count(*) from public.messages where phone = '+19055550761' and template = 'passed') = 1
  and exists (select 1 from public.messages where phone = '+19055550761' and template = 'passed'
              and body like 'Thanks, Kai! I''ve passed this along to Shauntra and Ellice%'));
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000076a2', 'Lu', '905-555-0762', true, 'LULULULU76');
select public.texts_incoming('+19055550762', 'human', 'AC76d');
select public.texts_incoming('+19055550762', 'my dog has a rash', 'AC76e');
select pg_temp.check('after HUMAN, a text the helper can''t answer gets "passed along" (not silence, not the hello)',
  exists (select 1 from public.messages where phone = '+19055550762' and template = 'passed')
  and not exists (select 1 from public.messages where phone = '+19055550762' and template in ('after_hours', 'busy')));
select pg_temp.check('running late still understood ("im late")',
  public.texts_incoming('+19055550762', 'im running late', 'AC76f') is not null);
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
