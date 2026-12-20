-- Tests: incident record, left-behind items, photo yes list, specialist cancellation row off (Dec 20).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  begin execute stmt; raise notice 'FAIL %', label;
  exception when others then raise notice 'PASS %', label; end;
end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000000e', 'e@example.ca') on conflict (id) do nothing;
insert into public.staff (id, display_name, role, receives_requests) values ('00000000-0000-0000-0000-00000000000e', 'Ellice', 'owner', true)
on conflict (id) do nothing;
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-dec20aab0001', 'Cy', 'Test', '905-555-0193', true, 'INCIDENT01');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-dec20aab0001', '10000000-0000-0000-0000-dec20aab0001', 'Rex', 'dog'),
  ('20000000-0000-0000-0000-dec20aab0002', '10000000-0000-0000-0000-dec20aab0001', 'Other', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-dec20aab0001', '10000000-0000-0000-0000-dec20aab0001', now() - interval '2 hours', now() - interval '1 hour', 'booked', now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-dec20aab0001', '20000000-0000-0000-0000-dec20aab0001', 'Groom', 80);
set session_replication_role = origin;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.staff_incident_add('30000000-0000-0000-0000-dec20aab0001', '20000000-0000-0000-0000-dec20aab0001',
  'Nail quicked on the back left paw, stopped with styptic powder.', false, 'in_person');
select pg_temp.refused('incident: a pet that isn''t on the visit is refused',
  $$select public.staff_incident_add('30000000-0000-0000-0000-dec20aab0001', '20000000-0000-0000-0000-dec20aab0002', 'Something happened', false, null)$$);
select pg_temp.refused('incident: an empty description is refused',
  $$select public.staff_incident_add('30000000-0000-0000-0000-dec20aab0001', null, ' ', false, null)$$);
select public.staff_incident_add('30000000-0000-0000-0000-dec20aab0001', null, 'Slipped on the table, seemed fine.', false, null);
reset role;
select pg_temp.check('incident: saved with who, when, and how the family was told',
  exists (select 1 from public.incidents where client_id = '10000000-0000-0000-0000-dec20aab0001' and told_how = 'in_person'
            and told_at is not null and recorded_by = '00000000-0000-0000-0000-00000000000e'));
set role authenticated;
select public.staff_incident_told((select id from public.incidents where what like 'Slipped%'), 'phone');
select pg_temp.refused('incident: staff can''t delete a record', $$delete from public.incidents$$);
reset role;
select pg_temp.check('incident: told later fills in when and how',
  (select told_how = 'phone' and told_at is not null from public.incidents where what like 'Slipped%'));
select pg_temp.check('incident: records are never deleted by staff', (select count(*) from public.incidents where client_id = '10000000-0000-0000-0000-dec20aab0001') = 2);
set role anon;
select pg_temp.refused('incident: visitors can''t read incidents', $$select 1/count(*) from public.incidents$$);
reset role;

-- Left behind
set role authenticated;
select public.staff_left_behind('30000000-0000-0000-0000-dec20aab0001', 'blue leash', true);
reset role;
select pg_temp.check('left behind: saved on the visit',
  (select left_behind = 'blue leash' and left_behind_at is not null and left_behind_returned_at is null from public.appointments where id = '30000000-0000-0000-0000-dec20aab0001'));
select pg_temp.check('left behind: the text uses her words with the item filled in',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-dec20aab0001' and template = 'left_behind'
            and body = 'Hi Cy, Rex left their blue leash with us. We''ll keep it safe for your next visit, or pick it up anytime we''re open. - Crzy4k9s & Cats 2. Reply STOP to opt out.'));
set role authenticated;
select public.staff_left_behind_returned('30000000-0000-0000-0000-dec20aab0001');
reset role;
select pg_temp.check('left behind: given back is recorded',
  (select left_behind_returned_at is not null from public.appointments where id = '30000000-0000-0000-0000-dec20aab0001'));

-- Photo yes list
set role anon;
select pg_temp.check('photos: never asked = not ticked', (public.site_photo_ok('{"code": "INCIDENT01"}') ->> 'on')::boolean = false);
select pg_temp.check('photos: the family ticks yes', (public.site_photo_ok('{"code": "INCIDENT01", "on": true}') ->> 'on')::boolean);
reset role;
select pg_temp.check('photos: saved with when and who', (select photo_ok and photo_ok_by = 'client' and photo_ok_at is not null from public.clients where id = '10000000-0000-0000-0000-dec20aab0001'));
set role authenticated;
select pg_temp.check('photos: staff see them on the yes list',
  exists (select 1 from jsonb_array_elements(public.staff_photo_ok_list()) e where e->>'id' = '10000000-0000-0000-0000-dec20aab0001' and e->>'pets' like '%Rex%'));
reset role;
set role anon;
select public.site_photo_ok('{"code": "INCIDENT01", "on": false}');
reset role;
set role authenticated;
select pg_temp.check('photos: unticking takes them off the list',
  not exists (select 1 from jsonb_array_elements(public.staff_photo_ok_list()) e where e->>'id' = '10000000-0000-0000-0000-dec20aab0001'));
reset role;
set role anon;
select pg_temp.refused('photos: visitors can''t read the yes list', $$select public.staff_photo_ok_list()$$);
select pg_temp.check('photos: a wrong code gets nothing', (public.site_photo_ok('{"code": "NOPE", "on": true}') ->> 'ok')::boolean = false);
reset role;

select pg_temp.check('specialist cancellation row is switched off (one rule for every visit)',
  not exists (select 1 from public.price_rules where name = 'Cancellation, specialist' and active));
