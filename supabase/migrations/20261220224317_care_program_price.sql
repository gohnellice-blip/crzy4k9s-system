-- Fable break-it test, part 2 (Dec 20): monthly Care Within Reach visits booked for the year, and spots taken by
-- text, were quoted at the menu price ($25 Touch-Up), while Cash out charges the program price ($10 monthly, or the
-- family's pick for a Care Day visit). The menu price fed the estimate the client sees when moving, and every
-- short-notice fee. Now the visit is quoted at the program price when it's booked: the same price Cash out uses
-- (staff_care_for). Kept-price and program-price triggers skip these inserts (crzy.care_price), as they do for
-- next year's schedule. No program visits exist on live yet (checked Dec 20), so nothing to correct.

create or replace function private.care_price(p_member uuid, p_kind text)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when p_kind = 'maintenance' then coalesce((private.care_settings() ->> 'maintenance_fee')::numeric, m.pick, 0)
              else coalesce(m.pick, 0) end
    from public.care_members m where m.id = p_member;
$$;
revoke all on function private.care_price(uuid, text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.apply_kept_price()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare starts timestamptz; kept_kind text;
begin
  -- Next year's schedule sets its own on-schedule price while publishing (Dec 20).
  if coalesce(current_setting('crzy.year_publish', true), '') = 'on' then return new; end if;
  -- Care Within Reach visits carry the program price, set when they're booked (Dec 20).
  if coalesce(current_setting('crzy.care_price', true), '') = 'on' then return new; end if;
  if new.service_id is null or new.pet_id is null then return new; end if;
  select category into kept_kind from public.services where id = new.service_id;
  if kept_kind not in ('groom', 'bath_tidy')
     or not exists (select 1 from public.pet_kept_prices where pet_id = new.pet_id and kind = kept_kind) then
    return new;
  end if;
  select starts_at into starts from public.appointments where id = new.appointment_id;
  new.quoted_price := private.price_for(new.pet_id, new.service_id,
                        coalesce(private.days_late_for(new.pet_id, private.local_date(starts)), 0));
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.apply_program_price()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare fam text; pick jsonb; old_name text; day date;
begin
  -- Next year's schedule sets its own on-schedule price while publishing (Dec 20).
  if coalesce(current_setting('crzy.year_publish', true), '') = 'on' then return new; end if;
  -- Care Within Reach visits carry the program price, set when they're booked (Dec 20).
  if coalesce(current_setting('crzy.care_price', true), '') = 'on' then return new; end if;
  if tg_op = 'UPDATE' and new.service_id is not distinct from old.service_id then
    -- Staff typed a different price: keep it, and never re-price it automatically.
    if new.quoted_price is distinct from old.quoted_price and old.price_rule in ('program', 'regular', 'grace')
       and coalesce(current_setting('crzy.program_reprice', true), '') <> '1' then
      new.price_rule := 'staff';
    end if;
    return new;
  end if;
  if new.service_id is null or new.pet_id is null or new.perk is not null then new.price_rule := null; return new; end if;
  select program_family, name into fam, old_name from public.services where id = new.service_id;
  if fam is null then new.price_rule := null; return new; end if;
  -- DaySmart imports and past visits keep the price they came with (no real client's price changes).
  if exists (select 1 from public.appointments a where a.id = new.appointment_id
              and (a.source = 'daysmart' or a.status not in ('booked', 'requested'))) then
    new.price_rule := null; return new;
  end if;
  select private.local_date(starts_at) into day from public.appointments where id = new.appointment_id;
  pick := private.program_pick(new.pet_id, new.service_id, coalesce(day, private.local_date(now())));
  if (pick ->> 'service')::uuid <> new.service_id then
    if new.description is null or new.description = old_name then new.description := pick ->> 'name'; end if;
    new.service_id := (pick ->> 'service')::uuid;
  end if;
  new.quoted_price := (pick ->> 'price')::numeric;
  new.price_rule := pick ->> 'rule';
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.care_book(p_offer uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o public.care_offers; m public.care_members; pet public.pets; svc public.services; ends timestamptz; appt uuid; mins int;
begin
  select * into o from public.care_offers where id = p_offer;
  select * into m from public.care_members where id = o.member_id;
  select * into pet from public.pets where id = m.pet_id and status = 'active';
  select * into svc from public.services where id = m.service_id and active;
  if o.id is null or o.staff_id is null or pet.id is null then return null; end if;
  if svc.id is not null and svc.species <> 'any' and svc.species <> pet.species then svc := null; end if;
  if private.rabies_stop_on() and private.rabies_state(pet.id, private.local_date(o.slot_start)) in ('missing', 'not_vaccinated') then return null; end if;
  mins := case when svc.id is null then greatest(15, (extract(epoch from (o.slot_end - o.slot_start)) / 60)::int) else svc.planned_minutes end;
  ends := o.slot_start + make_interval(mins => mins);
  -- Staff offered this exact time (or it was a booked program visit), so the day-shape rules were theirs to pass,
  -- as with "Book anyway". Time off and two visits at once for one groomer are still refused.
  if exists (select 1 from public.time_off t where t.staff_id = o.staff_id and t.starts_at < ends and t.ends_at > o.slot_start) then
    return null;
  end if;
  perform set_config('crzy.care_price', 'on', true);
  begin
    insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
    values (pet.client_id, o.slot_start, ends, 'booked', 'client', 'Care Within Reach: took an offered spot by text')
    returning id into appt;
    insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
    values (appt, pet.id, svc.id, coalesce(svc.name, 'Care Within Reach visit'),
            private.care_price(m.id, 'reset'), mins);
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, o.staff_id);
    insert into public.care_visits (appointment_id, member_id, kind, staff_id) values (appt, m.id, 'reset', o.staff_id);
  exception when others then
    perform set_config('crzy.care_price', '', true);
    return null;
  end;
  perform set_config('crzy.care_price', '', true);
  update public.care_offers set booked_appointment = appt where id = o.id;
  return appt;
end;
$function$;

CREATE OR REPLACE FUNCTION public.staff_care_year_book(p_member uuid, p_staff uuid, p_service uuid, p_first timestamp with time zone, p_override boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.care_members; svc public.services; v jsonb; t timestamptz; appt uuid; booked int := 0;
        skipped jsonb := '[]'::jsonb; price numeric;
begin
  m := private.care_year_check(p_member, p_staff, p_service, p_first, p_override);
  select * into svc from public.services where id = p_service;
  price := private.care_price(m.id, 'maintenance');
  perform set_config('crzy.care_price', 'on', true);
  for v in select x from jsonb_array_elements(private.care_year_plan(m.id, p_staff, p_service, p_first)) x loop
    t := nullif(v ->> 'start', '')::timestamptz;
    if t is null then skipped := skipped || jsonb_build_array(v -> 'want'); continue; end if;
    insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
    values (m.client_id, t, t + make_interval(mins => svc.planned_minutes), 'booked', 'staff', 'Monthly Care Within Reach (booked for the year)')
    returning id into appt;
    insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
    values (appt, m.pet_id, svc.id, svc.name, price, svc.planned_minutes);
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, p_staff);
    insert into public.care_visits (appointment_id, member_id, kind, staff_id, created_by)
    values (appt, m.id, 'maintenance', p_staff, (select auth.uid()));
    booked := booked + 1;
  end loop;
  if m.staff_id is distinct from p_staff then
    update public.care_members set staff_id = p_staff, updated_at = now() where id = m.id;
  end if;
  perform set_config('crzy.care_price', '', true);
  return jsonb_build_object('booked', booked, 'skipped', skipped);
end;
$function$;
