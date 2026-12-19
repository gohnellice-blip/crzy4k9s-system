-- Care Within Reach go-live check (Dec 19): cats are strictly Shauntra's (Ellice's ruling, Dec 19).
--   * An open time offered to the list (or a late-cancelled program visit) is only texted to a pet that groomer
--     grooms: a cat only on a groomer who does full cat grooms (Shauntra), never on Ellice's time for "Any pet".
--   * Marking a cat's visit as a program visit, or moving a cat to Monthly Care Within Reach, with a groomer who
--     doesn't do full cat grooms asks first (a warning staff can pass, like the other program limits).
-- Who grooms what comes from service_staff (the same table booking uses). A groomer with no rows there is not
-- restricted. Nothing here changes a price, a fee, a text, or a setting. Safe to run twice.

create or replace function private.care_groomer_takes(p_staff uuid, p_pet uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when p_staff is null or p.id is null then true
    when not exists (select 1 from public.service_staff x where x.staff_id = p_staff) then true
    else exists (select 1 from public.service_staff x join public.services s on s.id = x.service_id
                  where x.staff_id = p_staff and x.pet_species = p.species and s.active
                    and coalesce(x.role, 'lead') <> 'assist' and not coalesce(s.is_nail_service, false))
      or (p.species = 'dog' and st.easy_dogs_max_lb is not null and coalesce(p.weight_lbs, 999) <= st.easy_dogs_max_lb)
  end
  from (select 1) one
  left join public.pets p on p.id = p_pet
  left join public.staff st on st.id = p_staff;
$$;
revoke all on function private.care_groomer_takes(uuid, uuid) from public, anon, authenticated;

create or replace function private.care_offer_slot(p_staff uuid, p_start timestamptz, p_end timestamptz, p_species text,
                                                   p_appointment uuid default null, p_skip_member uuid default null, p_skip_client uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); nxt public.care_members; hrs numeric; stop_h numeric; by_t timestamptz; new_id uuid;
        words text; loc timestamp; by_loc timestamp; today date := (now() at time zone 'America/Toronto')::date; pet_name text;
begin
  if p_staff is null or p_start is null or p_end is null or p_end <= p_start then return null; end if;
  stop_h := coalesce((s ->> 'offer_stop_hours')::numeric, 12);
  if p_start <= now() + make_interval(mins => (stop_h * 60)::int) then return null; end if;
  if exists (select 1 from public.care_offers o where o.staff_id = p_staff and o.slot_start = p_start and o.status in ('offered', 'accepted')) then return null; end if;
  if (select count(*) from public.care_offers o where o.staff_id = p_staff and o.slot_start = p_start) >= coalesce((s ->> 'offer_max')::int, 5) then return null; end if;
  -- The time must still be free for that groomer.
  if exists (select 1 from public.appointments b join public.appointment_staff x on x.appointment_id = b.id
              where x.staff_id = p_staff and b.status = 'booked' and b.starts_at < p_end and b.ends_at > p_start) then return null; end if;
  select m.* into nxt from public.care_members m join public.pets p on p.id = m.pet_id join public.clients c on c.id = m.client_id
   where m.status = 'waiting' and m.id is distinct from p_skip_member and m.client_id is distinct from p_skip_client
     and (p_species is null or p.species = p_species) and p.status = 'active'
     and private.care_groomer_takes(p_staff, p.id)
     and c.status = 'active' and c.blocked_at is null and c.text_consent
     and not exists (select 1 from public.care_offers o where o.member_id = m.id
                      and ((o.staff_id = p_staff and o.slot_start = p_start) or o.status in ('offered', 'accepted')))
     and not exists (select 1 from public.care_visits cv join public.appointments b on b.id = cv.appointment_id
                      where cv.member_id = m.id and b.status = 'booked' and b.starts_at > now())
   order by private.care_need_rank(m.need), m.listed_at limit 1;
  if nxt.id is null then return null; end if;
  hrs := coalesce((s ->> 'offer_reply_hours')::numeric, 3);
  by_t := least(private.text_time(now()) + make_interval(mins => (hrs * 60)::int),
                p_start - make_interval(mins => (stop_h * 60)::int));
  insert into public.care_offers (member_id, appointment_id, staff_id, slot_start, slot_end, reply_by, species)
  values (nxt.id, p_appointment, p_staff, p_start, p_end, by_t, p_species) returning id into new_id;
  select name into pet_name from public.pets where id = nxt.pet_id;
  loc := p_start at time zone 'America/Toronto';
  by_loc := by_t at time zone 'America/Toronto';
  words := pet_name || ' on ' || trim(to_char(loc, 'FMDay, FMMonth FMDD')) || ' at ' || lower(trim(to_char(loc, 'FMHH12:MI AM')))
        || '. Reply YES by ' || lower(trim(to_char(by_loc, 'FMHH12:MI AM')))
        || case when by_loc::date = today then ' today' when by_loc::date = today + 1 then ' tomorrow'
                else ' on ' || trim(to_char(by_loc, 'FMDay')) end || ' to take it.';
  perform private.queue_text('care_offer', null, nxt.client_id, now(), words);
  return new_id;
end;
$$;
revoke all on function private.care_offer_slot(uuid, timestamptz, timestamptz, text, uuid, uuid, uuid) from public, anon, authenticated;

create or replace function public.staff_care_action(p_member uuid, p_action text, p_text text default null, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.care_members; s jsonb := private.care_settings(); cap int; n int; t text := nullif(btrim(coalesce(p_text, '')), '');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into m from public.care_members where id = p_member for update;
  if m.id is null then raise exception 'care_member' using hint = 'That pet isn''t in the program.'; end if;
  if p_action = 'decline' then
    update public.care_members set status = 'declined', ended_reason = left(coalesce(t, 'Declined'), 300), ended_at = now(), updated_at = now() where id = m.id;
  elsif p_action = 'end' then
    update public.care_members set status = 'ended', ended_reason = left(coalesce(t, 'Ended by staff'), 300), ended_at = now(), updated_at = now() where id = m.id;
  elsif p_action in ('waiting', 'ongoing', 'served') then
    if m.status in ('ended', 'declined')
       and exists (select 1 from public.care_members x where x.pet_id = m.pet_id and x.id <> m.id and x.status not in ('ended', 'declined')) then
      raise exception 'care_already' using hint = 'This pet is already in the program.';
    end if;
    if p_action = 'ongoing' and m.status <> 'ongoing' and not p_override then
      cap := coalesce((s ->> 'ongoing_cap')::int, 6);
      select count(*) into n from public.care_members x where x.status = 'ongoing' and x.staff_id is not distinct from m.staff_id;
      if m.staff_id is not null and n >= cap then
        raise exception 'care_ongoing_full' using hint = 'That groomer already has ' || n || ' ongoing pets (the limit is ' || cap || ').';
      end if;
    end if;
    if p_action = 'ongoing' and m.status <> 'ongoing' and not p_override and not private.care_groomer_takes(m.staff_id, m.pet_id) then
      raise exception 'care_cat_groomer' using hint = 'The groomer picked for this pet doesn''t do full grooms for this kind of pet (cats in the program are Shauntra''s).';
    end if;
    update public.care_members set status = p_action, ended_reason = null, ended_at = null, updated_at = now(),
           misses = case when m.status in ('ended', 'declined') then 0 else misses end where id = m.id;
  elsif p_action = 'bottom' then
    update public.care_members set listed_at = now(), updated_at = now() where id = m.id;
  elsif p_action = 'forgive' then
    update public.care_members set misses = greatest(misses - 1, 0), updated_at = now() where id = m.id;
  elsif p_action = 'reviewed' then
    update public.care_members set review_on = (now() at time zone 'America/Toronto')::date + 365, updated_at = now() where id = m.id;
  elsif p_action = 'consent' then
    if t is null then raise exception 'care_consent_name' using hint = 'Type the name of the person who signed.'; end if;
    update public.care_members set consent_at = now(), consent_name = left(t, 120), consent_by = (select auth.uid()), updated_at = now() where id = m.id;
  elsif p_action = 'consent_off' then
    update public.care_members set consent_at = null, consent_name = null, consent_by = null, updated_at = now() where id = m.id;
  else
    raise exception 'care_action';
  end if;
  return (select to_jsonb(x) from public.care_members x where x.id = m.id);
end;
$$;
revoke all on function public.staff_care_action(uuid, text, text, boolean) from public, anon;
grant execute on function public.staff_care_action(uuid, text, text, boolean) to authenticated;

create or replace function public.staff_care_tag(p_appointment uuid, p_member uuid, p_kind text, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; m public.care_members; s jsonb := private.care_settings(); st uuid; n int; cap int;
        d date;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_kind not in ('reset', 'maintenance', 'full') then raise exception 'care_kind' using hint = 'Pick the kind of visit.'; end if;
  select * into a from public.appointments where id = p_appointment;
  select * into m from public.care_members where id = p_member;
  if a.id is null or m.id is null or a.client_id <> m.client_id then
    raise exception 'care_member' using hint = 'That pet isn''t in the program for this client.';
  end if;
  if a.status <> 'booked' then raise exception 'care_not_booked' using hint = 'Only a booked visit can be marked.'; end if;
  if m.status in ('ended', 'declined') then
    raise exception 'care_closed' using hint = 'This pet is no longer in the program. Put them back on the list first.';
  end if;
  select x.staff_id into st from public.appointment_staff x where x.appointment_id = a.id order by x.staff_id limit 1;
  d := (a.starts_at at time zone 'America/Toronto')::date;
  if not p_override and not private.care_groomer_takes(st, m.pet_id) then
    raise exception 'care_cat_groomer' using hint = 'This visit is booked with a groomer who doesn''t do full grooms for this kind of pet (cats in the program are Shauntra''s).';
  end if;
  if not p_override then
    if p_kind in ('reset', 'full') then
      cap := coalesce((s ->> 'spots_per_groomer')::int, 2);
      n := private.care_spots_used(st, d, a.id);
      if n >= cap then
        raise exception 'care_spots_full' using hint = 'That groomer''s ' || cap || ' spots for ' || trim(to_char(d, 'FMMonth')) || ' are taken.';
      end if;
    end if;
    if p_kind = 'full' then
      cap := coalesce((s ->> 'fulls_per_year')::int, 2);
      select count(*) into n from public.care_visits v join public.appointments x on x.id = v.appointment_id
       where v.member_id = m.id and v.kind = 'full' and x.status in ('booked', 'done') and x.id <> a.id
         and x.starts_at > a.starts_at - interval '12 months';
      if n >= cap then
        raise exception 'care_fulls_used' using hint = 'This pet has had ' || n || ' full grooms through the program in 12 months (the limit is ' || cap || ').';
      end if;
    end if;
  end if;
  insert into public.care_visits (appointment_id, member_id, kind, staff_id, created_by)
  values (a.id, m.id, p_kind, st, (select auth.uid()))
  on conflict (appointment_id) do update set member_id = excluded.member_id, kind = excluded.kind, staff_id = excluded.staff_id;
  update public.care_offers set status = 'closed', answered_at = coalesce(answered_at, now())
   where member_id = m.id and status = 'accepted';
  return jsonb_build_object('ok', true, 'consent', m.consent_at is not null);
end;
$$;
revoke all on function public.staff_care_tag(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.staff_care_tag(uuid, uuid, text, boolean) to authenticated;
