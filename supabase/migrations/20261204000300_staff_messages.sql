-- =====================================================================
-- Messages between Ellice and Shauntra ("your cat's running late!")
--
-- Plain English: uses the existing staff notes. A message can go to one
-- person or both, can be marked urgent, and stays at the top of the
-- recipient's screen until they tap "Got it". The sender sees when it was seen.
-- =====================================================================
alter table public.staff_notes
  add column if not exists to_id   uuid references public.staff (id) on delete set null,  -- empty = both
  add column if not exists urgent  boolean not null default false,
  add column if not exists done_at timestamptz,
  add column if not exists done_by uuid references public.staff (id) on delete set null;
create index if not exists staff_notes_open_idx on public.staff_notes (done, created_at desc);

-- "Got it": only the person it was for (or either, if it was for both) clears it.
create or replace function public.ack_staff_message(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.staff_notes set done = true, done_at = now(), done_by = (select auth.uid())
   where id = p_id and not done and (to_id is null or to_id = (select auth.uid()) or author_id = (select auth.uid()));
end;
$$;
revoke all on function public.ack_staff_message(uuid) from public, anon;
grant execute on function public.ack_staff_message(uuid) to authenticated;
