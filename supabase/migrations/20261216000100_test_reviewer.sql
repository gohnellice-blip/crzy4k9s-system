-- =====================================================================
-- TEST reviewer login: look-only, pretend (TEST) clients only
--
-- Plain English: lets Ellice give an outside reviewer (for example the
-- Fable review session) a login to the staff screens that:
--   * can only LOOK, never change anything (no booking, no edits, no fees,
--     no texts: every staff action checks private.is_staff(), which is
--     always false for a reviewer);
--   * sees only the pretend TEST households (clients.is_test = true), their
--     pets, visits, notes and money, plus the service menu, prices and
--     booking rules. Real clients, staff time off, texting phone numbers
--     and text history stay hidden;
--   * is clearly labelled "TEST Reviewer" and is never bookable
--     (active = false, no services, no hours).
--
-- How Ellice turns it on (no SQL):
--   Supabase dashboard > Authentication > Users > Add user > Create new user,
--   email  fable-test@crzy4k9s.ca, a password she chooses, tick "Auto Confirm User".
--   The login becomes a TEST reviewer automatically.
-- How she turns it off: delete that user in the same screen. Its staff row
-- goes with it (staff.id cascades from auth.users).
-- No password, key or client information is stored here.
-- =====================================================================

-- 1. A third kind of staff row.
alter table public.staff drop constraint if exists staff_role_check;
alter table public.staff add constraint staff_role_check
  check (role in ('owner', 'groomer', 'reviewer'));

-- 2. A reviewer is never staff, even if someone ticks "active" on the row by mistake.
create or replace function private.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.active and s.role <> 'reviewer'
  );
$$;

create or replace function private.is_reviewer()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.role = 'reviewer'
  );
$$;

-- Is this a pretend household? (Runs with owner rights so the check itself
-- doesn't need the reviewer to see the clients table.)
create or replace function private.is_test_client(p_client uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.clients c where c.id = p_client and c.is_test);
$$;

create or replace function private.is_test_pet(p_pet uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.pets p join public.clients c on c.id = p.client_id
                  where p.id = p_pet and c.is_test);
$$;

create or replace function private.is_test_appointment(p_appt uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.appointments a join public.clients c on c.id = a.client_id
                  where a.id = p_appt and c.is_test);
$$;

revoke all on function private.is_reviewer() from public;
revoke all on function private.is_test_client(uuid) from public;
revoke all on function private.is_test_pet(uuid) from public;
revoke all on function private.is_test_appointment(uuid) from public;
grant execute on function private.is_reviewer() to authenticated;
grant execute on function private.is_test_client(uuid) to authenticated;
grant execute on function private.is_test_pet(uuid) to authenticated;
grant execute on function private.is_test_appointment(uuid) to authenticated;

-- 3. Look-only rules (SELECT only; there are no insert/update/delete rules for reviewers).

-- Their own staff row only, so the staff screen knows who is signed in.
-- (Ellice's and Shauntra's rows hold personal link codes, so they stay hidden.)
create policy "test reviewer: own row" on public.staff
  for select to authenticated
  using ((select private.is_reviewer()) and id = (select auth.uid()));

-- Menu, prices and rules: no client information in these.
create policy "test reviewer: look" on public.services       for select to authenticated using ((select private.is_reviewer()));
create policy "test reviewer: look" on public.price_rules    for select to authenticated using ((select private.is_reviewer()));
create policy "test reviewer: look" on public.service_staff  for select to authenticated using ((select private.is_reviewer()));
create policy "test reviewer: look" on public.staff_hours    for select to authenticated using ((select private.is_reviewer()));
create policy "test reviewer: look" on public.booking_rules  for select to authenticated using ((select private.is_reviewer()));
-- Settings, except texting (it holds the test phone numbers).
create policy "test reviewer: look" on public.app_settings   for select to authenticated
  using ((select private.is_reviewer()) and key <> 'texting');

-- Pretend households only.
create policy "test reviewer: TEST clients" on public.clients for select to authenticated
  using ((select private.is_reviewer()) and is_test);
create policy "test reviewer: TEST clients" on public.pets for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_client(client_id));
create policy "test reviewer: TEST clients" on public.appointments for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_client(client_id));
create policy "test reviewer: TEST clients" on public.appointment_items for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_appointment(appointment_id));
create policy "test reviewer: TEST clients" on public.appointment_staff for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_appointment(appointment_id));
create policy "test reviewer: TEST clients" on public.balances for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_client(client_id));
create policy "test reviewer: TEST clients" on public.payments for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_client(client_id));
create policy "test reviewer: TEST clients" on public.requests for select to authenticated
  using ((select private.is_reviewer()) and client_id is not null and private.is_test_client(client_id));
create policy "test reviewer: TEST clients" on public.pet_care_notes for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_pet(pet_id));
create policy "test reviewer: TEST clients" on public.pet_health for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_pet(pet_id));
create policy "test reviewer: TEST clients" on public.client_reports for select to authenticated
  using ((select private.is_reviewer()) and private.is_test_pet(pet_id));

-- 4. Link the reviewer login automatically, by its one reserved email.
create or replace function private.link_test_reviewer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if lower(btrim(new.email)) = 'fable-test@crzy4k9s.ca' and new.email_confirmed_at is not null then
    insert into public.staff (id, display_name, role, active)
    values (new.id, 'TEST Reviewer (Fable)', 'reviewer', false)
    on conflict (id) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function private.link_test_reviewer() from public;

drop trigger if exists link_test_reviewer on auth.users;
create trigger link_test_reviewer
  after insert or update of email, email_confirmed_at on auth.users
  for each row execute function private.link_test_reviewer();

-- If Ellice already made the login before this change, link it now.
insert into public.staff (id, display_name, role, active)
select u.id, 'TEST Reviewer (Fable)', 'reviewer', false
  from auth.users u
 where lower(btrim(u.email)) = 'fable-test@crzy4k9s.ca' and u.email_confirmed_at is not null
on conflict (id) do nothing;
