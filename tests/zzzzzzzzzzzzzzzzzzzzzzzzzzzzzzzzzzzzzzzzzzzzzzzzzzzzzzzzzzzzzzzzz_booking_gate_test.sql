-- Tests: the booking gate (paste-in 103): unpaid no-show fee stops online booking; other fees are ticked; 2+ = request.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000103a01', 'TEST Gatey', '905-555-1031', 'g@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'GATEYY1031');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-000000103a01', '10000000-0000-0000-0000-000000103a01', 'Gatey', 'dog', 'Beagle', 15, '3 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-000000103a01', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-000000103a01', private.current_policy_version(), private.required_policies(), 'Test', true);
create temp table svc103 as select id from public.services where name = 'Full Service, up to 20 lb';
update public.services set online_bookable = true where id = (select id from svc103);
update public.booking_rules set active = false where key = 'condense_days';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000103b01', '10000000-0000-0000-0000-000000103a01', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000103b01', '20000000-0000-0000-0000-000000103a01', id, 'Full groom', 100 from svc103;
set session_replication_role = origin;
insert into public.balances (id, client_id, appointment_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000103c01', '10000000-0000-0000-0000-000000103a01', '30000000-0000-0000-0000-000000103b01', 'no_show_fee', 113, 'test');
grant select on svc103 to anon;

set role anon;
create temp table o103 as select public.site_booking_options('GATEYY1031') as o;
select pg_temp.check('103a: an unpaid no-show fee stops online booking, with the amount and how to pay',
  (select o ->> 'error' = 'noshow_fee' and (o ->> 'amount')::numeric = 113 and o ->> 'payEmail' like '%@%' from o103));
reset role;

-- Staff mark it paid: booking opens again.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_fee_paid('40000000-0000-0000-0000-000000103c01', 'etransfer');
reset role;
reset request.jwt.claim.sub;
insert into public.balances (id, client_id, appointment_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000103c02', '10000000-0000-0000-0000-000000103a01', '30000000-0000-0000-0000-000000103b01', 'cancellation_fee', 56.50, 'test');

set role anon;
create temp table o103b as select public.site_booking_options('GATEYY1031') as o;
select pg_temp.check('103b: once paid, booking works, and the 1 late-cancel fee is listed',
  (select (o ->> 'ok')::boolean and jsonb_array_length(o -> 'fees') = 1 and (o -> 'fees' -> 0 ->> 'amount')::numeric = 56.50
          and o -> 'fees' -> 0 ->> 'what' = 'Late-cancellation fee' from o103b));
create temp table days103 as select public.site_available('GATEYY1031', '20000000-0000-0000-0000-000000103a01', (select id from svc103), current_date + 1, 14) r;
create temp table t103 as
  select (array_agg(d -> 'times' ->> 0 order by d ->> 'date'))[1] as t, (array_agg(d -> 'times' ->> 0 order by d ->> 'date'))[2] as t2
    from days103, jsonb_array_elements(r -> 'days') d where jsonb_array_length(d -> 'times') > 0;
select pg_temp.check('103c: booking without ticking the fee is refused',
  public.site_book(jsonb_build_object('code', 'GATEYY1031', 'pet', '20000000-0000-0000-0000-000000103a01',
    'service', (select id from svc103), 'start', (select t from t103))) ->> 'error' = 'fees');
create temp table b103 as select public.site_book(jsonb_build_object('code', 'GATEYY1031', 'pet', '20000000-0000-0000-0000-000000103a01',
    'service', (select id from svc103), 'start', (select t from t103), 'feesOk', true)) as r;
reset role;
select pg_temp.check('103d: with the tick, 1 fee books instantly and the visit notes the fee',
  (select r ->> 'status' = 'booked' and (r ->> 'fees')::numeric = 56.50 from b103)
  and exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-000000103a01' and status = 'booked'
               and notes like '%$56.50 in fees owing%'));

-- A second fee: now it's a request.
insert into public.balances (client_id, appointment_id, kind, amount, reason) values
  ('10000000-0000-0000-0000-000000103a01', '30000000-0000-0000-0000-000000103b01', 'late_fee', 22.60, 'test');
set role anon;
create temp table b103b as select public.site_book(jsonb_build_object('code', 'GATEYY1031', 'pet', '20000000-0000-0000-0000-000000103a01',
    'service', (select id from svc103), 'start', (select t2 from t103), 'feesOk', true)) as r;
reset role;
select pg_temp.check('103e: 2 fees owing = a request for staff, saying why',
  (select r ->> 'status' = 'requested' from b103b)
  and exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-000000103a01' and status = 'pending'
               and details ->> 'booked' like 'Waiting for approval (2 fees owing, $79.10%'));

select pg_temp.check('103f: the no-show text asks for payment before booking again, plus HST',
  (select value ->> 'no_show' like '%({fee} + HST)%paid before booking again%' from public.app_settings where key = 'text_templates'));

update public.app_settings set value = to_jsonb('approve'::text) where key = 'client_booking';
update public.booking_rules set active = true where key = 'condense_days';
