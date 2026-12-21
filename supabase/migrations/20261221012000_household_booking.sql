-- Household booking (Ellice, Dec 20): clients pick every pet coming in and each one's service, then book ONE time.
-- Her picks (Claude's recs, "yup your recs, looks good"):
--   1. Pets with the same groomer go on ONE visit, back to back (one drop-off, one Ready, one pick-up text).
--   2. Pets with different groomers (a cat with Shauntra and a dog with Ellice) start at the same time. They are
--      two visits, one per groomer, so each groomer's pay share stays right (groomer_shares splits a visit evenly).
--   3. Up to 3 pets online. Bigger households call or text.
--   4. If any pet needs a call first, or would need our approval on its own, the whole visit becomes a request,
--      so the pets are never split.
-- Each first pet per groomer is booked through site_book (every existing rule, fee, note and text); the other pets
-- join that visit after the same pet checks. Booking one pet the old way is unchanged.
-- No text is sent by this migration. Safe to run twice.

-- The pets of a household booking, checked. p_items: [{pet, service}]. Returns an error word, or null when fine.
create or replace function private.household_problem(c public.clients, p_items jsonb)
returns text language plpgsql stable security definer set search_path = '' as $$
declare e jsonb; pet public.pets; svc public.services; seen uuid[] := '{}';
begin
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 2 then return 'bad'; end if;
  if jsonb_array_length(p_items) > 3 then return 'too_many'; end if;
  for e in select * from jsonb_array_elements(p_items) loop
    begin
      select * into pet from public.pets where id = (e ->> 'pet')::uuid and client_id = c.id and status = 'active';
      select * into svc from public.services where id = (e ->> 'service')::uuid and active and online_bookable;
    exception when others then return 'bad';
    end;
    if pet.id is null or svc.id is null or pet.id = any (seen) then return 'bad'; end if;
    seen := seen || pet.id;
    if svc.needs_consult or svc.category = 'consult' then return 'call'; end if;
    if svc.groomers_needed <> 1 or pet.needs_both_groomers then return 'call'; end if;
    if svc.species <> 'any' and svc.species <> pet.species then return 'service'; end if;
    if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then return 'rabies'; end if;
    if not exists (select 1 from private.groomers_for(svc.id, pet.species) g where g.role = 'lead') then return 'call'; end if;
  end loop;
  return null;
end;
$$;

-- Each pet's lead groomer (the household's groups). Pets keep the order the client gave.
create or replace function private.household_lead(p_pet uuid, p_service uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select g.staff_id from private.groomers_for(p_service, (select species from public.pets where id = p_pet)) g
   where g.role = 'lead' limit 1;
$$;

-- Start times on one day when every pet fits: each groomer's pets back to back from that start.
create or replace function private.household_starts(p_items jsonb, p_day date)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  leads uuid[]; lead uuid; first jsonb; total integer; n integer; cat text; is_cat boolean;
  cand timestamptz[]; out_ts timestamptz[] := null; sw uuid[];
begin
  select array_agg(distinct private.household_lead((e ->> 'pet')::uuid, (e ->> 'service')::uuid))
    into leads from jsonb_array_elements(p_items) e;
  if leads is null or array_position(leads, null) is not null then return; end if;
  foreach lead in array leads loop
    select e into first from jsonb_array_elements(p_items) with ordinality x(e, i)
     where private.household_lead((e ->> 'pet')::uuid, (e ->> 'service')::uuid) = lead order by i limit 1;
    select count(*), sum(s.planned_minutes),
           bool_or(s.category in ('groom', 'bath_tidy', 'specialist'))
      into n, total, is_cat
      from jsonb_array_elements(p_items) e join public.services s on s.id = (e ->> 'service')::uuid
     where private.household_lead((e ->> 'pet')::uuid, (e ->> 'service')::uuid) = lead;
    cat := case when is_cat then 'groom' else (select category from public.services where id = (first ->> 'service')::uuid) end;
    is_cat := (select species = 'cat' from public.pets where id = (first ->> 'pet')::uuid);
    if n = 1 then
      select array_agg(t) into cand from private.client_starts((first ->> 'pet')::uuid, (first ->> 'service')::uuid, p_day) t;
    else
      sw := private.slot_who((first ->> 'pet')::uuid, (first ->> 'service')::uuid, array[lead]);
      select array_agg(t) into cand
        from private.client_starts_for((first ->> 'pet')::uuid, (first ->> 'service')::uuid, p_day, array[lead], false) t
       where sw is not null
         and private.slot_free(sw, t, total, cat, is_cat)
         and private.online_end_ok(array[lead], t, t + make_interval(mins => total), (first ->> 'pet')::uuid, (first ->> 'service')::uuid);
    end if;
    out_ts := case when out_ts is null then coalesce(cand, '{}') else array(select unnest(out_ts) intersect select unnest(coalesce(cand, '{}'))) end;
  end loop;
  return query select t from unnest(coalesce(out_ts, '{}')) t order by t;
end;
$$;

-- Times for a household. p: {code, pets: [{pet, service}], from, days (1-7)}.
create or replace function public.site_household_times(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  today date := (now() at time zone 'America/Toronto')::date;
  d date; d0 date; nd integer; days jsonb := '[]'::jsonb; problem text; pets jsonb := '[]'::jsonb; e jsonb;
  pet public.pets; svc public.services; late integer; pick jsonb; price numeric; held boolean; total numeric := 0; any_held boolean := false;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  problem := private.household_problem(c, p -> 'pets');
  if problem is not null then return jsonb_build_object('ok', false, 'error', problem); end if;
  begin
    d0 := greatest(coalesce((p ->> 'from')::date, today), today);
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  nd := least(greatest(coalesce((p ->> 'days')::integer, 7), 1), 7);
  for d in select g::date from generate_series(d0, least(d0 + nd - 1, today + 60), interval '1 day') g loop
    days := days || jsonb_build_object('date', d, 'times', coalesce((select jsonb_agg(to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by t)
                                                                      from private.household_starts(p -> 'pets', d) t), '[]'::jsonb));
  end loop;
  -- Each pet's estimate and groomer (for the first day shown; the booking prices each pet the usual way).
  for e in select * from jsonb_array_elements(p -> 'pets') loop
    select * into pet from public.pets where id = (e ->> 'pet')::uuid;
    select * into svc from public.services where id = (e ->> 'service')::uuid;
    pick := private.program_pick(pet.id, svc.id, d0);
    if pick is not null and (pick ->> 'service')::uuid <> svc.id then select * into svc from public.services where id = (pick ->> 'service')::uuid; end if;
    late := private.days_late_for(pet.id, d0);
    held := private.estimate_held(pet.id);
    price := case when held then null else private.service_price(pet.id, svc.id, d0, late) end;
    any_held := any_held or held; total := total + coalesce(price, 0);
    pets := pets || jsonb_build_object('pet', pet.id, 'name', pet.name, 'service', svc.name, 'estimate', price,
      'groomer', (select display_name from public.staff where id = private.household_lead(pet.id, (e ->> 'service')::uuid)),
      'timing', case when pick is null and not held and svc.category in ('groom', 'bath_tidy') and late >= 8
                     then case when late > 28 then 'Reset' else 'Catch-up' end end);
  end loop;
  return jsonb_build_object('ok', true, 'days', days, 'pets', pets, 'estimate', case when not any_held then total end);
end;
$$;
revoke all on function public.site_household_times(jsonb) from public;
grant execute on function public.site_household_times(jsonb) to anon, authenticated;

-- Book a household. p: {code, start, pets: [{pet, service, flagged, answers, flagText, lastGroom, dontWant}],
--                       notes, feesOk, timingOk, earlier}.
create or replace function public.site_book_household(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  starts timestamptz; d date; problem text; leads uuid[]; lead uuid; e jsonb; r jsonb; appt uuid; gi integer := 0;
  pet public.pets; svc public.services; pick jsonb; late integer; price numeric; mins integer; ends timestamptz;
  ask boolean := false; why text; statuses text[] := '{}'; names text[] := '{}'; visits uuid[] := '{}'; first_names text;
  total numeric := 0; any_held boolean := false; x uuid; fees numeric;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if private.booking_gate(c.id) is not null then return private.booking_gate(c.id); end if;
  problem := private.household_problem(c, p -> 'pets');
  if problem is not null then return jsonb_build_object('ok', false, 'error', problem); end if;
  begin
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if starts is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  d := private.local_date(starts);
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.household_starts(p -> 'pets', d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;

  -- Pick 4: one pet that would wait for our approval on its own makes the whole visit a request.
  for e in select * from jsonb_array_elements(p -> 'pets') loop
    select * into pet from public.pets where id = (e ->> 'pet')::uuid;
    if (e ->> 'flagged') = 'true' then ask := true; why := coalesce(why, pet.name || ': flagged answers'); end if;
    if pet.estimate_hold is not null then ask := true; why := coalesce(why, pet.name || ': estimate pending'); end if;
    if coalesce(private.booking_rule(pet.id, (e ->> 'service')::uuid, d, e ->> 'lastGroom') ->> 'mode', 'request') not in ('instant', 'end_of_day') then
      ask := true; why := coalesce(why, pet.name || ' needs our OK first');
    end if;
  end loop;

  select array_agg(l order by i) into leads from (
    select private.household_lead((x.v ->> 'pet')::uuid, (x.v ->> 'service')::uuid) l, min(x.i) i
      from jsonb_array_elements(p -> 'pets') with ordinality x(v, i) group by 1) g;

  begin
    foreach lead in array leads loop
      gi := gi + 1; appt := null; ends := starts;
      for e in select x.v from jsonb_array_elements(p -> 'pets') with ordinality x(v, i)
                where private.household_lead((x.v ->> 'pet')::uuid, (x.v ->> 'service')::uuid) = lead order by x.i loop
        select * into pet from public.pets where id = (e ->> 'pet')::uuid;
        names := names || pet.name;
        if appt is null then
          -- The first pet for this groomer: the usual booking, every rule and text included.
          r := public.site_book(jsonb_build_object('code', p ->> 'code', 'pet', e ->> 'pet', 'service', e ->> 'service',
                 'start', p ->> 'start', 'answers', e ->> 'answers', 'lastGroom', e ->> 'lastGroom', 'dontWant', e ->> 'dontWant',
                 'notes', case when gi = 1 then p ->> 'notes' end, 'earlier', p ->> 'earlier',
                 'feesOk', p ->> 'feesOk', 'timingOk', p ->> 'timingOk',
                 'flagged', case when ask then 'true' end, 'acknowledged', case when ask then 'true' end,
                 'flagText', case when ask then left(concat_ws('; ', 'Household booking: whole visit waits for approval', why, e ->> 'flagText'), 500) end));
          if not coalesce((r ->> 'ok')::boolean, false) then
            raise exception using message = 'HH:' || r::text;
          end if;
          select a.id, a.ends_at into appt, ends from public.appointments a
           where a.client_id = c.id and a.starts_at = starts and a.source = 'client' and not (a.id = any (visits))
           order by a.created_at desc limit 1;
          statuses := statuses || (r ->> 'status');
          if r ->> 'estimate' is null then any_held := true; else total := total + (r ->> 'estimate')::numeric; end if;
          fees := coalesce(fees, (r ->> 'fees')::numeric);
          if gi > 1 then
            -- Fees owing go on the first visit only (site_book noted them on each).
            update public.appointments set notes = nullif(concat_ws(E'\n',
                     nullif(regexp_replace(coalesce(notes, ''), '(^|\n)Agreed online: [^\n]* goes on this visit', '', 'g'), ''),
                     'Same trip as ' || first_names || ' (household booking: one drop-off)'), '')
             where id = appt;
            update public.requests set details = details - 'fees_owing' where appointment_id = appt;
          end if;
        else
          -- Another pet for the same groomer: on the same visit, right after.
          select * into svc from public.services where id = (e ->> 'service')::uuid;
          pick := private.program_pick(pet.id, svc.id, d);
          if pick is not null and (pick ->> 'service')::uuid <> svc.id then select * into svc from public.services where id = (pick ->> 'service')::uuid; end if;
          late := private.days_late_for(pet.id, d);
          if pick is null and pet.estimate_hold is null and svc.category in ('groom', 'bath_tidy') and late >= 8
             and (p ->> 'timingOk') is distinct from 'true' then
            raise exception using message = 'HH:' || jsonb_build_object('ok', false, 'error', 'timing', 'pet', pet.name,
              'timing', case when late > 28 then 'Reset' else 'Catch-up' end)::text;
          end if;
          price := private.service_price(pet.id, svc.id, d, late);
          mins := svc.planned_minutes;
          insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes)
          values (appt, pet.id, svc.id, svc.name, price, mins,
                  case when pick is null and late between 8 and 28 then 'Catch-up' when pick is null and late > 28 then 'Reset' end);
          if private.site_clean(e ->> 'dontWant') is not null then
            insert into public.pet_care_notes (pet_id, appointment_id, kind, body)
            values (pet.id, appt, 'owner_does_not_want', left(private.site_clean(e ->> 'dontWant'), 500));
          end if;
          ends := ends + make_interval(mins => mins);
          for x in select staff_id from public.appointment_staff where appointment_id = appt loop
            perform private.check_slot(x, starts, ends, coalesce((select category from public.services where id = (e ->> 'service')::uuid), 'groom'),
                                       pet.species = 'cat', appt);
          end loop;
          update public.appointments set ends_at = ends,
                 notes = nullif(concat_ws(E'\n', notes, case when private.site_clean(e ->> 'answers') is not null
                                                          then 'Online answers (' || pet.name || '): ' || left(private.site_clean(e ->> 'answers'), 800) end), '')
           where id = appt;
          if pet.estimate_hold is not null then any_held := true; else total := total + coalesce(price, 0); end if;
        end if;
      end loop;
      visits := visits || appt;
      if gi = 1 then first_names := array_to_string(names, ' and '); end if;
      -- The request the groomer sees names every pet on this visit.
      update public.requests set details = details || jsonb_build_object(
               'pet', (select string_agg(distinct pt.name, ' and ') from public.appointment_items i join public.pets pt on pt.id = i.pet_id where i.appointment_id = appt),
               'service', (select string_agg(i.description, ' + ' order by i.created_at) from public.appointment_items i where i.appointment_id = appt),
               'household', true)
       where appointment_id = appt;
    end loop;
  exception when others then
    if sqlerrm like 'HH:%' then return substr(sqlerrm, 4)::jsonb; end if;
    return jsonb_build_object('ok', false, 'error', 'taken');
  end;

  return jsonb_build_object('ok', true,
    'status', case when 'requested' = any (statuses) then 'requested' else 'booked' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pets', array_to_string(names, ', '), 'visits', cardinality(visits),
    'estimate', case when not any_held then total end, 'fees', fees);
end;
$$;
revoke all on function public.site_book_household(jsonb) from public;
grant execute on function public.site_book_household(jsonb) to anon, authenticated;

revoke all on function private.household_problem(public.clients, jsonb), private.household_lead(uuid, uuid),
  private.household_starts(jsonb, date) from public, anon, authenticated;
