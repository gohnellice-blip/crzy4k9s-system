-- =====================================================================
-- Client next steps (Ellice, Dec 5)
--
-- 1. PASSED AWAY / MOVED: removing a pet or a client is quiet.
--    * A client telling us online that a pet passed away (or was rehomed)
--      now removes that pet from every upcoming visit straight away. A visit
--      with no pets left is cancelled. No texts, no fees.
--    * Staff can do the same from an appointment: "Passed away",
--      "Rehomed" (pet) or "Moved away" (whole household).
--    * Nothing is deleted: pets and clients are archived, history stays.
-- 2. SECOND MOBILE NUMBER: a client can add a name and number that also
--    gets reminder and ready-for-pickup texts. That person can confirm,
--    cancel and accept fees by text on the client's behalf (the client
--    agrees to this when adding them). STOP from them only stops theirs.
-- 3. SOMEONE ELSE PICKING UP: a name and number on one upcoming visit. They
--    get the ready-for-pickup text for that visit; their replies come to
--    Shauntra and Ellice (no automatic answers).
-- =====================================================================

alter table public.clients add column if not exists text_alt_name text;
alter table public.clients add column if not exists text_alt_phone text;
alter table public.clients add column if not exists text_alt_on boolean not null default false;
alter table public.clients add column if not exists text_alt_added_at timestamptz;
comment on column public.clients.text_alt_phone is 'Second mobile for reminders and ready texts. Can confirm/cancel/accept fees for the client (client agreed when adding).';
alter table public.appointments add column if not exists pickup_name text;
alter table public.appointments add column if not exists pickup_phone text;
comment on column public.appointments.pickup_phone is 'Someone else picking up this visit: gets the ready text.';
alter table public.messages add column if not exists copy_of uuid references public.messages (id) on delete cascade;
comment on column public.messages.copy_of is 'A copy of this text sent to a second number or pickup person.';

update public.app_settings set value = value || jsonb_build_object(
  'ready_pickup', 'Hi {name}! {pets} is all done and ready for pickup at 45 Grist Mill Rd, Unit 11. Thank you! - Crzy4k9s & Cats 2 (calls: {calls})')
 where key = 'text_templates';

-- ---------- 1. quiet removal ----------
create or replace function private.retire_pet(p_pet uuid, p_status text, p_why text) returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; n integer := 0; old text := coalesce(current_setting('app.no_texts', true), '');
begin
  perform set_config('app.no_texts', 'on', true);       -- no cancel texts or notices of any kind
  for a in
    select distinct ap.id from public.appointments ap join public.appointment_items i on i.appointment_id = ap.id
     where i.pet_id = p_pet and ap.status in ('booked', 'requested') and ap.starts_at > now()
  loop
    delete from public.appointment_items where appointment_id = a.id and pet_id = p_pet;
    update public.messages set status = 'cancelled', error = p_why where appointment_id = a.id and status = 'queued';
    if not exists (select 1 from public.appointment_items where appointment_id = a.id) then
      update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = p_why where id = a.id;
    end if;
    n := n + 1;
  end loop;
  update public.pets set status = p_status where id = p_pet;
  perform set_config('app.no_texts', old, true);
  return n;
end;
$$;
revoke all on function private.retire_pet(uuid, text, text) from public;

create or replace function private.retire_client(p_client uuid, p_why text) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer; old text := coalesce(current_setting('app.no_texts', true), '');
begin
  perform set_config('app.no_texts', 'on', true);
  update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = p_why
   where client_id = p_client and status in ('booked', 'requested') and starts_at > now();
  get diagnostics n = row_count;
  update public.messages set status = 'cancelled', error = p_why where client_id = p_client and status = 'queued';
  update public.pets set status = 'archived' where client_id = p_client and status = 'active';
  update public.clients set status = 'archived' where id = p_client;
  perform set_config('app.no_texts', old, true);
  return n;
end;
$$;
revoke all on function private.retire_client(uuid, text) from public;

