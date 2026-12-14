\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
-- Settings the migration gives the real groomers (tests create staff after migrations).
update public.staff set online_end_by = '18:00', online_end_flex = true,  preferred_from = '11:00', preferred_to = '18:00' where id = '00000000-0000-0000-0000-00000000000e';
update public.staff set online_end_by = '16:00', online_end_flex = false, preferred_from = '09:00', preferred_to = '13:00' where id = '00000000-0000-0000-0000-00000000000a';
update public.booking_rules set active = false where key = 'condense_days';
-- A weekday 20-45 days out with nothing booked nearby.
create temp table d87 as
select x.d from generate_series(current_date + 20, current_date + 45, interval '1 day') g(d0), lateral (select g.d0::date as d) x
 where extract(dow from x.d) between 1 and 4
   and not exists (select 1 from public.appointments a where private.local_date(a.starts_at) between x.d - 1 and x.d + 1)
   and not exists (select 1 from public.time_off o where private.local_date(o.starts_at) between x.d - 1 and x.d + 1)
 order by 1 limit 1;
select pg_temp.check('87 set-up: found a quiet day', (select count(*) = 1 from d87));
create temp table nail87 as select id from public.services where name = 'Nail Trim, single';
create temp table pp87 as select id from public.services where name = 'Puppy or Kitten Program, up to 5 months';
create temp table g87 as select id, planned_minutes m from public.services where name = 'Full Service, up to 20 lb';
grant select on nail87, d87, g87, pp87 to authenticated, anon;

-- Ellice: a groom 16:30-18:00. A nail trim at 18:00 would end 18:15: past 6 pm and later than her day runs.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000087a1', '10000000-0000-0000-0000-0000000000c5',
       (d + time '16:30') at time zone 'America/Toronto', (d + time '18:00') at time zone 'America/Toronto', 'booked' from d87;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000087a1', '00000000-0000-0000-0000-00000000000e');
select pg_temp.check('87a: latest finish: no 6 pm puppy visit (not a short visit) that makes Ellice''s day run later',
  not exists (select 1 from d87, pp87, private.client_starts('20000000-0000-0000-0000-0000000000c5', pp87.id, d87.d) t
               where t = (d87.d + time '18:00') at time zone 'America/Toronto'));
select pg_temp.check('87c: staff can still book 6 pm',
  exists (select 1 from d87, nail87, private.starts_for('20000000-0000-0000-0000-0000000000c5', nail87.id, d87.d) t
           where t = (d87.d + time '18:00') at time zone 'America/Toronto'));
update public.appointments set ends_at = ends_at + interval '1 hour' where id = '30000000-0000-0000-0000-0000000087a1';
select pg_temp.check('87d: when her day already runs to 7 pm, times up to 7 pm are fine',
  private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid],
    ((select d from d87) + time '18:30') at time zone 'America/Toronto', ((select d from d87) + time '18:45') at time zone 'America/Toronto', '20000000-0000-0000-0000-0000000000c5', (select id from pp87))
  and not private.online_end_ok(array['00000000-0000-0000-0000-00000000000e'::uuid],
    ((select d from d87) + time '19:00') at time zone 'America/Toronto', ((select d from d87) + time '19:15') at time zone 'America/Toronto', '20000000-0000-0000-0000-0000000000c5', (select id from pp87)));
select pg_temp.check('87e: Shauntra''s online times end by 4 pm',
  private.online_end_ok(array['00000000-0000-0000-0000-00000000000a'::uuid],
    ((select d from d87) + time '15:00') at time zone 'America/Toronto', ((select d from d87) + time '16:00') at time zone 'America/Toronto', '20000000-0000-0000-0000-0000000000c5', (select id from nail87))
  and not private.online_end_ok(array['00000000-0000-0000-0000-00000000000a'::uuid],
    ((select d from d87) + time '15:30') at time zone 'America/Toronto', ((select d from d87) + time '16:15') at time zone 'America/Toronto', '20000000-0000-0000-0000-0000000000c5', (select id from nail87)));

-- Scoring: snug between two bookings beats a time at the edge.
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000087a2', '10000000-0000-0000-0000-0000000000c5',
       (d + time '15:00') at time zone 'America/Toronto', (d + time '16:15') at time zone 'America/Toronto', 'booked' from d87;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000087a2', '00000000-0000-0000-0000-00000000000e');
