-- Tests: fees on one visit never total more than the visit's price.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('49200000-0000-0000-0000-0000000000c1', 'TEST', 'Capped', '+19055550192');
insert into public.pets (id, client_id, name, species) values ('49200000-0000-0000-0000-0000000000d1', '49200000-0000-0000-0000-0000000000c1', 'TEST Maple', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('49200000-0000-0000-0000-0000000000a1', '49200000-0000-0000-0000-0000000000c1', now() + interval '10 hours', now() + interval '12 hours', 'booked', 'staff', true),
  ('49200000-0000-0000-0000-0000000000a2', '49200000-0000-0000-0000-0000000000c1', now() + interval '30 hours', now() + interval '32 hours', 'booked', 'staff', true),
  ('49200000-0000-0000-0000-0000000000a3', '49200000-0000-0000-0000-0000000000c1', now() + interval '3 hours', now() + interval '5 hours', 'booked', 'staff', true),
  ('49200000-0000-0000-0000-0000000000a4', '49200000-0000-0000-0000-0000000000c1', now() + interval '11 hours', now() + interval '13 hours', 'booked', 'staff', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a, '49200000-0000-0000-0000-0000000000d1', 'Full Service', 100
  from unnest(array['49200000-0000-0000-0000-0000000000a1', '49200000-0000-0000-0000-0000000000a2',
                    '49200000-0000-0000-0000-0000000000a3', '49200000-0000-0000-0000-0000000000a4']::uuid[]) a;
-- Each of the first three already carries a 50% fee from a short-notice move ($56.50 with HST).
insert into public.balances (client_id, appointment_id, kind, amount, reason)
select '49200000-0000-0000-0000-0000000000c1', a, 'cancellation_fee', 56.50, '50% fee + HST: moved with 30 hours notice'
  from unnest(array['49200000-0000-0000-0000-0000000000a1', '49200000-0000-0000-0000-0000000000a2', '49200000-0000-0000-0000-0000000000a3']::uuid[]) a;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare p record; fee numeric; begin
  select * into p from public.cancellation_preview('49200000-0000-0000-0000-0000000000a1');
  perform pg_temp.check('FC a: moved late, then cancelled under 24 h: $56.50 more, not $113 (' || p.full_fee || ')', p.full_fee = 56.50 and p.policy_percent = 100);
  perform pg_temp.check('FC b: the reason line says the earlier fee counts (' || p.reason || ')', p.reason like '%already on this visit, so $56.50 more applies%');
  fee := public.cancel_appointment('49200000-0000-0000-0000-0000000000a1', 56.50);
  perform pg_temp.check('FC c: the two fees on that visit total 100% of it ($113.00)',
    (select sum(amount) from public.balances where appointment_id = '49200000-0000-0000-0000-0000000000a1' and status = 'open') = 113.00);
  select * into p from public.cancellation_preview('49200000-0000-0000-0000-0000000000a2');
  perform pg_temp.check('FC d: moved late, then cancelled with 24 to 48 h: nothing more (' || p.full_fee || ')', p.full_fee = 0 and p.policy_percent = 50);
  fee := public.cancel_appointment('49200000-0000-0000-0000-0000000000a2', 0);
  perform pg_temp.check('FC e: that visit still carries only the first fee',
    (select sum(amount) from public.balances where appointment_id = '49200000-0000-0000-0000-0000000000a2' and status = 'open') = 56.50);
  fee := public.mark_no_show('49200000-0000-0000-0000-0000000000a3');
  perform pg_temp.check('FC f: moved late, then a no-show: $56.50 more (' || fee || ')', fee = 56.50);
  select * into p from public.cancellation_preview('49200000-0000-0000-0000-0000000000a4');
  perform pg_temp.check('FC g: a visit with no earlier fee is unchanged: 100% = $113.00 (' || p.full_fee || ')', p.full_fee = 113.00);
end $$;
reset role;
do $$ declare body text; begin
  body := private.text_fill('cancelled', '49200000-0000-0000-0000-0000000000a2', '49200000-0000-0000-0000-0000000000c1');
  perform pg_temp.check('FC h: nothing more owed = the cancel text has no fee line', body is not null and body not ilike '%fee%');
end $$;
reset request.jwt.claim.sub;
