-- =====================================================================
-- Accounting icon for an accountant with two emails (SH-30 follow-up, Ellice, Jan 1, 2027)
--
-- Plain English:
-- * The accountant is a client too, but uses one email for her pets and another for accounting. Staff can now say
--   which client she is (Settings > Accountant login), so her own client Home shows the Accounting icon.
-- * The icon is only a signpost: it opens the accounting page, where she signs in with her accounting email.
--   Her pets' sign-in still can't open Reports. No other client ever sees the icon.
-- * No visit, price, fee, text or client record changes. Safe to run twice.
--
-- Undo (by hand, only if needed): re-run accountant_home() from 20270102100000_accounting_mode.sql and
-- staff_accountant() from 20261219000100_accountant_names_and_codes.sql, drop staff_set_accountant_client(text),
-- delete app_settings 'accountant_client'.
-- =====================================================================

create or replace function public.accountant_home()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_accountant() then
    -- Her pets' sign-in: show the signpost, nothing else. Only while an accountant is set up.
    if exists (select 1 from public.clients c join public.app_settings s on s.key = 'accountant_client'
                where c.auth_user_id = (select auth.uid()) and c.merged_into is null
                  and (c.id::text = s.value #>> '{}' or exists (select 1 from public.clients o where o.id::text = s.value #>> '{}' and o.merged_into = c.id)))
       and (exists (select 1 from public.app_settings where key = 'accountant_email') or exists (select 1 from public.staff where role = 'accountant')) then
      return jsonb_build_object('accountant', false, 'door', true);
    end if;
    return jsonb_build_object('accountant', false);
  end if;
  return jsonb_build_object('accountant', true,
    'name', (select nullif(btrim(c.first_name), '') from public.clients c
              where c.merged_into is null and (c.auth_user_id = (select auth.uid())
                 or c.id::text = (select s.value #>> '{}' from public.app_settings s where s.key = 'accountant_client'))
              order by (c.auth_user_id = (select auth.uid())) desc nulls last, (c.status = 'active') desc limit 1),
    'answers', (select count(*) from public.accountant_notes n where n.reply is not null and n.reply_seen_at is null),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'body', x.body, 'at', x.created_at,
                       'reply', x.reply, 'reply_by', x.reply_by, 'done', x.done_at is not null) order by x.created_at desc), '[]'::jsonb)
                from (select * from public.accountant_notes order by created_at desc limit 50) x));
end $$;

create or replace function public.staff_accountant()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'email', (select u.email from public.staff s join auth.users u on u.id = s.id where s.role = 'accountant' limit 1),
    'waiting', (select s.value #>> '{}' from public.app_settings s where s.key = 'accountant_email'
                 and not exists (select 1 from public.staff st where st.role = 'accountant')),
    'names', private.accountant_sees_names(),
    'client', (select btrim(c.first_name || ' ' || coalesce(c.last_name, '')) from public.clients c
                join public.app_settings s on s.key = 'accountant_client' and c.id::text = s.value #>> '{}'));
end $$;

-- Staff pick her client file by its email. Empty takes the icon away again.
create or replace function public.staff_set_accountant_client(p_email text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare e text := lower(btrim(coalesce(p_email, ''))); ids uuid[];
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if e = '' then delete from public.app_settings where key = 'accountant_client'; return public.staff_accountant(); end if;
  select coalesce(array_agg(c.id), '{}') into ids from public.clients c where lower(btrim(c.email)) = e and c.status = 'active' and c.merged_into is null;
  if cardinality(ids) = 0 then raise exception 'not_found' using hint = 'No active client has that email. Use the one on her client file.'; end if;
  if cardinality(ids) > 1 then raise exception 'more_than_one' using hint = 'More than one client has that email. Fix that first, then try again.'; end if;
  insert into public.app_settings (key, value) values ('accountant_client', to_jsonb(ids[1]::text))
  on conflict (key) do update set value = excluded.value;
  return public.staff_accountant();
end $$;

revoke all on function public.accountant_home(), public.staff_accountant(), public.staff_set_accountant_client(text) from public, anon;
grant execute on function public.accountant_home(), public.staff_accountant(), public.staff_set_accountant_client(text) to authenticated;
