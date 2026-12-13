-- Tests: cancellation notice counts from when the client told us; second number access choice.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent, created_at) values
  ('10000000-0000-0000-0000-0000000fc001', 'Ida', '905-555-0701', 'IDAIDAIDA2', true, now() - interval '30 days');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000fc001', '10000000-0000-0000-0000-0000000fc001', 'Moe', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, created_at) values
  ('30000000-0000-0000-0000-0000000fc001', '10000000-0000-0000-0000-0000000fc001', now() + interval '30 hours', now() + interval '31 hours', 'booked', true, now() - interval '20 days'),
  ('30000000-0000-0000-0000-0000000fc002', '10000000-0000-0000-0000-0000000fc001', now() + interval '20 hours', now() + interval '21 hours', 'booked', true, now() - interval '20 days'),
  ('30000000-0000-0000-0000-0000000fc003', '10000000-0000-0000-0000-0000000fc001', now() + interval '10 hours', now() + interval '11 hours', 'booked', true, now() - interval '20 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000fc001', '20000000-0000-0000-0000-0000000fc001', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000fc002', '20000000-0000-0000-0000-0000000fc001', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000fc003', '20000000-0000-0000-0000-0000000fc001', 'Groom', 100);
-- The client asked 3 days ago from their page; we only get to it now (30 hours before).
insert into public.requests (kind, client_id, appointment_id, details, created_at) values
  ('cancel', '10000000-0000-0000-0000-0000000fc001', '30000000-0000-0000-0000-0000000fc001', '{}', now() - interval '3 days');

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('a page request 3 days ahead is free, even if we approve it late',
  (select fee_amount = 0 and hours_notice > 48 from public.cancellation_preview('30000000-0000-0000-0000-0000000fc001')));
select public.cancel_appointment('30000000-0000-0000-0000-0000000fc001', 0, 'Client cancel request');
select pg_temp.check('no fee recorded and the cancel text has no fee line',
  not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000fc001')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000fc001' and body like '%late-cancellation fee%'));
select pg_temp.check('a phone call: staff enter when they were told (3 days ago) and it is free',
  (select fee_amount = 0 from public.cancellation_preview('30000000-0000-0000-0000-0000000fc002', now() - interval '3 days')));
select pg_temp.check('with no earlier notice, 20 hours = 100%',
  (select fee_amount = 113 from public.cancellation_preview('30000000-0000-0000-0000-0000000fc002')));
reset role;
-- An X text sent 30 hours ago: their next visit then was the one 10 hours from now (40 hours' notice = 50%)
insert into public.messages (client_id, direction, phone, body, status, created_at)
values ('10000000-0000-0000-0000-0000000fc001', 'incoming', '+19055550701', 'X', 'received', now() - interval '30 hours');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('an X text counts from when it was sent, for their next visit only',
  (select fee_percent = 50 from public.cancellation_preview('30000000-0000-0000-0000-0000000fc003'))
  and (select fee_percent = 100 from public.cancellation_preview('30000000-0000-0000-0000-0000000fc002')));
select public.cancel_appointment('30000000-0000-0000-0000-0000000fc003', 56.50, 'Texted X');
reset role;
select pg_temp.check('the fee and the cancel text match the told-us time',
  exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000fc003' and amount = 56.50 and reason like '%told us%')
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000fc003' and template = 'cancelled' and body like '%$56.50 (50% + HST)%'));
select pg_temp.check('notice never counts from before the visit was booked',
  private.cancel_told_at('30000000-0000-0000-0000-0000000fc002', now() - interval '60 days') >= now() - interval '20 days' - interval '1 minute');

-- Second number: texts only vs full access
set role anon;
select pg_temp.check('the client must choose texts only or full access',
  public.site_set_alt('{"code": "IDAIDAIDA2", "name": "Lee", "phone": "905-555-0770", "agree": true}') ->> 'error' = 'access');
select pg_temp.check('texts only is saved',
  public.site_set_alt('{"code": "IDAIDAIDA2", "name": "Lee", "phone": "905-555-0770", "agree": true, "access": "texts_only"}') -> 'alt' ->> 'access' = 'texts_only');
reset role;
select public.texts_incoming('9055550770', 'C', 'q-only-1');
select pg_temp.check('a texts-only number''s C comes to us and confirms nothing',
  exists (select 1 from public.messages where quo_message_id = 'q-only-1' and client_id = '10000000-0000-0000-0000-0000000fc001')
  and not exists (select 1 from public.messages where direction = 'outgoing' and phone = '+19055550770' and template = 'confirmed'));
select pg_temp.check('December perk now says priority, not guaranteed',
  (select value -> 'perks' ? 'First priority for December holiday spots' from public.app_settings where key = 'rewards'));
