-- Tests: price increases need the client's OK.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000fd001', 'Jo', '905-555-0601', 'JOJOJOJOJ2', true);
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000fd001', '10000000-0000-0000-0000-0000000fd001', 'Tilly', 'dog');
begin;  -- a booking is one step (lines added with the appointment)
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000fd001', '10000000-0000-0000-0000-0000000fd001', now() + interval '2 hours', now() + interval '3 hours', 'booked', true);
insert into public.appointment_items (id, appointment_id, pet_id, description, quoted_price) values
  ('40000000-0000-0000-0000-0000000fd001', '30000000-0000-0000-0000-0000000fd001', '20000000-0000-0000-0000-0000000fd001', 'Groom', 100);
commit;
select pg_temp.check('the booking total is what the client agreed to',
  (select agreed_total = 100 from public.appointments where id = '30000000-0000-0000-0000-0000000fd001'));
-- later that day staff raise the price (pretend the booking was made yesterday)
update public.appointments set created_at = now() - interval '1 day' where id = '30000000-0000-0000-0000-0000000fd001';
update public.appointment_items set quoted_price = 140 where id = '40000000-0000-0000-0000-0000000fd001';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('a higher total shows "needs OK"',
  (select (s ->> 'needs_ok')::boolean and (s ->> 'agreed')::numeric = 100 from (select public.staff_estimate_status('30000000-0000-0000-0000-0000000fd001') s) x));
select public.staff_estimate_ok('30000000-0000-0000-0000-0000000fd001', 'text', 'Tilly has matting behind her ears that needs extra care');
reset role;
select pg_temp.check('the client gets the new estimate by text with the reason and both totals',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000fd001' and template = 'new_estimate'
            and body like '%matting behind her ears that needs extra care. New estimate: $140.00 + HST (was $100.00)%'));
select public.texts_incoming('9055550601', 'Yes', 'q-est-1');
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('YES approves it, with a written record',
  (select not (s ->> 'needs_ok')::boolean and s -> 'last' ->> 'status' = 'approved' and s -> 'last' ->> 'how' like 'Text YES%'
     from (select public.staff_estimate_status('30000000-0000-0000-0000-0000000fd001') s) x));
reset role;
select pg_temp.check('they get a thank-you, and YES did not count as a reminder confirmation',
  exists (select 1 from public.messages where phone = '+19055550601' and template = 'estimate_ok' and body like '%Tilly%')
  and not exists (select 1 from public.messages where phone = '+19055550601' and template = 'confirmed'));
update public.appointment_items set quoted_price = 160 where id = '40000000-0000-0000-0000-0000000fd001';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_estimate_ok('30000000-0000-0000-0000-0000000fd001', 'in_person', 'Added a de-shed treatment at pickup');
select pg_temp.check('OK''d in person is recorded and clears the warning',
  (select not (s ->> 'needs_ok')::boolean and s -> 'last' ->> 'how' = 'OK''d in person' from (select public.staff_estimate_status('30000000-0000-0000-0000-0000000fd001') s) x));
reset role;
update public.appointment_items set quoted_price = 120 where id = '40000000-0000-0000-0000-0000000fd001';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('a lower price never needs an OK',
  (select not (s ->> 'needs_ok')::boolean from (select public.staff_estimate_status('30000000-0000-0000-0000-0000000fd001') s) x));
reset role;
select pg_temp.check('the public site cannot read estimate approvals',
  not has_table_privilege('anon', 'public.estimate_approvals', 'select'));
select pg_temp.check('no text says "at their soonest convenience" any more',
  not exists (select 1 from public.app_settings s, jsonb_each_text(s.value) j
               where s.key in ('helper_templates', 'text_templates') and j.value like '%soonest convenience%'));
select pg_temp.check('the X reply says notice counts from their message',
  (select value ->> 'change' like '%your notice counts from this text%' from public.app_settings where key = 'text_templates'));
update public.pets set needs_both_groomers = true where id = '20000000-0000-0000-0000-0000000fd001';
select pg_temp.check('a both-groomers pet can be marked (staff only column, defaults off)',
  (select needs_both_groomers from public.pets where id = '20000000-0000-0000-0000-0000000fd001')
  and not (select needs_both_groomers from public.pets where id <> '20000000-0000-0000-0000-0000000fd001' limit 1));
