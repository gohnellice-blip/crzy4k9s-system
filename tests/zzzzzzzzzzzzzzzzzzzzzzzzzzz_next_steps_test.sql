-- Tests: quiet removal (passed away / moved), second texting number, pickup person.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000fb001', 'Gina', '905-555-0901', 'GINAGINAG2', true),
  ('10000000-0000-0000-0000-0000000fb002', 'Hal', '905-555-0902', 'HALHALHAL2', true);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000fb001', '10000000-0000-0000-0000-0000000fb001', 'Bo', 'dog'),
  ('20000000-0000-0000-0000-0000000fb002', '10000000-0000-0000-0000-0000000fb001', 'Kit', 'cat'),
  ('20000000-0000-0000-0000-0000000fb003', '10000000-0000-0000-0000-0000000fb002', 'Rex', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000fb001', '10000000-0000-0000-0000-0000000fb001', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000fb002', '10000000-0000-0000-0000-0000000fb001', now() + interval '9 days', now() + interval '9 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000fb003', '10000000-0000-0000-0000-0000000fb002', now() + interval '6 days', now() + interval '6 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000fb004', '10000000-0000-0000-0000-0000000fb002', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000fb001', '20000000-0000-0000-0000-0000000fb001', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000fb001', '20000000-0000-0000-0000-0000000fb002', 'Cat groom', 100),
  ('30000000-0000-0000-0000-0000000fb002', '20000000-0000-0000-0000-0000000fb001', 'Nails', 30),
  ('30000000-0000-0000-0000-0000000fb003', '20000000-0000-0000-0000-0000000fb003', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000fb004', '20000000-0000-0000-0000-0000000fb003', 'Groom', 100);

-- 1. passed away, told us online
set role anon;
select pg_temp.check('client says a pet passed away online',
  (public.site_pet_gone('{"code": "GINAGINAG2", "pet": "20000000-0000-0000-0000-0000000fb001", "reason": "passed_away"}') ->> 'ok')::boolean);
reset role;
select pg_temp.check('the pet comes off every upcoming visit; a visit with no pets left is cancelled; others stay booked',
  (select status from public.pets where id = '20000000-0000-0000-0000-0000000fb001') = 'passed_away'
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000fb002') = 'cancelled'
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000fb001') = 'booked'
  and (select count(*) from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000fb001') = 1);
select pg_temp.check('no texts and no fees for the removal',
  not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000fb001')
  and not exists (select 1 from public.balances where client_id = '10000000-0000-0000-0000-0000000fb001'));

-- 1b. moved away (staff)
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff mark a household as moved away',
  (public.staff_retire('client_moved', '10000000-0000-0000-0000-0000000fb002') ->> 'removed')::int = 1);
reset role;
select pg_temp.check('moved: upcoming visits cancelled quietly, history kept, client and pets archived',
  (select status from public.appointments where id = '30000000-0000-0000-0000-0000000fb003') = 'cancelled'
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000fb004') = 'done'
  and (select status from public.clients where id = '10000000-0000-0000-0000-0000000fb002') = 'archived'
  and (select status from public.pets where id = '20000000-0000-0000-0000-0000000fb003') = 'archived'
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000fb002'));
set role anon;
select pg_temp.check('the public site cannot remove anyone',
  not has_function_privilege('anon', 'public.staff_retire(text, uuid)', 'execute'));

-- 2. second number
select pg_temp.check('the second number needs the client to agree',
  public.site_set_alt('{"code": "GINAGINAG2", "name": "Sam", "phone": "905-555-0950", "access": "full"}') ->> 'error' = 'agree');
select pg_temp.check('the second number can''t be the main number',
  public.site_set_alt('{"code": "GINAGINAG2", "name": "Sam", "phone": "905-555-0901", "agree": true}') ->> 'error' = 'same');
select pg_temp.check('client adds a second number',
  (select r -> 'alt' ->> 'name' = 'Sam' and (r -> 'alt' ->> 'on')::boolean
     from (select public.site_set_alt('{"code": "GINAGINAG2", "name": "Sam", "phone": "905-555-0950", "agree": true, "access": "full"}') r) x));
reset role;
select private.queue_text('reminder_3day', '30000000-0000-0000-0000-0000000fb001', '10000000-0000-0000-0000-0000000fb001', now());
select pg_temp.check('reminders also go to the second number, greeting them by name',
  exists (select 1 from public.messages where copy_of is not null and phone = '+19055550950' and template = 'reminder_3day'
            and body like 'Hi Sam!%' and status = 'queued'));
select private.queue_text('confirmed', '30000000-0000-0000-0000-0000000fb001', '10000000-0000-0000-0000-0000000fb001', now());
select pg_temp.check('other texts (like confirmations) only go to the main number',
  not exists (select 1 from public.messages where copy_of is not null and template = 'confirmed'));
select public.texts_incoming('9055550950', 'C', 'q-alt-1');
select pg_temp.check('a reply from the second number counts for the client',
  exists (select 1 from public.messages where quo_message_id = 'q-alt-1' and client_id = '10000000-0000-0000-0000-0000000fb001'));
select public.texts_incoming('9055550950', 'STOP', 'q-alt-2');
select pg_temp.check('STOP from the second number stops only their texts',
  (select not text_alt_on and text_consent from public.clients where id = '10000000-0000-0000-0000-0000000fb001'));
update public.clients set text_alt_on = true where id = '10000000-0000-0000-0000-0000000fb001';

-- 3. pickup person
set role anon;
select pg_temp.check('client adds someone picking up a visit',
  (public.site_pickup('{"code": "GINAGINAG2", "ticket": "30000000-0000-0000-0000-0000000fb001", "name": "Neighbour Pat", "phone": "905-555-0960"}') ->> 'ok')::boolean);
select pg_temp.check('the visit shows who is picking up',
  (select e -> 'pickup' ->> 'name' = 'Neighbour Pat' from jsonb_array_elements(public.site_get('GINAGINAG2') -> 'appointments') e
    where e ->> 'ticket' = '30000000-0000-0000-0000-0000000fb001'));
select pg_temp.check('a client can''t set a pickup on someone else''s visit',
  public.site_pickup('{"code": "GINAGINAG2", "ticket": "30000000-0000-0000-0000-0000000fb003", "name": "X", "phone": "905-555-0961"}') ->> 'error' = 'ticket');
reset role;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_send_template('10000000-0000-0000-0000-0000000fb001', 'ready', '30000000-0000-0000-0000-0000000fb001');
reset role;
select pg_temp.check('the ready text goes to the client, the second number and the pickup person',
  (select count(*) from public.messages where appointment_id = '30000000-0000-0000-0000-0000000fb001' and template in ('ready', 'ready_pickup')) = 3
  and exists (select 1 from public.messages where template = 'ready_pickup' and phone = '+19055550960' and body like 'Hi Neighbour Pat! Kit is all done and ready to go home. Please pick up by %'));
select public.texts_incoming('9055550960', 'On my way!', 'q-pick-1');
select pg_temp.check('the pickup person''s reply comes to us with no automatic answer',
  exists (select 1 from public.messages where quo_message_id = 'q-pick-1' and client_id = '10000000-0000-0000-0000-0000000fb001')
  and not exists (select 1 from public.messages where direction = 'outgoing' and phone = '+19055550960' and template not in ('ready_pickup')));
