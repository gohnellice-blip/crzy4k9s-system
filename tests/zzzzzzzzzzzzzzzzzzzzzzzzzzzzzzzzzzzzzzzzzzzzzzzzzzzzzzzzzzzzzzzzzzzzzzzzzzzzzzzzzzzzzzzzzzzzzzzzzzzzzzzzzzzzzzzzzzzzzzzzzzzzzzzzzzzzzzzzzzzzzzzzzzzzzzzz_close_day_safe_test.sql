-- Tests: closing a day safely (whole salon or one groomer). Pets already with us are never cancelled.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  begin execute stmt; raise notice 'FAIL %', label;
  exception when others then raise notice 'PASS %', label; end;
end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000e', 'e@example.ca'), ('00000000-0000-0000-0000-00000000000a', 'a@example.ca')
on conflict (id) do nothing;
insert into public.staff (id, display_name, role, receives_requests) values
  ('00000000-0000-0000-0000-00000000000e', 'Ellice', 'owner', true), ('00000000-0000-0000-0000-00000000000a', 'Shauntra', 'groomer', false)
on conflict (id) do nothing;
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000cd001', 'Ava', 'Test', '905-555-0191', true, 'CLOSEDAY01'),
  ('10000000-0000-0000-0000-0000000cd002', 'Bo', 'Test', '905-555-0192', true, 'CLOSEDAY02');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000cd001', '10000000-0000-0000-0000-0000000cd001', 'Dot', 'dog'),
  ('20000000-0000-0000-0000-0000000cd002', '10000000-0000-0000-0000-0000000cd002', 'Kit', 'cat');
-- A day 3 days out keeps "later than now" simple; one visit is made to look like it already started.
create temp table d as select ((now() + interval '3 days') at time zone 'America/Toronto')::date as day;
grant all on d to authenticated;
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, arrived_at, created_at)
select v.id::uuid, v.c::uuid, (d.day + v.t)::timestamp at time zone 'America/Toronto',
       (d.day + v.t + interval '1 hour')::timestamp at time zone 'America/Toronto', 'booked',
       case when v.here then (d.day + v.t)::timestamp at time zone 'America/Toronto' end, now() - interval '9 days'
  from d, (values
    ('30000000-0000-0000-0000-0000000cd001', '10000000-0000-0000-0000-0000000cd001', time '10:00', true),   -- Ellice, checked in
    ('30000000-0000-0000-0000-0000000cd002', '10000000-0000-0000-0000-0000000cd001', time '13:00', false),  -- Ellice
    ('30000000-0000-0000-0000-0000000cd003', '10000000-0000-0000-0000-0000000cd002', time '11:00', false),  -- Shauntra
    ('30000000-0000-0000-0000-0000000cd004', '10000000-0000-0000-0000-0000000cd002', time '14:00', false)   -- both
  ) v(id, c, t, here);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a, p::uuid, 'Groom', 80 from (values
  ('30000000-0000-0000-0000-0000000cd001'::uuid, '20000000-0000-0000-0000-0000000cd001'),
  ('30000000-0000-0000-0000-0000000cd002'::uuid, '20000000-0000-0000-0000-0000000cd001'),
  ('30000000-0000-0000-0000-0000000cd003'::uuid, '20000000-0000-0000-0000-0000000cd002'),
  ('30000000-0000-0000-0000-0000000cd004'::uuid, '20000000-0000-0000-0000-0000000cd002')) x(a, p);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-0000000cd001', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-0000000cd002', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-0000000cd003', '00000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-0000000cd004', '00000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-0000000cd004', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;

create temp table r (k text, v jsonb);
grant all on r to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
insert into r select 'all', public.staff_close_day_preview((select day from d));
insert into r select 'shauntra', public.staff_close_day_preview((select day from d), '00000000-0000-0000-0000-00000000000a');
reset role;

select pg_temp.check('preview: lists all 4 visits that day, in time order',
  (select count(*) from r, jsonb_array_elements(v) e where k = 'all' and e->>'id' like '30000000-0000-0000-0000-0000000cd00%') = 4
  and (select e->>'id' from r, jsonb_array_elements(v) with ordinality x(e, n) where k = 'all' and e->>'id' like '30000000-0000-0000-0000-0000000cd00%' order by n limit 1) = '30000000-0000-0000-0000-0000000cd001');
