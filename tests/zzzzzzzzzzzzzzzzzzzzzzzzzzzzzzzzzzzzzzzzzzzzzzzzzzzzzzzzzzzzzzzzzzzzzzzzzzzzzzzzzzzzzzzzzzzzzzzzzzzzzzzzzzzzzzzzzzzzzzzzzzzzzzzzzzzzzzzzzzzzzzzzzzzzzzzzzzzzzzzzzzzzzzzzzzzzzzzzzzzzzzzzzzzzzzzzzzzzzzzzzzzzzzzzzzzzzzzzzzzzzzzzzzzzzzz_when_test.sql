-- Tests: backup choices, politeness, and more ways to say a day by text (Jan 1, 2027). Made-up people only.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when coalesce(ok, false) then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
create function pg_temp.w(x text) returns jsonb language sql as $$ select private.text_when(private.text_normalize(x)) $$;
-- The next such weekday after today (0 = Sunday), and next week's Monday
create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'America/Toronto')::date $$;
create function pg_temp.nx(d int) returns date language sql as $$ select pg_temp.today() + ((d - extract(dow from pg_temp.today())::int + 6) % 7) + 1 $$;
create function pg_temp.mon() returns date language sql as $$ select pg_temp.today() - extract(isodow from pg_temp.today())::int + 8 $$;
create function pg_temp.d(variadic x date[]) returns jsonb language sql as $$ select to_jsonb(array_agg(v order by v)) from unnest(x) v $$;

-- A real no still goes to a person
create temp table bad as select x, pg_temp.w(x) w from unnest(array['I can''t do Thursday', 'Thursday won''t work', 'not Thursday', 'Tuesday doesn''t work for me', 'I won''t be able to make Friday', 'we cannot come Monday',
  'Monday is not good', 'I don''t want Friday', 'can''t do Monday or Tuesday', 'Thursday isn''t good', 'I couldn''t do Friday', 'Friday is no good', 'no Mondays', 'cant do friday', 'Friday is bad for us', 'I work Friday',
  'I''m busy Monday', 'we''re away until Friday', 'if not Thursday I can''t come at all', 'Monday works, I can''t do Friday', 'Is there a fee if I can''t make it Friday?', 'Friday if I don''t have to work', 'I''m not sure if Tuesday works']) x;
select pg_temp.check('BC1: a real no is never read as a request' || coalesce((select ': ' || string_agg(x || ' ' || w::text, '; ') from bad where not w ? 'bad'), ''), (select bool_and(w ? 'bad') from bad));

-- Politeness is not a no
create temp table ok as select x, pg_temp.w(x) w from unnest(array['Could you do Tuesday? No worries if not!', 'Tuesday, no problem if not', 'If you don''t mind, Tuesday', 'Tuesday if it''s not too much trouble',
  'Would Tuesday be possible if you''re not too busy?', 'I''m not sure, maybe Tuesday?', 'Can''t wait to see you! Is Tuesday open?', 'Why not Tuesday', 'why don''t we do Tuesday', 'Isn''t there anything Tuesday?',
  'Sorry I couldn''t reply sooner! Is Tuesday open?', 'Not urgent, Tuesday?', 'I don''t want to be a bother, but Tuesday?', 'Tuesdays', 'No, Tuesday please']) x;
select pg_temp.check('BC2: politeness is not a no' || coalesce((select ': ' || string_agg(x || ' ' || w::text, '; ') from ok where w <> jsonb_build_object('days', pg_temp.d(pg_temp.nx(2)))), ''),
  (select bool_and(w = jsonb_build_object('days', pg_temp.d(pg_temp.nx(2)))) from ok));

-- Backup choices
select pg_temp.check('BC3: "either Monday or Friday next week? If not, the following week"',
  pg_temp.w('Do you have any time either Monday or Friday next week? If not, the following week when you are available. Thank you')
    = jsonb_build_object('days', pg_temp.d(pg_temp.mon(), pg_temp.mon() + 4), 'else', jsonb_build_object('from', pg_temp.mon() + 7, 'n', 6)));
create temp table alt as select x, pg_temp.w(x) w from unnest(array['Monday if possible, if not Wednesday', 'Monday, otherwise Wednesday', 'Wednesday if Monday doesn''t work', 'If you can''t do Monday, Wednesday works', 'If Monday is full, then Wednesday',
  'if Monday isn''t available how about Wednesday', 'If there''s nothing Monday, how about Wednesday?', 'Monday. If that doesn''t work, Wednesday']) x;
