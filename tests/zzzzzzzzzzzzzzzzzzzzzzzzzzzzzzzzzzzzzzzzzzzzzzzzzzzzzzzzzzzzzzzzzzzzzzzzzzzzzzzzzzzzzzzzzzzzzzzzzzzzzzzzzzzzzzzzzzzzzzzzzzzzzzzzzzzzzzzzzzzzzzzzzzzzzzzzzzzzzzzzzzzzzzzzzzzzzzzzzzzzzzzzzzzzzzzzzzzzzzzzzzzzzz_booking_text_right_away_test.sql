-- Tests: the booking confirmation is ready to send as soon as the booking is saved (Dec 29).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": false, "quiet_start": "00:00", "quiet_end": "23:59"}'::jsonb where key = 'texting';
update public.messages set status = 'cancelled' where status = 'queued';  -- texts left waiting by other tests
insert into public.clients (id, first_name, phone, email, address, link_code, text_consent)
values ('10000000-0000-0000-0000-0000000e9a01', 'Nowa', '905-555-0967', 'nowa@x.ca', '1 Main St', 'RIGHTAWAY1', true);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000e9a01', '10000000-0000-0000-0000-0000000e9a01', 'Quicka', 'dog'),
  ('20000000-0000-0000-0000-0000000e9a02', '10000000-0000-0000-0000-0000000e9a01', 'Slowa', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap)
values ('30000000-0000-0000-0000-0000000e9c01', '10000000-0000-0000-0000-0000000e9a01', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', 'client', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
values ('30000000-0000-0000-0000-0000000e9c01', '20000000-0000-0000-0000-0000000e9a01', 'Small Full Service Grooming', 100);
create temp table due as select * from public.texts_take_due(200) where phone = '+19055550967';
select pg_temp.check('RA1: the confirmation is due straight away, once', (select count(*) = 1 from due));
select pg_temp.check('RA2: it names only the pet on the visit', (select body like '%Quicka is booked%' and body not like '%Slowa%' from due));
rollback;
