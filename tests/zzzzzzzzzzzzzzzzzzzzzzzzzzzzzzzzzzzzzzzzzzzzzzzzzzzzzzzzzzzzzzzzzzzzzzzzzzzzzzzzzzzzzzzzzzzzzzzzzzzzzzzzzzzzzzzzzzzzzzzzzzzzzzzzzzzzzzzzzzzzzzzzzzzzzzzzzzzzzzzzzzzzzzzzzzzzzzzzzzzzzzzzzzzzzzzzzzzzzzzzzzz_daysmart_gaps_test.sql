-- Tests: a client whose visits came from DaySmart is treated like a client booked here (Dec 29).
-- Client 1 has visits made here, client 2 the same visits as DaySmart lines (no menu service). The latest one was never closed.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
do $$ begin perform set_config('app.no_texts', 'on', true); end $$;
update booking_rules set active=true;
insert into app_settings values('client_add_ons','true') on conflict(key) do update set value='true';
update app_settings set value='"instant_on_plan"' where key='client_booking';
delete from appointments where starts_at>now();
-- N = visits made here, D = same visits from DaySmart
insert into clients(id,first_name,phone,email,address,alternate_contact,link_code)
select ('1000000'||k||'-0000-0000-0000-00000000aa01')::uuid, n, '905-555-08'||k||'1', n||'@x.ca','4 Main St, Holland Landing ON L9N 1A1','Sam, 905-555-0100','TESTGAP00'||k
 from (values(1,'Native'),(2,'Daysm'),(3,'Filler')) v(k,n);
insert into pets(id,client_id,name,species,breed,weight_lbs,age_note,coat_type)
select ('2000000'||k||'-0000-0000-0000-00000000aa01')::uuid,('1000000'||k||'-0000-0000-0000-00000000aa01')::uuid,'Pet'||k,'dog','Shih Tzu',15,'3 years','full' from generate_series(1,3) k;
insert into pet_health(pet_id,vet_clinic,rabies_status) select id,'HLAH','vaccinated' from pets where id::text like '2000000%aa01';
insert into agreements(client_id,policy_version,policies,signed_as,privacy_consent) select id,private.current_policy_version(),private.required_policies(),first_name,true from clients where id::text like '1000000%aa01';
create temp table sv as select (select id from services where name='Haircut Coat, up to 20 lb') g, (select id from services where name='Monthly Nail Trim Program') n;
grant select on sv to anon, authenticated;
set session_replication_role=replica;
-- 8 past grooms every 5 weeks, last 5 weeks ago less
insert into appointments(id,client_id,starts_at,ends_at,status,source,allow_overlap,daysmart_ticket_id)
select gen_random_uuid(),('1000000'||k||'-0000-0000-0000-00000000aa01')::uuid, date_trunc('day',now())-(j*35)*interval '1 day'+interval '16 hours', date_trunc('day',now())-(j*35)*interval '1 day'+interval '18 hours',case when j=1 and k=2 then 'booked' else 'done' end,case k when 1 then 'staff' else 'daysmart' end,true,case k when 2 then 'tk'||j end from generate_series(1,8) j, generate_series(1,2) k;
insert into appointment_items(appointment_id,pet_id,service_id,description,quoted_price,final_price,planned_minutes)
select a.id, replace(a.client_id::text,'1000000','2000000')::uuid, case when a.source='staff' then g end, case when a.source='staff' then 'Haircut Coat, up to 20 lb' else 'Small Full Service Grooming' end,88,88,120 from appointments a, sv where client_id::text like '1000000%aa01';
insert into pet_kept_prices(pet_id,kind,price) select ('2000000'||k||'-0000-0000-0000-00000000aa01')::uuid, kd, pr from generate_series(1,2) k,(values('groom',88),('nails',21)) v(kd,pr);
create temp table dd as select g::date d, row_number() over(order by g) n from generate_series(current_date+14,current_date+58,interval '1 day') g where extract(isodow from g) between 1 and 4 and not exists(select 1 from closed_days c where c.day=g::date) limit 12;
grant select on dd to anon, authenticated;
-- filler day: visits 9-10 and 13-14:30 with Ellice on each day
insert into appointments(id,client_id,starts_at,ends_at,status,source,allow_overlap)
select gen_random_uuid(),'10000003-0000-0000-0000-00000000aa01',(d+t)at time zone 'America/Toronto',(d+t)at time zone 'America/Toronto'+interval '1 hour','booked','staff',true from dd,(values(time '09:00'),(time '15:00')) v(t);
insert into appointment_staff(appointment_id,staff_id) select id,'00000000-0000-0000-0000-00000000000e' from appointments where client_id='10000003-0000-0000-0000-00000000aa01';
insert into appointment_items(appointment_id,pet_id,service_id,description,quoted_price,planned_minutes) select id,'20000003-0000-0000-0000-00000000aa01',g,'Haircut Coat, up to 20 lb',88,60 from appointments,sv where client_id='10000003-0000-0000-0000-00000000aa01';
-- upcoming: one groom + one nail visit each
insert into appointments(id,client_id,starts_at,ends_at,status,source,allow_overlap)
select ('3000000'||k||'-0000-0000-0000-00000000aa0'||w)::uuid,('1000000'||k||'-0000-0000-0000-00000000aa01')::uuid,(d+case w when 1 then time '11:00' else time '14:45' end)at time zone 'America/Toronto',(d+case w when 1 then time '13:00' else time '15:00' end)at time zone 'America/Toronto','booked',case k when 1 then 'staff' else 'daysmart' end,true from generate_series(1,2) k, generate_series(1,2) w join dd on n=w+(w-1)*1;
insert into appointment_staff select id,'00000000-0000-0000-0000-00000000000e' from appointments where id::text like '3000000%aa0_';
insert into appointment_items(appointment_id,pet_id,service_id,description,quoted_price,planned_minutes)
select a.id,replace(a.client_id::text,'1000000','2000000')::uuid,case when a.source='staff' then case when a.id::text like '%aa01' then g else n end end,
 case when a.source='staff' then case when a.id::text like '%aa01' then 'Haircut Coat, up to 20 lb' else 'Monthly Nail Trim Program' end else case when a.id::text like '%aa01' then 'Small Full Service Grooming' else 'Nail Trim  Program' end end,
 case when a.id::text like '%aa01' then 88 else 21 end, case when a.id::text like '%aa01' then 120 else 15 end from appointments a,sv where a.id::text like '3000000%aa0_';
