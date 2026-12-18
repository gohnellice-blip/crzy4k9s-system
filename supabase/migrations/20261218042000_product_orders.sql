-- =====================================================================
-- Take-home shop: order for pickup (SH-27 step 3, Dec 18). Ellice, Dec 18: "lets finish what we can".
--
-- Plain English (the rules themselves live in the private project docs):
--   * New setting "product_orders", OFF when this is merged. While it is off, clients see nothing new.
--   * A signed-in client can ask for take-home products that are on the menu (the retail lines), to pick
--     up at the salon. They choose to pay at pickup or by e-Transfer.
--   * An order is an ASK. No money is recorded here and no price changes. When the client picks up,
--     staff ring it up with the existing "Sell a product" step, then mark the order picked up.
--   * Staff move an order: asked -> ready -> picked up, or cancel it. The client can cancel while it is
--     still "asked".
--   * The price on each line is the menu price at the time of asking, plus HST at pickup.
--   * No text or email is sent by this change. No menu line or price is added or changed.
-- Adds only; nothing existing is rewritten. Safe to run twice.
-- Undo (by hand, only if needed): update public.app_settings set value = 'false' where key = 'product_orders';
-- =====================================================================

insert into public.app_settings (key, value) values ('product_orders', 'false') on conflict (key) do nothing;

create table if not exists public.product_orders (
  id         uuid primary key default gen_random_uuid(),
  client_id  uuid not null references public.clients (id) on delete cascade,
  status     text not null default 'asked' check (status in ('asked', 'ready', 'picked_up', 'cancelled')),
  pay        text not null check (pay in ('pickup', 'etransfer')),
  note       text check (note is null or length(note) <= 300),
  asked_at   timestamptz not null default now(),
  ready_at   timestamptz,
  closed_at  timestamptz,
  closed_by  uuid references public.staff (id) on delete set null,
  staff_note text check (staff_note is null or length(staff_note) <= 200)
);
create index if not exists product_orders_client_idx on public.product_orders (client_id);
create index if not exists product_orders_closed_by_idx on public.product_orders (closed_by);
create index if not exists product_orders_open_idx on public.product_orders (status) where status in ('asked', 'ready');

create table if not exists public.product_order_items (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.product_orders (id) on delete cascade,
  service_id  uuid references public.services (id) on delete set null,
  description text not null,
  qty         integer not null check (qty between 1 and 20),
  price       numeric(8, 2) not null check (price >= 0)   -- each, before HST, the menu price when asked
);
create index if not exists product_order_items_order_idx on public.product_order_items (order_id);
create index if not exists product_order_items_service_idx on public.product_order_items (service_id);

alter table public.product_orders enable row level security;
alter table public.product_order_items enable row level security;
revoke all on table public.product_orders from anon, authenticated;
revoke all on table public.product_order_items from anon, authenticated;
grant select on table public.product_orders to authenticated;
grant select on table public.product_order_items to authenticated;
drop policy if exists "staff: read" on public.product_orders;
create policy "staff: read" on public.product_orders for select to authenticated using ((select private.is_staff()));
drop policy if exists "staff: read" on public.product_order_items;
create policy "staff: read" on public.product_order_items for select to authenticated using ((select private.is_staff()));
drop trigger if exists product_orders_redirect_client on public.product_orders;
create trigger product_orders_redirect_client before insert on public.product_orders
  for each row execute function private.redirect_client();

create or replace function private.product_orders_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'product_orders'), false)
$$;
revoke all on function private.product_orders_on() from public, anon, authenticated;

create or replace function public.site_shop_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select private.product_orders_on()
$$;
revoke all on function public.site_shop_on() from public;
grant execute on function public.site_shop_on() to anon, authenticated;

-- One order as the client and staff see it.
create or replace function private.product_order_json(p_order uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', o.id, 'status', o.status, 'pay', o.pay, 'note', o.note, 'asked_at', o.asked_at,
    'staff_note', o.staff_note,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', i.description, 'qty', i.qty, 'price', i.price, 'service', i.service_id) order by i.description)
                         from public.product_order_items i where i.order_id = o.id), '[]'::jsonb),
    'subtotal', coalesce((select sum(i.price * i.qty) from public.product_order_items i where i.order_id = o.id), 0))
  from public.product_orders o where o.id = p_order
$$;
revoke all on function private.product_order_json(uuid) from public, anon, authenticated;

