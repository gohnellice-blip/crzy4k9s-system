-- =====================================================================
-- Who sent them (Ellice, Jan 1, 2027: the QR code on a vet clinic's handout should say
-- by itself which clinic a new client comes from).
--
-- Plain English:
-- * Each client can have a "sent by": a vet clinic, a friend, or how they found us. Blank for everyone today.
-- * New clients: filled in by the clinic's QR code, shown to them, and they can change or clear it.
-- * Staff can see it and change it under Edit contact.
-- * Reports count new clients by who sent them.
-- * No text, price, fee or booking rule changes.
-- Safe to run twice. Undo: see the end of this file.
-- =====================================================================

alter table public.clients add column if not exists referred_by text;
comment on column public.clients.referred_by is 'Who sent them: a vet clinic (from its QR code), a friend, or how they found us. Optional.';

-- New client form and call-back form: keep who sent them.
do $do$
declare d text := pg_get_functiondef('public.site_post(jsonb)'::regprocedure); a text; b text; r text[];
begin
  if d like '%referredBy%' then return; end if;
  foreach r slice 1 in array array[
    array['address, alternate_contact, is_test)', 'address, alternate_contact, is_test, referred_by)'],
    array['private.site_clean(p ->> ''altContact''), private.test_mode())', 'private.site_clean(p ->> ''altContact''), private.test_mode(), left(private.site_clean(p ->> ''referredBy''), 120))'],
    array['''emergencyNotes'', private.site_clean(p ->> ''emergencyNotes''),', '''emergencyNotes'', private.site_clean(p ->> ''emergencyNotes''), ''referredBy'', left(private.site_clean(p ->> ''referredBy''), 120),'],
    array['''match'', summary));', '''match'', summary) || case when private.site_clean(p ->> ''referredBy'') is null then ''{}''::jsonb else jsonb_build_object(''referredBy'', left(private.site_clean(p ->> ''referredBy''), 120)) end);']
  ] loop
    a := r[1]; b := r[2];
    if position(a in d) = 0 then raise exception 'site_post has changed: update this migration (%)', a; end if;
    d := replace(d, a, b);
  end loop;
  execute d;
end;
$do$;

-- Staff can set or clear it with the other contact details.
do $do$
declare d text := pg_get_functiondef('public.staff_update_client(uuid, jsonb)'::regprocedure);
  a text := 'prefers_call = v_call'; l text := '+ private.log_detail(c.id, null, ''Prefers a phone call''';
begin
  if d like '%referred_by%' then return; end if;
  if position(a in d) = 0 or position(l in d) = 0 then raise exception 'staff_update_client has changed: update this migration'; end if;
  d := replace(d, a, a || ', referred_by = case when p ? ''referred_by'' then left(private.site_clean(p ->> ''referred_by''), 120) else c.referred_by end');
  execute replace(d, l, '+ private.log_detail(c.id, null, ''Sent by'', c.referred_by, case when p ? ''referred_by'' then left(private.site_clean(p ->> ''referred_by''), 120) else c.referred_by end)
         ' || l);
end;
$do$;

-- Combining two copies of a client: keep whichever one says.
do $do$
declare d text := pg_get_functiondef('private.merge_clients(uuid, uuid)'::regprocedure); a text := 'k.text_consent or d.text_consent,';
begin
  if d like '%referred_by%' then return; end if;
  if position(a in d) = 0 then raise exception 'merge_clients: the line to add to was not found'; end if;
  execute replace(d, a, a || E'\n    referred_by       = coalesce(k.referred_by, d.referred_by),');
end;
$do$;

-- Reports: new clients who signed up in these dates, by who sent them. Counts only, no names.
create or replace function public.staff_sent_by_summary(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.is_staff() or private.is_accountant()) then raise exception 'not_allowed' using errcode = '42501'; end if;
  return (with n as (
      select nullif(btrim(c.referred_by), '') as who from public.clients c
       where not coalesce(c.is_test, false) and c.daysmart_client_id is null and c.merged_into is null
         and (c.created_at at time zone 'America/Toronto')::date between p_from and p_to)
    select jsonb_build_object('new_clients', (select count(*) from n), 'not_said', (select count(*) from n where who is null),
      'list', coalesce((select jsonb_agg(jsonb_build_object('who', x.who, 'count', x.k) order by x.k desc, x.who)
                          from (select min(who) as who, count(*) as k from n where who is not null group by lower(who)) x), '[]'::jsonb)));
end;
$$;
revoke all on function public.staff_sent_by_summary(date, date) from public, anon;
grant execute on function public.staff_sent_by_summary(date, date) to authenticated;

-- Undo (only if asked): drop function public.staff_sent_by_summary(date, date); take the referred_by / referredBy parts
--   back out of site_post, staff_update_client and merge_clients; then  alter table public.clients drop column referred_by;
