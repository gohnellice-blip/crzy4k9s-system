-- Missed calls and voicemails from Quo show up for staff (Dec 21, 2026).
-- Calls and voicemails used to live only in the Quo app. Now the texting helper (Edge Function "quo") passes
-- missed calls and voicemails here, and each one becomes an automatic note in Notifications for both staff:
--   "Missed call: <client or number>, <time>"  or  "Voicemail: <client or number>, <time>. <transcript>"
-- Answered calls and calls we made are not saved. Nothing here sends a text or changes a visit.
-- Safe to run twice. To undo: drop function public.calls_incoming; drop table public.calls.

create table if not exists public.calls (
  id                   uuid primary key default gen_random_uuid(),
  quo_call_id          text not null unique,
  phone                text,
  client_id            uuid references public.clients (id) on delete set null,
  called_at            timestamptz not null default now(),
  has_voicemail        boolean not null default false,
  voicemail_transcript text,
  voicemail_url        text,
  voicemail_seconds    integer,
  note_id              uuid references public.staff_notes (id) on delete set null,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create index if not exists calls_client_idx on public.calls (client_id, called_at desc);

alter table public.calls enable row level security;
revoke all on table public.calls from anon;
drop policy if exists calls_staff_read on public.calls;
create policy calls_staff_read on public.calls for select to authenticated using (private.is_staff());

-- Called only by the texting helper (service role), once per Quo event. p_kind: 'missed' or 'voicemail'.
-- The same call can arrive more than once (missed, then its voicemail): one row and one note per call,
-- and a voicemail rewrites the note so it shows the transcript.
create or replace function public.calls_incoming(
  p_call_id text, p_from text, p_kind text, p_at timestamptz default now(),
  p_transcript text default null, p_url text default null, p_seconds integer default null)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_phone text := private.e164(p_from); c public.clients; r public.calls; who text; at_txt text; v_body text;
begin
  if p_call_id is null or btrim(p_call_id) = '' or p_kind not in ('missed', 'voicemail') then return null; end if;

  select * into c from public.clients
   where v_phone is not null
     and (private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone))
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;

  insert into public.calls (quo_call_id, phone, client_id, called_at)
  values (p_call_id, coalesce(v_phone, p_from), c.id, coalesce(p_at, now()))
  on conflict (quo_call_id) do update set
    phone = coalesce(public.calls.phone, excluded.phone),
    client_id = coalesce(public.calls.client_id, excluded.client_id),
    updated_at = now()
  returning * into r;

  if p_kind = 'voicemail' then
    update public.calls set has_voicemail = true,
           voicemail_transcript = coalesce(nullif(btrim(p_transcript), ''), voicemail_transcript),
           voicemail_url = coalesce(p_url, voicemail_url),
           voicemail_seconds = coalesce(p_seconds, voicemail_seconds),
           updated_at = now()
     where id = r.id returning * into r;
  end if;

  if r.client_id is not null and c.id is null then select * into c from public.clients where id = r.client_id; end if;
  who := coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), '') || ', ', '')
      || coalesce(r.phone, 'unknown number');
  at_txt := to_char(r.called_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  v_body := case when r.has_voicemail then
      'Voicemail: ' || who || ', ' || at_txt || '. '
      || coalesce('"' || left(r.voicemail_transcript, 600) || '"', 'No transcript yet.') || ' Listen in the Quo app.'
    else 'Missed call: ' || who || ', ' || at_txt || '. No voicemail.' end;

  -- One note per call: update it while nobody has tapped Got it, otherwise leave it alone
  -- (a voicemail that arrives after Got it gets its own note).
  if r.note_id is not null and exists (select 1 from public.staff_notes n where n.id = r.note_id and not n.done) then
    update public.staff_notes set body = v_body where id = r.note_id;
  elsif r.note_id is null
     or (p_kind = 'voicemail' and not exists (select 1 from public.staff_notes n where n.id = r.note_id and n.body like 'Voicemail:%')) then
    insert into public.staff_notes (author_id, to_id, body) values (null, null, v_body) returning id into r.note_id;
    update public.calls set note_id = r.note_id where id = r.id;
  end if;
  return r.id;
end;
$function$;
revoke all on function public.calls_incoming(text, text, text, timestamptz, text, text, integer) from public, anon, authenticated;
grant execute on function public.calls_incoming(text, text, text, timestamptz, text, text, integer) to service_role;
