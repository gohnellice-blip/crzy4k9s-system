-- Tests: the private family area (parent asks helpers for time; notes). Placeholder people only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  execute stmt;
  perform pg_temp.check(label, false);
exception when others then
  perform pg_temp.check(label, true);
end $$;
-- A Toronto clock time some days from today.
create or replace function pg_temp.at(d integer, hm text) returns timestamptz language sql stable as
  $$ select (((now() at time zone 'America/Toronto')::date + d) + hm::time) at time zone 'America/Toronto' $$;
grant execute on function pg_temp.at(integer, text) to authenticated;
create temp table fam_r (k text, r jsonb);
grant all on fam_r to authenticated;
reset role;

-- People: Ellice ('...0e') and Shauntra ('...0a') are staff (made here if an earlier test didn't).
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-00000000000e', 'ellice@test', now()), ('00000000-0000-0000-0000-00000000000a', 'shauntra@test', now())
on conflict (id) do nothing;
insert into public.staff (id, display_name, role, receives_requests) values
  ('00000000-0000-0000-0000-00000000000e', 'Ellice', 'owner', true), ('00000000-0000-0000-0000-00000000000a', 'Shauntra', 'groomer', false)
on conflict (id) do nothing;
insert into auth.users (id, email, email_confirmed_at) values
  ('7e570000-0000-0000-0000-0000000fa001', 'Parent.One@Example.ca', null),
  ('7e570000-0000-0000-0000-0000000fa002', 'stranger@example.ca', now()),
  ('7e570000-0000-0000-0000-0000000fa003', 'parent.two@example.ca', now());
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-0000000fa0c1', 'TEST', 'Familycheck', '905-555-7301', 'famc@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'FAMC7301');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000fa0b1', '10000000-0000-0000-0000-0000000fa0c1', pg_temp.at(2, '10:00'), pg_temp.at(2, '11:00'), 'booked', true);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-0000000fa0b1', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;

-- ---------- setup, as Ellice ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('before setup: staff are not members but may set it up',
  public.family_badge() = '{"member": false, "can_set_up": true}'::jsonb);
select pg_temp.refused('the family page refuses someone not in the family', $$select public.family_home()$$);
select public.family_admin_save(null, 'helper', 'Helper E', null, '00000000-0000-0000-0000-00000000000e', null);
select public.family_admin_save(null, 'helper', 'Helper S', null, '00000000-0000-0000-0000-00000000000a', null);
select pg_temp.refused('a staff email cannot be added as a parent',
  $$select public.family_admin_save(null, 'parent', 'X', 'ellice@test')$$);
select pg_temp.refused('a parent needs an email', $$select public.family_admin_save(null, 'parent', 'X', null)$$);
select pg_temp.refused('a helper must be staff',
  $$select public.family_admin_save(null, 'helper', 'X', null, '7e570000-0000-0000-0000-0000000fa002')$$);
insert into fam_r select 'admin', public.family_admin_save(null, 'parent', 'Parent', ' parent.one@example.ca ');
select pg_temp.check('setup lists two helpers and one parent (not signed in yet)',
  (select jsonb_array_length(r->'members') from fam_r where k = 'admin') = 3
  and (select count(*) from jsonb_array_elements((select r->'members' from fam_r where k = 'admin')) m
        where m->>'role' = 'parent' and m->>'email' = 'parent.one@example.ca' and not (m->>'signed_in')::boolean) = 1);
select pg_temp.check('Ellice is now a helper on the staff tab', (public.family_badge()->>'member')::boolean);
select public.family_hours_save(jsonb_build_array(
  jsonb_build_object('weekday', 0, 'start', '08:00', 'end', '20:00'), jsonb_build_object('weekday', 1, 'start', '08:00', 'end', '20:00'),
  jsonb_build_object('weekday', 2, 'start', '08:00', 'end', '20:00'), jsonb_build_object('weekday', 3, 'start', '08:00', 'end', '20:00'),
  jsonb_build_object('weekday', 4, 'start', '08:00', 'end', '20:00'), jsonb_build_object('weekday', 5, 'start', '08:00', 'end', '20:00'),
  jsonb_build_object('weekday', 6, 'start', '08:00', 'end', '20:00')));

