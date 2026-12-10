-- =====================================================================
-- Smarter, faster online booking (Ellice, Dec 10)  -- paste-in 87
--
-- Plain English:
--   * FASTER: online times only run the full rule check on times that are
--     already right beside a booking (or, on an empty day, until the first
--     time that works), instead of every 15 minutes of the day. Same
--     answers, far less work.
--   * LATEST FINISH (online only; staff can still book anything):
--       - Shauntra's online appointments end by 4:00 pm.
--       - Ellice's end by 6:00 pm, unless her day already runs later
--         (a client booking that ends at or after that time, or a nail
--         block): then a time may end as late as her day already does.
--     Changeable per groomer: staff.online_end_by / online_end_flex.
--   * BEST TIMES FIRST: every open time gets a score, and the best few are
--     shown to clients as "Suggested times". Points for: filling a day
--     we're already working, fitting snugly between two bookings, the
--     pet's usual day and time, and the groomer's preferred hours
--     (Shauntra mornings, Ellice from 11). It LEARNS: an hour where staff
--     keep declining online requests (3+ declines, more than approvals,
--     last 120 days) loses points. Each online booking records whether the
--     client picked a suggested time, and its score, so it can be tuned.
--   * "OK FOR SHAUNTRA" per dog: blank = automatic (the strict easy-dog
--     rule), Yes = she can take this dog even with a temperament/handling/
--     coat/health note (still 20 lb or less, an easy-dog service, been here
--     before, on schedule), No = never offered to Shauntra.
--   * "WHY CAN'T I BOOK HERE?": staff can ask about any time and get the
--     plain reason, for staff booking AND for what clients see online.
-- =====================================================================

alter table public.staff add column if not exists online_end_by time;
alter table public.staff add column if not exists online_end_flex boolean not null default false;
alter table public.staff add column if not exists preferred_from time;
alter table public.staff add column if not exists preferred_to time;
update public.staff set online_end_by = '18:00', online_end_flex = true,  preferred_from = '11:00', preferred_to = '18:00' where display_name = 'Ellice';
update public.staff set online_end_by = '16:00', online_end_flex = false, preferred_from = '09:00', preferred_to = '13:00' where display_name = 'Shauntra';

alter table public.pets add column if not exists shauntra_ok boolean;  -- null = automatic, true = yes, false = never
comment on column public.pets.shauntra_ok is 'Easy dog for Shauntra: null = automatic rule, true = OK even with notes, false = never';

create index if not exists time_off_staff_starts_idx on public.time_off (staff_id, starts_at);

-- ---------- small building blocks ----------

-- Does the full rule check pass for every groomer in p_who? (check_slot raises a reason when it doesn't.)
create or replace function private.slot_free(p_who uuid[], p_start timestamptz, p_minutes integer, p_category text, p_is_cat boolean)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare x uuid;
begin
  foreach x in array p_who loop
    begin
      perform private.check_slot(x, p_start, p_start + make_interval(mins => p_minutes), p_category, p_is_cat);
    exception when others then return false;
    end;
  end loop;
  return true;
end;
$$;

-- The groomers whose time a slot needs (same choice private.starts_for makes).
create or replace function private.slot_who(p_pet uuid, p_service uuid, p_who uuid[])
returns uuid[] language sql stable security definer set search_path = '' as $$
  select case
    when (select groomers_needed from public.services where id = p_service) = 2
      then (select array_agg(g.staff_id) from private.groomers_for(p_service, (select species from public.pets where id = p_pet)) g)
    when cardinality(p_who) = 1 then p_who
    else (select array[g.staff_id] from private.groomers_for(p_service, (select species from public.pets where id = p_pet)) g where g.role = 'lead' limit 1)
  end
$$;

-- No gaps: right after something ends (within 15 min) or right before something starts.
create or replace function private.beside_booking(p_staff uuid, p_start timestamptz, p_minutes integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                  where s.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= p_start - interval '1 day' and a.starts_at < p_start + interval '1 day'
                    and ((a.ends_at between p_start - interval '15 minutes' and p_start)
                      or (a.starts_at between p_start + make_interval(mins => p_minutes)
                                           and p_start + make_interval(mins => p_minutes) + interval '15 minutes')))
      or exists (select 1 from public.time_off o
                  where o.staff_id = p_staff and ((o.ends_at between p_start - interval '15 minutes' and p_start)
                    or (o.starts_at between p_start + make_interval(mins => p_minutes)
                                         and p_start + make_interval(mins => p_minutes) + interval '15 minutes')))
$$;

-- Snug: beside something on BOTH sides (fills a gap exactly).
create or replace function private.snug_fit(p_staff uuid, p_start timestamptz, p_minutes integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                  where s.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= p_start - interval '1 day' and a.starts_at < p_start
                    and a.ends_at between p_start - interval '15 minutes' and p_start)
     and exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                  where s.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at between p_start + make_interval(mins => p_minutes)
                                        and p_start + make_interval(mins => p_minutes) + interval '15 minutes')
