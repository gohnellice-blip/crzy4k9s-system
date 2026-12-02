-- =====================================================================
-- STEP 1 · FOUNDATION · Part 1 of 2: the tables
--
-- Plain English: this creates the "filing cabinets" for the business:
-- staff, clients, pets, services and prices, appointments, money,
-- paperwork, messages and tasks. They start empty.
-- Part 2 (the next file) decides who is allowed to see what.
--
-- Times are stored with their time zone. Money is stored in dollars and
-- cents. Every table that holds DaySmart data keeps the DaySmart ID, so
-- any record can be traced back.
-- =====================================================================

-- Keeps "updated_at" current whenever a row changes.
create or replace function public.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;


-- ---------------------------------------------------------------------
-- PEOPLE AND PETS
-- ---------------------------------------------------------------------

-- Ellice and Shauntra. Each row is linked to that person's login.
create table public.staff (
  id                uuid primary key references auth.users (id) on delete cascade,
  display_name      text not null,
  role              text not null default 'groomer' check (role in ('owner', 'groomer')),
  calendar_color    text,
  -- Booking requests, client messages and alerts go only to staff with this on (Ellice).
  receives_requests boolean not null default false,
  active            boolean not null default true,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

-- One row per household.
create table public.clients (
  id                 uuid primary key default gen_random_uuid(),
  daysmart_client_id text unique,
  first_name         text not null,
  last_name          text,
  phone              text,
  email              text,
  address            text,
  alternate_contact  text,
  text_consent       boolean not null default false,
  status             text not null default 'active' check (status in ('active', 'archived')),
  staff_notes        text,
  -- Filled in once the client has a portal login.
  auth_user_id       uuid unique references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create table public.pets (
  id            uuid primary key default gen_random_uuid(),
  client_id     uuid not null references public.clients (id) on delete cascade,
  name          text not null,
  species       text not null check (species in ('dog', 'cat', 'other')),
  breed         text,
  birth_date    date,
  age_note      text,
  weight_lbs    numeric(5, 1) check (weight_lbs is null or weight_lbs > 0),
  coat_type     text,
  photo_path    text,
  status        text not null default 'active' check (status in ('active', 'archived', 'passed_away')),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index pets_client_id_idx on public.pets (client_id);

-- Vet and vaccine information: drives the rabies follow-ups.
create table public.pet_health (
  pet_id           uuid primary key references public.pets (id) on delete cascade,
  vet_clinic       text,
  rabies_status    text check (rabies_status in ('vaccinated', 'vet_note', 'not_vaccinated', 'unknown')),
  rabies_expires   date,
  vet_notes        text,
  sedation_partner text,
  updated_at       timestamptz not null default now()
);

-- STAFF-ONLY notes: coat condition, temperament, handling, what the owner
-- wants and doesn't want, and groomer notes. Clients never see these.
create table public.pet_care_notes (
  id             uuid primary key default gen_random_uuid(),
  pet_id         uuid not null references public.pets (id) on delete cascade,
  appointment_id uuid,  -- linked below, once appointments exists
  kind           text not null check (kind in (
                   'coat_condition', 'temperament', 'handling', 'owner_wants',
                   'owner_does_not_want', 'groomer_note')),
  body           text not null,
  author_id      uuid references public.staff (id) on delete set null,
  created_at     timestamptz not null default now()
);
create index pet_care_notes_pet_id_idx on public.pet_care_notes (pet_id);

-- CLIENT-FACING notes: a completely separate place for what clients read,
-- such as report cards after a groom, recommendations and photos.
-- A report starts as a draft and the client sees it once it's marked "sent",
-- so nothing half-written shows up mid-groom.
create table public.client_reports (
  id              uuid primary key default gen_random_uuid(),
  pet_id          uuid not null references public.pets (id) on delete cascade,
  appointment_id  uuid,  -- linked below, once appointments exists
  kind            text not null default 'report_card' check (kind in ('report_card', 'recommendation', 'home_care')),
  title           text,
  body            text not null,
  recommendations text,
  photo_paths     text[] not null default '{}',
  status          text not null default 'draft' check (status in ('draft', 'sent')),
  sent_at         timestamptz,
  author_id       uuid references public.staff (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index client_reports_pet_id_idx on public.client_reports (pet_id);


-- ---------------------------------------------------------------------
-- SERVICES AND PRICES
-- ---------------------------------------------------------------------

create table public.services (
  id               uuid primary key default gen_random_uuid(),
  name             text not null,
  species          text not null check (species in ('dog', 'cat', 'any')),
  size_label       text,
  base_price       numeric(8, 2) not null check (base_price >= 0),
  planned_minutes  integer not null check (planned_minutes > 0),
  groomers_needed  integer not null default 1 check (groomers_needed in (1, 2)),
  needs_consult    boolean not null default false,
  online_bookable  boolean not null default false,
  is_nail_service  boolean not null default false,
  active           boolean not null default true,
  sort_order       integer not null default 0,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- Which groomer can do which service (no rows = either groomer).
create table public.service_staff (
  service_id uuid not null references public.services (id) on delete cascade,
  staff_id   uuid not null references public.staff (id) on delete cascade,
  primary key (service_id, staff_id)
);

-- Weight bands, coat-condition and over-interval charges, dematting per 15 minutes,
-- breed adjustments. "details" holds the rule's specifics (e.g. {"max_lbs": 20}).
create table public.price_rules (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  kind        text not null check (kind in (
                'weight_band', 'coat_condition', 'over_interval',
                'dematting_per_15_min', 'breed_adjustment', 'other')),
  species     text not null default 'any' check (species in ('dog', 'cat', 'any')),
  amount      numeric(8, 2),
  details     jsonb not null default '{}'::jsonb,
  active      boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);


-- ---------------------------------------------------------------------
-- BOOKING
-- ---------------------------------------------------------------------

create table public.appointments (
  id                 uuid primary key default gen_random_uuid(),
  client_id          uuid not null references public.clients (id) on delete restrict,
  starts_at          timestamptz not null,
  ends_at            timestamptz not null,
  status             text not null default 'booked' check (status in (
                       'requested', 'booked', 'done', 'cancelled', 'no_show')),
  source             text not null default 'staff' check (source in ('staff', 'client', 'daysmart')),
  daysmart_ticket_id text,
  notes              text,
  cancelled_at       timestamptz,
  cancel_reason      text,
  created_by         uuid references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (ends_at > starts_at)
);
create index appointments_client_id_idx on public.appointments (client_id);
create index appointments_starts_at_idx on public.appointments (starts_at);
create index appointments_daysmart_ticket_idx on public.appointments (daysmart_ticket_id);

alter table public.pet_care_notes
  add constraint pet_care_notes_appointment_fk
  foreign key (appointment_id) references public.appointments (id) on delete set null;
alter table public.client_reports
  add constraint client_reports_appointment_fk
  foreign key (appointment_id) references public.appointments (id) on delete set null;

-- One line per pet and service on a visit (matches DaySmart's multi-service tickets).
create table public.appointment_items (
  id               uuid primary key default gen_random_uuid(),
  appointment_id   uuid not null references public.appointments (id) on delete cascade,
  pet_id           uuid references public.pets (id) on delete set null,
  service_id       uuid references public.services (id) on delete set null,
  description      text,  -- the service name as written at the time (kept for DaySmart history)
  quoted_price     numeric(8, 2) check (quoted_price is null or quoted_price >= 0),
  final_price      numeric(8, 2) check (final_price is null or final_price >= 0),
  planned_minutes  integer check (planned_minutes is null or planned_minutes > 0),
  notes            text,
  created_at       timestamptz not null default now()
);
create index appointment_items_appointment_id_idx on public.appointment_items (appointment_id);
create index appointment_items_pet_id_idx on public.appointment_items (pet_id);

-- Which groomer(s) worked the visit, and their actual start and finish times.
create table public.appointment_staff (
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  staff_id       uuid not null references public.staff (id) on delete restrict,
  actual_start   timestamptz,
  actual_end     timestamptz,
  primary key (appointment_id, staff_id),
  check (actual_end is null or actual_start is null or actual_end > actual_start)
);
create index appointment_staff_staff_id_idx on public.appointment_staff (staff_id);

-- Working hours, breaks and nail blocks, repeating weekly (weekday: 0 = Sunday).
create table public.staff_hours (
  id             uuid primary key default gen_random_uuid(),
  staff_id       uuid not null references public.staff (id) on delete cascade,
  weekday        integer not null check (weekday between 0 and 6),
  kind           text not null check (kind in ('work', 'break', 'nail_block')),
  start_time     time not null,
  end_time       time not null,
  effective_from date not null default current_date,
  effective_to   date,
  check (end_time > start_time),
  check (effective_to is null or effective_to >= effective_from)
);

create table public.time_off (
  id         uuid primary key default gen_random_uuid(),
  staff_id   uuid not null references public.staff (id) on delete cascade,
  starts_at  timestamptz not null,
  ends_at    timestamptz not null,
  reason     text,
  check (ends_at > starts_at)
);


-- ---------------------------------------------------------------------
-- MONEY (the TD terminal takes payments; this only records them)
-- ---------------------------------------------------------------------

create table public.payments (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid references public.appointments (id) on delete set null,
  client_id      uuid not null references public.clients (id) on delete restrict,
  amount         numeric(8, 2) not null,
  method         text not null check (method in ('cash', 'debit', 'credit', 'etransfer', 'other')),
  taken_by       uuid references public.staff (id) on delete set null,
  taken_at       timestamptz not null default now(),
  note           text
);
create index payments_client_id_idx on public.payments (client_id);
create index payments_taken_at_idx on public.payments (taken_at);

-- Cancellation, late and no-show fees, and credits. Recorded only: never charged automatically.
create table public.balances (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null references public.clients (id) on delete cascade,
  appointment_id uuid references public.appointments (id) on delete set null,
  kind           text not null check (kind in ('cancellation_fee', 'late_fee', 'no_show_fee', 'credit', 'other')),
  amount         numeric(8, 2) not null,
  status         text not null default 'open' check (status in ('open', 'applied', 'waived')),
  reason         text,
  created_by     uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  resolved_at    timestamptz
);
create index balances_client_id_idx on public.balances (client_id);

-- Goodwill grooms: booked at full value so their real cost shows in reports.
create table public.goodwill (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique references public.appointments (id) on delete cascade,
  full_value     numeric(8, 2) not null check (full_value >= 0),
  reason         text not null check (reason in ('vet_staff', 'trade', 'care_case', 'other')),
  note           text,
  created_at     timestamptz not null default now()
);


-- ---------------------------------------------------------------------
-- PAPERWORK, REQUESTS AND MESSAGES
-- ---------------------------------------------------------------------

-- Signed policies (replaces WaiverMaster).
create table public.agreements (
  id              uuid primary key default gen_random_uuid(),
  client_id       uuid not null references public.clients (id) on delete cascade,
  policy_version  text not null,
  policies        text[] not null,
  signed_as       text not null,
  privacy_consent boolean not null,
  signed_at       timestamptz not null default now()
);
create index agreements_client_id_idx on public.agreements (client_id);

-- Intakes, appointment and cancel requests, call-backs.
create table public.requests (
  id                uuid primary key default gen_random_uuid(),
  kind              text not null check (kind in ('intake', 'appointment', 'cancel', 'callback', 'lost_link', 'feedback', 'other')),
  client_id         uuid references public.clients (id) on delete set null,
  appointment_id    uuid references public.appointments (id) on delete set null,
  details           jsonb not null default '{}'::jsonb,
  status            text not null default 'pending' check (status in ('pending', 'approved', 'denied', 'done')),
  message_to_client text,
  created_at        timestamptz not null default now(),
  handled_at        timestamptz,
  handled_by        uuid references public.staff (id) on delete set null
);
create index requests_status_idx on public.requests (status);
create index requests_client_id_idx on public.requests (client_id);

-- Every text sent or received, which template it used, and who approved it.
create table public.messages (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid references public.clients (id) on delete set null,
  direction      text not null check (direction in ('incoming', 'outgoing')),
  phone          text,
  body           text not null,
  template       text,
  status         text not null default 'draft' check (status in ('draft', 'approved', 'sent', 'delivered', 'failed', 'received')),
  approved_by    uuid references public.staff (id) on delete set null,
  quo_message_id text unique,
  created_at     timestamptz not null default now()
);
create index messages_client_id_idx on public.messages (client_id);


-- ---------------------------------------------------------------------
-- TASKS AND STAFF NOTES
-- ---------------------------------------------------------------------

create table public.tasks (
  id          uuid primary key default gen_random_uuid(),
  title       text not null,
  every_days  integer check (every_days is null or every_days > 0),
  last_done   date,
  priority    text not null default 'medium' check (priority in ('high', 'medium', 'low')),
  assigned_to uuid references public.staff (id) on delete set null,
  notes       text,
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);

create table public.staff_notes (
  id         uuid primary key default gen_random_uuid(),
  author_id  uuid references public.staff (id) on delete set null,
  body       text not null,
  done       boolean not null default false,
  created_at timestamptz not null default now()
);


-- ---------------------------------------------------------------------
-- Keep updated_at current
-- ---------------------------------------------------------------------
create trigger staff_touch       before update on public.staff       for each row execute function public.touch_updated_at();
create trigger clients_touch     before update on public.clients     for each row execute function public.touch_updated_at();
create trigger pets_touch        before update on public.pets        for each row execute function public.touch_updated_at();
create trigger pet_health_touch  before update on public.pet_health  for each row execute function public.touch_updated_at();
create trigger client_reports_touch before update on public.client_reports for each row execute function public.touch_updated_at();
create trigger services_touch    before update on public.services    for each row execute function public.touch_updated_at();
create trigger price_rules_touch before update on public.price_rules for each row execute function public.touch_updated_at();
create trigger appointments_touch before update on public.appointments for each row execute function public.touch_updated_at();
