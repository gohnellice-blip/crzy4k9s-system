-- =====================================================================
-- Paste-in 95: TEXT CONSENT, TWO KINDS OF TEXTS (BUILD 2, approved Dec 12, 2026)
-- Honest and fair, the way CASL asks for it:
--   * BOOKING TEXTS (confirmations, reminders, moved, ready, earlier time for a booked visit,
--     replies...) keep working exactly as before. They always say who we are + "Reply STOP".
--   * OFFER TEXTS (only 2 today: 'due_visit' = "It's been X weeks…", 'vip_birthday') only go to
--     clients who said YES, or (imported clients) who had a visit in the last 2 years and
--     haven't been asked yet ("implied consent", ends 2 years after their last visit).
--   * Asked and left unticked = a recorded NO (they can tick it later on their page).
--   * STOP = offers off too, recorded. START turns booking texts back on, not offers.
--   * public.text_consents: every yes / no / stop, where, which wording (word for word), when.
--     Staff read only. Nothing is ever deleted.
-- Nothing else changes. Safe to run twice. Undo: see the end of this file.
-- =====================================================================

alter table public.clients add column if not exists text_offers boolean;          -- null = not asked yet
alter table public.clients add column if not exists text_offers_at timestamptz;
comment on column public.clients.text_offers is 'Offer texts (paste-in 95): true = said yes, false = said no / STOP, null = not asked (implied consent from a visit in the last 2 years).';

create table if not exists public.text_consents (
  id               uuid primary key default gen_random_uuid(),
  client_id        uuid not null references public.clients (id) on delete cascade,
  choice           text not null check (choice in ('offers_yes', 'offers_no', 'stopped')),
  source           text not null check (source in ('new_client', 'checkin', 'texts_card', 'staff', 'text_reply')),
  wording_version  text,
  wording          text,
  at               timestamptz not null default now(),
  by_staff         uuid references public.staff (id) on delete set null
);
create index if not exists text_consents_client on public.text_consents (client_id, at);
comment on table public.text_consents is 'Proof of text consent (paste-in 95): each yes / no / STOP for offer texts, where, the exact wording shown, when. Staff read only.';

alter table public.text_consents enable row level security;
drop policy if exists "staff: read" on public.text_consents;
create policy "staff: read" on public.text_consents for select to authenticated using ((select private.is_staff()));
revoke all on public.text_consents from anon, authenticated;
grant select on public.text_consents to authenticated;

