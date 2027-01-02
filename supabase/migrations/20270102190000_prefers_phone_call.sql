-- =====================================================================
-- Prefers a phone call (Ellice, Jan 1, 2027: "not required but optional").
--
-- Plain English:
-- * A yes/no on each client: they'd rather be called than texted. Everyone starts at no,
--   and nobody has to answer it.
-- * Staff set it on the client page (Edit contact). Clients can tick it under My details.
-- * It is a reminder for staff only. No automatic text, reminder, fee or booking changes.
-- * Combining two copies of a client keeps the yes.
-- Safe to run twice. Undo: see the end of this file.
-- =====================================================================

alter table public.clients add column if not exists prefers_call boolean not null default false;
comment on column public.clients.prefers_call is 'Would rather be called than texted. Optional; a reminder for staff, automatic texts ignore it.';

-- Same as 20261212000100, plus prefers_call.
create or replace function public.staff_update_client(p_client uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients;
  v_first text; v_last text; v_phone text; v_email text; v_address text; v_alt text; v_texts boolean; v_call boolean;
  n int := 0;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client for update;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound', 'message', 'That client wasn''t found.'); end if;

  v_first   := case when p ? 'first_name' then private.site_clean(p ->> 'first_name') else c.first_name end;
  v_last    := case when p ? 'last_name' then private.site_clean(p ->> 'last_name') else c.last_name end;
  v_email   := case when p ? 'email' then lower(private.site_clean(p ->> 'email')) else c.email end;
  v_address := case when p ? 'address' then private.site_clean(p ->> 'address') else c.address end;
  v_alt     := case when p ? 'alternate_contact' then private.site_clean(p ->> 'alternate_contact') else c.alternate_contact end;
  v_texts   := case when p ? 'text_consent' then coalesce((p ->> 'text_consent')::boolean, c.text_consent) else c.text_consent end;
  v_call    := case when p ? 'prefers_call' then coalesce((p ->> 'prefers_call')::boolean, c.prefers_call) else c.prefers_call end;

  if v_first is null then return jsonb_build_object('ok', false, 'error', 'name', 'message', 'A first name is needed.'); end if;
  if p ? 'phone' then
    if private.site_clean(p ->> 'phone') is null then
      return jsonb_build_object('ok', false, 'error', 'phone', 'message', 'A phone number is needed (it''s how we reach them).');
    end if;
    if not private.valid_phone(p ->> 'phone') then
      return jsonb_build_object('ok', false, 'error', 'phone', 'message', 'Please enter a valid 10-digit phone number.');
    end if;
    v_phone := private.format_phone(p ->> 'phone');
  else
    v_phone := c.phone;
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email', 'message', 'That email doesn''t look right.');
  end if;
  -- Someone who replied STOP can only turn texts back on themselves (by texting START).
  if v_texts and not coalesce(c.text_consent, false) and c.text_stopped_at is not null then
    return jsonb_build_object('ok', false, 'error', 'stopped',
      'message', 'They replied STOP, so only they can turn texts back on (by texting START to the salon number).');
  end if;

  update public.clients set first_name = v_first, last_name = v_last, phone = v_phone, email = v_email,
         address = v_address, alternate_contact = v_alt, text_consent = v_texts, prefers_call = v_call
   where id = c.id;   -- the emergency-contact check (different number) runs here as usual

  n := n + private.log_detail(c.id, null, 'First name', c.first_name, v_first)
         + private.log_detail(c.id, null, 'Last name', c.last_name, v_last)
         + private.log_detail(c.id, null, 'Phone', c.phone, v_phone)
         + private.log_detail(c.id, null, 'Email', c.email, v_email)
         + private.log_detail(c.id, null, 'Address', c.address, v_address)
         + private.log_detail(c.id, null, 'Emergency contact', c.alternate_contact, v_alt)
         + private.log_detail(c.id, null, 'Text reminders', case when c.text_consent then 'on' else 'off' end,
                              case when v_texts then 'on' else 'off' end)
         + private.log_detail(c.id, null, 'Prefers a phone call', case when c.prefers_call then 'yes' else 'no' end,
                              case when v_call then 'yes' else 'no' end);
  return jsonb_build_object('ok', true, 'changed', n);
exception when others then
  if sqlerrm = 'emergency_phone_same' then
    return jsonb_build_object('ok', false, 'error', 'emergency', 'message', 'The emergency contact needs a different phone number from the client''s.');
  end if;
  raise;
end;
$$;
revoke all on function public.staff_update_client(uuid, jsonb) from public, anon;
grant execute on function public.staff_update_client(uuid, jsonb) to authenticated;

-- The client's own tick (My details). Without "on" it only reads.
create or replace function public.site_prefers_call(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); v_on boolean := (p ->> 'on')::boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if v_on is not null and c.prefers_call is distinct from v_on then
    update public.clients set prefers_call = v_on where id = c.id;
    c.prefers_call := v_on;
  end if;
  return jsonb_build_object('ok', true, 'on', c.prefers_call);
end;
$$;
revoke all on function public.site_prefers_call(jsonb) from public;
grant execute on function public.site_prefers_call(jsonb) to anon, authenticated;

-- Combining two copies of a client: keep the yes from either one.
do $do$
declare
  d text := pg_get_functiondef('private.merge_clients(uuid, uuid)'::regprocedure);
  a text := 'k.text_consent or d.text_consent,';
begin
  if d like '%prefers_call%' then return; end if;
  if position(a in d) = 0 then raise exception 'merge_clients: the line to add to was not found'; end if;
  execute replace(d, a, a || E'\n    prefers_call      = k.prefers_call or d.prefers_call,');
end;
$do$;

-- Undo (only if asked): re-run staff_update_client from 20261212000100 and merge_clients from 20261204000100;
--   drop function public.site_prefers_call(jsonb);  alter table public.clients drop column prefers_call;
