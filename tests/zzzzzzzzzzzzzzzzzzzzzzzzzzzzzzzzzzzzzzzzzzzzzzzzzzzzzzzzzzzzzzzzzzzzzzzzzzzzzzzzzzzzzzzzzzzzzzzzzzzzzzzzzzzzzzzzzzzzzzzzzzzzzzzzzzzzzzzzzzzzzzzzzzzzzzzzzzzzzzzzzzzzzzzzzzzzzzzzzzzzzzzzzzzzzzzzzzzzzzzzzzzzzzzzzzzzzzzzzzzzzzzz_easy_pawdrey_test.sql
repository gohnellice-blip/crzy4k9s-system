-- Tests: Pawdrey made easy (Dec 29, plain words Dec 30): no numbers, nothing said twice, C and X, a pet who died, common questions, and the "didn't get this" list.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.say(p_body text) returns text language plpgsql as $$
declare t0 text;
begin
  perform public.texts_incoming('+19055550777', p_body, 'EP-' || gen_random_uuid());
  select string_agg(template || '|' || body, ' ## ' order by id) into t0 from public.messages
   where phone = '+19055550777' and direction = 'outgoing' and status = 'queued' and not exists (select 1 from pg_temp.seen s where s.id = messages.id);
  insert into pg_temp.seen select id from public.messages on conflict do nothing;
  update public.messages set created_at = created_at - interval '1 minute' where phone = '+19055550777';
  return coalesce(t0, '');