select pg_temp.check('BC4: first choice, then the backup, however it''s said' || coalesce((select ': ' || string_agg(x || ' ' || w::text, '; ') from alt
    where w <> jsonb_build_object('days', pg_temp.d(pg_temp.nx(1)), 'else', jsonb_build_object('days', pg_temp.d(pg_temp.nx(3))))), ''),
  (select bool_and(w = jsonb_build_object('days', pg_temp.d(pg_temp.nx(1)), 'else', jsonb_build_object('days', pg_temp.d(pg_temp.nx(3))))) from alt));
select pg_temp.check('BC5: a backup with its own hours, or the Thursday after',
  pg_temp.w('Tuesday at 2, if not Wednesday at 10') @> jsonb_build_object('near', '14:00', 'else', jsonb_build_object('near', '10:00', 'days', pg_temp.d(pg_temp.nx(3))))
  and pg_temp.w('Thursday next week, if not the Thursday after') = jsonb_build_object('days', pg_temp.d(pg_temp.mon() + 3), 'else', jsonb_build_object('days', pg_temp.d(pg_temp.mon() + 10))));

-- More ways to say a day
select pg_temp.check('BC6: several days, and days in a row',
  pg_temp.w('Monday to Wednesday next week') -> 'days' = pg_temp.d(pg_temp.mon(), pg_temp.mon() + 1, pg_temp.mon() + 2)
  and pg_temp.w('between Monday and Wednesday') -> 'days' = pg_temp.d(pg_temp.nx(1), pg_temp.nx(2), pg_temp.nx(3))
  and pg_temp.w('tues/thurs am') = jsonb_build_object('days', pg_temp.d(pg_temp.nx(2), pg_temp.nx(4)), 'before', '12:00')
  and pg_temp.w('the day after tomorrow') -> 'days' = pg_temp.d(pg_temp.today() + 2));
select pg_temp.check('BC7: dates named together, and from one to another',
  (select pg_temp.w(m || ' 11 or 13') -> 'days' = pg_temp.w(m || ' 11th or ' || m || ' 13th') -> 'days' and jsonb_array_length(pg_temp.w(m || ' 11, 12 or 13') -> 'days') = 3
      and pg_temp.w(m || ' 11 to 15') @> jsonb_build_object('n', 5, 'from', pg_temp.w(m || ' 11') -> 'days' -> 0)
     from (select trim(to_char(now() + interval '40 days', 'month')) m) z)
  and jsonb_array_length(pg_temp.w('the 9th or the 11th') -> 'days') = 2);
select pg_temp.check('BC8: parts of a week, and the week after',
  pg_temp.w('early next week') = jsonb_build_object('from', pg_temp.mon(), 'n', 3) and pg_temp.w('late next week') = jsonb_build_object('from', pg_temp.mon() + 2, 'n', 4)
  and pg_temp.w('next week or the week after') = jsonb_build_object('from', pg_temp.mon(), 'n', 13) and pg_temp.w('a week from Monday') -> 'days' = pg_temp.d(pg_temp.nx(1) + 7)
  and pg_temp.w('Monday or the following Monday') -> 'days' = pg_temp.d(pg_temp.nx(1), pg_temp.nx(1) + 7));
select pg_temp.check('BC9: "by Friday" is any day up to Friday', pg_temp.w('by Friday') = jsonb_build_object('from', pg_temp.today(), 'n', pg_temp.nx(5) - pg_temp.today() + 1));
select pg_temp.check('BC10: a day ruled out of a wider ask',
  pg_temp.w('any day next week except Friday') = jsonb_build_object('from', pg_temp.mon(), 'n', 6, 'skip', '[5]'::jsonb) and pg_temp.w('any day but Tuesday') -> 'skip' = '[2]'
  and pg_temp.w('any day works but Tuesday') ? 'bad'
  and not private.text_fits(pg_temp.nx(5) || 'T09:30', '{"skip": [5]}') and private.text_fits(pg_temp.nx(4) || 'T09:30', '{"skip": [5]}'));
