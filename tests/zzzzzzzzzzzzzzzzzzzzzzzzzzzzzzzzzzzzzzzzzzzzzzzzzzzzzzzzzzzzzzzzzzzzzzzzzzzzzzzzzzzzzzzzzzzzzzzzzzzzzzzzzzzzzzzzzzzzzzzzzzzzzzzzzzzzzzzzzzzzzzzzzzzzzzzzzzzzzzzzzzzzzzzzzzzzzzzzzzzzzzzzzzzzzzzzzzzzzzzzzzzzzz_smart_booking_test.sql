-- Tests: the text helper books what was asked for (service, pets, time of day), and never guesses.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.say(p_body text) returns text language plpgsql as $$
declare t0 text;
begin
  perform public.texts_incoming('+19055550777', p_body, 'SB-' || gen_random_uuid());
  select string_agg(template || '|' || body, ' ## ' order by id) into t0 from public.messages
   where phone = '+19055550777' and direction = 'outgoing' and status = 'queued' and not exists (select 1 from pg_temp.seen s where s.id = messages.id);
  insert into pg_temp.seen select id from public.messages on conflict do nothing;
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

select pg_temp.check('the service they name is understood',
  private.text_kind('need nails') = 'nails' and private.text_kind('a full groom please') = 'groom' and private.text_kind('just a bath') = 'bath'
  and private.text_kind('everything but the bath') = 'ebb' and private.text_kind('nails and ears') = 'nails_plus' and private.text_kind('she is matted') = 'other'
  and private.text_kind('thursday?') is null);
select pg_temp.check('times of day are understood',
  private.text_when('thursday after 2') ->> 'after' = '14:00' and private.text_when('friday morning') ->> 'before' = '12:00'
  and private.text_when('between 1 and 3 on monday') @> '{"after": "13:00", "before": "15:00"}' and private.text_when('monday at 2:15') ->> 'near' = '14:15');
select pg_temp.check('a weekday named on that same weekday means next week, unless they say today',
  private.text_when(trim(to_char(now() at time zone 'America/Toronto', 'day'))) -> 'days' ->> 0 = ((now() at time zone 'America/Toronto')::date + 7)::text
  and private.text_when('today') -> 'days' ->> 0 = ((now() at time zone 'America/Toronto')::date)::text);
select pg_temp.check('"in 6 weeks" aims for that week; "next week" is next Monday on; "not Thursday" goes to a person',
  private.text_when('same as last time in 6 weeks') ->> 'target' = ((now() at time zone 'America/Toronto')::date + 42)::text
  and extract(isodow from (private.text_when('next week') ->> 'from')::date) = 1 and private.text_when('not thursday') ? 'bad');
select pg_temp.check('part of a name, both, and nobody',
  private.text_pets('10000000-0000-0000-0000-00000000fc01', 'nails for biscuit') = array['20000000-0000-0000-0000-00000000fc01']::uuid[]
  and cardinality(private.text_pets('10000000-0000-0000-0000-00000000fc01', 'nails for both dogs')) = 2
  and cardinality(private.text_pets('10000000-0000-0000-0000-00000000fc01', 'the dogs need nails')) = 2
  and cardinality(private.text_pets('10000000-0000-0000-0000-00000000fc01', 'need nails')) = 0);
select pg_temp.check('picking an offered time: a number is an hour, words, the clock time; a "but" or a question is never a pick',
  private.text_pick('1 please', '["2030-01-07T10:15","2030-01-08T13:30"]') = 2 and private.text_pick('2', '["2030-01-07T10:15","2030-01-08T13:30"]') is null and private.text_pick('tuesday', '["2030-01-07T10:15","2030-01-08T13:30"]') = 2 and private.text_pick('the first one works', '["2030-01-07T10:15","2030-01-08T13:30"]') = 1
  and private.text_pick('1:30 works', '["2030-01-07T10:15","2030-01-08T13:30"]') = 2 and private.text_pick('3', '["2030-01-07T10:15","2030-01-08T13:30"]') is null
  and private.text_pick('the first one but later', '["2030-01-07T10:15","2030-01-08T13:30"]') is null and private.text_pick('is the first one with Ellice?', '["2030-01-07T10:15","2030-01-08T13:30"]') is null);

