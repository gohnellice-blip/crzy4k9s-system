-- Tests: skin therapy and hydro ozone menu lines (Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('TM a: therapy rows (9 on the menu plus the kit, 3 Recovery Finish staff-only), all dogs, staff-booked only, no client add-on mode',
  (select count(*) = 9 from public.services where menu_section = 'therapy' and name <> 'Take-Home Skin Kit')
  and (select base_price = 39.99 from public.services where name = 'Take-Home Skin Kit' and menu_section = 'therapy')
  and not exists (select 1 from public.services where name like any (array['Skin Therapy%','Hydro Ozone%','Recovery Finish%','Extra Care%','Between-Groom%','Take-Home Skin Kit'])
                   and (species <> 'dog' or online_bookable or add_on_mode is not null or can_add_on or needs_consult)));
select pg_temp.check('TM b: prices match her $150/h layout (spot checks)',
  (select base_price = 157.99 from public.services where name = 'Skin Therapy Bath, over 50 lb')
  and (select base_price = 395.99 and not active from public.services where name = 'Between-Groom Therapy Visit, over 50 lb')
  and (select base_price = 32.99 from public.services where name = 'Recovery Finish, up to 30 lb')
  and (select base_price = 75.99 and not active from public.services where name = 'Extra Care, over 50 lb'));
set role anon;
create temp table tm_pl as select public.site_price_list() r;
reset role;
select pg_temp.check('TM c: the public menu lists 10 with section = therapy, and the add-on count is unchanged',
  (select count(*) = 10 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' = 'therapy')
  and (select count(*) = 8 from tm_pl, jsonb_array_elements(r) e where (e ->> 'addOn')::boolean));
select pg_temp.check('TM d: nothing else gained a section',
  not exists (select 1 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' is not null and e ->> 'section' <> 'therapy'));
-- Dec 20 simpler menu (20261221005000)
create temp table tm_pl2 as select r from tm_pl;
select pg_temp.check('TM e: the menu shows 3 therapy lines in 3 bands plus the kit; visit and Extra Care are off; Recovery Finish is staff-only',
  (select count(*) = 10 from tm_pl2, jsonb_array_elements(r) e where e ->> 'section' = 'therapy')
  and not exists (select 1 from public.services where active and (name like 'Between-Groom Therapy Visit,%' or name like 'Extra Care,%'))
  and (select count(*) = 3 from public.services where active and name like 'Recovery Finish,%' and menu_section is null)
  and (select base_price = 143.99 from public.services where name = 'Skin Therapy Bath + Hydro Ozone, up to 30 lb')
  and (select base_price = 81.99 from public.services where name = 'Hydro Ozone Soak, up to 30 lb'));
