-- Tests: Pawdrey made easy (Dec 29): the 1-2-3 hello, pets and services by number, common questions, and the "didn't get this" list.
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
insert into r values (1, pg_temp.say('hello')), (2, pg_temp.say('1')), (3, pg_temp.say('1')), (4, pg_temp.say('no thanks'));
select pg_temp.check('the hello offers 1, 2, 3 and still says it is automated and may make mistakes',
  (select t ~ '^(busy|after_hours)\|' and t like '%automated helper%Reply 1 to book, 2 to move or cancel, 3 for prices%HUMAN%may make mistakes%' from r where n = 1));
select pg_temp.check('1 asks which pet, numbered', (select t like 'helper_which_pet|%1) Mochi, 2) Sir Biscuit, 3) both. Reply 1, 2 or 3.%' from r where n = 2));
select pg_temp.check('then which service, numbered, ending with something else',
  (select t like 'helper_which_service|%for Mochi? 1) the usual (full service visit), %nail trim%) something else. Reply 1 to %' from r where n = 3));
select pg_temp.check('"no thanks" ends it quietly', (select t = '' from r where n = 4) and not exists (select 1 from public.text_sessions where phone = '+19055550777'));
insert into r values (5, pg_temp.say('menu')), (6, pg_temp.say('3')), (7, pg_temp.say('2')), (8, pg_temp.say('nails'));
select pg_temp.check('3 gives the menu estimate for the pet and service picked',
  (select t like 'helper_menu|%' from r where n = 5) and (select t like 'helper_which_pet|%' from r where n = 6)
  and (select t like 'helper_which_service|%Sir Biscuit%' from r where n = 7) and (select t like 'helper_price_plain|%Sir Biscuit''s nail trim estimate is $44%+ HST%' from r where n = 8));
insert into r values (9, pg_temp.say('menu')), (10, pg_temp.say('2'));
select pg_temp.check('2 with nothing booked says so', (select t like 'helper_no_appt|%' from r where n = 10));
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000fc02', '10000000-0000-0000-0000-00000000fc01', now() + interval '20 days', now() + interval '20 days 90 minutes', 'booked');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-00000000fc02', '20000000-0000-0000-0000-00000000fc02', id, name, 109.99 from public.services where name = 'Haircut Coat, up to 20 lb';
insert into r values (11, pg_temp.say('menu')), (12, pg_temp.say('2')), (13, pg_temp.say('2'));
select pg_temp.check('2 asks move or cancel, and cancelling still needs a YES',
  (select t like 'helper_menu_change|%' from r where n = 12) and (select t like 'helper_cancel_free|%Reply YES%' from r where n = 13)
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-00000000fc02'));
insert into r values (14, pg_temp.say('no'));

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

insert into r values (15, pg_temp.say('what do you think of my cousin''s parrot')), (16, pg_temp.say('thanks!'));
select pg_temp.check('a text it could not answer goes on the staff list; a thank-you does not',
  (select array_agg(m.body) = array['what do you think of my cousin''s parrot'] from public.helper_missed h join public.messages m on m.id = h.message_id where m.phone = '+19055550777'));
select pg_temp.check('clients and visitors cannot see the list', not has_table_privilege('anon', 'public.helper_missed', 'select') and not has_table_privilege('authenticated', 'public.helper_missed', 'select')
  and not has_function_privilege('anon', 'public.staff_helper_missed()', 'execute') and not has_function_privilege('anon', 'public.staff_helper_missed_done(uuid, text)', 'execute')
  and (select count(*) = 0 from public.staff_helper_missed()));
insert into r values (17, pg_temp.say('STOP')), (18, pg_temp.say('menu')), (19, pg_temp.say('1')), (20, pg_temp.say('do you brush teeth'));
select pg_temp.check('silent after STOP', (select bool_and(t = '') from r where n between 17 and 20));
rollback;
