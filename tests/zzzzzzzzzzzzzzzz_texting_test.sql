-- Tests: texting clients (queue, reminders, quiet hours, STOP, staff texts).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-00000000f7d1', 'Texty', 'McText', '(905) 555-0161', true, 'TEXTY23456'),
  ('10000000-0000-0000-0000-00000000f7d2', 'Quiet', 'NoTexts', '905-555-0162', false, 'QUIET23456');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-00000000f7d1', '10000000-0000-0000-0000-00000000f7d1', 'Biscuit', 'dog'),
  ('20000000-0000-0000-0000-00000000f7d2', '10000000-0000-0000-0000-00000000f7d2', 'Pepper', 'cat');

select pg_temp.check('texting starts switched OFF', not (private.texting() ->> 'enabled')::boolean);
select pg_temp.check('phone numbers become +1XXXXXXXXXX', private.e164('(905) 555-0161') = '+19055550161'
  and private.e164('1-905-555-0161') = '+19055550161' and private.e164('555-0161') is null);
select pg_temp.check('quiet hours: 6 am waits until 8 am, 9 pm waits until 8 am next day, 2 pm goes now',
  private.text_time(('2027-01-12 06:00')::timestamp at time zone 'America/Toronto') = ('2027-01-12 08:00')::timestamp at time zone 'America/Toronto'
  and private.text_time(('2027-01-12 21:00')::timestamp at time zone 'America/Toronto') = ('2027-01-13 08:00')::timestamp at time zone 'America/Toronto'
  and private.text_time(('2027-01-12 14:00')::timestamp at time zone 'America/Toronto') = ('2027-01-12 14:00')::timestamp at time zone 'America/Toronto');

-- Appointments for the reminder checks (made a week ago, so reminders are allowed).
set session_replication_role = replica;  -- skip schedule rules for these test rows
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-00000000f7d1', '10000000-0000-0000-0000-00000000f7d1', now() + interval '72 hours', now() + interval '73 hours', 'booked', now() - interval '7 days'),
  ('30000000-0000-0000-0000-00000000f7d2', '10000000-0000-0000-0000-00000000f7d1', now() + interval '58 minutes', now() + interval '2 hours', 'booked', now() - interval '7 days'),
  ('30000000-0000-0000-0000-00000000f7d3', '10000000-0000-0000-0000-00000000f7d2', now() + interval '72 hours', now() + interval '73 hours', 'booked', now() - interval '7 days'),
  ('30000000-0000-0000-0000-00000000f7d4', '10000000-0000-0000-0000-00000000f7d1', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', now() - interval '7 days');
insert into public.appointment_items (appointment_id, pet_id, description) values
  ('30000000-0000-0000-0000-00000000f7d1', '20000000-0000-0000-0000-00000000f7d1', 'Nails'),
  ('30000000-0000-0000-0000-00000000f7d2', '20000000-0000-0000-0000-00000000f7d1', 'Nails'),
  ('30000000-0000-0000-0000-00000000f7d3', '20000000-0000-0000-0000-00000000f7d2', 'Nails'),
  ('30000000-0000-0000-0000-00000000f7d4', '20000000-0000-0000-0000-00000000f7d1', 'Groom');
-- These rows test texts, not the calendar: let them overlap other tests' visits, so moving them
-- an hour or a day never trips the double-booking rule at some times of day.
update public.appointments set allow_overlap = true
 where id in ('30000000-0000-0000-0000-00000000f7d1', '30000000-0000-0000-0000-00000000f7d4');
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-00000000f7d1', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-00000000f7d4', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;

select pg_temp.check('while texting is off, no reminders are queued', private.queue_reminders() = 0);
select pg_temp.check('our reminders start switched off (DaySmart sends them for now)', (select value ->> 'reminders' from public.app_settings where key = 'texting') = 'false');
update public.app_settings set value = value || '{"reminders": true}' where key = 'texting';
update public.app_settings set value = value || '{"enabled": true, "test_only": false, "quiet_start": "00:00", "quiet_end": "23:59"}' where key = 'texting';
select private.queue_reminders();
select pg_temp.check('3-day reminder queued for the visit 72 hours out, naming the pet, groomer and 48-hour cutoff',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d1' and template = 'reminder_3day'
          and status = 'queued' and phone = '+19055550161'
          and body like 'Hi Texty! Biscuit is booked %with Ellice. Reply C to confirm. Need a change? Please tell us by %: https://app.crzy4k9s.ca/?c=TEXTY23456%'));
