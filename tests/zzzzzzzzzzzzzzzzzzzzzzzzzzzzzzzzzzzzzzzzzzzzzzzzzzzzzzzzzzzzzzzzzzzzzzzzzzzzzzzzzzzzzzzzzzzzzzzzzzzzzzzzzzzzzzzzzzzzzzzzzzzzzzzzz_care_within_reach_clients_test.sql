-- Tests: Care Within Reach part 2: a YES books the visit, a NO gets a reply, staff can offer an open time,
-- and clients can apply online (SH-18 step 3, Dec 19). Pretend (TEST) households only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000cd0a01', 'TEST ReachA', '905-555-7801', 'REACHA7801'),
  ('10000000-0000-0000-0000-000000cd0a02', 'TEST ReachB', '905-555-7802', 'REACHB7802'),
  ('10000000-0000-0000-0000-000000cd0a03', 'TEST ReachC', '905-555-7803', 'REACHC7803');
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-000000cd0a01', '10000000-0000-0000-0000-000000cd0a01', 'TEST Fern', 'dog', 18),
  ('20000000-0000-0000-0000-000000cd0a02', '10000000-0000-0000-0000-000000cd0a02', 'TEST Moss', 'dog', 22),
  ('20000000-0000-0000-0000-000000cd0a03', '10000000-0000-0000-0000-000000cd0a03', 'TEST Reed', 'dog', 40),
  ('20000000-0000-0000-0000-000000cd0a04', '10000000-0000-0000-0000-000000cd0a03', 'TEST Sage', 'cat', 9);
insert into public.pet_health (pet_id, vet_clinic, rabies_status) select id, 'HLAH', 'vaccinated' from public.pets where id::text like '20000000-0000-0000-0000-000000cd0a0_';
create temp table tcd (k text, ok boolean);
create temp table icd (k text, id uuid);
create temp table rcd (k text, r jsonb);
create temp table wcd (k text, t timestamptz);
grant all on tcd, icd, rcd, wcd to authenticated, anon;
-- A free weekday morning about three weeks out (10:00 Toronto, a Tuesday).
insert into wcd select 'slot', ((date_trunc('week', (now() at time zone 'America/Toronto')) + interval '22 days 10 hours')) at time zone 'America/Toronto';
create temp table keepcd as select key, value from public.app_settings where key in ('texting', 'care_program');
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into icd select 'a', public.staff_care_save(jsonb_build_object('pet', '20000000-0000-0000-0000-000000cd0a01', 'need', 'urgent', 'pick', 25,
  'staff', '00000000-0000-0000-0000-00000000000e',
  'service', (select id from public.services where name = 'Nail Trim and Then Some (nails, eyes, ears)')));
insert into icd select 'b', public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cd0a02", "need": "overdue", "pick": 0}');
select pg_temp.check('CWC1: the visit type to book is saved with the pet',
  (select service_id is not null from public.care_members where id = (select id from icd where k = 'a')));
do $$ begin
  begin perform public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e', (select t from wcd where k = 'slot'), 60, 'dog'); insert into tcd values ('off', false);
  exception when others then insert into tcd values ('off', sqlerrm = 'care_offers_off'); end;
end $$;
select pg_temp.check('CWC2: an open time can''t be offered while offer texts are switched off', (select ok from tcd where k = 'off'));
reset role;
update public.app_settings set value = value || '{"auto_offer": true}' where key = 'care_program';
set role authenticated;
insert into rcd select 'offer', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e', (select t from wcd where k = 'slot'), 60, 'dog');
select pg_temp.check('CWC3: staff offer an open time and it goes to the first pet on the list (Fern)',
  (select (r ->> 'offered')::boolean and r ->> 'to' = 'TEST Fern' from rcd where k = 'offer'));
reset role;
select pg_temp.check('CWC4: the offer text says when the offer runs out, and what NO means',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cd0a01' and template = 'care_offer'
           and body like '%TEST Fern on %' and body like '%Reply YES by %to take it.%' and body like '%Reply NO and you keep your place%'));
reset request.jwt.claim.sub; reset role;
select public.texts_incoming('905-555-7801', 'YES', 'care2-yes-1');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e'; set role authenticated;
select pg_temp.check('CWC5: YES books the visit right then: that time, that groomer, the chosen visit type, marked as a program visit',
  (select count(*) = 1 from public.appointments a join public.care_visits v on v.appointment_id = a.id
    join public.appointment_items i on i.appointment_id = a.id join public.appointment_staff x on x.appointment_id = a.id
    where a.client_id = '10000000-0000-0000-0000-000000cd0a01' and a.status = 'booked' and a.starts_at = (select t from wcd where k = 'slot')
      and v.kind = 'reset' and i.description like 'Nail Trim and Then Some%' and x.staff_id = '00000000-0000-0000-0000-00000000000e')
  and (select status = 'accepted' and booked_appointment is not null from public.care_offers where member_id = (select id from icd where k = 'a')));
select pg_temp.check('CWC6: they get the usual "is booked" text, not a "holding" one',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cd0a01' and template = 'approved')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cd0a01' and template = 'care_offer_yes'));
set role authenticated;
do $$ begin
  begin perform public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e', (select t from wcd where k = 'slot'), 30, 'dog'); insert into tcd values ('taken', false);
  exception when others then insert into tcd values ('taken', sqlerrm = 'care_time_taken'); end;
