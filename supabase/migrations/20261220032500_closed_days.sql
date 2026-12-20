-- Closed days (Ellice, Dec 19): the salon's planned closures, in one list.
-- Told: closed all stat holidays and long weekends, Christmas to New Year's, Dec 16, a weekend off in July,
-- Easter Monday too. Step 3 of next year's schedule: the year builder skips these days.
--   * public.closed_days: one row per date (staff read; clients can't).
--   * Adding a day blocks it for every groomer: it writes all-day personal time (reason "Closed: ..."),
--     so every existing booking rule, open-time finder and the calendar's CLOSED already respect it.
--     Removing the day removes that time. Staff can still "Book outside the rules".
--   * A day that already has booked visits is refused: use "Closed today" on the calendar for those (it texts).
--   * Loaded below: March 2027 to February 2028. Ellice checks the list in Settings → Closed days.
-- Nothing is texted. To undo: delete from public.closed_days (removes the time off), then drop the table/functions.

create table if not exists public.closed_days (
  day     date primary key,
  reason  text not null,
  added_at timestamptz not null default now()
);
comment on table public.closed_days is 'Planned salon closures (Dec 20). Each day blocks every groomer via time_off rows with reason "Closed: <reason>".';
alter table public.closed_days enable row level security;
drop policy if exists "staff: read" on public.closed_days;
create policy "staff: read" on public.closed_days for select to authenticated using ((select private.is_staff()));
revoke all on public.closed_days from anon, authenticated;
grant select on public.closed_days to authenticated;

-- Keep each closed day's personal time in step with the list.
create or replace function private.closed_day_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare d date := coalesce(new.day, old.day);
        s timestamptz := d::timestamp at time zone 'America/Toronto';
        e timestamptz := (d + 1)::timestamp at time zone 'America/Toronto';
begin
  delete from public.time_off t where t.starts_at = s and t.ends_at = e and t.reason like 'Closed: %';
  if tg_op <> 'DELETE' then
    insert into public.time_off (staff_id, starts_at, ends_at, reason)
    select st.id, s, e, 'Closed: ' || new.reason from public.staff st where st.active and st.role in ('owner', 'groomer');
  end if;
  return null;
end;
$$;
revoke all on function private.closed_day_sync() from public;
drop trigger if exists closed_days_sync on public.closed_days;
create trigger closed_days_sync after insert or update or delete on public.closed_days
  for each row execute function private.closed_day_sync();

create or replace function public.staff_closed_day_add(p_day date, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare why text := nullif(btrim(coalesce(p_reason, '')), ''); n int;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_day is null or p_day < private.local_date(now()) then raise exception 'Pick a date that is today or later.'; end if;
  if why is null then raise exception 'Please give a short reason (e.g. Civic Holiday).'; end if;
  select count(*) into n from public.appointments a
   where a.status = 'booked' and private.local_date(a.starts_at) = p_day;
  if n > 0 then
    raise exception '% visit(s) are already booked that day. Move them first, or use "Closed today" on that day (it cancels and texts them).', n;
  end if;
  insert into public.closed_days (day, reason) values (p_day, why)
  on conflict (day) do update set reason = excluded.reason;
end;
$$;
revoke all on function public.staff_closed_day_add(date, text) from public, anon;
grant execute on function public.staff_closed_day_add(date, text) to authenticated;

create or replace function public.staff_closed_day_remove(p_day date)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  delete from public.closed_days where day = p_day;
end;
$$;
revoke all on function public.staff_closed_day_remove(date) from public, anon;
grant execute on function public.staff_closed_day_remove(date) to authenticated;

-- March 2027 to February 2028 (dates checked Dec 20: Easter 2027 = Mar 28; Mondays per Ontario rules).
-- Long weekends: the Saturday and the Monday (Sundays are always closed).
insert into public.closed_days (day, reason) values
  ('2027-03-26', 'Good Friday'), ('2027-03-27', 'Easter weekend'), ('2027-03-29', 'Easter Monday'),
  ('2027-05-22', 'Victoria Day weekend'), ('2027-05-24', 'Victoria Day'),
  ('2027-07-01', 'Canada Day'),
  ('2027-07-17', 'Summer weekend'), ('2027-07-19', 'Summer weekend'),
  ('2027-07-31', 'Civic Holiday weekend'), ('2027-08-02', 'Civic Holiday'),
  ('2027-09-04', 'Labour Day weekend'), ('2027-09-06', 'Labour Day'),
  ('2027-10-09', 'Thanksgiving weekend'), ('2027-10-11', 'Thanksgiving'),
  ('2027-12-16', 'Closed'),
  ('2027-12-24', 'Christmas Eve'), ('2027-12-25', 'Christmas'), ('2027-12-27', 'Christmas break'),
  ('2027-12-28', 'Christmas break'), ('2027-12-29', 'Christmas break'), ('2027-12-30', 'Christmas break'),
  ('2027-12-31', 'New Year''s Eve'), ('2028-01-01', 'New Year''s Day'), ('2028-01-03', 'New Year''s Day (observed)'),
  ('2028-02-19', 'Family Day weekend'), ('2028-02-21', 'Family Day')
on conflict (day) do nothing;