set session_replication_role=origin;

create temp table snap as select id, quoted_price, final_price, service_id, description from appointment_items;
create temp table r(k text, n jsonb, d jsonb); grant all on r to anon, authenticated;
create function pg_temp.n(j jsonb) returns jsonb language sql as $$ select to_jsonb(coalesce(sum(jsonb_array_length(x->'times')),0)) from jsonb_array_elements(j->'days') x $$;
set local role anon;
insert into r select 'book', pg_temp.n(site_available('TESTGAP001','20000001-0000-0000-0000-00000000aa01',(select g from sv),(select min(d) from dd),14)), pg_temp.n(site_available('TESTGAP002','20000002-0000-0000-0000-00000000aa01',(select g from sv),(select min(d) from dd),14));
insert into r select 'move', pg_temp.n(site_available_flagged('TESTGAP001','20000001-0000-0000-0000-00000000aa01',(select g from sv),(select min(d) from dd),14,false,'30000001-0000-0000-0000-00000000aa01')), pg_temp.n(site_available_flagged('TESTGAP002','20000002-0000-0000-0000-00000000aa01',(select g from sv),(select min(d) from dd),14,false,'30000002-0000-0000-0000-00000000aa01'));
insert into r select 'opts', site_booking_options('TESTGAP001')->'pets'->0, site_booking_options('TESTGAP002')->'pets'->0;
insert into r select 'same', site_recommend('{"code":"TESTGAP001","pet":"20000001-0000-0000-0000-00000000aa01","want":"same"}')->'service', site_recommend('{"code":"TESTGAP002","pet":"20000002-0000-0000-0000-00000000aa01","want":"same"}')->'service';
insert into r select 'vip', site_rewards('TESTGAP001')->'pets'->0->'free_visit', site_rewards('TESTGAP002')->'pets'->0->'free_visit';
insert into r select 'hist', site_history('TESTGAP001')->'visits', site_history('TESTGAP002')->'visits';
insert into r select 'addons', (select jsonb_agg(i->>'name' order by i->>'name') from jsonb_array_elements(site_add_ons('TESTGAP001','30000001-0000-0000-0000-00000000aa01')->'pets'->0->'items') i), (select jsonb_agg(i->>'name' order by i->>'name') from jsonb_array_elements(site_add_ons('TESTGAP002','30000002-0000-0000-0000-00000000aa01')->'pets'->0->'items') i);
reset role;
select pg_temp.check('DG1: a DaySmart regular sees the same open times to book a groom', (select n = d and n::text::int > 0 from r where k='book'));
select pg_temp.check('DG2: and the same open times to move one', (select n = d and n::text::int > 0 from r where k='move'));
select pg_temp.check('DG3: booking knows their last groom and offers the same thing again', (select d->>'groomDays' = n->>'groomDays' and d->>'lastService' = n->>'lastService' and d->>'lastService' is not null from r where k='opts'));
select pg_temp.check('DG4: "Same as last time" gives the same service and price', (select n = d from r where k='same'));
select pg_temp.check('DG5: the VIP Touch-Up Visit is open to both', (select n = d and d = '"ok"' from r where k='vip'));
select pg_temp.check('DG6: a past DaySmart visit that was never closed shows, with no paid amount', (select jsonb_array_length(n) = 8 and jsonb_array_length(d) = 8 and d->0->'paid' is not distinct from 'null'::jsonb from r where k='hist'));
select pg_temp.check('DG7: the same add-ons are offered', (select n = d and d ? 'Spa Upgrade' and d ? 'Extra Deshedding' from r where k='addons'));
select pg_temp.check('DG8: the text helper knows the usual service', private.usual_service('20000002-0000-0000-0000-00000000aa01') = private.usual_service('20000001-0000-0000-0000-00000000aa01'));
select pg_temp.check('DG9: nothing above changed a visit, price or wording, or closed the visit',
  not exists (select 1 from snap s join appointment_items i on i.id = s.id where (s.quoted_price, s.final_price, s.service_id, s.description) is distinct from (i.quoted_price, i.final_price, i.service_id, i.description))
  and (select count(*) = 1 from appointments where client_id = '10000002-0000-0000-0000-00000000aa01' and status = 'booked' and starts_at < now()));

