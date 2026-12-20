-- Tests: one price list (paste-in 106).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-000000106a01', 'TEST Agey', '905-555-1061');
insert into public.pets (id, client_id, name, species, age_note) values
  ('20000000-0000-0000-0000-000000106a01', '10000000-0000-0000-0000-000000106a01', 'Pup', 'dog', '6 - 8 MONTHS'),
  ('20000000-0000-0000-0000-000000106a02', '10000000-0000-0000-0000-000000106a01', 'Adult', 'dog', '9 MONTHS - 8 YEARS'),
  ('20000000-0000-0000-0000-000000106a03', '10000000-0000-0000-0000-000000106a01', 'Mid', 'dog', '8 - 13 YEARS');
select pg_temp.check('106a: new age buttons: 6-8 months = 7 (program), 9 months-8 years = adult (48), 8-13 years = about 10 1/2',
  private.pet_age_months('20000000-0000-0000-0000-000000106a01') = 7
  and private.pet_age_months('20000000-0000-0000-0000-000000106a02') = 48
  and private.pet_age_months('20000000-0000-0000-0000-000000106a03') = 126);
set role anon;
create temp table pl106 as select public.site_price_list() r;
reset role;
select pg_temp.check('106b: the public site can read the price list, and it matches the service menu',
  (select jsonb_array_length(r) > 0 from pl106)
  and not exists (select 1 from pl106, jsonb_array_elements(r) e join public.services s on s.name = e ->> 'name'
                   where (e ->> 'price')::numeric <> s.base_price));
select pg_temp.check('106c: services that need a consult or aren''t online are not in the public list',
  not exists (select 1 from pl106, jsonb_array_elements(r) e join public.services s on s.name = e ->> 'name'
               where s.needs_consult or (not s.online_bookable and s.category <> 'retail' and s.menu_section is null)));   -- 111: take-home items are listed; Dec 20: menu-section rows (therapy) are listed but staff-booked