-- Which wordings are offers. Everything else is a booking text.
create or replace function private.is_offer(p_template text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(p_template, '') in ('due_visit', 'vip_birthday');
$$;

-- The tick wording, word for word. The sending number comes from the texting settings (one place).
-- Change the meaning = bump the version (old records keep the words they saw).
create or replace function private.offers_wording() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d text := right(regexp_replace(coalesce(private.texting() ->> 'from', ''), '\D', '', 'g'), 10); num text;
begin
  num := case when length(d) = 10 then '(' || substr(d, 1, 3) || ') ' || substr(d, 4, 3) || '-' || substr(d, 7) else 'our salon number' end;
  return jsonb_build_object(
    'version', 'Offers v1 - 2026-12-12',
    'label', 'Yes, also text me when my pet is due for a visit, and the occasional offer.',
    'explain', 'Booking texts (confirmations, reminders and updates about your visits) go to everyone who books. '
            || 'This box is only for the extras, and you don''t need it to book. We text from ' || num
            || ' using Quo, a messaging service. Message and data rates may apply. Reply STOP any time to stop all texts.');
end;
$$;

-- Where a client stands for offer texts: yes / no / stopped / implied (until when) / none.
create or replace function private.offers_status(p_client uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.clients; last_visit timestamptz;
begin
  select * into c from public.clients where id = p_client;
  if c.id is null then return jsonb_build_object('ok', false, 'state', 'none'); end if;
  if c.text_stopped_at is not null then return jsonb_build_object('ok', false, 'state', 'stopped', 'at', c.text_stopped_at); end if;
  if c.text_offers is true then return jsonb_build_object('ok', coalesce(c.text_consent, false), 'state', 'yes', 'at', c.text_offers_at); end if;
  if c.text_offers is false then return jsonb_build_object('ok', false, 'state', 'no', 'at', c.text_offers_at); end if;
  select max(a.starts_at) into last_visit from public.appointments a
   where a.client_id = c.id and a.status in ('done', 'booked') and a.starts_at <= now();
  if last_visit > now() - interval '2 years' then
    return jsonb_build_object('ok', coalesce(c.text_consent, false), 'state', 'implied',
      'until', ((last_visit + interval '2 years') at time zone 'America/Toronto')::date);
  end if;
  return jsonb_build_object('ok', false, 'state', 'none');
end;
$$;

create or replace function private.offers_ok(p_client uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((private.offers_status(p_client) ->> 'ok')::boolean, false);
$$;

-- One place that saves a yes / no and writes it down (only when it changes, or the first answer).
create or replace function private.set_offers(p_client uuid, p_on boolean, p_source text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare c public.clients; w jsonb := private.offers_wording();
begin
  select * into c from public.clients where id = p_client for update;
  if c.id is null or p_on is null then return false; end if;
  if p_on and c.text_stopped_at is not null then return false; end if;   -- only START (by text) undoes STOP
  if c.text_offers is not distinct from p_on then return true; end if;
  update public.clients set text_offers = p_on, text_offers_at = now() where id = c.id;
  insert into public.text_consents (client_id, choice, source, wording_version, wording, by_staff)
  values (c.id, case when p_on then 'offers_yes' else 'offers_no' end, p_source,
          w ->> 'version', (w ->> 'label') || ' ' || (w ->> 'explain'),
          case when p_source = 'staff' then (select auth.uid()) end);
  return true;
end;
$$;

-- STOP (any path that sets text_stopped_at) also turns offers off, written down.
create or replace function private.offers_on_stop() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.text_stopped_at is not null and old.text_stopped_at is null then
    new.text_offers := false; new.text_offers_at := now();
    insert into public.text_consents (client_id, choice, source) values (new.id, 'stopped', 'text_reply');
  end if;
  return new;
end;
$$;
drop trigger if exists offers_on_stop on public.clients;
create trigger offers_on_stop before update of text_stopped_at on public.clients
  for each row execute function private.offers_on_stop();

-- ---------- sending ----------
-- Same as before + one line: offer wordings are skipped (with the reason) without a yes.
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
              when private.is_offer(p_template) and not private.offers_ok(c.id) then 'They haven''t said yes to offer texts'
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

-- Birthday texts: same as before, but clients without a yes are passed over quietly
-- (no 'skipped' row, so a yes later in the year still gets next year's text).
create or replace function private.queue_vip_birthdays() returns integer
language plpgsql security definer set search_path = '' as $$
declare p record; n integer := 0; today date := (now() at time zone 'America/Toronto')::date;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return 0; end if;
  for p in
    select pt.id, pt.name, pt.client_id from public.pets pt
     where pt.status = 'active' and pt.merged_into is null and pt.birth_date is not null
       and extract(month from pt.birth_date) = extract(month from today)
       and extract(day from pt.birth_date) = extract(day from today)
  loop
    continue when not (private.client_rewards(p.client_id) ->> 'member')::boolean;
    continue when not private.offers_ok(p.client_id);
    continue when exists (select 1 from public.messages m where m.client_id = p.client_id and m.template = 'vip_birthday'
                           and m.created_at > now() - interval '300 days' and m.body like '%' || p.name || '%');
    perform private.queue_text('vip_birthday', null, p.client_id, now(), p.name);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Staff ready-made texts: same as before, but an offer wording needs the client's yes.
create or replace function public.staff_send_template(p_client uuid, p_template text, p_appt uuid default null, p_message text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare body text; new_id uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_template not in ('ready', 'earlier', 'no_show', 'due_visit', 'visit_notes') then raise exception 'Unknown message.'; end if;
  if private.is_offer(p_template) and not private.offers_ok(p_client) then
    raise exception 'Offers off: they haven''t said yes to offer texts.';
  end if;
  body := private.text_fill(p_template, p_appt, p_client, p_message);
  new_id := public.staff_send_text(p_client, body, null, p_appt);
  update public.messages set template = p_template where id = new_id;
  return new_id;
end;
$$;

-- ---------- client page ----------
-- The tick wording (for the new-client screen, before they have a link).
create or replace function public.site_offers_wording() returns jsonb
language sql stable security definer set search_path = '' as $$
  select private.offers_wording() || jsonb_build_object('ok', true);
$$;

-- Text settings on the Me tab: same as before + where they stand for offers + the wording.
create or replace function public.site_texts(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'on', c.text_consent and c.text_stopped_at is null,
    'stopped', c.text_stopped_at is not null, 'phone', coalesce(c.phone, ''),
    'alt', case when c.text_alt_phone is not null then jsonb_build_object('name', c.text_alt_name, 'phone', c.text_alt_phone,
                                                                         'on', c.text_alt_on, 'access', c.text_alt_access) end,
    'offers', c.text_offers is true and c.text_stopped_at is null,
    'offers_asked', c.text_offers is not null,
    'offers_wording', private.offers_wording());
end;
$$;

-- Client ticks / unticks offers (setup step or Me tab).
create or replace function public.site_set_offers(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); turn_on boolean := (p ->> 'on')::boolean;
        src text := case when p ->> 'source' = 'checkin' then 'checkin' else 'texts_card' end;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if turn_on is null then return jsonb_build_object('ok', false, 'error', 'missing'); end if;
  if turn_on and c.text_stopped_at is not null then return jsonb_build_object('ok', false, 'error', 'stopped'); end if;
  perform private.set_offers(c.id, turn_on, src);
  return public.site_texts(p ->> 'code');
end;
$$;

-- New client: the answer on the consent screen, sent right after the intake.
-- Only for that intake (number + phone must match), only within an hour, only once.
create or replace function public.site_intake_offers(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r public.requests; c public.clients; turn_on boolean := (p ->> 'on')::boolean;
begin
  if turn_on is null then return jsonb_build_object('ok', false, 'error', 'missing'); end if;
  select * into r from public.requests
   where kind = 'intake' and intake_no = private.site_clean(p ->> 'intakeNo') and created_at > now() - interval '1 hour';
  if r.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into c from public.clients where id = r.client_id;
  if c.id is null or right(regexp_replace(coalesce(c.phone, ''), '\D', '', 'g'), 10)
                     <> right(regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g'), 10) then
    return jsonb_build_object('ok', false, 'error', 'notfound');
  end if;
  if c.text_offers is not null then return jsonb_build_object('ok', true); end if;  -- already answered
  perform private.set_offers(c.id, turn_on, 'new_client');
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------- staff ----------
-- Where a client stands (client page) + their record.
create or replace function public.staff_offers(p_client uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return private.offers_status(p_client) || jsonb_build_object('history',
    (select coalesce(jsonb_agg(jsonb_build_object('choice', t.choice, 'source', t.source, 'at', t.at) order by t.at desc), '[]'::jsonb)
       from public.text_consents t where t.client_id = p_client));
end;
$$;

-- Staff can only turn offers OFF (a client asks by phone). Only the client can say yes.
create or replace function public.staff_offers_off(p_client uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform private.set_offers(p_client, false, 'staff');
  return public.staff_offers(p_client);
end;
$$;

revoke all on function private.is_offer(text), private.offers_wording(), private.offers_status(uuid), private.offers_ok(uuid),
  private.set_offers(uuid, boolean, text), private.offers_on_stop() from public;
revoke all on function public.site_offers_wording(), public.site_set_offers(jsonb), public.site_intake_offers(jsonb),
  public.staff_offers(uuid), public.staff_offers_off(uuid) from public;
grant execute on function public.site_offers_wording(), public.site_set_offers(jsonb), public.site_intake_offers(jsonb) to anon, authenticated;
grant execute on function public.staff_offers(uuid), public.staff_offers_off(uuid) to authenticated;

-- Undo (only if asked):
--   drop trigger offers_on_stop on public.clients;
--   re-run the previous private.queue_text / private.queue_vip_birthdays / public.staff_send_template / public.site_texts;
--   drop function public.site_offers_wording(), public.site_set_offers(jsonb), public.site_intake_offers(jsonb),
--     public.staff_offers(uuid), public.staff_offers_off(uuid), private.set_offers(uuid, boolean, text),
--     private.offers_ok(uuid), private.offers_status(uuid), private.offers_wording(), private.is_offer(text), private.offers_on_stop();
--   (keep public.text_consents and the two columns: they are the record.)
