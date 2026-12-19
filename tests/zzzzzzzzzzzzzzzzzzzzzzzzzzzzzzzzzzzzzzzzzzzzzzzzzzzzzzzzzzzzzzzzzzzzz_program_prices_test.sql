-- Tests: program prices = an approved year plan; one price rule everywhere (paste-in 107).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.booking_rules set active = false where key in ('short_visits_beside', 'condense_days');

-- ---- Menu ----
select pg_temp.check('107a: à la carte prices: Then Some $59; everything but the bath $99 / $119 / cat $99 / large cat $159',
  (select alacarte_price from public.services where name = 'Nail Trim and Then Some (nails, eyes, ears)') = 59
  and (select alacarte_price from public.services where name = 'Everything but the bath, dog up to 40 lb') = 99
  and (select alacarte_price from public.services where name = 'Everything but the bath, dog over 40 lb') = 119
  and (select alacarte_price from public.services where name = 'Feline Everything but the bath') = 99
  and (select alacarte_price from public.services where name = 'Feline Everything but the bath, large cat') = 159
  and (select base_price from public.services where name = 'Nail Trim and Then Some (nails, eyes, ears)') = 32);
select pg_temp.check('107b: cats by weight: up to 15 lb $129.99 / $159.99 / $139.99; over 15 lb $149.99 / $209.99 / $179.99, Shauntra',
  (select max_lbs = 15 and base_price = 129.99 from public.services where name = 'Short Haired Feline Full Service')
  and (select max_lbs = 15 and base_price = 159.99 from public.services where name = 'Long Haired Feline Full Service')
  and (select max_lbs = 15 and base_price = 139.99 from public.services where name = 'Hairless Feline Full Service')
  and (select base_price = 149.99 and max_lbs is null and coat_type = 'short_hair' from public.services where name = 'Short Haired Feline Full Service, over 15 lb')
  and (select base_price = 209.99 from public.services where name = 'Long Haired Feline Full Service, over 15 lb')
  and (select base_price = 179.99 from public.services where name = 'Hairless Feline Full Service, over 15 lb')
  and (select count(*) = 3 from public.services s join public.service_staff ss on ss.service_id = s.id join public.staff st on st.id = ss.staff_id
        where s.name like '%Feline Full Service, over 15 lb' and st.display_name = 'Shauntra'));
select pg_temp.check('107c: Brushing / Combing tiers $15/$30/$45 (dog), $20/$40/$60 (cat); spot matting = top tier; 20 min; only the starting tier online',
  (select array_agg(base_price order by sort_order) = array[15, 30, 45, 45]::numeric[] from public.services
    where name in ('Brushing / Combing', 'Brushing / Combing, moderate', 'Brushing / Combing, heavy', 'Small Area Matting Removal'))
  and (select array_agg(base_price order by sort_order) = array[20, 40, 60, 60]::numeric[] from public.services
    where name in ('Feline Combing and Deshedding', 'Feline Combing and Deshedding, moderate', 'Feline Combing and Deshedding, heavy', 'Feline Small Area Matting Removal'))
  and not exists (select 1 from public.services where (name ilike '%Brushing / Combing%' or name ilike '%Small Area Matting Removal') and planned_minutes <> 20)
  and (select bool_and(online_bookable = (name not like '%moderate' and name not like '%heavy')) from public.services where name ilike '%Brushing / Combing%'));
select pg_temp.check('107d: dogs = Ellice, cats = Shauntra for the new à la carte lines; the old per-10-minute and $39 lines are archived',
  (select bool_and(st.display_name = case when s.species = 'dog' then 'Ellice' else 'Shauntra' end) and count(*) = 8
     from public.services s join public.service_staff ss on ss.service_id = s.id join public.staff st on st.id = ss.staff_id
    where s.name ilike '%Brushing / Combing%' or s.name ilike '%Combing and Deshedding%' or s.name ilike '%Small Area Matting Removal')
  and (select bool_and(not active) from public.services where name in ('Brushing, per 10 minutes', 'Feline Combing, per 10 minutes', 'Small Area / Spot Matting Removal')));
