-- Next year's schedule: the draft year builder (step 3, Ellice "go", Dec 19).
--
-- Plain English:
--   * Staff press "Build a draft" for March 2027 to February 2028. Nothing is booked and nothing is texted:
--     the draft is a plan staff look over first (publishing comes in the next step, with her OK on the texts).
--   * Who: every active household with a regular rhythm (2+ visits in 18 months, last one within 9 months),
--     plus anyone with a scheduling profile. Pets in Monthly Care Within Reach are left out (booked their own way).
--     Pets with different rhythms in one household, or cats and dogs, are planned as separate groups.
--   * Order (her rulings): VIPs first (firm ones first, then the longest VIP streak, then bigger households),
--     then set dates, then firm days/times, then anyone with a profile or sign-up answers, then everyone else.
--   * For each household: how often = profile, else their sign-up answer, else their own past rhythm (6 weeks if unknown).
--     Day and time = profile, else sign-up answers, else what they usually book. Cats go to Shauntra; dogs to the
--     groomer they see most. The dates follow the schedule from their last visit, so a shifted visit never drifts the rest.
--   * Closed days and days off follow their holiday choice: another day that week (default), same day the week after, or either.
--   * Every booking rule applies (hours, days off, the 4-day week from Mar 1 2027, cat limits, late full grooms,
--     house rules), because each draft visit is tried exactly like a real booking.
--   * No gaps is the main goal: among the times that fit, the builder picks the one that sits snug against visits
--     already planned that day, and only opens an empty day when nothing else fits.
--   * The report lists: visits that found no time (with why), VIPs wanting the same spot, and every day with a gap
--     over 30 minutes or 2+ gaps, with a move to try.
--
-- How it stays a draft: each batch tries the visits as real bookings inside a block that is then undone, and only
-- the results are kept in the draft tables. Texts are switched off inside that block as well.
-- New: tables schedule_drafts, schedule_draft_units, schedule_draft_visits (staff read only) and functions
-- staff_year_draft_start, staff_year_draft_step, staff_year_draft_report, staff_year_draft_discard.
-- Nothing existing changes. To undo: drop the 3 tables and the functions below.

create table if not exists public.schedule_drafts (
  id          uuid primary key default gen_random_uuid(),
  year_start  date not null,
  year_end    date not null,
  status      text not null default 'building' check (status in ('building', 'ready', 'published', 'discarded')),
  created_by  uuid references public.staff (id) on delete set null,
  created_at  timestamptz not null default now(),
  finished_at timestamptz
);
create table if not exists public.schedule_draft_units (
  id         uuid primary key default gen_random_uuid(),
  draft_id   uuid not null references public.schedule_drafts (id) on delete cascade,
  client_id  uuid not null references public.clients (id) on delete cascade,
  rank       integer not null,
  tier       text not null check (tier in ('vip', 'set_dates', 'firm', 'profile', 'flexible')),
  staff_id   uuid references public.staff (id) on delete set null,
  pets       jsonb not null,          -- [{pet, name, minutes, what, groom, cat}] in visit order
  weeks      integer not null,
  want_dow   integer,                 -- 0 = Sunday ... 6 = Saturday
  want_time  time,
  days       integer[],               -- weekdays that work (null = any)
  times      text[],                  -- morning / midday / afternoon / evening (null = any)
  earliest   time,
  firm       boolean not null default false,
  spacing    text,
  holiday    text,
  set_dates  date[],
  first_date date,
  vip_kept   integer not null default 0,
  status     text not null default 'waiting' check (status in ('waiting', 'done'))
);
create index if not exists schedule_draft_units_draft on public.schedule_draft_units (draft_id, status, rank);
create table if not exists public.schedule_draft_visits (
  id        uuid primary key default gen_random_uuid(),
  draft_id  uuid not null references public.schedule_drafts (id) on delete cascade,
  unit_id   uuid not null references public.schedule_draft_units (id) on delete cascade,
  client_id uuid not null references public.clients (id) on delete cascade,
  wanted    date not null,
  starts_at timestamptz,
  ends_at   timestamptz,
  staff_id  uuid references public.staff (id) on delete set null,
  items     jsonb,                    -- [{pet, start, minutes, what}]
  how       text not null check (how in ('same', 'time', 'day', 'holiday', 'already', 'none')),
  note      text
);
create index if not exists schedule_draft_visits_draft on public.schedule_draft_visits (draft_id, starts_at);
comment on table public.schedule_drafts is 'Draft year schedules (Dec 20). Nothing here is booked or texted.';

