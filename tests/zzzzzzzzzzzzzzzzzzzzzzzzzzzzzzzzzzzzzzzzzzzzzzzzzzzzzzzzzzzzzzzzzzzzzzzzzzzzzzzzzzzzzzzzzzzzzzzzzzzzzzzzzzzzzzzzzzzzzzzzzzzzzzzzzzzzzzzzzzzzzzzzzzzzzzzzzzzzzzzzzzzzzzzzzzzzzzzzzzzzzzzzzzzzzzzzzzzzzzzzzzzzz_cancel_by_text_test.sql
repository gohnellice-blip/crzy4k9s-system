-- Tests: cancelling a visit by text (Dec 29).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}'::jsonb where key = 'texting';
insert into public.clients (id, first_name, phone, email, address, link_code, text_consent) 
select ('10000000-0000-0000-0000-0000000e8a0' || n)::uuid, 'Texta' || n, '905-555-080' || n, 'tc' || n || '@x.ca', '1 Main St', 'TXTCANC00' || n, true from generate_series(1, 5) n;
insert into public.pets (id, client_id, name, species) 
select ('20000000-0000-0000-0000-0000000e8a0' || n)::uuid, ('10000000-0000-0000-0000-0000000e8a0' || n)::uuid, 'TEST Pupper', 'dog' from generate_series(1, 5) n;
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000e8b01', '10000000-0000-0000-0000-0000000e8a01', 'Kittya', 'cat');
set local session_replication_role = replica;
-- 1: one visit in 10 days. 2: 30 hours away. 3: two visits. 4: nothing booked. 5: 48.5 hours away (time passes).
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-0000000e8c01', '10000000-0000-0000-0000-0000000e8a01', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', true, now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e8c02', '10000000-0000-0000-0000-0000000e8a02', now() + interval '30 hours', now() + interval '31 hours', 'booked', true, now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e8c03', '10000000-0000-0000-0000-0000000e8a03', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', true, now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e8c04', '10000000-0000-0000-0000-0000000e8a03', now() + interval '20 days', now() + interval '20 days 1 hour', 'booked', true, now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e8c05', '10000000-0000-0000-0000-0000000e8a05', now() + interval '47 hours', now() + interval '48 hours', 'booked', true, now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, ('20000000-0000-0000-0000-0000000e8a0' || right(a.client_id::text, 1))::uuid, 'Small Full Service Grooming', 100
  from public.appointments a where a.id::text like '30000000-0000-0000-0000-0000000e8c0_';
insert into public.appointment_staff (appointment_id, staff_id) select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where id::text like '30000000-0000-0000-0000-0000000e8c0_';
set local session_replication_role = origin;
create function pg_temp.say(n int, msg text) returns text language plpgsql as $$
declare b text; before uuid[] := array(select id from public.messages where phone = '+1905555080' || n and direction = 'outgoing' and status <> 'cancelled');
begin
  perform public.texts_incoming('+1905555080' || n, msg, 'TC-' || gen_random_uuid());
  select string_agg(template || ': ' || body, ' || ') into b from (select template, body from public.messages where phone = '+1905555080' || n and direction = 'outgoing' and status <> 'cancelled' and id <> all(before)) x;
  return coalesce(b, '');
end $$;
create function pg_temp.st(n int) returns text language sql as $$ select status from public.appointments where id = ('30000000-0000-0000-0000-0000000e8c0' || n)::uuid $$;
create temp table r (k text primary key, v text);

insert into r values ('ask', pg_temp.say(1, 'Cancel that appt'));
select pg_temp.check('TC1: "Cancel that appt" with two pets and one visit names the visit, says there''s no fee, and cancels nothing yet',
  (select v like 'helper_cancel_free: %Pupper is booked%There''s no fee to cancel%Reply YES%' and v not like '%{%' from r where k = 'ask') and pg_temp.st(1) = 'booked');
