-- =====================================================================
-- "Who we see" (Ellice approved the picture, Jan 1, 2027)
-- Staff's own appointments (a dentist, a vet recheck) didn't say who they were with or what for.
--  * providers: the people and places staff go to, kept like a pet list. Staff only. Starts EMPTY: names are
--    private, so they are typed in on the staff screen and never written in this public repository.
--  * personal_details: for one of staff's own appointments, who it is with, who it is for and why.
--    Kept in its own staff-only table, so nothing is added to what clients can read on a visit.
-- No visit, time, price or text changes. Safe to run twice.
-- Undo: drop table public.personal_details; drop table public.providers;
-- =====================================================================

create table if not exists public.providers (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (length(btrim(name)) between 1 and 80),
  kind        text check (length(kind) <= 80),
  sees        text[] not null default '{}',
  contact     text check (length(contact) <= 300),
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);
comment on table public.providers is 'Staff only: people and places staff go to ("Who we see"). kind = what they are; sees = who else they see, such as a pet; contact = address or phone.';
create unique index if not exists providers_name_idx on public.providers (lower(btrim(name))) where active;

create table if not exists public.personal_details (
  appointment_id  uuid primary key references public.appointments (id) on delete cascade,
  provider_id     uuid references public.providers (id) on delete set null,
  for_who         text[] not null default '{}',
  what            text check (length(what) <= 200),
  updated_at      timestamptz not null default now()
);
comment on table public.personal_details is 'Staff only: who one of staff''s own appointments is with, who it is for, and why.';
create index if not exists personal_details_provider_idx on public.personal_details (provider_id);

alter table public.providers enable row level security;
alter table public.personal_details enable row level security;
revoke all on public.providers, public.personal_details from anon, authenticated;
grant select, insert, update, delete on public.providers, public.personal_details to authenticated;

drop policy if exists "staff: full access" on public.providers;
create policy "staff: full access" on public.providers for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
drop policy if exists "staff: full access" on public.personal_details;
create policy "staff: full access" on public.personal_details for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