select pg_temp.check('1-hour reminder queued for the visit an hour away (unless quiet hours would push it past the visit)',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d2' and template = 'reminder_1hr'
          and status in ('queued', 'skipped')));
select pg_temp.check('client with texts off: recorded as skipped, never sent',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d3' and status = 'skipped'
          and error = 'Text reminders are off for this client'));
select pg_temp.check('no reminder yet for the visit 10 days out',
  not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d4'));
select private.queue_reminders();
select pg_temp.check('running again never doubles a reminder',
  (select count(*) from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d1') = 1);

-- Moving and cancelling
update public.appointments set starts_at = starts_at + interval '1 day', ends_at = ends_at + interval '1 day'
 where id = '30000000-0000-0000-0000-00000000f7d1';
select pg_temp.check('moving a visit drops its waiting reminder and queues a "moved" text',
  (select status from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d1' and template = 'reminder_3day') = 'cancelled'
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d1' and template = 'moved'
              and body like 'Hi Texty! Biscuit is now booked %'));
update public.appointments set status = 'cancelled', cancelled_at = now() where id = '30000000-0000-0000-0000-00000000f7d4';
select pg_temp.check('cancelling queues a "cancelled" text', exists (select 1 from public.messages
  where appointment_id = '30000000-0000-0000-0000-00000000f7d4' and template = 'cancelled'));
begin;
set local app.no_texts = 'on';
update public.appointments set starts_at = starts_at + interval '1 hour', ends_at = ends_at + interval '1 hour'
 where id = '30000000-0000-0000-0000-00000000f7d1';
commit;
select pg_temp.check('a DaySmart refresh (app.no_texts) never texts',
  (select count(*) from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d1' and template = 'moved') = 1);

-- Online request answered
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source) values
  ('30000000-0000-0000-0000-00000000f7d5', '10000000-0000-0000-0000-00000000f7d1', now() + interval '20 days', now() + interval '20 days 1 hour', 'requested', 'client');
insert into public.appointment_items (appointment_id, pet_id, description) values ('30000000-0000-0000-0000-00000000f7d5', '20000000-0000-0000-0000-00000000f7d1', 'Nails');
insert into public.requests (id, kind, client_id, appointment_id) values
  ('40000000-0000-0000-0000-00000000f7d5', 'appointment', '10000000-0000-0000-0000-00000000f7d1', '30000000-0000-0000-0000-00000000f7d5');
set session_replication_role = origin;
update public.requests set status = 'denied', message_to_client = 'We''re fully booked that week.' where id = '40000000-0000-0000-0000-00000000f7d5';
select pg_temp.check('a declined request texts the staff''s note and the link to pick again',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f7d5' and template = 'declined'
          and body like 'Hi Texty, we''re sorry, we can''t fit Biscuit in on % We''re fully booked that week. Please pick another date and time: https://% or reply here%'));

-- A 1-hour reminder left waiting through a pause is dropped, not sent late
insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after)
values ('10000000-0000-0000-0000-00000000f7d1', '30000000-0000-0000-0000-00000000f7d2', 'outgoing', '+19055550161', 'late', 'reminder_1hr', 'queued', now() - interval '2 hours');
-- The sender
set role service_role;
create temp table due as select * from public.texts_take_due(50);
select pg_temp.check('sender gets the due texts from the Quo number, marked "sending"',
  (select count(*) > 0 and bool_and(sender = '+13658252913') from due)
  and not exists (select 1 from public.messages m join due d on d.id = m.id where m.status <> 'sending'));
select pg_temp.check('a stale 1-hour reminder is dropped, not sent late',
  exists (select 1 from public.messages where body = 'late' and status = 'cancelled') and not exists (select 1 from due d join public.messages m on m.id = d.id where m.body = 'late'));
select pg_temp.check('a second sender run gets nothing twice', not exists (select 1 from public.texts_take_due(50) t join due d on d.id = t.id));
select public.texts_mark((select id from due limit 1), true, 'AC-test-1');
select pg_temp.check('sent texts are marked sent with Quo''s id', exists (select 1 from public.messages where quo_message_id = 'AC-test-1' and status = 'sent'));
select public.texts_status('AC-test-1', 'delivered');
select pg_temp.check('delivery report marks it delivered', (select status from public.messages where quo_message_id = 'AC-test-1') = 'delivered');
select public.texts_incoming('+19055550161', 'Can we make it 11 instead?', 'AC-in-1');
select pg_temp.check('a reply is matched to the client and waits unread',
  exists (select 1 from public.messages where quo_message_id = 'AC-in-1' and client_id = '10000000-0000-0000-0000-00000000f7d1'
          and direction = 'incoming' and read_at is null));
select pg_temp.check('the same reply delivered twice is kept once', public.texts_incoming('+19055550161', 'dup', 'AC-in-1') is null);
select public.texts_incoming('+19055550161', ' stop ', 'AC-in-2');
reset role;
select pg_temp.check('STOP switches the client''s texts off and drops what was waiting',
  not (select text_consent from public.clients where id = '10000000-0000-0000-0000-00000000f7d1')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-00000000f7d1' and status = 'queued'));
select pg_temp.check('a text from an unknown number is still kept', public.texts_incoming('+14165550199', 'Hi do you groom rabbits?', 'AC-in-3') is not null);

-- Staff
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';  -- Ellice
select pg_temp.check('staff see conversations with an unread count',
  exists (select 1 from public.staff_text_threads() where client_id = '10000000-0000-0000-0000-00000000f7d1' and unread >= 1)
  and exists (select 1 from public.staff_text_threads() where client_id is null and phone = '+14165550199'));
select count(*) from public.staff_text_thread('10000000-0000-0000-0000-00000000f7d1');
select pg_temp.check('opening a conversation marks it read',
  (select unread from public.staff_text_threads() where client_id = '10000000-0000-0000-0000-00000000f7d1') = 0);
do $$ begin
  perform public.staff_send_text('10000000-0000-0000-0000-00000000f7d1', 'hello');
  raise notice 'FAIL a client who replied STOP can''t be texted at all';
exception when others then raise notice 'PASS a client who replied STOP can''t be texted at all';
end $$;
reset role;
select public.texts_incoming('+19055550161', 'START', 'AC-in-4');
set role authenticated;
select public.staff_send_text('10000000-0000-0000-0000-00000000f7d1', null, 'ready', '30000000-0000-0000-0000-00000000f7d1');
select pg_temp.check('after START: "Ready for pickup" goes out now, naming the pet',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-00000000f7d1' and template = 'ready'
          and body like 'Hi Texty! Biscuit is all done and ready to go home.%' and status = 'queued' and send_after <= now()));
select public.staff_set_texting(false);
do $$ begin
  perform public.staff_send_text('10000000-0000-0000-0000-00000000f7d1', 'hello');
  raise notice 'FAIL paused texting refuses a typed text';
exception when others then raise notice 'PASS paused texting refuses a typed text';
end $$;
set role service_role;
select pg_temp.check('paused: the sender gets nothing', not exists (select 1 from public.texts_take_due(50)));
reset role;
set role anon;
do $$ begin
  perform public.staff_text_threads();
  raise notice 'FAIL visitors can''t read texts';
exception when others then raise notice 'PASS visitors can''t read texts';
end $$;
do $$ begin
  perform public.texts_take_due(5);
  raise notice 'FAIL visitors can''t take the sending line';
exception when others then raise notice 'PASS visitors can''t take the sending line';
end $$;
reset role;
update public.app_settings set value = value || '{"enabled": false, "quiet_start": "08:00", "quiet_end": "20:00"}' where key = 'texting';
