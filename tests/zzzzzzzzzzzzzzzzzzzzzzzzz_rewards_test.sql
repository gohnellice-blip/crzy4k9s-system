-- Tests: rewards status (6 kept on-time visits in a row; a no-show or a late visit resets).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ab001', 'Opal', 'Reed', '905-555-0701', 'OPALREEDO2'),
  ('10000000-0000-0000-0000-0000000ab002', 'Hal', 'Stone', '905-555-0702', 'HALSTONEH2');
-- Opal: 7 visits every 6 weeks, all on time
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap)
select '10000000-0000-0000-0000-0000000ab001', now() - make_interval(days => 42 * n), now() - make_interval(days => 42 * n) + interval '1 hour', 'done', 'staff', true
  from generate_series(1, 7) n;
-- Hal: 3 recent on-time visits, then (older) a visit 10 weeks before those, then a no-show before that
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('10000000-0000-0000-0000-0000000ab002', now() - interval '10 days', now() - interval '10 days' + interval '1 hour', 'done', 'staff', true),
  ('10000000-0000-0000-0000-0000000ab002', now() - interval '52 days', now() - interval '52 days' + interval '1 hour', 'done', 'staff', true),
  ('10000000-0000-0000-0000-0000000ab002', now() - interval '94 days', now() - interval '94 days' + interval '1 hour', 'done', 'staff', true),
  ('10000000-0000-0000-0000-0000000ab002', now() - interval '164 days', now() - interval '164 days' + interval '1 hour', 'done', 'staff', true);

set role anon;
select pg_temp.check('6+ kept on-time visits in a row = member, with the perks to show',
  (select (r ->> 'member')::boolean and (r ->> 'kept')::int = 7 and jsonb_array_length(r -> 'perks') = 10 and r ->> 'name' = 'VIP: Very Important Pets'
     from (select public.site_rewards('OPALREEDO2') r) x));
select pg_temp.check('a visit more than a week late resets the count (it does not count itself)',
  (select (r ->> 'kept')::int = 2 and (r ->> 'to_go')::int = 4 and r ->> 'reset_by' = 'late' and not (r ->> 'member')::boolean
     from (select public.site_rewards('HALSTONEH2') r) x));
reset role;
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('10000000-0000-0000-0000-0000000ab001', now() - interval '5 days', now() - interval '5 days' + interval '1 hour', 'no_show', 'staff', true);
set role anon;
select pg_temp.check('a no-show resets the count to zero',
  (select (r ->> 'kept')::int = 0 and r ->> 'reset_by' = 'no_show' from (select public.site_rewards('OPALREEDO2') r) x));
reset role;