select pg_temp.check('preview: a checked-in pet is marked in the salon, can''t be closed and isn''t ticked',
  (select e from r, jsonb_array_elements(v) e where k = 'all' and e->>'id' = '30000000-0000-0000-0000-0000000cd001')
    @> '{"in_salon": true, "can_close": false, "suggested": false}');
select pg_temp.check('preview, one groomer: only her visits, and a shared visit shows unticked',
  (select count(*) from r, jsonb_array_elements(v) e where k = 'shauntra' and e->>'id' like '30000000-0000-0000-0000-0000000cd00%') = 2
  and (select e from r, jsonb_array_elements(v) e where k = 'shauntra' and e->>'id' = '30000000-0000-0000-0000-0000000cd003') @> '{"suggested": true}'
  and (select e from r, jsonb_array_elements(v) e where k = 'shauntra' and e->>'id' = '30000000-0000-0000-0000-0000000cd004') @> '{"suggested": false, "shared": true}');

-- One groomer closes her day: only her own visit (the shared one left unticked).
set role authenticated;
select public.staff_close_day((select day from d), 'Shauntra is unwell', '00000000-0000-0000-0000-00000000000a',
  array['30000000-0000-0000-0000-0000000cd003']::uuid[]);
reset role;
select pg_temp.check('one groomer: her ticked visit is cancelled as a salon cancel, no fee, "closed" text',
  (select status = 'cancelled' and cancel_reason = 'Salon closed: Shauntra is unwell' from public.appointments where id = '30000000-0000-0000-0000-0000000cd003')
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000cd003' and template = 'closed')
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000cd003' and status <> 'waived'));
select pg_temp.check('one groomer: the shared visit and the other groomer''s visits stay booked',
  (select count(*) from public.appointments where id in ('30000000-0000-0000-0000-0000000cd001', '30000000-0000-0000-0000-0000000cd002',
     '30000000-0000-0000-0000-0000000cd004') and status = 'booked') = 3);
select pg_temp.check('one groomer: the rest of her day is blocked (no online bookings), the other groomer''s isn''t',
  exists (select 1 from public.time_off where staff_id = '00000000-0000-0000-0000-00000000000a' and reason = 'Closed: Shauntra is unwell')
  and not exists (select 1 from public.time_off where staff_id = '00000000-0000-0000-0000-00000000000e' and reason = 'Closed: Shauntra is unwell'));
select pg_temp.check('one groomer: it never counts against the client',
  (select salon_asked from public.visit_changes where appointment_id = '30000000-0000-0000-0000-0000000cd003' and kind = 'cancelled'));

-- Ticking a checked-in pet is refused, and nothing is cancelled.
set role authenticated;
select pg_temp.refused('a ticked visit that already checked in is refused',
  $$select public.staff_close_day((select day from d), 'snowstorm', null,
      array['30000000-0000-0000-0000-0000000cd001', '30000000-0000-0000-0000-0000000cd002']::uuid[])$$);
reset role;
select pg_temp.check('after the refusal nothing changed',
  (select count(*) from public.appointments where id in ('30000000-0000-0000-0000-0000000cd001', '30000000-0000-0000-0000-0000000cd002') and status = 'booked') = 2);

-- Whole salon, old style (no list): the checked-in pet is skipped, everything else closes.
set role authenticated;
select public.staff_close_day((select day from d), 'snowstorm');
reset role;
select pg_temp.check('whole salon: the checked-in pet is never cancelled and gets no text',
  (select status from public.appointments where id = '30000000-0000-0000-0000-0000000cd001') = 'booked'
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000cd001' and template = 'closed'));
select pg_temp.check('whole salon: the other visits are cancelled and texted',
  (select count(*) from public.appointments where id in ('30000000-0000-0000-0000-0000000cd002', '30000000-0000-0000-0000-0000000cd004') and status = 'cancelled') = 2
  and (select count(*) from public.messages where appointment_id in ('30000000-0000-0000-0000-0000000cd002', '30000000-0000-0000-0000-0000000cd004') and template = 'closed') = 2);
select pg_temp.check('whole salon: the open groomer''s day is blocked too (the one already closed keeps her block)',
  exists (select 1 from public.time_off where staff_id = '00000000-0000-0000-0000-00000000000e' and reason = 'Closed: snowstorm'));
set role anon;
select pg_temp.refused('visitors can''t close a day', $$select public.staff_close_day(current_date, 'x')$$);
reset role;
