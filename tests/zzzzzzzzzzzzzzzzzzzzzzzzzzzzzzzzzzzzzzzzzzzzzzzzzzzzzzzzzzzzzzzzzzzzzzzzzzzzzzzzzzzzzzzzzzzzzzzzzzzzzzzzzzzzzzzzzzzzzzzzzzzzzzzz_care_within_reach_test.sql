-- Tests: Care Within Reach, the staff side of the goodwill program (SH-18 step 2, Dec 19).
-- Pretend (TEST) households only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000cc0a01', 'TEST CareA', '905-555-7701', 'CAREA7701'),
  ('10000000-0000-0000-0000-000000cc0a02', 'TEST CareB', '905-555-7702', 'CAREB7702'),
  ('10000000-0000-0000-0000-000000cc0a03', 'TEST CareC', '905-555-7703', 'CAREC7703'),
  ('10000000-0000-0000-0000-000000cc0a04', 'TEST CareD', '905-555-7704', 'CARED7704');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000cc0a01', '10000000-0000-0000-0000-000000cc0a01', 'TEST Ash', 'dog'),
  ('20000000-0000-0000-0000-000000cc0a02', '10000000-0000-0000-0000-000000cc0a02', 'TEST Birch', 'dog'),
  ('20000000-0000-0000-0000-000000cc0a03', '10000000-0000-0000-0000-000000cc0a03', 'TEST Cedar', 'dog'),
  ('20000000-0000-0000-0000-000000cc0a04', '10000000-0000-0000-0000-000000cc0a04', 'TEST Dill', 'cat');
-- Visits for CareA with Ellice, all in one month, well ahead (b01-b04), one for CareB (b05).
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-000000cc0b0' || n)::uuid,
       case when n = 5 then '10000000-0000-0000-0000-000000cc0a02'::uuid else '10000000-0000-0000-0000-000000cc0a01'::uuid end,
       date_trunc('month', now() + interval '2 months') + interval '9 days 10 hours' + make_interval(hours => n * 2),
       date_trunc('month', now() + interval '2 months') + interval '9 days 11 hours' + make_interval(hours => n * 2), 'booked', true
  from generate_series(1, 5) n;
insert into public.appointment_staff (appointment_id, staff_id)
select ('30000000-0000-0000-0000-000000cc0b0' || n)::uuid, '00000000-0000-0000-0000-00000000000e' from generate_series(1, 5) n;
set session_replication_role = origin;

create temp table tcc (k text, ok boolean);
create temp table rcc (k text, r jsonb);
create temp table icc (k text, id uuid);
grant all on tcc, rcc, icc to authenticated, anon;

-- Not staff: refused.
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
set role authenticated;
do $$ begin
  begin perform public.staff_care_board(); insert into tcc values ('client', false);
  exception when others then insert into tcc values ('client', sqlstate = '42501'); end;
  begin perform public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a01"}'); insert into tcc values ('client2', false);
  exception when others then insert into tcc values ('client2', sqlstate = '42501'); end;
end $$;
select pg_temp.check('CWR1: a client can''t read the list or add to it',
  (select bool_and(ok) and count(*) = 2 from tcc where k like 'client%')
  and (select count(*) from public.care_members) = 0);
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into icc select 'a', public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a01", "need": "overdue", "pick": 25, "staff": "00000000-0000-0000-0000-00000000000e"}');
insert into icc select 'b', public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a02", "need": "urgent", "pick": 0, "referred_by": "TEST clinic"}');
insert into icc select 'c', public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a03", "need": "maintenance", "pick": 50}');
insert into icc select 'd', public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a04", "need": "urgent", "pick": 0}');
do $$ begin
  begin perform public.staff_care_save('{"pet": "20000000-0000-0000-0000-000000cc0a01"}'); insert into tcc values ('dup', false);
  exception when others then insert into tcc values ('dup', sqlerrm = 'care_already'); end;
end $$;
select pg_temp.check('CWR2: a pet can only be on the list once', (select ok from tcc where k = 'dup'));
insert into rcc select 'board1', public.staff_care_board();
select pg_temp.check('CWR3: the list is worst need first, then the order they joined (Birch, Dill, Ash, Cedar)',
  (select string_agg(x ->> 'pet', ',' order by o) from jsonb_array_elements((select r from rcc where k = 'board1') -> 'waiting') with ordinality t(x, o)
    where x ->> 'pet' like 'TEST %' and x ->> 'client' like 'TEST Care%') = 'TEST Birch,TEST Dill,TEST Ash,TEST Cedar');
