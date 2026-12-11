-- =====================================================================
-- Paste-in 93: FEES EXPLAINED + VIP RELIABILITY (audit plan, stages 4–5 — approved Dec 11, 2026)
-- Needs paste-in 92 (visit history) first.
--
-- 1. One fee decision for cancels and no-shows, with a plain one-line reason that staff see
--    before they confirm, e.g. "18.9 h notice: under 24 h = 100% of $25.00 = $25.00.
--    VIP life happens pass (unused this year) covers it: $0."
--    * cancellation_preview now also returns policy_percent, full_fee, pass_available, reason.
--    * cancel_appointment gets p_use_pass (default true = the pass is used automatically,
--      as clients are told). Staff can pass false = "Charge the fee instead".
--    * no_show_preview(appt): the same reason line for a no-show (the pass there still needs
--      staff to confirm they got back to us the same day).
-- 2. VIP streak (Ellice, Dec 11): a late cancellation (under 48 h) or a move made with under
--    48 h notice breaks the streak, like a no-show. Moves/cancels 48 h+ ahead don't count;
--    the salon's own changes ("We asked for this", Salon closed, declined requests) never count;
--    a change covered by the VIP pass never counts. Counts from Dec 11, 2026 on (the DaySmart
--    export had no cancels or moves).
-- Undo: see the end of this file.
-- =====================================================================

-- ---------- 1. One fee decision ----------
create or replace function private.fee_decision(p_appointment uuid, p_kind text, p_told_at timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; told timestamptz; hrs numeric; pct integer; total numeric; full_fee numeric;
        pass boolean; band text; why text;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return null; end if;
  total := private.appointment_total(p_appointment);
  if p_kind = 'no_show' then
    told := now(); hrs := 0; pct := 100; band := 'no-show';
  else
    told := private.cancel_told_at(p_appointment, p_told_at);
    hrs := round(extract(epoch from (a.starts_at - told)) / 3600.0, 1);
    pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
    band := case when hrs >= 48 then '48 h or more' when hrs >= 24 then '24 to 48 h' else 'under 24 h' end;
  end if;
  full_fee := round(total * pct / 100.0, 2);
  pass := full_fee > 0 and private.vip_pass_applies(p_appointment);
  why := case when p_kind = 'no_show' then 'No-show: 100% of ' || private.money_text(total) || ' = ' || private.money_text(full_fee) || '.'
              when pct = 0 then hrs || ' h notice: ' || band || ' = no fee.'
              else hrs || ' h notice: ' || band || ' = ' || pct || '% of ' || private.money_text(total) || ' = ' || private.money_text(full_fee) || '.' end
      || case when pass and p_kind = 'no_show' then ' VIP life happens pass is unused this year: it can cover this if they got back to us today.'
              when pass then ' VIP life happens pass (unused this year) covers it: $0.'
              when full_fee > 0 and (private.client_rewards(a.client_id) ->> 'member')::boolean then ' VIP pass already used this year.'
              else '' end;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'pass_available', pass, 'told_at', told, 'reason', why);
end;
$$;
revoke all on function private.fee_decision(uuid, text, timestamptz) from public;

-- cancellation_preview: same answer as before (fee_amount = after the pass, as clients are told),
-- plus the reason line and what it would be without the pass.
drop function if exists public.cancellation_preview(uuid, timestamptz);
create function public.cancellation_preview(p_appointment uuid, p_told_at timestamptz default null)
returns table (hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric, told_at timestamptz,
               policy_percent integer, full_fee numeric, pass_available boolean, reason text)
language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; d jsonb;
begin
  if not private.can_act_on(p_appointment) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  return query select (d ->> 'hours_notice')::numeric,
    case when (d ->> 'pass_available')::boolean then 0 else (d ->> 'policy_percent')::integer end,
    case when (d ->> 'pass_available')::boolean then 0::numeric else (d ->> 'full_fee')::numeric end,
    (d ->> 'total')::numeric, (d ->> 'told_at')::timestamptz,
    (d ->> 'policy_percent')::integer, (d ->> 'full_fee')::numeric, (d ->> 'pass_available')::boolean, d ->> 'reason';
end;
$$;
revoke all on function public.cancellation_preview(uuid, timestamptz) from public, anon;
grant execute on function public.cancellation_preview(uuid, timestamptz) to authenticated;

-- cancel_appointment: p_use_pass = false → "Charge the fee instead" (staff only).
drop function if exists public.cancel_appointment(uuid, numeric, text, timestamptz);
create function public.cancel_appointment(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null,
                                          p_told_at timestamptz default null, p_use_pass boolean default true)
returns numeric language plpgsql security definer set search_path = '' as $$
declare a public.appointments; p record; pass boolean; fee numeric;
begin
  select * into p from public.cancellation_preview(p_appointment, p_told_at);
  if not coalesce(p_use_pass, true) and not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  pass := p.pass_available and coalesce(p_use_pass, true);
  fee := case when pass then 0 else p.full_fee end;
  if fee <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', p.full_fee, 'waived',
            'VIP life happens pass: ' || p.hours_notice || ' hours notice', (select auth.uid()), now());
  end if;

  perform set_config('app.cancel_told_at', p.told_at::text, true);   -- the cancel text and the history use the same time
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;
  perform set_config('app.cancel_told_at', '', true);

  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            p.policy_percent || '% fee: cancelled with ' || p.hours_notice || ' hours notice (told us '
              || to_char(p.told_at at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')'
              || case when p.pass_available then ' · VIP pass not used (staff chose to charge the fee)' else '' end,
            (select auth.uid()));
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', p.hours_notice, 'fee_percent', case when pass then 0 else p.policy_percent end,
                             'fee_amount', fee, 'by_staff', private.is_staff(), 'told_at', p.told_at, 'reason', p.reason,
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(p.full_fee) || ' fee waived' end),
          now());
  return fee;