-- Client tells us online: the pet comes off upcoming visits right away.
create or replace function public.site_pet_gone(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; why text := p ->> 'reason'; n integer;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if why not in ('passed_away', 'rehomed') then return jsonb_build_object('ok', false, 'error', 'reason'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  n := private.retire_pet(pet.id, case why when 'passed_away' then 'passed_away' else 'archived' end,
         case why when 'passed_away' then 'Passed away (told us online): removed quietly' else 'Rehomed (told us online): removed quietly' end);
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('pet', pet.name,
    'notes', case why when 'passed_away' then pet.name || ' has passed away (told us online).'
                      else pet.name || ' is no longer with this client (told us online).' end
             || case when n > 0 then ' Removed from ' || n || ' upcoming visit' || case when n > 1 then 's' else '' end
                     || ' (no texts sent). Check the times of any visits that still have other pets.' else '' end));
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.site_pet_gone(jsonb) from public;
grant execute on function public.site_pet_gone(jsonb) to anon, authenticated;

-- Staff: passed away / rehomed (one pet) or moved away (whole household).
create or replace function public.staff_retire(p_kind text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_kind = 'pet_passed' then n := private.retire_pet(p_id, 'passed_away', 'Passed away: removed quietly');
  elsif p_kind = 'pet_rehomed' then n := private.retire_pet(p_id, 'archived', 'Rehomed: removed quietly');
  elsif p_kind = 'client_moved' then n := private.retire_client(p_id, 'Moved away: removed quietly');
  else raise exception 'bad_kind';
  end if;
  return jsonb_build_object('ok', true, 'removed', n);
end;
$$;
revoke all on function public.staff_retire(text, uuid) from public, anon;
grant execute on function public.staff_retire(text, uuid) to authenticated;

-- ---------- 2. second number ----------
create or replace function public.site_texts(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'on', c.text_consent and c.text_stopped_at is null,
    'stopped', c.text_stopped_at is not null, 'phone', coalesce(c.phone, ''),
    'alt', case when c.text_alt_phone is not null then jsonb_build_object('name', c.text_alt_name, 'phone', c.text_alt_phone, 'on', c.text_alt_on) end);
end;
$$;

create or replace function public.site_set_alt(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code');
        nm text := nullif(left(btrim(coalesce(p ->> 'name', '')), 60), '');
        ph text := nullif(btrim(coalesce(p ->> 'phone', '')), '');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if coalesce((p ->> 'remove')::boolean, false) then
    update public.messages set status = 'cancelled', error = 'Second number removed by the client'
     where client_id = c.id and status = 'queued' and copy_of is not null and private.e164(phone) = private.e164(c.text_alt_phone);
    update public.clients set text_alt_name = null, text_alt_phone = null, text_alt_on = false, text_alt_added_at = null where id = c.id;
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('notes', 'Removed their second texting number online.'));
    return public.site_texts(p ->> 'code');
  end if;
  if nm is null then return jsonb_build_object('ok', false, 'error', 'name'); end if;
  if private.e164(ph) is null then return jsonb_build_object('ok', false, 'error', 'phone'); end if;
  if private.e164(ph) = private.e164(c.phone) then return jsonb_build_object('ok', false, 'error', 'same'); end if;
  if not coalesce((p ->> 'agree')::boolean, false) then return jsonb_build_object('ok', false, 'error', 'agree'); end if;
  update public.clients set text_alt_name = nm, text_alt_phone = ph, text_alt_on = true, text_alt_added_at = now() where id = c.id;
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('notes', 'Added a second texting number online: ' || nm || ', ' || ph
    || '. They agreed this person can confirm, cancel and accept fees by text on their behalf.'));
  return public.site_texts(p ->> 'code');
end;
$$;
revoke all on function public.site_set_alt(jsonb) from public;
grant execute on function public.site_set_alt(jsonb) to anon, authenticated;

-- ---------- 3. someone else picking up ----------
create or replace function public.site_pickup(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments;
        nm text := nullif(left(btrim(coalesce(p ->> 'name', '')), 60), '');
        ph text := nullif(btrim(coalesce(p ->> 'phone', '')), '');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id and status = 'booked'
       and (starts_at at time zone 'America/Toronto')::date >= (now() at time zone 'America/Toronto')::date;
  exception when others then return jsonb_build_object('ok', false, 'error', 'ticket');
  end;
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'ticket'); end if;
  if coalesce((p ->> 'remove')::boolean, false) then
    update public.appointments set pickup_name = null, pickup_phone = null where id = a.id;
    return jsonb_build_object('ok', true);
  end if;
  if nm is null then return jsonb_build_object('ok', false, 'error', 'name'); end if;
  if private.e164(ph) is null then return jsonb_build_object('ok', false, 'error', 'phone'); end if;
  update public.appointments set pickup_name = nm, pickup_phone = ph where id = a.id;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.site_pickup(jsonb) from public;
grant execute on function public.site_pickup(jsonb) to anon, authenticated;

-- Copies: reminders and ready texts to the second number; ready text to the pickup person.
create or replace function private.copy_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.clients; a public.appointments; ph text; body text; why text;
begin
  if new.direction <> 'outgoing' or new.copy_of is not null then return null; end if;
  if new.template not in ('reminder_3day', 'reminder_1hr', 'ready') then return null; end if;
  -- Staff "ready" texts are saved first and named a moment later, so the copy is made then.
  if tg_op = 'UPDATE' and (old.template is not distinct from new.template
                           or exists (select 1 from public.messages where copy_of = new.id)) then return null; end if;
  select * into c from public.clients where id = new.client_id;
  ph := case when c.text_alt_on then private.e164(c.text_alt_phone) end;
  if ph is not null and ph is distinct from new.phone then
    body := regexp_replace(new.body, '^Hi [^!,]*', 'Hi ' || c.text_alt_name);
    why := case when new.status = 'skipped' then new.error
                when not private.text_allowed(ph) then 'Test mode: only test numbers get texts' end;
    insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, error, copy_of)
    values (new.client_id, new.appointment_id, 'outgoing', ph, body, new.template,
            case when new.status = 'queued' and why is null then 'queued' else 'skipped' end, new.send_after,
            case when new.status = 'queued' and why is null then null else coalesce(why, new.error) end, new.id);
  end if;
  if new.template = 'ready' and new.appointment_id is not null then
    select * into a from public.appointments where id = new.appointment_id;
    ph := private.e164(a.pickup_phone);
    if ph is not null and ph is distinct from new.phone then
      body := replace(private.text_fill('ready_pickup', a.id, a.client_id, null), '{name}', coalesce(a.pickup_name, 'there'));
      why := case when not private.text_allowed(ph) then 'Test mode: only test numbers get texts' end;
      insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, error, copy_of)
      values (new.client_id, a.id, 'outgoing', ph, body, 'ready_pickup',
              case when why is null and current_setting('app.no_texts', true) is distinct from 'on' then 'queued' else 'skipped' end,
              new.send_after, why, new.id);
    end if;
  end if;
  if exists (select 1 from public.messages where copy_of = new.id and status = 'queued') then perform private.kick_sender(); end if;
  return null;