select pg_temp.check('CWR4: the board gives the next two Care Days (second Wednesdays) and the settings',
  (select extract(dow from (r -> 'care_days' ->> 0)::date) = 3 and extract(day from (r -> 'care_days' ->> 0)::date) between 8 and 14
      and (r -> 'care_days' ->> 0)::date >= (now() at time zone 'America/Toronto')::date
      and (r #>> '{settings,spots_per_groomer}')::int = 2 and (r #>> '{settings,auto_offer}')::boolean = false from rcc where k = 'board1'));

-- Spots: 2 Reset or full visits a month for each groomer; a 3rd needs an override. Maintenance uses no spot.
select public.staff_care_tag('30000000-0000-0000-0000-000000cc0b01', (select id from icc where k = 'a'), 'reset');
select public.staff_care_tag('30000000-0000-0000-0000-000000cc0b05', (select id from icc where k = 'b'), 'reset');
select public.staff_care_tag('30000000-0000-0000-0000-000000cc0b02', (select id from icc where k = 'a'), 'maintenance');
do $$ begin
  begin perform public.staff_care_tag('30000000-0000-0000-0000-000000cc0b03', (select id from icc where k = 'a'), 'full'); insert into tcc values ('spots', false);
  exception when others then insert into tcc values ('spots', sqlerrm = 'care_spots_full'); end;
  begin perform public.staff_care_tag('30000000-0000-0000-0000-000000cc0b03', (select id from icc where k = 'b'), 'reset', true); insert into tcc values ('other', false);
  exception when others then insert into tcc values ('other', sqlerrm = 'care_member'); end;
end $$;
select pg_temp.check('CWR5: the 3rd spot in a month is refused, and maintenance visits use no spot', (select ok from tcc where k = 'spots'));
select pg_temp.check('CWR6: a visit can only be marked for that client''s own pet', (select ok from tcc where k = 'other'));
select public.staff_care_tag('30000000-0000-0000-0000-000000cc0b03', (select id from icc where k = 'a'), 'full', true);
reset role;
select pg_temp.check('CWR7: staff can pass the limit (3 spots used)',
  private.care_spots_used('00000000-0000-0000-0000-00000000000e',
    (select (starts_at at time zone 'America/Toronto')::date from public.appointments where id = '30000000-0000-0000-0000-000000cc0b01')) = 3);
set role authenticated;
select pg_temp.check('CWR8: Cash out gets the set $10 for a maintenance visit and their pick for a Reset visit',
  (public.staff_care_for('10000000-0000-0000-0000-000000cc0a01', '30000000-0000-0000-0000-000000cc0b02') #>> '{visit,price}')::numeric = 10
  and (public.staff_care_for('10000000-0000-0000-0000-000000cc0a01', '30000000-0000-0000-0000-000000cc0b01') #>> '{visit,price}')::numeric = 25
  and public.staff_care_for('10000000-0000-0000-0000-000000cc0a01', '30000000-0000-0000-0000-000000cc0b04') -> 'visit' = 'null'::jsonb
  and jsonb_array_length(public.staff_care_for('10000000-0000-0000-0000-000000cc0a01', null) -> 'members') = 1);
select public.staff_care_untag('30000000-0000-0000-0000-000000cc0b03');

-- Consent needs a name.
do $$ begin
  begin perform public.staff_care_action((select id from icc where k = 'a'), 'consent', ' '); insert into tcc values ('consent', false);
  exception when others then insert into tcc values ('consent', sqlerrm = 'care_consent_name'); end;
end $$;
select public.staff_care_action((select id from icc where k = 'a'), 'consent', 'TEST CareA');
select pg_temp.check('CWR9: the signed form is recorded with a name and a date',
  (select ok from tcc where k = 'consent')
  and (select consent_at is not null and consent_name = 'TEST CareA' from public.care_members where id = (select id from icc where k = 'a')));
reset role;

-- Misses. A move with 3 days' notice and a change we asked for don't count.
insert into public.visit_changes (appointment_id, client_id, kind, notice_hours, source, salon_asked) values
  ('30000000-0000-0000-0000-000000cc0b01', '10000000-0000-0000-0000-000000cc0a01', 'moved', 72, 'client', false),
  ('30000000-0000-0000-0000-000000cc0b01', '10000000-0000-0000-0000-000000cc0a01', 'cancelled', 5, 'staff', true);
select pg_temp.check('CWR10: plenty of notice, or a change we asked for, is not a miss',
  (select misses = 0 from public.care_members where id = (select id from icc where k = 'a')));
insert into public.visit_changes (appointment_id, client_id, kind, notice_hours, source) values
  ('30000000-0000-0000-0000-000000cc0b01', '10000000-0000-0000-0000-000000cc0a01', 'cancelled', 10, 'client');
select pg_temp.check('CWR11: the first late cancel counts once and sends them to the bottom of the list',
  (select misses = 1 and status = 'waiting' and listed_at > now() - interval '1 minute' from public.care_members where id = (select id from icc where k = 'a')));
insert into public.visit_changes (appointment_id, client_id, kind, notice_hours, source) values
  ('30000000-0000-0000-0000-000000cc0b01', '10000000-0000-0000-0000-000000cc0a01', 'no_show', null, 'staff');
select pg_temp.check('CWR12: the same visit is never counted twice',
  (select misses = 1 from public.care_members where id = (select id from icc where k = 'a')));
insert into public.visit_changes (appointment_id, client_id, kind, notice_hours, source) values
  ('30000000-0000-0000-0000-000000cc0b02', '10000000-0000-0000-0000-000000cc0a01', 'cancelled', 20, 'client');
select pg_temp.check('CWR13: the second miss ends the program for that pet',
  (select misses = 2 and status = 'ended' and ended_reason = 'Missed 2 visits' from public.care_members where id = (select id from icc where k = 'a')));
insert into public.visit_changes (appointment_id, client_id, kind, source) values
  ('30000000-0000-0000-0000-000000cc0b02', '10000000-0000-0000-0000-000000cc0a01', 'restored', 'staff');
select pg_temp.check('CWR14: undoing the cancel takes the miss back and puts them back on the list',
  (select misses = 1 and status = 'waiting' and ended_reason is null from public.care_members where id = (select id from icc where k = 'a')));
set role authenticated;
select public.staff_care_action((select id from icc where k = 'a'), 'forgive');
select pg_temp.check('CWR15: staff can forgive a miss',
  (select misses = 0 from public.care_members where id = (select id from icc where k = 'a')));
reset role;

-- A finished Reset visit moves the pet off the waiting list.
update public.appointments set status = 'done' where id = '30000000-0000-0000-0000-000000cc0b05';
select pg_temp.check('CWR16: after the Reset visit the pet leaves the waiting list',
  (select status = 'served' from public.care_members where id = (select id from icc where k = 'b')));

-- Ongoing: a limit per groomer, which staff can pass.
update public.app_settings set value = value || '{"ongoing_cap": 1}' where key = 'care_program';
update public.care_members set staff_id = '00000000-0000-0000-0000-00000000000e' where id in (select id from icc where k in ('b', 'c'));
update public.care_members set status = 'waiting' where status = 'ongoing' and staff_id = '00000000-0000-0000-0000-00000000000e' and id not in (select id from icc);
set role authenticated;
select public.staff_care_action((select id from icc where k = 'b'), 'ongoing');
do $$ begin
  begin perform public.staff_care_action((select id from icc where k = 'c'), 'ongoing'); insert into tcc values ('cap', false);
  exception when others then insert into tcc values ('cap', sqlerrm = 'care_ongoing_full'); end;
end $$;
select public.staff_care_action((select id from icc where k = 'c'), 'ongoing', null, true);
select pg_temp.check('CWR17: the ongoing limit warns, and staff can pass it',
  (select ok from tcc where k = 'cap')
  and (select status = 'ongoing' from public.care_members where id = (select id from icc where k = 'c')));
select public.staff_care_action((select id from icc where k = 'c'), 'waiting');
select public.staff_care_action((select id from icc where k = 'b'), 'waiting');
reset role;
update public.app_settings set value = value || '{"ongoing_cap": 6}' where key = 'care_program';

-- Offers. Off: a late cancel offers nothing.
select public.staff_care_tag('30000000-0000-0000-0000-000000cc0b04', (select id from icc where k = 'a'), 'reset', true)
  from (select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', false)) s, (select set_config('role', 'authenticated', false)) r;
reset role;
set session_replication_role = replica;
update public.appointments set status = 'cancelled', cancelled_at = now() where id = '30000000-0000-0000-0000-000000cc0b04';
set session_replication_role = origin;
select pg_temp.check('CWR18: while offer texts are switched off, nothing is offered',
  private.care_offer_next('30000000-0000-0000-0000-000000cc0b04') is null and not exists (select 1 from public.care_offers));
update public.app_settings set value = value || '{"auto_offer": true}' where key = 'care_program';
update public.care_members set misses = 0 where id = (select id from icc where k = 'a');
update public.care_visits set miss_counted = false where appointment_id = '30000000-0000-0000-0000-000000cc0b04';
insert into public.visit_changes (appointment_id, client_id, kind, notice_hours, source) values
  ('30000000-0000-0000-0000-000000cc0b04', '10000000-0000-0000-0000-000000cc0a01', 'cancelled', 30, 'client');
select pg_temp.check('CWR19: a late cancel offers the spot to the next dog on the list (Birch: urgent; never the cat, never the one who cancelled)',
  (select count(*) = 1 and bool_and(member_id = (select id from icc where k = 'b') and status = 'offered' and reply_by > now()) from public.care_offers)
  and exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cc0a02' and template = 'care_offer'
               and body like '%TEST Birch on %' and body like '%Reply YES%'));
insert into tcc select 'no', private.care_offer_answer('10000000-0000-0000-0000-000000cc0a02', false) = 'declined';
select pg_temp.check('CWR20: NO passes it to the next dog (Cedar), and Birch keeps their place',
  (select ok from tcc where k = 'no')
  and (select status from public.care_offers where member_id = (select id from icc where k = 'b')) = 'declined');
select pg_temp.check('CWR20b: Cedar now holds the offer',
  (select count(*) = 1 from public.care_offers where member_id = (select id from icc where k = 'c') and status = 'offered')
  and (select status = 'waiting' from public.care_members where id = (select id from icc where k = 'b')));
-- No answer in time: it passes on (nobody is left, so it just closes).
update public.care_offers set reply_by = now() - interval '1 minute' where status = 'offered';
insert into tcc select 'tick', private.care_offers_tick() = 1;
select pg_temp.check('CWR21: an offer nobody answers in time runs out', (select ok from tcc where k = 'tick')
  and (select status from public.care_offers where member_id = (select id from icc where k = 'c')) = 'expired');
select pg_temp.check('CWR22: a late YES is told the spot has gone',
  private.care_offer_answer('10000000-0000-0000-0000-000000cc0a03', true) = 'gone');
-- YES in time takes the spot.
delete from public.care_offers;
insert into public.care_offers (member_id, appointment_id, staff_id, slot_start, slot_end, reply_by)
select (select id from icc where k = 'c'), a.id, '00000000-0000-0000-0000-00000000000e', a.starts_at, a.ends_at, now() + interval '2 hours'
  from public.appointments a where a.id = '30000000-0000-0000-0000-000000cc0b04';
select pg_temp.check('CWR23: YES in time takes the spot (booked by itself since part 2), and it shows on the board',
  private.care_offer_answer('10000000-0000-0000-0000-000000cc0a03', true) in ('accepted', 'booked'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('CWR24: the board lists the accepted offer',
  exists (select 1 from jsonb_array_elements(public.staff_care_board() -> 'offers') x where x ->> 'status' = 'accepted' and x ->> 'pet' = 'TEST Cedar'));
reset role;
select pg_temp.check('CWR25: someone with no offer gets no answer from the program (their YES is handled as before)',
  private.care_offer_answer('10000000-0000-0000-0000-000000cc0a04', true) is null);

-- The same through a real text reply (texting switched on just for this check).
create temp table keepcc as select value from public.app_settings where key = 'texting';
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.care_offers set status = 'offered', answered_at = null;
select public.texts_incoming('905-555-7703', 'Yes please', 'care-test-yes-1');
select pg_temp.check('CWR26: a YES text takes the offer and gets the "holding your spot" reply',
  (select status = 'accepted' from public.care_offers where member_id = (select id from icc where k = 'c'))
  and exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-000000cc0a03' and template = 'care_offer_yes'));
update public.app_settings set value = (select value from keepcc) where key = 'texting';

-- Tidy up so later test files see the program as it ships.
update public.app_settings set value = value || '{"auto_offer": false}' where key = 'care_program';
delete from public.care_members where client_id::text like '10000000-0000-0000-0000-000000cc0a0_';
reset request.jwt.claim.sub;