set role anon;
create temp table pl107 as select public.site_price_list() r;
reset role;
select pg_temp.check('107e: the public menu shows both prices for monthly services, and nothing archived',
  (select (e ->> 'alacarte')::numeric = 59 from pl107, jsonb_array_elements(r) e where e ->> 'name' = 'Nail Trim and Then Some (nails, eyes, ears)')
  and not exists (select 1 from pl107, jsonb_array_elements(r) e where e ->> 'name' in ('Brushing, per 10 minutes', 'Brushing / Combing, heavy')));

-- ---- The rule ----
-- Transition off (tested on its own below).
update public.app_settings set value = '{"visitsBefore": "2000-01-01", "until": null}' where key = 'program_grace';
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-000000107a01', 'TEST Plany', '905-555-1071');
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-000000107a01', '10000000-0000-0000-0000-000000107a01', 'OnPlan', 'dog', 20),
  ('20000000-0000-0000-0000-000000107a02', '10000000-0000-0000-0000-000000107a01', 'NoPlan', 'dog', 20),
  ('20000000-0000-0000-0000-000000107a03', '10000000-0000-0000-0000-000000107a01', 'NailPlan', 'dog', 20),
  ('20000000-0000-0000-0000-000000107a04', '10000000-0000-0000-0000-000000107a01', 'OldClient', 'dog', 20);
create temp table s107 as select
  (select id from public.services where name = 'Nail Trim and Then Some (nails, eyes, ears)') ts,
  (select id from public.services where name = 'Nail Trim, single') single,
  (select id from public.services where name = 'Nail Trim, 4-week plan') four,
  (select id from public.services where name = 'Nail Trim, up to 8-week plan') eight,
  (current_date + 30) d;
-- History: every pet had a Then Some / nail visit 20 days before day d (and NoPlan too).
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-000000107b0' || n)::uuid, '10000000-0000-0000-0000-000000107a01',
       ((select d from s107) - 20 + time '10:00') at time zone 'America/Toronto', ((select d from s107) - 20 + time '10:30') at time zone 'America/Toronto',
       case when n = 4 then 'done' else 'booked' end, true
  from generate_series(1, 4) n;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-000000107b0' || n)::uuid, ('20000000-0000-0000-0000-000000107a0' || n)::uuid,
       case when n = 3 then (select four from s107) else (select ts from s107) end, 'Monthly', 32
  from generate_series(1, 4) n;
-- An old done visit long ago for OldClient (before the transition date tested later).
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000107b09', '10000000-0000-0000-0000-000000107a01', now() - interval '400 days', now() - interval '400 days' + interval '30 minutes', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000107b09', '20000000-0000-0000-0000-000000107a04', (select ts from s107), 'Monthly', 32);
set session_replication_role = origin;
-- Approved year plans: OnPlan = Then Some every 4 weeks; NailPlan = nails up to every 8 weeks.
insert into public.schedule_plans (id, client_id, pet_id, service_id, interval_weeks, status) values
  ('40000000-0000-0000-0000-000000107c01', '10000000-0000-0000-0000-000000107a01', '20000000-0000-0000-0000-000000107a01', (select ts from s107), 4, 'approved'),
  ('40000000-0000-0000-0000-000000107c03', '10000000-0000-0000-0000-000000107a01', '20000000-0000-0000-0000-000000107a03', (select four from s107), 4, 'approved');
insert into public.schedule_plan_items (plan_id, starts_at)
select p, ((select d from s107) + 7 * k + time '10:00') at time zone 'America/Toronto'
  from unnest(array['40000000-0000-0000-0000-000000107c01', '40000000-0000-0000-0000-000000107c03']::uuid[]) p, generate_series(0, 8) k;

select pg_temp.check('107f: on an approved year plan and on schedule (20 days): program price $32',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a01', ts, d) ->> 'price')::numeric = 32
      and private.program_pick('20000000-0000-0000-0000-000000107a01', ts, d) ->> 'rule' = 'program' from s107));
