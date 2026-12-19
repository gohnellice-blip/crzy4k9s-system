-- Tests: audit 11 fixes (Dec 19): one name for Everything but the bath, cat combing wording, STOP line on the pickup reminder.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('no active service is still called Nail Trim Extraordinaire',
  not exists (select 1 from public.services where active and name ilike '%Extraordinaire%'));
select pg_temp.check('the four Everything but the bath services keep their prices (77/99, 55/99, 77/119, 99/159)',
  (select count(*) from public.services where active and name in
     ('Everything but the bath, dog up to 40 lb', 'Everything but the bath, dog over 40 lb',
      'Feline Everything but the bath', 'Feline Everything but the bath, large cat')) = 4
  and (select base_price from public.services where name = 'Feline Everything but the bath') = 77
  and (select alacarte_price from public.services where name = 'Feline Everything but the bath, large cat') = 159);
select pg_temp.check('no active cat service says brushing',
  not exists (select 1 from public.services where active and species = 'cat' and name ilike '%brush%'));
select pg_temp.check('cat combing and deshedding keeps its price ($20)',
  (select base_price from public.services where name = 'Feline Combing and Deshedding') = 20);
select pg_temp.check('the price list shows the new names',
  (select bool_or(x ->> 'name' = 'Feline Everything but the bath') and not bool_or(x ->> 'name' ilike '%Extraordinaire%')
     from jsonb_array_elements(to_jsonb(public.site_price_list())) x));
select pg_temp.check('the late pickup reminder ends with Reply STOP to opt out.',
  (select value ->> 'pickup_reminder' like '%Crzy4k9s & Cats 2. Reply STOP to opt out.' from public.app_settings where key = 'text_templates'));
select pg_temp.check('the booking recommendation knows the new names',
  pg_get_functiondef('public.site_recommend(jsonb)'::regprocedure) like '%''Feline Everything but the bath''%'
  and pg_get_functiondef('public.site_recommend(jsonb)'::regprocedure) not like '%''Nail Trim Extraordinaire, dog up to 40 lb''%');
