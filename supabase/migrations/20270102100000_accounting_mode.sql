-- =====================================================================
-- Accounting mode (SH-30 follow-up, Ellice, Jan 1, 2027)
--
-- Plain English:
-- * The accountant is a client too. Her client Home gets a small Accounting button that opens the same
--   look-only Reports she already had. This file tells Home whether to show it (accountant_home).
-- * In accounting mode she can tell the salon what she needs or what is missing. Staff see it in
--   Notifications, can answer, and mark it done. She sees the answer the next time she opens it.
-- * She still can't see or change anything else. No texts or emails are sent. No visit, price, fee or
--   booking changes. Safe to run twice.
--
-- Undo (by hand, only if needed): drop the five functions below, then the accountant_notes table.
-- =====================================================================

create table if not exists public.accountant_notes (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('need', 'missing', 'idea')),
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  reply text check (char_length(reply) <= 2000),
  reply_by text,
  reply_at timestamptz,
  reply_seen_at timestamptz,          -- when the accountant opened the answer
  done_at timestamptz,
  done_by text
);
create index if not exists accountant_notes_open on public.accountant_notes (created_at) where done_at is null;
-- Nobody reads the table directly: only the functions below do.
alter table public.accountant_notes enable row level security;
revoke all on public.accountant_notes from public, anon, authenticated;

-- Is this login the accountant? Everyone else gets a plain "no". Also her first name and her notes.
create or replace function public.accountant_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_accountant() then return jsonb_build_object('accountant', false); end if;
  return jsonb_build_object('accountant', true,
    'name', (select nullif(btrim(c.first_name), '') from public.clients c
              where c.auth_user_id = (select auth.uid()) and c.merged_into is null order by (c.status = 'active') desc limit 1),
    'answers', (select count(*) from public.accountant_notes n where n.reply is not null and n.reply_seen_at is null),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'body', x.body, 'at', x.created_at,
                       'reply', x.reply, 'reply_by', x.reply_by, 'done', x.done_at is not null) order by x.created_at desc), '[]'::jsonb)
                from (select * from public.accountant_notes order by created_at desc limit 50) x));
end $$;

create or replace function public.accountant_ask(p_kind text, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t text := btrim(coalesce(p_body, ''));
begin
  if not private.is_accountant() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if t = '' then raise exception 'empty' using hint = 'Type what you need first.'; end if;
  if char_length(t) > 2000 then raise exception 'too_long' using hint = 'That is a little too long. Please send it in two parts.'; end if;
  if p_kind is null or p_kind not in ('need', 'missing', 'idea') then raise exception 'bad_kind'; end if;
  -- A double tap sends it once.
  if not exists (select 1 from public.accountant_notes n where n.body = t and n.kind = p_kind and n.created_at > now() - interval '2 minutes') then
    insert into public.accountant_notes (kind, body) values (p_kind, t);
  end if;
  return public.accountant_home();
end $$;

-- She opened accounting mode, so the answers showing there have been seen.
create or replace function public.accountant_seen()
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_accountant() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.accountant_notes set reply_seen_at = now() where reply is not null and reply_seen_at is null;
end $$;

create or replace function public.staff_accountant_notes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object('open', (select count(*) from public.accountant_notes where done_at is null),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'body', n.body, 'at', n.created_at, 'reply', n.reply,
                       'reply_by', n.reply_by, 'seen', n.reply_seen_at is not null, 'done', n.done_at is not null, 'done_by', n.done_by)
                       order by (n.done_at is not null), n.created_at desc), '[]'::jsonb) from public.accountant_notes n));
end $$;

-- Staff answer (a new answer replaces the old one), and mark it done or put it back. Leave either one empty to keep it as it is.
create or replace function public.staff_answer_accountant(p_id uuid, p_reply text default null, p_done boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t text := nullif(btrim(coalesce(p_reply, '')), '');
        who text := (select s.display_name from public.staff s where s.id = (select auth.uid()));
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if char_length(t) > 2000 then raise exception 'too_long' using hint = 'That answer is too long. Please shorten it a little.'; end if;
  update public.accountant_notes n set
    reply = coalesce(t, n.reply), reply_by = case when t is null then n.reply_by else who end,
    reply_at = case when t is null then n.reply_at else now() end, reply_seen_at = case when t is null then n.reply_seen_at end,
    done_at = case when p_done is null then n.done_at when p_done then coalesce(n.done_at, now()) end,
    done_by = case when p_done is null then n.done_by when p_done then coalesce(n.done_by, who) end
   where n.id = p_id;
  if not found then raise exception 'not_found' using hint = 'That note is gone. Close this and open it again.'; end if;
  return public.staff_accountant_notes();
end $$;

revoke all on function public.accountant_home(), public.accountant_ask(text, text), public.accountant_seen(),
  public.staff_accountant_notes(), public.staff_answer_accountant(uuid, text, boolean) from public, anon;
grant execute on function public.accountant_home(), public.accountant_ask(text, text), public.accountant_seen(),
  public.staff_accountant_notes(), public.staff_answer_accountant(uuid, text, boolean) to authenticated;
