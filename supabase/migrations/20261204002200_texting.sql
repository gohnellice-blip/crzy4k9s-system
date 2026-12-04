-- =====================================================================
-- Texting clients through Quo
--
-- Plain English:
--   * Texts wait in a line (public.messages, status 'queued') and the
--     "quo" sender sends them when they are due.
--   * Automatic texts: booking approved / declined, moved, cancelled,
--     a reminder 3 days before (so there's time for 24 hours' notice)
--     and 1 hour before. Staff can also type a text or tap
--     "Ready for pickup".
--   * Only clients with text reminders ON get automatic texts.
--     A client who replies STOP is switched off automatically.
--   * Quiet hours: nothing automatic goes out before 8 am or after 8 pm;
--     it waits until 8 am.
--   * Everything is OFF until staff switch texting on (app_settings
--     'texting' -> enabled). "Pause all texts" switches it off again.
--   * Replies arrive in the same table (direction 'incoming') and show
--     on the staff Messages tab.
-- =====================================================================

-- ---------- the messages table grows what a real text line needs ----------
alter table public.messages
  add column if not exists appointment_id uuid references public.appointments (id) on delete set null,
  add column if not exists send_after     timestamptz,
  add column if not exists sent_at        timestamptz,
  add column if not exists error          text,
  add column if not exists read_at        timestamptz,
  add column if not exists created_by     uuid references public.staff (id) on delete set null,
  add column if not exists tries          integer not null default 0;
alter table public.messages drop constraint if exists messages_status_check;
alter table public.messages add constraint messages_status_check check (status in
  ('draft', 'approved', 'queued', 'sending', 'sent', 'delivered', 'failed', 'received', 'cancelled', 'skipped'));
create index if not exists messages_due_idx on public.messages (send_after) where status = 'queued';
create index if not exists messages_appt_idx on public.messages (appointment_id, template);
create index if not exists messages_phone_idx on public.messages (phone);
-- Set when the client replies STOP: nothing at all is texted to them until they reply START.
alter table public.clients add column if not exists text_stopped_at timestamptz;

-- ---------- settings ----------
insert into public.app_settings (key, value) values ('texting', jsonb_build_object(
  'enabled', false,
  'from', '+13658252913',
  'quiet_start', '08:00',
  'quiet_end', '20:00',
  'calls', '(905) 960-2142',
  'site', 'https://crzy4k9s-system.pages.dev/',
  'sender_url', 'https://eknmgqzhvutcqrbwzdnt.supabase.co/functions/v1/quo'
)) on conflict (key) do nothing;

-- Wording. {first} {pets} {day} {time} {groomer} {cutoff} {link} {calls} {message} are filled in.
insert into public.app_settings (key, value) values ('text_templates', jsonb_build_object(
  'approved',     'Hi {first}! You''re booked: {pets} on {day} at {time} with {groomer}. Your details: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'declined',     'Hi {first}, we can''t fit {pets} in on {day} at {time}. {message}Please choose another time: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'moved',        'Hi {first}, {pets}''s appointment is now {day} at {time} with {groomer}. {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'cancelled',    'Hi {first}, {pets}''s appointment on {day} at {time} is cancelled. To rebook: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'reminder_3day','Hi {first}! Reminder: {pets} is booked {day} at {time} with {groomer}. Need to change it? Please let us know by {cutoff} (24 hours'' notice). {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'reminder_1hr', 'Hi {first}, see you and {pets} at {time} today! 45 Grist Mill Rd, Unit 11. - Crzy4k9s & Cats 2 (calls: {calls})',
  'ready',        'Hi {first}! {pets} is all done and ready for pickup. - Crzy4k9s & Cats 2 (calls: {calls})'
)) on conflict (key) do nothing;

create or replace function private.texting() returns jsonb
language sql stable security definer set search_path = '' as
$$ select coalesce((select value from public.app_settings where key = 'texting'), '{}'::jsonb) $$;

-- +1XXXXXXXXXX, or null if it isn't a real 10-digit number.
create or replace function private.e164(p text) returns text
language sql immutable set search_path = '' as $$
  select case when private.phone_digits(p) ~ '^[2-9]\d{2}[2-9]\d{6}$' then '+1' || private.phone_digits(p) end
$$;

-- The first allowed moment at or after t (outside quiet hours, Toronto time).
create or replace function private.text_time(t timestamptz) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.texting(); loc timestamp := t at time zone 'America/Toronto';
        qs time := coalesce((s ->> 'quiet_start')::time, '08:00'); qe time := coalesce((s ->> 'quiet_end')::time, '20:00');
