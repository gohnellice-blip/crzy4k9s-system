-- Care Within Reach: confirm before the visit, and the family is always told (Ellice, Dec 19 evening: "they dont cancel
-- or confirm at 48 hrs? send text saying they missed, theyre bottom of schedule ... no changes should happen without
-- relative client(s) being made aware").
--
-- Plain English:
--   * A program visit counts as confirmed when they reply C (the usual "Confirmed" reply), when they took it by
--     replying YES to an offer, when it was booked less than the confirm time ahead, or when staff tap "Confirmed by phone".
--   * nudge_hours (60) before an unconfirmed program visit, one text asks them to reply C by the confirm time.
--   * At confirm_hours (48) with no answer, the visit is released: it counts as a missed visit, the spot can go to the
--     next pet (automatic offers, when on), and the miss text says so. Both times are settings, so her final choice
--     is a settings change. This part has its own switch (confirm_release), OFF until the system goes live.
--   * Every missed visit (no-show, cancel or move with under 48 hours' notice, or released) now gets her approved
--     miss text (B2, Dec 20). A second miss ends the place and the text lists the visits being cancelled (B3);
--     those visits are held 2 days so a Forgive can still save them, then cancelled quietly.
--   * A place staff end for another reason: visits cancelled now, quietly, with a to-do to phone the family.
--   * Forgive takes a reason (kept on file), puts a waiting pet back where it was on the list, and reopens a place
--     that ended on misses (as it was, inside the 2-day hold).
-- Texts go out only when texting is live, like every other text. Nothing here changes a price or a fee. Safe to run twice.

-- 1. Columns and settings
alter table public.care_visits add column if not exists confirmed_at timestamptz;
alter table public.care_visits add column if not exists confirmed_by uuid references public.staff (id) on delete set null;
alter table public.care_visits add column if not exists nudged_at timestamptz;
alter table public.care_visits add column if not exists released_at timestamptz;
alter table public.care_members add column if not exists listed_before_miss timestamptz;
-- A place that ends on misses keeps its booked visits for 2 days, so a Forgive can still save them.
alter table public.care_members add column if not exists hold_until timestamptz;
alter table public.care_members add column if not exists status_before_end text;

create table if not exists public.care_forgives (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.care_members (id) on delete cascade,
  reason text check (reason is null or length(reason) <= 300),
  by_staff uuid references public.staff (id) on delete set null,
  at timestamptz not null default now()
);
create index if not exists care_forgives_member_idx on public.care_forgives (member_id);
alter table public.care_forgives enable row level security;
revoke all on table public.care_forgives from anon;
drop policy if exists "staff: read" on public.care_forgives;
create policy "staff: read" on public.care_forgives for select to authenticated using ((select private.is_staff()));

update public.app_settings set value = value
  || case when value ? 'confirm_release' then '{}'::jsonb else '{"confirm_release": false}'::jsonb end
  || case when value ? 'confirm_hours' then '{}'::jsonb else '{"confirm_hours": 48}'::jsonb end
  || case when value ? 'nudge_hours' then '{}'::jsonb else '{"nudge_hours": 60}'::jsonb end
 where key = 'care_program';

-- 2. Two texts (added only if missing). {message} is filled in by the system. The miss text is her approved
--    wording (B2/B3, Dec 20): "We missed {pet} today. This counts as a missed visit, so {pet} moves to the bottom
--    of the Care Within Reach list." / "...place in the program has ended, and these visits are cancelled: {dates}."
--    plus "If an emergency or something outside your control got in the way, reply and tell us what happened and
--    we'll take a look." The nudge is awaiting her OK.
update public.app_settings set value = value
  || case when value ? 'care_confirm_nudge' then '{}'::jsonb else jsonb_build_object('care_confirm_nudge',
       'Hi {first}! Please reply C by {message}to confirm {pets}''s Care Within Reach visit on {day} at {time}. If we don''t hear back by then, the spot goes to the next pet waiting and it counts as a missed visit. Can''t make it? Reply and let us know. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_missed' then '{}'::jsonb else jsonb_build_object('care_missed',
       'Hi {first}! {message}If an emergency or something outside your control got in the way, reply and tell us what happened and we''ll take a look. - Crzy4k9s & Cats 2') end
 where key = 'text_templates';

-- 3. Counting a miss, in one place, with the text to the family. p_opening says what happened.
drop function if exists private.care_apply_miss(uuid);
create or replace function private.care_apply_miss(p_member uuid, p_opening text, p_appt uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.care_members; lim int := coalesce((private.care_settings() ->> 'miss_limit')::int, 2); pet_name text; dates text; said text;
begin
  select * into m from public.care_members where id = p_member for update;
  if m.id is null or m.status in ('ended', 'declined') then return; end if;
  select name into pet_name from public.pets where id = m.pet_id;
  if m.misses + 1 >= lim then
    update public.care_members set misses = misses + 1, status = 'ended', ended_reason = 'Missed ' || (m.misses + 1) || ' visits',
           ended_at = now(), updated_at = now() where id = m.id;
    select string_agg(trim(to_char(a.starts_at at time zone 'America/Toronto', 'Mon FMDD')), ', ' order by a.starts_at) into dates
      from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where v.member_id = m.id and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now();
    said := p_opening || ' This counts as a second missed visit, so ' || pet_name || '''s place in the program has ended'
            || case when dates is not null then ', and these visits are cancelled: ' || dates || '.' else '.' end;
  else
    update public.care_members set misses = misses + 1, listed_before_miss = coalesce(listed_before_miss, listed_at),
           listed_at = case when status = 'ongoing' then listed_at else now() end, updated_at = now() where id = m.id;
    said := p_opening || ' This counts as a missed visit, so '
            || case when m.status = 'ongoing' then 'one more missed visit would end ' || pet_name || '''s place in the program.'
                    else pet_name || ' moves to the bottom of the Care Within Reach list.' end;
  end if;
  perform private.queue_text('care_missed', p_appt, m.client_id, now(), said);
end;
$$;
revoke all on function private.care_apply_miss(uuid, text, uuid) from public, anon, authenticated;

-- 4. Missed visits count by themselves (same rules as 20261219020000), now with a text to the family.
create or replace function private.care_on_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v public.care_visits; m public.care_members; said text;
begin
  select * into v from public.care_visits where appointment_id = new.appointment_id;
  if v.appointment_id is null then return new; end if;
  select * into m from public.care_members where id = v.member_id for update;
  if new.kind = 'restored' then
    if v.miss_counted and v.released_at is null then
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
    select p.name into said from public.pets p where p.id = m.pet_id;
    perform private.care_apply_miss(m.id,
      case when new.kind = 'no_show' then 'We missed ' || said || ' today.'
           else said || '''s Care Within Reach visit on ' || trim(to_char(coalesce(new.old_starts_at, (select a.starts_at from public.appointments a where a.id = new.appointment_id)) at time zone 'America/Toronto', 'FMDay, Mon FMDD'))
                || ' was ' || case when new.kind = 'moved' then 'moved' else 'cancelled' end || ' with less than 48 hours'' notice.' end,
      v.appointment_id);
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

-- 5. A "Confirmed" reply (C) confirms a program visit.
create or replace function private.care_on_confirmed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.template = 'confirmed' and new.appointment_id is not null then
    update public.care_visits set confirmed_at = coalesce(confirmed_at, now()) where appointment_id = new.appointment_id;
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_confirmed() from public, anon, authenticated;
drop trigger if exists messages_care_confirmed on public.messages;
create trigger messages_care_confirmed after insert on public.messages
  for each row execute function private.care_on_confirmed();

-- Staff: confirmed by phone or in person (and take it back).
create or replace function public.staff_care_confirm(p_appointment uuid, p_on boolean default true)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.care_visits set confirmed_at = case when p_on then coalesce(confirmed_at, now()) end,
         confirmed_by = case when p_on then (select auth.uid()) end
   where appointment_id = p_appointment;
end;
$$;
revoke all on function public.staff_care_confirm(uuid, boolean) from public, anon;
grant execute on function public.staff_care_confirm(uuid, boolean) to authenticated;

-- 6. Every 10 minutes: ask, then release at 48 hours (only while the switch is on).
create or replace function private.care_confirm_tick()
returns int language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); hrs numeric; nudge numeric; r record; n int := 0; said text;
        old_nt text; by_loc timestamp; today date := (now() at time zone 'America/Toronto')::date;
begin
  -- Places that ended on misses: after the 2-day hold, cancel the visits booked ahead (the family was already told).
  for r in select id from public.care_members where status = 'ended' and hold_until is not null and hold_until <= now() for update skip locked loop
    perform private.care_cancel_ahead(r.id);
    update public.care_members set hold_until = null where id = r.id;
    n := n + 1;
  end loop;
  if not coalesce((s ->> 'confirm_release')::boolean, false) then return n; end if;
  hrs := coalesce((s ->> 'confirm_hours')::numeric, 48);
  nudge := coalesce((s ->> 'nudge_hours')::numeric, 60);
  for r in
    select v.appointment_id, v.member_id, v.nudged_at, v.kind, a.starts_at, a.client_id
      from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where a.status = 'booked' and v.confirmed_at is null and v.released_at is null
       and a.starts_at > now() and a.starts_at <= now() + make_interval(mins => (nudge * 60)::int)
       -- booked less than 48 hours ahead, or taken by replying YES to an offer: already confirmed
       and a.created_at < a.starts_at - make_interval(mins => (hrs * 60)::int)
       and not exists (select 1 from public.care_offers o where o.booked_appointment = a.id)
     for update of v skip locked
  loop
    if r.starts_at > now() + make_interval(mins => (hrs * 60)::int) then
      if r.nudged_at is null then
        by_loc := (r.starts_at - make_interval(mins => (hrs * 60)::int)) at time zone 'America/Toronto';
        perform private.queue_text('care_confirm_nudge', r.appointment_id, r.client_id, now(),
          lower(trim(to_char(by_loc, 'FMHH12:MI AM'))) || case when by_loc::date = today then ' today'
            when by_loc::date = today + 1 then ' tomorrow' else ' on ' || trim(to_char(by_loc, 'FMDay')) end);
        update public.care_visits set nudged_at = now() where appointment_id = r.appointment_id;
        n := n + 1;
      end if;
    else
      -- Release: counts as a missed visit (never twice), no "cancelled" text, then our own text says why.
      update public.care_visits set released_at = now(), miss_counted = true where appointment_id = r.appointment_id;
      old_nt := coalesce(current_setting('app.no_texts', true), '');
      perform set_config('app.no_texts', 'on', true);
      update public.appointments set status = 'cancelled', cancelled_at = now(),
             cancel_reason = 'Care Within Reach: not confirmed by ' || hrs || ' hours' where id = r.appointment_id;
      perform set_config('app.no_texts', old_nt, true);
      perform private.care_apply_miss(r.member_id,
        'We didn''t hear back to confirm ' || (select p.name from public.care_members cm join public.pets p on p.id = cm.pet_id where cm.id = r.member_id)
        || '''s Care Within Reach visit on ' || trim(to_char(r.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD'))
        || ', so the spot has gone to the next pet waiting.', r.appointment_id);
      if r.kind <> 'maintenance' then
        begin perform private.care_offer_next(r.appointment_id); exception when others then null; end;
      end if;
      n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;
revoke all on function private.care_confirm_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'care-confirm';
    perform cron.schedule('care-confirm', '*/10 * * * *', 'select private.care_confirm_tick();');
  end if;
end $$;

-- 7. A place that ends. Ended on misses: the family was just texted the dates, and the visits are held 2 days so a
--    Forgive can save them, then cancelled quietly. Ended by staff for another reason: cancelled now, quietly, and
--    staff get a to-do to phone the family (same as 20261219084000).
create or replace function private.care_cancel_ahead(p_member uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare old_nt text := coalesce(current_setting('app.no_texts', true), ''); n int := 0; r record; pet_name text; who text; m public.care_members;
begin
  select * into m from public.care_members where id = p_member;
  perform set_config('app.no_texts', 'on', true);
  for r in select a.id from public.care_visits v join public.appointments a on a.id = v.appointment_id
            where v.member_id = p_member and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now()
            for update of a loop
    update public.care_visits set miss_counted = true where appointment_id = r.id;
    update public.appointments set status = 'cancelled', cancelled_at = now(),
           cancel_reason = 'Care Within Reach place ended' where id = r.id;
    update public.messages set status = 'cancelled', error = 'Care Within Reach place ended'
     where appointment_id = r.id and status = 'queued';
    n := n + 1;
  end loop;
  perform set_config('app.no_texts', old_nt, true);
  if n > 0 then
    select p.name, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) into pet_name, who
      from public.pets p join public.clients c on c.id = p.client_id where p.id = m.pet_id;
    insert into public.tasks (title, every_days, priority, notes, active)
    values (left('Phone ' || who || ' about ' || pet_name || '''s Care Within Reach place ending', 200), null, 'high',
            left(n || ' booked program visit' || case when n = 1 then ' was' else 's were' end
                 || ' cancelled. Reason: ' || coalesce(m.ended_reason, 'ended')
                 || case when coalesce(m.ended_reason, '') like 'Missed %' then ' (they were texted the dates).' else ' (no text was sent).' end, 500), true);
  end if;
  return n;
end;
$$;
revoke all on function private.care_cancel_ahead(uuid) from public, anon, authenticated;

create or replace function private.care_on_end()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status not in ('ended', 'declined') or old.status in ('ended', 'declined') then return new; end if;
  if new.status = 'ended' and coalesce(new.ended_reason, '') like 'Missed %' then
    update public.care_members set hold_until = now() + interval '2 days', status_before_end = old.status where id = new.id;
  else
    perform private.care_cancel_ahead(new.id);
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_end() from public, anon, authenticated;

-- 8. Staff decisions: same as 20261219081000, with Forgive keeping a reason and the place in line.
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
    -- An emergency or something out of their control (her call): the miss comes off, a waiting pet goes back to
    -- where it was on the list, and the reason is kept on file.
    update public.care_members set misses = greatest(misses - 1, 0),
           listed_at = case when misses <= 1 and listed_before_miss is not null then listed_before_miss else listed_at end,
           listed_before_miss = case when misses <= 1 then null else listed_before_miss end,
           -- a place that ended on misses opens again: as it was if still inside the 2-day hold, else on the waiting list
           status = case when status = 'ended' and ended_reason like 'Missed %'
                         then case when hold_until > now() then coalesce(status_before_end, 'waiting') else 'waiting' end else status end,
           hold_until = case when status = 'ended' and ended_reason like 'Missed %' then null else hold_until end,
           ended_reason = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_reason end,
           ended_at = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_at end,
           updated_at = now() where id = m.id;
    insert into public.care_forgives (member_id, reason, by_staff) values (m.id, left(t, 300), (select auth.uid()));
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
