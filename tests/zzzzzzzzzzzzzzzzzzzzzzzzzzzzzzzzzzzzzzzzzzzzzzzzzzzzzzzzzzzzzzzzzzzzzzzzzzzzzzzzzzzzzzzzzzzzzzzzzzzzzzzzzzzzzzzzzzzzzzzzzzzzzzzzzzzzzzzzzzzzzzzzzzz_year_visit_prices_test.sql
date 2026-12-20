-- Tests: next year's prices follow the pricing rules (Fable round 3, H2, Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name) values ('10000000-0000-0000-0000-00000000e7e1', 'Year Price Test');
insert into public.pets (id, client_id, name, species, weight_lbs, coat_type) values
  ('20000000-0000-0000-0000-00000000e7e1', '10000000-0000-0000-0000-00000000e7e1', 'YP Dog', 'dog', 15, 'haircut'),
  ('20000000-0000-0000-0000-00000000e7e2', '10000000-0000-0000-0000-00000000e7e1', 'YP Dog Two', 'dog', 15, 'haircut');
do $$ begin
  perform set_config('app.no_texts', 'on', true);
  insert into public.appointments (id, client_id, starts_at, ends_at, status, source) values
    ('30000000-0000-0000-0000-00000000e7e1', '10000000-0000-0000-0000-00000000e7e1', now() - interval '60 days', now() - interval '60 days' + interval '1 hour', 'done', 'staff'),
    ('30000000-0000-0000-0000-00000000e7e2', '10000000-0000-0000-0000-00000000e7e1', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', 'staff');
  -- Dog one: last groom at Reset pricing. Dog two: an older paid DaySmart groom, then a free one.
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, final_price, notes) values
    ('30000000-0000-0000-0000-00000000e7e2', '20000000-0000-0000-0000-00000000e7e1', (select id from public.services where name = 'Haircut Coat, up to 20 lb'), 'Haircut Coat, up to 20 lb', 170.49, 170.49, 'Reset'),
    ('30000000-0000-0000-0000-00000000e7e1', '20000000-0000-0000-0000-00000000e7e2', null, 'Small Full Service Grooming', 105, 105, null),
    ('30000000-0000-0000-0000-00000000e7e2', '20000000-0000-0000-0000-00000000e7e2', null, 'Small Full Service Grooming', 0, 0, null);
  perform set_config('app.no_texts', '', true);
end $$;
select pg_temp.check('YV1: a menu groom is priced on schedule, never at the Reset price it last paid',
  private.year_visit_price('20000000-0000-0000-0000-00000000e7e1', 'Haircut Coat, up to 20 lb')
    = public.quote_price((select id from public.services where name = 'Haircut Coat, up to 20 lb'), 0, 0));
select pg_temp.check('YV2: a DaySmart name with no kept price uses the last regular price paid, never $0',
  private.year_visit_price('20000000-0000-0000-0000-00000000e7e2', 'Small Full Service Grooming') = 105);
insert into public.pet_kept_prices (pet_id, kind, price) values ('20000000-0000-0000-0000-00000000e7e2', 'groom', 99.99);
select pg_temp.check('YV3: the pet''s kept price wins for a DaySmart full service',
  private.year_visit_price('20000000-0000-0000-0000-00000000e7e2', 'Small Full Service Grooming') = 99.99);
select pg_temp.check('YV4: nothing to go on = no price (staff set it), never $0',
  private.year_visit_price('20000000-0000-0000-0000-00000000e7e1', 'Sedated Groom') is null);