end;
$$;
revoke all on function private.copy_texts() from public;
drop trigger if exists messages_copy_texts on public.messages;
create trigger messages_copy_texts after insert or update of template on public.messages
  for each row execute function private.copy_texts();

-- Replies from the second number act for the client; pickup people's replies go to staff.
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; nxt uuid; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false;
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
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');
  if human then return new_id; end if;

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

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

  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif private.is_open_at(now()) then
    perform private.queue_reply('busy', cid, v_phone, null, interval '3 hours');
  else
    perform private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours');
  end if;
  return new_id;
end;
$function$;

-- Each upcoming visit shows who's picking up.
create or replace function public.site_get(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  st public.staff;
  cl public.clients;
  today date := (now() at time zone 'America/Toronto')::date;
  result jsonb;
begin
  if length(code) <> 10 then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  select * into st from public.staff where link_code = code and active;
  if st.id is not null then
    select * into cl from public.clients where id = st.personal_client_id;
  else
    select * into cl from public.clients where link_code = code and status = 'active' and private.client_link_ok(id);
    if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  end if;

  result := jsonb_build_object(
    'ok', true,
    'pet', coalesce((select string_agg(p.name, ', ' order by p.name) from public.pets p
                      where p.client_id = cl.id and p.status = 'active'), ''),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'breed', coalesce(p.breed, ''),
                                                           'type', upper(p.species), 'gender', '') order by p.name)
                       from public.pets p where p.client_id = cl.id and p.status = 'active'), '[]'::jsonb),
    'appointments', coalesce((
      select jsonb_agg(x.j order by x.starts_at) from (
        select a.starts_at, jsonb_build_object(
          'ticket', a.id,
          'date', to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'time', private.clock(a.starts_at),
          'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
          'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
          'pets', coalesce((select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), '[]'::jsonb),
          'pickup', case when a.pickup_phone is not null then jsonb_build_object('name', a.pickup_name, 'phone', a.pickup_phone) end
        ) as j
          from public.appointments a
         where a.client_id = cl.id and a.status = 'booked'
           and (a.starts_at at time zone 'America/Toronto')::date >= today) x), '[]'::jsonb),
    'notifications', coalesce((
      select jsonb_agg(n.j order by n.created_at desc) from (
        select r.created_at, jsonb_build_object(
          'label', case when r.kind = 'cancel' then 'Cancel request' else 'Appointment request' end,
          'date', to_char(r.created_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'status', case r.status when 'approved' then 'Approved' when 'denied' then 'Denied' else 'Pending' end,
          'detail', case when r.kind = 'cancel' then coalesce(r.details ->> 'summary', '')
                         else concat_ws(' · ', nullif(r.details ->> 'pet', ''), nullif(r.details ->> 'service', '')) end,
          'message', coalesce(r.message_to_client, '')) as j
          from public.requests r
         where cl.id is not null and r.client_id = cl.id and r.kind in ('cancel', 'appointment')
         order by r.created_at desc limit 10) n), '[]'::jsonb));

  if st.id is not null then
    result := result || jsonb_build_object('staff',
      jsonb_build_object('number', st.site_number, 'name', st.display_name,
                         'work', private.site_work(st.id), 'notes', private.site_notes())
      || case when st.receives_requests then jsonb_build_object('alerts', private.site_alerts()) else '{}'::jsonb end);
  end if;
  return result;
end;
$function$;