end $$;
reset role;
begin;
create temp table seen (id uuid primary key);
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
delete from public.messages where phone = '+19055550777';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fc01', 'Hana', '905-555-0777', 'hq@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'HANAQQQQ23', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000fc01', '10000000-0000-0000-0000-00000000fc01', 'Sir Biscuit', 'dog', 'Shih Tzu', 14, '3 years'),
  ('20000000-0000-0000-0000-00000000fc02', '10000000-0000-0000-0000-00000000fc01', 'Mochi', 'dog', 'Shih Tzu', 14, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-00000000fc01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000fc01', private.current_policy_version(), private.required_policies(), 'Hana', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000fc01', '10000000-0000-0000-0000-00000000fc01', now() - interval '20 days', now() - interval '20 days' + interval '90 minutes', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select '30000000-0000-0000-0000-00000000fc01', p.id, s.id, s.name, 109.99 from public.pets p, public.services s
 where p.client_id = '10000000-0000-0000-0000-00000000fc01' and s.name = 'Haircut Coat, up to 20 lb';

create temp table r (n int, t text);
insert into r values (1, pg_temp.say('hello')), (2, pg_temp.say('hi')), (3, pg_temp.say('can I book a groom')), (4, pg_temp.say('2'));
select pg_temp.check('the hello asks for their own words, with their pet''s name, and still says it is automated and may make mistakes',
  (select t ~ '^(busy|after_hours)\|Hi Hana! I''m Pawdrey, the automated helper' and t like '%"book Mochi next week"%may make mistakes%' and t !~ 'Reply 1|🐾' from r where n = 1));
select pg_temp.check('a second hi is short: no name, no introduction', (select t = 'helper_menu|What can I help with? - Pawdrey' from r where n = 2));
select pg_temp.check('which pet, in words', (select t = 'helper_which_pet|Sure! Is this for Mochi, Sir Biscuit or both? - Pawdrey' from r where n = 3));
select pg_temp.check('a number is not a pet: it asks again', (select t like 'helper_which_pet|%' from r where n = 4));
insert into r values (5, pg_temp.say('mochi')), (6, pg_temp.say('next opening')), (7, pg_temp.say('no thanks'));
select pg_temp.check('then which day', (select t like 'helper_ask_day|%Mochi''s full service visit?%- Pawdrey' and t not like '%something different%' from r where n = 5));
select pg_temp.check('same service at the same price: times only, no estimate, pet and service not repeated',
  (select t like 'helper_times_next|%opening%' and t not like '%estimate%' and t not like '%Mochi%' and t !~ '\d\) ' from r where n = 6));
select pg_temp.check('never two "Sure!" in a row', (select t not like '%Sure!%' from r where n = 5));
select pg_temp.check('"no thanks" ends it quietly', (select t = '' from r where n = 7) and not exists (select 1 from public.text_sessions where phone = '+19055550777'));
insert into r values (8, pg_temp.say('nails for mochi, next opening')), (9, pg_temp.say('what about the week after'));
select pg_temp.check('a service that is new to the pet gives the estimate, once',
  (select t like '%The estimate is $%+ HST.%' from r where n = 8) and (select t not like '%estimate%' from r where n = 9));
delete from public.text_sessions where phone = '+19055550777';
update public.appointment_items set final_price = 99.99 where appointment_id = '30000000-0000-0000-0000-00000000fc01';
insert into r values (10, pg_temp.say('book mochi for a groom, next opening'));
select pg_temp.check('a price that changed since last time is said', (select t like '%The estimate is now $109.99 + HST.%' from r where n = 10));
delete from public.text_sessions where phone = '+19055550777';
insert into r values (11, pg_temp.say('how much is a groom for mochi')), (12, pg_temp.say('next opening'));
select pg_temp.check('asked the price: it is given, and not said again with the times',
  (select t like 'helper_price%$109.99%' from r where n = 11) and (select t like 'helper_times%' and t not like '%estimate%' from r where n = 12));
delete from public.text_sessions where phone = '+19055550777';

-- C and X the way clients send them
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000fc02', '10000000-0000-0000-0000-00000000fc01', now() + interval '10 days', now() + interval '10 days 90 minutes', 'booked');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-00000000fc02', '20000000-0000-0000-0000-00000000fc02', id, name, 109.99 from public.services where name = 'Haircut Coat, up to 20 lb';
create or replace function pg_temp.fresh(p_body text) returns text language plpgsql as $$ begin
  delete from public.messages where phone = '+19055550777'; delete from public.text_sessions where phone = '+19055550777'; return pg_temp.say(p_body); end $$;
create temp table cx (body text, t text);
insert into cx select b, pg_temp.fresh(b) from unnest(array['C', 'c thank you!', 'C thanks, see you then', 'Confirmed, see you then.', 'C u soon', 'reply c', 'C what time', 'Confirming Mochi''s visit. Thank you.']) b;
select pg_temp.check('a C with good manners confirms: ' || body, t like 'confirmed|%') from cx;
delete from cx;
insert into cx select b, pg_temp.fresh(b) from unnest(array['C can I come ten minutes early?', 'C the time was changed to 9:15']) b;
select pg_temp.check('a C with a question or note confirms and passes it on: ' || body, t like 'helper_confirmed_note|Thanks, Hana! Mochi''s visit %is confirmed. I''ve passed your %') from cx;
delete from cx;
insert into cx select b, pg_temp.fresh(b) from unnest(array['X', 'x sorry something came up', 'X sorry, I''ll call you', 'oops I meant X', 'X need to cancel, I''ll call to reschedule']) b;
select pg_temp.check('an X names the visit and asks, cancelling nothing: ' || body, t like 'helper_cancel_free|No problem, Hana. Mochi is booked %Should I cancel it? Reply YES or NO.%') from cx;
select pg_temp.check('still booked after all of those', (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-00000000fc02'));
insert into r values (20, pg_temp.fresh('C mochi has to reschedule, sorry')), (21, pg_temp.fresh('X mochi is very sick'));
select pg_temp.check('"C ... reschedule" is not a yes: it offers to move', (select t like 'helper_move_day|%' from r where n = 20));
select pg_temp.check('an X with a health worry goes to a person', (select t like 'helper_health|%' from r where n = 21));

-- An X nobody followed up: staff hear about it once
insert into r values (22, pg_temp.fresh('X'));
update public.text_sessions set updated_at = now() - interval '4 hours' where phone = '+19055550777';
select pg_temp.check('a cancel question left unanswered leaves staff one note', private.pawdrey_followups() = 1);
select pg_temp.check('...only one', private.pawdrey_followups() = 0
  and (select count(*) = 1 from public.staff_notes where body like 'Asked to cancel but didn''t answer Pawdrey: Hana%Mochi%Still booked%'));

-- A pet has died
insert into r values (23, pg_temp.fresh('X Mochi passed away, please cancel everything.')), (24, pg_temp.say('he was such a good boy')), (25, pg_temp.say('C'));
select pg_temp.check('a pet who died: one short line, then quiet', (select t = 'helper_loss|I''m so sorry, Hana. I''ve passed this to Shauntra and Ellice. - Pawdrey, automated helper' from r where n = 23)
  and (select t = '' from r where n = 24) and (select t = '' from r where n = 25));
select pg_temp.check('...both groomers get an urgent note', (select count(*) = 1 from public.staff_notes where urgent and to_id is null and body like '💔 Hana%Mochi passed away%'));
insert into public.messages (client_id, direction, phone, body, template, status) select '10000000-0000-0000-0000-00000000fc01', 'outgoing', '+19055550777', 'x', v, 'queued' from unnest(array['reminder_3day', 'vip_birthday', 'ready']) v;
select pg_temp.check('...reminders and birthday texts wait; texts staff send still go', (select array_agg(template order by template) = array['ready'] from public.messages where phone = '+19055550777' and body = 'x' and status = 'queued'));
update public.staff_notes set done = true where body like '💔 Hana%';
insert into public.messages (client_id, direction, phone, body, template, status) values ('10000000-0000-0000-0000-00000000fc01', 'outgoing', '+19055550777', 'y', 'reminder_3day', 'queued');
select pg_temp.check('...and start again once the note is ticked done', (select status = 'queued' from public.messages where phone = '+19055550777' and body = 'y'));
select pg_temp.check('a phone or car that died is not a loss', not private.text_loss('my phone died, what time is my appointment') and not private.text_loss('my car died so i''ll be late') and private.text_loss('daisy passed away'));

select pg_temp.check('every common question has its answer, and each reads as its own question', (select bool_and(private.text_question(q) = k and private.helper_text(k) is not null) from (values
  ('i found a mat, should i cut it out?', 'faq_mats'), ('she has flaky skin', 'faq_flakes'), ('how often should he be groomed', 'faq_often'),
  ('how often should his nails be done', 'faq_nails_often'), ('do you express anal glands', 'faq_glands'), ('do you brush teeth', 'faq_teeth'),
  ('can you sedate my cat', 'faq_sedate'), ('can you give her the pills', 'faq_meds'), ('can i stay and watch', 'faq_stay'), ('what should i bring', 'faq_bring'),
  ('how long does a groom take', 'faq_long'), ('do you need rabies shots', 'faq_vaccines'), ('when should my puppy start', 'faq_puppy'),
  ('do cats need baths', 'faq_catbath'), ('why does he shed so much', 'faq_shed'), ('she is nervous', 'faq_nervous'), ('we''re here', 'faq_door')) v(q, k)));
select pg_temp.check('a health worry, a bite, a price, a day or a mat removal request is never answered as a common question', (select bool_and(private.text_question(q) is null) from (values
  ('his skin is itchy and flaky'), ('he is scared and bit me'), ('how much for flaky skin'), ('she is nervous, can you see her thursday'), ('can you remove his mats'), ('human, he is nervous')) v(q)));
select pg_temp.check('no answer uses a word we never use', not exists (select 1 from public.app_settings, jsonb_each_text(value) e
  where app_settings.key = 'helper_templates' and e.value ~* '\m(force.free|fear.free|natural|quote|full groom)\M'));

insert into r values (15, pg_temp.fresh('what do you think of my cousin''s parrot')), (16, pg_temp.say('thanks!'));
select pg_temp.check('a text it could not answer goes on the staff list; a thank-you does not',
  (select array_agg(m.body) = array['what do you think of my cousin''s parrot'] from public.helper_missed h join public.messages m on m.id = h.message_id where m.phone = '+19055550777'));
select pg_temp.check('clients and visitors cannot see the list', not has_table_privilege('anon', 'public.helper_missed', 'select') and not has_table_privilege('authenticated', 'public.helper_missed', 'select')
  and not has_function_privilege('anon', 'public.staff_helper_missed()', 'execute') and not has_function_privilege('anon', 'public.staff_helper_missed_done(uuid, text)', 'execute')
  and (select count(*) = 0 from public.staff_helper_missed()));
insert into r values (30, pg_temp.say('STOP')), (31, pg_temp.say('menu')), (32, pg_temp.say('X')), (33, pg_temp.say('do you brush teeth'));
select pg_temp.check('silent after STOP', (select bool_and(t = '') from r where n between 30 and 33));
rollback;
