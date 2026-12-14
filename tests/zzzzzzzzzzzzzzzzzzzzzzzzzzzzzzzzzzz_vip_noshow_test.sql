-- Tests (Dec 6): VIP pass covers a same-day-reply no-show (once a year, instead of a late cancel); birthday photo + bandana.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000fe901', 'Wren', '905-555-0901', 'WRENWRENW9'),
  ('10000000-0000-0000-0000-0000000fe902', 'Ivy', '905-555-0902', 'IVYIVYIVY9');
insert into public.pets (id, client_id, name, species, birth_date) values
  ('20000000-0000-0000-0000-0000000fe901', '10000000-0000-0000-0000-0000000fe901', 'Bo', 'dog', ((now() at time zone 'America/Toronto')::date - interval '4 years')::date),
  ('20000000-0000-0000-0000-0000000fe902', '10000000-0000-0000-0000-0000000fe902', 'Mo', 'dog', null);
-- Wren: a VIP (6 on-time grooms). Ivy: 1 groom.
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
  select '10000000-0000-0000-0000-0000000fe901', now() - make_interval(days => 42 * n - 10), now() - make_interval(days => 42 * n - 10) + interval '1 hour', 'done', true
    from generate_series(1, 6) n returning id)
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select v.id, '20000000-0000-0000-0000-0000000fe901', s.id, s.name, 99 from v, public.services s where s.name = 'Full Service, up to 20 lb';
create temp table ns (who text, id uuid);
with v as (
  insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap) values
    ('10000000-0000-0000-0000-0000000fe901', now() - interval '3 hours', now() - interval '2 hours', 'booked', true),
    ('10000000-0000-0000-0000-0000000fe902', now() - interval '3 hours', now() - interval '2 hours', 'booked', true) returning id, client_id)
insert into ns select case when client_id = '10000000-0000-0000-0000-0000000fe901' then 'vip' else 'other' end, id from v;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select n.id, case when n.who = 'vip' then '20000000-0000-0000-0000-0000000fe901'::uuid else '20000000-0000-0000-0000-0000000fe902'::uuid end,
       s.id, s.name, 110 from ns n, public.services s where s.name = 'Full Service, up to 20 lb';
grant select on ns to authenticated;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff see the VIP pass is ready for a VIP, not for others',
  public.staff_vip_pass_ready((select id from ns where who = 'vip')) and not public.staff_vip_pass_ready((select id from ns where who = 'other')));
select pg_temp.check('staff see a VIP pet''s birthday, not done yet',
  (select r -> 'pets' -> 0 ->> 'birth_date' is not null and not (r -> 'pets' -> 0 ->> 'birthday_done')::boolean
     from (select public.staff_rewards('10000000-0000-0000-0000-0000000fe901') r) x));
select public.staff_vip_given('20000000-0000-0000-0000-0000000fe901', 'birthday', (select id from ns where who = 'vip'));
select pg_temp.check('after the birthday photo + bandana, it shows as done',
  (select (r -> 'pets' -> 0 ->> 'birthday_done')::boolean from (select public.staff_rewards('10000000-0000-0000-0000-0000000fe901') r) x));
do $$ begin
  perform public.mark_no_show((select id from ns where who = 'other'), true);
  raise notice 'FAIL a non-VIP can''t use the pass';
exception when others then raise notice 'PASS a non-VIP can''t use the pass';
end $$;
select public.mark_no_show((select id from ns where who = 'vip'), true);
select public.mark_no_show((select id from ns where who = 'other'), false);
reset role;
select pg_temp.check('VIP no-show with the pass: no fee owed, recorded as waived, visit cancelled (not a no-show)',
  exists (select 1 from public.balances where appointment_id = (select id from ns where who = 'vip') and status = 'waived' and reason like 'VIP life happens pass%')
  and not exists (select 1 from public.balances where appointment_id = (select id from ns where who = 'vip') and status = 'open')
  and (select status from public.appointments where id = (select id from ns where who = 'vip')) = 'cancelled');
select pg_temp.check('VIP no-show with the pass: streak kept, and the pass is used for the year',
  (select (r ->> 'member')::boolean and not (r ->> 'pass_ready')::boolean from (select private.client_rewards('10000000-0000-0000-0000-0000000fe901') r) x));
select pg_temp.check('everyone else: a no-show is the full fee',
  exists (select 1 from public.balances where appointment_id = (select id from ns where who = 'other') and kind = 'no_show_fee' and status = 'open' and amount = 124.30));
select pg_temp.check('115: the birthday photo + bandana is a quiet surprise (not listed); the pass wording stays; no birthday text',
  (select not exists (select 1 from jsonb_array_elements_text(value -> 'perks') t where t ilike '%bandana at their visit%')
          and not exists (select 1 from jsonb_array_elements_text(value -> 'perks') t where t like 'A birthday text%')
          and exists (select 1 from jsonb_array_elements_text(value -> 'perks') t where t like 'A "life happens" pass once a year: one late cancellation, or one missed appointment%')
     from public.app_settings where key = 'rewards'));
