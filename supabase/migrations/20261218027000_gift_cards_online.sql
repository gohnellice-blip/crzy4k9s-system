-- =====================================================================
-- Gift cards online (SH-27 step 1, Dec 18). Ellice's OK, Dec 18: build it now, e-Transfer or pay
-- at the salon to start, and keep it switched off until the switch from the old system.
--
-- Plain English (the rules themselves live in the private project docs):
--   * New setting "gift_cards_online", OFF when this is merged. While it is off the client site
--     shows nothing about gift cards and nobody can ask for one online. Turning it on is its own decision.
--   * When it is on, anyone (no sign-in) can ask for a gift card: an amount, who it's from and for,
--     an optional note, their mobile number, printable or physical, e-Transfer or pay at the salon.
--     That makes a REQUEST, not a card. A request has no code and is worth nothing.
--   * Staff see the requests under Gift cards. When the money is in, staff tap Confirm. Only then
--     is a real gift card made, by the same staff_sell_gift_card() the till uses, so Reports, HST
--     (none at sale, 13% when used) and "owed on cards" work exactly as before.
--   * The buyer keeps a private link. It shows "waiting for payment" until staff confirm, then the
--     card with its code. Nothing is texted or emailed by this change.
--   * If the request was paid by e-Transfer, staff can tick the matching notice so it leaves the
--     e-Transfers "to check" list.
-- Adds only: one setting, one table, six functions. Nothing existing is rewritten. Safe to run twice.
--
-- Undo (by hand, only if needed, and never once a request is paid):
--   update public.app_settings set value = 'false' where key = 'gift_cards_online';
--   then drop the six functions below and the gift_card_requests table.
-- =====================================================================

insert into public.app_settings (key, value) values ('gift_cards_online', 'false') on conflict (key) do nothing;

create table if not exists public.gift_card_requests (
  id           uuid primary key default gen_random_uuid(),
  token        text not null unique check (token ~ '^[0-9a-f]{64}$'),     -- the private link (never guessable)
  ref          text not null unique check (ref ~ '^GIFT-[A-Z0-9]{4}$'),   -- goes in the e-Transfer message
  amount       numeric(8, 2) not null check (amount >= 1 and amount <= 5000),
  from_name    text not null check (length(btrim(from_name)) between 1 and 80),
  for_name     text check (for_name is null or length(for_name) <= 80),
  note         text check (note is null or length(note) <= 300),
  phone        text not null check (phone ~ '^[0-9]{10}$'),
  delivery     text not null check (delivery in ('printable', 'physical')),
  pay_how      text not null check (pay_how in ('etransfer', 'salon')),
  client_id    uuid references public.clients (id) on delete set null,   -- only if they asked from their own link
  status       text not null default 'waiting' check (status in ('waiting', 'paid', 'cancelled')),
  gift_card_id uuid references public.gift_cards (id) on delete restrict,
  created_at   timestamptz not null default now(),
  decided_at   timestamptz,
  decided_by   uuid references public.staff (id) on delete set null,
  decided_note text check (decided_note is null or length(decided_note) <= 300),
  constraint gift_card_requests_paid_has_card check ((status = 'paid') = (gift_card_id is not null))
);
create index if not exists gift_card_requests_status_idx on public.gift_card_requests (status, created_at desc);
create index if not exists gift_card_requests_client_idx on public.gift_card_requests (client_id);
create index if not exists gift_card_requests_card_idx on public.gift_card_requests (gift_card_id);
create index if not exists gift_card_requests_decided_by_idx on public.gift_card_requests (decided_by);
alter table public.gift_card_requests enable row level security;
revoke all on table public.gift_card_requests from anon, authenticated;
grant select on table public.gift_card_requests to authenticated;
drop policy if exists "staff: read" on public.gift_card_requests;
create policy "staff: read" on public.gift_card_requests for select to authenticated using ((select private.is_staff()));

-- Is buying online switched on?
create or replace function private.gift_cards_online_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'gift_cards_online'), false)
$$;
revoke all on function private.gift_cards_online_on() from public, anon, authenticated;

-- The client site asks this before it shows anything about gift cards.
create or replace function public.site_gift_cards_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select private.gift_cards_online_on()
$$;
revoke all on function public.site_gift_cards_on() from public;
grant execute on function public.site_gift_cards_on() to anon, authenticated;

