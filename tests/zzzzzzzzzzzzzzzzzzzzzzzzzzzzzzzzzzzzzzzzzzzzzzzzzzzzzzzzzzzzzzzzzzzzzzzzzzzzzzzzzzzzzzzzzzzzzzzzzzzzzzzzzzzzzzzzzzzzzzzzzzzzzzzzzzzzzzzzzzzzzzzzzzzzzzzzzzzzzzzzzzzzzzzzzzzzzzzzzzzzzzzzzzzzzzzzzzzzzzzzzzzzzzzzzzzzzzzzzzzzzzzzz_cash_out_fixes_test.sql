-- Tests: cash out fixes (Dec 30, 2026): e-Transfer matching, undo, split payments, the start date.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
-- The live API refuses a DELETE with no WHERE (this broke e-Transfer matching). This database doesn't, so read the code.
select pg_temp.check('CO1: no function deletes without a WHERE (the live API refuses it)', not exists (
  select 1 from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and p.prokind = 'f'
     and p.proname <> 'assign_service_staff'   -- only ever run by a migration
     and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~* 'delete\s+from\s+[a-z_.]+(\s+[a-z]+)?\s*;'));

insert into public.app_settings (key, value) values ('cash_out_from', to_jsonb((private.local_date(now()) - 5)::text))
  on conflict (key) do update set value = excluded.value;
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-00000c0a0001', 'TEST Marguerite', 'Oxley', '905-555-3101', 'm@x.ca', '1 Main St', 'COTESTA001'),
  ('10000000-0000-0000-0000-00000c0a0002', 'TEST Bartholomew', 'Finch', '905-555-3102', 'b@x.ca', '1 Main St', 'COTESTB001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-00000c0a0001', '10000000-0000-0000-0000-00000c0a0001', 'Oxpup', 'dog'),
  ('20000000-0000-0000-0000-00000c0a0002', '10000000-0000-0000-0000-00000c0a0002', 'Finchpup', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, source, daysmart_ticket_id)
select ('30000000-0000-0000-0000-00000c0a000' || g)::uuid,
       case when g in (4, 5) then '10000000-0000-0000-0000-00000c0a0002' else '10000000-0000-0000-0000-00000c0a0001' end::uuid,
       now() - case g when 4 then interval '10 days' when 7 then interval '20 days' else interval '3 hours' end,
       now() - case g when 4 then interval '10 days' when 7 then interval '20 days' else interval '3 hours' end + interval '1 hour',
       case when g = 7 then 'done' else 'booked' end, true, 'daysmart', 'CO' || g from generate_series(1, 7) g where g <> 5;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, p.id, 'DS Full Groom Small', 100 from public.appointments a join public.pets p on p.client_id = a.client_id
 where a.daysmart_ticket_id like 'CO_';
