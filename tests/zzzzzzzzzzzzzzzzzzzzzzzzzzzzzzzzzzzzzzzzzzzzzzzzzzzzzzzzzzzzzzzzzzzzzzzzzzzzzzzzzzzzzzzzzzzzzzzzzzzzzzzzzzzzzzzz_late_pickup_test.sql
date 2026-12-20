-- Tests: late pickup fee (pickup time from the ready text, reminder, fee at Cash out, waiving, cap).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('4a7e0000-0000-0000-0000-0000000000c1', 'TEST', 'Pickup', '+19055550193');
insert into public.pets (id, client_id, name, species) values ('4a7e0000-0000-0000-0000-0000000000d1', '4a7e0000-0000-0000-0000-0000000000c1', 'TEST Biscuit', 'dog');
-- a1: done 2 h ago, ready text sent 100 min ago -> due 40 min ago.   a2: booked end in 30 min, text now -> due = end + 60.
-- a3: text sent 4 h ago -> 3 h late (cap).   a4: Ready but no text.   a5: waived.   a6: picked up on time.   a7: Ready undone.
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap, ready_at) values
  ('4a7e0000-0000-0000-0000-0000000000a1', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '4 hours', now() - interval '2 hours', 'booked', 'staff', true, now() - interval '101 minutes'),
  ('4a7e0000-0000-0000-0000-0000000000a2', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '90 minutes', now() + interval '30 minutes', 'booked', 'staff', true, now() - interval '1 minute'),
  ('4a7e0000-0000-0000-0000-0000000000a3', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '7 hours', now() - interval '5 hours', 'booked', 'staff', true, now() - interval '241 minutes'),
  ('4a7e0000-0000-0000-0000-0000000000a4', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '7 hours', now() - interval '5 hours', 'booked', 'staff', true, now() - interval '5 hours'),
  ('4a7e0000-0000-0000-0000-0000000000a5', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '6 hours', now() - interval '4 hours', 'booked', 'staff', true, now() - interval '150 minutes'),
  ('4a7e0000-0000-0000-0000-0000000000a6', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '3 hours', now() - interval '1 hour', 'booked', 'staff', true, now() - interval '30 minutes'),
  ('4a7e0000-0000-0000-0000-0000000000a7', '4a7e0000-0000-0000-0000-0000000000c1', now() - interval '3 hours', now() - interval '1 hour', 'booked', 'staff', true, now() - interval '20 minutes');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a, '4a7e0000-0000-0000-0000-0000000000d1', 'Full Service', 100
  from unnest(array['4a7e0000-0000-0000-0000-0000000000a1', '4a7e0000-0000-0000-0000-0000000000a2', '4a7e0000-0000-0000-0000-0000000000a3',
                    '4a7e0000-0000-0000-0000-0000000000a4', '4a7e0000-0000-0000-0000-0000000000a5', '4a7e0000-0000-0000-0000-0000000000a6',
                    '4a7e0000-0000-0000-0000-0000000000a7']::uuid[]) a;
-- The ready texts go out (queued, then the sender marks them sent).
insert into public.messages (client_id, appointment_id, direction, phone, body, template, status)
select '4a7e0000-0000-0000-0000-0000000000c1', a, 'outgoing', '+19055550193', 'ready', 'ready', 'queued'
  from unnest(array['4a7e0000-0000-0000-0000-0000000000a1', '4a7e0000-0000-0000-0000-0000000000a2', '4a7e0000-0000-0000-0000-0000000000a3',
                    '4a7e0000-0000-0000-0000-0000000000a5', '4a7e0000-0000-0000-0000-0000000000a6', '4a7e0000-0000-0000-0000-0000000000a7']::uuid[]) a;
