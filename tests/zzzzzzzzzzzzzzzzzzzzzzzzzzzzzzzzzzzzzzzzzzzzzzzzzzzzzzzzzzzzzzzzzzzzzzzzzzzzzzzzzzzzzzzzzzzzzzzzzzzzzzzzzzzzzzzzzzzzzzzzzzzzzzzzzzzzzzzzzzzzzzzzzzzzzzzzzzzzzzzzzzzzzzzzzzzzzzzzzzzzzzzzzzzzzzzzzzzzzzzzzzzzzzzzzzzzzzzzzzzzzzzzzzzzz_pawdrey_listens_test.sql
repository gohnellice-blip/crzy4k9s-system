-- Tests: the helper stays out of conversations, and HUMAN turns it off (Jan 1, 2027). Made-up people only.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when coalesce(ok, false) then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, last_name, phone, email, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000ab01', 'Nora', 'Talk', '905-555-0871', 'nt@x.ca', 'NORANORA87', true);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-00000000ab01', '10000000-0000-0000-0000-00000000ab01', 'Waffle', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000ab01', '10000000-0000-0000-0000-00000000ab01', now() + interval '3 days', now() + interval '3 days 1 hour', 'booked');
insert into public.appointment_items (appointment_id, pet_id, description) values ('30000000-0000-0000-0000-00000000ab01', '20000000-0000-0000-0000-00000000ab01', 'Groom');
-- time passes: everything said so far gets older
create function pg_temp.later(i interval) returns void language sql as $$
  update public.messages set created_at = created_at - i where phone = '+19055550871';
  update public.text_sessions set updated_at = updated_at - i where phone = '+19055550871'; $$;
