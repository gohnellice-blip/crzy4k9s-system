-- Tests: clients can move next year's visits online (Fable round 3, H1, Dec 20). Uses the year the publish test published.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table ym (k text, v jsonb); grant all on ym to anon, authenticated;
insert into ym select 'appt', to_jsonb(a.id) from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
 where dv.client_id = '10000000-0000-0000-0000-0000000034f1' and a.status = 'booked' and a.starts_at > now() + interval '70 days'
 order by a.starts_at limit 1;
select pg_temp.check('YM1: a published visit far ahead may be moved to a week past its planned date; other visits keep 60 days',
  private.move_last_day((select (v #>> '{}')::uuid from ym where k = 'appt'))
    = (select private.local_date(starts_at) + 7 from public.appointments where id = (select (v #>> '{}')::uuid from ym where k = 'appt'))
  and private.move_last_day(null) = private.local_date(now()) + 60);
select pg_temp.check('YM2: year_service matches a menu name for the pet''s species only',
  private.year_service('20000000-0000-0000-0000-0000000034f1', 'Haircut Coat, up to 20 lb') is not null
  and private.year_service('20000000-0000-0000-0000-0000000034f1', 'Long Haired Feline Full Service') is null
  and private.year_service('20000000-0000-0000-0000-0000000034f1', 'Small Full Service Grooming') is null);
-- Give that visit a menu service (as publishing now does when the name is on the menu).
do $$ begin perform set_config('app.no_texts', 'on', true);
  update public.appointment_items set description = 'Haircut Coat, up to 20 lb', service_id = private.year_service(pet_id, 'Haircut Coat, up to 20 lb')
   where appointment_id = (select (v #>> '{}')::uuid from ym where k = 'appt');
  perform set_config('app.no_texts', '', true); end $$;
set role anon;
insert into ym select 'opts', public.site_move_options('YEARPUB001', (select (v #>> '{}')::uuid from ym where k = 'appt'));
reset role;
select pg_temp.check('YM3: Move opens on the visit''s own week and allows a week past it',
  (select (v ->> 'ok')::boolean and (v ->> 'windowFrom')::date = (select private.local_date(starts_at) - 7 from public.appointments where id = (select (v2 #>> '{}')::uuid from ym y2(k2, v2) where k2 = 'appt'))
          and (v ->> 'lastDay')::date > private.local_date(now()) + 60 from ym where k = 'opts'));
do $$ begin perform set_config('app.no_texts', 'on', true);
  insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
  select (v #>> '{}')::uuid, '20000000-0000-0000-0000-0000000034f1', 'Nail Trim, single', 20 from ym where k = 'appt';
  perform set_config('app.no_texts', '', true); end $$;
set role anon;
insert into ym select 'multi', public.site_move_options('YEARPUB001', (select (v #>> '{}')::uuid from ym where k = 'appt'));
reset role;
select pg_temp.check('YM4: a visit with more than one service can be moved online too (Dec 29), with every line named',
  (select (v ->> 'ok')::boolean and jsonb_array_length(v -> 'lines') = 2 from ym where k = 'multi'));
-- YM5: while publishing, the kept-price and program-price triggers keep the visit's own price.
do $$ declare ap uuid := (select (v #>> '{}')::uuid from ym where k = 'appt'); begin
  perform set_config('app.no_texts', 'on', true);
  insert into public.pet_kept_prices (pet_id, kind, price) values ('20000000-0000-0000-0000-0000000034f1', 'groom', 95) on conflict (pet_id, kind) do update set price = 95;
  perform set_config('crzy.year_publish', 'on', true);
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
  values (ap, '20000000-0000-0000-0000-0000000034f1', private.year_service('20000000-0000-0000-0000-0000000034f1', 'Haircut Coat, up to 20 lb'), 'YM5 line', 95);
  perform set_config('crzy.year_publish', '', true);
  perform set_config('app.no_texts', '', true);
end $$;
select pg_temp.check('YM5: a far-off published visit keeps its price (not Catch-up/Reset for being months away)',
  (select quoted_price = 95 from public.appointment_items where description = 'YM5 line'));
