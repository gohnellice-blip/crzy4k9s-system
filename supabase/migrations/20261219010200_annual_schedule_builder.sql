-- Annual schedule builder, round 2 (Ellice, Dec 18: "build the annual schedule builder too and test in depth").
--
-- Plain English:
--   * Several pets at once: two dogs in one household are planned together, back to back with the same
--     groomer (the second starts when the first is planned to finish, rounded up to the next 15 minutes).
--     Before, each dog was planned on its own and both lists asked for the same times.
--   * The whole business year: visits are proposed up to a chosen end of February (her year runs March 1
--     to the end of February), not a fixed 52 weeks.
--   * Condensed days: when the wanted day has nothing else booked yet for that groomer and a day within
--     3 days already has bookings and room at about the same time (within an hour), the visit is proposed there instead (switchable; only to a
--     weekday the client ticked in "Which days work for you?", if they filled it in). Every visit
--     says whether it is on a day already being worked or would open a new day, so staff see it in advance.
--   * Days off: a wanted date on a day off says so ("Day off: moved to the closest open time").
--   * Warns when a pet already has an annual schedule running or waiting for the client, so a second
--     one isn't booked on top of it by mistake.
--   * The weeks are added on the Toronto clock (same as PR #232), so 11:00 AM stays 11:00 AM across the
--     March and November clock changes.
--
-- New: private.plan_slot, private.plan_year_end, public.plan_year_preview_many. Nothing existing changes;
-- plan_year_preview and plan_year_save keep working as before. No table changes. Safe to run twice.
-- To undo: drop function public.plan_year_preview_many(jsonb, uuid, timestamptz, integer, date, boolean),
--          private.plan_slot(jsonb, uuid, timestamptz, boolean), private.plan_year_end(date);

-- The end of the business year to plan to: the end of February that is at least 4 months after the first visit.
create or replace function private.plan_year_end(p_first date)
returns date language sql immutable set search_path = '' as $$
  select (make_date(extract(year from (p_first + interval '4 months'))::int
                    + case when extract(month from (p_first + interval '4 months')) >= 3 then 1 else 0 end, 3, 1) - 1)
$$;

-- Find the start for one visit of a household plan. p_items = [{pet, service}] in order; the pets go back
-- to back. Returns {start, starts: [..one per pet..], day: working|new, offday: bool, how: same|time|working|near|none}.
create or replace function private.plan_slot(p_items jsonb, p_staff uuid, p_want timestamptz, p_prefer_working boolean default true)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  want_day date := private.local_date(p_want);
  today date := (now() at time zone 'America/Toronto')::date;
  n integer := jsonb_array_length(p_items);
  offs integer[] := array[0];          -- minutes after the first pet's start, per pet
  cum integer := 0; i integer; mins integer;
  pass integer; off integer; d date; t timestamptz; ok boolean; starts jsonb;
  offday boolean; okdays text[];
begin
  -- The client's own "which days work" (if they filled it in): a visit is only moved to another weekday they ticked.
  select array_agg(x ->> 'day') into okdays
    from public.pets p join public.client_preferences cp on cp.client_id = p.client_id, jsonb_array_elements(coalesce(cp.days, '[]'::jsonb)) x
   where p.id = (p_items -> 0 ->> 'pet')::uuid;
  for i in 0 .. n - 2 loop
    select planned_minutes into mins from public.services where id = (p_items -> i ->> 'service')::uuid;
    cum := cum + ceil(coalesce(mins, 60) / 15.0)::integer * 15;
    offs := offs || cum;
  end loop;
  offday := exists (select 1 from public.time_off o where o.staff_id = p_staff and o.starts_at <= p_want and o.ends_at > p_want);
  -- Pass 1 (if asked): only days already being worked. Pass 2: any day.
  for pass in 1 .. 2 loop
    continue when pass = 1 and not p_prefer_working;
    foreach off in array array[0, 1, -1, 2, -2, 3, -3] loop
      d := want_day + off;
      continue when d <= today;
      continue when pass = 1 and (p_staff is null or not private.working_day(p_staff, d));
      continue when pass = 1 and off <> 0 and okdays is not null and not (to_char(d, 'fmdy') = any (okdays));
      for t in select s from private.starts_for((p_items -> 0 ->> 'pet')::uuid, (p_items -> 0 ->> 'service')::uuid, d, p_staff) s
                order by abs(extract(epoch from (private.local_time(s) - private.local_time(p_want)))), s loop
        -- Moving to another day to fill it is only worth it at about the same time (within an hour).
        exit when pass = 1 and abs(extract(epoch from (private.local_time(t) - private.local_time(p_want)))) > 3600;
        ok := true;
        for i in 1 .. n - 1 loop
          if not exists (select 1 from private.starts_for((p_items -> i ->> 'pet')::uuid, (p_items -> i ->> 'service')::uuid, d, p_staff) s2
                          where s2 = t + make_interval(mins => offs[i + 1])) then ok := false; exit; end if;
        end loop;
        if ok then
          select jsonb_agg(t + make_interval(mins => offs[k]) order by k) into starts from generate_subscripts(offs, 1) k;
          return jsonb_build_object('start', t, 'starts', starts, 'offday', offday,
            'day', case when p_staff is not null and private.working_day(p_staff, d) then 'working' else 'new' end,
            'how', case when t = p_want then 'same' when d = want_day then 'time' when pass = 1 then 'working' else 'near' end);
        end if;
      end loop;
    end loop;
  end loop;
  return jsonb_build_object('start', null, 'starts', null, 'offday', offday, 'day', null, 'how', 'none');
end;
$$;

-- Staff: propose a year of visits for one or more pets (same groomer, back to back).
-- p_items = [{"pet": uuid, "service": uuid}, ...] (1 to 4). p_until defaults to plan_year_end(first visit).
create or replace function public.plan_year_preview_many(p_items jsonb, p_staff uuid, p_first timestamptz, p_weeks integer,
                                                         p_until date default null, p_prefer_working boolean default true)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  until date; k integer := 0; want timestamptz; s jsonb; visits jsonb := '[]'::jsonb; existing jsonb;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 4 then
    raise exception 'Pick 1 to 4 pets.';
  end if;
  if coalesce(p_weeks, 0) not between 1 and 26 then raise exception 'Pick how many weeks apart.'; end if;
  perform set_config('crzy.skip_rules', '', true);
  until := coalesce(p_until, private.plan_year_end(private.local_date(p_first)));
  loop
    want := ((p_first at time zone 'America/Toronto') + make_interval(days => 7 * p_weeks * k)) at time zone 'America/Toronto';
    exit when private.local_date(want) > until or k >= 60;
    s := private.plan_slot(p_items, p_staff, want, coalesce(p_prefer_working, true));
    visits := visits || jsonb_build_object('wanted', want, 'proposed', s -> 'start', 'starts', s -> 'starts',
      'day', s -> 'day', 'how', s -> 'how', 'offday', s -> 'offday',
      'note', case s ->> 'how'
        when 'none' then 'Nothing open near this date: pick one by hand'
        when 'same' then ''
        when 'working' then 'Moved to ' || to_char((s ->> 'start')::timestamptz at time zone 'America/Toronto', 'FMDay') || ', a day already being worked'
        else case when (s ->> 'offday')::boolean then 'Day off: moved to the closest open time' else 'Moved to the closest open time' end
             || case when s ->> 'day' = 'new' then ' (opens a new working day)' else '' end end);
    k := k + 1;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('pet', p.name, 'status', pl.status, 'weeks', pl.interval_weeks,
           'visitsAhead', (select count(*) from public.schedule_plan_items it where it.plan_id = pl.id and it.starts_at > now()))), '[]'::jsonb)
    into existing
    from public.schedule_plans pl join public.pets p on p.id = pl.pet_id
   where pl.pet_id in (select (x ->> 'pet')::uuid from jsonb_array_elements(p_items) x)
     and pl.status in ('sent', 'approved', 'booked')
     and exists (select 1 from public.schedule_plan_items it where it.plan_id = pl.id and it.starts_at > now());
  return jsonb_build_object('until', until, 'visits', visits, 'existing', existing);
end;
$$;

revoke all on function private.plan_slot(jsonb, uuid, timestamptz, boolean), private.plan_year_end(date) from public;
revoke all on function public.plan_year_preview_many(jsonb, uuid, timestamptz, integer, date, boolean) from public, anon;
grant execute on function public.plan_year_preview_many(jsonb, uuid, timestamptz, integer, date, boolean) to authenticated;
