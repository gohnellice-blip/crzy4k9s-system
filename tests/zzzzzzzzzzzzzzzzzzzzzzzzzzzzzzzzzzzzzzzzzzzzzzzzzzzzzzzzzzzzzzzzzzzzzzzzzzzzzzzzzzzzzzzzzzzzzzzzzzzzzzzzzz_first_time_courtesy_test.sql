-- Tests: the one-time courtesy for a first short-notice change in 12 months.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values
  ('49300000-0000-0000-0000-0000000000c1', 'TEST', 'Loyal', '+19055550193'),
  ('49300000-0000-0000-0000-0000000000c2', 'TEST', 'Brandnew', '+19055550194');
insert into public.pets (id, client_id, name, species) values
  ('49300000-0000-0000-0000-0000000000d1', '49300000-0000-0000-0000-0000000000c1', 'TEST Fern', 'dog'),
  ('49300000-0000-0000-0000-0000000000d2', '49300000-0000-0000-0000-0000000000c2', 'TEST Moss', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('49300000-0000-0000-0000-0000000000a0', '49300000-0000-0000-0000-0000000000c1', now() - interval '40 days', now() - interval '40 days' + interval '2 hours', 'done', 'staff', true),
  ('49300000-0000-0000-0000-0000000000a1', '49300000-0000-0000-0000-0000000000c1', now() + interval '10 hours', now() + interval '12 hours', 'booked', 'staff', true),
  ('49300000-0000-0000-0000-0000000000a2', '49300000-0000-0000-0000-0000000000c1', now() + interval '30 hours', now() + interval '32 hours', 'booked', 'staff', true),
  ('49300000-0000-0000-0000-0000000000a3', '49300000-0000-0000-0000-0000000000c2', now() + interval '10 hours', now() + interval '12 hours', 'booked', 'staff', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('49300000-0000-0000-0000-0000000000a0', '49300000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49300000-0000-0000-0000-0000000000a1', '49300000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49300000-0000-0000-0000-0000000000a2', '49300000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49300000-0000-0000-0000-0000000000a3', '49300000-0000-0000-0000-0000000000d2', 'Full Service', 100);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare p record; fee numeric; begin
  select * into p from public.cancellation_preview('49300000-0000-0000-0000-0000000000a3');
  perform pg_temp.check('CT a: a client with no finished visit yet gets no courtesy (' || p.fee_amount || ')', p.fee_amount = 113.00);
  select * into p from public.cancellation_preview('49300000-0000-0000-0000-0000000000a1');
  perform pg_temp.check('CT b: clean history, first late cancel: $0, and the reason says why (' || p.reason || ')',
    p.fee_amount = 0 and p.full_fee = 113.00 and p.reason like '%one-time courtesy, $0.');
  fee := public.cancel_appointment('49300000-0000-0000-0000-0000000000a1', 0);
  perform pg_temp.check('CT c: saved as a waived fee marked as the courtesy, nothing owing',
    fee = 0 and exists (select 1 from public.balances where appointment_id = '49300000-0000-0000-0000-0000000000a1' and status = 'waived' and amount = 113.00 and reason like 'One-time courtesy:%')
    and not exists (select 1 from public.balances where appointment_id = '49300000-0000-0000-0000-0000000000a1' and status = 'open'));
  select * into p from public.cancellation_preview('49300000-0000-0000-0000-0000000000a2');
  perform pg_temp.check('CT d: the next short-notice cancel inside 12 months carries the full fee: 50% = $56.50 (' || p.fee_amount || ')', p.fee_amount = 56.50);
end $$;
reset role;
do $$ declare body text; begin
  select m.body into body from public.messages m where m.appointment_id = '49300000-0000-0000-0000-0000000000a1' and m.template = 'cancelled' order by m.created_at desc limit 1;
  body := coalesce(body, private.text_fill('cancelled', '49300000-0000-0000-0000-0000000000a1', '49300000-0000-0000-0000-0000000000c1'));
  perform pg_temp.check('CT e: the cancel text says it is a one-time courtesy', body like '%As a one-time courtesy, the late-cancellation fee is waived this time.%');
  perform pg_temp.check('CT f: the courtesy does not count toward "end of day times only"',
    (private.missed_visits('49300000-0000-0000-0000-0000000000c1') ->> 'total')::int = 0);
end $$;
reset request.jwt.claim.sub;