update public.messages set status = 'sent', sent_at = now() - interval '100 minutes' where appointment_id = '4a7e0000-0000-0000-0000-0000000000a1' and template = 'ready';
update public.messages set status = 'sent', sent_at = now() where appointment_id = '4a7e0000-0000-0000-0000-0000000000a2' and template = 'ready';
update public.messages set status = 'sent', sent_at = now() - interval '240 minutes' where appointment_id = '4a7e0000-0000-0000-0000-0000000000a3' and template = 'ready';
update public.messages set status = 'sent', sent_at = now() - interval '149 minutes' where appointment_id = '4a7e0000-0000-0000-0000-0000000000a5' and template = 'ready';
update public.messages set status = 'sent', sent_at = now() - interval '29 minutes' where appointment_id = '4a7e0000-0000-0000-0000-0000000000a6' and template = 'ready';
update public.messages set status = 'sent', sent_at = now() - interval '19 minutes' where appointment_id = '4a7e0000-0000-0000-0000-0000000000a7' and template = 'ready';
do $$ declare due timestamptz; e timestamptz; begin
  select pickup_due_at into due from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a1';
  perform pg_temp.check('LP1: pickup time = ready text + 1 hour (' || due || ')', abs(extract(epoch from due - (now() - interval '40 minutes'))) < 5);
  select pickup_due_at, ends_at into due, e from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a2';
  perform pg_temp.check('LP2: finished early = the hour starts at the booked end', due = e + interval '60 minutes');
  perform pg_temp.check('LP3: a reminder is lined up 15 min before the pickup time',
    exists (select 1 from public.messages where appointment_id = '4a7e0000-0000-0000-0000-0000000000a2' and template = 'pickup_reminder'
             and send_after >= due - interval '15 minutes' - interval '1 second'));
  perform pg_temp.check('LP4: no ready text = no pickup time',
    (select pickup_due_at from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a4') is null);
end $$;
-- Sending "ready" again never moves the pickup time.
insert into public.messages (client_id, appointment_id, direction, phone, body, template, status)
values ('4a7e0000-0000-0000-0000-0000000000c1', '4a7e0000-0000-0000-0000-0000000000a1', 'outgoing', '+19055550193', 'ready', 'ready', 'queued');
update public.messages set status = 'sent', sent_at = now() where appointment_id = '4a7e0000-0000-0000-0000-0000000000a1' and template = 'ready' and status = 'queued';
do $$ begin
  perform pg_temp.check('LP5: a second ready text keeps the first pickup time',
    abs(extract(epoch from (select pickup_due_at from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a1') - (now() - interval '40 minutes'))) < 5);
end $$;
-- Undo Ready: the pickup time clears and the reminder stops.
update public.messages set status = 'queued', error = null where appointment_id = '4a7e0000-0000-0000-0000-0000000000a7' and template = 'pickup_reminder';
update public.appointments set ready_at = null where id = '4a7e0000-0000-0000-0000-0000000000a7';
do $$ begin
  perform pg_temp.check('LP6: undoing Ready clears the pickup time',
    (select pickup_due_at from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a7') is null);
  perform pg_temp.check('LP7: ...and cancels the waiting reminder',
    not exists (select 1 from public.messages where appointment_id = '4a7e0000-0000-0000-0000-0000000000a7' and template = 'pickup_reminder' and status = 'queued'));
end $$;
update public.messages set status = 'queued', error = null where appointment_id = '4a7e0000-0000-0000-0000-0000000000a1' and template = 'pickup_reminder';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare d jsonb; fid uuid; fid2 uuid; begin
  d := public.staff_late_pickup_check('4a7e0000-0000-0000-0000-0000000000a1', now());
  perform pg_temp.check('LP8: 40 min late = 2 half hours = $40 + HST = $45.20 (' || (d ->> 'why') || ')',
    (d ->> 'late')::boolean and (d ->> 'blocks')::int = 2 and (d ->> 'fee')::numeric = 45.20);
  fid := public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a1', now());
  perform pg_temp.check('LP9: Cash out records an open late pickup fee of $45.20',
    (select amount from public.balances where id = fid and kind = 'late_pickup_fee' and status = 'open') = 45.20);
  fid2 := public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a1', now());
  perform pg_temp.check('LP10: doing it twice never adds a second fee', fid2 = fid
    and (select count(*) from public.balances where appointment_id = '4a7e0000-0000-0000-0000-0000000000a1' and kind = 'late_pickup_fee') = 1);
  perform pg_temp.check('LP11: the pickup time is saved',
    (select picked_up_at from public.appointments where id = '4a7e0000-0000-0000-0000-0000000000a1') is not null);
  d := public.staff_late_pickup_check('4a7e0000-0000-0000-0000-0000000000a3', now());
  perform pg_temp.check('LP12: 3 hours late stops at the cap: $60 + HST = $67.80 (' || (d ->> 'why') || ')',
    (d ->> 'fee')::numeric = 67.80 and (d ->> 'capped')::boolean);
  d := public.staff_late_pickup_check('4a7e0000-0000-0000-0000-0000000000a4', now());
  fid := public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a4', now());
  perform pg_temp.check('LP13: no ready text = never a fee', not (d ->> 'late')::boolean and fid is null
    and not exists (select 1 from public.balances where appointment_id = '4a7e0000-0000-0000-0000-0000000000a4'));
  fid := public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a5', now(), 'Vet emergency on the way');
  perform pg_temp.check('LP14: "No fee this time" keeps it as waived with the reason', fid is null
    and exists (select 1 from public.balances where appointment_id = '4a7e0000-0000-0000-0000-0000000000a5' and kind = 'late_pickup_fee'
                 and status = 'waived' and reason like 'No fee this time: Vet emergency on the way%'));
  fid := public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a6', now());
  perform pg_temp.check('LP15: picked up within the hour = no fee', fid is null
    and not exists (select 1 from public.balances where appointment_id = '4a7e0000-0000-0000-0000-0000000000a6'));
  perform pg_temp.check('LP16: Reports count the late pickup fee on its own line',
    (public.staff_late_pickup_summary(current_date - 1, current_date + 1) ->> 'count')::int >= 1);
end $$;
do $$ begin
  perform public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a6', now() - interval '2 hours');
  perform pg_temp.check('LP17: a pickup time before Ready is refused', false);
exception when others then perform pg_temp.check('LP17: a pickup time before Ready is refused', sqlerrm = 'pickup_before_ready');
end $$;
do $$ begin
  perform public.staff_late_pickup_fee('4a7e0000-0000-0000-0000-0000000000a6', now() + interval '3 hours');
  perform pg_temp.check('LP17b: a pickup time later than now is refused (Dec 20)', false);
exception when others then perform pg_temp.check('LP17b: a pickup time later than now is refused (Dec 20)', sqlerrm = 'pickup_in_future');
end $$;
reset role;
do $$ declare body text; begin
  perform pg_temp.check('LP18: picking up cancels the waiting reminder',
    not exists (select 1 from public.messages where appointment_id = '4a7e0000-0000-0000-0000-0000000000a1' and template = 'pickup_reminder' and status = 'queued'));
  perform pg_temp.check('LP19: the client sees it as "Late pickup fee"',
    private.open_fees('4a7e0000-0000-0000-0000-0000000000c1') @> '[{"what": "Late pickup fee"}]'::jsonb);
  body := private.text_fill('pickup_reminder', '4a7e0000-0000-0000-0000-0000000000a2', '4a7e0000-0000-0000-0000-0000000000c1');
  perform pg_temp.check('LP20: the reminder names the pickup time and the fee (' || body || ')',
    body like '%Pickup is by %:%m. After that, a late pickup fee of $20 + HST applies%' and body not like '%{%');
  body := private.text_fill('ready', '4a7e0000-0000-0000-0000-0000000000a2', '4a7e0000-0000-0000-0000-0000000000c1');
  perform pg_temp.check('LP21: the ready text asks for pickup by a time and to ring the bell (' || body || ')',
    body like '%Please pick up by %:%m at 45 Grist Mill Rd, Unit 11, and ring the bell when you arrive.%' and body not like '%{%');
  perform pg_temp.check('LP23: the late pickup fee is not counted in the per-visit cancel fee cap',
    (private.fee_decision('4a7e0000-0000-0000-0000-0000000000a1', 'no_show') ->> 'full_fee')::numeric = 113.00);
end $$;
reset request.jwt.claim.sub;