insert into r values ('no', pg_temp.say(1, 'No'));
select pg_temp.check('TC2: NO keeps the visit and says so', (select v like 'helper_cancel_kept: %still booked%' from r where k = 'no') and pg_temp.st(1) = 'booked');
insert into r values ('strayyes', pg_temp.say(1, 'Yes'));
select pg_temp.check('TC3: a YES after NO cancels nothing', pg_temp.st(1) = 'booked');
insert into r values ('ask2', pg_temp.say(1, 'Pupper, cancel '));
insert into r values ('yes', pg_temp.say(1, 'YES'));
select pg_temp.check('TC4: YES cancels it, with one text only, offering a new time',
  (select v like 'helper_cancel_done: %is cancelled.%Want a new time?%' and v not like '%||%' and v not like '%{%' and v not like '%fee%' from r where k = 'yes')
  and pg_temp.st(1) = 'cancelled' and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000e8c01'));
select pg_temp.check('TC5: the groomer gets a note, and the visit says it was cancelled by text',
  exists (select 1 from public.staff_notes where body like 'Cancelled by text: Texta1 %no fee')
  and (select cancel_reason = 'Cancelled by text by client' from public.appointments where id = '30000000-0000-0000-0000-0000000e8c01'));

insert into r values ('fee', pg_temp.say(2, 'I can''t make it tomorrow, need to cancel'));
insert into r values ('fee2', pg_temp.say(2, 'cancel'));
insert into r values ('ok', pg_temp.say(2, 'ok'));
select pg_temp.check('TC6: under 48 hours: the exact fee, HST included, is in the text, and "ok" is not enough',
  (select v like 'helper_cancel_fee: %less than 48 hours%$56.50 (HST included)%accept the fee%' from r where k = 'fee2') and pg_temp.st(2) = 'booked');
insert into r values ('feeyes', pg_temp.say(2, 'yes'));
select pg_temp.check('TC7: YES cancels it and adds exactly that fee, once',
  pg_temp.st(2) = 'cancelled' and (select count(*) = 1 and sum(amount) = 56.50 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000e8c02')
  and (select v like '%The $56.50 fee is added to your next visit.%' from r where k = 'feeyes'));

insert into r values ('which', pg_temp.say(3, 'I need to cancel please'));
insert into r values ('two', pg_temp.say(3, 'the second one'));
select pg_temp.check('TC8: two visits: we ask which, and "the second one" asks about that one',
  (select v like 'helper_cancel_which: %Which visit do you mean: % on % or % on %?%' from r where k = 'which')
  and (select v like 'helper_cancel_free: %' || private.say_time(now() + interval '20 days') || '%' from r where k = 'two') and pg_temp.st(3) = 'booked');
insert into r values ('twoyes', pg_temp.say(3, 'yes please'));
select pg_temp.check('TC9: only that one is cancelled', pg_temp.st(3) = 'booked' and pg_temp.st(4) = 'cancelled');

insert into r values ('none', pg_temp.say(4, 'cancel my appointment'));
select pg_temp.check('TC10: nothing booked: we say so', (select v like 'helper_no_appt: %' from r where k = 'none'));

-- They asked with 48.5 hours to go and answered later: the notice they gave first is what counts.
insert into public.text_sessions (phone, client_id, kind, data, updated_at) values ('+19055550805', '10000000-0000-0000-0000-0000000e8a05', 'cancel',
  jsonb_build_object('appt', '30000000-0000-0000-0000-0000000e8c05', 'told', now() - interval '90 minutes', 'ask', 'cancel_free', 'fee', 0), now() - interval '90 minutes');
insert into r values ('late', pg_temp.say(5, 'yes'));
select pg_temp.check('TC11: free when first asked stays free when they answer a little later',
  pg_temp.st(5) = 'cancelled' and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000e8c05'));

insert into r select 'q' || i, pg_temp.say(3, m) from (values (1, 'What is your cancellation policy?'), (2, 'Is there a fee if I cancel?'), (3, 'Please don''t cancel my appointment'),
  (4, 'She is vomiting, I have to cancel')) q(i, m);
select pg_temp.check('TC12: questions, "don''t cancel" and health worries never start a cancel',
  not exists (select 1 from r where k like 'q%' and v like '%helper_cancel%') and (select v like '%helper_health%' from r where k = 'q4') and pg_temp.st(3) = 'booked');

-- A dog on the menu, groomed 10 days ago, with a visit in 20 days: after the cancel they hear by when to rebook to keep the price.
update public.pets set breed = 'Beagle', weight_lbs = 15, age_note = '3 years', name = 'Rexo' where id = '20000000-0000-0000-0000-0000000e8a04';
set local session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000e8d01', '10000000-0000-0000-0000-0000000e8a04', now() - interval '10 days', now() - interval '10 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-0000000e8d02', '10000000-0000-0000-0000-0000000e8a04', now() + interval '20 days', now() + interval '20 days 1 hour', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select a.id, '20000000-0000-0000-0000-0000000e8a04', v.id, v.name, 109.99 from public.appointments a, public.services v where a.id::text like '30000000-0000-0000-0000-0000000e8d0_' and v.name = 'Haircut Coat, up to 20 lb';
set local session_replication_role = origin;
insert into r values ('p1', pg_temp.say(4, 'cancel'));
insert into r values ('p2', pg_temp.say(4, 'Yes'));
select pg_temp.check('TC13: the reply says by when to rebook to keep the price (7 weeks after the last groom)',
  (select v like '%To keep Rexo''s current price, please rebook for ' || trim(to_char(private.local_date(now() - interval '10 days') + 49, 'FMDay, FMMonth FMDD')) || ' or sooner. Catch-up pricing applies after that.%' from r where k = 'p2'));
insert into r values ('p3', pg_temp.say(4, 'tuesday'));
select pg_temp.check('TC14: texting a day next carries on to open times for that pet', (select v ~ '^helper_(times|times_other|no_times|needs_details): ' from r where k = 'p3'));
rollback;
