-- Tests: add-ons clients can choose (SH-27 step 2, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql security definer as $$ select id from public.services where name = n $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000990a01', 'TEST Adder', '905-555-9901', 'ADDERS9901'),
  ('10000000-0000-0000-0000-000000990a02', 'TEST Other', '905-555-9902', 'OTHERS9902');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000990a01', '10000000-0000-0000-0000-000000990a01', 'TEST Fluff', 'dog'),
  ('20000000-0000-0000-0000-000000990a02', '10000000-0000-0000-0000-000000990a01', 'TEST Purr', 'cat');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, agreed_total) values
  ('30000000-0000-0000-0000-000000990b01', '10000000-0000-0000-0000-000000990a01', now() + interval '5 days', now() + interval '5 days 2 hours', 'booked', true, 109.99),
  ('30000000-0000-0000-0000-000000990b02', '10000000-0000-0000-0000-000000990a01', now() + interval '20 hours', now() + interval '21 hours', 'booked', true, 44),
  ('30000000-0000-0000-0000-000000990b03', '10000000-0000-0000-0000-000000990a01', now() - interval '2 hours', now() - interval '1 hours', 'booked', true, 44);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000990b01', '20000000-0000-0000-0000-000000990a01', pg_temp.svc('Haircut Coat, up to 20 lb'), 'Haircut Coat, up to 20 lb', 109.99),
  ('30000000-0000-0000-0000-000000990b02', '20000000-0000-0000-0000-000000990a02', pg_temp.svc('Nail Trim, single'), 'Nail Trim, single', 44),
  ('30000000-0000-0000-0000-000000990b03', '20000000-0000-0000-0000-000000990a01', pg_temp.svc('Nail Trim, single'), 'Nail Trim, single', 44);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000990b01', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
create temp table s990 (k text, j jsonb);
create temp table t990 (label text, ok boolean);
grant all on s990, t990 to authenticated, anon;
create or replace function pg_temp.ask(k text, ticket text, pet text, svc text, code text default 'ADDERS9901') returns void language sql as
  $$ insert into s990 select k, public.site_add_on(jsonb_build_object('code', code, 'ticket', '30000000-0000-0000-0000-000000990b' || ticket,
       'pet', '20000000-0000-0000-0000-000000990a' || pet, 'service', pg_temp.svc(svc))) $$;

select pg_temp.check('AO a: the switch is off after the migration; three new lines exist at $8, $10 and $25',
  (select value::text = 'false' from public.app_settings where key = 'client_add_ons')
  and (select count(*) = 3 and sum(base_price) = 43 from public.services where name in ('Nose and Paw Balm Application', 'Fancy Accessory', 'Extra Deshedding')));
select pg_temp.check('AO b: add-now and ask-first lines are flagged; Spa Upgrade $30 and its own $40 large/heavy coat line (Dec 20)',
  (select count(*) = 8 from public.services where add_on_mode = 'now') and (select count(*) = 8 from public.services where add_on_mode = 'ask')
  and (select base_price = 30 from public.services where name = 'Spa Upgrade') and (select base_price = 40 and species = 'dog' and add_on_needs_bath from public.services where name = 'Spa Upgrade (Large or Heavy Coat)') and (select base_price = 6 from public.services where name = 'Breath Spray'));
set role anon;
insert into s990 select 'off_list', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b01');
select pg_temp.ask('off_add', '01', '01', 'Spa Upgrade');
do $$ begin
  begin perform 1 from public.visit_add_ons; insert into t990 values ('anon_table', false); exception when others then insert into t990 values ('anon_table', true); end;
  begin perform public.staff_add_on_asks(); insert into t990 values ('anon_staff', false); exception when others then insert into t990 values ('anon_staff', true); end;
