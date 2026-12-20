-- =====================================================================
-- Family area: a small private space where a parent asks two staff
-- members ("helpers") for time to look after a child, and the family
-- leaves notes for each other. It has nothing to do with the salon's
-- clients and is walled off from them.
--
-- How it is walled off:
--   * Every table lives in its own schema, "family", which the website's
--     data API does not expose. anon and authenticated get no table rights,
--     and RLS is on with no policies, so nothing reads a row directly.
--   * The only way in is the public.family_* functions below. Each one
--     checks that the signed-in person is an active family member
--     (or, for setup, staff). The parent's login is never staff and never
--     a client, so every salon function keeps refusing it.
--   * No family row is ever shown in Reports, exports, client screens or
--     the Texts inbox. Clients only ever notice that a helper's confirmed
--     family time is not offered for booking (a "Personal" time-off block).
--   * Names and details are typed into the live app by staff. None are in
--     this public repository.
--
-- Who is who:
--   helper = a staff member (owner or groomer) who signs in to the staff app
--   parent = a login made from an email staff add; signs in at /family/ with
--            an emailed code. More than one parent is allowed.
--
-- Nothing is ever deleted by these functions: people are switched off,
-- visits are cancelled, notes are hidden.
--
-- Undo (by hand, only if needed): drop schema family cascade; drop the
-- public.family_* functions and private.family_* functions.
-- =====================================================================

create schema if not exists family;
revoke all on schema family from public, anon, authenticated;

create table if not exists family.members (
  id           uuid primary key default gen_random_uuid(),
  role         text not null check (role in ('parent', 'helper')),
  display_name text not null check (length(btrim(display_name)) between 1 and 40),
  email        text,                                   -- parents: the email they sign in with
  staff_id     uuid unique references public.staff (id) on delete set null,   -- helpers
  user_id      uuid unique references auth.users (id) on delete set null,     -- filled at first sign-in
  color        text,
  active       boolean not null default true,
  seen_at      timestamptz not null default now(),     -- notes newer than this count as new
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check (role <> 'parent' or email is not null),
  check (role <> 'helper' or staff_id is not null or not active)
);
create unique index if not exists family_members_email_idx on family.members (lower(email)) where active and email is not null;

-- When each helper is happy to help (local Toronto time).
create table if not exists family.hours (
  id         uuid primary key default gen_random_uuid(),
  member_id  uuid not null references family.members (id) on delete cascade,
  weekday    integer not null check (weekday between 0 and 6),     -- 0 = Sunday
  start_time time not null,
  end_time   time not null,
  check (end_time > start_time)
);
create index if not exists family_hours_member_idx on family.hours (member_id);