begin
  if loc::time < qs then return (loc::date + qs) at time zone 'America/Toronto'; end if;
  if loc::time >= qe then return (loc::date + 1 + qs) at time zone 'America/Toronto'; end if;
  return t;
end;
$$;

-- Fills a template for one appointment.
create or replace function private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.texting(); body text; c public.clients; a public.appointments;
        pets text; groomer text; loc timestamp;
begin
  body := (select value ->> p_template from public.app_settings where key = 'text_templates');
  if body is null then return null; end if;
  select * into c from public.clients where id = p_client;
  if p_appt is not null then
    select * into a from public.appointments where id = p_appt;
    select string_agg(distinct p.name, ' & ') into pets
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = p_appt;
    select string_agg(distinct st.display_name, ' & ') into groomer
      from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p_appt;
    loc := a.starts_at at time zone 'America/Toronto';
    body := replace(body, '{day}', trim(to_char(loc, 'FMDay, FMMonth FMDD')));
    body := replace(body, '{time}', lower(trim(to_char(loc, 'FMHH12:MI AM'))));
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '24 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '24 hours', 'FMHH12:MI AM'))));
  end if;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(c.first_name, '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{pets}', coalesce(pets, 'your pet'));
  body := replace(body, '{groomer}', coalesce(groomer, 'us'));
  body := replace(body, '{calls}', coalesce(s ->> 'calls', '(905) 960-2142'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$$;

-- Puts one automatic text in line. Skipped (and recorded as skipped) when
-- the client has texts off or no usable number. Never blocks the booking itself.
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
              when body is null then 'No wording for ' || p_template end;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, error)
  values (p_client, p_appt, 'outgoing', phone, coalesce(body, p_template),
          p_template, case when why is null then 'queued' else 'skipped' end,
          private.text_time(greatest(p_when, now())), why)
  returning id into new_id;
  if why is null then perform private.kick_sender(); end if;
  return new_id;
end;
$$;

-- Nudges the sender right away (if this database can call out); otherwise
-- the every-5-minutes job picks the text up.
create or replace function private.kick_sender() returns void
language plpgsql security definer set search_path = '' as $$
declare url text := (select value ->> 'sender_url' from public.app_settings where key = 'texting');
begin
  if url is null or not (private.texting() ->> 'enabled')::boolean then return; end if;
  if not exists (select 1 from pg_extension where extname = 'pg_net') then return; end if;
  execute 'select net.http_post(url := $1, body := ''{"action":"send-due"}''::jsonb, headers := ''{"Content-Type": "application/json"}''::jsonb)'
    using url;
exception when others then null;  -- a hiccup here must never stop a booking
end;
$$;

-- A booked time that changes, or gets cancelled: drop its waiting reminders.
create or replace function private.cancel_waiting_texts(p_appt uuid) returns void
language sql security definer set search_path = '' as $$
  update public.messages set status = 'cancelled', error = 'Appointment changed'
   where appointment_id = p_appt and status = 'queued' and template in ('reminder_3day', 'reminder_1hr');
$$;

-- ---------- automatic texts from appointment changes ----------
create or replace function private.appointment_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    -- Moved (still booked, new time)
    if old.status = 'booked' and new.status = 'booked' and new.starts_at <> old.starts_at then
      perform private.cancel_waiting_texts(new.id);
      if new.starts_at > now() then perform private.queue_text('moved', new.id, new.client_id); end if;
    -- Cancelled by us or on the client's request (not online-request declines: those get "declined")
    elsif old.status = 'booked' and new.status = 'cancelled' then
      perform private.cancel_waiting_texts(new.id);
      if new.starts_at > now() then perform private.queue_text('cancelled', new.id, new.client_id); end if;
    elsif old.status = 'booked' and new.status in ('done', 'no_show') then
      perform private.cancel_waiting_texts(new.id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists appointments_texts on public.appointments;
create trigger appointments_texts after update on public.appointments
  for each row execute function private.appointment_texts();

-- Online booking answered: approved or declined (with the staff's note).
create or replace function private.request_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'appointment' and new.appointment_id is not null and old.status = 'pending'
     and new.status in ('approved', 'denied') then
    perform private.queue_text(case when new.status = 'approved' then 'approved' else 'declined' end,
                               new.appointment_id, new.client_id, now(), new.message_to_client);
  end if;
  return new;
end;
$$;
drop trigger if exists requests_texts on public.requests;
create trigger requests_texts after update on public.requests
  for each row execute function private.request_texts();

-- ---------- reminders: run every few minutes ----------
-- 3 days before: only for visits booked more than 3 days ahead.
-- 1 hour before: always (if the visit was booked at least 2 hours before).
create or replace function private.queue_reminders() returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; n integer := 0;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return 0; end if;
  for a in
    select ap.id, ap.client_id, ap.starts_at, ap.created_at, k.tpl, k.before
      from public.appointments ap
     cross join (values ('reminder_3day', interval '72 hours'), ('reminder_1hr', interval '1 hour')) k(tpl, before)
     where ap.status = 'booked'
       and ap.starts_at > now()
       and ap.starts_at - k.before <= now() + interval '10 minutes'      -- due (or nearly)
       and ap.starts_at - k.before >= now() - interval '6 hours'         -- not long past (no late reminders)
       and ap.created_at <= ap.starts_at - k.before - interval '1 hour'  -- booked before the reminder time
       and not exists (select 1 from public.messages m where m.appointment_id = ap.id and m.template = k.tpl)
  loop
    -- One reminder per client per time: two pets in two appointments at once get one text each,
    -- which is fine; each names its own pet.
    perform private.queue_text(a.tpl, a.id, a.client_id, a.starts_at - a.before);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- The 1-hour reminder must not be pushed past the appointment by quiet hours:
-- if it can't go before the visit, it's skipped instead.
create or replace function private.skip_late_reminders() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.template = 'reminder_1hr' and new.status = 'queued' and new.appointment_id is not null
     and new.send_after >= (select starts_at - interval '15 minutes' from public.appointments where id = new.appointment_id) then
    new.status := 'skipped'; new.error := 'Too early in the day for the 1-hour reminder';
  end if;
  return new;
end;
$$;
drop trigger if exists messages_skip_late on public.messages;
create trigger messages_skip_late before insert on public.messages
  for each row execute function private.skip_late_reminders();

-- ---------- for the sender (service role only) ----------
-- Hands out the texts that are due, marking them 'sending' so two runs never double-send.
create or replace function public.texts_take_due(p_limit integer default 20)
returns table (id uuid, phone text, body text, sender text)
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return; end if;
  -- Texts stuck in 'sending' for 10 minutes (a crash mid-send) go back in line once; never more than 3 tries.
  update public.messages m set status = 'queued'
   where m.status = 'sending' and m.sent_at is null and m.send_after < now() - interval '10 minutes' and m.tries < 3;
  -- Stale after a pause: a 1-hour reminder more than 30 minutes late, or any text about a visit that has started.
  update public.messages m set status = 'cancelled', error = 'Too late to be useful (texting was paused)'
   where m.status = 'queued' and m.direction = 'outgoing'
     and ((m.template = 'reminder_1hr' and m.send_after < now() - interval '30 minutes')
       or (m.template in ('reminder_3day', 'reminder_1hr', 'approved', 'moved')
           and exists (select 1 from public.appointments a where a.id = m.appointment_id and a.starts_at <= now())));
  return query
  update public.messages m set status = 'sending', tries = m.tries + 1
   where m.id in (select q.id from public.messages q
                   where q.status = 'queued' and q.direction = 'outgoing' and q.send_after <= now()
                   order by q.send_after limit p_limit for update skip locked)
  returning m.id, m.phone, m.body, private.texting() ->> 'from';
end;
$$;

create or replace function public.texts_mark(p_id uuid, p_ok boolean, p_quo_id text default null, p_error text default null)
returns void language sql security definer set search_path = '' as $$
  update public.messages
     set status = case when p_ok then 'sent' else 'failed' end,
         sent_at = case when p_ok then now() else sent_at end,
         quo_message_id = coalesce(p_quo_id, quo_message_id),
         error = case when p_ok then null else left(p_error, 500) end
   where id = p_id;
$$;

-- A text came in (webhook). Matches the client by phone; STOP switches texts off, START back on.
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamptz default now())
returns uuid language plpgsql security definer set search_path = '' as $$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select id into cid from public.clients
   where v_phone is not null and private.e164(clients.phone) = v_phone
   order by (status = 'active') desc, updated_at desc limit 1;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;
  if cid is not null and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
  elsif cid is not null and word in ('START', 'UNSTOP', 'YES') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null and word <> 'YES';
  end if;
  return new_id;
end;
$$;

-- Delivered / failed reports from Quo.
create or replace function public.texts_status(p_quo_id text, p_status text, p_error text default null)
returns void language sql security definer set search_path = '' as $$
  update public.messages set status = case when p_status = 'delivered' then 'delivered' else 'failed' end,
         error = case when p_status = 'delivered' then null else coalesce(left(p_error, 500), 'Not delivered') end
   where quo_message_id = p_quo_id and direction = 'outgoing';
$$;

revoke all on function public.texts_take_due(integer), public.texts_mark(uuid, boolean, text, text),
  public.texts_incoming(text, text, text, timestamptz), public.texts_status(text, text, text) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.texts_take_due(integer), public.texts_mark(uuid, boolean, text, text),
      public.texts_incoming(text, text, text, timestamptz), public.texts_status(text, text, text) to service_role;
  end if;
end $$;

-- ---------- for staff ----------
-- Type a text to a client (or "Ready for pickup"). Goes now, quiet hours don't apply to a text you wrote.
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
  body := case when p_template is not null then private.text_fill(p_template, p_appt, p_client)
               else nullif(btrim(coalesce(p_body, '')), '') end;
  if body is null then raise exception 'Type a message first.'; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    raise exception 'Texting is paused. Switch it on in Messages first.';
  end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, created_by)
  values (p_client, p_appt, 'outgoing', phone, body, coalesce(p_template, 'typed'), 'queued', now(), (select auth.uid()))
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$$;

-- Conversations: one row per client (or unknown number), newest first.
create or replace function public.staff_text_threads()
returns table (client_id uuid, phone text, name text, last_body text, last_at timestamptz, last_dir text,
               unread integer, failed integer, text_consent boolean)
language sql stable security definer set search_path = '' as $$
  with m as (
    select coalesce(m.client_id::text, m.phone) as k, m.* from public.messages m
     where private.is_staff() and m.status not in ('skipped', 'cancelled', 'draft')
  ), last as (
    select distinct on (k) * from m order by k, coalesce(sent_at, created_at) desc
  )
  select l.client_id, coalesce(c.phone, l.phone),
         coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), ''), l.phone),
         l.body, coalesce(l.sent_at, l.created_at), l.direction,
         (select count(*)::int from m x where x.k = l.k and x.direction = 'incoming' and x.read_at is null),
         (select count(*)::int from m x where x.k = l.k and x.status = 'failed'),
         c.text_consent
    from last l left join public.clients c on c.id = l.client_id
   order by 5 desc
   limit 200