end $$;
reset role;
select pg_temp.check('AO c: while off, the list and adding are refused and nothing is put on the visit',
  (select j ->> 'error' = 'off' from s990 where k = 'off_list') and (select j ->> 'error' = 'off' from s990 where k = 'off_add')
  and (select count(*) = 1 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01'));
select pg_temp.check('AO d: visitors cannot read the add-ons table or the staff list', (select bool_and(ok) and count(*) = 2 from t990));

update public.app_settings set value = 'true' where key = 'client_add_ons';
set role anon;
insert into s990 select 'list', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b01');
insert into s990 select 'list_cat', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b02');
insert into s990 select 'list_past', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b03');
insert into s990 select 'list_other', public.site_add_ons('OTHERS9902', '30000000-0000-0000-0000-000000990b01');
reset role;
select pg_temp.check('AO e: a dog with a groom is offered Spa Upgrade, balm, breath spray and Extra Deshedding, with prices and modes',
  (select (j ->> 'ok')::boolean and (j ->> 'can_ask')::boolean and not (j ? 'estimate') and jsonb_array_length(j -> 'pets') = 1 from s990 where k = 'list')
  and (select count(*) filter (where x ->> 'name' = 'Spa Upgrade' and x ->> 'mode' = 'now' and (x ->> 'price')::numeric = 30) = 1
          and count(*) filter (where x ->> 'name' = 'Spa Upgrade (Large or Heavy Coat)' and (x ->> 'price')::numeric = 40) = 1
          and count(*) filter (where x ->> 'name' = 'Extra Deshedding' and x ->> 'mode' = 'ask') = 1
          and count(*) filter (where x ->> 'name' = 'Breath Spray') = 1 and count(*) filter (where x ->> 'name' = 'Nose and Paw Balm Application') = 1
     from s990, jsonb_array_elements(j -> 'pets' -> 0 -> 'items') x where k = 'list'));
select pg_temp.check('AO f: a cat on a nail visit is not offered dog-only lines or bath-only lines, and asking is closed inside 48 hours',
  (select not (j ->> 'can_ask')::boolean from s990 where k = 'list_cat')
  and (select count(*) filter (where x ->> 'name' in ('Breath Spray', 'Nail Grinding', 'Spa Upgrade', 'Extra Deshedding', 'Brushing / Combing')) = 0
          and count(*) filter (where x ->> 'name' = 'Feline Combing and Deshedding') = 1 and count(*) filter (where x ->> 'name' = 'Fancy Accessory') = 1
     from s990, jsonb_array_elements(j -> 'pets' -> 0 -> 'items') x where k = 'list_cat'));
select pg_temp.check('AO g: a visit that has started, or someone else''s visit, shows nothing',
  (select j ->> 'error' = 'visit' from s990 where k = 'list_past') and (select j ->> 'error' = 'visit' from s990 where k = 'list_other'));

set role anon;
select pg_temp.ask('balm', '01', '01', 'Nose and Paw Balm Application');
select pg_temp.ask('balm2', '01', '01', 'Nose and Paw Balm Application');
select pg_temp.ask('spray', '01', '01', 'Breath Spray');
select pg_temp.ask('wrong_pet', '01', '02', 'Fancy Accessory');
select pg_temp.ask('cat_spray', '02', '02', 'Breath Spray');
select pg_temp.ask('cat_spa', '02', '02', 'Spa Upgrade');
select pg_temp.ask('past', '03', '01', 'Fancy Accessory');
select pg_temp.ask('other', '01', '01', 'Fancy Accessory', 'OTHERS9902');
select pg_temp.ask('staff_only', '01', '01', 'Ear Cleaning');
reset role;
select pg_temp.check('AO h: add now puts the line on the visit at the menu price and moves the agreed estimate with it',
  (select j ->> 'state' = 'added' from s990 where k = 'balm') and (select j ->> 'state' = 'added' from s990 where k = 'spray')
  and (select count(*) = 3 and sum(quoted_price) = 123.99 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01')
  and (select agreed_total = 123.99 from public.appointments where id = '30000000-0000-0000-0000-000000990b01'));
select pg_temp.check('AO i: no doubles, no pet that is not on the visit, no wrong species, no bath-only line without a bath, no past visit, no one else''s visit, no staff-only line',
  (select j ->> 'error' = 'already' from s990 where k = 'balm2') and (select j ->> 'error' = 'bad' from s990 where k = 'wrong_pet')
  and (select j ->> 'error' = 'bad' from s990 where k = 'cat_spray') and (select j ->> 'error' = 'needs_bath' from s990 where k = 'cat_spa')
  and (select j ->> 'error' = 'visit' from s990 where k = 'past') and (select j ->> 'error' = 'visit' from s990 where k = 'other')
  and (select j ->> 'error' = 'bad' from s990 where k = 'staff_only'));

set role anon;
select pg_temp.ask('spa', '01', '01', 'Spa Upgrade');
select pg_temp.ask('balm_after_spa', '01', '01', 'Nose and Paw Balm Application');
select pg_temp.ask('spa_large_after', '01', '01', 'Spa Upgrade (Large or Heavy Coat)');
insert into s990 select 'list_spa', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b01');
reset role;
select pg_temp.check('AO j: Spa Upgrade takes off the balm and breath spray the client added (it includes them): one $30 line, estimate $139.99',
  (select count(*) = 2 and sum(quoted_price) = 139.99 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01')
  and (select agreed_total = 139.99 from public.appointments where id = '30000000-0000-0000-0000-000000990b01')
  and (select count(*) = 2 from public.visit_add_ons where appointment_id = '30000000-0000-0000-0000-000000990b01' and status = 'removed')
  and (select j ->> 'error' = 'in_spa' from s990 where k = 'balm_after_spa') and (select j ->> 'error' = 'already' from s990 where k = 'spa_large_after')
  and (select count(*) filter (where x ->> 'name' in ('Breath Spray', 'Nose and Paw Balm Application', 'Spa Upgrade (Large or Heavy Coat)')) = 0 and count(*) filter (where x ->> 'name' = 'Spa Upgrade' and x ->> 'state' = 'added') = 1
         from s990, jsonb_array_elements(j -> 'pets' -> 0 -> 'items') x where k = 'list_spa'));

-- Ask first
set role anon;
select pg_temp.ask('ask', '01', '01', 'Extra Deshedding');
select pg_temp.ask('ask_twice', '01', '01', 'Extra Deshedding');
select pg_temp.ask('ask2', '01', '01', 'Sanitary Trim');
select pg_temp.ask('ask3', '01', '01', 'Eye Trim');
select pg_temp.ask('ask_late', '02', '02', 'Feline Combing and Deshedding');
reset role;
select pg_temp.check('AO k: asking changes nothing on the visit; a second ask for the same thing and an ask inside 48 hours are refused',
  (select j ->> 'state' = 'asked' from s990 where k = 'ask') and (select j ->> 'error' = 'already' from s990 where k = 'ask_twice')
  and (select j ->> 'error' = 'too_late' from s990 where k = 'ask_late')
  and (select count(*) = 2 and sum(quoted_price) = 139.99 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01')
  and (select agreed_total = 139.99 from public.appointments where id = '30000000-0000-0000-0000-000000990b01'));

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra
set role authenticated;
insert into s990 select 'asks', public.staff_add_on_asks();
do $$ declare yes_id uuid := (select (j ->> 'row')::uuid from s990 where k = 'ask'); no_id uuid := (select (j ->> 'row')::uuid from s990 where k = 'ask2'); begin
  perform public.staff_add_on_answer(yes_id, true);
  perform public.staff_add_on_answer(no_id, false, ' Not enough room that day ');
  begin perform public.staff_add_on_answer(yes_id, false); insert into t990 values ('twice', false);
  exception when others then insert into t990 values ('twice', sqlerrm = 'already_answered'); end;
end $$;
insert into s990 select 'asks_after', public.staff_add_on_asks();
reset role;
select pg_temp.check('AO l: staff see the three asks with client, pet, service, price and the visit',
  (select (j ->> 'on')::boolean and jsonb_array_length(j -> 'asks') = 3 from s990 where k = 'asks')
  and (select bool_and(x ->> 'client' = 'TEST Adder' and x ->> 'pet' = 'TEST Fluff' and x -> 'groomers' ->> 0 is not null) from s990, jsonb_array_elements(j -> 'asks') x where k = 'asks'));
select pg_temp.check('AO m: Yes puts it on the visit at the menu price and moves the estimate; No changes nothing and keeps the reason; neither can be answered twice',
  (select count(*) = 3 and sum(quoted_price) = 164.99 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01')
  and (select agreed_total = 164.99 from public.appointments where id = '30000000-0000-0000-0000-000000990b01')
  and (select status = 'added' and item_id is not null and answered_by = '00000000-0000-0000-0000-00000000000a' from public.visit_add_ons where id = (select (j ->> 'row')::uuid from s990 where k = 'ask'))
  and (select status = 'declined' and staff_note = 'Not enough room that day' from public.visit_add_ons where id = (select (j ->> 'row')::uuid from s990 where k = 'ask2'))
  and (select ok from t990 where label = 'twice') and (select jsonb_array_length(j -> 'asks') = 1 from s990 where k = 'asks_after'));

-- Taking things back
set role anon;
insert into s990 select 'withdraw', public.site_add_on_remove(jsonb_build_object('code', 'ADDERS9901', 'row', (select j ->> 'row' from s990 where k = 'ask3')));
insert into s990 select 'rm_staff', public.site_add_on_remove(jsonb_build_object('code', 'ADDERS9901', 'row', (select j ->> 'row' from s990 where k = 'ask')));
insert into s990 select 'rm_other', public.site_add_on_remove(jsonb_build_object('code', 'OTHERS9902', 'row', (select j ->> 'row' from s990 where k = 'spa')));
insert into s990 select 'rm_spa', public.site_add_on_remove(jsonb_build_object('code', 'ADDERS9901', 'row', (select j ->> 'row' from s990 where k = 'spa')));
insert into s990 select 'list_end', public.site_add_ons('ADDERS9901', '30000000-0000-0000-0000-000000990b01');
reset role;
select pg_temp.check('AO n: a client can withdraw an unanswered ask and take back what they added; not what staff said yes to, and not someone else''s',
  (select (j ->> 'ok')::boolean from s990 where k = 'withdraw') and (select j ->> 'error' = 'staff' from s990 where k = 'rm_staff')
  and (select j ->> 'error' = 'bad' from s990 where k = 'rm_other') and (select (j ->> 'ok')::boolean from s990 where k = 'rm_spa')
  and (select count(*) = 2 and sum(quoted_price) = 134.99 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000990b01')
  and (select agreed_total = 134.99 from public.appointments where id = '30000000-0000-0000-0000-000000990b01')
  and (select status = 'withdrawn' from public.visit_add_ons where id = (select (j ->> 'row')::uuid from s990 where k = 'ask3')));
select pg_temp.check('AO o: the client list shows what is on, what was added, and "not this visit" with the reason',
  (select count(*) filter (where x ->> 'name' = 'Extra Deshedding' and x ->> 'state' = 'added') = 1
          and count(*) filter (where x ->> 'name' = 'Sanitary Trim' and x ->> 'state' = 'declined' and x ->> 'note' = 'Not enough room that day') = 1
          and count(*) filter (where x ->> 'name' = 'Spa Upgrade' and x ->> 'state' is null) = 1
          and count(*) filter (where x ->> 'name' = 'Breath Spray') = 1
     from s990, jsonb_array_elements(j -> 'pets' -> 0 -> 'items') x where k = 'list_end'));

-- An estimate we sent that is still waiting for their answer comes first.
insert into public.estimate_approvals (appointment_id, client_id, old_total, new_total, reason, status)
values ('30000000-0000-0000-0000-000000990b01', '10000000-0000-0000-0000-000000990a01', 134.99, 150, 'TEST', 'pending');
set role anon;
select pg_temp.ask('held', '01', '01', 'Fancy Accessory');
reset role;
select pg_temp.check('AO p: nothing can be added while an estimate we sent is waiting for their answer',
  (select j ->> 'error' = 'estimate' from s990 where k = 'held'));
delete from public.estimate_approvals where reason = 'TEST' and appointment_id = '30000000-0000-0000-0000-000000990b01';
update public.app_settings set value = 'false' where key = 'client_add_ons';
