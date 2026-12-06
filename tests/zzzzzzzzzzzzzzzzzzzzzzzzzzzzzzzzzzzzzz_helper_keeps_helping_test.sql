-- Tests: paste-in 75 (helper keeps helping after HUMAN; quiet only when staff reply).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000075a1', 'Ivy', '905-555-0751', true, 'IVYIVYIV75'),
  ('10000000-0000-0000-0000-0000000075a2', 'Jo', '905-555-0752', true, 'JOJOJOJO75');
select public.texts_incoming('+19055550751', 'human', 'AC75a');
select public.texts_incoming('+19055550751', 'Hours?', 'AC75b');
select pg_temp.check('after HUMAN the helper still answers (a bare "Hours?" gets the hours reply)',
  exists (select 1 from public.messages where phone = '+19055550751' and template = 'helper_human'
          and body like '%In the meantime, I can still help%')
  and exists (select 1 from public.messages where phone = '+19055550751' and template = 'helper_hours'));
select public.texts_incoming('+19055550751', 'also my sister says hi', 'AC75c');
select pg_temp.check('after HUMAN, something the helper can''t answer just waits for staff (no second hello)',
  not exists (select 1 from public.messages where phone = '+19055550751' and template in ('busy', 'after_hours')));
select pg_temp.check('"tomorrow" typos are understood (tomotrow, tommorow, tmrw)',
  private.parse_day('can i bring pup tomotrow') = (now() at time zone 'America/Toronto')::date + 1
  and private.parse_day('tommorow?') = (now() at time zone 'America/Toronto')::date + 1
  and private.parse_day('tmrw pls') = (now() at time zone 'America/Toronto')::date + 1);
insert into public.messages (client_id, direction, phone, body, template, status, quo_message_id, sent_at) values
  ('10000000-0000-0000-0000-0000000075a2', 'outgoing', '+19055550752', 'Hi Jo, Ellice here!', 'typed', 'sent', 'AC75typed', now());
select public.texts_outgoing('+19055550752', 'Hi Jo, Ellice here!', 'AC75typed');
select public.texts_incoming('+19055550752', 'what is your address', 'AC75d');
select public.texts_incoming('+19055550752', 'ok see you then', 'AC75e');
select pg_temp.check('after a staff-screen reply: questions still answered, but no extra hello/passed-along text (paste-in 81 rule)',
  exists (select 1 from public.text_sessions where phone = '+19055550752' and kind = 'staff')
  and exists (select 1 from public.messages where phone = '+19055550752' and template = 'helper_address')
  and not exists (select 1 from public.messages where phone = '+19055550752' and template in ('after_hours', 'busy', 'passed')));
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
