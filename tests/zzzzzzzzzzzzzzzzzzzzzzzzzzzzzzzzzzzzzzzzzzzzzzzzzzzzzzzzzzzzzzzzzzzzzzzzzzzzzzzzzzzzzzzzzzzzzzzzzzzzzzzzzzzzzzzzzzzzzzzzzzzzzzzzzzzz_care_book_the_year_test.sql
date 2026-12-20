-- Tests: Care Within Reach "Book the year" for Monthly pets, and the quiet cancel when a place ends (Dec 19).
-- Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepby as select key, value from public.app_settings where key in ('texting');
create temp table keepss2 as select * from public.service_staff;
select private.assign_service_staff();
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000b0001', 'TEST Yearly', '905-555-7931', 'YEARLY7931', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000b0001', '10000000-0000-0000-0000-0000000b0001', 'TEST Whisk', 'cat', 10);
create temp table rby (k text, v jsonb);
create temp table tby (k text, ok boolean);
create temp table iby (k text, id uuid);
grant all on rby, tby, iby to authenticated;
-- First visit: a weekday morning about 3 weeks out, 10:00 Toronto time.
insert into iby select 'svc', id from public.services where name = 'Touch-Up Visit (nails, eyes, ears)' and active limit 1;
create temp table firstby as
  select (d + time '10:00') at time zone 'America/Toronto' as t
    from (select (current_date + 21 + n)::date d from generate_series(0, 6) n) x where extract(isodow from d) = 2 limit 1;
