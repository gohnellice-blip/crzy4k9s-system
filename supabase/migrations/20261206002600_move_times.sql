-- =====================================================================
-- Move shows the open times (Ellice, Dec 10)  -- paste-in 91
--
-- Plain English:
--   * Moving a visit used to be a blank date-and-time box: you had to guess
--     a time, and the rules might say no. Now Move shows the times that
--     WILL work on the day you pick (same checks as the move itself: hours,
--     double booking, limits, booking rules), as buttons to tap.
--   * "Show times outside the rules" lists times that only skip the house
--     rules (hours, limits and double booking still apply), like the
--     "Move outside the rules" tick.
--   * Nothing is moved until you tap a time and "Move it".
-- =====================================================================

create or replace function public.staff_move_times(p_appointment uuid, p_day date, p_any boolean default false)
returns setof timestamptz
language plpgsql volatile security definer set search_path = '' as $$
declare
  a public.appointments;
  len interval;
  cat boolean;
  cat_cat text;
  t timestamptz;
  last_t timestamptz;
  ok boolean;
  st uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can move appointments.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment and status = 'booked';
  if a.id is null then raise exception 'Only booked appointments can be moved.'; end if;
  len := a.ends_at - a.starts_at;
  select bool_or(p.species = 'cat'), max(s.category) into cat, cat_cat
    from public.appointment_items i
    left join public.pets p on p.id = i.pet_id
    left join public.services s on s.id = i.service_id
   where i.appointment_id = p_appointment;
  perform set_config('crzy.skip_rules', case when p_any then 'on' else '' end, true);
  t := (p_day + time '07:00') at time zone 'America/Toronto';
  last_t := (p_day + time '21:00') at time zone 'America/Toronto';
  while t <= last_t loop
    if t > now() and t <> a.starts_at then
      ok := true;
      for st in select staff_id from public.appointment_staff where appointment_id = p_appointment loop
        begin
          perform private.check_slot(st, t, t + len, coalesce(cat_cat, 'groom'), coalesce(cat, false), p_appointment);
        exception when others then
          ok := false;
        end;
        exit when not ok;
      end loop;
      if ok then return next t; end if;
    end if;
    t := t + interval '15 minutes';
  end loop;
  perform set_config('crzy.skip_rules', '', true);
end;
$$;
revoke all on function public.staff_move_times(uuid, date, boolean) from public, anon;
grant execute on function public.staff_move_times(uuid, date, boolean) to authenticated;
