-- =====================================================================
-- House booking rules (the first one: nail trims are grouped together)
--
-- Plain English:
--   * booking_rules lists Ellice's own rules, each with an on/off switch.
--     More get added as she remembers them.
--   * Rule "nails_grouped": a nail trim is only offered (a) inside a nail
--     block on the work hours, (b) right next to another nail trim (within
--     15 minutes), or (c) at the end of the day, after the last full groom.
--     Never squeezed in between full grooms.
--   * Staff can still book anything by ticking "Ignore booking rules" on the
--     staff screen (every other check, like hours and double booking, stays).
--     Clients can never ignore rules.
-- =====================================================================

create table if not exists public.booking_rules (
  key         text primary key,
  description text not null,
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);
alter table public.booking_rules enable row level security;
drop policy if exists "staff: full access" on public.booking_rules;
create policy "staff: full access" on public.booking_rules for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.booking_rules to authenticated;

insert into public.booking_rules (key, description) values
  ('nails_grouped', 'Nail trims go in a nail block, right next to other nail trims, or at the end of the day after the last full groom. Never squeezed between full grooms.')
on conflict (key) do nothing;

-- Is this appointment nails only? (Works for DaySmart imports too, which have no service link.)
create or replace function private.is_nails_only(p_appointment uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointment_items i where i.appointment_id = p_appointment)
     and not exists (select 1 from public.appointment_items i left join public.services s on s.id = i.service_id
                      where i.appointment_id = p_appointment
                        and not (coalesce(s.category, '') = 'nails' or (s.id is null and i.description ilike '%nail%')))
$$;

create or replace function private.check_house_rules(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz, p_category text, p_exclude uuid default null)
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
begin
  if p_category = 'nails' and exists (select 1 from public.booking_rules where key = 'nails_grouped' and active) then
    if not (
      -- (a) inside a nail block
      exists (select 1 from public.staff_hours h
               where h.staff_id = p_staff and h.kind = 'nail_block' and h.weekday = wd
                 and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
                 and h.start_time <= private.local_time(p_starts) and h.end_time >= private.local_time(p_ends))
      -- (b) right next to (or alongside) another nail trim
      or exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                  where ast.staff_id = p_staff and a.status in ('booked', 'done')
                    and private.local_date(a.starts_at) = d
                    and (p_exclude is null or a.id <> p_exclude)
                    and a.ends_at >= p_starts - interval '15 minutes' and a.starts_at <= p_ends + interval '15 minutes'
                    and private.is_nails_only(a.id))
      -- (c) end of the day: no full groom starts after it
      or not exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = p_staff and a.status in ('booked', 'done')
                        and private.local_date(a.starts_at) = d
                        and (p_exclude is null or a.id <> p_exclude)
                        and a.starts_at >= p_ends
                        and not private.is_nails_only(a.id))
    ) then
      raise exception 'Booking rule: nail trims go next to other nail trims or at the end of the day, not between full grooms.';
    end if;
  end if;
end;
$$;

create or replace function private.check_slot(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz,
  p_category text, p_is_cat boolean, p_exclude uuid default null)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s public.staff;
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  booked_minutes integer;
  cats integer;
  days_worked integer;