-- ---------- outsiders ----------
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa001';
select pg_temp.refused('a parent is not let in before the emailed code is confirmed', $$select public.family_home()$$);
reset role;
update auth.users set email_confirmed_at = now() where id = '7e570000-0000-0000-0000-0000000fa001';
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa002';
set role authenticated;
select pg_temp.refused('another login with a confirmed email is refused', $$select public.family_home()$$);
select pg_temp.refused('and cannot read open times', $$select public.family_open_times()$$);
select pg_temp.refused('and cannot open setup', $$select public.family_admin()$$);
select pg_temp.check('its badge says not a member and cannot set up',
  public.family_badge() = '{"member": false, "can_set_up": false}'::jsonb);
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.refused('a client login is refused', $$select public.family_home()$$);
select pg_temp.refused('nobody reads the family tables directly', $$select count(*) from family.members$$);
select pg_temp.refused('nobody reads family visits directly', $$select count(*) from family.visits$$);
reset role;
set role anon;
select pg_temp.refused('visitors cannot call the family page', $$select public.family_home()$$);
reset role;

-- ---------- the parent ----------
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa001';
set role authenticated;
delete from fam_r; insert into fam_r select 'home', public.family_home();
select pg_temp.check('the parent''s first sign-in links them (email in any case)',
  (select r#>>'{me,role}' from fam_r where k = 'home') = 'parent' and (select jsonb_array_length(r->'members') from fam_r where k = 'home') = 3);
select pg_temp.check('the parent is never staff and sees no clients or visits',
  not private.is_staff() and (select count(*) from public.clients) = 0 and (select count(*) from public.appointments) = 0);
select pg_temp.refused('the parent cannot call staff functions', $$select public.staff_client_list('active')$$);
select pg_temp.refused('the parent cannot open setup', $$select public.family_admin()$$);
insert into fam_r select 'open', public.family_open_times((now() at time zone 'America/Toronto')::date + 2, 1);
select pg_temp.check('open times hide the helper''s grooming visit but show the rest of the day',
  exists (select 1 from jsonb_array_elements((select r from fam_r where k = 'open')) h, jsonb_array_elements(h->'windows') w
          where (w->>'ends_at')::timestamptz = pg_temp.at(2, '10:00'))
  and exists (select 1 from jsonb_array_elements((select r from fam_r where k = 'open')) h, jsonb_array_elements(h->'windows') w
          where (w->>'starts_at')::timestamptz = pg_temp.at(2, '11:00')));
select pg_temp.check('open times carry only helper and times (no client or reason)',
  not ((select r::text from fam_r where k = 'open') ~* 'familycheck|booked|groom'));
select pg_temp.check('a helper with no family hours has no open times',
  (select count(*) from jsonb_array_elements((select r from fam_r where k = 'open')) h where jsonb_array_length(h->'windows') = 0) = 1);
select pg_temp.refused('a parent cannot ask as a helper id that is not a helper',
  $$select public.family_ask((select (r#>>'{me,id}') from fam_r where k = 'home')::uuid, pg_temp.at(2, '13:00'), pg_temp.at(2, '14:00'))$$);
create temp table fam_ids (k text, id uuid);
grant all on fam_ids to authenticated;
insert into fam_ids select 'E', (m->>'id')::uuid from jsonb_array_elements((select r->'members' from fam_r where k = 'home')) m where m->>'name' = 'Helper E';
insert into fam_ids select 'S', (m->>'id')::uuid from jsonb_array_elements((select r->'members' from fam_r where k = 'home')) m where m->>'name' = 'Helper S';
insert into fam_r select 'busy', public.family_ask((select id from fam_ids where k = 'E'), pg_temp.at(2, '10:00'), pg_temp.at(2, '11:00'), 'Your place', 'test note');
select pg_temp.check('asking for a time that isn''t open is allowed but flagged for the helper',
  (select (r->0->>'outside_open')::boolean and r->0->>'status' = 'asked' from fam_r where k = 'busy'));
insert into fam_r select 'ok', public.family_ask((select id from fam_ids where k = 'E'), pg_temp.at(2, '14:00'), pg_temp.at(2, '16:00'));
select pg_temp.check('an open time is not flagged', (select not (r->0->>'outside_open')::boolean from fam_r where k = 'ok'));
select pg_temp.refused('the end must be after the start',
  $$select public.family_ask(null, pg_temp.at(2, '16:00'), pg_temp.at(2, '15:00'))$$);
select pg_temp.refused('a parent cannot offer like a helper', $$select public.family_offer(pg_temp.at(2, '16:00'), pg_temp.at(2, '17:00'))$$);
insert into fam_r select 'rep', public.family_ask((select id from fam_ids where k = 'E'), pg_temp.at(3, '18:00'), pg_temp.at(3, '19:00'), null, null, 3);
select pg_temp.check('a weekly repeat makes one ask per week, same clock time, tied together',
  (select jsonb_array_length(r) = 3 and r->0->>'series_id' = r->2->>'series_id'
      and (r->2->>'starts_at')::timestamptz = pg_temp.at(17, '18:00') from fam_r where k = 'rep'));
insert into fam_r select 'either', public.family_ask(null, pg_temp.at(4, '09:00'), pg_temp.at(4, '10:00'));

-- ---------- Shauntra (the other helper) ----------
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.refused('a helper cannot answer an ask meant for the other helper',
  $$select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'ok'), 'yes')$$);
select pg_temp.check('the other helper sees the "either" ask waiting', (public.family_badge()->>'count')::int = 1);
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'either'), 'cant');
reset role;
select pg_temp.check('one "can''t" on an either-ask keeps it open for the other helper',
  (select status from family.visits where id = (select (r->0->>'id')::uuid from fam_r where k = 'either')) = 'asked');

-- ---------- Ellice answers ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('Ellice''s badge counts her asks (2 + 3 repeats + either)', (public.family_badge()->>'count')::int = 6);
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'ok'), 'yes', null, null, 'See you then');
reset role;
select pg_temp.check('yes confirms it and blocks her grooming calendar as "Personal"',
  exists (select 1 from family.visits v join public.time_off t on t.id = v.time_off_id
          where v.id = (select (r->0->>'id')::uuid from fam_r where k = 'ok') and v.status = 'confirmed'
            and t.staff_id = '00000000-0000-0000-0000-00000000000e' and t.reason = 'Personal'
            and t.starts_at = pg_temp.at(2, '14:00') and t.ends_at = pg_temp.at(2, '16:00')));