end;
$$;
revoke all on function public.cancel_appointment(uuid, numeric, text, timestamptz, boolean) from public, anon;
grant execute on function public.cancel_appointment(uuid, numeric, text, timestamptz, boolean) to authenticated;

-- No-show: the same reason line before staff choose.
create or replace function public.no_show_preview(p_appointment uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return private.fee_decision(p_appointment, 'no_show');
end;
$$;
revoke all on function public.no_show_preview(uuid) from public, anon;
grant execute on function public.no_show_preview(uuid) to authenticated;

-- ---------- 2. VIP streak counts late cancels and late moves ----------
-- The latest "late change" that counts against the client (from paste-in 92's history).
create or replace function private.last_late_change(p_client uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select max(c.at) from public.visit_changes c
   where c.client_id = p_client and c.kind in ('cancelled', 'moved') and c.notice_hours < 48
     and not c.salon_asked and c.source <> 'daysmart'
     and not exists (select 1 from public.balances b where b.appointment_id = c.appointment_id and b.status = 'waived'
                      and b.reason like 'VIP life happens pass%')
$$;
revoke all on function private.last_late_change(uuid) from public;

create or replace function private.client_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s jsonb := coalesce((select value from public.app_settings where key = 'rewards'), '{}'::jsonb);
  needed int := coalesce((s ->> 'needed')::int, 6);
  plan_days int := 7 * coalesce((select nullif(how_often, 'help')::int from public.client_preferences where client_id = p_client), 6);
  r record; prev_day date; kept int := 0; broke text := null; last_kept date; grace int;
  gift text := case when coalesce((s ->> 'bandanas')::boolean, true)
                    then 'A yearly gift of your choice: a reversible bandana or a paw balm application'
                    else 'A yearly paw balm application' end;
  perks jsonb; pass_last timestamptz := private.vip_pass_used_since(p_client);
  late_at timestamptz := private.last_late_change(p_client);
begin
  for r in
    select private.local_date(a.starts_at) as day, a.status, a.starts_at
      from public.appointments a
     where a.client_id = p_client
       and (a.status in ('done', 'no_show') or (a.status = 'booked' and a.ends_at < now()))
       and not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.perk = 'vip_visit')
     order by a.starts_at desc
  loop
    -- A late cancel or late move (under 48 h) starts the streak over, like a no-show (Ellice, Dec 11).
    if late_at is not null and r.starts_at < late_at then broke := 'late_change'; exit; end if;
    if r.status = 'no_show' then broke := 'no_show'; exit; end if;
    if prev_day is not null and r.day = prev_day then continue; end if;   -- two pets the same day = one visit
    grace := case when exists (select 1 from public.balances b where b.client_id = p_client and b.status = 'waived'
                                 and b.reason like 'VIP life happens pass%'
                                 and private.local_date(b.created_at) between r.day and prev_day) then 14 else 7 end;
    if prev_day is not null and (prev_day - r.day) > plan_days + grace then
      kept := kept - 1;                     -- the visit after this one came more than a week late: it doesn't count
      broke := 'late'; exit;
    end if;
    kept := kept + 1;
    if last_kept is null then last_kept := r.day; end if;
    prev_day := r.day;
  end loop;
  select coalesce(jsonb_agg(case when x #>> '{}' = '{gift}' then to_jsonb(gift) else x end), '[]'::jsonb)
    into perks from jsonb_array_elements(coalesce(s -> 'perks', '[]'::jsonb)) x;
  return jsonb_build_object('name', coalesce(s ->> 'name', 'Rewards'), 'needed', needed, 'kept', kept,
    'member', kept >= needed, 'to_go', greatest(needed - kept, 0), 'perks', perks,
    'plan_weeks', plan_days / 7, 'reset_by', broke, 'last_visit', last_kept,
    'pass_ready', kept >= needed and (pass_last is null or pass_last < now() - interval '365 days'),
    'bandanas', coalesce((s ->> 'bandanas')::boolean, true),
    'milestone', case when kept in (10, 25) then kept end);
end;
$$;
revoke all on function private.client_rewards(uuid) from public;

-- ---------------------------------------------------------------------
-- UNDO (only if asked): re-run the earlier versions of cancellation_preview / cancel_appointment
-- (paste-in from 20261205000400_cancel_time_alt_access.sql) and client_rewards (20261205000100_vip.sql),
-- after:  drop function if exists public.cancel_appointment(uuid, numeric, text, timestamptz, boolean);
--         drop function if exists public.cancellation_preview(uuid, timestamptz);
--         drop function if exists public.no_show_preview(uuid);
--         drop function if exists private.fee_decision(uuid, text, timestamptz);
--         drop function if exists private.last_late_change(uuid);
-- ---------------------------------------------------------------------