create table if not exists family.visits (
  id           uuid primary key default gen_random_uuid(),
  helper_id    uuid references family.members (id),     -- empty = "either helper"
  asked_by     uuid not null references family.members (id),
  starts_at    timestamptz not null,
  ends_at      timestamptz not null,
  place        text check (length(place) <= 100),
  note         text check (length(note) <= 1000),
  reply        text check (length(reply) <= 1000),
  status       text not null default 'asked' check (status in ('asked', 'suggested', 'confirmed', 'declined', 'cancelled')),
  outside_open boolean not null default false,          -- asked for a time that wasn't shown as open
  declined_by  uuid[] not null default '{}',            -- "either" asks: helpers who said they can't
  series_id    uuid,                                    -- repeats asked together
  time_off_id  uuid references public.time_off (id) on delete set null,
  updated_by   uuid references family.members (id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check (ends_at > starts_at),
  check (ends_at - starts_at <= interval '24 hours')
);
create index if not exists family_visits_starts_idx on family.visits (starts_at);
create index if not exists family_visits_helper_idx on family.visits (helper_id, starts_at);

create table if not exists family.notes (
  id         uuid primary key default gen_random_uuid(),
  author_id  uuid not null references family.members (id),
  visit_id   uuid references family.visits (id),
  body       text not null check (length(btrim(body)) between 1 and 2000),
  hidden_at  timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists family_notes_created_idx on family.notes (created_at desc);

-- The one shared overview card ("how things go", who to call). One row.
create table if not exists family.info (
  id         integer primary key default 1 check (id = 1),
  body       text not null default '' check (length(body) <= 4000),
  updated_by uuid references family.members (id),
  updated_at timestamptz not null default now()
);
insert into family.info (id) values (1) on conflict (id) do nothing;

do $$
declare t text;
begin
  foreach t in array array['members', 'hours', 'visits', 'notes', 'info'] loop
    execute format('alter table family.%I enable row level security', t);
    execute format('revoke all on family.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- Who am I?
-- ---------------------------------------------------------------------
-- The signed-in person's active family member id, or null.
create or replace function private.family_member_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select m.id from family.members m
  where m.active and m.user_id = (select auth.uid())
    and (m.role = 'parent' or exists (select 1 from public.staff s where s.id = m.staff_id and s.active
                                       and s.role in ('owner', 'groomer')))
  limit 1;
$$;

-- A parent's first sign-in: link the login whose confirmed email staff added.
create or replace function private.family_link_me()
returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); mid uuid; em text;
begin
  if uid is null then return null; end if;
  mid := private.family_member_id();
  if mid is not null then return mid; end if;
  select lower(btrim(u.email)) into em from auth.users u where u.id = uid and u.email_confirmed_at is not null;
  if em is null then return null; end if;
  -- A staff login is never linked as a parent (staff use the staff app).
  if exists (select 1 from public.staff s where s.id = uid) then return null; end if;
  update family.members set user_id = uid, updated_at = now()
   where active and role = 'parent' and user_id is null and lower(btrim(email)) = em
  returning id into mid;
  return mid;
end;
$$;

create or replace function private.family_require()
returns uuid language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_link_me();
begin
  if mid is null then raise exception 'not_family' using errcode = '42501', hint = 'This page is private.'; end if;
  return mid;
end;
$$;

create or replace function private.family_role(p_member uuid)
returns text language sql stable security definer set search_path = '' as $$
  select role from family.members where id = p_member;
$$;

-- ---------------------------------------------------------------------
-- Busy and open times
-- ---------------------------------------------------------------------
-- Everything that makes a helper busy between two moments: grooming visits, breaks
-- and time off in the salon calendar, and other family visits still in play.
-- Only start and end leave this function: no client, pet or reason.
create or replace function private.family_busy(p_helper uuid, p_from timestamptz, p_to timestamptz, p_skip_visit uuid default null)
returns tstzmultirange language sql stable security definer set search_path = '' as $$
  with h as (select staff_id from family.members where id = p_helper)
  select coalesce(range_agg(r), '{}'::tstzmultirange) from (
    select tstzrange(a.starts_at, a.ends_at) r
      from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = (select staff_id from h) and a.status in ('requested', 'booked')
       and a.starts_at < p_to and a.ends_at > p_from
    union all
    select tstzrange(t.starts_at, t.ends_at) from public.time_off t
     where t.staff_id = (select staff_id from h) and t.starts_at < p_to and t.ends_at > p_from
       and not exists (select 1 from family.visits v where v.time_off_id = t.id and v.id = p_skip_visit)
    union all
    select tstzrange(v.starts_at, v.ends_at) from family.visits v
     where v.helper_id = p_helper and v.status in ('asked', 'suggested', 'confirmed')
       and v.starts_at < p_to and v.ends_at > p_from and v.id is distinct from p_skip_visit
  ) x;
$$;

-- A helper's family hours as real moments between two dates (Toronto time).
create or replace function private.family_hours_between(p_helper uuid, p_from date, p_to date)
returns tstzmultirange language sql stable security definer set search_path = '' as $$
  select coalesce(range_agg(tstzrange((d + h.start_time) at time zone 'America/Toronto',
                                      (d + h.end_time) at time zone 'America/Toronto')), '{}'::tstzmultirange)
    from generate_series(p_from, p_to, interval '1 day') g(dd)
    cross join lateral (select g.dd::date d) dd
    join family.hours h on h.member_id = p_helper and h.weekday = extract(dow from d)::int;
$$;

create or replace function private.family_open(p_helper uuid, p_from date, p_to date, p_skip_visit uuid default null)
returns tstzmultirange language sql stable security definer set search_path = '' as $$
  select private.family_hours_between(p_helper, p_from, p_to)
       - private.family_busy(p_helper, (p_from::timestamp at time zone 'America/Toronto'),
                             ((p_to + 1)::timestamp at time zone 'America/Toronto'), p_skip_visit)
       - tstzmultirange(tstzrange(null, now()));
$$;

-- Is this whole time open for that helper (or, with no helper, for either)?
create or replace function private.family_is_open(p_helper uuid, p_starts timestamptz, p_ends timestamptz, p_skip_visit uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from family.members m
     where m.active and m.role = 'helper' and (p_helper is null or m.id = p_helper)
       and private.family_open(m.id, (p_starts at time zone 'America/Toronto')::date, (p_ends at time zone 'America/Toronto')::date, p_skip_visit)
           @> tstzrange(p_starts, p_ends));
$$;

-- Open times for the next days, per helper: [{helper_id, windows: [{starts_at, ends_at}]}].
create or replace function public.family_open_times(p_from date default null, p_days integer default 14)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d0 date := coalesce(p_from, (now() at time zone 'America/Toronto')::date);
        n integer := least(greatest(coalesce(p_days, 14), 1), 42);
begin
  if private.family_member_id() is null then raise exception 'not_family' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('helper_id', m.id, 'windows', coalesce((
      select jsonb_agg(jsonb_build_object('starts_at', lower(r), 'ends_at', upper(r)) order by lower(r))
        from unnest(private.family_open(m.id, d0, d0 + n - 1)) r
       where upper(r) - lower(r) >= interval '30 minutes'), '[]'::jsonb)) order by m.display_name)
      from family.members m where m.active and m.role = 'helper'), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------