-- Ask for a gift card. p: { amount, from, for, note, phone, delivery, pay, code (their own link, optional) }.
-- Returns { ok: true, token, ref, amount } or { ok: false, why }.
create or replace function public.site_gift_card_request(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare amt numeric; v_from text := nullif(btrim(left(coalesce(p ->> 'from', ''), 80)), '');
        v_for text := nullif(btrim(left(coalesce(p ->> 'for', ''), 80)), '');
        v_note text := nullif(btrim(left(coalesce(p ->> 'note', ''), 300)), '');
        v_phone text := regexp_replace(coalesce(p ->> 'phone', ''), '[^0-9]', '', 'g');
        v_delivery text := coalesce(p ->> 'delivery', 'printable'); v_pay text := coalesce(p ->> 'pay', 'etransfer');
        v_client uuid; v_token text; v_ref text; tries int := 0;
        letters constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';   -- no 0/O, 1/I/L
begin
  if not private.gift_cards_online_on() then return jsonb_build_object('ok', false, 'why', 'off'); end if;
  begin amt := round((p ->> 'amount')::numeric, 2); exception when others then amt := null; end;
  if amt is null or amt < 1 or amt > 5000 then return jsonb_build_object('ok', false, 'why', 'amount'); end if;
  if v_from is null then return jsonb_build_object('ok', false, 'why', 'from'); end if;
  if length(v_phone) = 11 and left(v_phone, 1) = '1' then v_phone := substr(v_phone, 2); end if;
  if v_phone !~ '^[2-9][0-9]{9}$' then return jsonb_build_object('ok', false, 'why', 'phone'); end if;
  if v_delivery not in ('printable', 'physical') or v_pay not in ('etransfer', 'salon') then
    return jsonb_build_object('ok', false, 'why', 'choice');
  end if;
  -- Keep pranks and floods out: a few open requests per phone, and a cap on new requests per hour overall.
  perform pg_advisory_xact_lock(hashtext('gift_card_requests'));
  if (select count(*) from public.gift_card_requests where phone = v_phone and status = 'waiting') >= 5
     or (select count(*) from public.gift_card_requests where created_at > now() - interval '1 hour') >= 30 then
    return jsonb_build_object('ok', false, 'why', 'busy');
  end if;
  if nullif(btrim(coalesce(p ->> 'code', '')), '') is not null then
    select id into v_client from public.clients where link_code = upper(btrim(p ->> 'code'));
  end if;
  loop
    tries := tries + 1;
    v_ref := 'GIFT-' || (select string_agg(substr(letters, 1 + floor(random() * length(letters))::int, 1), '') from generate_series(1, 4));
    exit when not exists (select 1 from public.gift_card_requests r where r.ref = v_ref);
    if tries > 30 then return jsonb_build_object('ok', false, 'why', 'busy'); end if;
  end loop;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.gift_card_requests (token, ref, amount, from_name, for_name, note, phone, delivery, pay_how, client_id)
  values (v_token, v_ref, amt, v_from, v_for, v_note, v_phone, v_delivery, v_pay, v_client);
  return jsonb_build_object('ok', true, 'token', v_token, 'ref', v_ref, 'amount', amt);
end;
$$;
revoke all on function public.site_gift_card_request(jsonb) from public;
grant execute on function public.site_gift_card_request(jsonb) to anon, authenticated;

-- The buyer's private link. Shows the request; the card's code and what's left only once it's paid.
-- Works whether or not buying online is switched on, so a link already given out keeps working.
create or replace function public.site_gift_card(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.gift_card_requests; g public.gift_cards;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then return jsonb_build_object('ok', false); end if;
  select * into r from public.gift_card_requests where token = p_token;
  if r.id is null then return jsonb_build_object('ok', false); end if;
  if r.status = 'paid' then select * into g from public.gift_cards where id = r.gift_card_id; end if;
  return jsonb_build_object('ok', true, 'status', r.status, 'amount', r.amount, 'from', r.from_name, 'for', r.for_name,
    'note', r.note, 'ref', r.ref, 'delivery', r.delivery, 'pay', r.pay_how, 'asked_at', r.created_at)
    || case when g.id is not null then jsonb_build_object('code', g.code, 'balance', private.gift_card_balance(g.id)) else '{}'::jsonb end;
end;
$$;
revoke all on function public.site_gift_card(text) from public;
grant execute on function public.site_gift_card(text) to anon, authenticated;

-- Staff: requests waiting for payment (oldest first), then the last 20 answered.
-- "etransfers" = notices still to check for exactly that amount, as a hint; staff decide.
create or replace function public.staff_gift_card_requests()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'on', private.gift_cards_online_on(),
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'ref', r.ref, 'amount', r.amount, 'from', r.from_name,
        'for', r.for_name, 'note', r.note, 'phone', r.phone, 'delivery', r.delivery, 'pay', r.pay_how, 'asked_at', r.created_at,
        'token', r.token, 'client_id', r.client_id,
        'etransfers', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'sender', e.sender, 'received_at', e.received_at) order by e.received_at)
                                  from public.etransfers e
                                 where e.status = 'check' and e.amount = r.amount and e.received_at > r.created_at - interval '1 day'), '[]'::jsonb))
        order by r.created_at) from public.gift_card_requests r where r.status = 'waiting'), '[]'::jsonb),
    'done', coalesce((select jsonb_agg(x order by x ->> 'decided_at' desc) from (
        select jsonb_build_object('id', r.id, 'ref', r.ref, 'amount', r.amount, 'from', r.from_name, 'for', r.for_name, 'phone', r.phone,
                 'delivery', r.delivery, 'status', r.status, 'decided_at', r.decided_at, 'decided_note', r.decided_note, 'token', r.token,
                 'code', (select g.code from public.gift_cards g where g.id = r.gift_card_id),
                 'by', (select display_name from public.staff where id = r.decided_by)) as x
          from public.gift_card_requests r where r.status <> 'waiting' order by r.decided_at desc limit 20) y), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_gift_card_requests() from public, anon;
grant execute on function public.staff_gift_card_requests() to authenticated;

-- Staff: the money is in. Makes the real card (same as selling one at the till) and marks the request paid.
-- p_etransfer: the e-Transfer notice this was, if any; it leaves the "to check" list.
create or replace function public.staff_gift_card_request_confirm(p_request uuid, p_method text, p_etransfer text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.gift_card_requests; sold jsonb; e public.etransfers;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into r from public.gift_card_requests where id = p_request for update;
  if r.id is null then raise exception 'no_such_request'; end if;
  if r.status <> 'waiting' then raise exception 'already_answered' using hint = 'This request is already ' || r.status || '.'; end if;
  if p_method is null or p_method not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer') then
    raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash or e-Transfer.';
  end if;
  if p_etransfer is not null then
    select * into e from public.etransfers where id = p_etransfer for update;
    if e.id is null or e.status <> 'check' then raise exception 'etransfer_gone' using hint = 'That e-Transfer was already dealt with. Refresh and try again.'; end if;
    if e.amount <> r.amount then raise exception 'etransfer_amount' using hint = 'That e-Transfer is not for the same amount as the card.'; end if;
    if p_method <> 'etransfer' then raise exception 'bad_method' using hint = 'Pick e-Transfer when you tick an e-Transfer.'; end if;
  end if;
  sold := public.staff_sell_gift_card(r.amount, r.client_id, r.from_name, r.for_name,
            jsonb_build_array(jsonb_build_object('amount', r.amount, 'method', p_method, 'note', 'Online request ' || r.ref)), r.note);
  update public.gift_card_requests set status = 'paid', gift_card_id = (sold ->> 'id')::uuid, decided_at = now(),
         decided_by = (select id from public.staff where id = (select auth.uid()))
   where id = r.id;
  if p_etransfer is not null then
    update public.etransfers set status = 'ignored', note = 'Gift card ' || (sold ->> 'code') where id = p_etransfer;
  end if;
  return jsonb_build_object('code', sold ->> 'code', 'amount', r.amount, 'token', r.token, 'phone', r.phone, 'delivery', r.delivery);
end;
$$;
revoke all on function public.staff_gift_card_request_confirm(uuid, text, text) from public, anon;
grant execute on function public.staff_gift_card_request_confirm(uuid, text, text) to authenticated;

-- Staff: this request isn't going ahead (never paid, a mistake, a prank). No card is made.
create or replace function public.staff_gift_card_request_cancel(p_request uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.gift_card_requests;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into r from public.gift_card_requests where id = p_request for update;
  if r.id is null then raise exception 'no_such_request'; end if;
  if r.status <> 'waiting' then raise exception 'already_answered' using hint = 'This request is already ' || r.status || '.'; end if;
  update public.gift_card_requests set status = 'cancelled', decided_at = now(),
         decided_by = (select id from public.staff where id = (select auth.uid())),
         decided_note = nullif(btrim(left(coalesce(p_reason, ''), 300)), '')
   where id = r.id;
end;
$$;
revoke all on function public.staff_gift_card_request_cancel(uuid, text) from public, anon;
grant execute on function public.staff_gift_card_request_cancel(uuid, text) to authenticated;
