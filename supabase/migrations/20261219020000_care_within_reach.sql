-- Care Within Reach (SH-18 step 2, Dec 19): the staff side of the goodwill program. Ellice's decisions, Dec 18:
--   * A waiting list ordered by the pet's need (urgent, overdue, maintenance), then by the date they joined it.
--   * Reset visits: a set number of spots a month for each groomer. Ongoing: nails, eyes and ears every 4 weeks at a
--     set fee, a full groom only when staff say so, a set number a year. Every limit is a warning staff can pass.
--   * A missed visit (no-show, or a cancel or move with under 48 hours' notice) is counted by itself: the first
--     sends them to the bottom of the list, the second ends the program for them. Staff can undo either.
--   * A late cancel offers the spot to the next pet on the list by text, by itself (switched OFF here until the
--     wording is approved). YES holds the spot for staff to book; no answer in time passes it to the next one.
-- Nothing here changes a price, a fee, a booking rule, or what Cash out records (that is 20261218009000).
-- Safe to run twice.

-- 1. Settings (kept if already there).
insert into public.app_settings (key, value) values ('care_program', jsonb_build_object(
  'name', 'Care Within Reach', 'spots_per_groomer', 2, 'ongoing_cap', 6, 'fulls_per_year', 2, 'miss_limit', 2,
  'maintenance_fee', 10, 'picks', jsonb_build_object('nails', jsonb_build_array(0, 10, 20),
    'small', jsonb_build_array(0, 25, 50), 'large', jsonb_build_array(0, 40, 75)),
  'care_day', jsonb_build_object('week', 2, 'weekday', 3, 'from', '09:00', 'to', '13:00'),
  'auto_offer', false, 'offer_reply_hours', 3, 'offer_stop_hours', 12, 'offer_max', 5, 'pause_months', 3))
on conflict (key) do nothing;

-- The offer texts (added only if missing; nothing sends while auto_offer is off).
update public.app_settings set value = value
  || case when value ? 'care_offer' then '{}'::jsonb else jsonb_build_object('care_offer',
       'Hi {first}! A Care Within Reach spot has opened for {message}Want it? Reply YES and we''ll set it up, or NO to stay on the list. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_offer_yes' then '{}'::jsonb else jsonb_build_object('care_offer_yes',
       'Wonderful, {first}! We''re holding that spot for you and will confirm the details shortly. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_offer_gone' then '{}'::jsonb else jsonb_build_object('care_offer_gone',
       'Thanks {first}! That spot has already gone to the next pet on the list. You keep your place, and we''ll text when another opens. - Crzy4k9s & Cats 2') end
 where key = 'text_templates';

create or replace function private.care_settings()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select value from public.app_settings where key = 'care_program'), '{}'::jsonb);
$$;
revoke all on function private.care_settings() from public, anon, authenticated;

-- 2. Tables
create table if not exists public.care_members (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.clients (id) on delete cascade,
  pet_id uuid not null references public.pets (id) on delete cascade,
  need text not null default 'overdue' check (need in ('urgent', 'overdue', 'maintenance')),
  status text not null default 'waiting' check (status in ('waiting', 'served', 'ongoing', 'ended', 'declined')),
  pick numeric(8, 2) not null default 0 check (pick >= 0),
  staff_id uuid references public.staff (id) on delete set null,
  referred_by text check (referred_by is null or length(referred_by) <= 120),
  note text check (note is null or length(note) <= 600),
  misses int not null default 0 check (misses >= 0),
  listed_at timestamptz not null default now(),
  review_on date not null default ((now() at time zone 'America/Toronto')::date + 365),
  consent_at timestamptz,
  consent_name text check (consent_name is null or length(consent_name) <= 120),
  consent_by uuid references public.staff (id) on delete set null,
  ended_reason text,
  ended_at timestamptz,
  created_by uuid references public.staff (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists care_members_one_per_pet on public.care_members (pet_id) where status not in ('ended', 'declined');
create index if not exists care_members_client_idx on public.care_members (client_id);

create table if not exists public.care_visits (
  appointment_id uuid primary key references public.appointments (id) on delete cascade,
  member_id uuid not null references public.care_members (id) on delete cascade,
  kind text not null check (kind in ('reset', 'maintenance', 'full')),
  staff_id uuid references public.staff (id) on delete set null,
  miss_counted boolean not null default false,
  created_by uuid references public.staff (id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists care_visits_member_idx on public.care_visits (member_id);

create table if not exists public.care_offers (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.care_members (id) on delete cascade,
  appointment_id uuid references public.appointments (id) on delete set null,
  staff_id uuid references public.staff (id) on delete set null,
  slot_start timestamptz not null,
  slot_end timestamptz not null,
  status text not null default 'offered' check (status in ('offered', 'accepted', 'declined', 'expired', 'closed')),
  offered_at timestamptz not null default now(),
  reply_by timestamptz not null,
  answered_at timestamptz
);
create index if not exists care_offers_member_idx on public.care_offers (member_id, status);
create index if not exists care_offers_appt_idx on public.care_offers (appointment_id);

alter table public.care_members enable row level security;
alter table public.care_visits enable row level security;
alter table public.care_offers enable row level security;
revoke all on table public.care_members, public.care_visits, public.care_offers from anon;
drop policy if exists "staff: read" on public.care_members;
drop policy if exists "staff: read" on public.care_visits;
drop policy if exists "staff: read" on public.care_offers;
create policy "staff: read" on public.care_members for select to authenticated using ((select private.is_staff()));
create policy "staff: read" on public.care_visits for select to authenticated using ((select private.is_staff()));
create policy "staff: read" on public.care_offers for select to authenticated using ((select private.is_staff()));

-- 3. Small helpers
-- The Care Day in a month: the Nth given weekday (settings; 2nd Wednesday unless changed). p_month = any day in it.
create or replace function private.care_day(p_month date)
returns date language sql stable security definer set search_path = '' as $$
  with s as (select coalesce((private.care_settings() #>> '{care_day,week}')::int, 2) as wk,
                    coalesce((private.care_settings() #>> '{care_day,weekday}')::int, 3) as wd),
       f as (select date_trunc('month', p_month)::date as first from s)
  select (f.first + ((7 + s.wd - extract(dow from f.first)::int) % 7) + (s.wk - 1) * 7)::date from s, f;
$$;
revoke all on function private.care_day(date) from public, anon, authenticated;

-- Spots used by one groomer in the month of p_day: Reset and full-groom care visits still booked or done.
create or replace function private.care_spots_used(p_staff uuid, p_day date, p_skip uuid default null)
returns int language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.care_visits v join public.appointments a on a.id = v.appointment_id
   where v.staff_id is not distinct from p_staff and v.kind in ('reset', 'full') and a.status in ('booked', 'done')
     and v.appointment_id is distinct from p_skip
     and date_trunc('month', (a.starts_at at time zone 'America/Toronto')) = date_trunc('month', p_day::timestamp);
$$;
revoke all on function private.care_spots_used(uuid, date, uuid) from public, anon, authenticated;

create or replace function private.care_need_rank(p_need text)
returns int language sql immutable set search_path = '' as $$
  select case p_need when 'urgent' then 0 when 'overdue' then 1 else 2 end;
$$;
revoke all on function private.care_need_rank(text) from public, anon, authenticated;

-- 4. The staff screen: everything on one read.
create or replace function public.staff_care_board()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); today date := (now() at time zone 'America/Toronto')::date;
        d1 date; d2 date; res jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  d1 := private.care_day(today);
  if d1 < today then d1 := private.care_day((date_trunc('month', today) + interval '1 month')::date); end if;
  d2 := private.care_day((date_trunc('month', d1) + interval '1 month')::date);
  with m as (
    select cm.*, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) as client, p.name as pet, p.species, p.weight_lbs,
           st.display_name as groomer,
           (select count(*) from public.pet_uploads u where u.pet_id = cm.pet_id and u.kind = 'photo') as photos,
           (select jsonb_build_object('id', a.id, 'starts_at', a.starts_at, 'kind', v.kind)
              from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'booked' and a.starts_at > now() - interval '12 hours'
             order by a.starts_at limit 1) as next_visit,
           (select max(a.starts_at) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'done') as last_visit,
           (select count(*) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and v.kind = 'full' and a.status in ('booked', 'done')
               and a.starts_at > now() - interval '12 months') as fulls
      from public.care_members cm join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
      left join public.staff st on st.id = cm.staff_id
  ), j as (
    select m.status, m.need, m.listed_at, m.ended_at, jsonb_build_object('id', m.id, 'client_id', m.client_id, 'client', m.client,
      'pet_id', m.pet_id, 'pet', m.pet, 'species', m.species, 'weight_lbs', m.weight_lbs, 'need', m.need, 'status', m.status,
      'pick', m.pick, 'staff_id', m.staff_id, 'groomer', m.groomer, 'referred_by', m.referred_by, 'note', m.note,
      'misses', m.misses, 'listed_at', m.listed_at, 'review_on', m.review_on, 'review_due', m.review_on <= today,
      'consent_at', m.consent_at, 'consent_name', m.consent_name, 'photos', m.photos, 'next_visit', m.next_visit,
      'last_visit', m.last_visit, 'fulls', m.fulls, 'ended_reason', m.ended_reason, 'ended_at', m.ended_at) as row
      from m
  )
  select jsonb_build_object(
    'settings', s,
    'care_days', jsonb_build_array(d1, d2),
    'spots', coalesce((select jsonb_agg(jsonb_build_object('staff_id', st.id, 'name', st.display_name,
                 'this', private.care_spots_used(st.id, d1), 'next', private.care_spots_used(st.id, d2),
                 'ongoing', (select count(*) from public.care_members x where x.status = 'ongoing' and x.staff_id = st.id))
                 order by st.display_name desc)
               from public.staff st where st.active and st.role not in ('reviewer', 'accountant')
                 and exists (select 1 from public.appointment_staff x where x.staff_id = st.id)), '[]'::jsonb),
    'waiting', coalesce((select jsonb_agg(row order by private.care_need_rank(need), listed_at) from j where status = 'waiting'), '[]'::jsonb),
    'ongoing', coalesce((select jsonb_agg(row order by row ->> 'client') from j where status = 'ongoing'), '[]'::jsonb),
    'served', coalesce((select jsonb_agg(row order by listed_at desc) from j where status = 'served'), '[]'::jsonb),
    'closed', coalesce((select jsonb_agg(row order by ended_at desc nulls last) from
                 (select * from j where status in ('ended', 'declined') order by ended_at desc nulls last limit 30) z), '[]'::jsonb),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'member_id', o.member_id, 'status', o.status,
                 'slot_start', o.slot_start, 'slot_end', o.slot_end, 'reply_by', o.reply_by, 'staff_id', o.staff_id,
                 'client_id', cm.client_id, 'pet_id', cm.pet_id, 'pet', p.name,
                 'client', btrim(c.first_name || ' ' || coalesce(c.last_name, ''))) order by o.slot_start)
               from public.care_offers o join public.care_members cm on cm.id = o.member_id
               join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
              where o.status in ('offered', 'accepted') and o.slot_start > now()), '[]'::jsonb))
    into res;
  return res;
end;
$$;
revoke all on function public.staff_care_board() from public, anon;
grant execute on function public.staff_care_board() to authenticated;

-- 5. Add a pet to the list, or change its details.
create or replace function public.staff_care_save(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare mid uuid := nullif(p ->> 'id', '')::uuid; v_client uuid; v_pet uuid := nullif(p ->> 'pet', '')::uuid;
        v_need text := coalesce(nullif(p ->> 'need', ''), 'overdue'); v_pick numeric := round(coalesce(nullif(p ->> 'pick', '')::numeric, 0), 2);
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if v_need not in ('urgent', 'overdue', 'maintenance') then raise exception 'care_need' using hint = 'Pick how urgent the pet''s need is.'; end if;
  if v_pick < 0 or v_pick > 500 then raise exception 'care_pick' using hint = 'Their pick must be $0 or more.'; end if;
  if mid is null then
    select client_id into v_client from public.pets where id = v_pet and merged_into is null;
    if v_client is null then raise exception 'care_pet' using hint = 'Pick the pet.'; end if;
    if exists (select 1 from public.care_members where pet_id = v_pet and status not in ('ended', 'declined')) then
      raise exception 'care_already' using hint = 'This pet is already in the program.';
    end if;
    insert into public.care_members (client_id, pet_id, need, pick, staff_id, referred_by, note, created_by)
    values (v_client, v_pet, v_need, v_pick, nullif(p ->> 'staff', '')::uuid, nullif(btrim(coalesce(p ->> 'referred_by', '')), ''),
            nullif(btrim(coalesce(p ->> 'note', '')), ''), (select auth.uid()))
    returning id into mid;
  else
    update public.care_members set need = v_need, pick = v_pick, staff_id = nullif(p ->> 'staff', '')::uuid,
           referred_by = nullif(btrim(coalesce(p ->> 'referred_by', '')), ''), note = nullif(btrim(coalesce(p ->> 'note', '')), ''),
           updated_at = now()
     where id = mid;
    if not found then raise exception 'care_member' using hint = 'That pet isn''t in the program.'; end if;
  end if;
  return mid;
end;
$$;
revoke all on function public.staff_care_save(jsonb) from public, anon;
grant execute on function public.staff_care_save(jsonb) to authenticated;

-- 6. Staff decisions on a member. Every limit can be passed with p_override (staff can always override).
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

-- 7. Mark a booked visit as a program visit (and take it off again). The limits are warnings staff can pass.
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

create or replace function public.staff_care_untag(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  delete from public.care_visits where appointment_id = p_appointment;
end;
$$;
revoke all on function public.staff_care_untag(uuid) from public, anon;
grant execute on function public.staff_care_untag(uuid) to authenticated;

-- What a visit screen needs: is this a program visit, which program pets this client has, and the price to put in
-- Cash out (the set maintenance fee, or their pick).
create or replace function public.staff_care_for(p_client uuid, p_appointment uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.care_settings();
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'pet_id', m.pet_id, 'pet', p.name, 'status', m.status,
                 'need', m.need, 'pick', m.pick, 'misses', m.misses, 'consent', m.consent_at is not null) order by p.name)
               from public.care_members m join public.pets p on p.id = m.pet_id
              where m.client_id = p_client and m.status not in ('ended', 'declined')), '[]'::jsonb),
    'visit', (select jsonb_build_object('member_id', v.member_id, 'kind', v.kind, 'pet', p.name, 'consent', m.consent_at is not null,
                 'price', case when v.kind = 'maintenance' then coalesce((s ->> 'maintenance_fee')::numeric, m.pick) else m.pick end)
                from public.care_visits v join public.care_members m on m.id = v.member_id join public.pets p on p.id = m.pet_id
               where v.appointment_id = p_appointment),
    'maintenance_fee', (s ->> 'maintenance_fee')::numeric);
end;
$$;
revoke all on function public.staff_care_for(uuid, uuid) from public, anon;
grant execute on function public.staff_care_for(uuid, uuid) to authenticated;

-- 8. Offering a freed spot to the next pet on the list.
create or replace function private.care_offer_next(p_appointment uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); a public.appointments; v public.care_visits; sp text; nxt public.care_members;
        hrs numeric; stop_h numeric; by_t timestamptz; new_id uuid; words text; loc timestamp; pet_name text;
begin
  if not coalesce((s ->> 'auto_offer')::boolean, false) then return null; end if;
  select * into a from public.appointments where id = p_appointment;
  select * into v from public.care_visits where appointment_id = p_appointment;
  if a.id is null or v.appointment_id is null or a.status <> 'cancelled' or v.kind = 'maintenance' then return null; end if;
  stop_h := coalesce((s ->> 'offer_stop_hours')::numeric, 12);
  if a.starts_at <= now() + make_interval(mins => (stop_h * 60)::int) then return null; end if;
  if exists (select 1 from public.care_offers o where o.appointment_id = a.id and o.status in ('offered', 'accepted', 'closed')) then return null; end if;
  if (select count(*) from public.care_offers o where o.appointment_id = a.id) >= coalesce((s ->> 'offer_max')::int, 5) then return null; end if;
  -- The time must still be free for that groomer.
  if exists (select 1 from public.appointments b join public.appointment_staff x on x.appointment_id = b.id
              where x.staff_id = v.staff_id and b.status = 'booked' and b.starts_at < a.ends_at and b.ends_at > a.starts_at) then return null; end if;
  select p.species into sp from public.care_members m join public.pets p on p.id = m.pet_id where m.id = v.member_id;
  select m.* into nxt from public.care_members m join public.pets p on p.id = m.pet_id join public.clients c on c.id = m.client_id
   where m.status = 'waiting' and m.id <> v.member_id and m.client_id <> a.client_id and p.species = sp and p.status = 'active'
     and c.status = 'active' and c.blocked_at is null and c.text_consent
     and not exists (select 1 from public.care_offers o where o.member_id = m.id and (o.appointment_id = a.id or o.status in ('offered', 'accepted')))
     and not exists (select 1 from public.care_visits cv join public.appointments b on b.id = cv.appointment_id
                      where cv.member_id = m.id and b.status = 'booked' and b.starts_at > now())
   order by private.care_need_rank(m.need), m.listed_at limit 1;
  if nxt.id is null then return null; end if;
  hrs := coalesce((s ->> 'offer_reply_hours')::numeric, 3);
  by_t := least(private.text_time(now()) + make_interval(mins => (hrs * 60)::int),
                a.starts_at - make_interval(mins => (stop_h * 60)::int));
  insert into public.care_offers (member_id, appointment_id, staff_id, slot_start, slot_end, reply_by)
  values (nxt.id, a.id, v.staff_id, a.starts_at, a.ends_at, by_t) returning id into new_id;
  select name into pet_name from public.pets where id = nxt.pet_id;
  loc := a.starts_at at time zone 'America/Toronto';
  words := pet_name || ' on ' || trim(to_char(loc, 'FMDay, FMMonth FMDD')) || ' at ' || lower(trim(to_char(loc, 'FMHH12:MI AM'))) || '.';
  perform private.queue_text('care_offer', null, nxt.client_id, now(), words);
  return new_id;
end;
$$;
revoke all on function private.care_offer_next(uuid) from public, anon, authenticated;

-- An answer to an offer. Returns 'accepted', 'declined', 'gone' (too late) or null (no offer to answer).
create or replace function private.care_offer_answer(p_client uuid, p_yes boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare o public.care_offers;
begin
  select o2.* into o from public.care_offers o2 join public.care_members m on m.id = o2.member_id
   where m.client_id = p_client and o2.status in ('offered', 'expired') and o2.offered_at > now() - interval '2 days'
   order by (o2.status = 'offered') desc, o2.offered_at desc limit 1 for update of o2;
  if o.id is null then return null; end if;
  if o.status = 'expired' or o.reply_by < now() or o.slot_start <= now() then
    if not p_yes then return null; end if;
    update public.care_offers set status = 'expired', answered_at = coalesce(answered_at, now()) where id = o.id and status = 'offered';
    return 'gone';
  end if;
  if p_yes then
    update public.care_offers set status = 'accepted', answered_at = now() where id = o.id;
    return 'accepted';
  end if;
  update public.care_offers set status = 'declined', answered_at = now() where id = o.id;
  perform private.care_offer_next(o.appointment_id);
  return 'declined';
end;
$$;
revoke all on function private.care_offer_answer(uuid, boolean) from public, anon, authenticated;

-- Every few minutes: an offer nobody answered in time passes to the next pet on the list.
create or replace function private.care_offers_tick()
returns int language plpgsql security definer set search_path = '' as $$
declare o record; n int := 0;
begin
  for o in select id, appointment_id from public.care_offers where status = 'offered' and reply_by < now() for update skip locked loop
    update public.care_offers set status = 'expired', answered_at = now() where id = o.id;
    perform private.care_offer_next(o.appointment_id);
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.care_offers_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'care-offers';
    perform cron.schedule('care-offers', '*/10 * * * *', 'select private.care_offers_tick();');
  end if;
end $$;

-- Staff: offer a freed spot by hand (same text, same rules), or close an offer.
create or replace function public.staff_care_offer(p_appointment uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if not coalesce((private.care_settings() ->> 'auto_offer')::boolean, false) then
    raise exception 'care_offers_off' using hint = 'Offer texts are switched off.';
  end if;
  new_id := private.care_offer_next(p_appointment);
  return jsonb_build_object('offered', new_id is not null, 'offer', new_id);
end;
$$;
revoke all on function public.staff_care_offer(uuid) from public, anon;
grant execute on function public.staff_care_offer(uuid) to authenticated;

create or replace function public.staff_care_offer_close(p_offer uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.care_offers set status = 'closed', answered_at = coalesce(answered_at, now()) where id = p_offer and status in ('offered', 'accepted');
end;
$$;
revoke all on function public.staff_care_offer_close(uuid) from public, anon;
grant execute on function public.staff_care_offer_close(uuid) to authenticated;

-- 9. Missed visits count by themselves; a finished Reset visit moves the pet off the waiting list.
create or replace function private.care_on_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.care_visits; m public.care_members; lim int := coalesce((private.care_settings() ->> 'miss_limit')::int, 2);
begin
  select * into v from public.care_visits where appointment_id = new.appointment_id;
  if v.appointment_id is null then return new; end if;
  select * into m from public.care_members where id = v.member_id for update;
  if new.kind = 'restored' then
    if v.miss_counted then
      update public.care_visits set miss_counted = false where appointment_id = v.appointment_id;
      update public.care_members set misses = greatest(misses - 1, 0), updated_at = now(),
             status = case when status = 'ended' and ended_reason like 'Missed %' then 'waiting' else status end,
             ended_reason = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_reason end,
             ended_at = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_at end
       where id = m.id;
    end if;
    return new;
  end if;
  if new.salon_asked or new.source = 'daysmart' then return new; end if;
  if (new.kind = 'no_show' or (new.kind in ('cancelled', 'moved') and coalesce(new.notice_hours, 999) < 48)) and not v.miss_counted then
    update public.care_visits set miss_counted = true where appointment_id = v.appointment_id;
    if m.misses + 1 >= lim then
      update public.care_members set misses = misses + 1, status = 'ended', ended_reason = 'Missed ' || (m.misses + 1) || ' visits',
             ended_at = now(), updated_at = now() where id = m.id and status not in ('ended', 'declined');
    else
      update public.care_members set misses = misses + 1, listed_at = now(), updated_at = now() where id = m.id;
    end if;
  end if;
  if new.kind = 'cancelled' and coalesce(new.notice_hours, 999) < 48 then
    begin
      perform private.care_offer_next(new.appointment_id);
    exception when others then null;   -- an offer hiccup must never stop a cancellation
    end;
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_change() from public, anon, authenticated;
drop trigger if exists visit_changes_care on public.visit_changes;
create trigger visit_changes_care after insert on public.visit_changes
  for each row execute function private.care_on_change();

create or replace function private.care_on_done()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'done' and old.status is distinct from 'done' then
    update public.care_members m set status = 'served', updated_at = now()
      from public.care_visits v
     where v.appointment_id = new.id and v.member_id = m.id and v.kind in ('reset', 'full') and m.status = 'waiting';
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_done() from public, anon, authenticated;
drop trigger if exists appointments_care_done on public.appointments;
create trigger appointments_care_done after update of status on public.appointments
  for each row execute function private.care_on_done();

-- 10. Replies to an offer. Same function as before (20261218043300 and later), plus the Care Within Reach block.
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text;
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select * into c from public.clients
   where v_phone is not null
     and (private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone))
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;
  via_alt := c.id is not null and private.e164(c.phone) is distinct from v_phone;
  -- Someone picking up for a client today: their reply goes to Shauntra and Ellice, nothing automatic.
  if c.id is null and v_phone is not null then
    select cl.* into c from public.messages m join public.clients cl on cl.id = m.client_id
     where m.phone = v_phone and m.template = 'ready_pickup' and m.created_at > now() - interval '3 days'
     order by m.created_at desc limit 1;
    pickup := c.id is not null;
  end if;
  cid := c.id;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;
  if pickup then return new_id; end if;
  -- STOP from the second number only stops texts to that number.
  if via_alt and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_alt_on = false where id = cid;
    update public.messages set status = 'cancelled', error = 'Second number replied STOP' where phone = v_phone and status = 'queued';
    return new_id;
  end if;
  -- A "texts only" second number: their replies come to Shauntra and Ellice, nothing automatic.
  if via_alt and coalesce(c.text_alt_access, 'full') = 'texts_only' then return new_id; end if;

  if cid is not null and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
    return new_id;
  elsif cid is not null and word in ('START', 'UNSTOP') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null;
    return new_id;
  end if;
  if c.text_stopped_at is not null then return new_id; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return new_id; end if;
  -- A phone "reaction" (e.g. 'Liked "…"', '👍 to "…"'): saved for us to see, no automatic reply.
  -- Except ❓ (a question): on their own text, we answer that text; on ours, they get a short "passed along".
  rx := btrim(regexp_replace(coalesce(p_body, ''), '[\u200B-\u200D\u2060\uFEFF]', '', 'g'));
  if rx ~* '^(\S{1,8}\s+to|liked|loved|laughed at|emphasi[sz]ed|disliked|questioned|reacted \S{1,8} to)\s+["“”'']' then
    if rx ~ '^(❓|❔|\?)\s+to\s' or rx ~* '^questioned\s' then
      quoted := btrim(coalesce(substring(rx from '["“”'']\s*(.*?)\s*["“”'']\s*$'), ''));
      if quoted <> '' and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'incoming' and m.id <> new_id
                                    and btrim(m.body) = quoted and m.created_at > now() - interval '2 days') then
        p_body := quoted;
        word := upper(quoted);
      else
        if not staffing then perform private.queue_reply('unclear', cid, v_phone, null, interval '3 hours'); end if;
        return new_id;
      end if;
    else
      return new_id;
    end if;
  end if;
  -- Shauntra or Ellice replied in the last 3 hours (Quo app or staff screen): the helper still answers questions
  -- (address, hours, times…), but never adds a text of its own ("hello", "passed along") while they're talking.
  staffing := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours');
  -- The client asked for a person (HUMAN): we've been told; the helper still answers what it can.
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  -- A new estimate waiting for their OK: YES approves it, NO passes it to us.
  if cid is not null and exists (select 1 from public.estimate_approvals e where e.client_id = cid and e.status = 'pending'
                                   and e.asked_at > now() - interval '2 days') then
    if word ~ '^(YES|Y|OK|OKAY|SURE|APPROVED?|SOUNDS GOOD|👍)[.!]*$' then
      nxt := private.estimate_answer(cid, true, 'Text YES from ' || v_phone);
      perform private.queue_reply('estimate_ok', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    elsif word ~ '^(NO|N|NOPE)[.!]*$' then
      nxt := private.estimate_answer(cid, false, 'Text NO from ' || v_phone);
      perform private.queue_reply('estimate_no', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    end if;
  end if;
  -- A Care Within Reach spot we offered: YES holds it for us to book, NO passes it to the next pet on the list.
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍|NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$' then
    care := private.care_offer_answer(cid, word !~ '^(NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$');
    if care = 'accepted' then
      perform private.queue_reply('care_offer_yes', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'gone' then
      perform private.queue_reply('care_offer_gone', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'declined' then
      return new_id;
    end if;
  end if;
  -- An earlier time we offered: YES moves them if it's still free (they get the "moved" text), otherwise "just taken".
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍)[.!]*$' then
    select * into eo from public.earlier_offers
     where client_id = cid and status = 'offered' and offered_at > now() - interval '2 days'
     order by offered_at desc limit 1;
    if found then
      if not private.earlier_accept(eo.id) then
        perform private.queue_reply('earlier_taken', cid, v_phone, eo.appointment_id, interval '10 minutes');
      end if;
      return new_id;
    end if;
  end if;
  if word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍') and nxt is not null
     and not exists (select 1 from public.text_sessions where phone = v_phone and kind = 'offer' and updated_at > now() - interval '3 hours') then
    perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour');
    return new_id;
  elsif cid is not null and word ~ '^(X|CANCEL|CHANGE|MOVE|RESCHEDULE)( (PLEASE|PLS|IT|MY APPOINTMENT|APPOINTMENT))?[.!]*$' then
    perform private.queue_reply('change', cid, v_phone, null, interval '1 hour');
    return new_id;
  end if;

  begin
    handled := private.text_helper(c, v_phone, p_body);
  exception when others then
    handled := false;   -- the helper must never lose a message
  end;
  if handled then return new_id; end if;
  if staffing then return new_id; end if;   -- they're talking with Shauntra or Ellice: no extra text

  -- Never leave a client hanging: the "hello" once in a while, otherwise a short "passed along" (max every 3 h).
  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif human then
    perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
  elsif private.is_open_at(now()) then
    if private.queue_reply('busy', cid, v_phone, null, interval '3 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  else
    if private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  end if;
  return new_id;
end;
$function$;