-- Everything the family page shows, in one call
-- ---------------------------------------------------------------------
create or replace function private.family_visit_json(v family.visits)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', v.id, 'helper_id', v.helper_id, 'asked_by', v.asked_by,
    'starts_at', v.starts_at, 'ends_at', v.ends_at, 'place', v.place, 'note', v.note, 'reply', v.reply,
    'status', v.status, 'outside_open', v.outside_open, 'declined_by', to_jsonb(v.declined_by),
    'series_id', v.series_id, 'updated_by', v.updated_by, 'updated_at', v.updated_at);
$$;

create or replace function private.family_needs(p_member uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select count(*)::int from family.visits v
   where v.ends_at > now() and (
     (private.family_role(p_member) = 'helper' and v.status = 'asked'
        and (v.helper_id = p_member or (v.helper_id is null and not (p_member = any (v.declined_by)))))
     or (private.family_role(p_member) = 'parent' and v.status = 'suggested'));
$$;

create or replace function public.family_home()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); seen timestamptz;
begin
  select m.seen_at into seen from family.members m where m.id = mid;
  return jsonb_build_object(
    'me', (select jsonb_build_object('id', m.id, 'role', m.role, 'name', m.display_name) from family.members m where m.id = mid),
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'role', m.role, 'name', m.display_name,
        'color', coalesce(m.color, s.calendar_color)) order by m.role desc, m.display_name)
      from family.members m left join public.staff s on s.id = m.staff_id where m.active), '[]'::jsonb),
    'hours', coalesce((select jsonb_agg(jsonb_build_object('member_id', h.member_id, 'weekday', h.weekday,
        'start', to_char(h.start_time, 'HH24:MI'), 'end', to_char(h.end_time, 'HH24:MI')) order by h.weekday, h.start_time)
      from family.hours h join family.members m on m.id = h.member_id and m.active), '[]'::jsonb),
    'visits', coalesce((select jsonb_agg(private.family_visit_json(v) order by v.starts_at)
      from family.visits v
      where v.ends_at > now() - interval '14 days' and v.starts_at < now() + interval '120 days'
        and (v.status in ('asked', 'suggested', 'confirmed') or v.updated_at > now() - interval '7 days')), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'author_id', n.author_id, 'visit_id', n.visit_id,
        'body', n.body, 'created_at', n.created_at, 'new', n.created_at > seen and n.author_id <> mid) order by n.created_at desc)
      from (select * from family.notes where hidden_at is null order by created_at desc limit 60) n), '[]'::jsonb),
    'info', (select jsonb_build_object('body', i.body, 'updated_at', i.updated_at,
        'updated_by', i.updated_by) from family.info i where i.id = 1),
    'needs_me', private.family_needs(mid));