select pg_temp.check('87f: a time that fills a gap exactly scores higher than one at the edge',
  private.time_score(array['00000000-0000-0000-0000-00000000000e'::uuid], ((select d from d87) + time '16:15') at time zone 'America/Toronto', 15, null, null)
  > private.time_score(array['00000000-0000-0000-0000-00000000000e'::uuid], ((select d from d87) + time '14:45') at time zone 'America/Toronto', 15, null, null));

-- "Why can't I book here?"
-- 105: make the test pet a regular on plan (a groom 20 days ago), so the last-spot rule doesn't apply here.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
values ('30000000-0000-0000-0000-0000000087f9', '10000000-0000-0000-0000-0000000000c5', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
values ('30000000-0000-0000-0000-0000000087f9', '20000000-0000-0000-0000-0000000000c5', (select id from g87), 'Groom', 70);
set session_replication_role = origin;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table w87 as select
  public.staff_why_not('20000000-0000-0000-0000-0000000000c5', (select id from nail87), (select d from d87), '16:30', null) busy,
  public.staff_why_not('20000000-0000-0000-0000-0000000000c5', (select id from g87), (select d from d87), '11:00', null) gap,
  public.staff_why_not('20000000-0000-0000-0000-0000000000c5', (select id from g87), (select d from d87), '13:45', null) open,
  public.staff_why_not('20000000-0000-0000-0000-0000000000c5', (select id from pp87), (select d from d87), '19:00', null) late;
reset role;
select pg_temp.check('87g: why-not explains an already-booked time', (select busy ->> 'staff' like 'Not open:%already has an appointment%' from w87));
select pg_temp.check('87h: why-not explains the no-gaps rule for clients', (select gap ->> 'staff' like 'Open:%' and gap ->> 'online' like '%gap%' from w87));
select pg_temp.check('87b: why-not explains the latest online finish', (select late ->> 'staff' like 'Open:%' and late ->> 'online' like '%latest online finish%' from w87));
select pg_temp.check('87i: why-not says when clients CAN book it', (select open ->> 'online' = 'Clients can book this time online.' from w87));
delete from public.appointments where id = '30000000-0000-0000-0000-0000000087f9';
set role anon;
select pg_temp.check('87j: clients can''t use why-not', (select count(*) = 0 from pg_proc p where p.proname = 'staff_why_not' and has_function_privilege('anon', p.oid, 'execute')));
reset role;

-- Client page: suggested times come with the open times.
create temp table s87 as select public.site_available((select link_code from public.clients where id = '10000000-0000-0000-0000-0000000000c5'),
  '20000000-0000-0000-0000-0000000000c5', (select id from nail87), (select d from d87), 1) r;
select pg_temp.check('87k: site_available returns suggested times that are all real open times',
  (select (r ->> 'ok')::boolean and jsonb_typeof(r -> 'best') = 'array'
          and not exists (select 1 from jsonb_array_elements(r -> 'best') b
                           where not exists (select 1 from jsonb_array_elements(r -> 'days') dd, jsonb_array_elements_text(dd -> 'times') tt
                                              where tt = b ->> 'time')) from s87));

-- "OK for Shauntra" switch
update public.staff set easy_dogs_max_lb = 20 where id = '00000000-0000-0000-0000-00000000000a';
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-0000000087b1', 'Switch', '905-555-0187');
insert into public.pets (id, client_id, name, species, weight_lbs) values ('20000000-0000-0000-0000-0000000087b1', '10000000-0000-0000-0000-0000000087b1', 'Bit', 'dog', 10);
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000087b1', '10000000-0000-0000-0000-0000000087b1', now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id)
select '30000000-0000-0000-0000-0000000087b1', '20000000-0000-0000-0000-0000000087b1', id from public.services where name = 'Full Service, up to 20 lb';
insert into public.pet_care_notes (pet_id, kind, body) values ('20000000-0000-0000-0000-0000000087b1', 'temperament', 'A bit wiggly');
create temp table fs87 as select id from public.services where name = 'Full Service, up to 20 lb';
select pg_temp.check('87l: automatic: a temperament note keeps the dog with Ellice',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000087b1', (select id from fs87), current_date + 7) is null);
update public.pets set shauntra_ok = true where id = '20000000-0000-0000-0000-0000000087b1';
select pg_temp.check('87m: "OK for Shauntra" lets her take this dog even with the note',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000087b1', (select id from fs87), current_date + 7) = '00000000-0000-0000-0000-00000000000a');
update public.pets set weight_lbs = 30 where id = '20000000-0000-0000-0000-0000000087b1';
select pg_temp.check('87n: ...but still only 20 lb or less',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000087b1', (select id from fs87), current_date + 7) is null);
update public.pets set weight_lbs = 10, shauntra_ok = false where id = '20000000-0000-0000-0000-0000000087b1';
delete from public.pet_care_notes where pet_id = '20000000-0000-0000-0000-0000000087b1';
select pg_temp.check('87o: "Never Shauntra" keeps even an easy dog with Ellice',
  private.easy_dog_groomer('20000000-0000-0000-0000-0000000087b1', (select id from fs87), current_date + 7) is null);

-- Learning: an hour staff keep declining loses points.
-- Use an hour with no booked/done visits for Ellice in the last 120 days (other tests book relative
-- to now(), so a fixed 4 pm collided with them in the evening and the test failed by time of day).
create temp table h87 as select make_time(h, 15, 0) t15, make_time(h, 30, 0) t30 from generate_series(7, 20) h
 where not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and a.status in ('booked', 'done', 'requested')   -- 110: requests hold their time
                      and extract(hour from a.starts_at at time zone 'America/Toronto') = h)
   -- 110: and nothing (booked or a held request) overlaps that 15 minutes on day d87 itself
   and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id, d87
                    where s.staff_id = '00000000-0000-0000-0000-00000000000e' and a.status in ('booked', 'done', 'requested')
                      and a.starts_at < (d87.d + make_time(h, 30, 0)) at time zone 'America/Toronto'
                      and a.ends_at > (d87.d + make_time(h, 15, 0)) at time zone 'America/Toronto')
 order by abs(h - 16) limit 1;
select pg_temp.check('87p set-up: found an hour with no visits', (select count(*) = 1 from h87));
create temp table base87 as select private.time_score(array['00000000-0000-0000-0000-00000000000e'::uuid],
  ((select d from d87) + (select t15 from h87)) at time zone 'America/Toronto', 15, null, null) s;
insert into public.appointments (id, client_id, starts_at, ends_at, status, cancel_reason)
select ('30000000-0000-0000-0000-0000000087c' || k)::uuid, '10000000-0000-0000-0000-0000000087b1',
       (current_date - 10 * k + h.t15) at time zone 'America/Toronto', (current_date - 10 * k + h.t30) at time zone 'America/Toronto',
       'cancelled', 'Online request declined' from generate_series(1, 3) k, h87 h;
insert into public.appointment_staff (appointment_id, staff_id)
select ('30000000-0000-0000-0000-0000000087c' || k)::uuid, '00000000-0000-0000-0000-00000000000e' from generate_series(1, 3) k;
insert into public.requests (kind, client_id, appointment_id, status, details)
select 'appointment', '10000000-0000-0000-0000-0000000087b1', ('30000000-0000-0000-0000-0000000087c' || k)::uuid, 'denied', '{"online": true}'::jsonb from generate_series(1, 3) k;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select '30000000-0000-0000-0000-0000000087c4', '10000000-0000-0000-0000-0000000087b1', (d + h.t15) at time zone 'America/Toronto', (d + h.t30) at time zone 'America/Toronto', 'requested' from d87, h87 h;
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000087c4', '00000000-0000-0000-0000-00000000000e');
insert into public.appointment_items (appointment_id, pet_id, service_id)
select '30000000-0000-0000-0000-0000000087c4', '20000000-0000-0000-0000-0000000087b1', id from nail87;
insert into public.requests (kind, client_id, appointment_id, status, details)
values ('appointment', '10000000-0000-0000-0000-0000000087b1', '30000000-0000-0000-0000-0000000087c4', 'pending', '{"online": true}'::jsonb);
select pg_temp.check('87p: learning: 3 declines at one hour lower the score of that hour',
  private.time_score(array['00000000-0000-0000-0000-00000000000e'::uuid], ((select d from d87) + (select t15 from h87)) at time zone 'America/Toronto', 15, null, null)
  = (select s from base87) - 2);
select pg_temp.check('87q: online requests record a score for tuning',
  (select details ? 'score' and details ->> 'suggested' = 'false' from public.requests where appointment_id = '30000000-0000-0000-0000-0000000087c4'));

-- Tidy up
delete from public.requests where client_id = '10000000-0000-0000-0000-0000000087b1';
delete from public.appointments where id in ('30000000-0000-0000-0000-0000000087a1', '30000000-0000-0000-0000-0000000087a2') or client_id = '10000000-0000-0000-0000-0000000087b1';
update public.staff set easy_dogs_max_lb = null where id = '00000000-0000-0000-0000-00000000000a';
update public.staff set online_end_by = null, online_end_flex = false, preferred_from = null, preferred_to = null;
update public.booking_rules set active = true where key = 'condense_days';