select pg_temp.check('107g: on the plan but late (50 days on a 4-week plan): the à la carte price $59',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a01', ts, d + 30) ->> 'price')::numeric = 59 from s107));
select pg_temp.check('107h: no year plan: à la carte $59, single nails $44 (even 20 days after the last visit)',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a02', ts, d) ->> 'price')::numeric = 59
      and (private.program_pick('20000000-0000-0000-0000-000000107a02', single, d) ->> 'price')::numeric = 44
      and private.program_pick('20000000-0000-0000-0000-000000107a02', single, d) ->> 'rule' = 'regular' from s107));
select pg_temp.check('107i (113: 4 weeks only): nail year plan: 20 or 31 days = $25; 32 days or more = single $44',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a03', single, d) ->> 'service')::uuid = four
      and (private.program_pick('20000000-0000-0000-0000-000000107a03', single, d + 11) ->> 'price')::numeric = 25
      and (private.program_pick('20000000-0000-0000-0000-000000107a03', single, d + 12) ->> 'service')::uuid = single
      and (private.program_pick('20000000-0000-0000-0000-000000107a03', single, d + 12) ->> 'price')::numeric = 44 from s107));
select pg_temp.check('107j: other services keep their own rules (the one price function falls back to the menu / kept price)',
  private.program_pick('20000000-0000-0000-0000-000000107a01', (select id from public.services where name = 'Short Coat, up to 20 lb'), current_date) is null
  and private.service_price('20000000-0000-0000-0000-000000107a01', (select id from public.services where name = 'Short Coat, up to 20 lb'), current_date, 0) = 65.99);

-- Transition: a pet with a monthly visit before the cut-off keeps today's price (no year plan needed).
update public.app_settings set value = jsonb_build_object('visitsBefore', current_date - 100, 'until', null) where key = 'program_grace';
select pg_temp.check('107k: transition: an existing monthly client without a plan keeps the program price ($32)',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a04', ts, d) ->> 'price')::numeric = 32 from s107));
update public.app_settings set value = jsonb_build_object('visitsBefore', current_date - 100, 'until', current_date) where key = 'program_grace';
select pg_temp.check('107l: … until the transition ends (then à la carte $59)',
  (select (private.program_pick('20000000-0000-0000-0000-000000107a04', ts, d) ->> 'price')::numeric = 59 from s107));
update public.app_settings set value = '{"visitsBefore": "2000-01-01", "until": null}' where key = 'program_grace';

-- ---- Every booking path gets the same price (trigger) ----
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap)
select ('30000000-0000-0000-0000-000000107d0' || n)::uuid, '10000000-0000-0000-0000-000000107a01',
       ((select d from s107) + time '14:00') at time zone 'America/Toronto', ((select d from s107) + time '14:30') at time zone 'America/Toronto',
       'booked', case when n = 4 then 'daysmart' else 'staff' end, true
  from generate_series(1, 4) n;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000107d01', '20000000-0000-0000-0000-000000107a01', (select ts from s107), 'Nail Trim and Then Some (nails, eyes, ears)', 1),
  ('30000000-0000-0000-0000-000000107d02', '20000000-0000-0000-0000-000000107a02', (select ts from s107), 'Nail Trim and Then Some (nails, eyes, ears)', 1),
  ('30000000-0000-0000-0000-000000107d03', '20000000-0000-0000-0000-000000107a03', (select single from s107), 'Nail Trim, single', 1),
  ('30000000-0000-0000-0000-000000107d04', '20000000-0000-0000-0000-000000107a02', (select ts from s107), 'Imported', 32);