end;
$$;

-- Notes have been read.
create or replace function public.family_seen()
returns void language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require();
begin
  update family.members set seen_at = now() where id = mid;
end;
$$;

-- For the staff app's tab: is this staff login a family helper, and how many things wait for them?
-- Never raises, so the staff app can call it for anyone.
create or replace function public.family_badge()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare mid uuid := private.family_member_id();
begin
  if mid is null then
    return jsonb_build_object('member', false,
      'can_set_up', private.is_staff() and not exists (select 1 from family.members where active and role = 'helper'));
  end if;
  return jsonb_build_object('member', true, 'count', private.family_needs(mid)
    + (select count(*)::int from family.notes n join family.members m on m.id = mid
        where n.hidden_at is null and n.created_at > m.seen_at and n.author_id <> mid));
end;
$$;

-- ---------------------------------------------------------------------
-- Asking for time, offering time, answering
-- ---------------------------------------------------------------------
create or replace function private.family_check_times(p_starts timestamptz, p_ends timestamptz)
returns void language plpgsql immutable as $$
begin
  if p_starts is null or p_ends is null or p_ends <= p_starts then raise exception 'end_before_start' using errcode = '22023'; end if;
  if p_ends - p_starts > interval '24 hours' then raise exception 'too_long' using errcode = '22023', hint = 'Up to 24 hours at a time.'; end if;
end;
$$;

