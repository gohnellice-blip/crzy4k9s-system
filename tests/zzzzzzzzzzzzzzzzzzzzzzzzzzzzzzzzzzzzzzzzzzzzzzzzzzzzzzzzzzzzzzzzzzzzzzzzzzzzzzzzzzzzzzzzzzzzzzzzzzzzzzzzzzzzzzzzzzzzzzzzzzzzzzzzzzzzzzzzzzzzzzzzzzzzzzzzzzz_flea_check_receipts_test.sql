-- Tests: flea check + booking hold, receipts with the HST number from Settings (Dec 20).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  begin execute stmt; raise notice 'FAIL %', label;
  exception when others then raise notice 'PASS %', label; end;
end $$;
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000e', 'e@example.ca') on conflict (id) do nothing;
insert into public.staff (id, display_name, role, receives_requests) values ('00000000-0000-0000-0000-00000000000e', 'Ellice', 'owner', true)
on conflict (id) do nothing;
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-dec20f1e0001', 'Flo', 'Test', '905-555-0194', true, 'FLEACHK001'),
  ('10000000-0000-0000-0000-dec20f1e0002', 'Gus', 'Test', '905-555-0195', true, 'FLEACHK002');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-dec20f1e0001', '10000000-0000-0000-0000-dec20f1e0001', 'Bea', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-dec20f1e0001', '10000000-0000-0000-0000-dec20f1e0001', now() - interval '2 hours', now() - interval '1 hour', 'booked', now() - interval '9 days'),
  ('30000000-0000-0000-0000-dec20f1e0002', '10000000-0000-0000-0000-dec20f1e0001', now() + interval '9 days', now() + interval '9 days 1 hour', 'booked', now() - interval '1 day'),
  ('30000000-0000-0000-0000-dec20f1e0003', '10000000-0000-0000-0000-dec20f1e0001', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', now() - interval '30 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, final_price) values
  ('30000000-0000-0000-0000-dec20f1e0001', '20000000-0000-0000-0000-dec20f1e0001', 'Groom', 80, null),
  ('30000000-0000-0000-0000-dec20f1e0003', '20000000-0000-0000-0000-dec20f1e0001', 'Groom', 100, 100);
insert into public.payments (appointment_id, client_id, amount, method, services, products, fees, hst, tip)
values ('30000000-0000-0000-0000-dec20f1e0003', '10000000-0000-0000-0000-dec20f1e0001', 123.00, 'debit', 100, 0, 0, 13, 10);
set session_replication_role = origin;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_flea_check('30000000-0000-0000-0000-dec20f1e0001', true);
reset role;
select pg_temp.check('flea check: fleas found is saved on the visit and the pet is held',
  (select fleas_found and flea_check_at is not null from public.appointments where id = '30000000-0000-0000-0000-dec20f1e0001')
  and private.flea_hold('20000000-0000-0000-0000-dec20f1e0001'));
select pg_temp.check('flea check: a staff note is left on the pet',
  exists (select 1 from public.pet_care_notes where pet_id = '20000000-0000-0000-0000-dec20f1e0001' and body like 'Fleas found%'));
select pg_temp.refused('flea hold: a new visit line for the pet is refused',
  $$insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
    values ('30000000-0000-0000-0000-dec20f1e0002', '20000000-0000-0000-0000-dec20f1e0001', 'Groom', 80)$$);
set role authenticated;
select pg_temp.refused('treated needs a reason', $$select public.staff_fleas_cleared('20000000-0000-0000-0000-dec20f1e0001', ' ')$$);
select public.staff_fleas_cleared('20000000-0000-0000-0000-dec20f1e0001', 'Vet record seen');
reset role;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
values ('30000000-0000-0000-0000-dec20f1e0002', '20000000-0000-0000-0000-dec20f1e0001', 'Groom', 80);
select pg_temp.check('treated: the pet can be booked again',
  not private.flea_hold('20000000-0000-0000-0000-dec20f1e0001')
  and exists (select 1 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-dec20f1e0002'));
set role authenticated;
select public.staff_flea_check('30000000-0000-0000-0000-dec20f1e0002', false);
reset role;
select pg_temp.check('no fleas: the check is saved and nothing is held',
  (select fleas_found = false and flea_check_at is not null from public.appointments where id = '30000000-0000-0000-0000-dec20f1e0002')
  and not private.flea_hold('20000000-0000-0000-0000-dec20f1e0001'));

-- Receipts
set role anon;
select pg_temp.check('receipt: the family can open a receipt for their paid visit, without an HST number line yet',
  (select (r ->> 'ok')::boolean and (r -> 'receipt' ->> 'paid')::numeric = 123 and (r -> 'receipt' ->> 'tip')::numeric = 10
          and r -> 'receipt' -> 'business' ->> 'hst_number' is null
     from (select public.site_receipt('{"code": "FLEACHK001", "visit": "30000000-0000-0000-0000-dec20f1e0003"}') r) x));
select pg_temp.check('receipt: another family can''t open it',
  (public.site_receipt('{"code": "FLEACHK002", "visit": "30000000-0000-0000-0000-dec20f1e0003"}') ->> 'ok')::boolean = false);
select pg_temp.check('receipt: visit history carries the visit id',
  exists (select 1 from jsonb_array_elements(public.site_history('FLEACHK001') -> 'visits') v where v ->> 'id' = '30000000-0000-0000-0000-dec20f1e0003'));
select pg_temp.refused('visitors can''t set the HST number', $$select public.staff_set_hst_number('123')$$);
reset role;
set role authenticated;
select public.staff_set_hst_number('123456789 RT0001');
select pg_temp.check('receipt: the HST number from Settings shows on the receipt',
  public.staff_receipt('30000000-0000-0000-0000-dec20f1e0003') -> 'business' ->> 'hst_number' = '123456789 RT0001');
reset role;
