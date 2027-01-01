-- Tests: "call me" asks when, both groomers get a note, and the "no AI" wording (Jan 1).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, last_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fe01', 'Vera', 'Call', '905-555-0899', 'vq@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'VERAVERA23', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000fe01', '10000000-0000-0000-0000-00000000fe01', 'Bagel', 'dog', 'Shih Tzu', 14, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-00000000fe01', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000fe01', private.current_policy_version(), private.required_policies(), 'Vera', true);
create function pg_temp.say(msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+19055550899');
begin
  perform public.texts_incoming('+19055550899', msg, 'CB-' || gen_random_uuid());
  update public.messages set created_at = created_at - interval '2 minutes' where phone = '+19055550899';
  select string_agg(template || '|' || body, ' ## ') into b from public.messages
   where phone = '+19055550899' and direction = 'outgoing' and status <> 'cancelled' and id <> all (before);
  return coalesce(b, '');
end $$;
create function pg_temp.fresh(msg text) returns text language plpgsql as $$ begin
  delete from public.messages where phone = '+19055550899'; delete from public.text_sessions where phone = '+19055550899';
  delete from public.staff_notes where body like '%Vera Call%'; return pg_temp.say(msg); end $$;

create temp table r (k text primary key, v text);
insert into r values ('ask', pg_temp.fresh('can you call me?'));
select pg_temp.check('"can you call me" asks when to call, and nothing is noted yet',
  (select v like 'helper_callback_when|%When''s the best time to reach you? You can say "after 3 today" or "any morning".%' from r where k = 'ask')
  and not exists (select 1 from public.staff_notes where body like '%Vera Call%'));
insert into r values ('when', pg_temp.say('after 4 tomorrow would be great'));
select pg_temp.check('their answer makes one note both groomers see, with the time and the ask',
  (select v like 'helper_callback_set|Got it! Shauntra and Ellice will call you after 4 tomorrow would be great if they can.%' from r where k = 'when')
  and (select count(*) from public.staff_notes where to_id is null and not done
        and body like '📞 Vera Call (+19055550899) asked for a call, best after 4 tomorrow would be great: "can you call me?"') = 1
  and not exists (select 1 from public.text_sessions where phone = '+19055550899'));
insert into r values ('direct', pg_temp.fresh('please call me back after 3'));
select pg_temp.check('"call me after 3" already says when: one note, one reply, no question',
  (select v like 'helper_callback_got|Got it, Vera! I''ve passed this to Shauntra and Ellice, and they''ll call you when they''re free between pets.%' from r where k = 'direct')
  and (select count(*) from public.staff_notes where body like '📞 Vera Call (+19055550899) asked for a call: "please call me back after 3"') = 1);
insert into r values ('q1', pg_temp.fresh('give me a call please')), ('q2', pg_temp.say('actually how much is a nail trim for bagel?'));
select pg_temp.check('a question instead of a time still saves the note and gets its own answer',
  (select v like 'helper_callback_when|%' from r where k = 'q1')
  and (select v like 'helper_price%Bagel''s nail trim estimate%' from r where k = 'q2')
  and (select count(*) from public.staff_notes where body like '📞 Vera Call%asked for a call: "give me a call please"') = 1
  and not exists (select 1 from public.text_sessions where phone = '+19055550899' and kind = 'callback'));
insert into r values ('quiet', pg_temp.fresh('can you ring me'));
update public.text_sessions set updated_at = now() - interval '4 hours' where phone = '+19055550899';
insert into r values ('f1', private.pawdrey_followups()::text), ('f2', private.pawdrey_followups()::text);
select pg_temp.check('gone quiet: the followup run turns the ask into a note, once',
  (select v like 'helper_callback_when|%' from r where k = 'quiet')
  and (select v = '1' from r where k = 'f1') and (select v = '0' from r where k = 'f2')
  and (select count(*) from public.staff_notes where body like '📞 Vera Call%asked for a call: "can you ring me"') = 1);
insert into r values ('dont', pg_temp.fresh('please don''t call me, text only'));
select pg_temp.check('"don''t call me" is not a call-back ask', (select v not like 'helper_callback%' from r where k = 'dont'));
select pg_temp.check('the endings say no AI: full the first time, short after',
  private.helper_text('footer') = ' - Pawdrey, automated helper (no AI, just my training). If I miss something, ask for Shauntra or Ellice and they''ll reply as soon as they can.'
  and private.helper_text('footer_note') = ' - Pawdrey, automated helper (no AI, just my training).'
  and (select value ->> 'busy' from public.app_settings where key = 'text_templates') like '%We''re in the salon with pets right now.%not AI, just trained, so I may miss something.)'
  and (select value ->> 'after_hours' from public.app_settings where key = 'text_templates') like '%We''re away from the salon right now.%'
  and (select value ->> 'new_number' from public.app_settings where key = 'text_templates') like '%not AI, just trained%');
rollback;
