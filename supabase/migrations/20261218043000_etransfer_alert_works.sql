-- The "e-Transfer never arrived" list (public.etransfers_not_received) reads its start date from
-- private.settings. The view runs as the person asking (security_invoker), and staff cannot read
-- that private table, so every request was refused ("permission denied for table settings") and
-- the staff screen always showed 0. Staff still do not get the table: they get one date, through
-- a function that only answers staff.

create or replace function private.etransfer_confirm_since()
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case when private.is_staff() or private.is_reviewer()
              then (select value::timestamptz from private.settings where key = 'etransfer_confirm_since') end
$$;
revoke all on function private.etransfer_confirm_since() from public, anon;
grant execute on function private.etransfer_confirm_since() to authenticated, service_role;

create or replace view public.etransfers_not_received
with (security_invoker = true) as
  select p.id as payment_id, p.appointment_id, p.client_id, p.amount, p.taken_at, a.starts_at,
         c.first_name, c.last_name
    from public.payments p
    join public.appointments a on a.id = p.appointment_id
    join public.clients c on c.id = p.client_id
   where p.method = 'etransfer' and p.verified_at is null
     and p.taken_at < now() - interval '7 days'
     and p.taken_at >= (select private.etransfer_confirm_since())
     and not exists (select 1 from public.etransfers x where x.payment_id = p.id);
revoke all on public.etransfers_not_received from anon;
grant select on public.etransfers_not_received to authenticated;