select pg_temp.check('BC11: hours said the other way round, and hours for one day only',
  pg_temp.w('Friday but not before 10') ->> 'after' = '10:00' and pg_temp.w('Friday no later than 3') ->> 'before' = '15:00' and not pg_temp.w('Friday no later than 3') ? 'after'
  and pg_temp.w('Monday morning or Tuesday after 2') -> 'each' = jsonb_build_object(pg_temp.nx(1)::text, '{"before": "12:00"}'::jsonb, pg_temp.nx(2)::text, '{"after": "14:00"}'::jsonb)
  and not private.text_fits(pg_temp.nx(1) || 'T14:30', pg_temp.w('Monday morning or Tuesday after 2')) and private.text_fits(pg_temp.nx(2) || 'T14:30', pg_temp.w('Monday morning or Tuesday after 2')));
select pg_temp.check('BC12: picking: "either works" is the first one; two times or a backup is not a pick',
  private.text_pick('either works', '["2030-01-07T09:30", "2030-01-08T13:00"]') = 1 and private.text_pick('any of those work for us', '["2030-01-07T09:30", "2030-01-08T13:00"]') = 1
  and private.text_pick('2 or 3', '["2030-01-07T14:00", "2030-01-07T15:00"]') is null and private.text_pick('monday, otherwise tuesday', '["2030-01-07T09:30", "2030-01-08T13:00"]') is null);

