-- Paste-in 102: the Blocked list (instant booking plan, step 4).
--
-- What it does (Ellice, Dec 12):
-- 1. Staff can BLOCK a client from the client page (Details tab) with a private reason, and UNBLOCK later.
--    Every block / unblock is kept in a record (who, when, why). Only staff can see the reasons.
-- 2. A blocked client can't book online (booking screen, pre-booked schedule, or by text). They see a
--    polite "please text or call us" with no reason given. The text helper passes them to you.
--    They can still cancel or move a visit they already have.
-- 3. Visits already booked STAY. When you block, you're told how many are coming up so you can review them.
-- 4. More > Blocked clients: everyone blocked (with the reason), plus "To review": clients with 3 or more
--    missed visits in the last 12 months. The system never blocks anyone by itself.
--    "Missed" = no-shows + cancels or moves with under 48 hours' notice (the same events that break the
--    VIP streak; salon-asked changes, VIP-pass-covered changes and old DaySmart history don't count).
-- Staff can still book a blocked client themselves (the client page shows a red "Blocked" badge).

alter table public.clients add column if not exists blocked_at timestamptz;
comment on column public.clients.blocked_at is 'Set when staff block the client (paste-in 102). The reason is in client_blocks (staff only).';

create table if not exists public.client_blocks (
  id         uuid primary key default gen_random_uuid(),
  client_id  uuid not null references public.clients (id) on delete cascade,
  action     text not null check (action in ('block', 'unblock')),
  reason     text not null,
  at         timestamptz not null default now(),
  by_staff   uuid references public.staff (id) on delete set null
);
create index if not exists client_blocks_client on public.client_blocks (client_id, at);
comment on table public.client_blocks is 'Every block / unblock of a client, with the private reason (paste-in 102). Staff read only.';
alter table public.client_blocks enable row level security;
drop policy if exists "staff: read" on public.client_blocks;
create policy "staff: read" on public.client_blocks for select to authenticated using ((select private.is_staff()));
revoke all on public.client_blocks from anon, authenticated;
grant select on public.client_blocks to authenticated;

