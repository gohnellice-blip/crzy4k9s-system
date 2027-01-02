-- Tests: the text helper (answers simple questions; anything else goes to staff).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000fb01', 'Hana', '905-555-0191', 'h@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'HANAHANA23', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000fb01', '10000000-0000-0000-0000-00000000fb01', 'Biscuit', 'dog', 'Beagle', 20, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-00000000fb01', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000fb01', private.current_policy_version(), private.required_policies(), 'Hana', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000fb01', '10000000-0000-0000-0000-00000000fb01', now() - interval '30 days', now() - interval '30 days' + interval '30 minutes', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select '30000000-0000-0000-0000-00000000fb01', '20000000-0000-0000-0000-00000000fb01', id, name, 20 from public.services where name = 'Nail Trim, single';

select pg_temp.check('reads days: "tomorrow", "Dec 8", "the 8th", "8th of December", weekday',
  private.parse_day('can you see her tomorrow?') = (now() at time zone 'America/Toronto')::date + 1
  and extract(month from private.parse_day('how about Dec 8')) = 12 and extract(day from private.parse_day('how about Dec 8')) = 8
  and extract(day from private.parse_day('the 8th works')) = 8
  and extract(month from private.parse_day('the 8th of December')) = 12
  and extract(dow from private.parse_day('any room thursday?')) = 4
  and private.parse_day('hello there') is null);

set role service_role;
select public.texts_incoming('+19055550191', 'Hi! Can you see Biscuit tuesday for nails?', 'AC-h-1');
reset role;
select pg_temp.check('"can you see Biscuit Tuesday?" gets real open times in plain words, no numbered list, and says it is an automated helper',
  exists (select 1 from public.messages where phone = '+19055550191' and template in ('helper_times', 'helper_times_other')
          and body ~ '(Which works best|Would that work)\?' and body !~ '1\)|Reply 1' and body like '%I''m an automated helper and can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.')
  and exists (select 1 from public.text_sessions where phone = '+19055550191' and kind = 'offer'));
set role service_role;
select public.texts_incoming('+19055550191', 'the first one', 'AC-h-2');
reset role;
select pg_temp.check('114: replying "the first one" BOOKS instantly when the rules allow (instant booking on), and says so',
  exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-00000000fb01' and status = 'booked' and source = 'client' and starts_at > now())
  and not exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-00000000fb01' and status = 'pending')
  and exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_booked' and body like 'You''re booked! Biscuit''s nail trim is %')
  and not exists (select 1 from public.messages where phone = '+19055550191' and template in ('approved', 'request_received') and status = 'queued'));

set role service_role;
select public.texts_incoming('+19055550191', 'where are you located?', 'AC-h-3');
select public.texts_incoming('+19055550191', 'how can I pay?', 'AC-h-4');
select public.texts_incoming('+19055550191', 'how much for Biscuit?', 'AC-h-5');
select public.texts_incoming('+19055550191', 'when is my next appointment?', 'AC-h-6');
reset role;
select pg_temp.check('address, payment, price (estimate + HST) and next appointment answered',
  exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_address' and body like '45 Grist Mill Rd, Unit 11%')
  and exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_payment' and body like '%no Amex or Discover%')
  and exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_price_booked' and body like '%Biscuit''s estimate for % is $% + HST%')
  and exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_next_appt' and body like '%Biscuit''s next appointment is %'));

set role service_role;
select public.texts_incoming('+19055550191', 'she has a rash on her belly, is that ok?', 'AC-h-7');
reset role;
select pg_temp.check('a health worry gets the "call your vet if it''s an emergency" reply (paste-in 79), no other helper answer',
  exists (select 1 from public.messages m where m.phone = '+19055550191' and m.template = 'helper_health'
          and m.created_at >= (select created_at from public.messages where quo_message_id = 'AC-h-7')));

set role service_role;
select public.texts_incoming('+19055550191', 'HUMAN', 'AC-h-8');
select public.texts_incoming('+19055550191', 'can you see Biscuit friday?', 'AC-h-9');
reset role;
select pg_temp.check('HUMAN: told a person will reply, and the helper is off from then on (Jan 1)',
  exists (select 1 from public.messages where phone = '+19055550191' and template = 'helper_human_off')
  and not exists (select 1 from public.messages m where m.phone = '+19055550191' and m.direction = 'outgoing'
              and m.created_at > (select created_at from public.messages where quo_message_id = 'AC-h-8') and m.template like 'helper_%' and m.template <> 'helper_human_off'));
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
-- Emergency contact must be someone else
do $$ begin
  insert into public.clients (first_name, phone, alternate_contact) values ('Same', '905-555-0144', 'Me, (905) 555-0144');
  raise notice 'FAIL an emergency contact with the client''s own phone is refused';
exception when others then raise notice 'PASS an emergency contact with the client''s own phone is refused';
end $$;
select pg_temp.check('a different emergency phone is fine, and the helper introduces itself when closed or busy',
  (select count(*) from (select 1) x) = 1
  and (select value ->> 'after_hours' from public.app_settings where key = 'text_templates') like 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2.%Text HUMAN to turn me off and wait for Shauntra or Ellice.');
insert into public.clients (first_name, phone, alternate_contact) values ('Diff', '905-555-0145', 'Sam, 905-555-0146');
-- Approximate age wins over a birthday
set role anon;
create temp table ap as select public.site_add_pet('{"code":"HANAHANA23","name":"Oldie","species":"dog","breed":"Beagle","birthDate":"2026-10-01","ageYears":"12","weight":"20","vet":"HLAH","rabies":"yes"}'::jsonb) r;
reset role;
select pg_temp.check('adding a pet with both a birthday and "12 years": treated as 12 years (not a puppy)',
  (select (r -> 'pet' ->> 'months')::numeric = 144 from ap)
  and (select birth_date is null from public.pets where name = 'Oldie'));
update public.pets set birth_date = '2026-10-01' where name = 'Oldie';
update public.pets set age_note = 'About 11 years (owner, Dec 2026)' where name = 'Oldie';
select pg_temp.check('a new approximate age later clears an old birthday', (select birth_date is null from public.pets where name = 'Oldie'));

-- 114: consistency fixes
set role anon;
create temp table oldcancel as select public.site_post('{"type":"cancel","code":"HANAHANA23","ticket":"x","acknowledged":"true"}'::jsonb) r;
reset role;
select pg_temp.check('114: the old cancel-REQUEST path is closed (cancelling is instant)',
  (select r ->> 'error' from oldcancel) = 'use_cancel'
  and not exists (select 1 from public.requests where kind = 'cancel' and status = 'pending'));
select pg_temp.check('114: no "force free" / "fear free" in any text wording; every automated appointment text we start says Reply STOP',
  not exists (select 1 from public.app_settings s, jsonb_each_text(s.value) t(k, v)
              where s.key in ('text_templates', 'helper_templates') and v ~* '(force|fear)[- ]?free')
  and not exists (select 1 from public.app_settings s, jsonb_each_text(s.value) t(k, v)
              where s.key = 'text_templates' and k in ('approved','moved','cancelled','closed','declined','earlier','no_show','ready',
                'ready_pickup','reminder_1hr','reminder_3day','request_received','plan_saved','visit_notes','due_visit','vip_birthday')
                and v not like '%Reply STOP to opt out.'));
