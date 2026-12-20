-- Tests: skin therapy and hydro ozone menu lines (Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('TM a: 18 therapy service rows plus the take-home kit, all dogs, staff-booked only, no client add-on mode',
  (select count(*) = 18 from public.services where menu_section = 'therapy' and name <> 'Take-Home Skin Kit')
  and (select base_price = 39.99 from public.services where name = 'Take-Home Skin Kit' and menu_section = 'therapy')
  and not exists (select 1 from public.services where menu_section = 'therapy'
                   and (species <> 'dog' or online_bookable or add_on_mode is not null or can_add_on or needs_consult)));
select pg_temp.check('TM b: prices match her $150/h layout (spot checks)',
  (select base_price = 143.99 from public.services where name = 'Hydro Ozone Therapy Bath, up to 30 lb')
  and (select base_price = 395.99 from public.services where name = 'Between-Groom Therapy Visit, over 50 lb')
  and (select base_price = 32.99 from public.services where name = 'Recovery Finish, up to 30 lb')
  and (select base_price = 75.99 from public.services where name = 'Extra Care, over 50 lb'));
set role anon;
create temp table tm_pl as select public.site_price_list() r;
reset role;
select pg_temp.check('TM c: the public menu lists all 19 with section = therapy, and the add-on count is unchanged',
  (select count(*) = 19 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' = 'therapy')
  and (select count(*) = 8 from tm_pl, jsonb_array_elements(r) e where (e ->> 'addOn')::boolean));
select pg_temp.check('TM d: nothing else gained a section',
  not exists (select 1 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' is not null and e ->> 'section' <> 'therapy'));
