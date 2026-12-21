-- Usual handling level on each pet (Ellice, Dec 21: "handling levels ok. anxious, yes suggest and
-- allow us to apply or decline"). Staff save a pet's usual level once; every new booking and added
-- service starts at it, and staff can still change it per visit and at checkout.
-- No prices change: the level prices stay in price_rules (needs_level $25 / $50 / $75).
-- Safe to run twice.

alter table public.pets add column if not exists usual_level smallint not null default 0;
alter table public.pets add column if not exists usual_level_note text;

do $$ begin
  alter table public.pets add constraint pets_usual_level_range check (usual_level between 0 and 3);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.pets add constraint pets_usual_level_note_len check (usual_level_note is null or char_length(usual_level_note) <= 120);
exception when duplicate_object then null; end $$;

comment on column public.pets.usual_level is
  'Handling level this pet usually needs (0 none, 1 a little more time or care, 2 hands-on support most of the visit, 3 constant support and breaks or a second person). Pre-fills bookings; staff can change it per visit.';
comment on column public.pets.usual_level_note is 'Why the pet has its usual handling level (staff only, up to 120 characters).';

-- UNDO (only if asked):
--   alter table public.pets drop column if exists usual_level_note;
--   alter table public.pets drop column if exists usual_level;
