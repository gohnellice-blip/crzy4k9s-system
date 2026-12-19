-- VIP "on time" follows the pet's own schedule (Dec 19, annual schedule testing).
--
-- Found: the VIP streak measured every gap against the household's "How often" answer only. A dog on a
-- 5-week annual schedule in a household that ticked "every 2 weeks" (or 3) could never earn VIP: every
-- visit counted as late. With "every 4 weeks", a 5-week dog was one day from breaking the streak each time.
-- Now on time = within a week of the longest annual schedule the household has running, or "How often",
-- whichever is longer (6 weeks if neither). Nothing else in the VIP rules changes.
--
-- Copied from the latest client_rewards (20261219001000_no_fee_this_time.sql); only plan_days changed.
-- To undo: re-run client_rewards from 20261219001000_no_fee_this_time.sql. Safe to run twice.

CREATE OR REPLACE FUNCTION private.client_rewards(p_client uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s jsonb := coalesce((select value from public.app_settings where key = 'rewards'), '{}'::jsonb);
  needed int := coalesce((s ->> 'needed')::int, 6);
  -- On time = within a week of the pet's own rhythm (Dec 19): the longest annual schedule running for this
  -- household, or the client's "How often", whichever is longer; 6 weeks if neither is set.
  plan_days int := 7 * coalesce(greatest(
    (select nullif(how_often, 'help')::int from public.client_preferences where client_id = p_client),
    (select max(pl.interval_weeks) from public.schedule_plans pl
      where pl.client_id = p_client and pl.status in ('approved', 'booked'))), 6);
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
    -- We cancelled a visit in this gap (Ellice, Dec 18): three more weeks to rebook without losing the streak.
    if exists (select 1 from public.visit_changes c where c.client_id = p_client and c.kind = 'cancelled' and c.salon_asked and c.reason like 'Salon closed%'
                and private.local_date(c.old_starts_at) between r.day and prev_day) then
      grace := grace + 21;
    end if;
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
$function$
;