set role authenticated;
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'either'), 'cant');
reset role;
select pg_temp.check('when every helper says can''t, the either-ask is declined',
  (select status from family.visits where id = (select (r->0->>'id')::uuid from fam_r where k = 'either')) = 'declined');
set role authenticated;
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'busy'), 'suggest', pg_temp.at(2, '12:00'), pg_temp.at(2, '13:00'), 'How about noon?');
select pg_temp.refused('a closed ask cannot be answered again',
  $$select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'either'), 'yes')$$);
insert into fam_r select 'offer', public.family_offer(pg_temp.at(5, '09:00'), pg_temp.at(5, '12:00'), 'Our place', null, true);
select pg_temp.check('a helper can add a time already agreed (confirmed and blocked)',
  (select r->0->>'status' = 'confirmed' from fam_r where k = 'offer'));
insert into fam_r select 'offer2', public.family_offer(pg_temp.at(6, '09:00'), pg_temp.at(6, '12:00'));
select pg_temp.check('a helper offer waits for the parent', (select r->0->>'status' = 'suggested' from fam_r where k = 'offer2'));
insert into fam_r select 'wk', public.family_offer(pg_temp.at(3, '17:00'), pg_temp.at(3, '20:00'), null, null, true, 4);
select pg_temp.check('a weekly helper repeat skips weeks that already have family time (3 of 4 taken)',
  (select jsonb_array_length(r) = 1 and (r->0->>'starts_at')::timestamptz = pg_temp.at(24, '17:00') from fam_r where k = 'wk'));
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'rep'), 'cancel_rest');
reset role;
select pg_temp.check('cancel the rest of a repeat cancels every later one in it',
  (select count(*) from family.visits where series_id = (select (r->0->>'series_id')::uuid from fam_r where k = 'rep') and status = 'cancelled') = 3);
set role authenticated;
delete from fam_r where k = 'wk';
insert into fam_r select 'wk', public.family_offer(pg_temp.at(3, '17:00'), pg_temp.at(3, '20:00'), null, null, true, 4);
select pg_temp.check('with those weeks free again, the repeat fills the 3 open weeks and skips the one already booked',
  (select jsonb_array_length(r) = 3 and r->0->>'series_id' = r->2->>'series_id' and r->0->>'status' = 'confirmed' from fam_r where k = 'wk'));
select pg_temp.refused('a repeat where every week is taken says so',
  $$select public.family_offer(pg_temp.at(3, '17:00'), pg_temp.at(3, '20:00'), null, null, true, 1)$$);