create temp table r (n int, t text);
insert into r values (1, pg_temp.say('how much for nails for Mochi?'));
select pg_temp.check('the price of nails is the nail price, not the full service price',
  (select t like 'helper_price_plain|%nail trim estimate is ' || private.money_text((select base_price from public.services where name = 'Nail Trim, single')) || ' + HST%' from r where n = 1));
insert into r values (2, pg_temp.say('next opening for biscuit for nails'));
select pg_temp.check('"next opening for biscuit for nails" offers nail trim times for Sir Biscuit only',
  (select t ~ '^helper_times' and t like '%Sir Biscuit''s nail trim%' from r where n = 2)
  and (select data -> 'pets' = '["20000000-0000-0000-0000-00000000fc01"]' from public.text_sessions where phone = '+19055550777' and kind = 'offer'));
select pg_temp.check('nothing is booked until they pick', not exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-00000000fc01' and starts_at > now()));
create temp table offered as select (data -> 'times' ->> 0)::timestamp as at from public.text_sessions where phone = '+19055550777';
insert into r values (3, pg_temp.say('the first one'));
select pg_temp.check('"the first one" books that time, that pet, a nail trim, at the estimate shown',
  (select t like 'helper_booked|You''re booked! Sir Biscuit''s nail trim is %' from r where n = 3)
  and (select count(*) = 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id join public.services s on s.id = i.service_id
        where a.client_id = '10000000-0000-0000-0000-00000000fc01' and a.status = 'booked' and a.starts_at > now()
          and a.starts_at = (select at at time zone 'America/Toronto' from offered) and i.pet_id = '20000000-0000-0000-0000-00000000fc01'
          and s.name = 'Nail Trim, single' and (select t from r where n = 2) like '%The estimate is ' || private.money_text(i.quoted_price) || ' + HST.%'));
select pg_temp.check('one reply, not two: the automatic booking text is replaced',
  not exists (select 1 from public.messages where phone = '+19055550777' and template in ('approved', 'request_received') and status = 'queued'));
insert into r values (4, pg_temp.say('Can I move Mochi to friday')), (5, pg_temp.say('Mochi is matted, can you see her friday')), (6, pg_temp.say('book mochi nails and biscuit full groom thursday')),
  (7, pg_temp.say('mochi groom in 90 days')), (8, pg_temp.say('I can''t do thursday'));
select pg_temp.check('moving gets the move link; matting, two different services and far-ahead dates go to a person; none are booked',
  (select t like 'change|%' from r where n = 4) and (select count(*) = 3 from r where n in (5, 6, 7) and t like 'helper_handoff|%')
  and (select t not like '%helper_times%' from r where n = 8)
  and (select count(*) = 1 from public.appointments where client_id = '10000000-0000-0000-0000-00000000fc01' and starts_at > now()));
insert into r values (9, pg_temp.say('need nails'));
insert into r values (10, pg_temp.say('mochi'));
insert into r values (11, pg_temp.say('next'));
select pg_temp.check('service, then pet, then day, one answer at a time, is remembered',
  (select t like 'helper_which_pet|%' from r where n = 9) and (select t like 'helper_ask_day|%Mochi''s nail trim%' from r where n = 10)
  and (select t ~ '^helper_times' and t not like '%Mochi''s nail trim%' and t like '%- Pawdrey' from r where n = 11));
insert into r values (12, pg_temp.say('mochi was so happy after her groom thursday thank you'));
select pg_temp.check('kind words are not read as a booking', (select t not like '%helper_times%' from r where n = 12));
select pg_temp.check('the first reply is signed as automated, says it can make mistakes, and offers a person; later ones just say who it is',
  (select t like '% - Pawdrey. I''m an automated helper and can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.%' from r where n = 1) and (select t like '% - Pawdrey' from r where n = 11));
update public.app_settings set value = value || '{"name": "Testname"}' where key = 'helper_templates';
select pg_temp.check('the name is one setting', private.helper_text('footer') like ' - Testname. I''m an automated helper%' and private.helper_text('footer_note') = ' - Testname, automated helper.');
insert into r values (13, pg_temp.say('STOP')), (14, pg_temp.say('mochi nails friday'));
select pg_temp.check('silent after STOP', (select bool_and(t = '') from r where n in (13, 14)));
rollback;