select pg_temp.check('107m: a new line gets the rule price: on plan $32 (program), no plan $59 (regular)',
  (select quoted_price = 32 and price_rule = 'program' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d01')
  and (select quoted_price = 59 and price_rule = 'regular' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d02'));
select pg_temp.check('107n: nails on a plan: the line becomes "Nail Trim, 4-week plan" at $25',
  (select service_id = (select four from s107) and description = 'Nail Trim, 4-week plan' and quoted_price = 25
     from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d03'));
select pg_temp.check('107o: DaySmart imports keep their price and are never re-priced',
  (select quoted_price = 32 and price_rule is null from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d04'));

-- A visit that moves off the schedule is re-priced (and logged); a price staff typed in is left alone.
update public.appointment_items set quoted_price = 28 where appointment_id = '30000000-0000-0000-0000-000000107d03';
select pg_temp.check('107p: staff typed a price: marked as staff',
  (select price_rule = 'staff' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d03'));
update public.appointments set starts_at = starts_at + interval '30 days', ends_at = ends_at + interval '30 days'
 where id in ('30000000-0000-0000-0000-000000107d01', '30000000-0000-0000-0000-000000107d03');
select pg_temp.check('107q (108 rule): moved off the 4-week schedule: price STAYS $32, $59 waits for the client''s OK, staff get a Price check',
  (select quoted_price = 32 and price_pending = 59 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d01')
  and exists (select 1 from public.requests r join public.appointment_items i on i.id = (r.details ->> 'priceCheck')::uuid
               where i.appointment_id = '30000000-0000-0000-0000-000000107d01' and r.kind = 'other' and not r.done
                 and r.details ->> 'draft' like '%keep the program price (starting at $32 plus HST)%'));
select pg_temp.check('107r: … the staff-typed price stays $28',
  (select quoted_price = 28 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d03'));
update public.appointments set starts_at = starts_at - interval '30 days', ends_at = ends_at - interval '30 days'
 where id = '30000000-0000-0000-0000-000000107d01';
select pg_temp.check('107s: moved back onto the schedule: $32, nothing waiting, the Price check closes by itself',
  (select quoted_price = 32 and price_rule = 'program' and price_pending is null from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d01')
  and not exists (select 1 from public.requests r join public.appointment_items i on i.id = (r.details ->> 'priceCheck')::uuid
                   where i.appointment_id = '30000000-0000-0000-0000-000000107d01' and not r.done));
-- The earlier visit is cancelled: the next one is now more than 35 days after the last visit.
update public.appointments set status = 'cancelled' where id = '30000000-0000-0000-0000-000000107b01';
select pg_temp.check('107t (108 rule): the visit before it is cancelled by the client: price stays $32, $59 waits for an OK',
  (select quoted_price = 32 and price_pending = 59 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000107d01'));

-- ---- Year plan card: program price + the price if a visit moves off the schedule ----
insert into public.clients (id, first_name, phone, link_code) values ('10000000-0000-0000-0000-000000107a05', 'TEST Card', '905-555-1075', 'CARDYY1075');
insert into public.pets (id, client_id, name, species, weight_lbs) values ('20000000-0000-0000-0000-000000107a05', '10000000-0000-0000-0000-000000107a05', 'Cardy', 'dog', 20);
insert into public.schedule_plans (client_id, pet_id, service_id, interval_weeks, status) values
  ('10000000-0000-0000-0000-000000107a05', '20000000-0000-0000-0000-000000107a05', (select ts from s107), 4, 'sent'),
  ('10000000-0000-0000-0000-000000107a05', '20000000-0000-0000-0000-000000107a05', (select single from s107), 4, 'sent');
set role anon;
create temp table pc107 as select public.site_plans('CARDYY1075') r;
reset role;
select pg_temp.check('107u: the plan card shows the program price and the regular price (Then Some $32 / $59; nails every 4 weeks $25 / $44)',
  (select bool_and(case when e ->> 'service' like 'Nail Trim and Then Some%' then (e ->> 'estimate')::numeric = 32 and (e ->> 'regular')::numeric = 59
                        else (e ->> 'estimate')::numeric = 25 and (e ->> 'regular')::numeric = 44 end) and count(*) = 2
     from pc107, jsonb_array_elements(r -> 'plans') e));
update public.app_settings set value = '{"visitsBefore": "2026-12-13", "until": null}' where key = 'program_grace';

-- ---- The client's booking screen shows the same price ----
update public.app_settings set value = '{"visitsBefore": "2000-01-01", "until": null}' where key = 'program_grace';
update public.clients set email = 'p@x.ca', address = '1 Main St, Holland Landing ON L9N 1A1', alternate_contact = 'Sam, 905-555-0100', link_code = 'PLANYY1071'
 where id = '10000000-0000-0000-0000-000000107a01';
update public.pets set breed = 'Beagle', age_note = '3 years', coat_type = 'short' where client_id = '10000000-0000-0000-0000-000000107a01';
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where client_id = '10000000-0000-0000-0000-000000107a01';
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select '10000000-0000-0000-0000-000000107a01', private.current_policy_version(), private.required_policies(), 'Test', true;
-- NailPlan's nail visit 20 days ago is done (so it counts from today).
set session_replication_role = replica;
update public.appointments set status = 'done', starts_at = now() - interval '20 days', ends_at = now() - interval '20 days' + interval '30 minutes'
 where id = '30000000-0000-0000-0000-000000107b03';
update public.schedule_plan_items set starts_at = starts_at - interval '30 days' where plan_id = '40000000-0000-0000-0000-000000107c03';
set session_replication_role = origin;
set role anon;
create temp table r107 as select
  public.site_recommend(jsonb_build_object('code', 'PLANYY1071', 'pet', '20000000-0000-0000-0000-000000107a02', 'want', 'nails_plus')) noplan,
  public.site_recommend(jsonb_build_object('code', 'PLANYY1071', 'pet', '20000000-0000-0000-0000-000000107a03', 'want', 'nails')) nailplan;
reset role;
select pg_temp.check('107v: booking screen: no plan = Then Some starting at $59 (program price $32 shown for the hint)',
  (select (noplan -> 'service' ->> 'price')::numeric = 59 and noplan -> 'service' ->> 'priceRule' = 'regular'
          and (noplan -> 'service' ->> 'programPrice')::numeric = 32 from r107));
select pg_temp.check('107w: booking screen: nails on a year plan, 20 days since the last visit = Nail Trim, 4-week plan at $25',
  (select nailplan -> 'service' ->> 'name' = 'Nail Trim, 4-week plan' and (nailplan -> 'service' ->> 'price')::numeric = 25
          and nailplan -> 'service' ->> 'priceRule' = 'program' from r107));
update public.app_settings set value = '{"visitsBefore": "2026-12-13", "until": null}' where key = 'program_grace';

-- ---- DaySmart history (imported without a menu link) ----
select pg_temp.check('107x: DaySmart program names are recognised; singles and "Non Monthly" are not',
  private.visit_family(null, 'Nail Trim  Program') = 'nails' and private.visit_family(null, 'Feline Nail Trim Program') = 'nails'
  and private.visit_family(null, 'Nail Trim & Then Some') = 'then_some'
  and private.visit_family(null, 'Feline Nail Trim Extraordinaire') = 'ebb' and private.visit_family(null, 'Nail Trim Extraordinaire') = 'ebb'
  and private.visit_family(null, 'Nail Trim') is null and private.visit_family(null, 'Non Monthly Nail Trim Extraordinaire') is null);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-000000107a06', '10000000-0000-0000-0000-000000107a01', 'DaySmarty', 'cat', 10);
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-000000107e01', '10000000-0000-0000-0000-000000107a01', now() - interval '25 days', now() - interval '25 days' + interval '30 minutes', 'done', 'daysmart', true);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000107e01', '20000000-0000-0000-0000-000000107a06', null, 'Feline Nail Trim Extraordinaire', 77);
set session_replication_role = origin;
update public.app_settings set value = jsonb_build_object('visitsBefore', current_date, 'until', null) where key = 'program_grace';
select pg_temp.check('107y: a DaySmart monthly cat (no plan yet) keeps the program price: everything but the bath $77, not $99',
  (private.program_pick('20000000-0000-0000-0000-000000107a06', (select id from public.services where name = 'Feline Everything but the bath'), current_date) ->> 'price')::numeric = 77);
select pg_temp.check('107z: a DaySmart visit counts as the previous visit (25 days ago)',
  private.last_visit_before('20000000-0000-0000-0000-000000107a06', current_date + 1) = private.local_date(now() - interval '25 days'));
update public.app_settings set value = '{"visitsBefore": "2026-12-13", "until": null}' where key = 'program_grace';
