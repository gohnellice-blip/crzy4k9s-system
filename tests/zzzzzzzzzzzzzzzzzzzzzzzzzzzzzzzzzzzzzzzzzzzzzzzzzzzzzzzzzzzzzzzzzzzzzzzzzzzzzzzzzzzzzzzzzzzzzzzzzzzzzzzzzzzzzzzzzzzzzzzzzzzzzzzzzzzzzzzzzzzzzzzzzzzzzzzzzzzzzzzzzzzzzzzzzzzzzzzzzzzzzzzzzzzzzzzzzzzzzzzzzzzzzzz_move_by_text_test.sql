-- Tests: moving a visit by text. The fee is said first, a fee or a higher estimate needs a YES, and only their pick moves it.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent)
select ('10000000-0000-0000-0000-0000000ea00' || n)::uuid, 'Mova' || n, '905-555-083' || n, 'mv' || n || '@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'TXTMQVE99' || n, true from generate_series(1, 3) n;
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note)
select ('20000000-0000-0000-0000-0000000ea00' || n)::uuid, ('10000000-0000-0000-0000-0000000ea00' || n)::uuid, 'Pepperoni', 'dog', 'Shih Tzu', 14, '3 years' from generate_series(1, 3) n;
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where id::text like '20000000-0000-0000-0000-0000000ea00_';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), first_name, true from public.clients where id::text like '10000000-0000-0000-0000-0000000ea00_';
set local session_replication_role = replica;
-- 1: nails in 20 days. 2: nails in 30 hours, no history (a fee applies). 3: nothing booked.
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-0000000ea001', '10000000-0000-0000-0000-0000000ea001', now() + interval '20 days', now() + interval '20 days 15 minutes', 'booked', true, now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000ea002', '10000000-0000-0000-0000-0000000ea002', now() + interval '30 hours', now() + interval '30 hours 15 minutes', 'booked', true, now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select a.id, ('20000000-0000-0000-0000-0000000ea00' || right(a.id::text, 1))::uuid, s.id, s.name, s.base_price from public.appointments a, public.services s
 where a.id::text like '30000000-0000-0000-0000-0000000ea00_' and s.name = 'Nail Trim, single';
