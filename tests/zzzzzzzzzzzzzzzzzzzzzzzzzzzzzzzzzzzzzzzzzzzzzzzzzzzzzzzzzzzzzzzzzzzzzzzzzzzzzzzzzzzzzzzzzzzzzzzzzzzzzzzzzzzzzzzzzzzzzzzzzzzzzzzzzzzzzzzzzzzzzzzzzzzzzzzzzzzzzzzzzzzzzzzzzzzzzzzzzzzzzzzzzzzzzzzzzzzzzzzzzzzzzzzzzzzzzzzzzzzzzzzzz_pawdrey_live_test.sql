-- Tests: Pawdrey with the first real clients (Jan 1, 2027): days are passed on, sign-in help, "who is this", STOP in a sentence,
-- and no reply when there's nothing to answer.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, email, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fe01', 'Nora', '905-555-0889', 'nl@x.ca', 'NORANORA24', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs) values
  ('20000000-0000-0000-0000-00000000fe01', '10000000-0000-0000-0000-00000000fe01', 'Pretzel', 'dog', 'Shih Tzu', 14);
create function pg_temp.say(msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+19055550889');
begin
  perform public.texts_incoming('+19055550889', msg, 'PL-' || gen_random_uuid());
  update public.messages set created_at = created_at - interval '2 minutes' where phone = '+19055550889';
  select string_agg(template || '|' || body, ' ## ') into b from public.messages
   where phone = '+19055550889' and direction = 'outgoing' and status <> 'cancelled' and id <> all (before);
  return coalesce(b, '');
end $$;
create function pg_temp.fresh(msg text) returns text language plpgsql as $$ begin
  delete from public.messages where phone = '+19055550889'; delete from public.text_sessions where phone = '+19055550889'; return pg_temp.say(msg); end $$;
create function pg_temp.missed(msg text) returns boolean language sql as $$
  select exists (select 1 from public.helper_missed h join public.messages m on m.id = h.message_id where m.body = msg) $$;

select pg_temp.check('PL1: a day from a client who isn''t set up yet is passed on, with the link',
  pg_temp.fresh('Tuesday at 2 works') like 'helper_needs_details|%passed this to Shauntra and Ellice%app.crzy4k9s.ca%');
select pg_temp.check('PL2: sign-in trouble gets sign-in help', (select bool_and(pg_temp.fresh(x) like 'helper_faq_signin|%')
  from unnest(array['how do I sign in?', 'the code never came', 'which email do you have?', 'the link is not working']) x));
select pg_temp.check('PL3: "who is this?" says it''s an automated helper', (select bool_and(pg_temp.fresh(x) like 'helper_faq_who|%not a person%')
  from unnest(array['Who is this?', 'is this a real person?', 'is this a scam']) x));
select pg_temp.check('PL4: nothing to answer, no reply', (select bool_and(pg_temp.fresh(x) = '')
  from unnest(array['Thank you!', 'Happy New Year to you both', 'ok', 'Got it, will do', '👍', '❤️❤️', 'Thanks, you too!', 'See you Saturday!',
                    'ok I will do that tonight', 'All signed in, thank you', 'Hi! Happy New Year']) x));
select pg_temp.check('PL5: a comment Pawdrey doesn''t understand is passed on, and staff see it',
  pg_temp.fresh('the cut was a bit short') like '%passed it to Shauntra and Ellice%' and pg_temp.missed('the cut was a bit short'));
select pg_temp.check('PL6: thanks plus a question is still answered', pg_temp.fresh('Thanks! How do I log in?') like 'helper_faq_signin|%'
  and pg_temp.fresh('Happy new year, can you book us Tuesday') like 'helper_needs_details|%' and pg_temp.fresh('ok Tuesday') like 'helper_needs_details|%');
select pg_temp.check('PL7: a health worry always gets a reply', pg_temp.fresh('thanks, she is limping') like 'helper_health|%' and pg_temp.fresh('she is not feeling well') <> '');
select pg_temp.check('PL8: a family emergency is not a vet emergency', pg_temp.fresh('family emergency, need to move our visit') not like 'helper_health|%'
  and pg_temp.fresh('emergency, he is bleeding') like 'helper_health|%');
select pg_temp.check('PL9: what counts as STOP in a sentence', (select bool_and(private.text_optout(x))
    from unnest(array['Please stop', 'unsubscribe please', 'stop texting me', 'take me off this list', 'remove me from your texts', 'stop sending me messages']) x)
  and not (select bool_or(private.text_optout(x)) from unnest(array['can I stop by tomorrow?', 'please stop at the door', 'take me off the schedule on Jan 20', 'he won''t stop scratching', 'don''t stop']) x));
-- The link for a client who isn't set up yet
select pg_temp.check('PL11: an answer carries their own link, once a day', pg_temp.fresh('where are you located?') like 'helper_address|%finish setting up here: %?c=NORANORA24%'
  and pg_temp.say('what are your hours?') not like '%finish setting up%');
select pg_temp.check('PL12: no link with a health worry, or while Shauntra or Ellice are talking with them', pg_temp.fresh('he is bleeding') not like '%finish setting up%'
  and (select count(*) = 1 from (select public.texts_outgoing('+19055550889', 'Hi, Ellice here', 'PL-staff')) x) and pg_temp.say('where are you located?') not like '%finish setting up%');
select pg_temp.check('PL13: "do you take rabbits" isn''t about paying; "do you take debit" is',
  pg_temp.fresh('do you take rabbits?') not like 'helper_payment|%' and pg_temp.fresh('do you take debit?') like 'helper_payment|%');
create temp table stopped as select pg_temp.fresh('stop texting me please') || pg_temp.say('hello') v;
select pg_temp.check('PL10: after "stop texting me" nothing more is sent', (select v = '' from stopped)
  and (select text_stopped_at is not null from public.clients where id = '10000000-0000-0000-0000-00000000fe01'));

-- Everyone who texts in gets an answer, even in test mode; nothing we start goes out
update public.app_settings set value = value || '{"enabled": true, "test_only": true, "test_numbers": [], "reply_all": true}' where key = 'texting';
create function pg_temp.anyone(p text, msg text) returns text language plpgsql as $$
declare n int; b text; begin
  select count(*) into n from public.messages where phone = p and direction = 'outgoing';
  perform public.texts_incoming(p, msg, 'PL-' || gen_random_uuid());
  update public.messages set created_at = created_at - interval '2 minutes' where phone = p;
  select string_agg(template, ',' order by created_at) into b from (select * from public.messages where phone = p and direction = 'outgoing' order by created_at offset n) x;
  return coalesce(b, '');
end $$;
select pg_temp.check('PL14: someone new gets the hello with the site, then "passed along", not silence',
  pg_temp.anyone('+14165550101', 'can i book tuesday') = 'new_number' and pg_temp.anyone('+14165550101', 'for my two rabbits') = 'passed');
select pg_temp.check('PL15: no reply to sign-in codes, automated texts, links, thanks or STOP from unknown numbers',
  pg_temp.anyone('+14165550102', 'Your verification code is 123456') = '' and pg_temp.anyone('+14165550103', 'Sale! Reply STOP to opt out') = ''
  and pg_temp.anyone('+14165550104', 'Claim it at https://x.example') = '' and pg_temp.anyone('+14165550105', 'thanks') = ''
  and pg_temp.anyone('+14165550106', 'STOP') = '' and pg_temp.anyone('+14165550106', 'how much is a groom?') = '');
insert into public.clients (id, first_name, phone, link_code, text_consent) values ('10000000-0000-0000-0000-00000000fe02', 'Theo', '905-555-0890', 'THEOTHEO24', true);
select private.queue_text('due_visit', null, '10000000-0000-0000-0000-00000000fe02');
insert into public.messages (direction, phone, body, template, status, send_after) values ('outgoing', '+19055550890', 'x', 'reminder_3day', 'queued', now() - interval '1 minute');
select count(*) from public.texts_take_due(50);
select pg_temp.check('PL16: test mode still stops every text we would start',
  not exists (select 1 from public.messages where phone = '+19055550890' and direction = 'outgoing' and status <> 'skipped'));
insert into public.clients (id, first_name, phone, link_code, text_consent, status) values ('10000000-0000-0000-0000-00000000fe03', 'Una', '905-555-0891', 'UNAAUNAA24', true, 'archived');
create temp table past as select pg_temp.anyone('+19055550891', 'can i book tuesday') v;
select pg_temp.check('PL18: a past client who texts in gets their own link to come back', (select v = 'helper_needs_details' from past)
  and exists (select 1 from public.messages where phone = '+19055550891' and direction = 'outgoing' and status = 'queued' and body like '%?c=UNAAUNAA24%'));
-- Missed calls
select public.calls_incoming('PL-c1', '+19055550890', 'missed', now()), public.calls_incoming('PL-c1', '+19055550890', 'voicemail', now()), public.calls_incoming('PL-c2', '+14165550107', 'missed', now());
select public.texts_outgoing('+14165550107', 'Hi, it''s Crzy4k9s & Cats 2! Sorry we missed your call', 'PL-qa');
select pg_temp.check('PL17: a missed call gets one text, 2 minutes later, and none when Quo already texted',
  (select count(*) = 1 and min(send_after) > now() + interval '90 seconds' and min(body) like '%THEOTHEO24%' from public.messages where phone = '+19055550890' and template = 'missed_call' and status = 'queued')
  and (select bool_and(status = 'cancelled') from public.messages where phone = '+14165550107' and template = 'missed_call'));
rollback;
