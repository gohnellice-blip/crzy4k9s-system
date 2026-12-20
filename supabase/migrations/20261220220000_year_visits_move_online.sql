-- Fable break-it test, round 3, finding H1 (Dec 20): clients can move next year's visits online.
--
-- Plain English:
--   * Published visits were saved with no service attached, so Move told clients "this visit has more than one pet
--     or service, please call us". Publishing now attaches the service (matched by name, for that pet's species),
--     and visits already published get it filled in (nothing else about them changes, no texts).
--   * Online moves only reached 60 days ahead. A visit from next year's schedule can now be moved up to one week past
--     its planned date, and the time finder opens on that visit's own week. Other visits keep the 60 days.
--   * "Please call us" now names the real reason only when a visit really has more than one pet or service.
-- New: private.year_service, private.move_last_day. Changed: site_available (window end), site_move (window end),
-- site_move_options (call_multi, windowFrom, lastDay), staff_year_publish_step (service attached).
-- The two pricing triggers (kept price, program price) step aside while publishing, so a visit months away isn't
-- priced as Catch-up/Reset just for being far from the last finished visit.
-- To undo: re-run those four functions from 20261213000400 / 20261219003000 / 20261220034700 and drop the two new ones.

create or replace function private.year_service(p_pet uuid, p_what text)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.services s join public.pets p on p.id = p_pet
   where s.name = p_what and s.active and s.species in ('any', p.species)
   order by s.online_bookable desc, s.sort_order limit 1
$$;
revoke all on function private.year_service(uuid, text) from public, anon, authenticated;

-- Last day a client may move this visit to: 60 days ahead, or a week past a published year visit's planned date.
create or replace function private.move_last_day(p_appt uuid)
returns date language sql stable security definer set search_path = '' as $$
  select greatest(private.local_date(now()) + 60,
    coalesce((select private.local_date(a.starts_at) + 7 from public.appointments a
               where a.id = p_appt and exists (select 1 from public.schedule_draft_visits dv where dv.appointment_id = a.id)),
             private.local_date(now()) + 60))