alter table public.schedule_drafts enable row level security;
alter table public.schedule_draft_units enable row level security;
alter table public.schedule_draft_visits enable row level security;
drop policy if exists "staff: read" on public.schedule_drafts;
create policy "staff: read" on public.schedule_drafts for select to authenticated using ((select private.is_staff()));
drop policy if exists "staff: read" on public.schedule_draft_units;
create policy "staff: read" on public.schedule_draft_units for select to authenticated using ((select private.is_staff()));
drop policy if exists "staff: read" on public.schedule_draft_visits;
create policy "staff: read" on public.schedule_draft_visits for select to authenticated using ((select private.is_staff()));
revoke all on public.schedule_drafts, public.schedule_draft_units, public.schedule_draft_visits from anon, authenticated;
grant select on public.schedule_drafts, public.schedule_draft_units, public.schedule_draft_visits to authenticated;

create or replace function private.time_bucket(t time) returns text
language sql immutable set search_path = '' as $$
  select case when t < time '12:00' then 'morning' when t < time '15:00' then 'midday'
              when t < time '17:00' then 'afternoon' else 'evening' end
$$;

-- The best start on one day for a group of pets (back to back, same groomer). Returns {start, cost} or null.
-- cost: minutes away from the wanted time (half weight) + idle time it leaves next to other visits that day
-- (double weight); opening an empty day costs 180.
create or replace function private.draft_try_day(p_staff uuid, p_pets jsonb, p_day date, p_want time,
                                                 p_times text[], p_earliest time, p_firm boolean)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  t timestamptz; lt time; ok boolean; i integer; n integer := jsonb_array_length(p_pets);
  offs integer[] := array[0]; cum integer := 0; total integer; best jsonb; cost numeric;
  prev_end timestamptz; next_start timestamptz; t_end timestamptz; p jsonb;
  day_start timestamptz := p_day::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (p_day + 1)::timestamp at time zone 'America/Toronto';