$$;

-- One conversation; marks incoming texts read.
create or replace function public.staff_text_thread(p_client uuid default null, p_phone text default null)
returns setof public.messages language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.messages set read_at = now()
   where direction = 'incoming' and read_at is null
     and ((p_client is not null and client_id = p_client) or (p_client is null and phone = p_phone));
  return query select * from public.messages
   where ((p_client is not null and client_id = p_client) or (p_client is null and client_id is null and phone = p_phone))
     and status not in ('cancelled', 'draft')
   order by coalesce(sent_at, created_at) desc limit 100;
end;
$$;

-- Turn all texting on or off (the "Pause all texts" switch).
create or replace function public.staff_set_texting(p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.app_settings set value = value || jsonb_build_object('enabled', p_on) where key = 'texting';
  if p_on then perform private.kick_sender(); end if;
end;
$$;

-- Try a failed text again.
create or replace function public.staff_retry_text(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.messages set status = 'queued', send_after = now(), error = null, tries = 0
   where id = p_id and status = 'failed' and direction = 'outgoing';
  perform private.kick_sender();
end;
$$;

revoke all on function public.staff_send_text(uuid, text, text, uuid), public.staff_text_threads(),
  public.staff_text_thread(uuid, text), public.staff_set_texting(boolean), public.staff_retry_text(uuid) from public, anon;
grant execute on function public.staff_send_text(uuid, text, text, uuid), public.staff_text_threads(),
  public.staff_text_thread(uuid, text), public.staff_set_texting(boolean), public.staff_retry_text(uuid) to authenticated;
revoke all on function private.queue_text(text, uuid, uuid, timestamptz, text), private.queue_reminders(),
  private.kick_sender(), private.text_fill(text, uuid, uuid, text), private.text_time(timestamptz),
  private.texting(), private.cancel_waiting_texts(uuid) from public;

-- ---------- every 5 minutes: queue reminders and nudge the sender ----------
-- (Only where the database has the scheduler; the paste-in file also switches it on.)
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'texts-every-5-min';
    perform cron.schedule('texts-every-5-min', '*/5 * * * *',
      'select private.queue_reminders(); select private.kick_sender();');
  end if;
end $$;