select pg_temp.refused('repeats are 26 weeks at most',
  $$select public.family_offer(pg_temp.at(40, '17:00'), pg_temp.at(40, '20:00'), null, null, true, 27)$$);
select public.family_note_add('Bottle is in the fridge.');
select public.family_info_save('Routines and who to call.');

-- ---------- the parent again ----------
reset role;
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa001';
set role authenticated;
delete from fam_r where k = 'home'; insert into fam_r select 'home', public.family_home();
select pg_temp.check('the parent sees two suggested times waiting for them', (select (r->>'needs_me')::int from fam_r where k = 'home') = 2);
select pg_temp.check('the parent sees the helper''s note as new',
  (select count(*) from jsonb_array_elements((select r->'notes' from fam_r where k = 'home')) n where (n->>'new')::boolean) = 1);
select pg_temp.check('the overview card is shared', (select r#>>'{info,body}' from fam_r where k = 'home') = 'Routines and who to call.');
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'busy'), 'accept');
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'offer2'), 'decline');
select pg_temp.refused('a parent cannot hide a helper''s note',
  $$select public.family_note_hide((select (n->>'id')::uuid from jsonb_array_elements((select r->'notes' from fam_r where k = 'home')) n limit 1))$$);
select public.family_answer((select (r->0->>'id')::uuid from fam_r where k = 'ok'), 'cancel', null, null, 'Plans changed');
select public.family_seen();
reset role;
select pg_temp.check('accepting a suggested time confirms it at the new time',
  exists (select 1 from family.visits where id = (select (r->0->>'id')::uuid from fam_r where k = 'busy')
          and status = 'confirmed' and starts_at = pg_temp.at(2, '12:00') and time_off_id is not null));
select pg_temp.check('declining a helper offer closes it', exists (select 1 from family.visits
  where id = (select (r->0->>'id')::uuid from fam_r where k = 'offer2') and status = 'declined'));
select pg_temp.check('cancelling takes the "Personal" block off the grooming calendar',
  (select status = 'cancelled' and time_off_id is null from family.visits where id = (select (r->0->>'id')::uuid from fam_r where k = 'ok'))
  and not exists (select 1 from public.time_off where staff_id = '00000000-0000-0000-0000-00000000000e'
                  and starts_at = pg_temp.at(2, '14:00')));
select pg_temp.check('nothing family-related was deleted', (select count(*) from family.visits where asked_by is not null) >= 8);

-- ---------- a second parent, and switching someone off ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.refused('three people at most: a second parent is refused',
  $$select public.family_admin_save(null, 'parent', 'Parent Two', 'parent.two@example.ca')$$);
reset role;
insert into auth.users (id, email, email_confirmed_at) values ('00000000-0000-0000-0000-0000000000f3', 'third.staff@test', now()) on conflict (id) do nothing;
insert into public.staff (id, display_name, role) values ('00000000-0000-0000-0000-0000000000f3', 'Third', 'groomer') on conflict (id) do nothing;
set role authenticated;
select pg_temp.refused('three people at most: a third helper is refused',
  $$select public.family_admin_save(null, 'helper', 'Third', null, '00000000-0000-0000-0000-0000000000f3')$$);
reset role;
select pg_temp.refused('the limit holds on the table itself, not just the setup screen',
  $$insert into family.members (role, display_name, email) values ('parent', 'X', 'x@example.ca')$$);
set role authenticated;
select public.family_admin_remove((select (r#>>'{me,id}')::uuid from fam_r where k = 'home'));
select public.family_admin_save(null, 'parent', 'Parent Two', 'parent.two@example.ca');
reset role;
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa003';
set role authenticated;
select pg_temp.check('switching the parent off frees the place for a new parent', (public.family_home()#>>'{me,role}') = 'parent');
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
reset role;
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000fa001';
set role authenticated;
select pg_temp.refused('a switched-off parent is refused', $$select public.family_home()$$);
reset role;
select pg_temp.check('a switched-off parent''s future asks are cancelled and blocks removed',
  not exists (select 1 from family.visits where asked_by = (select (r#>>'{me,id}')::uuid from fam_r where k = 'home')
              and status in ('asked', 'suggested', 'confirmed') and ends_at > now())
  and exists (select 1 from family.members where id = (select (r#>>'{me,id}')::uuid from fam_r where k = 'home') and not active));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.check('Shauntra, as a helper, can manage setup too', jsonb_array_length(public.family_admin()->'members') >= 3);
reset role;
