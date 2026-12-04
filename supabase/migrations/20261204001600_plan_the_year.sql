-- =====================================================================
-- Plan the year: pre-booked schedules (Ellice, Dec 3)
--
-- Plain English:
--   * Staff tap "Plan the year" on an appointment. The system proposes every
--     visit for the next year: same groomer, same weekday and time, every
--     6 weeks (4 for monthlys and nails), all checked against the booking
--     rules. If a date is taken it offers the closest open time (same day
--     first, then a day or two either side).
--   * Staff can adjust any date, then either book them all now, or send the
--     list to the client to approve.
--   * When the client approves, every visit is checked again and booked. If
--     one has been taken in the meantime, the closest open time is used and
--     the client is told. "I need changes" sends their note to staff.
-- =====================================================================

create table if not exists public.schedule_plans (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null references public.clients (id) on delete cascade,
  pet_id         uuid not null references public.pets (id) on delete cascade,
  service_id     uuid not null references public.services (id),
  staff_id       uuid references public.staff (id) on delete set null,
  interval_weeks integer not null check (interval_weeks between 1 and 26),
  status         text not null default 'sent' check (status in ('sent', 'approved', 'changes', 'booked', 'cancelled')),
  client_note    text,
  created_by     uuid references public.staff (id) on delete set null,
  created_at     timestamptz not null default now(),
  answered_at    timestamptz
);
create table if not exists public.schedule_plan_items (
  id             uuid primary key default gen_random_uuid(),
  plan_id        uuid not null references public.schedule_plans (id) on delete cascade,
  starts_at      timestamptz not null,
  appointment_id uuid references public.appointments (id) on delete set null
);
create index if not exists schedule_plan_items_plan_idx on public.schedule_plan_items (plan_id);
alter table public.schedule_plans enable row level security;
alter table public.schedule_plan_items enable row level security;
drop policy if exists "staff: full access" on public.schedule_plans;
create policy "staff: full access" on public.schedule_plans for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
drop policy if exists "staff: full access" on public.schedule_plan_items;
create policy "staff: full access" on public.schedule_plan_items for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.schedule_plans, public.schedule_plan_items to authenticated;

-- The open time closest to the one wanted: that exact time, then the same day,
-- then 1, 2, 3 days later or earlier (never today or the past). Null if none.
create or replace function private.closest_slot(p_pet uuid, p_service uuid, p_staff uuid, p_want timestamptz)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  want_day date := private.local_date(p_want);
  today date := (now() at time zone 'America/Toronto')::date;
  off integer; d date; best timestamptz;
begin
  foreach off in array array[0, 1, -1, 2, -2, 3, -3] loop
    d := want_day + off;
    continue when d <= today;
    select t into best from private.starts_for(p_pet, p_service, d, p_staff) t
     order by abs(extract(epoch from (private.local_time(t) - private.local_time(p_want)))) limit 1;
    if best is not null then return best; end if;
  end loop;
  return null;
end;
$$;

-- Staff: propose the visits.
create or replace function public.plan_year_preview(p_pet uuid, p_service uuid, p_staff uuid, p_first timestamptz,
                                                    p_weeks integer default 6, p_count integer default 9)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare k integer; want timestamptz; got timestamptz; out jsonb := '[]'::jsonb;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform set_config('crzy.skip_rules', '', true);
  for k in 0 .. least(greatest(coalesce(p_count, 9), 1), 26) - 1 loop
    want := p_first + make_interval(days => 7 * p_weeks * k);
    got := private.closest_slot(p_pet, p_service, p_staff, want);
    out := out || jsonb_build_object('wanted', want, 'proposed', got,
      'note', case when got is null then 'Nothing open near this date: pick one by hand'
                   when got = want then '' else 'Moved to the closest open time' end);
  end loop;
  return out;
end;
$$;

-- Books one visit of a plan (after checking the rules). Returns the start used, or null.
create or replace function private.book_plan_visit(p_plan public.schedule_plans, p_item uuid, p_want timestamptz)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; got timestamptz; appt uuid; who uuid[]; x uuid;
begin
  select * into pet from public.pets where id = p_plan.pet_id;
  select * into svc from public.services where id = p_plan.service_id;
  perform set_config('crzy.skip_rules', '', true);
  if exists (select 1 from private.starts_for(pet.id, svc.id, private.local_date(p_want), p_plan.staff_id) t where t = p_want) then
    got := p_want;
  else
    got := private.closest_slot(pet.id, svc.id, p_plan.staff_id, p_want);
  end if;
  if got is null then return null; end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    who := array[coalesce(p_plan.staff_id, (select staff_id from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1))];
  end if;
  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (p_plan.client_id, got, got + make_interval(mins => svc.planned_minutes), 'booked', 'staff', 'Pre-booked schedule')
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
  values (appt, pet.id, svc.id, svc.name, public.quote_price(svc.id, 0, 0), svc.planned_minutes);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;
  update public.schedule_plan_items set appointment_id = appt, starts_at = got where id = p_item;
  return got;
end;
$$;