$$;
revoke all on function private.move_last_day(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  today date := (now() at time zone 'America/Toronto')::date;
  d date; result jsonb := '[]'::jsonb; times jsonb; late integer;
  svc public.services; pet public.pets; lead uuid[]; alt uuid; usual record;
  all_times timestamptz[] := '{}'; ts timestamptz[]; lead_ts timestamptz[]; t timestamptz;
  scored jsonb := '[]'::jsonb; best jsonb; pick jsonb;
  mv uuid; mv_who uuid[]; mv_fill boolean; mp jsonb;   -- 110: moving a visit
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  select * into pet from public.pets where id = p_pet and client_id = c.id and status = 'active';
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  select * into svc from public.services where id = p_service and active and online_bookable and not needs_consult;
  if svc.id is null then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into lead from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into lead from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  select * into usual from private.pet_usual(p_pet);
  -- 110: moving one of this client's visits: same groomer(s), the visit never blocks itself, estimates = the move price.
  mv := nullif(current_setting('crzy.moving', true), '')::uuid;
  if mv is not null and not exists (select 1 from public.appointments x where x.id = mv and x.client_id = c.id and x.status in ('booked', 'requested')) then
    mv := null;
  end if;
  if mv is not null then
    select array_agg(staff_id) into mv_who from public.appointment_staff where appointment_id = mv;
    mv_fill := not exists (select 1 from public.appointment_staff s join private.groomers_for(p_service, pet.species) g
                            on g.staff_id = s.staff_id and g.role = 'lead' where s.appointment_id = mv);
  end if;
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, private.move_last_day(nullif(current_setting('crzy.moving', true), '')::uuid)),
                                  interval '1 day')::date loop
    if mv is not null then
      select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts_for(p_pet, p_service, d, mv_who, mv_fill) x;
    else
      select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts(p_pet, p_service, d) x;
    end if;
    times := coalesce((select jsonb_agg(to_char(x at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by x) from unnest(ts) x), '[]'::jsonb);
    -- Score each time with the groomer it would go to.
    if cardinality(ts) > 0 then
      alt := private.easy_dog_groomer(p_pet, p_service, d);
      if alt is not null and svc.groomers_needed = 1 and not (alt = any (lead)) then
        select coalesce(array_agg(x), '{}') into lead_ts from private.client_starts_for(p_pet, p_service, d, lead, false) x;
      else
        lead_ts := ts;
      end if;
      foreach t in array ts loop
        scored := scored || jsonb_build_object('date', d, 'time', to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'),
          'score', private.time_score(case when t = any (lead_ts) then lead else array[alt] end, t, svc.planned_minutes, usual.dow, usual.tm));
      end loop;
    end if;
    all_times := all_times || ts;
    late := private.days_late_for(p_pet, d);
    pick := private.program_pick(p_pet, p_service, d);   -- 107: monthly services (program or à la carte price)
    mp := case when mv is not null then private.move_price(mv, d) end;
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', case when private.estimate_held(p_pet) then null when mp is not null then (mp ->> 'price')::numeric
                       else private.service_price(p_pet, p_service, d, late) end,
      'priceRule', case when pick is null then null when pick ->> 'rule' = 'regular' then 'regular' else 'program' end,
      'programPrice', case when pick is not null then (pick ->> 'programPrice')::numeric end,
      'timing', case when mv is not null then coalesce(mp ->> 'timing', '') when pick is not null then ''
                     when (select category from public.services where id = p_service) not in ('groom', 'bath_tidy') then ''
                     when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  -- Suggested times: the best 3 (score 3+), only when there's a real choice (4+ times).
  if cardinality(all_times) >= 4 then
    select coalesce(jsonb_agg(jsonb_build_object('date', b.e ->> 'date', 'time', b.e ->> 'time') order by b.e ->> 'time'), '[]'::jsonb) into best
      from (select e from jsonb_array_elements(scored) e where (e ->> 'score')::integer >= 3
             order by (e ->> 'score')::integer desc, e ->> 'time' limit 3) b;
  end if;
  return jsonb_build_object('ok', true, 'days', result, 'best', coalesce(best, '[]'::jsonb), 'last_day', private.move_last_day(nullif(current_setting('crzy.moving', true), '')::uuid));
end;
$function$;
CREATE OR REPLACE FUNCTION public.site_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb; a public.appointments; starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; fd jsonb; fee numeric := 0; pass boolean := false; court boolean := false; pct integer := 0;
  mp jsonb; newp numeric; oldp numeric; told timestamptz;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    o := public.site_move_options(p ->> 'code', (p ->> 'ticket')::uuid);
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if not (o ->> 'ok')::boolean then return o; end if;
  select * into a from public.appointments where id = (o ->> 'ticket')::uuid;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := private.local_date(starts);
  if d < today or d > private.move_last_day(a.id) then return jsonb_build_object('ok', false, 'error', 'date'); end if;

  -- Short notice: the same fee rule as a cancel (110). The client sees the exact amount and ticks it.
  if a.status = 'booked' then
    fd := private.fee_decision(a.id, 'cancel');
    pct := coalesce((fd ->> 'policy_percent')::integer, 0);
    pass := coalesce((fd ->> 'pass_available')::boolean, false);
    court := coalesce((fd ->> 'courtesy')::boolean, false);
    fee := case when pass or court then 0 else coalesce((fd ->> 'full_fee')::numeric, 0) end;
    told := (fd ->> 'told_at')::timestamptz;
    if pct > 0 and ((p ->> 'acknowledged') is distinct from 'true' or coalesce((p ->> 'fee')::numeric, -1) <> fee) then
      return jsonb_build_object('ok', false, 'error', 'fee', 'fee', fee, 'feeFull', (fd ->> 'full_fee')::numeric, 'pass', pass, 'courtesy', court, 'feePercent', pct);
    end if;
  end if;

  -- A higher estimate for the new day needs the client's OK (Ellice, Dec 13: prices only change with acknowledgement).
  mp := private.move_price(a.id, d);
  newp := (mp ->> 'price')::numeric; oldp := (mp ->> 'current')::numeric;
  if newp > oldp and coalesce((p ->> 'price')::numeric, -1) <> newp then
    return jsonb_build_object('ok', false, 'error', 'price', 'price', newp, 'was', oldp, 'why', mp ->> 'why');
  end if;

  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  perform set_config('crzy.moving', a.id::text, true);   -- the visit being moved never blocks itself (110)
  -- Same groomer (Ellice, Dec 3): only times for the groomer(s) already on this appointment.
  if not exists (select 1 from private.client_starts_for((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d,
                   (select array_agg(s.staff_id) from public.appointment_staff s where s.appointment_id = a.id),
                   not exists (select 1 from public.appointment_staff s
                                 join private.groomers_for((o -> 'service' ->> 'id')::uuid, (select species from public.pets where id = (o -> 'pet' ->> 'id')::uuid)) g
                                   on g.staff_id = s.staff_id and g.role = 'lead'
                                where s.appointment_id = a.id)) t where t = starts) then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  perform set_config('crzy.moving', '', true);

  -- The new estimate (the client OK'd a higher one; a lower one applies by itself). Any Price check for it is closed.
  if newp is distinct from oldp then
    perform set_config('crzy.program_reprice', '1', true);
    perform set_config('crzy.price_reason', case when newp > oldp then 'Moved online: client OK''d the new estimate' else 'Moved online: lower estimate' end, true);
    update public.appointment_items
       set quoted_price = newp, price_pending = null,
           service_id = coalesce((mp ->> 'service')::uuid, service_id),
           description = case when description = (select x.name from public.services x where x.id = service_id) then coalesce(mp ->> 'name', description) else description end,
           price_rule = case when price_rule in ('program', 'regular') then coalesce(mp ->> 'rule', price_rule) else price_rule end,
           notes = case when coalesce(notes, '') in ('', 'Catch-up', 'Reset') then mp ->> 'timing' else notes end
     where id = (mp ->> 'item')::uuid;
    perform set_config('crzy.program_reprice', '', true);
    perform set_config('crzy.price_reason', '', true);
  end if;
  update public.appointment_items set price_pending = null where id = (mp ->> 'item')::uuid and price_pending is not null;
  update public.requests set done = true, status = 'approved', handled_at = now(),
         details = details || jsonb_build_object('resolved', 'Moved online: the client saw and OK''d the estimate')
   where kind = 'other' and not done and details ->> 'priceCheck' = mp ->> 'item';

  -- Short-notice fee or VIP pass, recorded like a cancel.
  if pct > 0 and pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'VIP life happens pass: moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif pct > 0 and court then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'One-time courtesy: first short-notice change in 12 months · moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            pct || '% fee + HST: moved with ' || (fd ->> 'hours_notice') || ' hours notice (told us '
              || to_char(told at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')', null);
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, 'approved', jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'online', true,
    'notice', case when pct = 0 then '48+ hrs notice'
                   when pass then 'Short notice: VIP life happens pass used'
                   else 'Short notice: ' || private.money_text(fee) || ' fee added to their account (they agreed online)' end,
    'estimate', newp,
    'booked', 'Moved online' || case when newp is distinct from oldp then ' (estimate now ' || private.money_text(newp) || ')' else '' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', pct > 0,
    'fee', fee, 'pass', pct > 0 and pass, 'courtesy', pct > 0 and court, 'estimate', newp);
end;
$function$;
CREATE OR REPLACE FUNCTION public.site_move_options(p_code text, p_appt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; i public.appointment_items; s public.services; pet public.pets;
  hrs numeric; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if (select count(*) from public.appointment_items where appointment_id = a.id) <> 1 then
    return jsonb_build_object('ok', false, 'error', 'call_multi');
  end if;
  select * into i from public.appointment_items where appointment_id = a.id;
  select * into s from public.services where id = i.service_id and active;
  select * into pet from public.pets where id = i.pet_id and status = 'active';
  if s.id is null or pet.id is null or not s.online_bookable or s.needs_consult then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := case when a.status = 'booked' then private.fee_decision(a.id, 'cancel') end;   -- the same rule as a cancel
  return jsonb_build_object('ok', true, 'ticket', a.id,
    -- Times to show first and last (Dec 20): a visit from next year's schedule opens on its own week, and can move
    -- up to a week past its planned date even when that is more than 60 days away.
    'windowFrom', greatest(private.local_date(now()), private.local_date(a.starts_at) - 7),
    'lastDay', private.move_last_day(a.id),
    'pet', jsonb_build_object('id', pet.id, 'name', pet.name, 'species', pet.species),
    'service', jsonb_build_object('id', s.id, 'name', coalesce(i.description, s.name)),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end,
    'price', i.quoted_price,
    'feePercent', coalesce((d ->> 'policy_percent')::integer, 0),
    'feeFull', coalesce((d ->> 'full_fee')::numeric, 0),
    'pass', coalesce((d ->> 'pass_available')::boolean, false),
    'courtesy', coalesce((d ->> 'courtesy')::boolean, false),
    'fee', case when coalesce((d ->> 'pass_available')::boolean, false) or coalesce((d ->> 'courtesy')::boolean, false) then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end);
end;
$function$;
CREATE OR REPLACE FUNCTION public.staff_year_publish_step(p_draft uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  dr public.schedule_drafts; c uuid; v public.schedule_draft_visits; started timestamptz := clock_timestamp();
  ap uuid; ok boolean; why text; n_booked int; first_at timestamptz; left_n int; x jsonb;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into dr from public.schedule_drafts where id = p_draft for update;
  if dr.id is null or dr.status not in ('ready', 'publishing') then raise exception 'That draft can''t be published (it isn''t finished, or was already published).'; end if;
  if dr.status = 'ready' then
    if exists (select 1 from public.schedule_drafts where status in ('publishing', 'published') and year_start = dr.year_start) then
      raise exception 'A schedule for this year was already published.';
    end if;
    update public.schedule_drafts set status = 'publishing' where id = p_draft;
  end if;
  for c in select distinct dv.client_id from public.schedule_draft_visits dv
            where dv.draft_id = p_draft and dv.starts_at is not null and dv.appointment_id is null and dv.how not in ('none', 'already')
              and not exists (select 1 from public.schedule_year_clients y where y.draft_id = p_draft and y.client_id = dv.client_id)
            order by 1 loop
    exit when clock_timestamp() - started > interval '4 seconds';
    perform set_config('app.no_texts', 'on', true);
    -- The draft already passed every booking rule; only a clash or new time off since then stops a visit now.
    perform set_config('crzy.skip_rules', 'on', true);
    perform set_config('crzy.year_publish', 'on', true);   -- the price below is the visit's price (no Catch-up/Reset by distance)
    for v in select * from public.schedule_draft_visits where draft_id = p_draft and client_id = c and starts_at is not null
               and appointment_id is null and how not in ('none', 'already') order by starts_at loop
      ok := true; why := null;
      if v.starts_at <= now() then ok := false; why := 'In the past now';
      elsif exists (select 1 from public.time_off t where t.staff_id = v.staff_id and t.starts_at < v.ends_at and t.ends_at > v.starts_at) then
        ok := false; why := 'Day off or closed since the draft: book by hand';
      else
        begin
          perform private.check_slot(v.staff_id, v.starts_at, v.ends_at, 'nails', false);
        exception when others then ok := false; why := 'Taken since the draft: book by hand';
        end;
      end if;
      if not ok then
        update public.schedule_draft_visits set how = 'none', note = why where id = v.id;
        continue;
      end if;
      insert into public.appointments (client_id, starts_at, ends_at, status, source)
      values (c, v.starts_at, v.ends_at, 'booked', 'staff') returning id into ap;
      insert into public.appointment_staff (appointment_id, staff_id) values (ap, v.staff_id);
      for x in select * from jsonb_array_elements(v.items) loop
        insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
        values (ap, (x ->> 'pet')::uuid, private.year_service((x ->> 'pet')::uuid, x ->> 'what'), x ->> 'what',
                private.year_visit_price((x ->> 'pet')::uuid, x ->> 'what'));
      end loop;
      update public.schedule_draft_visits set appointment_id = ap where id = v.id;
    end loop;
    perform set_config('crzy.skip_rules', '', true);
    perform set_config('crzy.year_publish', '', true);
    perform set_config('app.no_texts', '', true);
    select count(*), min(dv.starts_at) into n_booked, first_at from public.schedule_draft_visits dv
     where dv.draft_id = p_draft and dv.client_id = c and dv.appointment_id is not null;
    insert into public.schedule_year_clients (draft_id, client_id, visits) values (p_draft, c, n_booked);
    if n_booked > 0 then
      perform private.queue_text('year_booked', null, c, now(),
        n_booked || ' visit' || case when n_booked = 1 then '' else 's' end || ', starting '
        || trim(to_char(first_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')) || '.');
    end if;
  end loop;
  select count(distinct dv.client_id) into left_n from public.schedule_draft_visits dv
   where dv.draft_id = p_draft and dv.starts_at is not null and dv.appointment_id is null and dv.how not in ('none', 'already')
     and not exists (select 1 from public.schedule_year_clients y where y.draft_id = p_draft and y.client_id = dv.client_id);
  if left_n = 0 then update public.schedule_drafts set status = 'published', finished_at = now() where id = p_draft; end if;
  return jsonb_build_object('left', left_n,
    'done', (select count(*) from public.schedule_year_clients where draft_id = p_draft),
    'booked', (select count(*) from public.schedule_draft_visits where draft_id = p_draft and appointment_id is not null));
end;
$function$;

CREATE OR REPLACE FUNCTION private.apply_kept_price()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare starts timestamptz; kept_kind text;
begin
  -- Next year's schedule sets its own on-schedule price while publishing (Dec 20).
  if coalesce(current_setting('crzy.year_publish', true), '') = 'on' then return new; end if;
  if new.service_id is null or new.pet_id is null then return new; end if;
  select category into kept_kind from public.services where id = new.service_id;
  if kept_kind not in ('groom', 'bath_tidy')
     or not exists (select 1 from public.pet_kept_prices where pet_id = new.pet_id and kind = kept_kind) then
    return new;
  end if;
  select starts_at into starts from public.appointments where id = new.appointment_id;
  new.quoted_price := private.price_for(new.pet_id, new.service_id,
                        coalesce(private.days_late_for(new.pet_id, private.local_date(starts)), 0));
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.apply_program_price()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare fam text; pick jsonb; old_name text; day date;
begin
  -- Next year's schedule sets its own on-schedule price while publishing (Dec 20).
  if coalesce(current_setting('crzy.year_publish', true), '') = 'on' then return new; end if;
  if tg_op = 'UPDATE' and new.service_id is not distinct from old.service_id then
    -- Staff typed a different price: keep it, and never re-price it automatically.
    if new.quoted_price is distinct from old.quoted_price and old.price_rule in ('program', 'regular', 'grace')
       and coalesce(current_setting('crzy.program_reprice', true), '') <> '1' then
      new.price_rule := 'staff';
    end if;
    return new;
  end if;
  if new.service_id is null or new.pet_id is null or new.perk is not null then new.price_rule := null; return new; end if;
  select program_family, name into fam, old_name from public.services where id = new.service_id;
  if fam is null then new.price_rule := null; return new; end if;
  -- DaySmart imports and past visits keep the price they came with (no real client's price changes).
  if exists (select 1 from public.appointments a where a.id = new.appointment_id
              and (a.source = 'daysmart' or a.status not in ('booked', 'requested'))) then
    new.price_rule := null; return new;
  end if;
  select private.local_date(starts_at) into day from public.appointments where id = new.appointment_id;
  pick := private.program_pick(new.pet_id, new.service_id, coalesce(day, private.local_date(now())));
  if (pick ->> 'service')::uuid <> new.service_id then
    if new.description is null or new.description = old_name then new.description := pick ->> 'name'; end if;
    new.service_id := (pick ->> 'service')::uuid;
  end if;
  new.quoted_price := (pick ->> 'price')::numeric;
  new.price_rule := pick ->> 'rule';
  return new;
end;
$function$;

-- Visits already published: attach the service (no texts, prices unchanged).
do $$ begin
  perform set_config('app.no_texts', 'on', true);
  perform set_config('crzy.year_publish', 'on', true);   -- prices unchanged
  update public.appointment_items i set service_id = private.year_service(i.pet_id, i.description)
    from public.schedule_draft_visits dv
   where dv.appointment_id = i.appointment_id and i.service_id is null and private.year_service(i.pet_id, i.description) is not null;
  perform set_config('crzy.year_publish', '', true);
  perform set_config('app.no_texts', '', true);
end $$;
