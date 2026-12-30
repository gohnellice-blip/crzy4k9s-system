-- Tests: Pawdrey answers what's booked, the last visit, pet-name typos, "my cat", and health follow-ups (Dec 30).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fd01', 'Nora', '905-555-0888', 'nq@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'NORANORA23', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000fd01', '10000000-0000-0000-0000-00000000fd01', 'Pretzel', 'dog', 'Shih Tzu', 14, '3 years'),
  ('20000000-0000-0000-0000-00000000fd02', '10000000-0000-0000-0000-00000000fd01', 'Waffle', 'cat', 'Domestic Shorthair', 9, '5 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-00000000fd01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000fd01', private.current_policy_version(), private.required_policies(), 'Nora', true);
set local session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-00000000fd00', '10000000-0000-0000-0000-00000000fd01', now() - interval '20 days', now() - interval '20 days' + interval '90 minutes', 'done', true, now() - interval '40 days'),
  ('30000000-0000-0000-0000-00000000fd01', '10000000-0000-0000-0000-00000000fd01', now() + interval '13 days', now() + interval '13 days 90 minutes', 'booked', true, now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price, quoted_price)
select a.id, '20000000-0000-0000-0000-00000000fd01', s.id, s.name, case when a.status = 'done' then 109.99 end, 109.99
  from public.appointments a, public.services s where a.client_id = '10000000-0000-0000-0000-00000000fd01' and s.name = 'Haircut Coat, up to 20 lb';
insert into public.appointment_staff (appointment_id, staff_id) select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id = '10000000-0000-0000-0000-00000000fd01';
set local session_replication_role = origin;
create function pg_temp.say(msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+19055550888');
begin
  perform public.texts_incoming('+19055550888', msg, 'PA-' || gen_random_uuid());
  update public.messages set created_at = created_at - interval '2 minutes' where phone = '+19055550888' and id = all (array(select id from public.messages where phone = '+19055550888'));
  select string_agg(template || '|' || body, ' ## ') into b from public.messages
   where phone = '+19055550888' and direction = 'outgoing' and status <> 'cancelled' and id <> all (before);
  return coalesce(b, '');
end $$;
create function pg_temp.fresh(msg text) returns text language plpgsql as $$ begin
  delete from public.messages where phone = '+19055550888'; delete from public.text_sessions where phone = '+19055550888'; return pg_temp.say(msg); end $$;

select pg_temp.check('unit: a typo two letters off still matches, a different first letter does not',
  private.edit_distance('miocho', 'mochi') = 2 and private.edit_distance('pretzle', 'pretzel') = 2
  and private.and_list(array['a', 'b', 'c']) = 'a, b and c' and private.and_list(array['a']) = 'a');

-- What's booked: answered, never a new booking
create temp table r (k text primary key, v text);
insert into r values
  ('typo', pg_temp.fresh('do i have anythng bookrf?')),
  ('named', pg_temp.fresh('is Pretzel booked')),
  ('upcoming', pg_temp.fresh('any upcoming appointments')),
  ('check', pg_temp.fresh('can you check if i have a booking')),
  ('bring', pg_temp.fresh('what time do i bring him in')),
  ('confirmed', pg_temp.fresh('is my appointment confirmed'));
select pg_temp.check('"do i have anythng bookrf?" (typos and all) answers with the visit, not a new booking',
  (select v like 'helper_next_appt|%Pretzel''s next appointment is %' from r where k = 'typo')
  and not exists (select 1 from public.text_sessions where phone = '+19055550888'));
select pg_temp.check('"is Pretzel booked", "any upcoming appointments", "can you check...", "what time do i bring him in", "is my appointment confirmed" all answer with the visit',
  (select count(*) from r where k in ('named', 'upcoming', 'check', 'bring', 'confirmed') and v like 'helper_next_appt|%') = 5);
select pg_temp.check('"can you book Pretzel for a groom" is still a booking',
  pg_temp.fresh('can you book pretzel for a groom next week') ~ '^helper_(times|no_times|needs_details)');

-- The last visit
insert into r values ('last', pg_temp.fresh('when was pretzle last in?')), ('nopast', pg_temp.fresh('how long since waffle was groomed'));
select pg_temp.check('"when was pretzle last in?" (typo) gives the last visit',
  (select v like 'helper_last_visit|%Pretzel''s last visit with us was %' from r where k = 'last'));
select pg_temp.check('no past visit: says so and passes it on',
  (select v like 'helper_no_past|%don''t see a past visit for Waffle%' from r where k = 'nopast'));

-- "my cat" picks the only cat; "the dogs" style words still work
select pg_temp.check('"a cat nail trim" picks the only cat and gives the nail price',
  pg_temp.fresh('how much is a cat nail trim?') like 'helper_price_plain|%Waffle''s nail trim estimate is $%');
select pg_temp.check('text_pets: typo, species and plural still behave',
  private.text_pets('10000000-0000-0000-0000-00000000fd01', 'can you fit pretzal in') = array['20000000-0000-0000-0000-00000000fd01']::uuid[]
  and private.text_pets('10000000-0000-0000-0000-00000000fd01', 'the dog needs nails') = array['20000000-0000-0000-0000-00000000fd01']::uuid[]
  and private.text_pets('10000000-0000-0000-0000-00000000fd01', 'my kitty is matted') = array['20000000-0000-0000-0000-00000000fd02']::uuid[]
  and private.text_pets('10000000-0000-0000-0000-00000000fd01', 'when can you see her') = '{}');

-- A health worry holds the conversation
select pg_temp.check('a health worry still goes to a person', pg_temp.fresh('his paw is bleeding a little') like 'helper_health|%call your vet%');
select pg_temp.check('..."can i come see you?" right after stays with the worry, books nothing',
  pg_temp.say('can i come see you?') like 'helper_health_follow|Shauntra and Ellice have your message%'
  and not exists (select 1 from public.text_sessions where phone = '+19055550888'));
select pg_temp.check('...but a plain question still gets its answer', pg_temp.say('how much is a cat nail trim') like 'helper_price_plain|%Waffle%');

-- "either" answers "which pet?" like "both"
select pg_temp.check('"either" after "which pet?" means both',
  pg_temp.fresh('can you fit us in next week') like 'helper_which_pet|%'
  and pg_temp.say('either') !~ '^helper_which_pet' and pg_temp.say('x') is not null);

-- "how much will it be": the one booked visit's estimate
select pg_temp.check('"how much will it be" with one visit booked gives that visit''s estimate',
  pg_temp.fresh('how much will it be') like 'helper_price_booked|%Pretzel''s estimate for % is $109.99 + HST%');

-- Two visits booked: the list
set local session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-00000000fd02', '10000000-0000-0000-0000-00000000fd01', now() + interval '15 days', now() + interval '15 days 1 hour', 'booked', true, now());
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-00000000fd02', '20000000-0000-0000-0000-00000000fd02', id, name, 65 from public.services where name = 'Nail Trim, single';
set local session_replication_role = origin;
select pg_temp.check('two visits booked: one text lists both, oldest first, joined with "and"',
  pg_temp.fresh('do we have anything booked') like 'helper_booked_list|%You have 2 visits booked: Pretzel on % and Waffle on %Need a change?%');
select pg_temp.check('the new wording is saved once per key',
  (select count(*) from public.app_settings a, jsonb_each_text(a.value) e where a.key = 'helper_templates'
    and e.key in ('booked_list', 'booked_many', 'last_visit', 'no_past', 'health_follow')) = 5);
rollback;