$$;

-- A real client booking that day (personal appointments don't count).
create or replace function private.working_day(p_staff uuid, p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                  where s.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
                    and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto'
                    and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null))
$$;

-- Latest finish for ONLINE booking (staff can still book anything).
create or replace function private.online_end_ok(p_who uuid[], p_start timestamptz, p_end timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (
    select 1 from unnest(p_who) x join public.staff s on s.id = x
     where s.online_end_by is not null
       and private.local_time(p_end) > s.online_end_by
       and not (s.online_end_flex and (
             -- her day already runs at least this late
             exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = x and a.status in ('booked', 'done')
                        and a.starts_at >= private.local_date(p_start)::timestamp at time zone 'America/Toronto'
                        and a.starts_at < (private.local_date(p_start) + 1)::timestamp at time zone 'America/Toronto'
                        and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
                        and a.ends_at >= p_end)
             -- or a nail block covers it
             or exists (select 1 from public.staff_hours h
                         where h.staff_id = x and h.kind = 'nail_block'
                           and h.weekday = extract(dow from private.local_date(p_start))
                           and h.effective_from <= private.local_date(p_start)
                           and (h.effective_to is null or h.effective_to >= private.local_date(p_start))
                           and h.start_time <= private.local_time(p_start) and h.end_time >= private.local_time(p_end)))))
$$;

-- ---------- Shauntra's easy dogs, with the per-dog switch ----------
create or replace function private.easy_dog_groomer(p_pet uuid, p_service uuid, p_day date)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; svc public.services; g uuid;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.species is distinct from 'dog' or svc.groomers_needed <> 1 or pet.weight_lbs is null then return null; end if;
  if pet.shauntra_ok is false then return null; end if;                                              -- "No" switch
  if not exists (select 1 from jsonb_array_elements_text(coalesce((select value from public.app_settings where key = 'easy_dog_services'), '[]'::jsonb)) n
                  where n = svc.name) then return null; end if;
  select s.id into g from public.staff s
   where s.active and s.easy_dogs_max_lb is not null and pet.weight_lbs <= s.easy_dogs_max_lb
   order by s.site_number limit 1;
  if g is null then return null; end if;
  if pet.estimate_hold is not null or pet.needs_both_groomers then return null; end if;
  if not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                  where i.pet_id = p_pet and a.status = 'done') then return null; end if;           -- been here before
  if private.days_late_for(p_pet, p_day) > 7 then return null; end if;                              -- not Catch-up / Reset
  if pet.shauntra_ok is true then return g; end if;                                                  -- "Yes" switch: notes OK
  if exists (select 1 from public.pet_care_notes n where n.pet_id = p_pet
              and n.kind in ('temperament', 'handling', 'coat_condition')) then return null; end if;
  if exists (select 1 from public.pet_health h where h.pet_id = p_pet and nullif(btrim(coalesce(h.vet_notes, '')), '') is not null) then return null; end if;
  return g;
end;
$$;

