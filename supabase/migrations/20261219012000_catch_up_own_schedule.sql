-- Catch-up pricing counts from each pet's own schedule, with one week of leeway (Ellice, Dec 18).
--
-- Before: every pet kept regular pricing until 7 weeks after their last groom (6 weeks + 7 days), whatever
-- schedule they were on.
-- Now:    a pet keeps regular pricing until one week past their own schedule, and never later than 7 weeks.
--           6-week pet: 7 weeks, the same as before.      4-week pet: 5 weeks.
--           5-week pet: 6 weeks.                          3-week pet: 4 weeks.   2-week pet: 3 weeks.
--         A pet marked "strictly on schedule" (complex coat, behaviour) gets no extra week.
-- The pet's schedule is its approved annual schedule for a groom (the shortest, if more than one), else the
-- client's "How often" choice, else 6 weeks.
-- Reset pricing is unchanged: it still starts 71 days after the last groom for every pet.
-- "We asked for this" is kept: a groom rebooked within 21 days of a visit the salon cancelled is priced as
-- if it happened on the cancelled day.
-- The price percentages (22% Catch-up, 55% Reset) are unchanged. Kept prices still apply first.

alter table public.pets add column if not exists strict_schedule boolean not null default false;
comment on column public.pets.strict_schedule is
  'Staff tick: this pet has to stay strictly on its schedule (complex coat, behaviour). No extra week before Catch-up pricing.';

-- How many weeks this pet's own grooming schedule is (2 to 6).
create or replace function private.pet_schedule_weeks(p_pet uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select least(6, greatest(2, coalesce(
    (select min(pl.interval_weeks) from public.schedule_plans pl left join public.services s on s.id = pl.service_id
      where pl.pet_id = p_pet and pl.status in ('approved', 'booked')
        and (s.id is null or s.category in ('groom', 'bath_tidy'))),
    (select cp.how_often::int from public.client_preferences cp join public.pets p on p.client_id = cp.client_id
      where p.id = p_pet and cp.how_often ~ '^[0-9]+$'),
    6)))
$$;
revoke all on function private.pet_schedule_weeks(uuid) from public, anon, authenticated;

-- "Days late" as the price tiers read it: 0 to 7 = on schedule, 8 to 28 = Catch-up, 29 or more = Reset.
create or replace function private.days_late_for(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  with lg as (
    select max(private.local_date(a.starts_at)) as d
      from public.appointments a join public.appointment_items i on i.appointment_id = a.id
     where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
       and private.local_date(a.starts_at) <= p_day
       and private.is_groom_line(i.service_id, i.description)),
  ours as (
    select max(private.local_date(c.old_starts_at)) as d
      from public.visit_changes c join public.appointment_items i on i.appointment_id = c.appointment_id
     where i.pet_id = p_pet and c.kind = 'cancelled' and c.salon_asked and c.reason like 'Salon closed%'
       and private.is_groom_line(i.service_id, i.description)
       and private.local_date(c.old_starts_at) <= p_day
       and p_day - private.local_date(c.old_starts_at) <= 21),
  gap as (   -- days since the last groom, counted to the day we cancelled if this is a rebooking of that visit
    select coalesce(case when ours.d > lg.d then ours.d end, p_day) - lg.d as since from lg, ours),
  rule as (  -- the last day that still counts as on schedule: one week past the pet's schedule, 7 weeks at most
    select least(49, private.pet_schedule_weeks(p_pet) * 7
                     + case when (select strict_schedule from public.pets where id = p_pet) then 0 else 7 end) as on_time_days)
  select case when gap.since is null then 0
              when gap.since >= 71 then gap.since - 42                       -- Reset: unchanged for every pet
              else least(28, greatest(0, gap.since - rule.on_time_days + 7))  -- on schedule or Catch-up
         end::integer
    from gap, rule
$$;