create or replace function private.family_block(v_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v family.visits; sid uuid; tid uuid;
begin
  select * into v from family.visits where id = v_id;
  if v.status <> 'confirmed' or v.helper_id is null or v.time_off_id is not null then return; end if;
  select staff_id into sid from family.members where id = v.helper_id;
  if sid is null then return; end if;
  insert into public.time_off (staff_id, starts_at, ends_at, reason) values (sid, v.starts_at, v.ends_at, 'Personal')
  returning id into tid;
  update family.visits set time_off_id = tid where id = v_id;
end;
$$;

create or replace function private.family_unblock(v_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare tid uuid;
begin
  select time_off_id into tid from family.visits where id = v_id;
  if tid is null then return; end if;
  update family.visits set time_off_id = null where id = v_id;
  delete from public.time_off where id = tid;
end;
$$;

-- The parent asks. p_helper empty = either helper. p_weeks > 1 repeats it weekly.
create or replace function public.family_ask(p_helper uuid, p_starts timestamptz, p_ends timestamptz,
                                             p_place text default null, p_note text default null, p_weeks integer default 1)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); w integer := coalesce(p_weeks, 1); sid uuid := gen_random_uuid();
        i integer; s timestamptz; e timestamptz; out jsonb := '[]'::jsonb; nv family.visits;
begin
  if private.family_role(mid) <> 'parent' then raise exception 'parents_ask' using errcode = '42501', hint = 'Helpers offer a time instead.'; end if;
  perform private.family_check_times(p_starts, p_ends);
  if p_starts < now() - interval '1 hour' then raise exception 'in_the_past' using errcode = '22023'; end if;
  if w < 1 or w > 12 then raise exception 'weeks_1_to_12' using errcode = '22023'; end if;
  if p_helper is not null and not exists (select 1 from family.members where id = p_helper and active and role = 'helper') then
    raise exception 'no_such_helper' using errcode = '22023';
  end if;
  for i in 0 .. w - 1 loop
    -- Same local clock time each week, across a time change.
    s := ((p_starts at time zone 'America/Toronto') + make_interval(weeks => i)) at time zone 'America/Toronto';
    e := ((p_ends at time zone 'America/Toronto') + make_interval(weeks => i)) at time zone 'America/Toronto';
    insert into family.visits (helper_id, asked_by, starts_at, ends_at, place, note, outside_open, series_id, updated_by)
    values (p_helper, mid, s, e, nullif(btrim(p_place), ''), nullif(btrim(p_note), ''),
            not private.family_is_open(p_helper, s, e), case when w > 1 then sid end, mid)
    returning * into nv;
    out := out || private.family_visit_json(nv);
  end loop;
  return out;
end;
$$;

-- A helper offers a time (the parent then says yes), or adds one already agreed (p_agreed).
create or replace function public.family_offer(p_starts timestamptz, p_ends timestamptz, p_place text default null,
                                               p_note text default null, p_agreed boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); nv family.visits;
begin
  if private.family_role(mid) <> 'helper' then raise exception 'helpers_offer' using errcode = '42501'; end if;
  perform private.family_check_times(p_starts, p_ends);
  if p_starts < now() - interval '1 hour' then raise exception 'in_the_past' using errcode = '22023'; end if;
  insert into family.visits (helper_id, asked_by, starts_at, ends_at, place, note, status, outside_open, updated_by)
  values (mid, mid, p_starts, p_ends, nullif(btrim(p_place), ''), nullif(btrim(p_note), ''),
          case when coalesce(p_agreed, false) then 'confirmed' else 'suggested' end,
          not private.family_is_open(mid, p_starts, p_ends), mid)
  returning * into nv;
  perform private.family_block(nv.id);
  select * into nv from family.visits where id = nv.id;
  return private.family_visit_json(nv);
end;
$$;

-- Answer or change a visit.
--   helper:  yes | cant | suggest (new times)
--   parent:  accept | decline (a suggested time) | change (new times; goes back to asked)
--   either side: cancel
create or replace function public.family_answer(p_visit uuid, p_action text, p_starts timestamptz default null,
                                                p_ends timestamptz default null, p_reply text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); r text := private.family_role(mid); v family.visits;
        helpers integer;
begin
  select * into v from family.visits where id = p_visit for update;
  if not found then raise exception 'no_such_visit' using errcode = '22023'; end if;
  if v.ends_at < now() - interval '1 day' and p_action <> 'cancel' then raise exception 'already_past' using errcode = '22023'; end if;
  if v.status in ('declined', 'cancelled') then raise exception 'already_closed' using errcode = '22023'; end if;

  if p_action = 'yes' then
    if r <> 'helper' or v.status <> 'asked' or (v.helper_id is not null and v.helper_id <> mid) then
      raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    update family.visits set status = 'confirmed', helper_id = mid, reply = coalesce(nullif(btrim(p_reply), ''), reply),
           updated_by = mid, updated_at = now() where id = v.id;
    perform private.family_block(v.id);

  elsif p_action = 'cant' then
    if r <> 'helper' or v.status <> 'asked' or (v.helper_id is not null and v.helper_id <> mid) then
      raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    if v.helper_id is null then
      -- "Either": closed only once every helper has said they can't.
      select count(*) into helpers from family.members where active and role = 'helper'
        and not (id = any (array_append(v.declined_by, mid)));
      update family.visits set declined_by = array_append(array_remove(declined_by, mid), mid),
             status = case when helpers = 0 then 'declined' else status end,
             reply = coalesce(nullif(btrim(p_reply), ''), reply), updated_by = mid, updated_at = now() where id = v.id;
    else
      update family.visits set status = 'declined', reply = coalesce(nullif(btrim(p_reply), ''), reply),
             updated_by = mid, updated_at = now() where id = v.id;
    end if;

  elsif p_action = 'suggest' then
    if r <> 'helper' or v.status <> 'asked' or (v.helper_id is not null and v.helper_id <> mid) then
      raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    perform private.family_check_times(p_starts, p_ends);
    update family.visits set status = 'suggested', helper_id = mid, starts_at = p_starts, ends_at = p_ends,
           outside_open = not private.family_is_open(mid, p_starts, p_ends, v.id),
           reply = coalesce(nullif(btrim(p_reply), ''), reply), updated_by = mid, updated_at = now() where id = v.id;

  elsif p_action in ('accept', 'decline') then
    if r <> 'parent' or v.status <> 'suggested' then raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    update family.visits set status = case when p_action = 'accept' then 'confirmed' else 'declined' end,
           reply = coalesce(nullif(btrim(p_reply), ''), reply), updated_by = mid, updated_at = now() where id = v.id;
    perform private.family_block(v.id);

  elsif p_action = 'change' then
    if r <> 'parent' then raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    perform private.family_check_times(p_starts, p_ends);
    perform private.family_unblock(v.id);
    update family.visits set status = 'asked', starts_at = p_starts, ends_at = p_ends, declined_by = '{}',
           outside_open = not private.family_is_open(v.helper_id, p_starts, p_ends, v.id),
           note = coalesce(nullif(btrim(p_reply), ''), note), updated_by = mid, updated_at = now() where id = v.id;

  elsif p_action = 'cancel' then
    if r = 'helper' and v.helper_id is not null and v.helper_id <> mid then raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    perform private.family_unblock(v.id);
    update family.visits set status = 'cancelled', reply = coalesce(nullif(btrim(p_reply), ''), reply),
           updated_by = mid, updated_at = now() where id = v.id;

  else
    raise exception 'unknown_action' using errcode = '22023';
  end if;

  select * into v from family.visits where id = p_visit;
  return private.family_visit_json(v);
end;
$$;

-- ---------------------------------------------------------------------
-- Helper hours, notes, the overview card
-- ---------------------------------------------------------------------
-- A helper replaces their own family hours: [{weekday, start: "HH:MM", end: "HH:MM"}].
create or replace function public.family_hours_save(p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); x jsonb;
begin
  if private.family_role(mid) <> 'helper' then raise exception 'helpers_only' using errcode = '42501'; end if;
  if jsonb_typeof(coalesce(p_rows, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_rows, '[]'::jsonb)) > 40 then
    raise exception 'bad_hours' using errcode = '22023'; end if;
  delete from family.hours where member_id = mid;
  for x in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    insert into family.hours (member_id, weekday, start_time, end_time)
    values (mid, (x->>'weekday')::int, (x->>'start')::time, (x->>'end')::time);
  end loop;
  return coalesce((select jsonb_agg(jsonb_build_object('weekday', weekday, 'start', to_char(start_time, 'HH24:MI'),
    'end', to_char(end_time, 'HH24:MI')) order by weekday, start_time) from family.hours where member_id = mid), '[]'::jsonb);
end;
$$;

create or replace function public.family_note_add(p_body text, p_visit uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); n family.notes;
begin
  if p_visit is not null and not exists (select 1 from family.visits where id = p_visit) then raise exception 'no_such_visit' using errcode = '22023'; end if;
  insert into family.notes (author_id, visit_id, body) values (mid, p_visit, btrim(p_body)) returning * into n;
  update family.members set seen_at = now() where id = mid;
  return jsonb_build_object('id', n.id, 'created_at', n.created_at);
end;
$$;

-- Hide your own note.
create or replace function public.family_note_hide(p_note uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require();
begin
  update family.notes set hidden_at = now() where id = p_note and author_id = mid and hidden_at is null;
  if not found then raise exception 'not_your_note' using errcode = '42501'; end if;
end;
$$;

create or replace function public.family_info_save(p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require();
begin
  update family.info set body = coalesce(btrim(p_body), ''), updated_by = mid, updated_at = now() where id = 1;
  return (select jsonb_build_object('body', body, 'updated_at', updated_at, 'updated_by', updated_by) from family.info where id = 1);
end;
$$;

-- ---------------------------------------------------------------------
-- Setup (staff): who is in the family area
-- ---------------------------------------------------------------------
-- Allowed for staff who are already helpers, or for any staff before the first helper exists.
create or replace function private.family_can_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_staff() and (
    private.family_member_id() is not null
    or not exists (select 1 from family.members where active and role = 'helper'));
$$;

create or replace function public.family_admin()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.family_can_admin() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'role', m.role, 'name', m.display_name,
        'email', m.email, 'staff_id', m.staff_id, 'color', m.color, 'signed_in', m.user_id is not null) order by m.role desc, m.display_name)
      from family.members m where m.active), '[]'::jsonb),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.display_name) order by s.display_name)
      from public.staff s where s.active and s.role in ('owner', 'groomer')), '[]'::jsonb));
