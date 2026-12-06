-- Tests: paste-in 73 (messaging ready): open = booked, hours wording, texts typed in the Quo app.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000073a1', 'Quinn', '905-555-0731', true, 'QUINNQUI73'),
  ('10000000-0000-0000-0000-0000000073a2', 'Remy', '905-555-0732', true, 'REMYREMY73');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-0000000073a1', '10000000-0000-0000-0000-0000000073a1',
   ('2031-05-14 10:00')::timestamp at time zone 'America/Toronto', ('2031-05-14 12:00')::timestamp at time zone 'America/Toronto', 'booked', now()),
  ('30000000-0000-0000-0000-0000000073a2', '10000000-0000-0000-0000-0000000073a1',
   ('2031-05-14 13:00')::timestamp at time zone 'America/Toronto', ('2031-05-14 15:00')::timestamp at time zone 'America/Toronto', 'cancelled', now());
set session_replication_role = origin;

select pg_temp.check('open = booked: 30 min before the first appointment through the end of the last one',
  private.is_open_at(('2031-05-14 09:45')::timestamp at time zone 'America/Toronto')
  and private.is_open_at(('2031-05-14 11:30')::timestamp at time zone 'America/Toronto')
  and not private.is_open_at(('2031-05-14 09:00')::timestamp at time zone 'America/Toronto')
  and not private.is_open_at(('2031-05-14 12:30')::timestamp at time zone 'America/Toronto'));
select pg_temp.check('a weekday with nothing booked is closed (cancelled visits don''t count)',
  not private.is_open_at(('2031-05-15 11:00')::timestamp at time zone 'America/Toronto')
  and not private.is_open_at(('2031-05-14 14:00')::timestamp at time zone 'America/Toronto'));
select pg_temp.check('next opening words: "tomorrow", "later today", "on Wednesday"',
  private.next_open_words(('2031-05-13 19:00')::timestamp at time zone 'America/Toronto') = 'tomorrow'
  and private.next_open_words(('2031-05-14 07:00')::timestamp at time zone 'America/Toronto') = 'later today'
  and private.next_open_words(('2031-05-11 19:00')::timestamp at time zone 'America/Toronto') = 'on Wednesday');
select pg_temp.check('hours reply: by appointment only, weekdays + one Saturday a month, no fixed reply hours',
  (select value ->> 'hours' from public.app_settings where key = 'helper_templates')
    = 'We''re open by appointment only, usually weekdays, plus one Saturday a month for nail trims. We reply to messages as soon as we can. You can book or change anytime: {link}');
select pg_temp.check('1-hour reminder says "let us know before your appointment time"',
  (select value ->> 'reminder_1hr' from public.app_settings where key = 'text_templates')
    like '%Running late? Just let us know before your appointment time. - Crzy4k9s & Cats 2%');

-- Texts from the Quo number
insert into public.messages (id, client_id, direction, phone, body, template, status, quo_message_id, sent_at) values
  ('40000000-0000-0000-0000-0000000073a1', '10000000-0000-0000-0000-0000000073a1', 'outgoing', '+19055550731', 'Our reminder', 'typed', 'sent', 'AC73one', now()),
  ('40000000-0000-0000-0000-0000000073a2', '10000000-0000-0000-0000-0000000073a1', 'outgoing', '+19055550731', 'Saved late', 'typed', 'sent', null, now());
select public.texts_outgoing('+19055550731', 'Our reminder', 'AC73one');
select public.texts_outgoing('+19055550731', 'Saved late', 'AC73two');
select pg_temp.check('the system''s own texts are just marked delivered (also when Quo is faster than us), no copies',
  (select status from public.messages where id = '40000000-0000-0000-0000-0000000073a1') = 'delivered'
  and (select quo_message_id from public.messages where id = '40000000-0000-0000-0000-0000000073a2') = 'AC73two'
  and (select count(*) from public.messages where client_id = '10000000-0000-0000-0000-0000000073a1' and direction = 'outgoing') = 2);

insert into public.messages (client_id, direction, phone, body, status) values
  ('10000000-0000-0000-0000-0000000073a1', 'incoming', '+19055550731', 'Can I bring her at 2 instead?', 'received');
select public.texts_outgoing('+19055550731', 'Sure, 2 works! See you then.', 'AC73three');
select public.texts_outgoing('+19055550731', 'Sure, 2 works! See you then.', 'AC73three');
select pg_temp.check('a text typed in the Quo app is saved once in the client''s thread, labelled, and their texts count as read',
  (select count(*) from public.messages where quo_message_id = 'AC73three') = 1
  and exists (select 1 from public.messages where quo_message_id = 'AC73three' and template = 'quo_app'
              and client_id = '10000000-0000-0000-0000-0000000073a1' and status = 'delivered')
  and not exists (select 1 from public.messages where phone = '+19055550731' and direction = 'incoming' and read_at is null));
select public.texts_incoming('+19055550731', 'what is the address again', 'AC73in1');
select pg_temp.check('after a Quo-app reply the helper stays quiet (3 hours), the client''s text is still saved',
  exists (select 1 from public.messages where quo_message_id = 'AC73in1')
  and not exists (select 1 from public.messages where phone = '+19055550731' and direction = 'outgoing' and status = 'queued'));

select public.texts_outgoing('+19055550732', 'Hi, it''s Crzy4k9s & Cats 2! Sorry we missed your call, we''re with pets. Text us here anytime.', 'AC73auto');
select pg_temp.check('Quo''s missed-call auto-text is saved as a Quo auto-text and does NOT quiet the helper',
  exists (select 1 from public.messages where quo_message_id = 'AC73auto' and template = 'quo_auto'
          and client_id = '10000000-0000-0000-0000-0000000073a2')
  and not exists (select 1 from public.text_sessions where phone = '+19055550732' and kind in ('human', 'staff')));
select public.texts_incoming('+19055550732', 'what is the address again', 'AC73in2');
select pg_temp.check('...so when they text back, the helper answers',
  exists (select 1 from public.messages where phone = '+19055550732' and direction = 'outgoing' and template is distinct from 'quo_auto'));
select public.texts_outgoing('+19055550799', 'Hi! Returning your call.', 'AC73new');
select pg_temp.check('a text to an unknown number from the Quo app is saved without a client',
  exists (select 1 from public.messages where quo_message_id = 'AC73new' and client_id is null and template = 'quo_app'));
select pg_temp.check('only the system (service role) can save Quo texts',
  not has_function_privilege('anon', 'public.texts_outgoing(text, text, text, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'public.texts_outgoing(text, text, text, timestamptz)', 'execute'));
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