-- From start to finish, for someone all set up and someone who isn't
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fe01', 'Hana', '905-555-0778', 'hq2@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'HANAQQQQ24', true),
  ('10000000-0000-0000-0000-00000000fe02', 'Nora', '905-555-0779', 'nq2@x.ca', null, null, 'NORAQQQQ24', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000fe01', '10000000-0000-0000-0000-00000000fe01', 'Mochi', 'dog', 'Shih Tzu', 14, '3 years'),
  ('20000000-0000-0000-0000-00000000fe02', '10000000-0000-0000-0000-00000000fe02', 'Waffle', 'dog', 'Shih Tzu', 14, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-00000000fe01', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000fe01', private.current_policy_version(), private.required_policies(), 'Hana', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000fe01', '10000000-0000-0000-0000-00000000fe01', now() - interval '20 days', now() - interval '20 days' + interval '90 minutes', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select '30000000-0000-0000-0000-00000000fe01', '20000000-0000-0000-0000-00000000fe01', s.id, s.name, 109.99 from public.services s where s.name = 'Haircut Coat, up to 20 lb';
create function pg_temp.say(ph text, msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = ph);
begin
  perform public.texts_incoming(ph, msg, 'BC-' || gen_random_uuid());
  select string_agg(template || ': ' || body, ' ## ') into b from public.messages where phone = ph and direction = 'outgoing' and status <> 'cancelled' and id <> all (before);
  update public.messages set created_at = created_at - interval '1 minute' where phone = ph;
  return coalesce(b, '-');
end $$;
-- Six hours after our own "Which days and times work best for you?"
create function pg_temp.cold(ph text, msg text) returns text language plpgsql as $$ begin
  delete from public.messages where phone = ph; delete from public.text_sessions where phone = ph;
  insert into public.messages (client_id, direction, phone, body, template, status, created_at)
  select id, 'outgoing', ph, 'Which days and times work best for you? Reply here and we''ll book it for you.', 'heads_up', 'delivered', now() - interval '6 hours' from public.clients where private.e164(phone) = ph;
  return pg_temp.say(ph, msg); end $$;
create temp table r (k text primary key, t text);
insert into r select 'r' || n, pg_temp.cold('+19055550778', x) from unnest(array[
  'Happy New Year! Do you have any time either Monday or Friday next week? If not, the following week when you are available. Thank you', 'Tuesdays or Thursdays work best for us', 'any day next week except Friday', 'Mornings',
  'I can''t do Thursday', 'Friday is bad for us', 'We found another groomer on Monday', 'We had a good time Thursday', 'she is limping, can you see her monday, if not tuesday']) with ordinality z(x, n);
select pg_temp.check('BC13: someone all set up is offered times (never told "I''m not sure")' || coalesce((select ': ' || string_agg(left(t, 90), '; ') from r where k in ('r1', 'r2', 'r3') and t !~ '^helper_times'), ''),
  (select bool_and(t ~ '^helper_times') from r where k in ('r1', 'r2', 'r3')) and (select t like 'helper_ask_day: %' from r where k = 'r4'));
select pg_temp.check('BC14: a no, news, or a health worry is never answered with times',
  (select bool_and(t !~ 'helper_(times|needs|ask)') from r where k in ('r5', 'r6', 'r7', 'r8')) and (select t like 'helper_health: %' from r where k = 'r9'));
insert into r select 'n' || n, pg_temp.cold('+19055550779', x) from unnest(array['Do you have any time either Monday or Friday next week? If not, the following week when you are available', 'Tuesday or Thursday works', 'I can''t do Thursday']) with ordinality z(x, n);
select pg_temp.check('BC15: someone not set up yet: passed to a person, with the link to finish and book',
  (select bool_and(t like 'helper_needs_details: Hi Nora! I''ve passed this to Shauntra and Ellice%book Waffle yourself%?c=NORAQQQQ24%') from r where k in ('n1', 'n2')) and (select t like 'helper_unknown: %' from r where k = 'n3'));

-- Which days get offered: the first choice when it's open, the backup only when it isn't
create temp table opn as select distinct left(v, 10)::date d from public.clients c, generate_series(0, 5) wk,
  unnest(private.text_times(c, array['20000000-0000-0000-0000-00000000fe01'::uuid], array[private.text_kind_service('20000000-0000-0000-0000-00000000fe01', null)], pg_temp.today() + 1 + 7 * wk, 7, '{}')) v
  where c.id = '10000000-0000-0000-0000-00000000fe01';
create temp table pick as select (select min(d) from opn) as yes1, (select min(d) from opn where d > (select min(d) from opn)) as yes2,
  (select min(g)::date from generate_series(pg_temp.today() + 1, pg_temp.today() + 30, interval '1 day') g where g::date not in (select d from opn)) as no1;
create function pg_temp.say_d(x date) returns text language sql as $$ select trim(to_char(x, 'FMmonth FMDD')) $$;
create function pg_temp.offered() returns text language sql as $$
  select string_agg(distinct left(v, 10), ',') from public.text_sessions z, jsonb_array_elements_text(z.data -> 'times') v where z.phone = '+19055550778' $$;
insert into r select 'open', pg_temp.cold('+19055550778', pg_temp.say_d(yes1) || ' if possible, if not ' || pg_temp.say_d(yes2)) from pick;
insert into r select 'openat', pg_temp.offered();
insert into r select 'full', pg_temp.cold('+19055550778', pg_temp.say_d(no1) || ' if possible, if not ' || pg_temp.say_d(yes2)) from pick;
insert into r select 'fullat', pg_temp.offered();
select pg_temp.check('BC16: the first choice when it''s open; the backup, and only the backup, when it isn''t', (select yes1 < yes2 from pick)
  and (select t ~ '^helper_times: ' from r where k = 'open') and (select t from r where k = 'openat') = (select yes1::text from pick)
  and (select t like 'helper_times_other: %Sorry, nothing is open on%' from r where k = 'full') and (select t from r where k = 'fullat') = (select yes2::text from pick));
select pg_temp.check('BC17: nothing is booked until they pick', not exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-00000000fe01' and starts_at > now()));
insert into r values ('either', pg_temp.say('+19055550778', 'either works for me'));
select pg_temp.check('BC18: "either works" books the first time offered', (select t like 'helper_booked: %' from r where k = 'either')
  and (select private.local_date(starts_at) from public.appointments where client_id = '10000000-0000-0000-0000-00000000fe01' and starts_at > now()) = (select yes2 from pick));
-- Moving, with a backup
insert into r select 'move', pg_temp.say('+19055550778', 'Can we move it to ' || pg_temp.say_d(no1) || ' if possible, if not ' || pg_temp.say_d(yes1) || '? No worries if not') from pick;
insert into r select 'moveat', pg_temp.offered();
select pg_temp.check('BC19: moving takes a backup too, and moves nothing until they pick', (select t like 'helper_move_%' from r where k = 'move') and (select t from r where k = 'moveat') = (select yes1::text from pick)
  and (select private.local_date(starts_at) from public.appointments where client_id = '10000000-0000-0000-0000-00000000fe01' and starts_at > now()) = (select yes2 from pick));
rollback;
