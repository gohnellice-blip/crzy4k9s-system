-- =====================================================================
-- Cancel all + inactive + archived by last visit (SH-9 + SH-4, Ellice's OK Dec 17)
--
-- 1. ONE "cancel all" engine for staff and clients. Pick a reason, then:
--    cancel the visits only · cancel + mark a pet passed away / archived · cancel + make the household inactive.
--    * No texts go out while it runs (one goodbye text can be sent after, by a staff tap only,
--      and only once the wording is switched on in app_settings.goodbye_texts).
--    * Fees follow the normal cancel rule, visit by visit (most visits are weeks away = free). The fee is
--      put on file, never chased; it gets sorted out if they ever come back. Passed away = never a fee.
--      Staff can choose not to charge (the fee is kept on file as waived).
--    * Nothing is deleted. A pet taken off a shared visit is kept in the action record.
--    * Every run is one row in public.cancel_all_actions (who, when, reason, what changed), and staff can
--      UNDO it for 30 days. "Make active again" works any time.
--    * Passed away: a to-do for staff to drop off a card and flowers.
-- 2. INACTIVE clients can still sign in. They see "Welcome back" and must choose to book again;
--    signing in alone never reactivates anyone. Ellice gets a request card when they come back.
-- 3. ACTIVE / ARCHIVED (SH-4): worked out in one place, staff_client_list:
--    active = a done visit in the past 12 months, or any upcoming booked visit, and not marked inactive.
--    archived = last done visit 12–24 months ago, or marked inactive. Search still finds everyone.
-- 4. The old "Moved away / Passed away / Rehomed" buttons and the client's online "passed away"
--    now run through the same engine, so they are recorded and can be undone too.
-- Safe to run twice.
-- =====================================================================

alter table public.clients add column if not exists inactive_reason text;
alter table public.clients add column if not exists inactive_at timestamptz;
comment on column public.clients.inactive_reason is 'Why staff or the client made the household inactive (cancel all). Staff only.';

create table if not exists public.cancel_all_actions (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null references public.clients (id) on delete cascade,
  pet_id         uuid references public.pets (id) on delete set null,
  scope          text not null check (scope in ('visits', 'pet', 'client')),
  reason         text not null,
  reason_detail  text,
  by_staff       uuid references public.staff (id) on delete set null,
  by_client      boolean not null default false,
  created_at     timestamptz not null default now(),
  visits         jsonb not null default '[]'::jsonb,   -- [{id, status (before), fee, balance}]
  removed_items  jsonb not null default '[]'::jsonb,   -- appointment_items rows taken off shared visits
  pets_before    jsonb not null default '[]'::jsonb,   -- [{id, status}] before
  client_before  jsonb,                                -- {status, inactive_reason, inactive_at} before
  fees_total     numeric(8, 2) not null default 0,
  todo_id        uuid,
  message_sent_at timestamptz,
  undone_at      timestamptz,
  undone_by      uuid references public.staff (id) on delete set null,
  undo_note      text
);
create index if not exists cancel_all_actions_client_idx on public.cancel_all_actions (client_id);
alter table public.cancel_all_actions enable row level security;
drop policy if exists "staff: read" on public.cancel_all_actions;
create policy "staff: read" on public.cancel_all_actions for select to authenticated using ((select private.is_staff()));

-- Goodbye texts: stored, but OFF until Ellice OKs the exact words.
insert into public.app_settings (key, value)
values ('goodbye_texts', jsonb_build_object(
  'on', false,
  'sorry', 'Hi {name}, we''ve cancelled your upcoming visits for {pet}. We''re sorry to see you go, and it''s been a privilege caring for {pet}. If you ever want to come back, our door is always open: just sign in and tap "Yes, I want to book again", or text us. - Shauntra and Ellice, Crzy4k9s & Cats 2',
  'passed', 'Hi {name}, we''re so sorry about {pet}. We''ve cancelled {pet}''s upcoming visits. It was a privilege to care for {pet}, and we''re thinking of you. - Shauntra and Ellice, Crzy4k9s & Cats 2',
  'break', 'Hi {name}, your upcoming visits for {pet} are cancelled. Whenever you''re ready, sign in and tap "Yes, I want to book again", or text us, and we''ll find a time. - Shauntra and Ellice, Crzy4k9s & Cats 2'))
on conflict (key) do nothing;

-- Reasons (keys) and their labels. Staff-only reasons aren't offered online (none today: clients can say "not happy" too).
create or replace function private.cancel_all_reason(p_key text) returns text
language sql immutable set search_path = '' as $$
  select case p_key
    when 'passed_away' then 'Passed away'
    when 'rehomed' then 'Rehomed'
    when 'moved_away' then 'Moved away'
    when 'not_coming_back' then 'Not coming back'
    when 'taking_a_break' then 'Taking a break'
    when 'not_happy' then 'Not happy with the service'
    when 'other' then 'Other'
  end;
$$;

-- History line on the client page (detail_changes). Only staff are named; a client's own change shows no staff name.
create or replace function private.cancel_all_log(p_client uuid, p_pet uuid, p_field text, p_old text, p_new text)
returns int language plpgsql security definer set search_path = '' as $$
begin
  if p_old is not distinct from p_new then return 0; end if;
  insert into public.detail_changes (client_id, pet_id, field, old_value, new_value, by_staff)
  values (p_client, p_pet, p_field, p_old, p_new, case when private.is_staff() then (select auth.uid()) end);
  return 1;
end;
$$;
revoke all on function private.cancel_all_log(uuid, uuid, text, text, text) from public;

-- The visits a cancel-all would touch: upcoming, booked or requested, for the household or for one pet.
create or replace function private.cancel_all_visits(p_client uuid, p_pet uuid)
returns table (id uuid, starts_at timestamptz, status text, shared boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.starts_at, a.status,
         p_pet is not null and exists (select 1 from public.appointment_items i2
                                        where i2.appointment_id = a.id and i2.pet_id is distinct from p_pet)
    from public.appointments a
   where a.client_id = p_client and a.status in ('booked', 'requested') and a.starts_at > now()
     and (p_pet is null or exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p_pet))
   order by a.starts_at;
$$;

-- What each visit would cost to cancel right now (normal rule). Shared visits (the pet comes off, the visit stays) = no fee.
create or replace function private.cancel_all_preview(p_client uuid, p_pet uuid, p_reason text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v record; d jsonb; fee numeric; out jsonb := '[]'::jsonb; total numeric := 0; pets text;
begin
  for v in select * from private.cancel_all_visits(p_client, p_pet) loop
    fee := 0;
    if v.status = 'booked' and not v.shared and coalesce(p_reason, '') <> 'passed_away' then
      d := private.fee_decision(v.id, 'cancel', null);
      fee := case when (d ->> 'pass_available')::boolean then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end;
    end if;
    select string_agg(distinct pp.name, ' & ') into pets
      from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = v.id;
    out := out || jsonb_build_object('id', v.id, 'starts_at', v.starts_at, 'status', v.status, 'shared', v.shared,
      'pets', coalesce(pets, ''), 'fee', fee,
      'when', to_char(v.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'));
    total := total + fee;
  end loop;
  return jsonb_build_object('ok', true, 'visits', out, 'fees_total', total);
end;
$$;
revoke all on function private.cancel_all_reason(text), private.cancel_all_visits(uuid, uuid), private.cancel_all_preview(uuid, uuid, text) from public;

-- THE engine. p_visits: only these visit ids (null = all of them). p_charge: put fees on file (false = kept as waived).
create or replace function private.cancel_all_core(p_client uuid, p_pet uuid, p_scope text, p_reason text, p_detail text,
                                                   p_pet_status text, p_visits uuid[], p_charge boolean, p_by_client boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients; pet public.pets; v record; d jsonb; fee numeric; bal uuid; total numeric := 0;
  visits jsonb := '[]'::jsonb; removed jsonb := '[]'::jsonb; pets_before jsonb := '[]'::jsonb;
  label text := private.cancel_all_reason(p_reason); act uuid; todo uuid; n integer := 0; nfee numeric;
  old_nt text := coalesce(current_setting('app.no_texts', true), '');
  who uuid := case when private.is_staff() then (select auth.uid()) end;
begin
  select * into c from public.clients where id = p_client for update;
  if c.id is null then raise exception 'Client not found.'; end if;
  if label is null then raise exception 'Pick a reason first.'; end if;
  if p_scope not in ('visits', 'pet', 'client') then raise exception 'bad_scope'; end if;
  if p_pet is not null then
    select * into pet from public.pets where id = p_pet and client_id = p_client;
    if pet.id is null then raise exception 'That pet isn''t on this client.'; end if;
  end if;
  if p_scope = 'pet' and pet.id is null then raise exception 'Pick the pet first.'; end if;
  if p_scope = 'pet' and coalesce(p_pet_status, '') not in ('passed_away', 'archived') then raise exception 'bad_pet_status'; end if;

  perform set_config('app.no_texts', 'on', true);   -- no cancel texts or notices while this runs
  for v in select * from private.cancel_all_visits(p_client, case when p_scope = 'client' then null else p_pet end) loop
    continue when p_visits is not null and not (v.id = any (p_visits));
    fee := 0; bal := null;
    if v.shared and p_scope <> 'client' then
      -- Shared visit: only this pet comes off; the rest of the visit stays booked. The line is kept here.
      removed := removed || coalesce((select jsonb_agg(to_jsonb(i)) from public.appointment_items i
                                       where i.appointment_id = v.id and i.pet_id = p_pet), '[]'::jsonb);
      delete from public.appointment_items where appointment_id = v.id and pet_id = p_pet;
    elsif v.status = 'booked' then
      d := private.fee_decision(v.id, 'cancel', null);
      nfee := case when p_reason = 'passed_away' then 0
                   when (d ->> 'pass_available')::boolean then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end;
      if p_reason = 'passed_away' then
        update public.appointments set status = 'cancelled', cancelled_at = now(),
               cancel_reason = left('Cancel all: ' || label || coalesce(' (' || nullif(btrim(p_detail), '') || ')', ''), 500)
         where id = v.id;
      else
        fee := private.cancel_core(v.id, nfee, left('Cancel all: ' || label || coalesce(' (' || nullif(btrim(p_detail), '') || ')', ''), 500), null, true);
        select id into bal from public.balances where appointment_id = v.id and kind = 'cancellation_fee' and status = 'open'
         order by created_at desc limit 1;
        if fee > 0 and not coalesce(p_charge, true) then
          update public.balances set status = 'waived', resolved_at = now(), reason = coalesce(reason, '') || ' · cancel all: staff chose not to charge'
           where id = bal;
          fee := 0;
        elsif fee > 0 then
          update public.balances set reason = coalesce(reason, '') || ' · cancel all: on file, not chased (sort out if they come back)'
           where id = bal;
        end if;
      end if;
    else
      update public.appointments set status = 'cancelled', cancelled_at = now(),
             cancel_reason = left('Cancel all: ' || label, 500) where id = v.id;
    end if;
    update public.messages set status = 'cancelled', error = 'Cancel all: ' || label where appointment_id = v.id and status = 'queued';
    visits := visits || jsonb_build_object('id', v.id, 'status', v.status, 'shared', v.shared and p_scope <> 'client',
                                           'fee', fee, 'balance', bal);
    total := total + fee; n := n + 1;
  end loop;

  -- Statuses.
  if p_scope = 'pet' then
    pets_before := jsonb_build_array(jsonb_build_object('id', pet.id, 'status', pet.status));
    update public.pets set status = p_pet_status where id = pet.id;
    perform private.cancel_all_log(p_client, pet.id, 'Status', pet.status, p_pet_status || ' (' || label || ')');
  elsif p_scope = 'client' then
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status)), '[]'::jsonb) into pets_before
      from public.pets where client_id = p_client and status = 'active';
    if pet.id is not null and p_pet_status = 'passed_away' then
      update public.pets set status = 'passed_away' where id = pet.id and status = 'active';
    end if;
    update public.pets set status = 'archived' where client_id = p_client and status = 'active';
    update public.clients set status = 'archived', inactive_reason = label || coalesce(': ' || nullif(btrim(p_detail), ''), ''),
           inactive_at = now() where id = p_client;
    perform private.cancel_all_log(p_client, null, 'Status', c.status, 'inactive (' || label || ')');
  end if;
  perform set_config('app.no_texts', old_nt, true);

  -- Passed away: a to-do so a card and flowers go to the family (Ellice, Dec 17).
  if p_reason = 'passed_away' and pet.id is not null then
    insert into public.tasks (title, every_days, priority, notes, active)
    values (left('Card and flowers for ' || pet.name || '''s family (' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ')', 200),
            null, 'high', left('Added by cancel all. Address: ' || coalesce(nullif(btrim(c.address), ''), 'not on file'), 500), true)
    returning id into todo;
  end if;

  insert into public.cancel_all_actions (client_id, pet_id, scope, reason, reason_detail, by_staff, by_client, visits, removed_items,
                                         pets_before, client_before, fees_total, todo_id)
  values (p_client, pet.id, p_scope, p_reason, nullif(btrim(coalesce(p_detail, '')), ''), who, coalesce(p_by_client, false),
          visits, removed, pets_before,
          case when p_scope = 'client' then jsonb_build_object('status', c.status, 'inactive_reason', c.inactive_reason, 'inactive_at', c.inactive_at) end,
          total, todo)
  returning id into act;
  return jsonb_build_object('ok', true, 'action', act, 'cancelled', n, 'fees_total', total);
end;
$$;
revoke all on function private.cancel_all_core(uuid, uuid, text, text, text, text, uuid[], boolean, boolean) from public, anon, authenticated;

-- ---------- Staff ----------
create or replace function public.staff_cancel_all_preview(p_client uuid, p_pet uuid default null, p_reason text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return private.cancel_all_preview(p_client, p_pet, p_reason);
end;
$$;

-- p: {client, pet?, scope: visits|pet|client, reason, detail?, pet_status?: passed_away|archived, visits?: [ids], charge?: true}
create or replace function public.staff_cancel_all(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ids uuid[];
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if jsonb_typeof(p -> 'visits') = 'array' then
    select coalesce(array_agg(x::uuid), '{}') into ids from jsonb_array_elements_text(p -> 'visits') x;
  end if;
  return private.cancel_all_core((p ->> 'client')::uuid, nullif(p ->> 'pet', '')::uuid, p ->> 'scope', p ->> 'reason', p ->> 'detail',
                                 p ->> 'pet_status', ids, coalesce((p ->> 'charge')::boolean, true), false);
end;
$$;

-- Undo (30 days): visits come back if their time is still free, pet lines go back, statuses go back.
create or replace function public.staff_cancel_all_undo(p_action uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  act public.cancel_all_actions; v jsonb; a public.appointments; back integer := 0; clashes text[] := '{}';
  r jsonb; old_nt text := coalesce(current_setting('app.no_texts', true), '');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into act from public.cancel_all_actions where id = p_action for update;
  if act.id is null then raise exception 'Not found.'; end if;
  if act.undone_at is not null then raise exception 'Already undone.'; end if;
  if act.created_at < now() - interval '30 days' then raise exception 'Undo is only possible for 30 days. Use "Make active again" and book again.'; end if;
  perform set_config('app.no_texts', 'on', true);
  for v in select * from jsonb_array_elements(act.visits) loop
    select * into a from public.appointments where id = (v ->> 'id')::uuid;
    continue when a.id is null;
    if (v ->> 'shared')::boolean then
      -- Put the pet's line(s) back on the visit if it still happens.
      if a.status in ('booked', 'requested') then
        for r in select * from jsonb_array_elements(act.removed_items) x where (x ->> 'appointment_id')::uuid = a.id loop
          insert into public.appointment_items select * from jsonb_populate_record(null::public.appointment_items, r)
          on conflict (id) do nothing;
        end loop;
        back := back + 1;
      else
        clashes := clashes || to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM') || ' (visit no longer booked)';
      end if;
      continue;
    end if;
    continue when a.status <> 'cancelled';
    if a.starts_at <= now() then
      clashes := clashes || to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM') || ' (already passed)';
      continue;
    end if;
    if exists (select 1 from public.appointments b join public.appointment_staff sb on sb.appointment_id = b.id
                where b.id <> a.id and b.status = 'booked' and b.starts_at < a.ends_at and b.ends_at > a.starts_at
                  and sb.staff_id in (select staff_id from public.appointment_staff where appointment_id = a.id)) then
      clashes := clashes || to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM') || ' (time taken)';
      continue;
    end if;
    update public.appointments set status = v ->> 'status', cancelled_at = null, cancel_reason = null where id = a.id;
    -- The fee for that cancel no longer applies: kept on file as waived.
    update public.balances set status = 'waived', resolved_at = now(), reason = coalesce(reason, '') || ' · cancel all undone'
     where appointment_id = a.id and kind = 'cancellation_fee' and status = 'open';
    back := back + 1;
  end loop;
  for r in select * from jsonb_array_elements(act.pets_before) loop
    update public.pets set status = r ->> 'status' where id = (r ->> 'id')::uuid;
  end loop;
  if act.client_before is not null then
    update public.clients set status = act.client_before ->> 'status', inactive_reason = act.client_before ->> 'inactive_reason',
           inactive_at = (act.client_before ->> 'inactive_at')::timestamptz where id = act.client_id;
  end if;
  if act.todo_id is not null then update public.tasks set active = false, last_done = current_date where id = act.todo_id and active; end if;
  perform set_config('app.no_texts', old_nt, true);
  update public.cancel_all_actions set undone_at = now(), undone_by = (select auth.uid()),
         undo_note = case when cardinality(clashes) > 0 then 'Not put back: ' || array_to_string(clashes, '; ') end
   where id = act.id;
  perform private.cancel_all_log(act.client_id, act.pet_id, 'Status', 'cancel all', 'undone');
  return jsonb_build_object('ok', true, 'restored', back, 'not_restored', to_jsonb(clashes));
end;
$$;

-- Make a client (and/or one pet) active again, any time.
create or replace function public.staff_make_active(p_client uuid, p_pet uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients; pet public.pets;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client;
  if c.id is null or c.merged_into is not null then raise exception 'Client not found.'; end if;
  if p_pet is not null then
    select * into pet from public.pets where id = p_pet and client_id = p_client;
    if pet.id is null or pet.merged_into is not null then raise exception 'That pet isn''t on this client.'; end if;
    update public.pets set status = 'active' where id = pet.id;
    perform private.cancel_all_log(p_client, pet.id, 'Status', pet.status, 'active');
  end if;
  if c.status <> 'active' then
    update public.clients set status = 'active', inactive_reason = null, inactive_at = null where id = c.id;
    perform private.cancel_all_log(p_client, null, 'Status', 'inactive', 'active');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- Goodbye text: one per cancel all, staff tap only, and only once Ellice switches the wording on.
create or replace function private.goodbye_text(p_action uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare act public.cancel_all_actions; c public.clients; s jsonb; t text; pets text;
begin
  select * into act from public.cancel_all_actions where id = p_action;
  if act.id is null then return null; end if;
  select * into c from public.clients where id = act.client_id;
  select value into s from public.app_settings where key = 'goodbye_texts';
  t := case when act.reason = 'passed_away' then s ->> 'passed'
            when act.reason = 'taking_a_break' then s ->> 'break' else s ->> 'sorry' end;
  if act.pet_id is not null then select name into pets from public.pets where id = act.pet_id;
  else select string_agg(name, ' & ' order by name) into pets from public.pets
        where id in (select (x ->> 'id')::uuid from jsonb_array_elements(act.pets_before) x);
  end if;
  return replace(replace(t, '{name}', coalesce(c.first_name, '')), '{pet}', coalesce(pets, 'your pet'));
end;
$$;
revoke all on function private.goodbye_text(uuid) from public, anon, authenticated;

create or replace function public.staff_goodbye_text(p_action uuid, p_send boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare act public.cancel_all_actions; body text; ok boolean;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into act from public.cancel_all_actions where id = p_action;
  if act.id is null then raise exception 'Not found.'; end if;
  body := private.goodbye_text(p_action);
  ok := coalesce((select (value ->> 'on')::boolean from public.app_settings where key = 'goodbye_texts'), false);
  if not p_send then return jsonb_build_object('ok', true, 'body', body, 'on', ok, 'sent', act.message_sent_at is not null); end if;
  if not ok then raise exception 'Goodbye texts are off until Ellice OKs the wording.'; end if;
  if act.message_sent_at is not null then raise exception 'Already sent.'; end if;
  perform public.staff_send_text(act.client_id, body, null, null);
  update public.cancel_all_actions set message_sent_at = now() where id = act.id;
  return jsonb_build_object('ok', true, 'sent', true);
end;
$$;

-- SH-4: the CLIENTS lists, worked out in one place. p_mode: 'active' or 'archived'.
create or replace function public.staff_client_list(p_mode text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((
    with last as (select client_id, max(starts_at) as last_done from public.appointments where status = 'done' group by client_id),
         nxt as (select client_id, min(starts_at) as next_at from public.appointments
                  where status = 'booked' and starts_at > now() group by client_id)
    select jsonb_agg(jsonb_build_object('id', c.id, 'first_name', c.first_name, 'last_name', c.last_name, 'phone', c.phone,
             'status', c.status, 'inactive_reason', c.inactive_reason, 'inactive_at', c.inactive_at,
             'last_done', l.last_done, 'next_at', n.next_at,
             'pets', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'species', p.species, 'status', p.status) order by p.name)
                                 from public.pets p where p.client_id = c.id and p.merged_into is null), '[]'::jsonb))
           order by c.last_name nulls last, c.first_name)
      from public.clients c
      left join last l on l.client_id = c.id
      left join nxt n on n.client_id = c.id
     where c.merged_into is null
       and case when p_mode = 'active'
                  then c.status = 'active' and (l.last_done >= now() - interval '365 days' or n.next_at is not null)
                else (c.status = 'active' and n.next_at is null
                      and l.last_done < now() - interval '365 days' and l.last_done >= now() - interval '730 days')
                  or (c.status = 'archived' and (c.inactive_at is not null or l.last_done >= now() - interval '730 days'))
           end), '[]'::jsonb);
end;
$$;

revoke all on function public.staff_cancel_all_preview(uuid, uuid, text), public.staff_cancel_all(jsonb),
  public.staff_cancel_all_undo(uuid), public.staff_make_active(uuid, uuid), public.staff_goodbye_text(uuid, boolean),
  public.staff_client_list(text) from public, anon;
grant execute on function public.staff_cancel_all_preview(uuid, uuid, text), public.staff_cancel_all(jsonb),
  public.staff_cancel_all_undo(uuid), public.staff_make_active(uuid, uuid), public.staff_goodbye_text(uuid, boolean),
  public.staff_client_list(text) to authenticated;

-- ---------- The old quiet-removal buttons now run through the engine (recorded, undoable, nothing deleted) ----------
create or replace function private.retire_pet(p_pet uuid, p_status text, p_why text) returns integer
language plpgsql security definer set search_path = '' as $$
declare pet public.pets; r jsonb;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then return 0; end if;
  r := private.cancel_all_core(pet.client_id, pet.id, 'pet', case when p_status = 'passed_away' then 'passed_away' else 'rehomed' end,
                               null, p_status, null, false, not private.is_staff());
  return (r ->> 'cancelled')::int;
end;
$$;
revoke all on function private.retire_pet(uuid, text, text) from public;

create or replace function private.retire_client(p_client uuid, p_why text) returns integer
language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  r := private.cancel_all_core(p_client, null, 'client', 'moved_away', null, null, null, false, false);
  return (r ->> 'cancelled')::int;
end;
$$;
revoke all on function private.retire_client(uuid, text) from public;

-- ---------- Clients ----------
-- An inactive (archived, not merged) household found by its link code.
create or replace function private.client_inactive_by_code(p_code text)
returns public.clients language plpgsql stable security definer set search_path = '' as $$
declare code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')); c public.clients;
begin
  if length(code) <> 10 then return null; end if;
  select * into c from public.clients where link_code = code and status = 'archived' and merged_into is null;
  if c.id is not null and not private.client_link_ok(c.id) then return null; end if;
  return c;
end;
$$;
revoke all on function private.client_inactive_by_code(text) from public;

-- What the client sees before cancelling everything: each visit and any fee.
create or replace function public.site_cancel_all_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); pet uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if p ->> 'reason' in ('passed_away', 'rehomed') then
    begin
      select id into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
    end;
    if pet is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  end if;
  -- Their pets too (the client screen needs the ids to pick which pet passed away or was rehomed).
  return private.cancel_all_preview(c.id, pet, p ->> 'reason') || jsonb_build_object('pets',
    coalesce((select jsonb_agg(jsonb_build_object('id', pp.id, 'name', pp.name) order by pp.name) from public.pets pp
               where pp.client_id = c.id and pp.status = 'active' and pp.merged_into is null), '[]'::jsonb));
end;
$$;

-- The client cancels everything. Passed away / rehomed: that pet only (it comes off, nothing else changes).
-- Moved away / not coming back / not happy: the household becomes inactive. Taking a break / other: visits only.
-- They must have seen the same total fee (else 'fee_changed').
create or replace function public.site_cancel_all(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code'); why text := p ->> 'reason'; pet public.pets;
  prev jsonb; r jsonb; scope text; detail text := left(nullif(btrim(coalesce(p ->> 'detail', '')), ''), 500);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if private.cancel_all_reason(why) is null then return jsonb_build_object('ok', false, 'error', 'reason'); end if;
  if (p ->> 'acknowledged') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'acknowledge'); end if;
  if why in ('passed_away', 'rehomed') then
    begin
      select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
    end;
    if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
    scope := 'pet';
  elsif why in ('moved_away', 'not_coming_back', 'not_happy') then scope := 'client';
  else scope := 'visits';
  end if;
  prev := private.cancel_all_preview(c.id, pet.id, why);
  if (prev ->> 'fees_total')::numeric is distinct from coalesce((p ->> 'fee')::numeric, -1) then
    return jsonb_build_object('ok', false, 'error', 'fee_changed', 'fees_total', (prev ->> 'fees_total')::numeric);
  end if;
  r := private.cancel_all_core(c.id, pet.id, scope, why, detail,
                               case why when 'passed_away' then 'passed_away' when 'rehomed' then 'archived' end, null, true, true);
  -- Ellice sees it as a client request card (with the reason and anything they told us).
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('pet', pet.name,
    'notes', 'Cancelled all upcoming visits online' || coalesce(' for ' || pet.name, '') || ': ' || private.cancel_all_reason(why)
             || coalesce(' — "' || detail || '"', '')
             || ' · ' || (r ->> 'cancelled') || ' visit' || case when (r ->> 'cancelled')::int = 1 then '' else 's' end
             || case when (r ->> 'fees_total')::numeric > 0 then ' · fee on file ' || private.money_text((r ->> 'fees_total')::numeric) || ' (not chased)' else '' end
             || case when scope = 'client' then ' · household now inactive' else '' end
             || case when why = 'passed_away' then ' · card and flowers added to the to-do list' else '' end
             || ' (no texts sent)'));
  return jsonb_build_object('ok', true, 'cancelled', (r ->> 'cancelled')::int, 'fees_total', (r ->> 'fees_total')::numeric,
                            'inactive', scope = 'client', 'pet', pet.name);
end;
$$;

-- The client's online "passed away / rehomed" goes through the engine too (via retire_pet), unchanged for them.

-- Signing in: an inactive household is found too, so they can choose to come back.
create or replace function public.claim_my_client()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := (select auth.uid());
  mail text;
  c public.clients;
begin
  if uid is null then return jsonb_build_object('ok', false, 'error', 'signin'); end if;
  if exists (select 1 from public.staff where id = uid and active and link_code is not null) then
    return (select jsonb_build_object('ok', true, 'code', s.link_code, 'name', s.display_name) from public.staff s where s.id = uid);
  end if;
  select * into c from public.clients where auth_user_id = uid and status in ('active', 'archived') and merged_into is null
   order by (status = 'active') desc limit 1;
  if c.id is null then
    select lower(btrim(email)) into mail from auth.users where id = uid;
    if mail is null or mail = '' then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
    select * into c from public.clients cl
     where lower(btrim(cl.email)) = mail and cl.status in ('active', 'archived') and cl.merged_into is null and cl.auth_user_id is null
     order by (cl.status = 'active') desc,
              (select max(a.starts_at) from public.appointments a where a.client_id = cl.id) desc nulls last, cl.created_at desc
     limit 1;
    if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
    update public.clients set auth_user_id = uid where id = c.id;
  end if;
  return jsonb_build_object('ok', true, 'code', c.link_code, 'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
                            'inactive', c.status <> 'active');
end;
$$;

-- "Welcome back": what an inactive client sees. Never reactivates by itself.
create or replace function public.site_welcome(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_inactive_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'inactive', true, 'name', c.first_name,
    'pets', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species) order by p.name)
                        from public.pets p where p.client_id = c.id and p.status = 'archived' and p.merged_into is null
                         and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

-- They chose "Yes, I want to book again". p: {code, yes: true, pets: [ids]}. A pet that passed away never comes back here.
create or replace function public.site_welcome_back(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_inactive_by_code(p ->> 'code'); ids uuid[]; names text; owing numeric;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if (p ->> 'yes') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'choose'); end if;
  begin
    select coalesce(array_agg(x::uuid), '{}') into ids
      from jsonb_array_elements_text(case when jsonb_typeof(p -> 'pets') = 'array' then p -> 'pets' else '[]'::jsonb end) x;
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  update public.pets set status = 'active'
   where client_id = c.id and id = any (ids) and status = 'archived' and merged_into is null;
  select string_agg(name, ' & ' order by name) into names from public.pets where client_id = c.id and id = any (ids) and status = 'active';
  update public.clients set status = 'active', inactive_reason = null, inactive_at = null where id = c.id;
  perform private.cancel_all_log(c.id, null, 'Status', 'inactive', 'active (client chose to come back)');
  select coalesce(sum(amount), 0) into owing from public.balances where client_id = c.id and status = 'open';
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('notes',
    'Came back: chose "book again" online' || coalesce(' for ' || names, '')
    || coalesce(' (was inactive: ' || c.inactive_reason || ')', '')
    || case when owing > 0 then ' · fee on file ' || private.money_text(owing) || ': sort it out with them' else '' end));
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.site_cancel_all_preview(jsonb), public.site_cancel_all(jsonb), public.site_welcome(text),
  public.site_welcome_back(jsonb) from public;
grant execute on function public.site_cancel_all_preview(jsonb), public.site_cancel_all(jsonb), public.site_welcome(text),
  public.site_welcome_back(jsonb) to anon, authenticated;