end $$;
select pg_temp.check('CWC7: a time that is already booked can''t be offered', (select ok from tcd where k = 'taken'));
-- A second open time: Moss is next. No visit type chosen for Moss, so a YES would hold; here Moss says NO.
insert into rcd select 'offer2', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e', (select t + interval '2 hours' from wcd where k = 'slot'), 60, 'dog');
reset role;
reset request.jwt.claim.sub; reset role;
select public.texts_incoming('905-555-7802', 'No', 'care2-no-1');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e'; set role authenticated;
select pg_temp.check('CWC8: NO gets a reply, and Moss keeps their place on the list',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cd0a02' and template = 'care_offer_no')
  and (select status = 'declined' from public.care_offers where member_id = (select id from icd where k = 'b'))
  and (select status = 'waiting' from public.care_members where id = (select id from icd where k = 'b')));
-- No visit type chosen: YES still books, for the whole offered time.
set role authenticated;
insert into rcd select 'offer3', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e', (select t + interval '1 day' from wcd where k = 'slot'), 60, 'dog');
reset role;
reset request.jwt.claim.sub; reset role;
select public.texts_incoming('905-555-7802', 'yes', 'care2-yes-2');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e'; set role authenticated;
select pg_temp.check('CWC9: with no visit type chosen, YES still books: a Care Within Reach visit for the whole offered time',
  (select count(*) = 1 from public.care_offers where member_id = (select id from icd where k = 'b') and status = 'accepted' and booked_appointment is not null)
  and (select count(*) = 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
        where a.client_id = '10000000-0000-0000-0000-000000cd0a02' and a.status = 'booked' and a.ends_at - a.starts_at = interval '60 minutes'
          and i.service_id is null and i.description = 'Care Within Reach visit')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cd0a02' and template = 'care_offer_yes'));

-- Applying online. Off: nothing shows and nothing is taken.
set role anon;
select pg_temp.check('CWC10: while applications are off the client site gets "off" and can''t apply',
  public.site_care('REACHC7803') = '{"on": false}'::jsonb
  and public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a03", "pick": 40, "honour": true, "agree": true, "signed_as": "TEST ReachC"}') ->> 'why' = 'off');
reset role;
update public.app_settings set value = value || '{"applications": "on"}' where key = 'care_program';
set role anon;
select pg_temp.check('CWC11: on: the page gets the form, the amounts to choose from and the client''s own pets',
  (select (r ->> 'on')::boolean and jsonb_array_length(r #> '{form,points}') = 10 and r #> '{picks,small}' = '[0, 25, 50]'::jsonb
      and jsonb_array_length(r -> 'pets') = 2 and (r ->> 'known')::boolean from (select public.site_care('REACHC7803') as r) x)
  and (select jsonb_array_length(r -> 'pets') = 0 and not (r ->> 'known')::boolean from (select public.site_care(null) as r) x));
select pg_temp.check('CWC12: the honour line and a signature are both needed',
  public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a03", "pick": 40, "agree": true, "signed_as": "TEST ReachC"}') ->> 'why' = 'honour'
  and public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a03", "pick": 40, "honour": true, "agree": true, "signed_as": " "}') ->> 'why' = 'sign'
  and public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a01", "pick": 40, "honour": true, "agree": true, "signed_as": "TEST ReachC"}') ->> 'why' = 'pet');
insert into rcd select 'apply', public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a03", "pick": 40, "honour": true, "agree": true,
  "signed_as": "TEST ReachC", "needs": ["matting", "nails", "made-up"], "note": "TEST note", "referred_by": "TEST clinic"}');
insert into rcd select 'again', public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a03", "pick": 0, "honour": true, "agree": true, "signed_as": "TEST ReachC"}');
reset role;
select pg_temp.check('CWC13: an application is saved as "applied" with what they ticked, their amount and the signed form; a second one is refused',
  (select (r ->> 'ok')::boolean from rcd where k = 'apply') and (select r ->> 'why' = 'already' from rcd where k = 'again')
  and (select status = 'applied' and source = 'client' and pick = 40 and needs = array['matting', 'nails'] and consent_at is not null
          and consent_name = 'TEST ReachC' and consent_version like 'Care Within Reach form v1%' and referred_by = 'TEST clinic'
     from public.care_members where pet_id = '20000000-0000-0000-0000-000000cd0a03'));
set role authenticated;
select pg_temp.check('CWC14: staff see it under applications, not on the waiting list',
  exists (select 1 from jsonb_array_elements(public.staff_care_board() -> 'applied') x where x ->> 'pet' = 'TEST Reed' and x -> 'needs' = '["matting", "nails"]'::jsonb)
  and not exists (select 1 from jsonb_array_elements(public.staff_care_board() -> 'waiting') x where x ->> 'pet' = 'TEST Reed'));
select public.staff_care_action((select id from public.care_members where pet_id = '20000000-0000-0000-0000-000000cd0a03'), 'waiting');
select pg_temp.check('CWC15: putting them on the list starts their place in line now',
  (select status = 'waiting' and listed_at > now() - interval '1 minute' from public.care_members where pet_id = '20000000-0000-0000-0000-000000cd0a03'));
reset role;
update public.app_settings set value = value || '{"applications": "paused"}' where key = 'care_program';
set role anon;
select pg_temp.check('CWC16: paused: the page says so and takes no applications',
  (public.site_care('REACHC7803') ->> 'paused')::boolean
  and public.site_care_apply('{"code": "REACHC7803", "pet": "20000000-0000-0000-0000-000000cd0a04", "pick": 0, "honour": true, "agree": true, "signed_as": "TEST ReachC"}') ->> 'why' = 'paused');
reset role;

-- Tidy up so later test files see the program as it ships.
update public.app_settings a set value = k.value from keepcd k where k.key = a.key;
delete from public.appointments where client_id::text like '10000000-0000-0000-0000-000000cd0a0_';
delete from public.care_members where client_id::text like '10000000-0000-0000-0000-000000cd0a0_';
reset request.jwt.claim.sub;
