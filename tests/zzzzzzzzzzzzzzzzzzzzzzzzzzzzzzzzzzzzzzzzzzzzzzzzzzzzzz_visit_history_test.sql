-- Tests: visit history (paste-in 92).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day('2031-05-14');
reset request.jwt.claim.sub;
create temp table vh as
  select a.id, a.client_id, a.starts_at from public.appointment_staff ast
    join public.appointments a on a.id = ast.appointment_id
   where ast.staff_id = '00000000-0000-0000-0000-00000000000e' and a.status = 'booked'
     and not exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id <> ast.staff_id)
     and (a.starts_at at time zone 'America/Toronto')::date = '2031-05-14' order by a.starts_at limit 2;
grant select on vh to authenticated, anon;
select pg_temp.check('92 set-up: two booked visits on the test day', (select count(*) = 2 from vh));

-- A staff move is written down with old + new time, notice and who.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare t timestamptz := (select min(staff_move_times) from public.staff_move_times((select id from vh order by starts_at limit 1), '2031-05-14', true)); begin
  perform set_config('crzy.skip_rules', 'on', true);
  perform public.move_appointment_anyway((select id from vh order by starts_at limit 1), t);
end $$;
select pg_temp.check('92a: a move by staff is recorded with old and new time',
  exists (select 1 from public.visit_changes c, vh where c.appointment_id = vh.id and c.kind = 'moved'
           and c.old_starts_at = vh.starts_at and c.new_starts_at <> vh.starts_at and c.source = 'staff'
           and c.by_staff = '00000000-0000-0000-0000-00000000000e' and c.notice_hours > 48));
-- Cancel through the normal cancel: recorded with notice and the fee line.
do $$ declare p record; a uuid := (select id from vh order by starts_at desc limit 1); begin
  select * into p from public.cancellation_preview(a);
  perform public.cancel_appointment(a, p.fee_amount, 'Test cancel', null);
end $$;
select pg_temp.check('92b: a cancel is recorded with its notice hours',
  exists (select 1 from public.visit_changes c where c.appointment_id = (select id from vh order by starts_at desc limit 1)
           and c.kind = 'cancelled' and c.notice_hours > 48 and c.reason = 'Test cancel' and not c.salon_asked));
select pg_temp.check('92c: staff can read the history', (select count(*) >= 2 from public.visit_changes where appointment_id in (select id from vh)));
create temp table vh_mv as select id from public.visit_changes
 where appointment_id = (select id from vh order by starts_at limit 1) and kind = 'moved' limit 1;
select public.staff_change_ours((select id from vh_mv), true);
select pg_temp.check('92d: "We asked for this" can be set',
  (select salon_asked from public.visit_changes where id = (select id from vh_mv)));
select public.staff_change_ours((select id from vh_mv), false);
select pg_temp.check('92d2: … and cleared', not (select salon_asked from public.visit_changes where id = (select id from vh_mv)));
reset role;
reset request.jwt.claim.sub;

-- A late-cancellation fee shows up in the visit's history.
insert into public.balances (client_id, appointment_id, kind, amount, status, reason)
select client_id, id, 'cancellation_fee', 12.5, 'open', 'Test fee' from vh order by starts_at desc limit 1;
select pg_temp.check('92e: a fee is recorded on the visit',
  exists (select 1 from public.visit_changes where appointment_id = (select id from vh order by starts_at desc limit 1)
           and kind = 'fee' and fee_kind = 'cancellation_fee' and fee_amount = 12.5 and fee_status = 'open'));

-- A DaySmart refresh is marked as such (its timing isn't a client's notice).
begin;
set local app.no_texts = 'on';
update public.appointments set starts_at = starts_at + interval '15 minutes', ends_at = ends_at + interval '15 minutes'
 where id = (select id from vh order by starts_at limit 1);
commit;
select pg_temp.check('92f: a DaySmart refresh is recorded as daysmart',
  exists (select 1 from public.visit_changes where appointment_id = (select id from vh order by starts_at limit 1) and kind = 'moved' and source = 'daysmart'));

-- The salon's own cancellations never count against the client.
update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Salon closed (test)'
 where id = (select id from vh order by starts_at limit 1);
select pg_temp.check('92g: "Salon closed" cancels are marked as the salon''s',
  (select salon_asked from public.visit_changes where appointment_id = (select id from vh order by starts_at limit 1) and kind = 'cancelled'));

-- Clients and visitors can't read anyone's history.
set role anon;
do $$ begin perform count(*) from public.visit_changes; raise notice 'FAIL 92h: visitors cannot read visit history';
exception when others then raise notice 'PASS 92h: visitors cannot read visit history'; end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '10000000-0000-0000-0000-00000000dead';
select pg_temp.check('92i: a signed-in client sees no history rows', (select count(*) = 0 from public.visit_changes));
do $$ begin perform public.staff_change_ours(gen_random_uuid(), true); raise notice 'FAIL 92j: clients cannot mark changes';
exception when others then raise notice 'PASS 92j: clients cannot mark changes'; end $$;
reset request.jwt.claim.sub;
reset role;