grant all on firstby to authenticated;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into iby select 'm', public.staff_care_save('{"pet": "20000000-0000-0000-0000-0000000b0001", "need": "maintenance", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000a"}');
do $$ begin
  begin perform public.staff_care_year_preview((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000a', (select id from iby where k = 'svc'), (select t from firstby));
    insert into tby values ('notmonthly', false);
  exception when others then insert into tby values ('notmonthly', sqlerrm = 'care_not_monthly'); end;
end $$;
select public.staff_care_action((select id from iby where k = 'm'), 'ongoing');
select pg_temp.check('BY1: only a Monthly pet can have its year booked', (select ok from tby where k = 'notmonthly'));
do $$ begin
  begin perform public.staff_care_year_preview((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000e', (select id from iby where k = 'svc'), (select t from firstby));
    insert into tby values ('ellice', false);
  exception when others then insert into tby values ('ellice', sqlerrm = 'care_cat_groomer'); end;
end $$;
select pg_temp.check('BY2: booking a cat''s year with Ellice asks first', (select ok from tby where k = 'ellice'));
insert into rby select 'prev', public.staff_care_year_preview((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000a', (select id from iby where k = 'svc'), (select t from firstby));
reset role;
select pg_temp.check('BY3: the preview runs every 4 weeks to the end of February of the business year, nothing booked yet',
  (select jsonb_array_length(v -> 'visits') >= 13 from rby where k = 'prev')
  and (select bool_and(private.local_date((x ->> 'want')::timestamptz) <= (v ->> 'year_end')::date)
         from rby, jsonb_array_elements(v -> 'visits') x where k = 'prev')
  and (select extract(month from (v ->> 'year_end')::date) = 2 from rby where k = 'prev')
  and not exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-0000000b0001'));
select pg_temp.check('BY4: the visits stay at 10:00 AM Toronto time across the March clock change, 28 days apart',
  (select bool_and(to_char((x ->> 'want')::timestamptz at time zone 'America/Toronto', 'HH24:MI') = '10:00')
     from rby, jsonb_array_elements(v -> 'visits') x where k = 'prev'));
set role authenticated;
insert into rby select 'book', public.staff_care_year_book((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000a', (select id from iby where k = 'svc'), (select t from firstby));
reset role;
select pg_temp.check('BY5: booking makes one visit per proposed time with Shauntra, each a monthly program visit',
  (select (v ->> 'booked')::int from rby where k = 'book') = (select count(*) from rby, jsonb_array_elements(v -> 'visits') x where k = 'prev' and x ->> 'start' is not null)
  and (select (v ->> 'booked')::int from rby where k = 'book') >= 12
  and (select count(*) from public.care_visits v join public.appointments a on a.id = v.appointment_id
         join public.appointment_staff s on s.appointment_id = a.id
        where v.member_id = (select id from iby where k = 'm') and v.kind = 'maintenance' and a.status = 'booked'
          and s.staff_id = '00000000-0000-0000-0000-00000000000a') = (select (v ->> 'booked')::int from rby where k = 'book'));
select pg_temp.check('BY6: the visit is quoted at the $10 program price (what Cash out charges), not the menu price (Dec 20)',
  (select bool_and(i.quoted_price = 10 and i.service_id = (select id from iby where k = 'svc'))
     from public.appointment_items i join public.appointments a on a.id = i.appointment_id where a.client_id = '10000000-0000-0000-0000-0000000b0001'));
select pg_temp.check('BY6b: short-notice fees are worked from the $10, not the menu price',
  (select bool_and(private.appointment_total(a.id) = 10) from public.appointments a
    where a.client_id = '10000000-0000-0000-0000-0000000b0001' and a.status = 'booked'));
select pg_temp.check('BY7: no booking texts went out for the year',
  not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000b0001'));
set role authenticated;
do $$ begin
  begin perform public.staff_care_year_book((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000a', (select id from iby where k = 'svc'), (select t from firstby));
    insert into tby values ('twice', false);
  exception when others then insert into tby values ('twice', sqlerrm = 'care_year_booked'); end;
end $$;
reset role;
select pg_temp.check('BY8: booking the year again warns that visits are already booked', (select ok from tby where k = 'twice'));

-- The place ends (staff end it): later visits are cancelled quietly, no miss, and a to-do to phone.
set role authenticated;
select public.staff_care_action((select id from iby where k = 'm'), 'end', 'TEST ended');
reset role;
select pg_temp.check('BY9: when the place ends, every later program visit is cancelled, with no text and no miss',
  not exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-0000000b0001' and status = 'booked')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000b0001' and status <> 'cancelled')
  and (select misses = 0 from public.care_members where id = (select id from iby where k = 'm')));
select pg_temp.check('BY10: staff get a to-do to phone the family',
  exists (select 1 from public.tasks where title like 'Phone TEST Yearly about TEST Whisk''s Care Within Reach place ending' and priority = 'high' and active));


-- Back in Monthly, a visit blocked by another booking moves to the closest free time; then two misses end the
-- place and the rest of the year is cancelled the same quiet way.
delete from public.tasks where title like 'Phone TEST Yearly%';
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-0000000b0f01', '10000000-0000-0000-0000-0000000b0001',
        (select t from firstby) + interval '28 days', (select t from firstby) + interval '28 days 30 minutes', 'booked');
insert into public.appointment_staff values ('30000000-0000-0000-0000-0000000b0f01', '00000000-0000-0000-0000-00000000000a');
set session_replication_role = origin;
set role authenticated;
select public.staff_care_action((select id from iby where k = 'm'), 'ongoing');
insert into rby select 'book2', public.staff_care_year_book((select id from iby where k = 'm'), '00000000-0000-0000-0000-00000000000a', (select id from iby where k = 'svc'), (select t from firstby));
reset role;
select pg_temp.check('BY11: a time already taken moves to the closest free time the same day',
  exists (select 1 from public.care_visits v join public.appointments a on a.id = v.appointment_id
           where v.member_id = (select id from iby where k = 'm') and a.status = 'booked'
             and private.local_date(a.starts_at) = private.local_date((select t from firstby) + interval '28 days')
             and a.starts_at <> (select t from firstby) + interval '28 days'));
set session_replication_role = replica;
delete from public.appointments where id = '30000000-0000-0000-0000-0000000b0f01';
set session_replication_role = origin;
create temp table firsttwo as select a.id, row_number() over (order by a.starts_at) n from public.care_visits v join public.appointments a on a.id = v.appointment_id
 where v.member_id = (select id from iby where k = 'm') and a.status = 'booked';
grant all on firsttwo to authenticated;
select set_config('app.cancel_told_at', ((select starts_at from public.appointments where id = (select id from firsttwo where n = 1)) - interval '5 hours')::text, false);
set role authenticated;
update public.appointments set status = 'cancelled', cancelled_at = now() where id = (select id from firsttwo where n = 1);
update public.appointments set status = 'no_show' where id = (select id from firsttwo where n = 2);
reset role;
select set_config('app.cancel_told_at', '', false);
-- The visits ahead are held 2 days (so a Forgive can save them), then cancelled (20261220090000).
update public.care_members set hold_until = now() - interval '1 minute' where id = (select id from iby where k = 'm');
select private.care_confirm_tick();
select pg_temp.check('BY12: the second miss ends the place and cancels the rest of the year quietly, with a to-do',
  (select status = 'ended' and misses = 2 from public.care_members where id = (select id from iby where k = 'm'))
  and not exists (select 1 from public.appointments where client_id = '10000000-0000-0000-0000-0000000b0001' and status = 'booked')
  -- only the visit they cancelled themselves gets the usual "cancelled" text; the quiet ones get none
  and (select count(*) = 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000b0001' and template = 'cancelled' and status <> 'cancelled')
  and exists (select 1 from public.tasks where title like 'Phone TEST Yearly%' and notes like '%Missed 2 visits%'));

reset request.jwt.claim.sub;
delete from public.tasks where title like 'Phone TEST Yearly%';
set session_replication_role = replica;
delete from public.care_members where client_id = '10000000-0000-0000-0000-0000000b0001';
delete from public.messages where client_id = '10000000-0000-0000-0000-0000000b0001';
delete from public.appointments where client_id = '10000000-0000-0000-0000-0000000b0001';
set session_replication_role = origin;
delete from public.service_staff;
insert into public.service_staff select * from keepss2;
update public.app_settings a set value = k.value from keepby k where k.key = a.key;
