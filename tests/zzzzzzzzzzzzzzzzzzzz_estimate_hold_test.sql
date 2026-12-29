-- Tests: estimate pending, and price texts that are honest about timing.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = to_jsonb('instant'::text) where key = 'client_booking';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000eb01', 'Pia', '905-555-0192', 'p@x.ca', '9 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'PIAPIAPIA2', true);
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-00000000eb01', '10000000-0000-0000-0000-00000000eb01', 'Rex', 'dog', 'Poodle mix', 18, '5 years');
insert into public.pet_health (pet_id, vet_clinic, rabies_status) values ('20000000-0000-0000-0000-00000000eb01', 'HLAH', 'vaccinated');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
values ('10000000-0000-0000-0000-00000000eb01', private.current_policy_version(), private.required_policies(), 'Pia', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-00000000eb01', '10000000-0000-0000-0000-00000000eb01', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, final_price)
select '30000000-0000-0000-0000-00000000eb01', '20000000-0000-0000-0000-00000000eb01', id, name, 99 from public.services where name = 'Haircut Coat, up to 20 lb';
insert into public.pet_kept_prices (pet_id, kind, price) values ('20000000-0000-0000-0000-00000000eb01', 'groom', 99);

set role service_role;
select public.texts_incoming('+19055550192', 'how much for Rex?', 'AC-e-1');
reset role;
select pg_temp.check('on time: the price text says when it is good until, and that estimates can change',
  exists (select 1 from public.messages where phone = '+19055550192' and template = 'helper_price'
          and body like '%Rex''s Haircut Coat, up to 20 lb estimate is $99% + HST if Rex comes in by %; catch-up pricing after that. Estimates are subject to change based on condition.%'));

update public.appointments set starts_at = now() - interval '60 days', ends_at = now() - interval '60 days' + interval '1 hour'
 where id = '30000000-0000-0000-0000-00000000eb01';
set role service_role;
select public.texts_incoming('+19055550192', 'what is the price for Rex now?', 'AC-e-2');
reset role;
select pg_temp.check('overdue: the price text includes catch-up pricing and says why',
  exists (select 1 from public.messages where phone = '+19055550192' and template = 'helper_price_late'
          and body like '%is $120% + HST, including catch-up pricing since it''s been a while.%'));

-- Estimate pending
update public.pets set estimate_hold = 'Discuss coat options' where id = '20000000-0000-0000-0000-00000000eb01';
set role service_role;
select public.texts_incoming('+19055550192', 'how much would Rex cost?', 'AC-e-3');
reset role;
select pg_temp.check('estimate pending: the helper gives no price and passes it to staff',
  (select count(*) from public.messages where phone = '+19055550192' and template like 'helper_price%') = 2
  and exists (select 1 from public.messages where phone = '+19055550192' and body = 'how much would Rex cost?' and direction = 'incoming'));

select pg_temp.check('estimate pending: online times show no estimate',
  (select bool_and(d -> 'estimate' = 'null'::jsonb or not (d ? 'estimate'))
     from jsonb_array_elements((public.site_available('PIAPIAPIA2', '20000000-0000-0000-0000-00000000eb01',
            (select id from public.services where name = 'Haircut Coat, up to 20 lb'), null, 7)) -> 'days') d));

-- A recent regular again, so any open time will do (over 12 weeks gets only the last spot of the day).
update public.appointments set starts_at = now() - interval '20 days', ends_at = now() - interval '20 days' + interval '1 hour'
 where id = '30000000-0000-0000-0000-00000000eb01';
create temp table hold_book as
select t as starts, (select id from public.services where name = 'Haircut Coat, up to 20 lb') as svc from generate_series(30, 55) n  -- past the other tests' visits, which depend on the time of day
  cross join lateral private.client_starts('20000000-0000-0000-0000-00000000eb01',
    (select id from public.services where name = 'Haircut Coat, up to 20 lb'), (now() at time zone 'America/Toronto')::date + n) t
 limit 1;
grant select on hold_book to anon;
set role anon;
select pg_temp.check('estimate pending: a booking waits for an OK and shows no price, even with instant booking on',
  (select r ->> 'status' = 'requested' and r -> 'estimate' = 'null'::jsonb
     from (select public.site_book(jsonb_build_object('code', 'PIAPIAPIA2', 'pet', '20000000-0000-0000-0000-00000000eb01',
             'service', svc,
             'start', to_char(starts at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'))) r from hold_book) x));
reset role;
select pg_temp.check('estimate pending: the request tells staff why it is waiting',
  exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-00000000eb01'
          and details ->> 'booked' = 'Waiting for approval (estimate pending: Discuss coat options)'));

-- Off hold, with a booked visit: the text uses that visit's estimate
update public.pets set estimate_hold = null where id = '20000000-0000-0000-0000-00000000eb01';
update public.appointments set status = 'booked' where client_id = '10000000-0000-0000-0000-00000000eb01' and status = 'requested';
set role service_role;
select public.texts_incoming('+19055550192', 'how much will Rex cost?', 'AC-e-4');
reset role;
select pg_temp.check('booked: the price text uses the booked visit''s estimate',
  exists (select 1 from public.messages where phone = '+19055550192' and template = 'helper_price_booked'
          and body like '%Rex''s estimate for % is $% + HST. Estimates are subject to change based on condition.%'));

set role anon;
select pg_temp.check('online booking reports the pet''s kept price, not the menu price',
  (select (r -> 'days' -> 0 ->> 'estimate')::numeric in (120.99, 99, 153.99)
     from (select public.site_available('PIAPIAPIA2', '20000000-0000-0000-0000-00000000eb01',
            (select svc from hold_book), null, 1) r) x));
reset role;

-- Take the test visit off the calendar, so later tests still find quiet days.
reset role;
set session_replication_role = replica;
update public.appointments set status = 'cancelled' where client_id = '10000000-0000-0000-0000-00000000eb01' and status in ('booked', 'requested');
set session_replication_role = origin;