begin
  select * into s from public.staff where id = p_staff and active;
  if not found then
    raise exception 'That groomer is not available.';
  end if;

  if private.local_date(p_ends - interval '1 second') <> d then
    raise exception 'An appointment has to start and end on the same day.';
  end if;

  if not exists (
    select 1 from public.staff_hours h
     where h.staff_id = p_staff and h.kind = 'work' and h.weekday = wd
       and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
       and h.start_time <= private.local_time(p_starts)
       and (h.end_time >= private.local_time(p_ends) or private.local_time(p_ends) = '00:00')) then
    raise exception '% does not work at that time.', s.display_name;
  end if;

  if private.local_time(p_starts) < s.earliest_start or private.local_time(p_ends) > s.latest_end then
    raise exception 'That is outside opening hours for %.', s.display_name;
  end if;

  if p_category in ('groom', 'bath_tidy', 'specialist')
     and private.local_time(p_ends) > s.full_service_must_end_by then
    raise exception 'Full service has to finish by %.', to_char(s.full_service_must_end_by, 'FMHH12:MI AM');
  end if;
  if p_category in ('groom', 'bath_tidy', 'specialist') and s.full_service_latest_start is not null
     and private.local_time(p_starts) > s.full_service_latest_start then
    raise exception 'Full service for % starts no later than %.', s.display_name, to_char(s.full_service_latest_start, 'FMHH12:MI AM');
  end if;

  select coalesce(sum(extract(epoch from (a.ends_at - a.starts_at)) / 60), 0)::integer into booked_minutes
    from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
   where ast.staff_id = p_staff and a.status in ('booked', 'done')
     and private.local_date(a.starts_at) = d
     and (p_exclude is null or a.id <> p_exclude);
  if s.max_daily_minutes is not null
     and booked_minutes + extract(epoch from (p_ends - p_starts)) / 60 > s.max_daily_minutes then
    raise exception 'That would go past % hours for % that day.', round(s.max_daily_minutes / 60.0, 1), s.display_name;
  end if;

  if p_is_cat and s.max_cats_per_day is not null then
    select count(distinct a.id) into cats
      from public.appointments a
      join public.appointment_staff ast on ast.appointment_id = a.id
      join public.appointment_items i on i.appointment_id = a.id
      join public.pets p on p.id = i.pet_id
     where ast.staff_id = p_staff and a.status in ('booked', 'done') and p.species = 'cat'
       and private.local_date(a.starts_at) = d
       and (p_exclude is null or a.id <> p_exclude);
    if cats + 1 > s.max_cats_per_day then
      raise exception 'That would be more than % cats for % that day.', s.max_cats_per_day, s.display_name;
    end if;
  end if;

  if s.max_days_per_week is not null then
    select count(distinct private.local_date(a.starts_at)) into days_worked
      from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done')
       and date_trunc('week', private.local_date(a.starts_at)) = date_trunc('week', d)
       and private.local_date(a.starts_at) <> d
       and (p_exclude is null or a.id <> p_exclude);
    if days_worked >= s.max_days_per_week then
      raise exception 'That would be more than % working days that week for %.', s.max_days_per_week, s.display_name;
    end if;
  end if;

  if exists (
    select 1 from public.time_off t
     where t.staff_id = p_staff and t.starts_at < p_ends and t.ends_at > p_starts) then
    raise exception '% has personal time then.', s.display_name;
  end if;

  if exists (
    select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done') and not a.allow_overlap
       and a.starts_at < p_ends and a.ends_at > p_starts
       and (p_exclude is null or a.id <> p_exclude)) then
    raise exception '% already has an appointment then.', s.display_name;
  end if;

  -- ---------- house rules (booking_rules; staff can choose to ignore them) ----------
  if not (coalesce(current_setting('crzy.skip_rules', true), '') = 'on' and private.is_staff()) then
    perform private.check_house_rules(p_staff, p_starts, p_ends, p_category, p_exclude);
  end if;
end;
$$;

-- Staff only: the same, but ignoring house rules (hours, limits and double booking still apply).
create or replace function public.available_starts_any(p_pet uuid, p_service uuid, p_day date, p_staff uuid default null)
returns setof timestamptz language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform set_config('crzy.skip_rules', 'on', true);
  return query select * from public.available_starts(p_pet, p_service, p_day, p_staff);
end;
$$;

create or replace function public.book_appointment_anyway(
  p_pet uuid, p_service uuid, p_starts timestamptz,
  p_needs_level integer default 0, p_days_late integer default 0,
  p_staff uuid default null, p_notes text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform set_config('crzy.skip_rules', 'on', true);
  return public.book_appointment(p_pet, p_service, p_starts, p_needs_level, p_days_late, p_staff,
    concat_ws(' · ', nullif(btrim(coalesce(p_notes, '')), ''), 'Booked ignoring booking rules'));
end;
$$;

revoke all on function private.is_nails_only(uuid), private.check_house_rules(uuid, timestamptz, timestamptz, text, uuid) from public;
revoke all on function public.available_starts_any(uuid, uuid, date, uuid),
  public.book_appointment_anyway(uuid, uuid, timestamptz, integer, integer, uuid, text) from public, anon;
grant execute on function public.available_starts_any(uuid, uuid, date, uuid),
  public.book_appointment_anyway(uuid, uuid, timestamptz, integer, integer, uuid, text) to authenticated;
