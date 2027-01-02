-- Tests: paste-in 74 (shorter hello, "human" anywhere, replies any time).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000074a1', 'Hana', '905-555-0741', true, 'HANAHANA74');
select pg_temp.check('closed "hello" reply is Ellice''s shorter wording (no "quote", "as soon as they can", "bear with me")',
  (select value ->> 'after_hours' from public.app_settings where key = 'text_templates')
    = 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re away from the salon right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" I can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.'
  and (select value ->> 'busy' from public.app_settings where key = 'text_templates') like '%the automated helper at Crzy4k9s & Cats 2. We''re in the salon with pets right now%');
select public.texts_incoming('+19055550741', 'hello', 'AC74a');
select pg_temp.check('a client''s "hello" gets the hello reply right away (no quiet-hours wait), even at night',
  exists (select 1 from public.messages where phone = '+19055550741' and template in ('after_hours', 'busy')
          and status in ('queued', 'sending', 'sent') and send_after <= now()));
select public.texts_incoming('+19055550741', 'Human, can you call me about Tuesday?', 'AC74b');
select pg_temp.check('"human" with a question reaches a person: handoff reply + helper goes quiet',
  exists (select 1 from public.messages where phone = '+19055550741' and template = 'helper_human_off')
  and exists (select 1 from public.helper_off where phone = '+19055550741'));
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
select pg_temp.check('every automatic reply is signed Pawdrey and still says it is automated', private.helper_text('footer') like ' - Pawdrey. I''m an automated helper and can make mistakes.%');
