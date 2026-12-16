-- Tests: DaySmart visit lines linked to the new menu (regulars are known pets; no price changes).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = '{"visitsBefore": "2099-01-01", "until": null}' where key = 'program_grace';

insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-0000000d5a01', 'TEST Linky', '905-555-5101');
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000d5a01', '10000000-0000-0000-0000-0000000d5a01', 'Regular', 'dog', null),
  ('20000000-0000-0000-0000-0000000d5a02', '10000000-0000-0000-0000-0000000d5a01', 'Stripped', 'dog', null),
  ('20000000-0000-0000-0000-0000000d5a03', '10000000-0000-0000-0000-0000000d5a01', 'Fluffy', 'cat', null),
  ('20000000-0000-0000-0000-0000000d5a04', '10000000-0000-0000-0000-0000000d5a01', 'Nails', 'dog', 12),
  ('20000000-0000-0000-0000-0000000d5a05', '10000000-0000-0000-0000-0000000d5a01', 'Monthly', 'dog', 12),
  ('20000000-0000-0000-0000-0000000d5a06', '10000000-0000-0000-0000-0000000d5a01', 'Sleepy', 'dog', 30);
insert into public.pet_kept_prices (pet_id, kind, price, source) values ('20000000-0000-0000-0000-0000000d5a01', 'groom', 95, 'daysmart');

-- DaySmart copies, entered the way the import does it (no menu link).
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000d5b01', '10000000-0000-0000-0000-0000000d5a01', now() - interval '30 days', now() - interval '30 days' + interval '90 minutes', 'done', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b02', '10000000-0000-0000-0000-0000000d5a01', now() + interval '20 days', now() + interval '20 days' + interval '90 minutes', 'booked', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b03', '10000000-0000-0000-0000-0000000d5a01', now() - interval '60 days', now() - interval '60 days' + interval '2 hours', 'done', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b04', '10000000-0000-0000-0000-0000000d5a01', now() - interval '200 days', now() - interval '200 days' + interval '1 hour', 'done', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b05', '10000000-0000-0000-0000-0000000d5a01', now() - interval '10 days', now() - interval '10 days' + interval '10 minutes', 'done', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b06', '10000000-0000-0000-0000-0000000d5a01', now() - interval '11 days', now() - interval '11 days' + interval '10 minutes', 'done', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000d5b07', '10000000-0000-0000-0000-0000000d5a01', now() - interval '40 days', now() - interval '40 days' + interval '2 hours', 'done', 'daysmart', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, final_price) values
  ('30000000-0000-0000-0000-0000000d5b01', '20000000-0000-0000-0000-0000000d5a01', 'Small Full Service Grooming', 97, 97),
  ('30000000-0000-0000-0000-0000000d5b02', '20000000-0000-0000-0000-0000000d5a01', 'Small Full Service Grooming', 97, null),
  ('30000000-0000-0000-0000-0000000d5b03', '20000000-0000-0000-0000-0000000d5a02', 'Full Service Hand Stripping', 140, 140),
  ('30000000-0000-0000-0000-0000000d5b04', '20000000-0000-0000-0000-0000000d5a03', 'Long Haired Feline Full Service', 140, 140),
  ('30000000-0000-0000-0000-0000000d5b05', '20000000-0000-0000-0000-0000000d5a04', 'Nail Trim', 39, 39),
  ('30000000-0000-0000-0000-0000000d5b06', '20000000-0000-0000-0000-0000000d5a05', 'Nail Trim  Program', 24, 24),
  ('30000000-0000-0000-0000-0000000d5b07', '20000000-0000-0000-0000-0000000d5a06', 'Sedated Groom', 150, 150);
set session_replication_role = origin;

create temp table d5 as select
  (select id from public.services where name = 'Full Service, up to 20 lb') small,
  (select id from public.services where name = 'Full Service, up to 30 lb') medium,
  (select id from public.services where name = 'Long Haired Feline Full Service') cat_long,
  (select id from public.services where name = 'Nail Trim, single') single,
  (select id from public.services where name = 'Nail Trim, 4-week plan') plan,
  private.program_pick('20000000-0000-0000-0000-0000000d5a04', (select id from public.services where name = 'Nail Trim, single'), current_date + 7) nails_pick_before,
  private.program_pick('20000000-0000-0000-0000-0000000d5a05', (select id from public.services where name = 'Nail Trim, single'), current_date + 7) plan_pick_before;

select pg_temp.check('d5a: before linking, a DaySmart regular counts as "first groom with us" (last spot only)',
  (select private.booking_rule('20000000-0000-0000-0000-0000000d5a01', small, current_date + 7, null) ->> 'why' = 'first_groom' from d5));

