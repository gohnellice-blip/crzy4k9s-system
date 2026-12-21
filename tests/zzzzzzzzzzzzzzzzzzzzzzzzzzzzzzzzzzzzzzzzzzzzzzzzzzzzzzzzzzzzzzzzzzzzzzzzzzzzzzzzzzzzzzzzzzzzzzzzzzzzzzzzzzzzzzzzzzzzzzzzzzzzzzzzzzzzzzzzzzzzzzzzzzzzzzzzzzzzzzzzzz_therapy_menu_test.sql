-- Tests: skin therapy and hydro ozone menu lines (Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('TM a: therapy rows (12 on the menu plus the kit), all dogs, staff-booked only, no client add-on mode',
  (select count(*) = 12 from public.services where menu_section = 'therapy' and name <> 'Take-Home Skin Kit')
  and (select base_price = 39.99 from public.services where name = 'Take-Home Skin Kit' and menu_section = 'therapy')
  and not exists (select 1 from public.services where name like any (array['Skin Therapy%','Hydro Ozone%','Recovery Finish%','Extra Care%','Between-Groom%','Skin Therapy Visit%','Take-Home Skin Kit'])
                   and (species <> 'dog' or online_bookable or add_on_mode is not null or can_add_on or needs_consult)));
select pg_temp.check('TM b: prices match her $150/h layout (spot checks)',
  (select base_price = 233.99 from public.services where name = 'Skin Therapy Bath, over 50 lb')
  and (select base_price = 471.99 and active from public.services where name = 'Skin Therapy Visit (no haircut), over 50 lb')
  and (select base_price = 32.99 and not active from public.services where name = 'Recovery Finish, up to 30 lb')
  and (select base_price = 75.99 and not active from public.services where name = 'Extra Care, over 50 lb'));
set role anon;
create temp table tm_pl as select public.site_price_list() r;
reset role;
select pg_temp.check('TM c: the public menu lists 13 with section = therapy, and the add-on count is unchanged',
  (select count(*) = 13 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' = 'therapy')
  and (select count(*) = 8 from tm_pl, jsonb_array_elements(r) e where (e ->> 'addOn')::boolean));
select pg_temp.check('TM d: nothing else gained a section',
  not exists (select 1 from tm_pl, jsonb_array_elements(r) e where e ->> 'section' is not null and e ->> 'section' <> 'therapy'));
-- Dec 20 simpler menu (20261221005000)
create temp table tm_pl2 as select r from tm_pl;
select pg_temp.check('TM e: the menu shows 4 therapy lines in 3 bands plus the kit; visit, Extra Care and Recovery Finish are off (built in)',
  (select count(*) = 13 from tm_pl2, jsonb_array_elements(r) e where e ->> 'section' = 'therapy')
  and not exists (select 1 from public.services where active and (name like 'Between-Groom Therapy Visit,%' or name like 'Extra Care,%'))
  and not exists (select 1 from public.services where active and name like 'Recovery Finish,%')
  and (select base_price = 175.99 from public.services where name = 'Skin Therapy Bath + Hydro Ozone, up to 30 lb')
  and (select base_price = 106.99 from public.services where name = 'Skin Therapy Bath, up to 30 lb')
  and (select base_price = 81.99 from public.services where name = 'Hydro Ozone Soak, up to 30 lb'));
-- Dec 21 Skin Therapy Visit (20261221014500)
select pg_temp.check('TM f: the Skin Therapy Visit takes the handling level (Level 2: $240.99 -> $290.99) but no timing step; add-ons ignore levels',
  public.quote_price((select id from public.services where name = 'Skin Therapy Visit (no haircut), up to 30 lb'), 2, 0) = 290.99
  and public.quote_price((select id from public.services where name = 'Skin Therapy Visit (no haircut), up to 30 lb'), 0, 40) = 240.99
  and public.quote_price((select id from public.services where name = 'Skin Therapy Bath, up to 30 lb'), 2, 0) = 106.99);
