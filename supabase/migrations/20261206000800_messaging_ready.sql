-- Paste-in 73 (Dec 6, 2026): messaging ready for the salon number (Ellice).
--  1. "Open" follows the calendar: a day is open only when something is booked that day, from 30 minutes
--     before the first appointment to the end of the last one. (Shauntra and Ellice are only in when booked;
--     Saturdays are one a month.) This decides "we're with pets right now" vs "we're closed right now".
--  2. The "hours" reply says what's true: by appointment only, usually weekdays + one Saturday a month.
--  3. Texts typed in the Quo app (on a phone or computer) are saved in the client's thread, and the automated
--     helper stays quiet for 3 hours, the same as when a client replies HUMAN.
--     Quo's own missed-call / voicemail auto-texts are saved too, but they DON'T quiet the helper.
--  4. 1-hour reminder: "Running late? Just let us know before your appointment time."
-- Nothing is sent by this paste-in. Test mode stays on.

-- ---------- 1. Open = booked ----------
create or replace function private.is_open_at(t timestamptz) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select t >= min(ap.starts_at) - interval '30 minutes' and t < max(ap.ends_at)
      from public.appointments ap
     where ap.status in ('booked', 'done')
       and (ap.starts_at at time zone 'America/Toronto')::date = (t at time zone 'America/Toronto')::date), false);
$$;

-- "later today", "tomorrow", "on Monday": the next time something is booked.
create or replace function private.next_open_words(t timestamptz) returns text
language plpgsql stable security definer set search_path = '' as $$
declare nxt timestamptz; d int;
begin
  select min(ap.starts_at) into nxt from public.appointments ap
   where ap.status = 'booked' and ap.starts_at > t and ap.starts_at < t + interval '14 days';
  if nxt is null then return 'soon'; end if;
  d := (nxt at time zone 'America/Toronto')::date - (t at time zone 'America/Toronto')::date;
  if d = 0 then return 'later today'; end if;
  if d = 1 then return 'tomorrow'; end if;
  if d < 7 then return 'on ' || trim(to_char(nxt at time zone 'America/Toronto', 'FMDay')); end if;
  return 'soon';
end;
$$;
revoke all on function private.is_open_at(timestamptz), private.next_open_words(timestamptz) from public;

-- ---------- 2. Hours reply + 4. 1-hour reminder ----------
update public.app_settings
   set value = value || jsonb_build_object('hours',
     'We''re open by appointment only, usually weekdays, plus one Saturday a month for nail trims. We reply to messages as soon as we can. You can book or change anytime: {link}')
 where key = 'helper_templates';

update public.app_settings
   set value = jsonb_set(value, '{reminder_1hr}', to_jsonb(replace(value ->> 'reminder_1hr',
     'Running late? Just let us know.', 'Running late? Just let us know before your appointment time.')))
 where key = 'text_templates' and value ? 'reminder_1hr';

-- ---------- 3. Texts sent from the Quo app ----------
-- The start of each Quo auto-text (missed call, voicemail). Texts starting this way are saved as
-- "Quo auto-reply" and don't quiet the helper. Keep these the same as the wording in Quo.
update public.app_settings
   set value = value || jsonb_build_object('quo_auto_replies', jsonb_build_array(
     'Hi, it''s Crzy4k9s & Cats 2! Sorry we missed your call',
     'Thanks for your message! We''ll call you back as soon as we can'))
 where key = 'texting';

-- Called by the quo Edge Function for every text that goes out from the Quo number.
create or replace function public.texts_outgoing(p_to text, p_body text, p_quo_id text, p_at timestamptz default now())
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_phone text := private.e164(p_to); c public.clients; mid uuid; auto boolean; v_body text := coalesce(p_body, '');
begin
  if p_quo_id is null then return null; end if;
  -- Ours (sent by the system): just mark it delivered.
  update public.messages set status = 'delivered', error = null
   where quo_message_id = p_quo_id and direction = 'outgoing' returning id into mid;
  if mid is not null or exists (select 1 from public.messages where quo_message_id = p_quo_id) then return mid; end if;
  -- Ours, but Quo told us it was delivered before we saved its id.
  update public.messages set status = 'delivered', error = null, quo_message_id = p_quo_id
   where id = (select m.id from public.messages m
                where m.direction = 'outgoing' and m.phone = v_phone and m.quo_message_id is null
                  and m.status in ('sending', 'sent') and m.body = v_body
                  and coalesce(m.sent_at, m.send_after, m.created_at) > now() - interval '30 minutes'
                order by m.created_at desc limit 1)
  returning id into mid;
  if mid is not null then return mid; end if;
  if v_phone is null then return null; end if;

  -- Typed in the Quo app (or a Quo auto-text): save it in the client's thread.
  select * into c from public.clients
   where private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone)
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;
  auto := exists (select 1 from jsonb_array_elements_text(coalesce(private.texting() -> 'quo_auto_replies', '[]'::jsonb)) a(s)
                   where btrim(a.s) <> '' and v_body like btrim(a.s) || '%');
  insert into public.messages (client_id, direction, phone, body, template, status, quo_message_id, sent_at, created_at)
  values (c.id, 'outgoing', v_phone, v_body, case when auto then 'quo_auto' else 'quo_app' end, 'delivered',
          p_quo_id, coalesce(p_at, now()), coalesce(p_at, now()))
  returning id into mid;
  if not auto then
    -- A person answered: the helper stays quiet for 3 hours (never shortens a longer HUMAN pause).
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (v_phone, c.id, 'human', '{}'::jsonb, now())
    on conflict (phone) do update
      set kind = 'human', client_id = excluded.client_id, data = '{}'::jsonb,
          updated_at = case when public.text_sessions.kind = 'human' then greatest(public.text_sessions.updated_at, now()) else now() end;
    -- They've seen the client's texts.
    update public.messages set read_at = now() where direction = 'incoming' and phone = v_phone and read_at is null;
  end if;
  return mid;
end;
$$;
revoke all on function public.texts_outgoing(text, text, text, timestamptz) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.texts_outgoing(text, text, text, timestamptz) to service_role;
  end if;
end $$;
