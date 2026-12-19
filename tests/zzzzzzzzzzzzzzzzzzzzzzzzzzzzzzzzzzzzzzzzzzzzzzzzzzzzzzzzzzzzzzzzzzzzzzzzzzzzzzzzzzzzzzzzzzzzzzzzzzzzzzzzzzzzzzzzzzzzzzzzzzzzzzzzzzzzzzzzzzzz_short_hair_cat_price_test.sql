create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('SHC1: short hair cat up to 15 lb is $129.99 for new cats',
  (select base_price = 129.99 from public.services where name = 'Short Haired Feline Full Service'));
select pg_temp.check('SHC2: short hair over 15 lb $169.99 (20261219030000); unchanged: long hair $159.99 / $209.99, hairless $139.99 / $179.99',
  (select base_price = 169.99 from public.services where name = 'Short Haired Feline Full Service, over 15 lb')
  and (select base_price = 159.99 from public.services where name = 'Long Haired Feline Full Service')
  and (select base_price = 209.99 from public.services where name = 'Long Haired Feline Full Service, over 15 lb')
  and (select base_price = 139.99 from public.services where name = 'Hairless Feline Full Service')
  and (select base_price = 179.99 from public.services where name = 'Hairless Feline Full Service, over 15 lb'));

insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-0000000005c1', 'TEST Shorthair', '905-555-1501', 'shc@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'SHCATS1501');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-0000000005c1', '10000000-0000-0000-0000-0000000005c1', 'OldShort', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-0000000005c2', '10000000-0000-0000-0000-0000000005c1', 'NewShort', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-0000000005c3', '10000000-0000-0000-0000-0000000005c1', 'OwnPrice', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-0000000005c4', '10000000-0000-0000-0000-0000000005c1', 'NailsOnly', 'cat', 'Tabby', 10, '3 years', 'short_hair'),
  ('20000000-0000-0000-0000-0000000005c5', '10000000-0000-0000-0000-0000000005c1', 'GoneCat', 'cat', 'Tabby', 10, '3 years', 'short_hair');
update public.pets set status = 'passed_away' where id = '20000000-0000-0000-0000-0000000005c5';
insert into public.pet_kept_prices (pet_id, kind, price, source, note)
values ('20000000-0000-0000-0000-0000000005c3', 'groom', 129.00, 'daysmart', 'test: own DaySmart price');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000005c1', '10000000-0000-0000-0000-0000000005c1', now() - interval '400 days', now() - interval '400 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-0000000005c2', '10000000-0000-0000-0000-0000000005c1', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true),
  ('30000000-0000-0000-0000-0000000005c3', '10000000-0000-0000-0000-0000000005c1', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'cancelled', true);
-- DaySmart-style lines (no menu link): an old short hair full service, one with its own price, nails only, a passed-away cat.
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000005c1', '20000000-0000-0000-0000-0000000005c1', null, 'Short Haired Feline Full Service', 109.99),
  ('30000000-0000-0000-0000-0000000005c1', '20000000-0000-0000-0000-0000000005c3', null, 'Short Haired Feline Full Service', 129.00),
  ('30000000-0000-0000-0000-0000000005c2', '20000000-0000-0000-0000-0000000005c4', null, 'Feline Nail Trim Extraordinaire', 77),
  ('30000000-0000-0000-0000-0000000005c2', '20000000-0000-0000-0000-0000000005c5', null, 'Short Haired Feline Full Service', 109.99),
  ('30000000-0000-0000-0000-0000000005c3', '20000000-0000-0000-0000-0000000005c2', null, 'Short Haired Feline Full Service', 109.99);
set session_replication_role = origin;

-- Run the migration again (it must be safe to run twice, and it is how existing cats get their kept price).
\ir ../supabase/migrations/20261219013000_short_hair_cat_new_client_price.sql

create temp table shc as select
  (select k.price from public.pet_kept_prices k where k.pet_id = '20000000-0000-0000-0000-0000000005c1' and k.kind = 'groom') old_kept,
  private.price_for('20000000-0000-0000-0000-0000000005c1', (select id from public.services where name = 'Short Haired Feline Full Service'), 0) old_price,
  private.price_for('20000000-0000-0000-0000-0000000005c2', (select id from public.services where name = 'Short Haired Feline Full Service'), 0) new_price,
  private.price_for('20000000-0000-0000-0000-0000000005c3', (select id from public.services where name = 'Short Haired Feline Full Service'), 0) own_price,
  private.price_for('20000000-0000-0000-0000-0000000005c4', (select id from public.services where name = 'Short Haired Feline Full Service'), 0) nails_price,
  exists (select 1 from public.pet_kept_prices k where k.pet_id = '20000000-0000-0000-0000-0000000005c5') gone_kept;
select pg_temp.check('SHC3: a cat who had a short hair full service (even over a year ago) keeps $109.99', (select old_kept = 109.99 and old_price = 109.99 from shc));
select pg_temp.check('SHC4: a new cat (only a cancelled visit) pays $129.99', (select new_price = 129.99 from shc));
select pg_temp.check('SHC5: a kept price that already existed is not overwritten', (select own_price = 129.00 from shc));
select pg_temp.check('SHC6: a cat with nail visits only is a new full service client ($129.99)', (select nails_price = 129.99 from shc));
select pg_temp.check('SHC7: pets that are no longer active get no kept price', (select not gone_kept from shc));
select pg_temp.check('SHC8: catch-up timing still applies on top of the kept price ($109.99 + 22%)',
  private.price_for('20000000-0000-0000-0000-0000000005c1', (select id from public.services where name = 'Short Haired Feline Full Service'), 10)
    = public.round_to_99(109.99 + 109.99 * 0.22));
select pg_temp.check('SHC9: running it twice leaves the menu at $129.99',
  (select base_price = 129.99 from public.services where name = 'Short Haired Feline Full Service'));

-- Over 15 lb (20261219030000): a cat who had the large short hair service keeps $149.99; a new large cat pays $169.99.
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-0000000005c6', '10000000-0000-0000-0000-0000000005c1', 'BigOld', 'cat', 'Tabby', 18, '5 years', 'short_hair'),
  ('20000000-0000-0000-0000-0000000005c7', '10000000-0000-0000-0000-0000000005c1', 'BigNew', 'cat', 'Tabby', 18, '5 years', 'short_hair');
set session_replication_role = replica;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-0000000005c2', '20000000-0000-0000-0000-0000000005c6', id, name, 149.99
  from public.services where name = 'Short Haired Feline Full Service, over 15 lb';
set session_replication_role = origin;
\ir ../supabase/migrations/20261219030000_short_hair_cat_large_new_client_price.sql
select pg_temp.check('SHC10: a cat who had the over-15 lb service keeps $149.99',
  private.price_for('20000000-0000-0000-0000-0000000005c6', (select id from public.services where name = 'Short Haired Feline Full Service, over 15 lb'), 0) = 149.99);
select pg_temp.check('SHC11: a new cat over 15 lb pays $169.99',
  private.price_for('20000000-0000-0000-0000-0000000005c7', (select id from public.services where name = 'Short Haired Feline Full Service, over 15 lb'), 0) = 169.99);
select pg_temp.check('SHC12: the $109.99 kept short hair price is untouched by the over-15 lb change',
  (select price = 109.99 from public.pet_kept_prices where pet_id = '20000000-0000-0000-0000-0000000005c1' and kind = 'groom'));
