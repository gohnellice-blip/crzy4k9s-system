-- =====================================================================
-- New estimate: the client OKs any price increase first (Ellice, Dec 5)
--
-- Plain English:
--   * Every visit remembers the total the client agreed to (before tax):
--     what they saw when they booked, or the last new estimate they OK'd.
--   * If the visit's total goes ABOVE that (a price change, an added
--     service, a different service), the staff screen shows
--     "New estimate not OK'd yet" until the client says yes.
--   * Staff tap "Text them for OK" (with a short reason the client sees),
--     or "OK'd in person" / "OK'd by phone". Every OK is saved with when
--     and how: a written record.
--   * The client replies YES (or OK) to approve, NO to talk to us first.
--     A full-access second number counts; texts-only does not.
--   * Lower prices never need an OK.
-- =====================================================================

alter table public.appointments add column if not exists agreed_total numeric(8, 2);
comment on column public.appointments.agreed_total is 'Pre-tax total the client agreed to (at booking or a later OK''d new estimate).';

-- Everything already booked: what's on it now is what they agreed to.
update public.appointments a set agreed_total = private.visit_subtotal(a.id)
 where a.agreed_total is null and a.status in ('booked', 'requested');

create table if not exists public.estimate_approvals (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  client_id      uuid not null references public.clients (id) on delete cascade,
  old_total      numeric(8, 2) not null,
  new_total      numeric(8, 2) not null,
  reason         text not null,
  status         text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'replaced')),
  how            text,
  asked_at       timestamptz not null default now(),
  answered_at    timestamptz,
  asked_by       uuid references auth.users (id) on delete set null default auth.uid()
);
create index if not exists estimate_approvals_appt_idx on public.estimate_approvals (appointment_id);
alter table public.estimate_approvals enable row level security;
drop policy if exists "staff: full access" on public.estimate_approvals;
create policy "staff: full access" on public.estimate_approvals for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update on public.estimate_approvals to authenticated;
revoke all on public.estimate_approvals from anon;

-- New bookings: the total at booking is the agreed total (set as the lines are added while booking).
create or replace function private.set_agreed_total() returns trigger
language plpgsql security definer set search_path = '' as $$
declare appt uuid := coalesce(new.appointment_id, old.appointment_id);
begin
  update public.appointments set agreed_total = private.visit_subtotal(appt)
   where id = appt and created_at > now() - interval '15 minutes' and status in ('booked', 'requested')
     and not exists (select 1 from public.estimate_approvals e where e.appointment_id = appt);
  return null;
end;
$$;
revoke all on function private.set_agreed_total() from public;
drop trigger if exists items_agreed_total on public.appointment_items;
create trigger items_agreed_total after insert or update of quoted_price or delete on public.appointment_items
  for each row execute function private.set_agreed_total();

update public.app_settings set value = value || jsonb_build_object(
  'new_estimate', 'Hi {first}! We''ve checked {pets} today and want to make sure you''re in the loop before we go ahead: {message}The new estimate for this visit is {new_total} + HST (it was {old_total}). Please reply YES to OK it, or NO and we''ll call you to talk it through. - Crzy4k9s & Cats 2 (calls: {calls})',
  'estimate_ok',  'Thank you! The new estimate is OK''d, and we''ll carry on with {pets}''s visit. - Crzy4k9s & Cats 2',
  'estimate_no',  'No problem. We''ve paused and one of us will call you shortly to talk it through. - Crzy4k9s & Cats 2 (calls: {calls})')
 where key = 'text_templates';

