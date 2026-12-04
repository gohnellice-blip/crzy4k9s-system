-- =====================================================================
-- Texting: test mode, and clients choosing text reminders
--
-- Plain English:
--   * Test mode: while it's on, ONLY the numbers on the test list get
--     texts. Every real client's text is recorded as "not sent (test
--     mode)". "Go live" switches it off and lets upcoming reminders
--     that test mode held back go out as normal.
--   * Text reminders are ON for new clients. A client can switch them
--     off on their "Me" tab, but only after ticking that they're
--     responsible for their appointments and any fees. Staff get a note.
-- =====================================================================

update public.app_settings set value = value || jsonb_build_object('test_only', true)
 where key = 'texting' and not (value ? 'test_only');

-- New clients get reminders unless they switch them off.
alter table public.clients alter column text_consent set default true;
alter table public.clients add column if not exists text_off_ack_at timestamptz;

create or replace function private.text_allowed(p_phone text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((private.texting() ->> 'test_only')::boolean, false)
      or p_phone in (select jsonb_array_elements_text(coalesce(private.texting() -> 'test_numbers', '[]'::jsonb)))
$$;

-- queue_text: same as before, plus the test-mode check.
create or replace function private.queue_text(p_template text, p_appt uuid, p_client uuid,
                                              p_when timestamptz default now(), p_message text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.clients; phone text; body text; new_id uuid; why text;
begin
  if current_setting('app.no_texts', true) = 'on' then return null; end if;  -- imports and repairs
  select * into c from public.clients where id = p_client;
  if c.id is null then return null; end if;
  phone := private.e164(c.phone);
  body := private.text_fill(p_template, p_appt, p_client, p_message);
  why := case when not c.text_consent then 'Text reminders are off for this client'
              when phone is null then 'No usable mobile number'
              when body is null then 'No wording for ' || p_template
              when not private.text_allowed(phone) then 'Test mode: only test numbers get texts' end;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, error)
  values (p_client, p_appt, 'outgoing', phone, coalesce(body, p_template),
          p_template, case when why is null then 'queued' else 'skipped' end,
          private.text_time(greatest(p_when, now())), why)
  returning id into new_id;
  if why is null then perform private.kick_sender(); end if;
  return new_id;
end;
$$;

-- Staff typed texts: test mode applies too.
create or replace function public.staff_send_text(p_client uuid, p_body text default null, p_template text default null,
                                                  p_appt uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.clients; phone text; body text; new_id uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client;
  if c.id is null then raise exception 'Client not found.'; end if;
  phone := private.e164(c.phone);
  if phone is null then raise exception 'This client has no usable mobile number.'; end if;
  if c.text_stopped_at is not null then raise exception 'This client replied STOP, so texts can''t be sent until they reply START.'; end if;
  if not private.text_allowed(phone) then raise exception 'Test mode is on: only test numbers can be texted. Go live in Texts first.'; end if;
  body := case when p_template is not null then private.text_fill(p_template, p_appt, p_client)
               else nullif(btrim(coalesce(p_body, '')), '') end;
  if body is null then raise exception 'Type a message first.'; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    raise exception 'Texting is paused. Switch it on in Texts first.';
  end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, created_by)
  values (p_client, p_appt, 'outgoing', phone, body, coalesce(p_template, 'typed'), 'queued', now(), (select auth.uid()))
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$$;

-- The sender double-checks test mode (anything queued before test mode was switched on).
create or replace function public.texts_take_due(p_limit integer default 20)
returns table (id uuid, phone text, body text, sender text)
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return; end if;
  update public.messages m set status = 'queued'
   where m.status = 'sending' and m.sent_at is null and m.send_after < now() - interval '10 minutes' and m.tries < 3;
  update public.messages m set status = 'cancelled', error = 'Too late to be useful (texting was paused)'
   where m.status = 'queued' and m.direction = 'outgoing'
     and ((m.template = 'reminder_1hr' and m.send_after < now() - interval '30 minutes')
       or (m.template in ('reminder_3day', 'reminder_1hr', 'approved', 'moved')
           and exists (select 1 from public.appointments a where a.id = m.appointment_id and a.starts_at <= now())));
  update public.messages m set status = 'skipped', error = 'Test mode: only test numbers get texts'
   where m.status = 'queued' and m.direction = 'outgoing' and not private.text_allowed(m.phone);
  return query
  update public.messages m set status = 'sending', tries = m.tries + 1
   where m.id in (select q.id from public.messages q
                   where q.status = 'queued' and q.direction = 'outgoing' and q.send_after <= now()
                   order by q.send_after limit p_limit for update skip locked)
  returning m.id, m.phone, m.body, private.texting() ->> 'from';
end;
$$;

-- Go live: test mode off; reminders that test mode held back for upcoming visits are cleared
-- so the next 5-minute run queues them properly.
create or replace function public.staff_texting_go_live() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.app_settings set value = value || jsonb_build_object('test_only', false) where key = 'texting';
  delete from public.messages m
   where m.status = 'skipped' and m.error = 'Test mode: only test numbers get texts'
     and m.template in ('reminder_3day', 'reminder_1hr')
     and exists (select 1 from public.appointments a where a.id = m.appointment_id and a.starts_at > now() and a.status = 'booked');
end;
$$;

-- What the staff Texts screen shows at the top.
create or replace function public.staff_texting_state() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_staff() then jsonb_build_object(
    'enabled', coalesce((private.texting() ->> 'enabled')::boolean, false),
    'testOnly', coalesce((private.texting() ->> 'test_only')::boolean, false),
    'testNumbers', coalesce(private.texting() -> 'test_numbers', '[]'::jsonb)) end
$$;

-- ---------- clients: their text reminder setting ----------
create or replace function public.site_texts(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'on', c.text_consent and c.text_stopped_at is null,
    'stopped', c.text_stopped_at is not null, 'phone', coalesce(c.phone, ''));
end;
$$;

create or replace function public.site_set_texts(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); turn_on boolean := (p ->> 'on')::boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if turn_on is null then return jsonb_build_object('ok', false, 'error', 'missing'); end if;
  if not turn_on and not coalesce((p ->> 'understood')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'needs_ack');
  end if;
  if turn_on then
    update public.clients set text_consent = true, text_stopped_at = null, text_off_ack_at = null where id = c.id;
  else
    update public.clients set text_consent = false, text_off_ack_at = now() where id = c.id;
    update public.messages set status = 'cancelled', error = 'Client turned text reminders off'
     where client_id = c.id and status = 'queued';
  end if;
  if turn_on is distinct from c.text_consent then
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('notes',
      case when turn_on then 'Turned text reminders back ON online.'
           else 'Turned text reminders OFF online (ticked that they''re responsible for their appointments and any fees).' end));
  end if;
  return public.site_texts(p ->> 'code');
end;
$$;

revoke all on function public.site_texts(text), public.site_set_texts(jsonb) from public;
grant execute on function public.site_texts(text), public.site_set_texts(jsonb) to anon, authenticated;
revoke all on function public.staff_texting_go_live(), public.staff_texting_state() from public, anon;
grant execute on function public.staff_texting_go_live(), public.staff_texting_state() to authenticated;
revoke all on function private.text_allowed(text) from public;