create function pg_temp.say(msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+19055550871');
begin
  perform public.texts_incoming('+19055550871', msg, 'PL-' || gen_random_uuid());
  select string_agg(template, ',') into b from public.messages where phone = '+19055550871' and direction = 'outgoing' and status <> 'cancelled' and id <> all (before);
  perform pg_temp.later('1 minute');
  return coalesce(b, '-');
end $$;
create function pg_temp.ellice(msg text) returns void language plpgsql as $$ begin
  perform public.texts_outgoing('+19055550871', msg, 'PLO-' || gen_random_uuid()); perform pg_temp.later('1 minute'); end $$;
create function pg_temp.auto(tpl text) returns void language plpgsql as $$ begin
  insert into public.messages (client_id, direction, phone, body, template, status, appointment_id) values ('10000000-0000-0000-0000-00000000ab01', 'outgoing', '+19055550871', 'auto', tpl, 'delivered', '30000000-0000-0000-0000-00000000ab01');
  perform pg_temp.later('1 minute'); end $$;
create function pg_temp.fresh() returns void language plpgsql as $$ begin
  update public.clients set loss_note_id = null where id = '10000000-0000-0000-0000-00000000ab01';
  delete from public.messages where phone = '+19055550871'; delete from public.text_sessions where phone = '+19055550871';
  delete from public.helper_off; delete from public.staff_notes where body like '%Nora Talk%' or body like '%+19055550871%'; end $$;
create function pg_temp.talk(msg text) returns text language plpgsql as $$ begin
  perform pg_temp.fresh(); perform pg_temp.ellice('Hi Nora, it''s Ellice! Would Tuesday at 9:30 work?'); return pg_temp.say(msg); end $$;
create function pg_temp.cold(msg text) returns text language plpgsql as $$ begin perform pg_temp.fresh(); return pg_temp.say(msg); end $$;
create temp table bad (k text, m text, got text);
create temp table g (k int, got text);

-- In a conversation: silence for anything that belongs to it
insert into bad select 'quiet', x, pg_temp.talk(x) from unnest(array['Hmm, I was thinking a morning', 'Can we do earlier?', 'yes', 'ok', 'Tuesday works', 'what time?', 'Can you do Thursday instead?',
  'how much will that be?', 'can you call me?', 'who is this?', 'he has been itchy', 'it breaks my heart to see him so old', 'We could talk tomorrow, or you can phone me tonight if that suits you.',
  'I need to cancel', 'move it to friday', 'hi', 'thanks Ellice!', 'Ellice, are you there?', 'Sounds good. What is your address?', 'book waffle for friday']) x;
delete from bad where k = 'quiet' and got = '-';
select pg_temp.check('PL1: in a conversation, everything that belongs to it gets no automatic reply', not exists (select 1 from bad where k = 'quiet'));
insert into bad select 'fact', q, pg_temp.talk(q) from unnest(array['what is your address?', 'Hi! What are your hours?', 'do you take visa?', 'when is my next appointment?', 'do I need to bring anything?']) q;
select pg_temp.check('PL2: a plain question of fact is still answered', (select string_agg(got, ',' order by m) = 'helper_payment,helper_faq_bring,helper_hours,helper_address,helper_next_appt'
  or (select bool_and(got ~ '^helper_(address|hours|payment|next_appt|faq_bring)$') from bad where k = 'fact') from bad where k = 'fact'));
select pg_temp.fresh(); select pg_temp.ellice('Would Tuesday at 9:30 work?');
create temp table seq (n int, got text);
insert into seq values (1, pg_temp.say('hmm let me check')), (2, pg_temp.say('what is your address?')), (3, pg_temp.say('actually')), (4, pg_temp.say('can we do a bit later'));
select pg_temp.check('PL3: double texts, and an answered fact in between, don''t end the conversation', (select string_agg(got, ' ' order by n) = '- helper_address - -' from seq));
select pg_temp.auto('reminder_3day');
select pg_temp.check('PL4: a reminder doesn''t end it either', pg_temp.say('is there anything sooner') = '-');
select pg_temp.later('20 hours');
select pg_temp.check('PL5: their text 20 hours later keeps it going', pg_temp.say('so did you look at friday') = '-');
select pg_temp.later('20 hours');
select pg_temp.check('PL6: and again the next day', pg_temp.say('no rush about the friday thing') = '-');
select pg_temp.later('25 hours');
select pg_temp.check('PL7: after a quiet day the helper is back', pg_temp.say('can I book waffle friday?') like 'helper_%');
select pg_temp.check('PL8: unread texts in a conversation wait for a person', (select count(*) from public.messages where phone = '+19055550871' and direction = 'incoming' and read_at is null) >= 7);

-- Our own automatic texts still get their answers
select pg_temp.fresh(); select pg_temp.ellice('See you soon!'); select pg_temp.auto('reminder_3day');
select pg_temp.check('PL9: C confirms in a conversation', pg_temp.say('C') = 'confirmed');
select pg_temp.fresh(); select pg_temp.ellice('See you soon!'); select pg_temp.auto('reminder_3day');
insert into g values (10, pg_temp.say('X')); insert into g values (10, pg_temp.say('yes'));
select pg_temp.check('PL10: X asks about cancelling, and YES then cancels',
  (select bool_and(got like '%cancel%') from g where k = 10) and (select status from public.appointments where id = '30000000-0000-0000-0000-00000000ab01') like 'cancel%');
update public.appointments set status = 'booked' where id = '30000000-0000-0000-0000-00000000ab01';

-- Losses and emergencies in a conversation: no reply, but staff hear about it
insert into g values (11, pg_temp.talk('She passed away this morning'));
select pg_temp.check('PL11: a loss told to a person pauses automatic texts, with no automatic reply',
  (select got from g where k = 11) = '-' and (select loss_note_id is not null from public.clients where id = '10000000-0000-0000-0000-00000000ab01'));
insert into g values (12, pg_temp.talk('he just had a seizure'));
select pg_temp.check('PL12: an emergency in a conversation: no automatic reply, an urgent note',
  (select got from g where k = 12) = '-' and exists (select 1 from public.staff_notes where urgent and body like '🚨 Nora Talk%seizure%'));

-- Out of the blue
insert into g values (13, pg_temp.cold('The vet says he has cancer and might not be here by spring. I think it will be his last groom and it breaks my heart'));
select pg_temp.check('PL13: a goodbye coming gets the gentle line, not the vet line, and an urgent note',
  (select got from g where k = 13) = 'helper_gentle'
  and (select body like 'I''m so sorry, Nora. I''m an automated helper, so I''ve passed this to Shauntra and Ellice to answer personally. - Pawdrey' from public.messages where phone = '+19055550871' and template = 'helper_gentle')
  and exists (select 1 from public.staff_notes where urgent and body like '💛 Nora Talk%'));
select pg_temp.check('PL14: a worry or an emergency still gets the vet line', pg_temp.cold('he is limping') = 'helper_health' and pg_temp.cold('she had a seizure, she has cancer') = 'helper_health');
select pg_temp.check('PL15: everyday "last" and "here" are not goodbyes', (select bool_and(not private.text_gentle(private.text_normalize(x))) from unnest(array[
  'when was her last visit?', 'his last groom was great', 'we will be here at 3', 'I might not be there on time', 'can I change her last appointment', 'we will not be able to come']) x));

-- HUMAN and HELPER
insert into g values (16, pg_temp.cold('HUMAN'));
select pg_temp.check('PL16: HUMAN is confirmed once and noted for staff', (select got from g where k = 16) = 'helper_human_off'
  and exists (select 1 from public.staff_notes where body like '🙋 Nora Talk%'));
select pg_temp.later('5 days');
select pg_temp.check('PL17: and it lasts: no replies, days later', pg_temp.say('what is your address?') = '-' and pg_temp.say('hello') = '-' and pg_temp.say('he is limping') = '-' and pg_temp.say('book waffle friday') = '-');
select pg_temp.auto('reminder_3day');
select pg_temp.check('PL18: reminders still work with the helper off: C confirms, X gets the link', pg_temp.say('C') = 'confirmed' and pg_temp.say('X') = 'change');
select pg_temp.check('PL19: HELPER brings it back', pg_temp.say('helper') = 'helper_helper_back' and pg_temp.say('what is your address?') = 'helper_address');
select pg_temp.check('PL20: other ways to say it, and what isn''t', (select bool_and(private.text_human_only(private.text_normalize(x))) from unnest(array['human please', 'Human only', 'stop auto helper', 'turn off the bot', 'turn pawdrey off', 'no more bot', 'I want a real human']) x)
  and (select bool_and(not private.text_human_only(private.text_normalize(x))) from unnest(array['are you a human?', 'is this a human', 'stop', 'do you use human shampoo', 'no problem']) x));
select pg_temp.fresh(); select pg_temp.say('HUMAN');
insert into g values (21, pg_temp.say('STOP'));
select pg_temp.check('PL21: STOP still stops all texts', (select got from g where k = 21) = '-' and (select text_stopped_at is not null from public.clients where id = '10000000-0000-0000-0000-00000000ab01'));
update public.clients set text_stopped_at = null, text_consent = true where id = '10000000-0000-0000-0000-00000000ab01';
select pg_temp.fresh();
select public.texts_incoming('+19055550872', 'do you have room for a new dog', 'PL-n1'); select public.texts_incoming('+19055550872', 'human', 'PL-n2'); select public.texts_incoming('+19055550872', 'hello?', 'PL-n3');
select pg_temp.check('PL22: a new number can turn it off too', (select string_agg(template, ',' order by id) is not null and count(*) = 2 from public.messages where phone = '+19055550872' and direction = 'outgoing'));
select pg_temp.fresh();
select pg_temp.check('PL23: a second text it can''t answer, right after the first, gets no second "passed on"',
  pg_temp.say('the purple thing from the other place') = 'helper_unknown' and pg_temp.say('you know the one') = '-');

-- Who can reach it
set role anon;
select pg_temp.check('PL24: visitors can''t read or switch it', not has_table_privilege('anon', 'public.helper_off', 'select') and not has_function_privilege('anon', 'public.staff_helper_off(uuid, boolean)', 'execute'));
set role authenticated;
do $$ begin perform public.staff_helper_off('10000000-0000-0000-0000-00000000ab01', true); perform pg_temp.check('PL25: a signed-in non-staff person is refused', false);
exception when insufficient_privilege then perform pg_temp.check('PL25: a signed-in non-staff person is refused', true); end $$;
reset role;
do $$ declare r record; begin for r in select * from bad where k <> 'fact' or got !~ '^helper_' loop raise notice 'DETAIL % [%] -> %', r.k, r.m, r.got; end loop; end $$;
rollback;
