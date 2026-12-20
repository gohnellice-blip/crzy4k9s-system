-- Family area: weekly repeats that skip weeks already booked, for helpers too,
-- and cancelling the rest of a repeat in one tap. Ellice's ask, Dec 19.
--   * family_ask (parent) and family_offer (helper) take p_weeks, 1 to 26.
--   * A week is skipped when that helper already has family time in play
--     (asked, suggested or confirmed) overlapping it. Grooming visits are not
--     skipped: those weeks are made and flagged as outside open times.
--   * family_answer gains 'cancel_rest': this visit and every later one in the
--     same repeat. Nothing is deleted.
-- Both functions return the visits they made (skipped weeks are left out).

create or replace function private.family_taken(p_helper uuid, p_starts timestamptz, p_ends timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_helper is not null and exists (select 1 from family.visits v
    where v.helper_id = p_helper and v.status in ('asked', 'suggested', 'confirmed')
      and v.starts_at < p_ends and v.ends_at > p_starts);
$$;
revoke all on function private.family_taken(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- Same local clock time each week, across a time change.
create or replace function private.family_week(p_at timestamptz, p_week integer)
returns timestamptz language sql stable as $$
  select ((p_at at time zone 'America/Toronto') + make_interval(weeks => p_week)) at time zone 'America/Toronto';
$$;
revoke all on function private.family_week(timestamptz, integer) from public, anon, authenticated;

create or replace function public.family_ask(p_helper uuid, p_starts timestamptz, p_ends timestamptz,
                                             p_place text default null, p_note text default null, p_weeks integer default 1)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); w integer := coalesce(p_weeks, 1); sid uuid := gen_random_uuid();
        i integer; s timestamptz; e timestamptz; out jsonb := '[]'::jsonb; nv family.visits;
begin
  if private.family_role(mid) <> 'parent' then raise exception 'parents_ask' using errcode = '42501', hint = 'Helpers offer a time instead.'; end if;
  perform private.family_check_times(p_starts, p_ends);
  if p_starts < now() - interval '1 hour' then raise exception 'in_the_past' using errcode = '22023'; end if;
  if w < 1 or w > 26 then raise exception 'weeks_1_to_26' using errcode = '22023'; end if;
  if p_helper is not null and not exists (select 1 from family.members where id = p_helper and active and role = 'helper') then
    raise exception 'no_such_helper' using errcode = '22023';
  end if;
  for i in 0 .. w - 1 loop
    s := private.family_week(p_starts, i); e := private.family_week(p_ends, i);
    continue when private.family_taken(p_helper, s, e);
    insert into family.visits (helper_id, asked_by, starts_at, ends_at, place, note, outside_open, series_id, updated_by)
    values (p_helper, mid, s, e, nullif(btrim(p_place), ''), nullif(btrim(p_note), ''),
            not private.family_is_open(p_helper, s, e), case when w > 1 then sid end, mid)
    returning * into nv;
    out := out || private.family_visit_json(nv);
  end loop;
  if jsonb_array_length(out) = 0 then raise exception 'all_weeks_taken' using errcode = '22023'; end if;
  return out;
end;
$$;

drop function if exists public.family_offer(timestamptz, timestamptz, text, text, boolean);
create or replace function public.family_offer(p_starts timestamptz, p_ends timestamptz, p_place text default null,
                                               p_note text default null, p_agreed boolean default false, p_weeks integer default 1)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); w integer := coalesce(p_weeks, 1); sid uuid := gen_random_uuid();
        i integer; s timestamptz; e timestamptz; out jsonb := '[]'::jsonb; nv family.visits;
begin
  if private.family_role(mid) <> 'helper' then raise exception 'helpers_offer' using errcode = '42501'; end if;
  perform private.family_check_times(p_starts, p_ends);
  if p_starts < now() - interval '1 hour' then raise exception 'in_the_past' using errcode = '22023'; end if;
  if w < 1 or w > 26 then raise exception 'weeks_1_to_26' using errcode = '22023'; end if;
  for i in 0 .. w - 1 loop
    s := private.family_week(p_starts, i); e := private.family_week(p_ends, i);
    continue when private.family_taken(mid, s, e);
    insert into family.visits (helper_id, asked_by, starts_at, ends_at, place, note, status, outside_open, series_id, updated_by)
    values (mid, mid, s, e, nullif(btrim(p_place), ''), nullif(btrim(p_note), ''),
            case when coalesce(p_agreed, false) then 'confirmed' else 'suggested' end,
            not private.family_is_open(mid, s, e), case when w > 1 then sid end, mid)
    returning * into nv;
    perform private.family_block(nv.id);
    select * into nv from family.visits where id = nv.id;
    out := out || private.family_visit_json(nv);
  end loop;
  if jsonb_array_length(out) = 0 then raise exception 'all_weeks_taken' using errcode = '22023'; end if;
  return out;
end;
$$;

create or replace function public.family_answer(p_visit uuid, p_action text, p_starts timestamptz default null,
                                                p_ends timestamptz default null, p_reply text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare mid uuid := private.family_require(); r text := private.family_role(mid); v family.visits;
        helpers integer; sv uuid;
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

  elsif p_action = 'cancel_rest' then
    -- This one and every later one in the same weekly repeat.
    if r = 'helper' and v.helper_id is not null and v.helper_id <> mid then raise exception 'not_yours_to_answer' using errcode = '42501'; end if;
    for sv in select x.id from family.visits x
               where x.id = v.id or (v.series_id is not null and x.series_id = v.series_id and x.starts_at >= v.starts_at
                                     and x.status in ('asked', 'suggested', 'confirmed')
                                     and (r = 'parent' or x.helper_id is null or x.helper_id = mid)) loop
      perform private.family_unblock(sv);
      update family.visits set status = 'cancelled', reply = coalesce(nullif(btrim(p_reply), ''), reply),
             updated_by = mid, updated_at = now() where id = sv;
    end loop;

  else
    raise exception 'unknown_action' using errcode = '22023';
  end if;

  select * into v from family.visits where id = p_visit;
  return private.family_visit_json(v);
end;
$$;


revoke all on function public.family_ask(uuid, timestamptz, timestamptz, text, text, integer) from public, anon;
grant execute on function public.family_ask(uuid, timestamptz, timestamptz, text, text, integer) to authenticated;
revoke all on function public.family_offer(timestamptz, timestamptz, text, text, boolean, integer) from public, anon;
grant execute on function public.family_offer(timestamptz, timestamptz, text, text, boolean, integer) to authenticated;
revoke all on function public.family_answer(uuid, text, timestamptz, timestamptz, text) from public, anon;
grant execute on function public.family_answer(uuid, text, timestamptz, timestamptz, text) to authenticated;
