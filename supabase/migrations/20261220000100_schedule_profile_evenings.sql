-- Scheduling profile: finer late-day times (Ellice, Dec 19: "after 3pm is too broad, some ppl need specifically
-- after 5pm or 6pm").
--
-- Plain English:
--   * The time choices become Morning (9 to 12), Midday (12 to 3), Afternoon (3 to 5) and Evening (5 PM or later),
--     instead of one "3 PM or later".
--   * New "Can't arrive before" time on the profile, for clients who need exactly 5:00, 5:30, 6:00 and so on.
--   * The suggestion from past visits uses the new choices and, when every visit started at 3 PM or later,
--     suggests the earliest time they have come.
--   * Still staff only and still not used by booking, the planner, prices or texts.
--
-- Changes: schedule_profiles.times allowed values, new column schedule_profiles.earliest_time, staff_schedule_suggest.
-- No live rows exist yet (checked Dec 19), but any "after3" is turned into "afternoon" first. Safe to run twice.
-- To undo: re-run staff_schedule_suggest from 20261219090000_schedule_profile.sql, drop column earliest_time,
--          and put the old times check back (after turning afternoon/evening into after3).

update public.schedule_profiles set times = array_replace(times, 'after3', 'afternoon') where 'after3' = any (times);
alter table public.schedule_profiles drop constraint if exists schedule_profiles_times_check;
alter table public.schedule_profiles add constraint schedule_profiles_times_check
  check (times <@ array['morning', 'midday', 'afternoon', 'evening']::text[]);
comment on column public.schedule_profiles.times is 'morning = 9 to 12, midday = 12 to 3, afternoon = 3 to 5, evening = 5 PM or later.';
alter table public.schedule_profiles add column if not exists earliest_time time;
comment on column public.schedule_profiles.earliest_time is 'The earliest they can arrive (e.g. 17:30). Null = not said.';

create or replace function public.staff_schedule_suggest(p_client uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  since date := (now() at time zone 'America/Toronto')::date - 548;
  n integer; top_day text; day_share numeric; usual time; time_share numeric; days text[]; times text[];
  sats integer; pets jsonb; often integer; groomer text; earliest time;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  create temp table if not exists _sugg (d date, dow text, t time, a uuid) on commit drop;
  truncate _sugg;
  insert into _sugg
  select private.local_date(a.starts_at), to_char(private.local_date(a.starts_at), 'fmdy'),
         -- rounded to the quarter hour
         make_time(extract(hour from private.local_time(a.starts_at))::int,
                   (floor(extract(minute from private.local_time(a.starts_at)) / 15) * 15)::int, 0), a.id
    from public.appointments a
   where a.client_id = p_client and a.status = 'done' and private.local_date(a.starts_at) >= since;
  select count(*) into n from _sugg;
  if n = 0 then return jsonb_build_object('visits', 0, 'since', since); end if;

  select dow, count(*)::numeric / n into top_day, day_share from _sugg group by dow order by count(*) desc, min(d) limit 1;
  select array_agg(dow order by o) into days from (
    select dow, min(extract(isodow from d)) o from _sugg group by dow having count(*)::numeric / n >= 0.2) x;
  select t into usual from _sugg where dow = top_day group by t order by count(*) desc, t limit 1;
  select count(*) filter (where abs(extract(epoch from (t - usual))) <= 1800)::numeric / n into time_share from _sugg;
  select array_agg(b order by o) into times from (
    select case when t < time '12:00' then 'morning' when t < time '15:00' then 'midday'
                when t < time '17:00' then 'afternoon' else 'evening' end b,
           min(t) o
      from _sugg group by 1 having count(*)::numeric / n >= 0.25) x;
  select count(*) into sats from _sugg where dow = 'sat';
  -- Only late-day clients get a "can't arrive before": the earliest they have ever come, when every visit was 3 PM or later.
  select case when min(t) >= time '15:00' then min(t) end into earliest from _sugg;
  select st.display_name into groomer
    from _sugg s join public.appointment_staff aps on aps.appointment_id = s.a join public.staff st on st.id = aps.staff_id
   group by st.display_name order by count(*) desc limit 1;

  -- Each pet's rhythm: the middle gap between its visits (gaps over 17 weeks are left out: a break, not a rhythm).
  select coalesce(jsonb_agg(jsonb_build_object('pet', x.pet_id, 'name', x.name, 'visits', x.visits,
           'weeks', x.weeks, 'last', x.last, 'service', x.service) order by x.visits desc, x.name), '[]'::jsonb)
    into pets
    from (
      select p.id pet_id, p.name, count(distinct v.d) visits, max(v.d) last,
             round((percentile_cont(0.5) within group (order by v.gap) filter (where v.gap between 7 and 119)) / 7.0)::int weeks,
             mode() within group (order by v.what) service
        from public.pets p
        join (select i.pet_id, s.d, coalesce(sv.name, i.description) what,
                     s.d - lag(s.d) over (partition by i.pet_id order by s.d) gap
                from _sugg s join public.appointment_items i on i.appointment_id = s.a
                left join public.services sv on sv.id = i.service_id
               where i.pet_id is not null) v on v.pet_id = p.id
       where p.client_id = p_client and p.status = 'active' and p.merged_into is null
       group by p.id, p.name) x;
  -- How often: the most-visited pet's rhythm, kept within 2 to 6 weeks (null if it can't be told).
  select least(6, greatest(2, (e ->> 'weeks')::int)) into often
    from jsonb_array_elements(pets) e where e ->> 'weeks' is not null limit 1;

  return jsonb_build_object('visits', n, 'since', since, 'days', coalesce(to_jsonb(days), '[]'::jsonb),
    'topDay', top_day, 'dayShare', round(day_share, 2),
    'times', coalesce(to_jsonb(times), '[]'::jsonb), 'usualTime', to_char(usual, 'HH24:MI'), 'timeShare', round(time_share, 2),
    'earliestTime', to_char(earliest, 'HH24:MI'), 'howOften', often, 'saturdays', sats, 'groomer', groomer, 'pets', pets,
    -- Same weekday and within half an hour of the usual time at least 4 times in 5, over 4+ visits.
    'looksFirm', n >= 4 and day_share >= 0.8 and time_share >= 0.8);
end;
$$;
revoke all on function public.staff_schedule_suggest(uuid) from public, anon;
grant execute on function public.staff_schedule_suggest(uuid) to authenticated;
