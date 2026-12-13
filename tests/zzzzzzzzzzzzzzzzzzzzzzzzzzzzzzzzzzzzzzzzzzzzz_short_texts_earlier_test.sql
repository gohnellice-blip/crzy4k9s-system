-- Tests: paste-in 83 (short texts, Reply C, earlier-time YES, new-estimate fix).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.booking_rules set active = false where key = 'short_visits_beside';  -- tested in its own file (89)
create temp table d83 as select (current_date + 70 + ((3 - extract(dow from current_date + 70)::int + 7) % 7))::date as d;  -- a Wednesday 10+ weeks out
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000083a1', 'Wren', '905-555-0831', true, 'WRENWREN83');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000000083a1', '10000000-0000-0000-0000-0000000083a1', 'Pip', 'dog');
begin;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source)
select '30000000-0000-0000-0000-0000000083a1', '10000000-0000-0000-0000-0000000083a1',
       (d + time '15:00') at time zone 'America/Toronto', (d + time '15:15') at time zone 'America/Toronto', 'booked', 'staff' from d83;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
select '30000000-0000-0000-0000-0000000083a1', '20000000-0000-0000-0000-0000000083a1', id, name, 30, 15 from public.services where name = 'Ear Cleaning';  -- 107: a one-price service (nail prices now follow the year-plan rule)
insert into public.appointment_staff (appointment_id, staff_id) values ('30000000-0000-0000-0000-0000000083a1', '00000000-0000-0000-0000-00000000000e');
commit;

select pg_temp.check('booking sets the agreed total (30)',
  (select agreed_total from public.appointments where id = '30000000-0000-0000-0000-0000000083a1') = 30);
update public.appointment_items set quoted_price = 45 where appointment_id = '30000000-0000-0000-0000-0000000083a1';
select pg_temp.check('a price raised right after booking still needs the client''s OK (agreed total stays 30)',
  (select agreed_total from public.appointments where id = '30000000-0000-0000-0000-0000000083a1') = 30);

-- Earlier offer at 10:00 the same day, accepted by YES.
insert into public.earlier_offers (appointment_id, client_id, old_start, new_start)
select '30000000-0000-0000-0000-0000000083a1', '10000000-0000-0000-0000-0000000083a1',
       (d + time '15:00') at time zone 'America/Toronto', (d + time '10:00') at time zone 'America/Toronto' from d83;
select public.texts_incoming('+19055550831', 'Yes!', 'AC83a');
select pg_temp.check('YES to an earlier time moves the appointment',
  (select private.local_time(starts_at) from public.appointments where id = '30000000-0000-0000-0000-0000000083a1') = '10:00');
select pg_temp.check('…and the offer is marked accepted', exists (select 1 from public.earlier_offers where client_id = '10000000-0000-0000-0000-0000000083a1' and status = 'accepted'));
select pg_temp.check('…and they get the short "moved" text with Reply C',
  exists (select 1 from public.messages where phone = '+19055550831' and template = 'moved' and body like '%Reply C to confirm.%'));

-- A second offer whose appointment already changed: YES gets "just taken".
insert into public.earlier_offers (appointment_id, client_id, old_start, new_start)
select '30000000-0000-0000-0000-0000000083a1', '10000000-0000-0000-0000-0000000083a1',
       (d + time '15:00') at time zone 'America/Toronto', (d + time '09:00') at time zone 'America/Toronto' from d83;
select public.texts_incoming('+19055550831', 'yes', 'AC83b');
select pg_temp.check('YES when the offered time is gone: short "just taken" text',
  exists (select 1 from public.messages where phone = '+19055550831' and template = 'earlier_taken' and body like 'Sorry Wren, that earlier time was just taken.%'));
select pg_temp.check('the booked text tells clients to reply C',
  (select value ->> 'approved' from public.app_settings where key = 'text_templates') like '%Reply C to confirm.%');
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
reset role;
update public.booking_rules set active = true where key = 'short_visits_beside';
