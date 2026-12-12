-- Tests: text consent, booking texts vs offer texts (paste-in 95).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
-- a1 imported, visit 3 months ago (implied) · a2 imported, last visit 3 years ago (none)
-- a3 new client via intake · a4 signed-up client who says yes on the Me tab
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000095a1', 'TEST Implied', null, '905-555-0951', true, 'OFFERS9501'),
  ('10000000-0000-0000-0000-0000000095a2', 'TEST Old', null, '905-555-0952', true, 'OFFERS9502'),
  ('10000000-0000-0000-0000-0000000095a4', 'TEST Yes', null, '905-555-0954', true, 'OFFERS9504');
insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap) values
  ('10000000-0000-0000-0000-0000000095a1', now() - interval '90 days', now() - interval '90 days' + interval '1 hour', 'done', true),
  ('10000000-0000-0000-0000-0000000095a2', now() - interval '3 years', now() - interval '3 years' + interval '1 hour', 'done', true);

select pg_temp.check('95a: an imported client with a visit in the last 2 years has implied consent until 2 years after it',
  (private.offers_status('10000000-0000-0000-0000-0000000095a1') ->> 'state') = 'implied'
  and (private.offers_status('10000000-0000-0000-0000-0000000095a1') ->> 'until')::date
      = ((now() - interval '90 days' + interval '2 years') at time zone 'America/Toronto')::date
  and private.offers_ok('10000000-0000-0000-0000-0000000095a1'));
select pg_temp.check('95b: last visit over 2 years ago = no offer texts',
  (private.offers_status('10000000-0000-0000-0000-0000000095a2') ->> 'state') = 'none'
  and not private.offers_ok('10000000-0000-0000-0000-0000000095a2'));

-- Sending: offers are skipped with the reason; booking texts are not affected.
create temp table q95 as select
  private.queue_text('due_visit', null, '10000000-0000-0000-0000-0000000095a2', now(), null) as offer_id,
  private.queue_text('confirmed', null, '10000000-0000-0000-0000-0000000095a2', now(), null) as booking_id;
grant select on q95 to authenticated, anon;
select pg_temp.check('95c: an offer text to a client without a yes is skipped with a plain reason',
  (select status = 'skipped' and error = 'They haven''t said yes to offer texts' from public.messages where id = (select offer_id from q95)));
select pg_temp.check('95d: booking texts still go to that client (not stopped by the offers rule)',
  (select coalesce(error, '') <> 'They haven''t said yes to offer texts' from public.messages where id = (select booking_id from q95)));
select pg_temp.check('95e: "earlier time opened" is a booking text, not an offer',
  not private.is_offer('earlier') and private.is_offer('due_visit') and private.is_offer('vip_birthday'));

-- Me tab: client says yes, and it's written down word for word.
select pg_temp.check('95f: Me tab: the client ticks yes, it shows as on',
  (public.site_set_offers('{"code":"OFFERS9504","on":true}') ->> 'offers')::boolean);
select pg_temp.check('95g: the yes is recorded with where, the version and the exact wording (incl. the sending number + STOP)',
  exists (select 1 from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a4'
           and choice = 'offers_yes' and source = 'texts_card' and wording_version like 'Offers v%'
           and wording like 'Yes, also text me%' and wording like '%Reply STOP%'));