-- ---------- Missed visits in the last 12 months (one definition, reused by steps 5 and 7) ----------
create or replace function private.missed_visits(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with ev as (
    select c.kind from public.visit_changes c
     where c.client_id = p_client and c.at > now() - interval '12 months'
       and not c.salon_asked and c.source <> 'daysmart'
       and (c.kind = 'no_show' or (c.kind in ('cancelled', 'moved') and c.notice_hours < 48))
       and not exists (select 1 from public.balances b where b.appointment_id = c.appointment_id and b.status = 'waived'
                        and b.reason like 'VIP life happens pass%'))
  select jsonb_build_object('no_shows', count(*) filter (where kind = 'no_show'),
                            'late', count(*) filter (where kind <> 'no_show'),
                            'total', count(*))
    from ev
$$;
revoke all on function private.missed_visits(uuid) from public;

-- ---------- The booking gate (step 5 adds the unpaid no-show fee here) ----------
-- null = fine to book online; otherwise the answer to send back to the client's page.
create or replace function private.booking_gate(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when exists (select 1 from public.clients where id = p_client and blocked_at is not null)
              then jsonb_build_object('ok', false, 'error', 'blocked') end
$$;
revoke all on function private.booking_gate(uuid) from public;

-- ---------- Staff: block / unblock ----------
create or replace function public.staff_block_client(p_client uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients; why text := left(nullif(btrim(coalesce(p_reason, '')), ''), 500); upcoming int;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if why is null then raise exception 'reason_needed' using hint = 'Add a short private reason.'; end if;
  select * into c from public.clients where id = p_client for update;
  if c.id is null then raise exception 'notfound' using hint = 'That client wasn''t found.'; end if;
  if c.blocked_at is not null then raise exception 'already_blocked' using hint = 'This client is already blocked.'; end if;
  update public.clients set blocked_at = now() where id = p_client;
  insert into public.client_blocks (client_id, action, reason, by_staff) values (p_client, 'block', why, (select auth.uid()));
  select count(*) into upcoming from public.appointments
   where client_id = p_client and status in ('booked', 'requested') and starts_at > now();
  return jsonb_build_object('ok', true, 'upcoming', upcoming);
end;
$$;

create or replace function public.staff_unblock_client(p_client uuid, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client for update;
  if c.id is null or c.blocked_at is null then raise exception 'not_blocked' using hint = 'This client isn''t blocked.'; end if;
  update public.clients set blocked_at = null where id = p_client;
  insert into public.client_blocks (client_id, action, reason, by_staff)
  values (p_client, 'unblock', coalesce(left(nullif(btrim(coalesce(p_reason, '')), ''), 500), 'Unblocked'), (select auth.uid()));
  return jsonb_build_object('ok', true);
end;
$$;

-- One client: blocked or not, the latest reason, the record, and their missed visits.
create or replace function public.staff_block_status(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'blocked_at', (select blocked_at from public.clients where id = p_client),
    'missed', private.missed_visits(p_client),
    'history', coalesce((select jsonb_agg(jsonb_build_object('action', b.action, 'reason', b.reason, 'at', b.at,
                                                             'by', s.display_name) order by b.at desc)
                           from public.client_blocks b left join public.staff s on s.id = b.by_staff
                          where b.client_id = p_client), '[]'::jsonb));
end;
$$;

-- More > Blocked clients.
create or replace function public.staff_blocked_list()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'blocked', coalesce((select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')), 'phone', c.phone,
        'since', c.blocked_at,
        'reason', (select b.reason from public.client_blocks b where b.client_id = c.id and b.action = 'block' order by b.at desc limit 1),
        'upcoming', (select count(*) from public.appointments a where a.client_id = c.id and a.status in ('booked', 'requested') and a.starts_at > now()))
        order by c.blocked_at desc)
      from public.clients c where c.blocked_at is not null), '[]'::jsonb),
    'review', coalesce((select jsonb_agg(jsonb_build_object(
        'id', x.id, 'name', x.name, 'phone', x.phone, 'missed', x.m) order by (x.m ->> 'total')::int desc, x.name)
      from (select c.id, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) as name, c.phone, private.missed_visits(c.id) as m
              from public.clients c
             where c.blocked_at is null and c.status = 'active'
               and exists (select 1 from public.visit_changes v where v.client_id = c.id and v.at > now() - interval '12 months')) x
     where (x.m ->> 'total')::int >= 3), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_block_client(uuid, text), public.staff_unblock_client(uuid, text),
  public.staff_block_status(uuid), public.staff_blocked_list() from public, anon;
grant execute on function public.staff_block_client(uuid, text), public.staff_unblock_client(uuid, text),
  public.staff_block_status(uuid), public.staff_blocked_list() to authenticated;

-- ---------- Client side: the gate on every way to book ----------
-- 1. The booking screen (site_booking_options is the first thing it asks for).
create or replace function public.site_booking_options(p_code text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  g := private.booking_gate(c.id);
  if g is not null then return g; end if;
  return jsonb_build_object('ok', true,
    'mode', coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'coat', coalesce(p.coat_type, ''), 'weight', p.weight_lbs,
        'rabies', coalesce((select h.rabies_status from public.pet_health h where h.pet_id = p.id), 'unknown'),
        'months', private.pet_age_months(p.id),
        'groomDays', private.days_since_groom(p.id),
        'seen', exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                         where i.pet_id = p.id and a.status = 'done'),
        'suggested', (select i.service_id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = i.service_id
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = i.service_id
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and s.category in ('groom', 'bath_tidy', 'nails')
                        order by a.starts_at desc limit 1),
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price,
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                          and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$function$;

-- 2. Booking itself (the booking screen, "Pick another time", and texts all end here).
create or replace function public.site_book(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid; alt uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
  vip boolean := (p ->> 'vip') = 'true';
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if private.booking_gate(c.id) is not null then return private.booking_gate(c.id); end if;   -- blocked (102)
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    select * into svc from public.services where id = (p ->> 'service')::uuid and active and online_bookable and not needs_consult;
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if pet.id is null or svc.id is null or starts is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  if svc.species <> 'any' and svc.species <> pet.species then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  -- VIP free visit (nails, eyes & ears): only for members, once between grooms.
  if vip and (svc.id is distinct from private.vip_service() or private.vip_visit_status(pet.id) <> 'ok') then
    return jsonb_build_object('ok', false, 'error', 'vip');
  end if;
  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.client_starts(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;
  -- Shauntra's easy small dogs: a time only she has goes to her (never a time Ellice has free).
  alt := private.easy_dog_groomer(pet.id, svc.id, d);
  if svc.groomers_needed = 1 and alt is not null and not (alt = any (who))
     and not exists (select 1 from private.client_starts_for(pet.id, svc.id, d, who, false) t where t = starts) then
    who := array[alt];
    client_notes := concat_ws(E'\n', client_notes, 'Booked with Shauntra (easy small dog)'
      || case when (p ->> 'flagged') = 'true' then ': ⚠ flagged answers, check it suits Shauntra or move to Ellice' else '' end);
  end if;

  late := private.days_late_for(pet.id, d);
  price := case when vip then 0 else private.price_for(pet.id, svc.id, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and not pet.needs_both_groomers and (vip or pet.estimate_hold is null) and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes, perk)
  values (appt, pet.id, svc.id, case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end, price, svc.planned_minutes,
          case when vip then null when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end,
          case when vip then 'vip_visit' end);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;

  -- "Anything you don't want?" goes on the pet's staff notes too.
  if private.site_clean(p ->> 'dontWant') is not null then
    insert into public.pet_care_notes (pet_id, appointment_id, kind, body)
    values (pet.id, appt, 'owner_does_not_want', left(private.site_clean(p ->> 'dontWant'), 500));
  end if;

  -- A new client's first visit: tell the groomer(s) straight away, on the staff screen.
  if first_visit then
    foreach x in array who loop
      insert into public.staff_notes (author_id, to_id, body)
      values (null, x, left('🆕 New client booked online: ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' · '
        || pet.name || ' · ' || svc.name || ' · ' || to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
        || case when instant then '' else ' (waiting for approval)' end, 500));
    end loop;
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when pet.needs_both_groomers then 'Waiting for approval (' || pet.name || ' needs both Shauntra and Ellice: book you both)'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name);
end;
$function$;

-- 3. Approving a pre-booked schedule (changes requests still go through to you).
create or replace function public.site_plan_answer(p jsonb)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  plan public.schedule_plans; it record; got timestamptz; moved integer := 0; missed integer := 0; n integer := 0;
  petname text; g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into plan from public.schedule_plans where id = (p ->> 'plan')::uuid and client_id = c.id and status = 'sent';
  exception when others then return jsonb_build_object('ok', false, 'error', 'plan');
  end;
  if plan.id is null then return jsonb_build_object('ok', false, 'error', 'plan'); end if;
  select name into petname from public.pets where id = plan.pet_id;
  if (p ->> 'approve') = 'true' then
    g := private.booking_gate(c.id);
    if g is not null then return g; end if;
    for it in select * from public.schedule_plan_items where plan_id = plan.id order by starts_at loop
      got := private.book_plan_visit(plan, it.id, it.starts_at);
      if got is null then missed := missed + 1;
      else n := n + 1; if got <> it.starts_at then moved := moved + 1; end if; end if;
    end loop;
    update public.schedule_plans set status = 'approved', answered_at = now() where id = plan.id;
    insert into public.requests (kind, client_id, status, details)
    values ('appointment', c.id, case when missed > 0 then 'pending' else 'approved' end, jsonb_build_object(
      'pet', petname, 'online', true,
      'summary', 'Approved the pre-booked schedule: ' || n || ' visits booked'
                 || case when moved > 0 then ', ' || moved || ' moved to the closest open time' else '' end
                 || case when missed > 0 then ', ' || missed || ' could not be booked: please find times' else '' end,
      'booked', 'Pre-booked schedule approved online'));
    return jsonb_build_object('ok', true, 'booked', n, 'moved', moved, 'missed', missed);
  end if;
  update public.schedule_plans set status = 'changes', answered_at = now(), client_note = left(private.site_clean(p ->> 'note'), 1000)
   where id = plan.id;
  insert into public.requests (kind, client_id, status, details)
  values ('appointment', c.id, 'pending', jsonb_build_object('pet', petname,
    'summary', 'Asked for changes to the pre-booked schedule',
    'notes', coalesce(left(private.site_clean(p ->> 'note'), 1000), '(no note)')));
  return jsonb_build_object('ok', true, 'changes', true);
end;
$function$;

-- 4. Booking by text: a blocked client is passed to you ("I've passed this to Shauntra and Ellice").
create or replace function private.helper_book(c clients, p_phone text, s text_sessions, p_pick integer)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; appt uuid; petname text;
begin
  select name into petname from public.pets where id = (s.data ->> 'pet')::uuid;
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                           'start', start_txt, 'notes', 'Requested by text'));
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, (s.data ->> 'pet')::uuid, left(start_txt, 10)::date, 'taken');
    elsif r ->> 'error' = 'blocked' then
      delete from public.text_sessions where phone = p_phone;
      perform private.helper_reply('handoff', c, p_phone);
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  -- Always a request for staff OK (even where online booking would be instant).
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client'
   order by a.created_at desc limit 1;
  if r ->> 'status' = 'booked' then
    update public.appointments set status = 'requested' where id = appt;
    update public.requests set status = 'pending', details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  else
    update public.requests set details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  end if;
  -- The helper's own "requested" reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = appt and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply('requested', c, p_phone, jsonb_build_object('pet', petname,
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;