insert into public.appointment_staff (appointment_id, staff_id) select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where id::text like '30000000-0000-0000-0000-0000000ea00_';
set local session_replication_role = origin;
create function pg_temp.say(n int, msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+1905555083' || n and direction = 'outgoing' and status <> 'cancelled');
begin
  perform public.texts_incoming('+1905555083' || n, msg, 'MV-' || gen_random_uuid());
  select string_agg(template || ': ' || body, ' || ') into b from (select template, body from public.messages where phone = '+1905555083' || n and direction = 'outgoing' and status <> 'cancelled' and id <> all(before)) x;
  return coalesce(b, '');
end $$;
create function pg_temp.at(n int) returns timestamptz language sql as $$ select starts_at from public.appointments where id = ('30000000-0000-0000-0000-0000000ea00' || n)::uuid $$;
create function pg_temp.offered(n int) returns timestamptz language sql as $$
  select (data -> 'times' ->> 0)::timestamp at time zone 'America/Toronto' from public.text_sessions where phone = '+1905555083' || n $$;
create temp table r (k text primary key, v text);
create temp table t0 as select pg_temp.at(1) a1, pg_temp.at(2) a2;

insert into r values ('ask', pg_temp.say(1, 'Can I move my appointment?'));
select pg_temp.check('MT1: names the visit, says there''s no fee, asks which day, moves nothing',
  (select v like 'helper_move_day: %Pepperoni''s nail trim is booked %There''s no fee to move it.%Which day%keep it%' and v not like '%{%' from r where k = 'ask') and pg_temp.at(1) = (select a1 from t0));
insert into r values ('next', pg_temp.say(1, 'next'));
create temp table o1 as select pg_temp.offered(1) as at;
select pg_temp.check('MT2: NEXT offers open times and still moves nothing', (select v like 'helper_move_times: %I have %should I keep it as is?%' and v not like '%{%' from r where k = 'next') and pg_temp.at(1) = (select a1 from t0));
insert into r values ('pick', pg_temp.say(1, 'the first one'));
select pg_temp.check('MT3: no fee and the same estimate: their pick moves it to that time, with one reply',
  (select v like 'helper_move_done: Done! Pepperoni''s nail trim is now %' and v not like '%||%' and v not like '%{%' from r where k = 'pick') and pg_temp.at(1) = (select at from o1));
select pg_temp.check('MT4: staff see it was moved by text', exists (select 1 from public.requests where appointment_id = '30000000-0000-0000-0000-0000000ea001' and details ->> 'booked' like 'Moved by text%'));

insert into r values ('fee', pg_temp.say(2, 'move my visit to next week'));
select pg_temp.check('MT5: short notice: the exact fee is in the first reply',
  (select v like '%less than 48 hours'' notice, so a ' || private.money_text((private.fee_decision('30000000-0000-0000-0000-0000000ea002', 'cancel') ->> 'full_fee')::numeric) || ' fee (HST included) applies%' from r where k = 'fee')
  and (private.fee_decision('30000000-0000-0000-0000-0000000ea002', 'cancel') ->> 'full_fee')::numeric > 0);
create temp table o2 as select pg_temp.offered(2) as at;
insert into r values ('feepick', pg_temp.say(2, 'the first one'));
insert into r values ('ok', pg_temp.say(2, 'ok'));
select pg_temp.check('MT6: with a fee, picking a time or "ok" is not enough: it asks for a YES, moves and charges nothing',
  (select v like 'helper_move_confirm: %fee (HST included)%Reply YES%' from r where k = 'feepick') and (select v like 'helper_move_confirm: %' from r where k = 'ok')
  and pg_temp.at(2) = (select a2 from t0) and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000ea002'));
insert into r values ('keep', pg_temp.say(2, 'KEEP'));
select pg_temp.check('MT7: KEEP leaves it as it was', (select v like 'helper_cancel_kept: %' from r where k = 'keep') and pg_temp.at(2) = (select a2 from t0));
insert into r values ('late', pg_temp.say(2, 'yes'));
select pg_temp.check('MT8: a YES after KEEP moves nothing', pg_temp.at(2) = (select a2 from t0));
insert into r values ('again', pg_temp.say(2, 'move my visit to next week')), ('again1', pg_temp.say(2, 'the first one'));
create temp table due as select (private.fee_decision('30000000-0000-0000-0000-0000000ea002', 'cancel') ->> 'full_fee')::numeric as fee;
insert into r values ('yes', pg_temp.say(2, 'YES'));
select pg_temp.check('MT9: YES moves it and adds exactly the fee they saw, once',
  (select v like 'helper_move_done: %fee is added to your next visit%' from r where k = 'yes') and pg_temp.at(2) = (select at from o2)
  and (select count(*) = 1 and sum(amount) = (select fee from due) from public.balances where appointment_id = '30000000-0000-0000-0000-0000000ea002' and status <> 'waived'));

insert into r values ('none', pg_temp.say(3, 'can we move it to friday'));
select pg_temp.check('MT10: nothing booked: says so', (select v like 'helper_no_appt: %' from r where k = 'none'));
insert into r values ('service', pg_temp.say(1, 'can we switch to a full groom')), ('hurt', pg_temp.say(1, 'she got hurt, move her to next week')), ('phone', pg_temp.say(1, 'I need to change my phone number'));
select pg_temp.check('MT11: a different service or a health worry goes to a person; a phone number is not a move',
  (select v like 'helper_handoff: %' from r where k = 'service') and (select v like 'helper_health: %' from r where k = 'hurt') and (select v not like 'helper\_move%' from r where k = 'phone')
  and pg_temp.at(1) = (select at from o1));
rollback;