end;
$$;

-- Add or change one person. Helpers: p_staff. Parents: p_email.
create or replace function public.family_admin_save(p_id uuid, p_role text, p_name text, p_email text default null,
                                                    p_staff uuid default null, p_color text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare em text := nullif(lower(btrim(p_email)), ''); nm text := btrim(p_name); rid uuid := p_id;
begin
  if not private.family_can_admin() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_role not in ('parent', 'helper') then raise exception 'bad_role' using errcode = '22023'; end if;
  if nm is null or length(nm) < 1 or length(nm) > 40 then raise exception 'name_needed' using errcode = '22023'; end if;
  if p_color is not null and p_color !~ '^#[0-9a-fA-F]{6}$' then raise exception 'bad_color' using errcode = '22023'; end if;
  if p_role = 'parent' then
    if em is null or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'email_needed' using errcode = '22023'; end if;
    if exists (select 1 from public.staff s join auth.users u on u.id = s.id where lower(btrim(u.email)) = em) then
      raise exception 'staff_email' using errcode = '22023', hint = 'Staff use the staff app; add them as a helper.'; end if;
    p_staff := null;
  else
    if not exists (select 1 from public.staff s where s.id = p_staff and s.active and s.role in ('owner', 'groomer')) then
      raise exception 'helper_is_staff' using errcode = '22023'; end if;
    em := null;
  end if;
  if rid is null then
    insert into family.members (role, display_name, email, staff_id, user_id, color)
    values (p_role, nm, em, p_staff, case when p_role = 'helper' then p_staff end, p_color)
    on conflict (staff_id) do update set active = true, display_name = excluded.display_name, color = excluded.color,
       role = 'helper', user_id = excluded.user_id, updated_at = now()
    returning id into rid;
  else
    update family.members set role = p_role, display_name = nm, color = p_color, staff_id = p_staff,
           user_id = case when p_role = 'helper' then p_staff
                          when lower(btrim(email)) is distinct from em then null else user_id end,
           email = em, updated_at = now()
     where id = rid and active;
    if not found then raise exception 'no_such_member' using errcode = '22023'; end if;
  end if;
  return public.family_admin();
end;
$$;

-- Switch someone off (kept, not deleted). Their future visits are cancelled.
create or replace function public.family_admin_remove(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v uuid;
begin
  if not private.family_can_admin() then raise exception 'not_allowed' using errcode = '42501'; end if;
  for v in select id from family.visits where (helper_id = p_id or asked_by = p_id)
            and status in ('asked', 'suggested', 'confirmed') and ends_at > now() loop
    perform private.family_unblock(v);
    update family.visits set status = 'cancelled', updated_at = now() where id = v;
  end loop;
  update family.members set active = false, user_id = null, updated_at = now() where id = p_id;
  return public.family_admin();
end;
$$;

-- ---------------------------------------------------------------------
-- Rights: only signed-in people can call these; each one checks who they are.
-- ---------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'private.family_member_id()', 'private.family_link_me()', 'private.family_require()', 'private.family_role(uuid)',
    'private.family_busy(uuid, timestamptz, timestamptz, uuid)', 'private.family_hours_between(uuid, date, date)',
    'private.family_open(uuid, date, date, uuid)', 'private.family_is_open(uuid, timestamptz, timestamptz, uuid)',
    'private.family_visit_json(family.visits)', 'private.family_needs(uuid)', 'private.family_check_times(timestamptz, timestamptz)',
    'private.family_block(uuid)', 'private.family_unblock(uuid)', 'private.family_can_admin()'] loop
    execute 'revoke all on function ' || f || ' from public, anon, authenticated';
  end loop;
  foreach f in array array[
    'public.family_open_times(date, integer)', 'public.family_home()', 'public.family_seen()', 'public.family_badge()',
    'public.family_ask(uuid, timestamptz, timestamptz, text, text, integer)',
    'public.family_offer(timestamptz, timestamptz, text, text, boolean)',
    'public.family_answer(uuid, text, timestamptz, timestamptz, text)', 'public.family_hours_save(jsonb)',
    'public.family_note_add(text, uuid)', 'public.family_note_hide(uuid)', 'public.family_info_save(text)',
    'public.family_admin()', 'public.family_admin_save(uuid, text, text, text, uuid, text)', 'public.family_admin_remove(uuid)'] loop
    execute 'revoke all on function ' || f || ' from public, anon';
    execute 'grant execute on function ' || f || ' to authenticated';
  end loop;
end $$;