-- ---------- online times: same rules, far less work ----------
create or replace function private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; t timestamptz;
  busy boolean; notice interval; earliest timestamptz;
  empty_start time; sw uuid[];
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null or p_who is null then return; end if;
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  earliest := now() + notice;
  -- Only a real client booking makes a day a working day (personal time never opens a day).
  busy := exists (select 1 from unnest(p_who) x where private.working_day(x, p_day));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st
                  where st >= earliest and private.online_end_ok(p_who, st, st + make_interval(mins => svc.planned_minutes));
    return;
  end if;
  sw := private.slot_who(p_pet, p_service, p_who);
  if sw is null then return; end if;
  if not busy then
    -- Condensing: a brand-new day only when no working day within 2 weeks has room.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, p_who) then return; end if;
    -- ...never before that groomer's empty-day start (Ellice 11 am), and only the first time that works.
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (p_who)), '00:00'::time);
    for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                           (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
              where g >= earliest and private.local_time(g) >= empty_start loop
      if private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat')
         and private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes)) then
        return next t; return;
      end if;
    end loop;
    return;
  end if;
  -- A working day: only times right beside a booking for everyone involved, then the full check on those few.
  for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                         (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
            where g >= earliest
              and not exists (select 1 from unnest(p_who) x where not private.beside_booking(x, g, svc.planned_minutes)) loop
    if private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes))
       and private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat') then
      return next t;
    end if;
  end loop;
end;
$$;

-- ---------- scoring ----------
-- The pet's usual weekday and start time (last 4 finished visits).
create or replace function private.pet_usual(p_pet uuid, out dow integer, out tm time)
language sql stable security definer set search_path = '' as $$
  select mode() within group (order by extract(dow from v.s at time zone 'America/Toronto'))::integer,
         percentile_disc(0.5) within group (order by (v.s at time zone 'America/Toronto')::time)
    from (select a.starts_at s from public.appointments a join public.appointment_items i on i.appointment_id = a.id
           where i.pet_id = p_pet and a.status = 'done' order by a.starts_at desc limit 4) v
$$;