select pg_temp.check('d5b: linking reports the lines it linked (this household: 6 of 7; sedated stays as it is)',
  private.link_daysmart_lines() >= 6);

select pg_temp.check('d5c: the regular is now a known pet on plan (instant booking, not last spot)',
  (select private.booking_rule('20000000-0000-0000-0000-0000000d5a01', small, current_date + 7, null) ->> 'why' = 'on_plan' from d5));
select pg_temp.check('d5d: "Small Full Service Grooming" points at "Full Service, up to 20 lb", name kept for history',
  (select bool_and(i.service_id = d5.small and i.description = 'Small Full Service Grooming') from public.appointment_items i, d5
    where i.pet_id = '20000000-0000-0000-0000-0000000d5a01'));
select pg_temp.check('d5e: the upcoming visit keeps its booked $97 (kept-price pet) and is marked kept',
  (select quoted_price = 97 and price_rule = 'kept' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000d5b02'));
select pg_temp.check('d5f: moving that upcoming visit keeps its price',
  (select (private.move_price('30000000-0000-0000-0000-0000000d5b02', current_date + 60) ->> 'price')::numeric = 97));
select pg_temp.check('d5g: hand stripping with no size anywhere is sized from what was paid ($140 -> up to 30 lb)',
  (select service_id = d5.medium from public.appointment_items, d5 where appointment_id = '30000000-0000-0000-0000-0000000d5b03'));
select pg_temp.check('d5h: a cat 200 days ago is known but over 12 weeks (last spot, the existing rule)',
  (select private.booking_rule('20000000-0000-0000-0000-0000000d5a03', cat_long, current_date + 7, null) ->> 'why' = 'over12' from d5));
select pg_temp.check('d5i: plain "Nail Trim" links to the single trim and does NOT get the monthly price',
  (select i.service_id = d5.single from public.appointment_items i, d5 where i.appointment_id = '30000000-0000-0000-0000-0000000d5b05')
  and (select private.program_pick('20000000-0000-0000-0000-0000000d5a04', single, current_date + 7) = nails_pick_before from d5));
select pg_temp.check('d5j: "Nail Trim Program" links to the 4-week plan; its monthly price is unchanged',
  (select i.service_id = d5.plan from public.appointment_items i, d5 where i.appointment_id = '30000000-0000-0000-0000-0000000d5b06')
  and (select private.program_pick('20000000-0000-0000-0000-0000000d5a05', single, current_date + 7) = plan_pick_before from d5));
select pg_temp.check('d5k: sedated groom (no menu item) stays unlinked',
  (select service_id is null from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000d5b07'));
select pg_temp.check('d5l: "Same as last time" has a service to offer for the regular and the nail client',
  private.usual_service('20000000-0000-0000-0000-0000000d5a01') is not null
  and private.usual_service('20000000-0000-0000-0000-0000000d5a05') is not null);
select pg_temp.check('d5m: running it again changes nothing', private.link_daysmart_lines() = 0);
select pg_temp.check('d5n: the price triggers are back on afterwards',
  (select bool_and(tgenabled = 'O') from pg_trigger where tgrelid = 'public.appointment_items'::regclass
     and tgname in ('appointment_items_kept_price', 'appointment_items_program_price')));
select pg_temp.check('d5o: no price changes were logged',
  not exists (select 1 from public.price_changes where appointment_id::text like '30000000-0000-0000-0000-0000000d5b%'));

-- Safety net: if a link would change a price, everything is cancelled.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000d5b08', '10000000-0000-0000-0000-0000000d5a01', now() - interval '5 days', now() - interval '5 days' + interval '30 minutes', 'done', 'daysmart', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, final_price) values
  ('30000000-0000-0000-0000-0000000d5b08', '20000000-0000-0000-0000-0000000d5a06', 'Puppy Program', 20, 20);
set session_replication_role = origin;
-- Make the program line count differently once linked (pretend the menu calls it something else).
update public.services set category = 'add_on' where name = 'Puppies & Kittens 2, up to 8 months';
do $$ begin
  perform private.link_daysmart_lines();
  raise notice 'FAIL d5p: a link that changes timing is refused and nothing changes';
exception when others then
  raise notice '% d5p: a link that changes timing is refused and nothing changes',
    case when sqlerrm like 'DaySmart link stopped%' and (select service_id is null from public.appointment_items
           where appointment_id = '30000000-0000-0000-0000-0000000d5b08') then 'PASS' else 'FAIL' end;
end $$;
update public.services set category = 'program' where name = 'Puppies & Kittens 2, up to 8 months';
