\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.staff set easy_dogs_max_lb = 20 where id = '00000000-0000-0000-0000-00000000000a';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
create temp table d86 as
select x.d from generate_series(current_date + 20, current_date + 50, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 4
   and not exists (select 1 from public.appointments a where private.local_date(a.starts_at) between x.d - 1 and x.d + 1)
   and not exists (select 1 from public.time_off o where private.local_date(o.starts_at) = x.d)
 order by 1 limit 1;
create temp table svc86 as select id from public.services where name = 'Full Service, up to 20 lb';

insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000086a1', 'Easy', '905-555-0186', 'e86@x.ca', '8 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'EASYDOG086');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000086a1', '10000000-0000-0000-0000-0000000086a1', 'Pip', 'dog', 'Shih Tzu', 12, '5 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-0000000086a1', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-0000000086a1', private.current_policy_version(), private.required_policies(), 'Easy', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000086a0', '10000000-0000-0000-0000-0000000086a1', (d - 35 + time '10:00') at time zone 'America/Toronto', (d - 35 + time '12:00') at time zone 'America/Toronto', 'done' from d86;
insert into public.appointment_items (appointment_id, pet_id, service_id, description)
select '30000000-0000-0000-0000-0000000086a0', '20000000-0000-0000-0000-0000000086a1', id, 'Full Service, up to 20 lb' from svc86;

-- Shauntra works that day (a cat 10:00-11:00); Ellice is busy 10:30-13:30.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000086a2'::uuid, '10000000-0000-0000-0000-0000000000c5'::uuid, (d + time '10:00') at time zone 'America/Toronto', (d + time '11:00') at time zone 'America/Toronto', 'booked' from d86
union all
select '30000000-0000-0000-0000-0000000086a3', '10000000-0000-0000-0000-0000000000c5', (d + time '10:30') at time zone 'America/Toronto', (d + time '13:30') at time zone 'America/Toronto', 'booked' from d86;
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-0000000086a2', '00000000-0000-0000-0000-00000000000a'),
  ('30000000-0000-0000-0000-0000000086a3', '00000000-0000-0000-0000-00000000000e');

select pg_temp.check('86a: an easy small dog can go to Shauntra',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000086a1', (select id from svc86), (select d from d86)) = '00000000-0000-0000-0000-00000000000a');
select pg_temp.check('86b: clients see Shauntra''s 11:00 beside her cat (a time Ellice doesn''t have)',
  exists (select 1 from d86, svc86, private.client_starts('20000000-0000-0000-0000-0000000086a1', svc86.id, d86.d) t
           where t = (d86.d + time '11:00') at time zone 'America/Toronto'));
select pg_temp.check('86c: never on a day Shauntra isn''t already working',
  not exists (select 1 from d86, svc86, private.client_starts_for('20000000-0000-0000-0000-0000000086a1', svc86.id, d86.d + 7,
               array['00000000-0000-0000-0000-00000000000a'::uuid], true) t));
grant select on svc86, d86 to anon;
set role anon;
create temp table b86 as select public.site_book(jsonb_build_object('code', 'EASYDOG086', 'pet', '20000000-0000-0000-0000-0000000086a1',
  'service', (select id from svc86), 'start', to_char((select d from d86) + time '11:00', 'YYYY-MM-DD"T"HH24:MI'))) r;
reset role;
select pg_temp.check('86d: booking that time puts it with Shauntra, with a note',
  (select (r ->> 'ok')::boolean from b86)
  and exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
               where a.client_id = '10000000-0000-0000-0000-0000000086a1' and a.status in ('booked', 'requested')
                 and s.staff_id = '00000000-0000-0000-0000-00000000000a' and a.notes like '%Booked with Shauntra (easy small dog)%'));
delete from public.appointments where client_id = '10000000-0000-0000-0000-0000000086a1' and status <> 'done';
delete from public.requests where client_id = '10000000-0000-0000-0000-0000000086a1';

insert into public.pet_care_notes (pet_id, kind, body) values ('20000000-0000-0000-0000-0000000086a1', 'temperament', 'Nervous with dryers');
select pg_temp.check('86e: a temperament note keeps the dog with Ellice',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000086a1', (select id from svc86), (select d from d86)) is null
  and not exists (select 1 from d86, svc86, private.client_starts('20000000-0000-0000-0000-0000000086a1', svc86.id, d86.d) t
                   where t = (d86.d + time '11:00') at time zone 'America/Toronto'));
delete from public.pet_care_notes where pet_id = '20000000-0000-0000-0000-0000000086a1';
update public.pets set weight_lbs = 25 where id = '20000000-0000-0000-0000-0000000086a1';
select pg_temp.check('86f: over 20 lb stays with Ellice',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000086a1', (select id from svc86), (select d from d86)) is null);
update public.pets set weight_lbs = 12 where id = '20000000-0000-0000-0000-0000000086a1';
select pg_temp.check('86g: Catch-up / Reset timing (overdue) stays with Ellice',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000086a1', (select id from svc86), (select d from d86) + 30) is null);
select pg_temp.check('86h: nails never go to Shauntra (all dog nails = Ellice)',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000086a1', (select id from public.services where name = 'Nail Trim, single'), (select d from d86)) is null);

delete from public.appointments where id in ('30000000-0000-0000-0000-0000000086a2', '30000000-0000-0000-0000-0000000086a3');
delete from public.appointments where client_id = '10000000-0000-0000-0000-0000000086a1';
update public.staff set easy_dogs_max_lb = null where id = '00000000-0000-0000-0000-00000000000a';
