-- =====================================================================
-- STEP 1 · FOUNDATION · Part 2 of 2: who can see what
--
-- Plain English:
-- - Nobody sees anything unless a rule below allows it.
-- - Ellice and Shauntra (staff) can see and change everything.
--   Only the owner can add or change staff accounts.
-- - A client who logs in sees only their own household: their own
--   details, pets, appointments, balance, signed policies, and the
--   report cards written for them once sent. Staff notes are never
--   visible to clients. They can send appointment and
--   cancel requests, and see the service menu. Nothing else.
-- - Visitors who are not logged in see nothing at all. The new-client
--   intake form will reach the database through a safe server function
--   in a later step, not directly.
-- These rules are enforced by the database itself, so a mistake in a
-- screen can't show one client another client's information.
-- =====================================================================

-- Helper checks live in a private area that the website can't call directly.
create schema if not exists private;
grant usage on schema private to authenticated;

-- Is the person logged in an active staff member?
create or replace function private.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.active
  );
$$;

-- Is the person logged in the owner?
create or replace function private.is_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.active and s.role = 'owner'
  );
$$;

-- Which household belongs to the client who is logged in (null for staff and visitors)?
create or replace function private.my_client_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select c.id from public.clients c
  where c.auth_user_id = (select auth.uid()) and c.status = 'active';
$$;

revoke all on function private.is_staff() from public;
revoke all on function private.is_owner() from public;
revoke all on function private.my_client_id() from public;
grant execute on function private.is_staff() to authenticated;
grant execute on function private.is_owner() to authenticated;
grant execute on function private.my_client_id() to authenticated;


-- ---------------------------------------------------------------------
-- Turn on row-level security everywhere, and shut out visitors who
-- are not logged in.
-- ---------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array[
    'staff', 'clients', 'pets', 'pet_health', 'pet_care_notes', 'client_reports',
    'services', 'service_staff', 'price_rules',
    'appointments', 'appointment_items', 'appointment_staff', 'staff_hours', 'time_off',
    'payments', 'balances', 'goodwill',
    'agreements', 'requests', 'messages',
    'tasks', 'staff_notes'
  ]
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from anon', t);
  end loop;
end;
$$;


-- ---------------------------------------------------------------------
-- STAFF: full access to everything (except managing staff accounts)
-- ---------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array[
    'clients', 'pets', 'pet_health', 'pet_care_notes', 'client_reports',
    'services', 'service_staff', 'price_rules',
    'appointments', 'appointment_items', 'appointment_staff', 'staff_hours', 'time_off',
    'payments', 'balances', 'goodwill',
    'agreements', 'requests', 'messages',
    'tasks', 'staff_notes'
  ]
  loop
    execute format(
      'create policy "staff: full access" on public.%I for all to authenticated '
      'using ((select private.is_staff())) with check ((select private.is_staff()))', t);
  end loop;
end;
$$;

-- Staff accounts: every staff member can see the team; only the owner can change it.
create policy "staff: see the team" on public.staff
  for select to authenticated
  using ((select private.is_staff()));

create policy "owner: manage staff" on public.staff
  for all to authenticated
  using ((select private.is_owner()))
  with check ((select private.is_owner()));


-- ---------------------------------------------------------------------
-- CLIENTS: read their own household only
-- ---------------------------------------------------------------------
create policy "client: own details" on public.clients
  for select to authenticated
  using (id = (select private.my_client_id()));

create policy "client: own pets" on public.pets
  for select to authenticated
  using (client_id = (select private.my_client_id()));

create policy "client: own pets' health" on public.pet_health
  for select to authenticated
  using (pet_id in (select p.id from public.pets p where p.client_id = (select private.my_client_id())));

create policy "client: sent reports on own pets" on public.client_reports
  for select to authenticated
  using (
    status = 'sent'
    and pet_id in (select p.id from public.pets p where p.client_id = (select private.my_client_id()))
  );

create policy "client: own appointments" on public.appointments
  for select to authenticated
  using (client_id = (select private.my_client_id()));

create policy "client: lines on own appointments" on public.appointment_items
  for select to authenticated
  using (appointment_id in (
    select a.id from public.appointments a where a.client_id = (select private.my_client_id())));

create policy "client: own payments" on public.payments
  for select to authenticated
  using (client_id = (select private.my_client_id()));

create policy "client: own balance" on public.balances
  for select to authenticated
  using (client_id = (select private.my_client_id()));

create policy "client: own signed policies" on public.agreements
  for select to authenticated
  using (client_id = (select private.my_client_id()));

create policy "client: own requests" on public.requests
  for select to authenticated
  using (client_id = (select private.my_client_id()));

-- Clients can send appointment and cancel requests for themselves only, always as "pending".
create policy "client: send a request" on public.requests
  for insert to authenticated
  with check (
    client_id = (select private.my_client_id())
    and kind in ('appointment', 'cancel')
    and status = 'pending'
    and handled_at is null
    and handled_by is null
    and message_to_client is null
  );

-- The service menu (active services only).
create policy "client: see the service menu" on public.services
  for select to authenticated
  using (active and (select private.my_client_id()) is not null);
