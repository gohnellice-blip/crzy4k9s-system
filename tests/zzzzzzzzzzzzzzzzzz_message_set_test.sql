-- Tests: the approved message set (auto texts, replies, buttons).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-00000000f9a1', 'Mona', '905-555-0181', true, 'MONAMONA23');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-00000000f9a1', '10000000-0000-0000-0000-00000000f9a1', 'Pickles', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-00000000f9a1', '10000000-0000-0000-0000-00000000f9a1', now() + interval '30 hours', now() + interval '31 hours', 'booked', now() - interval '9 days'),
  ('30000000-0000-0000-0000-00000000f9a2', '10000000-0000-0000-0000-00000000f9a1', now() - interval '2 hours', now() - interval '1 hour', 'done', now() - interval '9 days'),
  ('30000000-0000-0000-0000-00000000f9a3', '10000000-0000-0000-0000-00000000f9a1', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, final_price) values
  ('30000000-0000-0000-0000-00000000f9a1', '20000000-0000-0000-0000-00000000f9a1', 'Groom', 80, null),
  ('30000000-0000-0000-0000-00000000f9a2', '20000000-0000-0000-0000-00000000f9a1', 'Groom', 39, 0),
  ('30000000-0000-0000-0000-00000000f9a2', '20000000-0000-0000-0000-00000000f9a1', 'Ears + oil', null, 30),
  ('30000000-0000-0000-0000-00000000f9a2', '20000000-0000-0000-0000-00000000f9a1', 'Mats', null, 39),
  ('30000000-0000-0000-0000-00000000f9a3', '20000000-0000-0000-0000-00000000f9a1', 'Nails', 20, null);
set session_replication_role = origin;

select pg_temp.check('ready for pickup: the total with HST and how to pay (Sophie: $69 -> $77.97)',
  private.text_fill('ready', '30000000-0000-0000-0000-00000000f9a2', '10000000-0000-0000-0000-00000000f9a1')
    like 'Hi Mona! Pickles is all done and ready for pickup! Your total is $77.97 (incl. HST). Please e-Transfer to crzy4k9s@gmail.com, or settle up in the salon with cash, credit or debit (sorry, no American Express or Discover).%');
-- late cancel: 30 hours ahead = 50%
update public.appointments set status = 'cancelled', cancelled_at = now() where id = '30000000-0000-0000-0000-00000000f9a1';
select pg_temp.check('cancelling with 24-48 hrs notice: the text says the 50% fee ($40.00) goes on the next visit',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f9a1' and template = 'cancelled'
          and body like '%late-cancellation fee of $40.00 (50%) applies and will be added to your next visit.%'));
-- closed today: no fee, its own text
create temp table closed (n integer);
grant all on closed to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
insert into closed select public.staff_close_day(((now() + interval '5 days') at time zone 'America/Toronto')::date, 'snowstorm');
reset role;
select pg_temp.check('closed today: cancelled with no fee and the "closed" text (not the cancelled one)',
  (select n from closed) >= 1
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f9a3' and template = 'closed'
              and body like 'Hi Mona, we''re so sorry, but we have to close today (snowstorm). Pickles''s appointment at % is cancelled with no fee.%')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000000f9a3' and template = 'cancelled'));

-- replies
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-00000000f9a4', '10000000-0000-0000-0000-00000000f9a1', now() + interval '3 days', now() + interval '3 days 1 hour', 'booked', now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values ('30000000-0000-0000-0000-00000000f9a4', '20000000-0000-0000-0000-00000000f9a1', 'Groom', 80);
set session_replication_role = origin;
set role service_role;
select public.texts_incoming('+19055550181', 'C', 'AC-ms-1');
select public.texts_incoming('+19055550181', 'c', 'AC-ms-2');
select public.texts_incoming('+19055550181', 'X', 'AC-ms-3');
select public.texts_incoming('+19055550181', 'Can she come in a bit earlier?', 'AC-ms-4');
select public.texts_incoming('+19055550181', 'also she has a sore paw', 'AC-ms-5');
select public.texts_incoming('+14165550123', 'Do you groom doodles?', 'AC-ms-6');
reset role;
select pg_temp.check('"C" gets "you''re confirmed" with their next visit, only once',
  (select count(*) from public.messages where phone = '+19055550181' and template = 'confirmed' and body like 'Thanks Mona, you''re confirmed! See you and Pickles %') = 1);
select pg_temp.check('"X" gets their link and the 48-hour notice',
  exists (select 1 from public.messages where phone = '+19055550181' and template = 'change' and body like '%MONAMONA23. Just a reminder that we need 48 hours'' notice%'));
select pg_temp.check('any other text gets ONE "with pets" or "closed" reply, not one per message',
  (select count(*) from public.messages where phone = '+19055550181' and template in ('busy', 'after_hours')) = 1);
select pg_temp.check('a new number gets "how to start"',
  exists (select 1 from public.messages where phone = '+14165550123' and template = 'new_number' and body like 'Hi, I''m an automated helper designed by Ellice. Thank you for reaching out to Crzy4k9s & Cats 2! New to us? Start here: https://%'));
select pg_temp.check('every message they sent is still on the Texts tab',
  (select count(*) from public.messages where phone = '+19055550181' and direction = 'incoming') = 5);

-- staff buttons
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff see the words first (earlier time)',
  public.staff_preview_text('10000000-0000-0000-0000-00000000f9a1', 'earlier', '30000000-0000-0000-0000-00000000f9a4', 'Tuesday at 10:00 am')
    like 'Hi Mona! An earlier time just opened up for Pickles: Tuesday at 10:00 am. Would you like it? Reply YES%');
select public.staff_send_template('10000000-0000-0000-0000-00000000f9a1', 'due_visit');
select pg_temp.check('"due for a visit" goes out, encouraging booking ahead, and is labelled as such',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-00000000f9a1' and template = 'due_visit'
          and body like '%Booking a few visits ahead keeps Pickles''s skin and coat on track%'));
reset role;
select pg_temp.check('message hours: a Wednesday at 10 am is open, 7 pm is closed, a Saturday without nail visits is closed',
  private.is_open_at(('2027-01-13 10:00')::timestamp at time zone 'America/Toronto')
  and not private.is_open_at(('2027-01-13 19:00')::timestamp at time zone 'America/Toronto')
  and not private.is_open_at(('2027-01-16 11:00')::timestamp at time zone 'America/Toronto'));
select pg_temp.check('"we''ll reply tomorrow morning" after Wednesday closing; "on Monday morning" after Friday',
  private.next_open_words(('2027-01-13 19:00')::timestamp at time zone 'America/Toronto') = 'tomorrow morning'
  and private.next_open_words(('2027-01-15 19:00')::timestamp at time zone 'America/Toronto') = 'on Monday morning');
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
