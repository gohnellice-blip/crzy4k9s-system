-- Tests: answered request cards on the client Home + one declined wording (paste-in 97).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000097a1', 'TEST Cards', '905-555-0971', true, 'CARDS97001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000097a1', '10000000-0000-0000-0000-0000000097a1', 'Biscuit', 'dog'),
  ('20000000-0000-0000-0000-0000000097a2', '10000000-0000-0000-0000-0000000097a1', 'Pepper', 'dog');
-- a: declined online booking for Biscuit (answered 1 hour ago) · b: declined 4 days ago (too old)
-- c: still pending for Pepper · d: cancel request we approved, with a fee written down
-- e: a request staff took off the list without answering · f: our own cancel log row (staff cancelled)
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, cancel_reason) values
  ('30000000-0000-0000-0000-0000000097a1', '10000000-0000-0000-0000-0000000097a1', '2031-05-20 17:00+00', '2031-05-20 18:00+00', 'cancelled', true, 'Online request declined'),
  ('30000000-0000-0000-0000-0000000097a2', '10000000-0000-0000-0000-0000000097a1', '2031-05-21 17:00+00', '2031-05-21 18:00+00', 'cancelled', true, 'Online request declined'),
  ('30000000-0000-0000-0000-0000000097a3', '10000000-0000-0000-0000-0000000097a1', '2031-05-22 17:00+00', '2031-05-22 18:00+00', 'requested', true, null),
  ('30000000-0000-0000-0000-0000000097a4', '10000000-0000-0000-0000-0000000097a1', '2031-05-23 17:00+00', '2031-05-23 18:00+00', 'cancelled', true, 'Client cancel request');
insert into public.appointment_items (appointment_id, pet_id, description) values
  ('30000000-0000-0000-0000-0000000097a1', '20000000-0000-0000-0000-0000000097a1', 'Bath'),
  ('30000000-0000-0000-0000-0000000097a2', '20000000-0000-0000-0000-0000000097a1', 'Bath'),
  ('30000000-0000-0000-0000-0000000097a3', '20000000-0000-0000-0000-0000000097a2', 'Bath'),
  ('30000000-0000-0000-0000-0000000097a4', '20000000-0000-0000-0000-0000000097a2', 'Bath');
insert into public.requests (id, kind, client_id, appointment_id, status, message_to_client, done, created_at, handled_at, details) values
  ('40000000-0000-0000-0000-0000000097a1', 'appointment', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a1', 'denied', 'That day is full.', true, now() - interval '2 hours', now() - interval '1 hour', '{}'),
  ('40000000-0000-0000-0000-0000000097a2', 'appointment', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a2', 'denied', null, true, now() - interval '5 days', now() - interval '4 days', '{}'),
  ('40000000-0000-0000-0000-0000000097a3', 'appointment', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a3', 'pending', null, false, now() - interval '30 minutes', null, '{}'),
  ('40000000-0000-0000-0000-0000000097a4', 'cancel', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a4', 'approved', null, true, now() - interval '3 hours', now() - interval '2 hours', '{}'),
  ('40000000-0000-0000-0000-0000000097a5', 'cancel', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a4', 'done', null, true, now() - interval '2 hours', now() - interval '2 hours', '{"fee_amount": 40, "by_staff": true}'),
  ('40000000-0000-0000-0000-0000000097a6', 'appointment', '10000000-0000-0000-0000-0000000097a1', null, 'pending', null, true, now() - interval '20 minutes', now() - interval '10 minutes', '{"pet":"Pepper"}');

create temp table g97 as select public.site_get('CARDS97001') as r;
grant select on g97 to authenticated, anon;
create temp table n97 as select x as j from g97, jsonb_array_elements(r -> 'notifications') x;
grant select on n97 to authenticated, anon;

select pg_temp.check('97a: a booking we declined an hour ago shows as a declined card with the date and time they asked for',
  exists (select 1 from n97 where j ->> 'state' = 'denied' and j ->> 'when_date' = '2031-05-20'
            and j -> 'pet_names' ? 'Biscuit' and j -> 'pet_ids' ? '20000000-0000-0000-0000-0000000097a1'
            and j ->> 'message' = 'That day is full.' and j ->> 'kind' = 'appointment' and j ->> 'when_time' <> ''));
select pg_temp.check('97b: answered cards drop off after 72 hours',
  not exists (select 1 from n97 where j ->> 'when_date' = '2031-05-21'));
select pg_temp.check('97c: a request still waiting shows as pending',
  exists (select 1 from n97 where j ->> 'state' = 'pending' and j ->> 'when_date' = '2031-05-22' and j ->> 'status' = 'Pending'));
select pg_temp.check('97d: an approved cancel shows the fee we wrote down',
  exists (select 1 from n97 where j ->> 'kind' = 'cancel' and j ->> 'state' = 'approved' and (j ->> 'fee')::numeric = 40));
select pg_temp.check('97e: our own cancel log row (staff cancelled) is not shown, and nothing shows "done" as Pending',
  (select count(*) from n97 where j ->> 'kind' = 'cancel') = 1
  and not exists (select 1 from n97 where j ->> 'state' = 'done'));
select pg_temp.check('97f: a request staff took off the list without answering doesn''t sit there as "reviewing" forever',
  not exists (select 1 from n97 where j ->> 'state' = 'pending' and j -> 'pet_ids' = '[]'::jsonb));

-- They ask for another time for Biscuit: the declined card goes away.
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000097a5', '10000000-0000-0000-0000-0000000097a1', '2031-05-27 17:00+00', '2031-05-27 18:00+00', 'requested', true);
insert into public.appointment_items (appointment_id, pet_id, description) values
  ('30000000-0000-0000-0000-0000000097a5', '20000000-0000-0000-0000-0000000097a1', 'Bath');
insert into public.requests (kind, client_id, appointment_id, status, details) values
  ('appointment', '10000000-0000-0000-0000-0000000097a1', '30000000-0000-0000-0000-0000000097a5', 'pending', '{}');
create temp table g97b as select public.site_get('CARDS97001') as r;
grant select on g97b to authenticated, anon;
select pg_temp.check('97g: once they ask for another time for that pet, the declined card drops off',
  not exists (select 1 from g97b, jsonb_array_elements(r -> 'notifications') x where x ->> 'state' = 'denied'));

-- Approved booking that is now their Next visit: no extra card (it's already on Home).
update public.appointments set status = 'booked' where id = '30000000-0000-0000-0000-0000000097a5';
update public.requests set status = 'approved', done = true, handled_at = now()
 where appointment_id = '30000000-0000-0000-0000-0000000097a5';
create temp table g97c as select public.site_get('CARDS97001') as r;
grant select on g97c to authenticated, anon;
select pg_temp.check('97h: an approved booking already shown as their Next visit doesn''t get a second card',
  not exists (select 1 from g97c, jsonb_array_elements(r -> 'notifications') x where x ->> 'when_date' = '2031-05-27'));

select pg_temp.check('97i: the declined text uses the same two sentences as the card and keeps Reply STOP',
  private.text_fill('declined', '30000000-0000-0000-0000-0000000097a1', '10000000-0000-0000-0000-0000000097a1', 'That day is full.')
    like 'Hi Cards, we''re sorry, we can''t fit Biscuit in on % at %. That day is full. Please pick another date and time: %?c=CARDS97001 or reply here and we''ll get back to you as soon as we can. - Crzy4k9s & Cats 2. Reply STOP to opt out.');