insert into public.appointment_staff (appointment_id, staff_id)
select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where daysmart_ticket_id like 'CO_';
insert into public.balances (id, client_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-00000c0a0001', '10000000-0000-0000-0000-00000c0a0001', 'late_fee', 22.60, 'test');
insert into public.gift_cards (id, code, amount) values ('50000000-0000-0000-0000-00000c0a0001', 'CZ-CATEST', 50);
set session_replication_role = origin;
create temp table m0 as select count(*) n from public.messages;
create temp table errs (label text, msg text); grant all on errs to public;
create or replace function pg_temp.try(l text, a uuid) returns void language plpgsql as
  $$ begin perform public.staff_undo_cash_out(a); insert into errs values (l, 'ran'); exception when others then insert into errs values (l, sqlerrm); end $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
-- Split: gift card 50 + cash 40 + the rest on debit with a $10 tip; bill 113 + the 22.60 fee.
select public.close_with_payment('30000000-0000-0000-0000-00000c0a0001',
  '[{"amount":50,"method":"gift_card","gift_card":"CZ-CATEST"},{"amount":40,"method":"cash"},{"amount":55.60,"method":"debit","tip":10}]',
  array['40000000-0000-0000-0000-00000c0a0001']::uuid[]);
reset role;
select pg_temp.check('CO2: a split payment keeps each type, and HST, fee and tip add up once',
  (select count(*) = 3 and sum(amount) = 145.60 and sum(services) = 100 and sum(hst) = 15.60 and sum(tip) = 10 from public.payments where appointment_id = '30000000-0000-0000-0000-00000c0a0001'));
set role authenticated;
select public.staff_undo_cash_out('30000000-0000-0000-0000-00000c0a0001');
reset role;
select pg_temp.check('CO3: undo opens the visit again, with no payments and the price as it was',
  (select a.status = 'booked' and i.final_price is null and i.quoted_price = 100 and not exists (select 1 from public.payments p where p.appointment_id = a.id)
     from public.appointments a join public.appointment_items i on i.appointment_id = a.id where a.id = '30000000-0000-0000-0000-00000c0a0001'));
select pg_temp.check('CO4: undo puts the fee back as owing and the money back on the gift card',
  (select status = 'open' and applied_to is null from public.balances where id = '40000000-0000-0000-0000-00000c0a0001')
  and private.gift_card_balance('50000000-0000-0000-0000-00000c0a0001') = 50);
select pg_temp.check('CO5: the history says who undid what, and it never counts against the client',
  (select reason like '%$55.60 debit%' and salon_asked and by_staff is not null from public.visit_changes where appointment_id = '30000000-0000-0000-0000-00000c0a0001' and kind = 'cash_out_undone')
  and (private.missed_visits('10000000-0000-0000-0000-00000c0a0001') ->> 'total')::int = 0);
set role authenticated;
select public.close_with_payment('30000000-0000-0000-0000-00000c0a0001', '[{"amount":113,"method":"visa"}]');
reset role;
select pg_temp.check('CO6: it can be cashed out again the right way',
  (select count(*) = 1 and min(method) = 'visa' and sum(hst) = 13 from public.payments where appointment_id = '30000000-0000-0000-0000-00000c0a0001'));

-- Short payment, then undo: the "left owing" balance goes too.
set role authenticated;
select public.close_with_payment_owing('30000000-0000-0000-0000-00000c0a0002', '[{"amount":60,"method":"debit","tip":0}]');
reset role;
select pg_temp.check('CO7a: a short payment leaves $53 owing', (select sum(amount) = 53 from public.balances where unpaid_of = '30000000-0000-0000-0000-00000c0a0002'));
set role authenticated;
select public.staff_undo_cash_out('30000000-0000-0000-0000-00000c0a0002');
-- Free goodwill visit: no payment at all, still undoable.
select public.close_with_payment('30000000-0000-0000-0000-00000c0a0003', '[]', '{}', '{"reason":"care_case","charged":0}');
select public.staff_undo_cash_out('30000000-0000-0000-0000-00000c0a0003');
select pg_temp.try('daysmart', '30000000-0000-0000-0000-00000c0a0007');
select pg_temp.try('open', '30000000-0000-0000-0000-00000c0a0003');
reset role;
select pg_temp.check('CO7: undoing a short payment removes what was left owing', not exists (select 1 from public.balances where unpaid_of = '30000000-0000-0000-0000-00000c0a0002'));
select pg_temp.check('CO8: a free goodwill visit can be undone', (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-00000c0a0003')
  and not exists (select 1 from public.goodwill where appointment_id = '30000000-0000-0000-0000-00000c0a0003'));
select pg_temp.check('CO9: a visit closed in DaySmart, or not cashed out, is refused',
  (select msg = 'not_cashed_out_here' from errs where label = 'daysmart') and (select msg = 'not_cashed_out' from errs where label = 'open'));

-- Too late, refunded, and not staff.
update public.payments set taken_at = now() - interval '8 days' where appointment_id = '30000000-0000-0000-0000-00000c0a0001';
set role authenticated; select pg_temp.try('late', '30000000-0000-0000-0000-00000c0a0001'); reset role;
update public.payments set taken_at = now() where appointment_id = '30000000-0000-0000-0000-00000c0a0001';
insert into public.refunds (payment_id, amount, method, reason) select id, 5, 'visa', 'test' from public.payments where appointment_id = '30000000-0000-0000-0000-00000c0a0001';
set role authenticated; select pg_temp.try('refund', '30000000-0000-0000-0000-00000c0a0001');
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000001';
select pg_temp.try('client', '30000000-0000-0000-0000-00000c0a0001'); reset role;
select pg_temp.check('CO10: after 7 days, or with a refund on it, undo is refused',
  (select msg = 'too_late' from errs where label = 'late') and (select msg = 'has_refund' from errs where label = 'refund'));
select pg_temp.check('CO11: a client can''t undo a cash out', (select msg = 'not_allowed' from errs where label = 'client')
  and not has_function_privilege('anon', 'public.staff_undo_cash_out(uuid)', 'execute') and not has_function_privilege('anon', 'public.staff_set_cash_out_from(date)', 'execute'));

-- e-Transfer part of a split is confirmed by its own email; undo sends it back to check.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.close_with_payment('30000000-0000-0000-0000-00000c0a0002', '[{"amount":63,"method":"cash"},{"amount":50,"method":"etransfer"}]');
reset role;
insert into public.etransfers (id, received_at, amount, sender) values ('co-1', now(), 50, 'TEST MARGUERITE OXLEY');
select private.etransfer_match('co-1');
select pg_temp.check('CO12: the e-Transfer part of a split payment is confirmed by its email',
  (select status = 'confirmed' and appointment_id = '30000000-0000-0000-0000-00000c0a0002' from public.etransfers where id = 'co-1')
  and (select sum(amount) = 113 and sum(tip) = 0 from public.payments where appointment_id = '30000000-0000-0000-0000-00000c0a0002'));
set role authenticated;
select public.staff_undo_cash_out('30000000-0000-0000-0000-00000c0a0002');
reset role;
select pg_temp.check('CO13: undo sends the e-Transfer back to check, to be matched by hand',
  (select status = 'check' and appointment_id is null and payment_id is null and note like 'Undone%' from public.etransfers where id = 'co-1'));

-- The start date: a DaySmart visit from before it is never cashed out by an e-Transfer. Move the date and it is.
insert into public.etransfers (id, received_at, amount, sender) values ('co-2', now() - interval '9 days', 113, 'TEST BARTHOLOMEW FINCH');
select private.etransfer_match('co-2');
select pg_temp.check('CO14: an e-Transfer leaves a DaySmart visit from before the start date alone',
  (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-00000c0a0004') and (select status = 'check' from public.etransfers where id = 'co-2'));
set role authenticated;
select public.staff_set_cash_out_from(private.local_date(now()) - 30);
reset role;
select private.etransfer_match('co-2');
select pg_temp.check('CO15: with an earlier start date it cashes the visit out, for staff to check',
  (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-00000c0a0004') and (select status = 'matched' and reviewed_at is null from public.etransfers where id = 'co-2'));
select pg_temp.check('CO16: none of this texted anyone', (select count(*) from public.messages) = (select n from m0));
reset request.jwt.claim.sub;
