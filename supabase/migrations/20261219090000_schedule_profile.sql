-- Scheduling profile per client, plus a suggestion from past visits (Ellice, Dec 19: "yes, build PR 1").
--
-- Plain English:
--   * Next year's schedule (Mar 2027 to Feb 2028) will be built strictest clients first. To do that, staff
--     need to record how each household can come in: which days, which times (morning, midday, 3 PM or later),
--     how firm that is ("only these" vs "best, but flexible"), how often, whether the spacing must stay exact,
--     what to do when we're closed on their day, and any set dates.
--   * This adds that record (staff only, on the client page, Details tab) and a suggestion worked out from the
--     visits already done (the DaySmart import goes back to Mar 2024), so staff can accept it with one tap
--     instead of typing every client from scratch.
--   * Nothing else uses it yet: the planner, booking, prices, texts and the client site are unchanged.
--     The client's own "When do you like to come in?" answers stay where they are (client_preferences);
--     the staff profile is kept apart so filling it in never skips that screen for the client.
--
-- New: table public.schedule_profiles, function public.staff_schedule_suggest(uuid). Safe to run twice.
-- To undo: drop function public.staff_schedule_suggest(uuid); drop table public.schedule_profiles;

create table if not exists public.schedule_profiles (
  client_id   uuid primary key references public.clients (id) on delete cascade,
  days        text[] not null default '{}'
              check (days <@ array['mon', 'tue', 'wed', 'thu', 'fri', 'sat']::text[]),
  times       text[] not null default '{}'
              check (times <@ array['morning', 'midday', 'after3']::text[]),
  usual_time  time,
  firm        boolean not null default false,
  how_often   integer check (how_often between 2 and 6),
  spacing     text check (spacing in ('exact', 'week_either')),
  holiday     text check (holiday in ('same_week', 'next_week', 'either')),
  set_dates   date[] not null default '{}',
  notes       text check (notes is null or length(notes) <= 1000),
  updated_by  uuid references public.staff (id) on delete set null,
  updated_at  timestamptz not null default now()
);
comment on table public.schedule_profiles is
  'Staff record of how a household can come in, for building annual schedules strictest first (Dec 19). Staff only.';
comment on column public.schedule_profiles.times is 'morning = 9 to 12, midday = 12 to 3, after3 = 3 PM or later.';
comment on column public.schedule_profiles.firm is 'true = these days and times are the only ones that work (placed first).';
comment on column public.schedule_profiles.spacing is 'exact = keep exactly every N weeks; week_either = a week either way is OK; null = not said.';
comment on column public.schedule_profiles.holiday is 'When we are closed on their day: same_week = another day that week, next_week = same day and time the week after, either; null = not said.';

alter table public.schedule_profiles enable row level security;
drop policy if exists "staff: full access" on public.schedule_profiles;
create policy "staff: full access" on public.schedule_profiles for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.schedule_profiles to authenticated;
revoke all on public.schedule_profiles from anon;

-- Who changed it and when, filled in by the database (the screen can't set them).
create or replace function private.schedule_profiles_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_at := now();
  new.updated_by := (select s.id from public.staff s where s.id = (select auth.uid()));
  return new;
end;
$$;
drop trigger if exists schedule_profiles_stamp on public.schedule_profiles;
create trigger schedule_profiles_stamp before insert or update on public.schedule_profiles
  for each row execute function private.schedule_profiles_stamp();
revoke all on function private.schedule_profiles_stamp() from public;

-- Staff: what past visits say about how this household comes in (last 18 months of visits done).
-- Returns {visits, since, days[], dayShare, topDay, times[], usualTime, timeShare, howOften, looksFirm,
--          saturdays, groomer, pets: [{pet, name, visits, weeks, last, service}]}. visits = 0 when there's nothing to go on.
create or replace function public.staff_schedule_suggest(p_client uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  since date := (now() at time zone 'America/Toronto')::date - 548;
  n integer; top_day text; day_share numeric; usual time; time_share numeric; days text[]; times text[];
  sats integer; pets jsonb; often integer; groomer text;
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
    select case when t < time '12:00' then 'morning' when t < time '15:00' then 'midday' else 'after3' end b,
           min(t) o
      from _sugg group by 1 having count(*)::numeric / n >= 0.25) x;
  select count(*) into sats from _sugg where dow = 'sat';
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
    'howOften', often, 'saturdays', sats, 'groomer', groomer, 'pets', pets,
    -- Same weekday and within half an hour of the usual time at least 4 times in 5, over 4+ visits.
    'looksFirm', n >= 4 and day_share >= 0.8 and time_share >= 0.8);
end;
$$;
revoke all on function public.staff_schedule_suggest(uuid) from public, anon;
grant execute on function public.staff_schedule_suggest(uuid) to authenticated;