-- Staff change the service on a DaySmart nail line: the kept price stays.
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-00000000000e","role":"authenticated"}',true), set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000000e',true) \g /dev/null
set local role authenticated;
select change_item_service((select id from appointment_items where appointment_id='30000002-0000-0000-0000-00000000aa02'),(select n from sv)) \g /dev/null
reset role;
select pg_temp.check('DG10: a service change on a DaySmart nail visit keeps the kept price ($21)', (select quoted_price = 21 and service_id = (select n from sv) from appointment_items where appointment_id='30000002-0000-0000-0000-00000000aa02'));

-- Words clients read.
select pg_temp.check('DG11: service words show, staff notes and names show as "Visit"',
  private.daysmart_words('Nail Trim  Program') = 'Nail Trim Program' and private.daysmart_words('Medium - Large Dog Short Haired Bath') = 'Medium - Large Dog Short Haired Bath'
  and private.daysmart_words('SOMEBODY $ CHARGE MORE!!!') = 'Visit' and private.daysmart_words('Large Full Service Grooming NO SHOW') = 'Visit' and private.daysmart_words(null) = 'Visit');

-- Coat not on file: ask, never guess and save.
update pets set coat_type = null where id = '20000002-0000-0000-0000-00000000aa01';
update appointments set status = 'cancelled' where id in ('30000002-0000-0000-0000-00000000aa01','30000002-0000-0000-0000-00000000aa02');
truncate r;
set local role anon;
insert into r select 'opts', null, site_booking_options('TESTGAP002')->'pets'->0;
insert into r select 'nocoat', null, site_recommend('{"code":"TESTGAP002","pet":"20000002-0000-0000-0000-00000000aa01","want":"same"}');
reset role;
select pg_temp.check('DG12: with no coat on file the site asks for it, and no guess is saved', (select (d->>'sameNeedsCoat')::boolean from r where k='opts')
  and (select d->>'outcome' = 'look' from r where k='nocoat') and (select coat_type is null from pets where id = '20000002-0000-0000-0000-00000000aa01'));
set local role anon;
insert into r select 'coat', null, site_recommend('{"code":"TESTGAP002","pet":"20000002-0000-0000-0000-00000000aa01","want":"same","coat":"full"}');
reset role;
select pg_temp.check('DG13: with the coat answered it books', (select d->'service'->>'name' = 'Haircut Coat, up to 20 lb' from r where k='coat'));

-- A real first-timer is still a first-timer; a future DaySmart visit does not count as history.
delete from appointments where client_id = '10000002-0000-0000-0000-00000000aa01' and starts_at < now();
select pg_temp.check('DG14: a pet with no past visit is still new to us', private.booking_rule('20000002-0000-0000-0000-00000000aa01',(select g from sv),current_date,'within8')->>'why' = 'new');
rollback;
