-- Care Within Reach: confirm by 48 hours, and the family is always told (Ellice, Dec 19 evening: "they dont cancel
-- or confirm at 48 hrs? send text saying they missed, theyre bottom of schedule ... no changes should happen without
-- relative client(s) being made aware").
--
-- Plain English:
--   * A program visit counts as confirmed when they reply C (the usual "Confirmed" reply), when they took it by
--     replying YES to an offer, when it was booked less than 48 hours ahead, or when staff tap "Confirmed by phone".
--   * 60 hours before an unconfirmed program visit, a text asks them to reply C by the 48-hour mark.
--   * At 48 hours with no answer, the visit is released: it counts as a missed visit, the spot can go to the next
--     pet (automatic offers, when on), and they get a text saying so, with what it means for them and a line asking
--     them to tell us if an emergency or something out of their control got in the way.
--   * Any missed visit (no-show, or a cancel or move with under 48 hours' notice) now gets a text too.
--   * A place that ends after a second miss gets a text saying so (and that the visits booked ahead were cancelled).
--     A place staff end for another reason still gives staff a to-do to phone the family.
--   * Forgive takes a reason (kept on file) and puts a waiting pet back where it was on the list.
--   * Releasing at 48 hours acts on client visits, so it has its own switch, OFF until the system goes live
--     (her standing rule, Dec 19). The texts go out only when texting is live, like every other text.
-- Wording of the four new texts: awaiting her OK. Nothing here changes a price or a fee. Safe to run twice.

-- 1. Columns and settings
alter table public.care_visits add column if not exists confirmed_at timestamptz;
alter table public.care_visits add column if not exists confirmed_by uuid references public.staff (id) on delete set null;
alter table public.care_visits add column if not exists nudged_at timestamptz;
alter table public.care_visits add column if not exists released_at timestamptz;
alter table public.care_members add column if not exists listed_before_miss timestamptz;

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

-- 2. The four texts (added only if missing). {message} is filled in by the system.
update public.app_settings set value = value
  || case when value ? 'care_confirm_nudge' then '{}'::jsonb else jsonb_build_object('care_confirm_nudge',
       'Hi {first}! Please reply C by {message}to confirm {pets}''s Care Within Reach visit on {day} at {time}. If we don''t hear back by then, the spot goes to the next pet waiting and it counts as a missed visit. Can''t make it? Reply and let us know. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_released' then '{}'::jsonb else jsonb_build_object('care_released',
       'Hi {first}, we didn''t hear back to confirm {pets}''s Care Within Reach visit on {day} at {time}, so the spot has gone to the next pet waiting and it counts as a missed visit. {message}If an emergency or something out of your control got in the way, reply and tell us what happened and we''ll look at it. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_missed' then '{}'::jsonb else jsonb_build_object('care_missed',
       'Hi {first}, {pets}''s Care Within Reach visit on {day} counts as a missed visit. {message}If an emergency or something out of your control got in the way, reply and tell us what happened and we''ll look at it. - Crzy4k9s & Cats 2') end
  || case when value ? 'care_place_ended' then '{}'::jsonb else jsonb_build_object('care_place_ended',
       'Hi {first}, {message}If an emergency or something out of your control got in the way, reply and tell us what happened. Thank you for being part of Care Within Reach. - Crzy4k9s & Cats 2') end
 where key = 'text_templates';

-- 3. Counting a miss, in one place. Returns the line for the text about what it means.
create or replace function private.care_apply_miss(p_member uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare m public.care_members; lim int := coalesce((private.care_settings() ->> 'miss_limit')::int, 2); pet_name text;
begin
  select * into m from public.care_members where id = p_member for update;
  if m.id is null or m.status in ('ended', 'declined') then return null; end if;
  select name into pet_name from public.pets where id = m.pet_id;
  if m.misses + 1 >= lim then
    update public.care_members set misses = misses + 1, status = 'ended', ended_reason = 'Missed ' || (m.misses + 1) || ' visits',
           ended_at = now(), updated_at = now() where id = m.id;
    return '';   -- the "place ended" text follows
  end if;
  update public.care_members set misses = misses + 1, listed_before_miss = coalesce(listed_before_miss, listed_at),
         listed_at = case when status = 'ongoing' then listed_at else now() end, updated_at = now() where id = m.id;
  return case when m.status = 'ongoing'
              then 'One more missed visit would end ' || pet_name || '''s place in the program. '
              else pet_name || ' has moved to the bottom of the waiting list. ' end;
end;
$$;
revoke all on function private.care_apply_miss(uuid) from public, anon, authenticated;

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
    said := private.care_apply_miss(m.id);
    if said <> '' then   -- '' = the place ended, and that text says it
      perform private.queue_text('care_missed', v.appointment_id, m.client_id, now(), said);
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
  if not coalesce((s ->> 'confirm_release')::boolean, false) then return 0; end if;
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
      said := private.care_apply_miss(r.member_id);
      if said is null or said <> '' then
        perform private.queue_text('care_released', r.appointment_id, r.client_id, now(), coalesce(said, ''));
      end if;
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

-- 7. A place that ends: same as 20261219084000, plus a text when it ended after a second miss.
create or replace function private.care_on_end()
returns trigger language plpgsql security definer set search_path = '' as $$
declare old_nt text := coalesce(current_setting('app.no_texts', true), ''); n int := 0; r record; pet_name text; who text;
begin
  if new.status not in ('ended', 'declined') or old.status in ('ended', 'declined') then return new; end if;
  perform set_config('app.no_texts', 'on', true);
  for r in select a.id from public.care_visits v join public.appointments a on a.id = v.appointment_id
            where v.member_id = new.id and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now()
            for update of a loop
    update public.care_visits set miss_counted = true where appointment_id = r.id;
    update public.appointments set status = 'cancelled', cancelled_at = now(),
           cancel_reason = 'Care Within Reach place ended' where id = r.id;
    update public.messages set status = 'cancelled', error = 'Care Within Reach place ended'
     where appointment_id = r.id and status = 'queued';
    n := n + 1;
  end loop;
  perform set_config('app.no_texts', old_nt, true);
  select p.name, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) into pet_name, who
    from public.pets p join public.clients c on c.id = p.client_id where p.id = new.pet_id;
  if new.status = 'ended' and coalesce(new.ended_reason, '') like 'Missed %' then
    perform private.queue_text('care_place_ended', null, new.client_id, now(),
      pet_name || '''s place in Care Within Reach has ended after a second missed visit'
      || case when exists (select 1 from public.care_visits v where v.member_id = new.id and v.released_at > now() - interval '1 minute')
              then ', because the last visit wasn''t confirmed 48 hours ahead' else '' end
      || case when n > 0 then ', and the monthly visits booked ahead have been cancelled.' else '.' end);
  end if;
  if n > 0 then
    insert into public.tasks (title, every_days, priority, notes, active)
    values (left('Phone ' || who || ' about ' || pet_name || '''s Care Within Reach place ending', 200), null, 'high',
            left(n || ' booked program visit' || case when n = 1 then ' was' else 's were' end
                 || ' cancelled. Reason: ' || coalesce(new.ended_reason, 'ended')
                 || case when coalesce(new.ended_reason, '') like 'Missed %' then ' (they were texted).' else ' (no text was sent).' end, 500), true);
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
           -- a place that ended on misses opens again on the waiting list (same as "Restore" on a visit)
           status = case when status = 'ended' and ended_reason like 'Missed %' then 'waiting' else status end,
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
