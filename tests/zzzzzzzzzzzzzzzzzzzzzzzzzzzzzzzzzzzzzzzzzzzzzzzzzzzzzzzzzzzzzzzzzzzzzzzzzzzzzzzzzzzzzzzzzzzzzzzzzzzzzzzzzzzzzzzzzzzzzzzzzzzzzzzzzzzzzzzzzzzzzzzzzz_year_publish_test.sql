-- Tests: publish the draft, confirm, remind, release (Dec 20). Uses the draft the year-draft test built.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table yp (k text, v jsonb); grant all on yp to authenticated, anon;
insert into yp select 'draft', to_jsonb(id) from public.schedule_drafts where status = 'ready' order by created_at desc limit 1;
update public.clients set link_code = 'YEARPUB001' where id = '10000000-0000-0000-0000-0000000034f1';
create temp table yp_msgs as select coalesce(max(created_at), '-infinity') t from public.messages;
grant select on yp_msgs to authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare r jsonb; n int := 0; begin
  loop
    r := public.staff_year_publish_step((select (v #>> '{}')::uuid from yp where k = 'draft'));
    n := n + 1; exit when (r ->> 'left')::int = 0 or n > 100;
  end loop;
  insert into yp values ('pub', r);
end $$;
reset role;
select pg_temp.check('YP1: publishing finishes; every booked visit is a real appointment with its groomer and a price',
  (select status = 'published' from public.schedule_drafts where id = (select (v #>> '{}')::uuid from yp where k = 'draft'))
  and (select count(*) > 0 and bool_and(a.status = 'booked' and exists (select 1 from public.appointment_staff s where s.appointment_id = a.id))
        from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
       where dv.draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft'))
  and (select bool_and(i.quoted_price = 80) from public.schedule_draft_visits dv join public.appointment_items i on i.appointment_id = dv.appointment_id
        where dv.draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft') and dv.client_id = '10000000-0000-0000-0000-0000000034f1'));
select pg_temp.check('YP2: one "year booked" text per household, saying how many visits and the first day',
  (select count(*) = (select count(*) from public.schedule_year_clients where draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft') and visits > 0)
          and bool_and(m.body like '%visits from March to February are booked: % visit%, starting %. Please look them over%')
     from public.messages m where m.template = 'year_booked'
      and m.client_id in (select client_id from public.schedule_year_clients where draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft'))));
select pg_temp.check('YP3: no per-visit "booked" texts went out for the published visits',
  not exists (select 1 from public.messages m join public.schedule_draft_visits dv on dv.appointment_id = m.appointment_id
               where dv.draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft')));
set role anon;
insert into yp select 'status', public.site_year_status('YEARPUB001');
reset role;
select pg_temp.check('YP4: the client sees their visits for the year, not yet confirmed',
  (select (v -> 'year' ->> 'confirmed')::boolean = false and jsonb_array_length(v -> 'year' -> 'visits') =
          (select count(*) from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
            where dv.draft_id = (select (v2 #>> '{}')::uuid from yp y2(k2, v2) where k2 = 'draft')
              and dv.client_id = '10000000-0000-0000-0000-0000000034f1' and a.status = 'booked')
     from yp where k = 'status'));
set role anon;
select public.site_year_confirm('YEARPUB001');
reset role;
select pg_temp.check('YP5: confirming marks it and sends the thank-you text',
  (select confirmed_by = 'client' from public.schedule_year_clients where draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft')
      and client_id = '10000000-0000-0000-0000-0000000034f1')
  and exists (select 1 from public.messages where template = 'year_confirmed' and client_id = '10000000-0000-0000-0000-0000000034f1'));
-- Day 3: one reminder to anyone still waiting.
update public.schedule_year_clients set published_at = now() - interval '4 days' where draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft');
update public.app_settings set value = value || '{"enabled": true}'::jsonb where key = 'texting';
select private.year_followups();
select private.year_followups();
update public.app_settings set value = value || '{"enabled": false}'::jsonb where key = 'texting';
select pg_temp.check('YP6: one reminder 3 days on, only to those who haven''t confirmed, never twice',
  (select count(*) = 1 from public.messages where template = 'year_confirm_reminder' and client_id = '10000000-0000-0000-0000-0000000034f2')
  and not exists (select 1 from public.messages where template = 'year_confirm_reminder' and client_id = '10000000-0000-0000-0000-0000000034f1'));
create temp table yp_fees as select count(*) n from public.balances; grant select on yp_fees to authenticated;
-- Release needs the final notice first, and its date to pass.
create temp table yp_e0 (m text); grant all on yp_e0 to authenticated;
set role authenticated;
do $$ begin perform public.staff_year_release((select (v #>> '{}')::uuid from yp where k = 'draft'), '10000000-0000-0000-0000-0000000034f3');
  insert into yp_e0 values ('none'); exception when others then insert into yp_e0 values (sqlerrm); end $$;
select public.staff_year_notice((select (v #>> '{}')::uuid from yp where k = 'draft'), '10000000-0000-0000-0000-0000000034f3');
do $$ begin perform public.staff_year_release((select (v #>> '{}')::uuid from yp where k = 'draft'), '10000000-0000-0000-0000-0000000034f3');
  insert into yp_e0 values ('none'); exception when others then insert into yp_e0 values (sqlerrm); end $$;
reset role;
select pg_temp.check('YP6b: no release without the final notice, and not before its date; the notice text names the date',
  (select bool_and(m <> 'none') and bool_or(m like 'Send the final notice first%') and bool_or(m like 'They have until %') from yp_e0)
  and exists (select 1 from public.messages where template = 'year_final_notice' and client_id = '10000000-0000-0000-0000-0000000034f3'
               and body like '%by %day, %. If we don''t hear from you by then, we''ll cancel the visits, with no fee,%'));
update public.schedule_year_clients set release_after = private.local_date(now()) - 1
 where draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft') and client_id = '10000000-0000-0000-0000-0000000034f3';
set role authenticated;
insert into yp select 'released', to_jsonb(public.staff_year_release((select (v #>> '{}')::uuid from yp where k = 'draft'), '10000000-0000-0000-0000-0000000034f3'));
select public.staff_year_confirm_for((select (v #>> '{}')::uuid from yp where k = 'draft'), '10000000-0000-0000-0000-0000000034f2');
insert into yp select 'list', public.staff_year_clients((select (v #>> '{}')::uuid from yp where k = 'draft'));
reset role;
select pg_temp.check('YP7: Release cancels that household''s visits from the schedule, with no fee and no per-visit texts',
  (select (v #>> '{}')::int > 0 from yp where k = 'released')
  and not exists (select 1 from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
                   where dv.draft_id = (select (v #>> '{}')::uuid from yp where k = 'draft') and dv.client_id = '10000000-0000-0000-0000-0000000034f3'
                     and a.status = 'booked')
  and (select n = (select count(*) from public.balances) from yp_fees)
  and not exists (select 1 from public.messages m join public.schedule_draft_visits dv on dv.appointment_id = m.appointment_id
                   where dv.client_id = '10000000-0000-0000-0000-0000000034f3'));
select pg_temp.check('YP7b: Release sends one release text',
  (select count(*) = 1 from public.messages where template = 'year_released' and client_id = '10000000-0000-0000-0000-0000000034f3'));
select pg_temp.check('YP8: staff list shows confirmed by phone and released',
  (select bool_or(e ->> 'confirmedBy' = 'staff') and bool_or(e ->> 'released' is not null)
     from yp, jsonb_array_elements(v) e where k = 'list'));
create temp table yp_err (m text); grant all on yp_err to authenticated, anon;
set role authenticated;
do $$ begin perform public.staff_year_publish_step((select (v #>> '{}')::uuid from yp where k = 'draft')); insert into yp_err values ('none');
exception when others then insert into yp_err values (sqlerrm); end $$;
reset role;
select pg_temp.check('YP9: a published schedule can''t be published again', (select m like 'That draft can''t be published%' from yp_err));
create temp table yp_m2 as select count(*) n from public.messages; grant select on yp_m2 to authenticated;
set role authenticated;
insert into yp select 'prefs', public.staff_prefs_texts('reminder', false);
reset role;
select pg_temp.check('YP10: the preference reminder first only counts who it would text (no texts yet)',
  (select (v ->> 'count')::int >= 1 and v ->> 'sent' = 'false' from yp where k = 'prefs')
  and (select n = (select count(*) from public.messages) from yp_m2));
truncate yp_err;
set role anon;
do $$ begin perform public.staff_prefs_texts('vip', true); insert into yp_err values ('none');
exception when others then insert into yp_err values ('denied'); end $$;
reset role;
select pg_temp.check('YP11: clients can''t send the staff texts', (select m = 'denied' from yp_err));