select pg_temp.check('95h: saying yes again records nothing new',
  (public.site_set_offers('{"code":"OFFERS9504","on":true}') ->> 'ok')::boolean
  and (select count(*) from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a4') = 1);
create temp table q95b as select private.queue_text('due_visit', null, '10000000-0000-0000-0000-0000000095a4', now(), null) as id;
select pg_temp.check('95i: with a yes, the offer text is no longer blocked by the offers rule',
  (select coalesce(error, '') <> 'They haven''t said yes to offer texts' from public.messages where id = (select id from q95b)));

-- Setup step: left unticked = a recorded no, which also ends implied consent.
create temp table r95j as select public.site_set_offers('{"code":"OFFERS9501","on":false,"source":"checkin"}') as r;
select pg_temp.check('95j: setup left unticked = recorded no; implied consent ends',
  (select (r ->> 'offers_asked')::boolean from r95j)
  and (private.offers_status('10000000-0000-0000-0000-0000000095a1') ->> 'state') = 'no'
  and exists (select 1 from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a1' and choice = 'offers_no' and source = 'checkin'));

-- STOP: offers off + recorded; START: booking texts back, offers stay off; can't tick yes while stopped.
update public.clients set text_consent = false, text_stopped_at = now() where id = '10000000-0000-0000-0000-0000000095a4';
select pg_temp.check('95k: STOP turns offers off and writes it down',
  (select text_offers is false from public.clients where id = '10000000-0000-0000-0000-0000000095a4')
  and exists (select 1 from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a4' and choice = 'stopped'));
select pg_temp.check('95l: a stopped client can''t tick yes on the page (START by text first)',
  (public.site_set_offers('{"code":"OFFERS9504","on":true}') ->> 'error') = 'stopped');
update public.clients set text_consent = true, text_stopped_at = null where id = '10000000-0000-0000-0000-0000000095a4';
select pg_temp.check('95m: START brings booking texts back but not offers',
  (select text_consent and text_offers is false from public.clients where id = '10000000-0000-0000-0000-0000000095a4'));

-- New client: the answer on the consent screen, matched to that intake by number + phone, once.
insert into public.clients (id, first_name, phone, text_consent) values ('10000000-0000-0000-0000-0000000095a3', 'TEST New', '905-555-0953', true);
insert into public.requests (kind, client_id, intake_no) values ('intake', '10000000-0000-0000-0000-0000000095a3', 'IN-TEST-95');
select pg_temp.check('95n: a wrong phone can''t answer for someone else''s intake',
  (public.site_intake_offers('{"intakeNo":"IN-TEST-95","phone":"905-555-0000","on":true}') ->> 'error') = 'notfound'
  and (select text_offers is null from public.clients where id = '10000000-0000-0000-0000-0000000095a3'));
create temp table r95o as select public.site_intake_offers('{"intakeNo":"IN-TEST-95","phone":"(905) 555-0953","on":true}') as r;
select pg_temp.check('95o: the new client''s yes is saved and recorded as new_client',
  (select (r ->> 'ok')::boolean from r95o)
  and exists (select 1 from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a3' and choice = 'offers_yes' and source = 'new_client'));
create temp table r95p as select public.site_intake_offers('{"intakeNo":"IN-TEST-95","phone":"9055550953","on":false}') as r;
select pg_temp.check('95p: the intake answer can''t be changed a second time through that door',
  (select (r ->> 'ok')::boolean from r95p)
  and (select text_offers from public.clients where id = '10000000-0000-0000-0000-0000000095a3'));

-- Staff: see where a client stands; can turn offers off, never on; the button refuses without a yes.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('95q: staff see the state and the record',
  (public.staff_offers('10000000-0000-0000-0000-0000000095a3') ->> 'state') = 'yes'
  and jsonb_array_length(public.staff_offers('10000000-0000-0000-0000-0000000095a3') -> 'history') = 1);
select pg_temp.check('95r: staff turn offers off (client asked by phone), recorded as staff',
  (public.staff_offers_off('10000000-0000-0000-0000-0000000095a3') ->> 'state') = 'no');
do $$ begin
  perform public.staff_send_template('10000000-0000-0000-0000-0000000095a2', 'due_visit', null, '8');
  perform pg_temp.check('95s: the "due for a visit" text is refused without a yes', false);
exception when others then perform pg_temp.check('95s: the "due for a visit" text is refused without a yes', sqlerrm like 'Offers off%'); end $$;
reset role;
select pg_temp.check('95t: the staff "off" names who did it',
  exists (select 1 from public.text_consents where client_id = '10000000-0000-0000-0000-0000000095a3' and source = 'staff'
           and by_staff = '00000000-0000-0000-0000-00000000000e'));

-- Privacy: clients/anon can't read the record.
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000009501';
set role authenticated;
select pg_temp.check('95u: a non-staff user sees no consent records', (select count(*) from public.text_consents) = 0);
do $$ begin
  perform public.staff_offers('10000000-0000-0000-0000-0000000095a3');
  perform pg_temp.check('95v: a non-staff caller can''t read a client''s offers', false);
exception when others then perform pg_temp.check('95v: a non-staff caller can''t read a client''s offers', sqlstate = '42501'); end $$;
reset role;
select pg_temp.check('95w: the wording names Quo and the sending number from the texting settings',
  (private.offers_wording() ->> 'explain') like '%using Quo%'
  and (private.offers_wording() ->> 'explain') ~ '\(\d{3}\) \d{3}-\d{4}|our salon number');
select pg_temp.check('96a: the wording says appointment texts go to everyone and STOP still means responsible for appointments + fees',
  (private.offers_wording() ->> 'version') = 'Offers v2 - 2026-12-12'
  and (private.offers_wording() ->> 'explain') like 'Appointment texts%go to everyone who books.%'
  and (private.offers_wording() ->> 'explain') like '%still responsible for your appointments and any cancellation or missed-appointment fees%');