-- Learning: staff keep declining online requests at this hour for this groomer.
create or replace function private.often_declined(p_staff uuid, p_hour integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select count(*) filter (where a.cancel_reason = 'Online request declined') >= 3
     and count(*) filter (where a.cancel_reason = 'Online request declined') > count(*) filter (where a.status in ('booked', 'done'))
    from public.requests q
    join public.appointments a on a.id = q.appointment_id
    join public.appointment_staff s on s.appointment_id = a.id
   where q.kind = 'appointment' and (q.details ->> 'online') = 'true' and q.created_at > now() - interval '120 days'
     and s.staff_id = p_staff and extract(hour from a.starts_at at time zone 'America/Toronto') = p_hour
$$;

create or replace function private.time_score(p_who uuid[], p_start timestamptz, p_minutes integer, p_usual_dow integer, p_usual_tm time)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare score integer := 0; x uuid; s public.staff; lt time := private.local_time(p_start);
begin
  if exists (select 1 from unnest(p_who) w where private.working_day(w, private.local_date(p_start))) then score := score + 2; end if;
  if not exists (select 1 from unnest(p_who) w where not private.snug_fit(w, p_start, p_minutes)) then score := score + 3; end if;
  if p_usual_dow is not null and extract(dow from private.local_date(p_start)) = p_usual_dow then score := score + 1; end if;
  if p_usual_tm is not null and abs(extract(epoch from (lt - p_usual_tm))) <= 3600 then score := score + 1; end if;
  foreach x in array p_who loop
    select * into s from public.staff where id = x;
    if s.preferred_from is not null and lt >= s.preferred_from and lt < coalesce(s.preferred_to, '24:00') then score := score + 1; end if;
    if private.often_declined(x, extract(hour from p_start at time zone 'America/Toronto')::integer) then score := score - 2; end if;
  end loop;
  return score;
end;
$$;

-- ---------- what clients see: times per day + "Suggested times" ----------
create or replace function public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  today date := (now() at time zone 'America/Toronto')::date;
  d date; result jsonb := '[]'::jsonb; times jsonb; late integer;
  svc public.services; pet public.pets; lead uuid[]; alt uuid; usual record;
  all_times timestamptz[] := '{}'; ts timestamptz[]; lead_ts timestamptz[]; t timestamptz;
  scored jsonb := '[]'::jsonb; best jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  select * into pet from public.pets where id = p_pet and client_id = c.id and status = 'active';
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  select * into svc from public.services where id = p_service and active and online_bookable and not needs_consult;
  if svc.id is null then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into lead from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into lead from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  select * into usual from private.pet_usual(p_pet);
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts(p_pet, p_service, d) x;
    times := coalesce((select jsonb_agg(to_char(x at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by x) from unnest(ts) x), '[]'::jsonb);
    -- Score each time with the groomer it would go to.
    if cardinality(ts) > 0 then
      alt := private.easy_dog_groomer(p_pet, p_service, d);
      if alt is not null and svc.groomers_needed = 1 and not (alt = any (lead)) then
        select coalesce(array_agg(x), '{}') into lead_ts from private.client_starts_for(p_pet, p_service, d, lead, false) x;
      else
        lead_ts := ts;
      end if;
      foreach t in array ts loop
        scored := scored || jsonb_build_object('date', d, 'time', to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'),
          'score', private.time_score(case when t = any (lead_ts) then lead else array[alt] end, t, svc.planned_minutes, usual.dow, usual.tm));
      end loop;
    end if;
    all_times := all_times || ts;
    late := private.days_late_for(p_pet, d);
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', case when not private.estimate_held(p_pet) then private.price_for(p_pet, p_service, late) end,
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  -- Suggested times: the best 3 (score 3+), only when there's a real choice (4+ times).
  if cardinality(all_times) >= 4 then
    select coalesce(jsonb_agg(jsonb_build_object('date', b.e ->> 'date', 'time', b.e ->> 'time') order by b.e ->> 'time'), '[]'::jsonb) into best
      from (select e from jsonb_array_elements(scored) e where (e ->> 'score')::integer >= 3
             order by (e ->> 'score')::integer desc, e ->> 'time' limit 3) b;
  end if;
  return jsonb_build_object('ok', true, 'days', result, 'best', coalesce(best, '[]'::jsonb), 'last_day', today + 60);
end;
$$;

-- ---------- record whether a suggested time was picked (for tuning) ----------
create or replace function private.note_pick()
returns trigger language plpgsql security definer set search_path = '' as $$
declare a public.appointments; i public.appointment_items; usual record; who uuid[];
begin
  if new.kind <> 'appointment' or (new.details ->> 'online') is distinct from 'true' or new.appointment_id is null
     or (new.details ->> 'summary') like 'Moved from%' then return new; end if;
  select * into a from public.appointments where id = new.appointment_id;
  select * into i from public.appointment_items where appointment_id = a.id limit 1;
  if a.id is null or i.id is null then return new; end if;
  select array_agg(staff_id) into who from public.appointment_staff where appointment_id = a.id;
  if who is null then return new; end if;
  select * into usual from private.pet_usual(i.pet_id);
  new.details := new.details || jsonb_build_object('score',
    private.time_score(who, a.starts_at, extract(epoch from (a.ends_at - a.starts_at))::integer / 60, usual.dow, usual.tm),
    'suggested', coalesce(current_setting('crzy.picked_suggested', true), '') = 'yes');
  return new;
exception when others then
  return new;  -- recording the score must never stop a booking
end;
$$;
drop trigger if exists requests_note_pick on public.requests;
create trigger requests_note_pick before insert on public.requests for each row execute function private.note_pick();

-- site_book stays as it was; the client page passes "suggested" and we remember it for the trigger above.
create or replace function public.site_book_suggested(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('crzy.picked_suggested', case when (p ->> 'suggested') = 'true' then 'yes' else '' end, true);
  return public.site_book(p);
end;
$$;
revoke all on function public.site_book_suggested(jsonb) from public;
grant execute on function public.site_book_suggested(jsonb) to anon, authenticated;

-- ---------- "Why can't I book here?" (staff) ----------
create or replace function public.staff_why_not(p_pet uuid, p_service uuid, p_day date, p_time time, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; sw uuid[]; x uuid;
  t timestamptz := (p_day + p_time) at time zone 'America/Toronto';
  staff_msg text; online_msg text; notice integer; empty_start time; first_t timestamptz;
  today date := (now() at time zone 'America/Toronto')::date;
begin
  if not private.is_staff() then raise exception 'Only staff can see this.' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null then return jsonb_build_object('staff', 'Pick a pet and a service first.'); end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  elsif p_staff is not null then who := array[p_staff];
  else select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return jsonb_build_object('staff', 'No groomer is set up for this service and pet.'); end if;
  foreach x in array who loop
    begin
      perform private.check_slot(x, t, t + make_interval(mins => svc.planned_minutes), svc.category, pet.species = 'cat');
    exception when others then staff_msg := sqlerrm; exit;
    end;
  end loop;
  -- Online (what clients see)
  notice := coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on') then 'short' else 'standard' end)::integer
                        from public.app_settings where key = 'min_notice_hours'), 24);
  if exists (select 1 from private.client_starts(p_pet, p_service, p_day) s where s = t) then
    online_msg := 'Clients can book this time online.';
  elsif not svc.online_bookable or svc.needs_consult then
    online_msg := 'This service can''t be booked online.';
  elsif staff_msg is not null then
    online_msg := 'Not online either (same reason).';
  elsif t < now() + make_interval(hours => notice) then
    online_msg := 'Too soon for online booking: clients need ' || notice || ' hours'' notice for this service.';
  elsif p_day > today + 60 then
    online_msg := 'More than 60 days ahead: clients can only book 60 days out.';
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and not exists (select 1 from unnest(who) w where private.working_day(w, p_day)) then
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (who)), '00:00'::time);
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, who) then
      online_msg := 'Nobody is booked that day yet, and a day you''re already working within 2 weeks has room, so clients are sent there first.';
    elsif p_time < empty_start then
      online_msg := 'Nobody is booked that day yet: online times on an empty day start at ' || to_char(empty_start, 'FMHH12:MI AM') || '.';
    else
      select min(s) into first_t from private.client_starts(p_pet, p_service, p_day) s;
      online_msg := 'Nobody is booked that day yet: clients only see the first open time'
        || coalesce(' (' || to_char(first_t at time zone 'America/Toronto', 'FMHH12:MI AM') || ')', '') || ', so the day fills from the start.';
    end if;
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and exists (select 1 from unnest(who) w where not private.beside_booking(w, t, svc.planned_minutes)) then
    online_msg := 'Not right beside another booking, so it would leave a gap (no-gaps rule).';
  elsif not private.online_end_ok(who, t, t + make_interval(mins => svc.planned_minutes)) then
    online_msg := 'It would end after the latest online finish ('
      || (select string_agg(st.display_name || ' ' || to_char(st.online_end_by, 'FMHH12:MI AM'), ', ') from public.staff st where st.id = any (who) and st.online_end_by is not null)
      || ', unless the day already runs later).';
  else
    online_msg := 'Not offered online.';
  end if;
  return jsonb_build_object('staff', coalesce('Not open: ' || staff_msg, 'Open: you can book this time.'), 'online', online_msg);
end;
$$;
revoke all on function public.staff_why_not(uuid, uuid, date, time, uuid) from public, anon;
grant execute on function public.staff_why_not(uuid, uuid, date, time, uuid) to authenticated;

revoke all on function private.slot_free(uuid[], timestamptz, integer, text, boolean), private.slot_who(uuid, uuid, uuid[]),
  private.beside_booking(uuid, timestamptz, integer), private.snug_fit(uuid, timestamptz, integer), private.working_day(uuid, date),
  private.online_end_ok(uuid[], timestamptz, timestamptz), private.pet_usual(uuid), private.often_declined(uuid, integer),
  private.time_score(uuid[], timestamptz, integer, integer, time) from public;