-- Staff: ask for an OK by text, or record one given in person / by phone.
create or replace function public.staff_estimate_ok(p_appt uuid, p_how text, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; total numeric := private.visit_subtotal(p_appt); why text := nullif(left(btrim(coalesce(p_reason, '')), 200), '');
        body text; was numeric;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appt;
  if a.id is null then raise exception 'Appointment not found.'; end if;
  was := coalesce(a.agreed_total, total);
  if why is null then raise exception 'Add a short reason the client will understand (e.g. matting behind the ears).'; end if;
  why := why || case when why ~ '[.!?]$' then '' else '.' end;
  update public.estimate_approvals set status = 'replaced', answered_at = now() where appointment_id = a.id and status = 'pending';
  if p_how = 'text' then
    insert into public.estimate_approvals (appointment_id, client_id, old_total, new_total, reason)
    values (a.id, a.client_id, was, total, why);
    body := private.text_fill('new_estimate', a.id, a.client_id, why);
    body := replace(replace(body, '{new_total}', private.money_text(total)), '{old_total}', private.money_text(was));
    perform public.staff_send_text(a.client_id, body, null, a.id);
    update public.messages set template = 'new_estimate'
     where id = (select id from public.messages where appointment_id = a.id and direction = 'outgoing' order by created_at desc limit 1);
    return jsonb_build_object('ok', true, 'status', 'pending');
  elsif p_how in ('in_person', 'phone') then
    insert into public.estimate_approvals (appointment_id, client_id, old_total, new_total, reason, status, how, answered_at)
    values (a.id, a.client_id, was, total, why, 'approved', case p_how when 'phone' then 'OK''d by phone' else 'OK''d in person' end, now());
    update public.appointments set agreed_total = total where id = a.id;
    return jsonb_build_object('ok', true, 'status', 'approved');
  end if;
  raise exception 'Choose text, in person or phone.';
end;
$$;
revoke all on function public.staff_estimate_ok(uuid, text, text) from public, anon;
grant execute on function public.staff_estimate_ok(uuid, text, text) to authenticated;

drop function if exists private.estimate_answer(uuid, boolean, text);
-- The client's answer (from a text).
create or replace function private.estimate_answer(p_client uuid, p_yes boolean, p_how text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e public.estimate_approvals;
begin
  select * into e from public.estimate_approvals where client_id = p_client and status = 'pending' order by asked_at desc limit 1;
  if e.id is null then return null; end if;
  update public.estimate_approvals set status = case when p_yes then 'approved' else 'declined' end, how = p_how, answered_at = now()
   where id = e.id;
  if p_yes then update public.appointments set agreed_total = e.new_total where id = e.appointment_id; end if;
  return e.appointment_id;
end;
$$;
revoke all on function private.estimate_answer(uuid, boolean, text) from public;

-- Staff screen: where each visit stands.
create or replace function public.staff_estimate_status(p_appt uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; total numeric := private.visit_subtotal(p_appt); e public.estimate_approvals;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appt;
  select * into e from public.estimate_approvals where appointment_id = p_appt order by asked_at desc limit 1;
  return jsonb_build_object('total', total, 'agreed', coalesce(a.agreed_total, total),
    'needs_ok', total > coalesce(a.agreed_total, total) + 0.004,
    'last', case when e.id is not null then jsonb_build_object('status', e.status, 'how', e.how, 'reason', e.reason,
              'new_total', e.new_total, 'asked_at', e.asked_at, 'answered_at', e.answered_at) end);
end;
$$;
revoke all on function public.staff_estimate_status(uuid) from public, anon;
grant execute on function public.staff_estimate_status(uuid) to authenticated;

-- Replies: YES / NO answer a waiting new estimate.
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
  -- A "texts only" second number: their replies come to Shauntra and Ellice, nothing automatic.
  if via_alt and coalesce(c.text_alt_access, 'full') = 'texts_only' then return new_id; end if;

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

  -- A new estimate waiting for their OK: YES approves it, NO passes it to us.
  if cid is not null and exists (select 1 from public.estimate_approvals e where e.client_id = cid and e.status = 'pending'
                                   and e.asked_at > now() - interval '2 days') then
    if word ~ '^(YES|Y|OK|OKAY|SURE|APPROVED?|SOUNDS GOOD|👍)[.!]*$' then
      nxt := private.estimate_answer(cid, true, 'Text YES from ' || v_phone);
      perform private.queue_reply('estimate_ok', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    elsif word ~ '^(NO|N|NOPE)[.!]*$' then
      nxt := private.estimate_answer(cid, false, 'Text NO from ' || v_phone);
      perform private.queue_reply('estimate_no', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    end if;
  end if;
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
