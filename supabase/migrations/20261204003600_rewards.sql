-- =====================================================================
-- Rewards: an earned status for clients who keep their visits (Ellice, Dec 4)
--
-- Plain English (rules decided Dec 3, framework):
--   * Never a lower price. Status is earned after 6 visits in a row kept on
--     time and on plan (no more than a week past their planned date).
--   * A no-show resets the count to zero. So does a visit that comes more
--     than a week late. It's earned back the same way.
--   * Perks: first choice of times when the next booking cycle opens,
--     priority for holiday spots, a small extra each visit (nose and paw
--     balm or a nail buff), a photo with the visit notes, and a yearly skin
--     and coat summary.
--   * The name, the number of visits and the perks live in app_settings
--     ('rewards'), so they can change without new code. Counted per client
--     (household), from their visits in the system.
--   * Clients see their status and progress on their Home page; staff see a
--     ⭐ on the appointment with the perks to give.
-- =====================================================================

insert into public.app_settings (key, value) values ('rewards', jsonb_build_object(
  'name', 'Crzy Crew',
  'needed', 6,
  'perks', jsonb_build_array(
    'First choice of times when the next booking cycle opens',
    'Priority for holiday spots',
    'A little extra every visit: nose and paw balm or a nail buff',
    'A photo with your visit notes',
    'A yearly skin and coat summary for each pet')
)) on conflict (key) do nothing;

-- The client's streak: newest visit backwards, counting kept, on-time visits until a
-- no-show or a late visit breaks it.
create or replace function private.client_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s jsonb := coalesce((select value from public.app_settings where key = 'rewards'), '{}'::jsonb);
  needed int := coalesce((s ->> 'needed')::int, 6);
  plan_days int := 7 * coalesce((select nullif(how_often, 'help')::int from public.client_preferences where client_id = p_client), 6);
  r record; prev_day date; kept int := 0; broke text := null; last_kept date;
begin
  for r in
    select private.local_date(a.starts_at) as day, a.status
      from public.appointments a
     where a.client_id = p_client
       and (a.status in ('done', 'no_show') or (a.status = 'booked' and a.ends_at < now()))
     order by a.starts_at desc
  loop
    if r.status = 'no_show' then broke := 'no_show'; exit; end if;
    if prev_day is not null and r.day = prev_day then continue; end if;   -- two pets the same day = one visit
    if prev_day is not null and (prev_day - r.day) > plan_days + 7 then
      kept := kept - 1;                     -- the visit after this one came more than a week late: it doesn't count
      broke := 'late'; exit;
    end if;
    kept := kept + 1;
    if last_kept is null then last_kept := r.day; end if;
    prev_day := r.day;
  end loop;
  return jsonb_build_object('name', coalesce(s ->> 'name', 'Rewards'), 'needed', needed, 'kept', kept,
    'member', kept >= needed, 'to_go', greatest(needed - kept, 0), 'perks', coalesce(s -> 'perks', '[]'::jsonb),
    'plan_weeks', plan_days / 7, 'reset_by', broke, 'last_visit', last_kept);
end;
$$;
revoke all on function private.client_rewards(uuid) from public;

-- The client's own page.
create or replace function public.site_rewards(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true) || private.client_rewards(c.id);
end;
$$;
revoke all on function public.site_rewards(text) from public;
grant execute on function public.site_rewards(text) to anon, authenticated;

-- Staff: status for one client.
create or replace function public.staff_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return private.client_rewards(p_client);
end;
$$;
revoke all on function public.staff_rewards(uuid) from public, anon;
grant execute on function public.staff_rewards(uuid) to authenticated;
