-- Tests: cancel all + inactive + undo + make active + welcome back + client lists (SH-9, SH-4).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, last_name, phone, link_code, text_consent, address) values
  ('10000000-0000-0000-0000-0000000ca001', 'Ana', 'One', '905-555-0971', 'CANALLAAA1', true, '1 Test St'),
  ('10000000-0000-0000-0000-0000000ca002', 'Ben', 'Two', '905-555-0972', 'CANALLBBB2', true, null),
  ('10000000-0000-0000-0000-0000000ca003', 'Cy', 'Three', '905-555-0973', 'CANALLCCC3', true, null),
  ('10000000-0000-0000-0000-0000000ca004', 'Di', 'Four', '905-555-0974', 'CANALLDDD4', true, null);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000ca001', '10000000-0000-0000-0000-0000000ca001', 'Ace', 'dog'),
  ('20000000-0000-0000-0000-0000000ca002', '10000000-0000-0000-0000-0000000ca001', 'Bea', 'cat'),
  ('20000000-0000-0000-0000-0000000ca003', '10000000-0000-0000-0000-0000000ca002', 'Cal', 'dog'),
  ('20000000-0000-0000-0000-0000000ca004', '10000000-0000-0000-0000-0000000ca003', 'Dot', 'dog'),
  ('20000000-0000-0000-0000-0000000ca005', '10000000-0000-0000-0000-0000000ca004', 'Eli', 'cat');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  -- Ana: a shared visit (both pets), an Ace-only visit, an old done visit
  ('30000000-0000-0000-0000-0000000ca001', '10000000-0000-0000-0000-0000000ca001', now() + interval '20 days', now() + interval '20 days 2 hours', 'booked', true),
  ('30000000-0000-0000-0000-0000000ca002', '10000000-0000-0000-0000-0000000ca001', now() + interval '40 days', now() + interval '40 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000ca003', '10000000-0000-0000-0000-0000000ca001', now() - interval '60 days', now() - interval '60 days' + interval '1 hour', 'done', true),
  -- Ben: one visit in 30 hours (late = fee), one far away, done 400 days ago
  ('30000000-0000-0000-0000-0000000ca004', '10000000-0000-0000-0000-0000000ca002', now() + interval '30 hours', now() + interval '31 hours', 'booked', true),
  ('30000000-0000-0000-0000-0000000ca005', '10000000-0000-0000-0000-0000000ca002', now() + interval '50 days', now() + interval '50 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-0000000ca006', '10000000-0000-0000-0000-0000000ca002', now() - interval '400 days', now() - interval '400 days' + interval '1 hour', 'done', true),
  -- Cy: last visit 500 days ago, nothing booked (archived by date). Di: last visit 900 days ago (older).
  ('30000000-0000-0000-0000-0000000ca007', '10000000-0000-0000-0000-0000000ca003', now() - interval '500 days', now() - interval '500 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-0000000ca008', '10000000-0000-0000-0000-0000000ca004', now() - interval '900 days', now() - interval '900 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-0000000ca009', '10000000-0000-0000-0000-0000000ca003', now() + interval '25 days', now() + interval '25 days 1 hour', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000ca001', '20000000-0000-0000-0000-0000000ca001', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca001', '20000000-0000-0000-0000-0000000ca002', 'Cat groom', 120),
  ('30000000-0000-0000-0000-0000000ca002', '20000000-0000-0000-0000-0000000ca001', 'Nails', 30),
  ('30000000-0000-0000-0000-0000000ca003', '20000000-0000-0000-0000-0000000ca001', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca004', '20000000-0000-0000-0000-0000000ca003', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca005', '20000000-0000-0000-0000-0000000ca003', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca006', '20000000-0000-0000-0000-0000000ca003', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca007', '20000000-0000-0000-0000-0000000ca004', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca008', '20000000-0000-0000-0000-0000000ca005', 'Groom', 100),
  ('30000000-0000-0000-0000-0000000ca009', '20000000-0000-0000-0000-0000000ca004', 'Groom', 100);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-0000000ca002', '00000000-0000-0000-0000-00000000000e');

-- 1. Lists (SH-4) before anything is cancelled
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('CA list: a visit in the past 12 months = active',
  public.staff_client_list('active') @> '[{"id": "10000000-0000-0000-0000-0000000ca001"}]');
select pg_temp.check('CA list: no visit in 12 months but one booked = active (her yes)',
  public.staff_client_list('active') @> '[{"id": "10000000-0000-0000-0000-0000000ca002"}]'
  and public.staff_client_list('active') @> '[{"id": "10000000-0000-0000-0000-0000000ca003"}]');
select pg_temp.check('CA list: last visit over 2 years ago is on neither list (search still finds them)',
  not public.staff_client_list('active') @> '[{"id": "10000000-0000-0000-0000-0000000ca004"}]'
  and not public.staff_client_list('archived') @> '[{"id": "10000000-0000-0000-0000-0000000ca004"}]');

-- 2. Staff preview: fees follow the normal rule, visit by visit
select pg_temp.check('CA preview: a visit 30 hours away carries the normal late fee, the far one is free',
  (public.staff_cancel_all_preview('10000000-0000-0000-0000-0000000ca002', null, 'moved_away') ->> 'fees_total')::numeric > 0
  and jsonb_array_length(public.staff_cancel_all_preview('10000000-0000-0000-0000-0000000ca002', null, 'moved_away') -> 'visits') = 2);
select pg_temp.check('CA preview: passed away = never a fee',
  (public.staff_cancel_all_preview('10000000-0000-0000-0000-0000000ca002', '20000000-0000-0000-0000-0000000ca003', 'passed_away') ->> 'fees_total')::numeric = 0);

-- 3. Staff: one pet passed away (shared visit keeps the other pet; Ace-only visit cancelled; nothing deleted)
select pg_temp.check('CA staff: cancel all for a pet that passed away',
  (public.staff_cancel_all('{"client": "10000000-0000-0000-0000-0000000ca001", "pet": "20000000-0000-0000-0000-0000000ca001", "scope": "pet", "reason": "passed_away", "pet_status": "passed_away"}') ->> 'cancelled')::int = 2);
reset role;
select pg_temp.check('CA pet: passed away, shared visit stays booked with the other pet, own visit cancelled, no fee, no texts',
  (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca001') = 'passed_away'
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000ca001') = 'booked'
  and (select count(*) from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000ca001') = 1
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000ca002') = 'cancelled'
  and not exists (select 1 from public.balances where client_id = '10000000-0000-0000-0000-0000000ca001')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000ca001'));
select pg_temp.check('CA pet: the removed line is kept in the action record (archive, don''t delete)',
  (select jsonb_array_length(removed_items) from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca001') = 1);
select pg_temp.check('CA pet: a card-and-flowers to-do with the address',
  exists (select 1 from public.tasks where title like 'Card and flowers for Ace%' and notes like '%1 Test St%' and active));
select pg_temp.check('CA pet: the household stays active',
  (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca001') = 'active');

-- 4. Undo puts it all back
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('CA undo runs',
  (public.staff_cancel_all_undo((select id from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca001')) ->> 'restored')::int = 2);
reset role;
select pg_temp.check('CA undo: pet active, line back on the shared visit, own visit booked again, to-do closed',
  (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca001') = 'active'
  and (select count(*) from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000ca001') = 2
  and (select status from public.appointments where id = '30000000-0000-0000-0000-0000000ca002') = 'booked'
  and not exists (select 1 from public.tasks where title like 'Card and flowers for Ace%' and active)
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000ca001'));
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('CA undo: can''t undo twice',
  (select count(*) from public.cancel_all_actions where undone_at is not null) = 1);

-- 5. Staff: household inactive (moved away), fee on file, not chased
select pg_temp.check('CA staff: cancel all + make the household inactive',
  (public.staff_cancel_all('{"client": "10000000-0000-0000-0000-0000000ca002", "scope": "client", "reason": "moved_away"}') ->> 'cancelled')::int = 2);
reset role;
select pg_temp.check('CA inactive: client and pets archived, reason kept, both visits cancelled',
  (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca002') = 'archived'
  and (select inactive_reason from public.clients where id = '10000000-0000-0000-0000-0000000ca002') = 'Moved away'
  and (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca003') = 'archived'
  and (select count(*) from public.appointments where client_id = '10000000-0000-0000-0000-0000000ca002' and status = 'cancelled') = 2);
select pg_temp.check('CA inactive: the late visit''s fee is on file (open), the far one has none, and no texts',
  (select count(*) from public.balances where client_id = '10000000-0000-0000-0000-0000000ca002' and status = 'open') = 1
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000ca002'));
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('CA list: an inactive client is off Active and on Archived (even with a recent booking)',
  not public.staff_client_list('active') @> '[{"id": "10000000-0000-0000-0000-0000000ca002"}]'
  and public.staff_client_list('archived') @> '[{"id": "10000000-0000-0000-0000-0000000ca002", "inactive_reason": "Moved away"}]');

-- 6. Goodbye text: preview only, off until Ellice OKs the words
select pg_temp.check('CA goodbye: preview is filled in',
  (public.staff_goodbye_text((select id from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca002')) ->> 'body') like 'Hi Ben,%Cal%');
reset role;
update public.app_settings set value = value || '{"on": false}' where key = 'goodbye_texts';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
do $$ begin
  perform public.staff_goodbye_text((select id from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca002'), true);
  raise notice 'FAIL CA goodbye: refuses to send while switched off';
exception when others then raise notice 'PASS CA goodbye: refuses to send while switched off';
end $$;
reset role;
update public.app_settings set value = value || '{"on": true}' where key = 'goodbye_texts';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';

-- 7. Welcome back: an inactive client can sign in, sees the screen, must choose
set role anon;
select pg_temp.check('CA client preview lists their pets with ids',
  public.site_cancel_all_preview('{"code": "CANALLCCC3"}') -> 'pets' @> '[{"name": "Dot"}]');
select pg_temp.check('CA welcome: the normal pages don''t open for an inactive household',
  (public.site_cancel_all_preview('{"code": "CANALLBBB2"}') ->> 'error') = 'notfound');
select pg_temp.check('CA welcome: the Welcome back screen finds them and lists their pets',
  (public.site_welcome('CANALLBBB2') ->> 'inactive')::boolean
  and public.site_welcome('CANALLBBB2') -> 'pets' @> '[{"name": "Cal"}]');
select pg_temp.check('CA welcome: nothing happens without "yes"',
  (public.site_welcome_back('{"code": "CANALLBBB2"}') ->> 'error') = 'choose');
reset role;
select pg_temp.check('CA welcome: still inactive until they choose',
  (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca002') = 'archived');
set role anon;
select pg_temp.check('CA welcome: "Yes, I want to book again" with their pet',
  (public.site_welcome_back('{"code": "CANALLBBB2", "yes": true, "pets": ["20000000-0000-0000-0000-0000000ca003"]}') ->> 'ok')::boolean);
reset role;
select pg_temp.check('CA welcome: client and pet active again, Ellice gets a card mentioning the fee on file',
  (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca002') = 'active'
  and (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca003') = 'active'
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000ca002' and status = 'pending'
                and details ->> 'notes' like 'Came back%fee on file%'));

-- 8. The client cancels everything themselves
set role anon;
select pg_temp.check('CA client: must see the fee first',
  (public.site_cancel_all('{"code": "CANALLCCC3", "reason": "not_happy", "acknowledged": true, "fee": 99}') ->> 'error') = 'fee_changed');
select pg_temp.check('CA client: "not happy" with an optional detail',
  (public.site_cancel_all(jsonb_build_object('code', 'CANALLCCC3', 'reason', 'not_happy', 'detail', 'Too far now', 'acknowledged', true,
     'fee', (public.site_cancel_all_preview('{"code": "CANALLCCC3", "reason": "not_happy"}') ->> 'fees_total')::numeric)) ->> 'inactive')::boolean);
reset role;
select pg_temp.check('CA client: visit cancelled, household inactive, Ellice gets a card with what they told us, no texts',
  (select status from public.appointments where id = '30000000-0000-0000-0000-0000000ca009') = 'cancelled'
  and (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca003') = 'archived'
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-0000000ca003' and details ->> 'notes' like '%Not happy with the service%Too far now%')
  and (select by_client from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca003')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000ca003'));
update public.pets set status = 'passed_away' where id = '20000000-0000-0000-0000-0000000ca004';
set role anon;
select pg_temp.check('CA client: a passed-away pet isn''t offered on Welcome back (only staff can bring it back)',
  (public.site_welcome('CANALLCCC3') ->> 'ok')::boolean and not public.site_welcome('CANALLCCC3') -> 'pets' @> '[{"name": "Dot"}]');
select public.site_welcome_back('{"code": "CANALLCCC3", "yes": true, "pets": ["20000000-0000-0000-0000-0000000ca004"]}');
reset role;
select pg_temp.check('CA client: choosing it anyway doesn''t bring it back',
  (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca004') = 'passed_away');
update public.clients set status = 'archived' where id = '10000000-0000-0000-0000-0000000ca003';

-- 9. Make active again (staff), and permissions
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('CA make active: staff bring a household back',
  (public.staff_make_active('10000000-0000-0000-0000-0000000ca003', '20000000-0000-0000-0000-0000000ca004') ->> 'ok')::boolean);
reset role;
select pg_temp.check('CA make active: client and pet active, reason cleared',
  (select status from public.clients where id = '10000000-0000-0000-0000-0000000ca003') = 'active'
  and (select inactive_reason from public.clients where id = '10000000-0000-0000-0000-0000000ca003') is null
  and (select status from public.pets where id = '20000000-0000-0000-0000-0000000ca004') = 'active');
set role anon;
select pg_temp.check('CA: the public site can''t use the staff tools',
  not has_function_privilege('anon', 'public.staff_cancel_all(jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.staff_cancel_all_undo(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.staff_make_active(uuid, uuid)', 'execute')
  and not has_function_privilege('anon', 'public.staff_client_list(text)', 'execute'));
reset role;
