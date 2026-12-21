-- =====================================================================
-- Lesson interest from Skin and Coat School posts (Ellice, Dec 21: option A, "list in the staff screens").
--
-- Plain English:
-- * Some posts end with "Want us to show you how?". Readers tell us which kind of
--   lesson would suit them (virtual, in person, videos or guides). Nothing is sold
--   or booked; this only counts interest.
-- * Signed-in clients: one tap. It is saved on their account, staff see
--   "Interested in lessons" on their page, and staff get a quiet note.
-- * Visitors (not signed in): first name, email or mobile, and a consent tick that
--   is never pre-ticked. Without the tick we keep only the vote, no contact details.
-- * Staff see everything under MORE > Lesson interest, counted by topic.
-- * Nobody else can read the list (the client site can only add to it).
-- Nothing changes for any visit, price, fee, booking or text. Safe to run twice.
-- =====================================================================

create table if not exists public.lesson_interest (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  topic text not null,
  formats text[] not null default '{}',
  species text[] not null default '{}',
  client_id uuid references public.clients(id) on delete set null,
  first_name text,
  contact text,
  consent boolean not null default false,
  consent_text text
);
alter table public.lesson_interest drop constraint if exists lesson_interest_sizes;
alter table public.lesson_interest add constraint lesson_interest_sizes check (
  char_length(topic) between 1 and 80
  and coalesce(char_length(first_name), 0) <= 40
  and coalesce(char_length(contact), 0) <= 120
  and coalesce(char_length(consent_text), 0) <= 300
  and cardinality(formats) <= 3 and cardinality(species) <= 2
  and formats <@ array['virtual', 'in_person', 'guides']::text[]
  and species <@ array['dog', 'cat']::text[]);
-- Contact details are only ever kept with consent.
alter table public.lesson_interest drop constraint if exists lesson_interest_contact_needs_consent;
alter table public.lesson_interest add constraint lesson_interest_contact_needs_consent check (contact is null or consent or client_id is not null);
create index if not exists lesson_interest_client on public.lesson_interest (client_id) where client_id is not null;

alter table public.lesson_interest enable row level security;
drop policy if exists lesson_interest_staff_read on public.lesson_interest;
create policy lesson_interest_staff_read on public.lesson_interest for select to authenticated using (private.is_staff());
revoke all on public.lesson_interest from anon;
grant select on public.lesson_interest to authenticated;

-- Save one "count me in". p: { code?, topic, formats[], species[], firstName?, contact?, consent? }
create or replace function public.site_lesson_interest(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  t text := left(btrim(coalesce(p ->> 'topic', '')), 80);
  f text[] := coalesce((select array_agg(distinct x) from jsonb_array_elements_text(coalesce(p -> 'formats', '[]'::jsonb)) x
                        where x in ('virtual', 'in_person', 'guides')), '{}');
  s text[] := coalesce((select array_agg(distinct x) from jsonb_array_elements_text(coalesce(p -> 'species', '[]'::jsonb)) x
                        where x in ('dog', 'cat')), '{}');
  ok_consent boolean := coalesce((p ->> 'consent')::boolean, false);
  nm text := nullif(left(btrim(coalesce(p ->> 'firstName', '')), 40), '');
  ct text := nullif(left(btrim(coalesce(p ->> 'contact', '')), 120), '');
  existing uuid;
begin
  if t = '' then return jsonb_build_object('ok', false, 'error', 'topic'); end if;
  if c.id is not null then
    -- A client: one row per topic, updated if they tap again.
    select id into existing from public.lesson_interest where client_id = c.id and topic = t limit 1;
    if existing is not null then
      update public.lesson_interest set formats = f, species = s, updated_at = now() where id = existing;
    else
      insert into public.lesson_interest (topic, formats, species, client_id)
      values (t, f, s, c.id);
      insert into public.staff_notes (author_id, to_id, body)
      values (null, null, left('Interested in lessons: ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' (' || t || ')', 500));
    end if;
    return jsonb_build_object('ok', true, 'client', true);
  end if;
  -- A visitor. A simple brake against junk: at most 30 visitor answers in any 10 minutes.
  if (select count(*) from public.lesson_interest where client_id is null and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', false, 'error', 'busy');
  end if;
  -- Contact details only with the consent tick.
  if not ok_consent then nm := null; ct := null; end if;
  insert into public.lesson_interest (topic, formats, species, first_name, contact, consent, consent_text)
  values (t, f, s, nm, ct, ok_consent and ct is not null,
          case when ok_consent and ct is not null then left(coalesce(p ->> 'consentText', ''), 300) end);
  return jsonb_build_object('ok', true, 'client', false);
end;
$$;
revoke all on function public.site_lesson_interest(jsonb) from public;
grant execute on function public.site_lesson_interest(jsonb) to anon, authenticated;