-- Client: what can be ordered, and their own orders (open ones, plus anything closed in the last 30 days).
create or replace function public.site_shop(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.product_orders_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  return jsonb_build_object('ok', true,
    'items', coalesce((select jsonb_agg(jsonb_build_object('service', s.id, 'name', s.name, 'price', s.base_price) order by s.sort_order, s.name)
                         from public.services s where s.category = 'retail' and s.active and s.base_price is not null and s.add_on_mode is null), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(private.product_order_json(o.id) order by o.asked_at desc)
                          from public.product_orders o
                         where o.client_id = c.id and (o.status in ('asked', 'ready') or o.closed_at > now() - interval '30 days')), '[]'::jsonb));
end;
$$;
revoke all on function public.site_shop(text) from public;
grant execute on function public.site_shop(text) to anon, authenticated;

-- Client: ask for an order. p = {code, items: [{service, qty}], pay: 'pickup'|'etransfer', note}
create or replace function public.site_shop_order(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); it jsonb; s public.services; q int; oid uuid; n int := 0;
        v_pay text := coalesce(p ->> 'pay', 'pickup');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.product_orders_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  if v_pay not in ('pickup', 'etransfer') then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' or jsonb_array_length(p -> 'items') = 0 then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  if jsonb_array_length(p -> 'items') > 20 then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if (select count(*) from public.product_orders where client_id = c.id and status in ('asked', 'ready')) >= 3 then
    return jsonb_build_object('ok', false, 'error', 'too_many');
  end if;
  insert into public.product_orders (client_id, pay, note)
  values (c.id, v_pay, nullif(btrim(left(p ->> 'note', 300)), '')) returning id into oid;
  for it in select * from jsonb_array_elements(p -> 'items') loop
    begin
      select * into s from public.services where id = (it ->> 'service')::uuid and category = 'retail' and active and base_price is not null and add_on_mode is null;
      q := coalesce(nullif(it ->> 'qty', '')::int, 1);
    exception when others then raise exception 'bad_order'; end;
    if s.id is null or q < 1 or q > 20 then raise exception 'bad_order'; end if;
    if exists (select 1 from public.product_order_items where order_id = oid and service_id = s.id) then raise exception 'bad_order'; end if;
    insert into public.product_order_items (order_id, service_id, description, qty, price) values (oid, s.id, s.name, q, s.base_price);
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'order', private.product_order_json(oid));
exception when others then
  if sqlerrm = 'bad_order' then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  raise;
end;
$$;
revoke all on function public.site_shop_order(jsonb) from public;
grant execute on function public.site_shop_order(jsonb) to anon, authenticated;

-- Client: cancel their own order while it is still "asked". p = {code, order}
create or replace function public.site_shop_cancel(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); o public.product_orders;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin select * into o from public.product_orders where id = (p ->> 'order')::uuid and client_id = c.id for update;
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad'); end;
  if o.id is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if o.status <> 'asked' then return jsonb_build_object('ok', false, 'error', 'staff'); end if;
  update public.product_orders set status = 'cancelled', closed_at = now() where id = o.id;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.site_shop_cancel(jsonb) from public;
grant execute on function public.site_shop_cancel(jsonb) to anon, authenticated;

-- Staff: open orders (oldest first), and whether the client side is switched on.
create or replace function public.staff_product_orders()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object('on', private.product_orders_on(),
    'orders', coalesce((select jsonb_agg(private.product_order_json(o.id)
          || jsonb_build_object('client_id', c.id, 'client', btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), 'phone', c.phone)
          order by o.asked_at)
        from public.product_orders o join public.clients c on c.id = o.client_id
       where o.status in ('asked', 'ready')), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_product_orders() from public, anon;
grant execute on function public.staff_product_orders() to authenticated;

-- Staff: move an order. p_status: 'ready', 'picked_up' or 'cancelled'. No money is recorded here.
create or replace function public.staff_product_order_set(p_order uuid, p_status text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.product_orders;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into o from public.product_orders where id = p_order for update;
  if o.id is null then raise exception 'no_such_order'; end if;
  if o.status not in ('asked', 'ready') then raise exception 'order_closed' using hint = 'This order is already closed.'; end if;
  if p_status = 'ready' then
    update public.product_orders set status = 'ready', ready_at = now(),
           staff_note = coalesce(nullif(btrim(left(p_note, 200)), ''), staff_note) where id = o.id;
  elsif p_status in ('picked_up', 'cancelled') then
    update public.product_orders set status = p_status, closed_at = now(), closed_by = (select id from public.staff where id = (select auth.uid())),
           staff_note = coalesce(nullif(btrim(left(p_note, 200)), ''), staff_note) where id = o.id;
  else
    raise exception 'bad_status';
  end if;
  return private.product_order_json(o.id);
end;
$$;
revoke all on function public.staff_product_order_set(uuid, text, text) from public, anon;
grant execute on function public.staff_product_order_set(uuid, text, text) to authenticated;