begin
  for i in 0 .. n - 1 loop
    cum := cum + (p_pets -> i ->> 'minutes')::int;
    offs := offs || cum;
  end loop;
  total := cum;
  for t in select generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                  (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') loop
    lt := private.local_time(t);
    continue when p_times is not null and cardinality(p_times) > 0 and not (private.time_bucket(lt) = any (p_times));
    continue when p_earliest is not null and lt < p_earliest;
    continue when p_firm and p_want is not null and abs(extract(epoch from (lt - p_want))) > 1800;
    ok := true;
    for i in 0 .. n - 1 loop
      p := p_pets -> i;
      begin
        perform private.check_slot(p_staff, t + make_interval(mins => offs[i + 1]),
                                   t + make_interval(mins => offs[i + 2]),
                                   case when (p ->> 'groom')::boolean then 'groom' else 'nails' end,
                                   coalesce((p ->> 'cat')::boolean, false));
      exception when others then ok := false;
      end;
      exit when not ok;
    end loop;
    continue when not ok;
    t_end := t + make_interval(mins => total);
    select max(a.ends_at) into prev_end from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = p_staff and a.status in ('booked', 'done', 'requested') and a.ends_at <= t and a.ends_at > day_start;
    select min(a.starts_at) into next_start from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = p_staff and a.status in ('booked', 'done', 'requested') and a.starts_at >= t_end and a.starts_at < day_end;
    cost := case when p_want is null then 0 else abs(extract(epoch from (lt - p_want))) / 120 end
          + case when prev_end is null and next_start is null then 180
                 else 2 * (coalesce(extract(epoch from (t - prev_end)) / 60, 0)
                           + coalesce(extract(epoch from (next_start - t_end)) / 60, 0)) end;
    -- A visit with something on only one side leaves the other side open: that's fine (start or end of the day).
    if best is null or cost < (best ->> 'cost')::numeric then
      best := jsonb_build_object('start', t, 'cost', round(cost, 1), 'offs', to_jsonb(offs));
    end if;
  end loop;
  return best;
end;
$$;

-- Place one visit of a unit near its wanted date. Returns {start, offs, how, note, day}.
create or replace function private.draft_place(u public.schedule_draft_units, p_wanted date, p_year_end date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  closed boolean; offs integer[]; off integer; d date; r jsonb; best jsonb; best_score numeric; score numeric;
  how text; week_mon date := p_wanted - ((extract(isodow from p_wanted)::int) - 1);
  today date := private.local_date(now());
begin
  closed := exists (select 1 from public.closed_days c where c.day = p_wanted)
         or exists (select 1 from public.time_off t where t.staff_id = u.staff_id
                     and t.starts_at <= (p_wanted + time '12:00') at time zone 'America/Toronto'
                     and t.ends_at >= (p_wanted + time '13:00') at time zone 'America/Toronto'
                     and t.ends_at - t.starts_at >= interval '8 hours');
  if closed then
    -- Closed that day: their holiday choice (default another day the same week).
    offs := '{}';
    if coalesce(u.holiday, 'same_week') in ('same_week', 'either') then
      select array_agg(x order by abs(x), x) into offs
        from generate_series(0, 5) g, lateral (select (week_mon + g) - p_wanted as x) y where x <> 0;
    end if;
    if coalesce(u.holiday, 'same_week') in ('next_week', 'either') then
      offs := case when u.holiday = 'next_week' then array[7] else coalesce(offs, '{}') || 7 end;
    end if;
    -- No answer given: another day that week first, and the same day the week after if the whole week is closed.
    if u.holiday is null then offs := coalesce(offs, '{}') || 7; end if;
    how := 'holiday';
  elsif u.firm or u.spacing = 'exact' then
    offs := array[0];
    if not u.firm then offs := offs || array[1, -1]; end if;   -- exact spacing but flexible on time: a day either side
  elsif u.spacing = 'week_either' then
    offs := array[0, 1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6, -6, 7, -7];
  else
    offs := array[0, 1, -1, 2, -2, 3, -3];
  end if;
  foreach off in array offs loop
    d := p_wanted + off;
    continue when d <= today or d > p_year_end or extract(dow from d) = 0;
    -- Their days, except when we're closed: then their holiday answer decides (e.g. a Tuesday-only client
    -- who said "another day that week" can come on the Wednesday).
    continue when how is distinct from 'holiday' and u.days is not null and cardinality(u.days) > 0
                  and not (extract(dow from d)::int = any (u.days));
    continue when exists (select 1 from public.closed_days c where c.day = d);
    -- Already a good fit at the wanted day with no gap: stop looking.
    exit when best is not null and best_score <= 20;
    r := private.draft_try_day(u.staff_id, u.pets, d, u.want_time, u.times, u.earliest, u.firm);
    continue when r is null;
    score := (r ->> 'cost')::numeric + 40 * abs(off) + case when how = 'holiday' and off = 7 then 20 else 0 end;
    if best is null or score < best_score then
      best := r || jsonb_build_object('day', d, 'off', off); best_score := score;
    end if;
  end loop;
  if best is null then
    return jsonb_build_object('how', 'none', 'note',
      case when closed then 'Closed that day and nothing fits their holiday choice'
           when u.firm then 'Nothing open at their firm day and time'
           else 'Nothing fits the booking rules near this date' end);
  end if;
  return best || jsonb_build_object(
    'how', case when how = 'holiday' then 'holiday' when (best ->> 'off')::int <> 0 then 'day'
                when u.want_time is not null and private.local_time((best ->> 'start')::timestamptz) <> u.want_time then 'time'
                else 'same' end,
    'note', case when how = 'holiday' then 'Closed that day: moved to ' || to_char((best ->> 'day')::date, 'FMDay Mon FMDD')
                 when (best ->> 'off')::int <> 0 then 'Moved ' || abs((best ->> 'off')::int) || ' day(s) '
                      || case when (best ->> 'off')::int > 0 then 'later' else 'earlier' end || ' to fit'
                 else null end);
end;
$$;

-- Start a draft: work out who to plan, how, and in what order.
create or replace function public.staff_year_draft_start(p_year_start date default date '2027-03-01')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  dr uuid; y_end date := (make_date(extract(year from p_year_start)::int + 1, 3, 1) - 1);
  since date := private.local_date(now()) - 548;
  shauntra uuid := (select id from public.staff where display_name = 'Shauntra' and active limit 1);
  ellice uuid := (select id from public.staff where display_name = 'Ellice' and active limit 1);
  counts jsonb;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_year_start is null or extract(day from p_year_start) <> 1 or extract(month from p_year_start) <> 3 then
    raise exception 'The year starts March 1.';
  end if;
  update public.schedule_drafts set status = 'discarded' where status in ('building', 'ready') and year_start = p_year_start;
  insert into public.schedule_drafts (year_start, year_end, created_by) values (p_year_start, y_end, auth.uid()) returning id into dr;

  -- Each pet's past visits: one line per pet per visit (the full service line, else the nail line).
  create temp table _dv on commit drop as
  select a.client_id, i.pet_id, private.local_date(a.starts_at) d, private.local_time(a.starts_at) t,
         extract(dow from private.local_date(a.starts_at))::int dow, a.id appt,
         greatest(15, ceil(extract(epoch from (a.ends_at - a.starts_at)) / 60
                  / (select count(distinct i2.pet_id) from public.appointment_items i2 where i2.appointment_id = a.id) / 15.0)::int * 15) mins,
         coalesce(sv.name, i.description) what, private.is_groom_line(i.service_id, i.description) groom,
         (select ast.staff_id from public.appointment_staff ast where ast.appointment_id = a.id limit 1) staff_id
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
    left join public.services sv on sv.id = i.service_id
   where a.status = 'done' and private.local_date(a.starts_at) >= since and i.pet_id is not null
     and (private.is_groom_line(i.service_id, i.description) or coalesce(sv.category, '') in ('nails', 'program')
          or coalesce(i.description, '') ~* '(nail|program|frequent flyer)');
  -- One line per pet per day (full service first).
  create temp table _pv on commit drop as
  select distinct on (pet_id, d) * from _dv order by pet_id, d, groom desc, mins desc;

  create temp table _pets on commit drop as
  select p.id pet_id, p.client_id, p.name, p.species = 'cat' cat, count(*) visits, max(v.d) last,
         round((percentile_cont(0.5) within group (order by v.gap) filter (where v.gap between 7 and 119)) / 7.0)::int weeks,
         (percentile_cont(0.5) within group (order by v.mins))::int / 15 * 15 mins,
         mode() within group (order by v.what) what, bool_or(v.groom) groom,
         mode() within group (order by v.staff_id) staff_id
    from public.pets p
    join (select pv.*, pv.d - lag(pv.d) over (partition by pv.pet_id order by pv.d) gap from _pv pv) v on v.pet_id = p.id
    join public.clients c on c.id = p.client_id
   where p.status = 'active' and p.merged_into is null
     and c.merged_into is null and c.inactive_at is null and c.blocked_at is null
     and not exists (select 1 from public.care_members m where m.pet_id = p.id and m.status = 'ongoing')
   group by p.id, p.client_id, p.name, p.species;
  delete from _pets x where not ((x.visits >= 2 and x.last >= private.local_date(now()) - 270)
                                 or exists (select 1 from public.schedule_profiles sp where sp.client_id = x.client_id));

  insert into public.schedule_draft_units (draft_id, client_id, rank, tier, staff_id, pets, weeks, want_dow, want_time,
                                           days, times, earliest, firm, spacing, holiday, set_dates, first_date, vip_kept)
  with hh as (
    select x.*, sp.client_id is not null has_profile, cp.client_id is not null has_prefs,
           coalesce(sp.how_often, case when cp.how_often ~ '^[0-9]+$' then cp.how_often::int end) hh_weeks,
           case when x.cat and shauntra is not null then shauntra else coalesce(x.staff_id, ellice) end groomer,
           sp.days sp_days, sp.times sp_times, sp.usual_time, sp.firm sp_firm, sp.spacing sp_spacing, sp.holiday sp_holiday,
           sp.set_dates, sp.earliest_time sp_earliest,
           cp.days cp_days, cp.firm cp_firm, cp.spacing cp_spacing, cp.holiday cp_holiday, cp.earliest_time cp_earliest
      from _pets x
      left join public.schedule_profiles sp on sp.client_id = x.client_id
      left join public.client_preferences cp on cp.client_id = x.client_id
  ), grp as (
    select client_id, groomer, least(12, greatest(1, coalesce(hh_weeks, weeks, 6))) wk,
           jsonb_agg(jsonb_build_object('pet', pet_id, 'name', name, 'minutes', greatest(15, coalesce(mins, 60)),
                     'what', what, 'groom', groom, 'cat', cat) order by groom desc, name) pets,
           max(last) last, bool_or(has_profile) has_profile, bool_or(has_prefs) has_prefs,
           max(sp_days::text)::text[] sp_days, max(sp_times::text)::text[] sp_times, max(usual_time) usual_time,
           bool_or(coalesce(sp_firm, cp_firm, false)) firm, max(coalesce(sp_spacing, cp_spacing)) spacing,
           max(coalesce(sp_holiday, cp_holiday)) holiday, max(set_dates::text)::date[] set_dates,
           max(coalesce(sp_earliest, cp_earliest)) earliest, max(cp_days::text)::jsonb cp_days,
           array_agg(pet_id) pet_ids
      from hh group by client_id, groomer, least(12, greatest(1, coalesce(hh_weeks, weeks, 6)))
  ), usual as (
    -- What they usually book: the most common weekday and, on it, the most common start (quarter hour).
    select g.client_id, g.groomer, g.wk,
           (select v.dow from _pv v where v.pet_id = any (g.pet_ids) group by v.dow order by count(*) desc, v.dow limit 1) dow,
           (select make_time(extract(hour from v.t)::int, (floor(extract(minute from v.t) / 15) * 15)::int, 0)
              from _pv v where v.pet_id = any (g.pet_ids) group by 1 order by count(*) desc, 1 limit 1) t,
           (select max(private.local_date(a.starts_at)) from public.appointments a join public.appointment_items i on i.appointment_id = a.id
             where i.pet_id = any (g.pet_ids) and a.status = 'booked' and a.starts_at > now()) next_booked
      from grp g
  ), full_u as (
    select g.*, u.dow, u.t, u.next_booked,
           (private.client_rewards(g.client_id) ->> 'member')::boolean vip,
           coalesce((private.client_rewards(g.client_id) ->> 'kept')::int, 0) kept,
           (select array_agg(case x when 'sun' then 0 when 'mon' then 1 when 'tue' then 2 when 'wed' then 3
                                    when 'thu' then 4 when 'fri' then 5 else 6 end)
              from unnest(coalesce(nullif(g.sp_days, '{}'),
                                   (select array_agg(e ->> 'day') from jsonb_array_elements(coalesce(g.cp_days, '[]')) e))) x) okdays,
           coalesce(nullif(g.sp_times, '{}'),
                    (select array_agg(distinct w) from jsonb_array_elements(coalesce(g.cp_days, '[]')) e,
                            jsonb_array_elements_text(coalesce(e -> 'when', '[]')) w)) oktimes
      from grp g join usual u using (client_id, groomer, wk)
  )
  select dr, f.client_id,
         row_number() over (order by
           case when f.vip then 1 when cardinality(coalesce(f.set_dates, '{}')) > 0 then 2 when f.firm then 3
                when f.has_profile or f.has_prefs then 4 else 5 end,
           f.firm desc, f.kept desc, jsonb_array_length(f.pets) desc, f.wk, f.client_id),
         case when f.vip then 'vip' when cardinality(coalesce(f.set_dates, '{}')) > 0 then 'set_dates' when f.firm then 'firm'
              when f.has_profile or f.has_prefs then 'profile' else 'flexible' end,
         f.groomer, f.pets, f.wk,
         coalesce(case when cardinality(f.okdays) = 1 then f.okdays[1] end, f.dow),
         coalesce(f.usual_time, f.t),
         f.okdays, f.oktimes, f.earliest, f.firm, f.spacing, f.holiday, nullif(f.set_dates, '{}'),
         -- First wanted date: keep their rhythm from the next booked (else last) visit, into the new year,
         -- then onto their usual weekday (nearest).
         (select d + ((coalesce(coalesce(case when cardinality(f.okdays) = 1 then f.okdays[1] end, f.dow), extract(dow from d)::int)
                       - extract(dow from d)::int + 10) % 7) - 3
            from (select coalesce(f.next_booked, f.last)
                         + 7 * f.wk * greatest(1, ceil((p_year_start - coalesce(f.next_booked, f.last))::numeric / (7 * f.wk))::int) d) z),
         f.kept
    from full_u f;

  select jsonb_object_agg(tier, n) into counts from (select tier, count(*) n from public.schedule_draft_units where draft_id = dr group by tier) x;
  return jsonb_build_object('draft', dr, 'units', (select count(*) from public.schedule_draft_units where draft_id = dr),
                            'byTier', coalesce(counts, '{}'::jsonb), 'yearEnd', y_end);
end;
$$;

-- Plan the next households in order, for about 4 seconds (requests time out at 8). Call again until left = 0.
create or replace function public.staff_year_draft_step(p_draft uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  dr public.schedule_drafts; u public.schedule_draft_units; v record; started timestamptz := clock_timestamp();
  res jsonb := '[]'::jsonb; done uuid[] := '{}'; w date; r jsonb; ap uuid; k integer; i integer; p jsonb;
  st timestamptz; en timestamptz; items jsonb; clash text; left_n integer; already boolean;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into dr from public.schedule_drafts where id = p_draft;
  if dr.id is null or dr.status <> 'building' then raise exception 'That draft is not being built.'; end if;
  perform set_config('crzy.skip_rules', '', true);
  begin
    perform set_config('app.no_texts', 'on', true);
    -- Everything already planned in this draft takes its time, exactly like a booking.
    for v in select * from public.schedule_draft_visits where draft_id = p_draft and starts_at is not null loop
      insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
      values (v.client_id, v.starts_at, v.ends_at, 'booked', true) returning id into ap;
      insert into public.appointment_staff (appointment_id, staff_id) values (ap, v.staff_id);
      insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
      select ap, (x ->> 'pet')::uuid, x ->> 'what', 0 from jsonb_array_elements(v.items) x;
    end loop;
    for u in select * from public.schedule_draft_units where draft_id = p_draft and status = 'waiting' order by rank loop
      exit when clock_timestamp() - started > interval '4 seconds';
      k := 0;
      loop
        if u.set_dates is not null then
          exit when k >= cardinality(u.set_dates);
          w := u.set_dates[k + 1];
          if w < dr.year_start or w > dr.year_end then k := k + 1; continue; end if;
        else
          w := u.first_date + 7 * u.weeks * k;
          exit when w > dr.year_end or k > 60;
          if w < dr.year_start then k := k + 1; continue; end if;
        end if;
        k := k + 1;
        -- Already booked for this pet near this date (e.g. booked before the draft): leave it.
        already := exists (select 1 from public.appointments a join public.appointment_items it on it.appointment_id = a.id
                           where it.pet_id in (select (x ->> 'pet')::uuid from jsonb_array_elements(u.pets) x)
                             and a.status = 'booked' and a.starts_at > now()
                             and abs(private.local_date(a.starts_at) - w) <= least(10, greatest(1, u.weeks * 7 / 2 - 1)));
        -- (a visit this draft just planned is a full rhythm away, so this finds real bookings)
        if already then
          res := res || jsonb_build_object('unit', u.id, 'client', u.client_id, 'wanted', w, 'how', 'already',
                                           'note', 'Already booked near this date');
          continue;
        end if;
        r := private.draft_place(u, w, dr.year_end);
        if r ->> 'how' = 'none' then
          clash := null;
          if u.tier = 'vip' and u.want_time is not null then
            select string_agg(distinct trim(c.first_name || ' ' || coalesce(c.last_name, '')), ', ') into clash
              from public.schedule_draft_visits dv join public.schedule_draft_units du on du.id = dv.unit_id and du.tier = 'vip'
              join public.clients c on c.id = dv.client_id
             where dv.draft_id = p_draft and dv.staff_id = u.staff_id
               and dv.starts_at < (w + u.want_time) at time zone 'America/Toronto' + interval '1 hour'
               and dv.ends_at > (w + u.want_time) at time zone 'America/Toronto';
            if clash is null then
              select string_agg(distinct (e ->> 'name'), ', ') into clash from jsonb_array_elements(res) e
               where e ->> 'vip' = 'true' and e ->> 'staff' = u.staff_id::text
                 and (e ->> 'start')::timestamptz < (w + u.want_time) at time zone 'America/Toronto' + interval '1 hour'
                 and (e ->> 'end')::timestamptz > (w + u.want_time) at time zone 'America/Toronto';
            end if;
          end if;
          res := res || jsonb_build_object('unit', u.id, 'client', u.client_id, 'wanted', w, 'how', 'none',
            'note', coalesce('VIP clash: their spot is taken by ' || clash || '. You decide who keeps it.', r ->> 'note'));
          continue;
        end if;
        st := (r ->> 'start')::timestamptz;
        items := '[]'::jsonb;
        for i in 0 .. jsonb_array_length(u.pets) - 1 loop
          p := u.pets -> i;
          items := items || jsonb_build_object('pet', p ->> 'pet', 'what', p ->> 'what', 'minutes', (p ->> 'minutes')::int,
                                               'start', st + make_interval(mins => (r -> 'offs' ->> i)::int));
        end loop;
        en := st + make_interval(mins => (r -> 'offs' ->> jsonb_array_length(u.pets))::int);
        insert into public.appointments (client_id, starts_at, ends_at, status, allow_overlap)
        values (u.client_id, st, en, 'booked', true) returning id into ap;
        insert into public.appointment_staff (appointment_id, staff_id) values (ap, u.staff_id);
        insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
        select ap, (x ->> 'pet')::uuid, x ->> 'what', 0 from jsonb_array_elements(items) x;
        res := res || jsonb_build_object('unit', u.id, 'client', u.client_id, 'wanted', w, 'start', st, 'end', en,
          'staff', u.staff_id, 'items', items, 'how', r ->> 'how', 'note', r ->> 'note', 'vip', u.tier = 'vip',
          'name', (select trim(first_name || ' ' || coalesce(last_name, '')) from public.clients where id = u.client_id));
      end loop;
      done := done || u.id;
    end loop;
    raise exception 'draft_undo';
  exception when others then
    if sqlerrm <> 'draft_undo' then raise; end if;
  end;
  insert into public.schedule_draft_visits (draft_id, unit_id, client_id, wanted, starts_at, ends_at, staff_id, items, how, note)
  select p_draft, (e ->> 'unit')::uuid, (e ->> 'client')::uuid, (e ->> 'wanted')::date, (e ->> 'start')::timestamptz,
         (e ->> 'end')::timestamptz, (e ->> 'staff')::uuid, e -> 'items', e ->> 'how', e ->> 'note'
    from jsonb_array_elements(res) e;
  update public.schedule_draft_units set status = 'done' where id = any (done);
  select count(*) into left_n from public.schedule_draft_units where draft_id = p_draft and status = 'waiting';
  if left_n = 0 then update public.schedule_drafts set status = 'ready', finished_at = now() where id = p_draft; end if;
  return jsonb_build_object('planned', cardinality(done), 'left', left_n,
                            'total', (select count(*) from public.schedule_draft_units where draft_id = p_draft));
end;
$$;

-- The report: totals, problems, and the days with gaps (her top goal), with a move to try.
create or replace function public.staff_year_draft_report(p_draft uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare dr public.schedule_drafts; out jsonb;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into dr from public.schedule_drafts where id = p_draft;
  if dr.id is null then raise exception 'Draft not found.'; end if;
  with blocks as (   -- what each groomer has each day: real bookings plus the draft
    select s.staff_id, private.local_date(a.starts_at) d, a.starts_at st, a.ends_at en, null::uuid visit, null::uuid unit, false draft
      from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where a.status in ('booked', 'requested') and private.local_date(a.starts_at) between dr.year_start and dr.year_end
    union all
    select v.staff_id, private.local_date(v.starts_at), v.starts_at, v.ends_at, v.id, v.unit_id, true
      from public.schedule_draft_visits v where v.draft_id = p_draft and v.starts_at is not null
  ), seq as (
    select b.*, lag(b.en) over (partition by b.staff_id, b.d order by b.st) prev_en from blocks b
  ), gaps as (
    select q.staff_id, q.d, q.prev_en gap_from, q.st gap_to, extract(epoch from (q.st - q.prev_en)) / 60 mins, q.visit, q.unit, q.draft
      from seq q where q.prev_en is not null and q.st > q.prev_en
  ), days as (
    select b.staff_id, b.d, min(b.st) first_st, max(b.en) last_en, sum(extract(epoch from (b.en - b.st)) / 60) booked
      from blocks b group by b.staff_id, b.d
  ), dayg as (
    select dd.staff_id, dd.d, dd.booked,
           coalesce((select sum(g.mins) from gaps g where g.staff_id = dd.staff_id and g.d = dd.d), 0) idle,
           (select count(*) from gaps g where g.staff_id = dd.staff_id and g.d = dd.d and g.mins >= 15) n_gaps,
           (select max(g.mins) from gaps g where g.staff_id = dd.staff_id and g.d = dd.d) big
      from days dd
  )
  select jsonb_build_object(
    'draft', dr.id, 'status', dr.status, 'yearStart', dr.year_start, 'yearEnd', dr.year_end,
    'households', (select count(distinct client_id) from public.schedule_draft_units where draft_id = p_draft),
    'byTier', (select jsonb_object_agg(tier, n) from (select tier, count(distinct client_id) n from public.schedule_draft_units where draft_id = p_draft group by tier) x),
    'visits', (select count(*) from public.schedule_draft_visits where draft_id = p_draft and starts_at is not null),
    'moved', (select count(*) from public.schedule_draft_visits where draft_id = p_draft and how in ('day', 'holiday')),
    'already', (select count(*) from public.schedule_draft_visits where draft_id = p_draft and how = 'already'),
    'perGroomer', (select jsonb_agg(jsonb_build_object('staff', st.display_name, 'days', x.days, 'hours', round(x.booked / 60, 1),
                                                       'idleHours', round(x.idle / 60, 1), 'gapDays', x.gap_days) order by st.display_name)
                     from (select staff_id, count(*) days, sum(booked) booked, sum(idle) idle,
                                  count(*) filter (where big > 30 or n_gaps >= 2) gap_days from dayg group by staff_id) x
                     join public.staff st on st.id = x.staff_id),
    'problems', (select coalesce(jsonb_agg(jsonb_build_object('client', trim(c.first_name || ' ' || coalesce(c.last_name, '')),
                   'tier', u.tier, 'wanted', v.wanted, 'note', v.note) order by u.rank, v.wanted), '[]'::jsonb)
                   from public.schedule_draft_visits v join public.schedule_draft_units u on u.id = v.unit_id
                   join public.clients c on c.id = v.client_id
                  where v.draft_id = p_draft and v.how = 'none'),
    'gapDays', (select coalesce(jsonb_agg(z order by z ->> 'day', z ->> 'staff'), '[]'::jsonb) from (
                  select jsonb_build_object('staff', st.display_name, 'day', g.d, 'idle', round(g.idle), 'hours', round(g.booked / 60, 1),
                    'gaps', (select jsonb_agg(jsonb_build_object(
                                'from', to_char(x.gap_from at time zone 'America/Toronto', 'FMHH12:MI AM'),
                                'to', to_char(x.gap_to at time zone 'America/Toronto', 'FMHH12:MI AM'), 'minutes', round(x.mins),
                                -- A move to try: the planned visit right after the gap, if it isn't a firm one.
                                'try', case when x.draft and not coalesce(du.firm, false) then
                                  'Try moving ' || trim(c.first_name || ' ' || coalesce(c.last_name, '')) || '''s '
                                  || to_char(x.gap_to at time zone 'America/Toronto', 'FMHH12:MI AM') || ' visit to '
                                  || to_char(x.gap_from at time zone 'America/Toronto', 'FMHH12:MI AM') end) order by x.gap_from)
                               from gaps x left join public.schedule_draft_units du on du.id = x.unit
                               left join public.schedule_draft_visits dv on dv.id = x.visit
                               left join public.clients c on c.id = dv.client_id
                              where x.staff_id = g.staff_id and x.d = g.d and x.mins >= 15)) z
                    from dayg g join public.staff st on st.id = g.staff_id
                   where g.big > 30 or g.n_gaps >= 2) q(z))
  ) into out;
  return out;
end;
$$;

create or replace function public.staff_year_draft_discard(p_draft uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.schedule_drafts set status = 'discarded' where id = p_draft and status in ('building', 'ready');
end;
$$;

revoke all on function private.time_bucket(time), private.draft_try_day(uuid, jsonb, date, time, text[], time, boolean),
                       private.draft_place(public.schedule_draft_units, date, date) from public;
revoke all on function public.staff_year_draft_start(date), public.staff_year_draft_step(uuid),
                       public.staff_year_draft_report(uuid), public.staff_year_draft_discard(uuid) from public, anon;
grant execute on function public.staff_year_draft_start(date), public.staff_year_draft_step(uuid),
                          public.staff_year_draft_report(uuid), public.staff_year_draft_discard(uuid) to authenticated;