-- Staff: save the plan, and either book it now or send it to the client.
create or replace function public.plan_year_save(p_pet uuid, p_service uuid, p_staff uuid, p_weeks integer,
                                                 p_times timestamptz[], p_book_now boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare plan public.schedule_plans; t timestamptz; item uuid; got timestamptz; booked jsonb := '[]'::jsonb;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if coalesce(cardinality(p_times), 0) = 0 then raise exception 'Add at least one visit.'; end if;
  insert into public.schedule_plans (client_id, pet_id, service_id, staff_id, interval_weeks, status, created_by)
  select p.client_id, p.id, p_service, p_staff, p_weeks, case when p_book_now then 'booked' else 'sent' end, (select auth.uid())
    from public.pets p where p.id = p_pet
  returning * into plan;
  if plan.id is null then raise exception 'That pet was not found.'; end if;
  foreach t in array p_times loop
    insert into public.schedule_plan_items (plan_id, starts_at) values (plan.id, t) returning id into item;
    if p_book_now then
      got := private.book_plan_visit(plan, item, t);
      booked := booked || jsonb_build_object('wanted', t, 'booked', got);
    end if;
  end loop;
  return jsonb_build_object('plan', plan.id, 'status', plan.status, 'visits', booked);
end;
$$;

-- Client: plans waiting for their OK.
create or replace function public.site_plans(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'plans', coalesce((select jsonb_agg(jsonb_build_object(
      'id', pl.id, 'pet', p.name, 'species', p.species, 'service', s.name, 'weeks', pl.interval_weeks,
      'groomer', coalesce(st.display_name, ''),
      'estimate', public.quote_price(s.id, 0, 0),
      'visits', (select jsonb_agg(to_char(i.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD, YYYY "at" FMHH12:MI AM') order by i.starts_at)
                   from public.schedule_plan_items i where i.plan_id = pl.id)) order by pl.created_at)
    from public.schedule_plans pl join public.pets p on p.id = pl.pet_id join public.services s on s.id = pl.service_id
    left join public.staff st on st.id = pl.staff_id
   where pl.client_id = c.id and pl.status = 'sent'), '[]'::jsonb));
end;
$$;

-- Client: approve (every visit re-checked and booked) or ask for changes.
create or replace function public.site_plan_answer(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  plan public.schedule_plans; it record; got timestamptz; moved integer := 0; missed integer := 0; n integer := 0;
  petname text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into plan from public.schedule_plans where id = (p ->> 'plan')::uuid and client_id = c.id and status = 'sent';
  exception when others then return jsonb_build_object('ok', false, 'error', 'plan');
  end;
  if plan.id is null then return jsonb_build_object('ok', false, 'error', 'plan'); end if;
  select name into petname from public.pets where id = plan.pet_id;
  if (p ->> 'approve') = 'true' then
    for it in select * from public.schedule_plan_items where plan_id = plan.id order by starts_at loop
      got := private.book_plan_visit(plan, it.id, it.starts_at);
      if got is null then missed := missed + 1;
      else n := n + 1; if got <> it.starts_at then moved := moved + 1; end if; end if;
    end loop;
    update public.schedule_plans set status = 'approved', answered_at = now() where id = plan.id;
    insert into public.requests (kind, client_id, status, details)
    values ('appointment', c.id, case when missed > 0 then 'pending' else 'approved' end, jsonb_build_object(
      'pet', petname, 'online', true,
      'summary', 'Approved the pre-booked schedule: ' || n || ' visits booked'
                 || case when moved > 0 then ', ' || moved || ' moved to the closest open time' else '' end
                 || case when missed > 0 then ', ' || missed || ' could not be booked: please find times' else '' end,
      'booked', 'Pre-booked schedule approved online'));
    return jsonb_build_object('ok', true, 'booked', n, 'moved', moved, 'missed', missed);
  end if;
  update public.schedule_plans set status = 'changes', answered_at = now(), client_note = left(private.site_clean(p ->> 'note'), 1000)
   where id = plan.id;
  insert into public.requests (kind, client_id, status, details)
  values ('appointment', c.id, 'pending', jsonb_build_object('pet', petname,
    'summary', 'Asked for changes to the pre-booked schedule',
    'notes', coalesce(left(private.site_clean(p ->> 'note'), 1000), '(no note)')));
  return jsonb_build_object('ok', true, 'changes', true);
end;
$$;

revoke all on function private.closest_slot(uuid, uuid, uuid, timestamptz), private.book_plan_visit(public.schedule_plans, uuid, timestamptz) from public;
revoke all on function public.plan_year_preview(uuid, uuid, uuid, timestamptz, integer, integer),
  public.plan_year_save(uuid, uuid, uuid, integer, timestamptz[], boolean) from public, anon;
grant execute on function public.plan_year_preview(uuid, uuid, uuid, timestamptz, integer, integer),
  public.plan_year_save(uuid, uuid, uuid, integer, timestamptz[], boolean) to authenticated;
revoke all on function public.site_plans(text), public.site_plan_answer(jsonb) from public;
grant execute on function public.site_plans(text), public.site_plan_answer(jsonb) to anon, authenticated;
