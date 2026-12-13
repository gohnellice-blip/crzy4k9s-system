-- Tests: the Blocked list (paste-in 102).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000102a01', 'TEST Blocky', '905-555-1021', 'b@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'BLOCKY1021'),
  ('10000000-0000-0000-0000-000000102a02', 'TEST Missy', '905-555-1022', 'm@x.ca', '2 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'BLOCKY1022');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000102a01', '10000000-0000-0000-0000-000000102a01', 'Blocky', 'dog', 'Shih Tzu', 18, '5 years', 'full'),
  ('20000000-0000-0000-0000-000000102a02', '10000000-0000-0000-0000-000000102a02', 'Missy', 'dog', 'Shih Tzu', 18, '5 years', 'full');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where client_id::text like '10000000-0000-0000-0000-000000102a0_';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select id, private.current_policy_version(), private.required_policies(), 'Test', true from public.clients where id::text like '10000000-0000-0000-0000-000000102a0_';
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000102b01', '10000000-0000-0000-0000-000000102a01', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', true),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', now() - interval '60 days', now() - interval '60 days' + interval '1 hour', 'no_show', true);
set session_replication_role = origin;
-- Missy: 1 no-show + 2 late changes + 1 move 3 days ahead (doesn't count) + 1 salon-asked (doesn't count) + 1 old DaySmart (doesn't count)
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source, salon_asked) values
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'no_show', now() - interval '60 days', null, 'staff', false),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'cancelled', now() - interval '40 days', 20, 'client', false),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'moved', now() - interval '30 days', 30, 'client', false),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'moved', now() - interval '20 days', 72, 'client', false),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'cancelled', now() - interval '10 days', 5, 'staff', true),
  ('30000000-0000-0000-0000-000000102b02', '10000000-0000-0000-0000-000000102a02', 'cancelled', now() - interval '10 days', 5, 'daysmart', false);

select pg_temp.check('102a: missed visits count no-shows + late cancels/moves only (1 + 2 = 3)',
  private.missed_visits('10000000-0000-0000-0000-000000102a02') = '{"no_shows": 1, "late": 2, "total": 3}'::jsonb);
select pg_temp.check('102b: not blocked = booking options work',
  (public.site_booking_options('BLOCKY1021') ->> 'ok')::boolean);

-- Clients can't block, and staff need a reason.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
create temp table t102 (label text, ok boolean);
grant all on t102 to authenticated;
do $$ begin
  begin perform public.staff_block_client('10000000-0000-0000-0000-000000102a01', '  '); insert into t102 values ('c', false);
  exception when others then insert into t102 values ('c', sqlerrm = 'reason_needed'); end;
end $$;
select pg_temp.check('102c: blocking needs a private reason', (select ok from t102 where label = 'c'));
create temp table r102 as select public.staff_block_client('10000000-0000-0000-0000-000000102a01', 'Test: rude to staff') as r;
select pg_temp.check('102d: blocking says how many visits are still booked (1), and they stay booked',
  (select (r ->> 'upcoming')::int = 1 from r102)
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-000000102b01'));
create temp table l102 as select public.staff_blocked_list() as l;
select pg_temp.check('102e: the Blocked list shows the client with the reason, and Missy is on "To review"',
  (select l -> 'blocked' @> '[{"name": "TEST Blocky", "reason": "Test: rude to staff", "upcoming": 1}]'::jsonb
      and l -> 'review' @> '[{"name": "TEST Missy"}]'::jsonb from l102));
reset role;
reset request.jwt.claim.sub;

-- What the client sees.
set role anon;
select pg_temp.check('102f: a blocked client gets "blocked" on the booking screen (no reason given)',
  public.site_booking_options('BLOCKY1021') = '{"ok": false, "error": "blocked"}'::jsonb);
select pg_temp.check('102g: booking directly is refused too',
  public.site_book('{"code": "BLOCKY1021", "pet": "20000000-0000-0000-0000-000000102a01", "service": "00000000-0000-0000-0000-000000000000", "start": "2031-05-12T10:00"}') ->> 'error' = 'blocked');
reset role;
select pg_temp.check('102h: clients can''t read the reasons',
  not has_table_privilege('anon', 'public.client_blocks', 'select'));

-- Unblock: booking works again, and both steps are in the record.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_unblock_client('10000000-0000-0000-0000-000000102a01', 'Test: talked it through');
create temp table s102 as select public.staff_block_status('10000000-0000-0000-0000-000000102a01') as s;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('102i: unblocked: the record keeps both steps, newest first',
  (select s ->> 'blocked_at' is null and jsonb_array_length(s -> 'history') = 2
          and s -> 'history' -> 0 ->> 'action' = 'unblock' and s -> 'history' -> 1 ->> 'reason' = 'Test: rude to staff' from s102));
set role anon;
select pg_temp.check('102j: booking options work again after unblocking',
  (public.site_booking_options('BLOCKY1021') ->> 'ok')::boolean);
reset role;
