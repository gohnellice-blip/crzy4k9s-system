-- =====================================================================
-- E-Transfers waiting to be checked get another try (Ellice, Dec 4)
--
-- Plain English: an e-Transfer that arrived before its visit was in the
-- system (e.g. the DaySmart backlog loaded later) is tried again every run,
-- for 60 days. One that Shauntra or Ellice undid is never guessed again.
-- Staff can also press "Try matching again" on the To close list.
-- =====================================================================

create or replace function public.etransfers_incoming(p_secret text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare it jsonb; added int := 0; matched int := 0; ok boolean; r record;
begin
  if p_secret is null or p_secret is distinct from (select value from private.settings where key = 'etransfer_secret') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 500 then raise exception 'bad_items'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    ok := false;
    begin
      insert into public.etransfers (id, received_at, amount, sender)
      values (left(it ->> 'id', 80), (it ->> 'at')::timestamptz, (it ->> 'amount')::numeric, left(btrim(it ->> 'sender'), 120))
      on conflict (id) do nothing;
      ok := found;
    exception when others then ok := false;   -- one odd email never stops the rest
    end;
    if ok then
      added := added + 1;
      begin
        if private.etransfer_match(left(it ->> 'id', 80)) then matched := matched + 1; end if;
      exception when others then
        update public.etransfers set note = 'Could not match automatically: ' || left(sqlerrm, 100) where id = left(it ->> 'id', 80);
      end;
    end if;
  end loop;
  -- Try again on ones still waiting (e.g. the visit wasn't in the system yet). Never re-guesses one staff undid.
  for r in select id from public.etransfers
            where status = 'check' and received_at > now() - interval '60 days' and coalesce(note, '') not like 'Undone%' loop
    begin
      if private.etransfer_match(r.id) then matched := matched + 1; end if;
    exception when others then null;
    end;
  end loop;
  return jsonb_build_object('received', jsonb_array_length(p_items), 'new', added, 'matched', matched);
end;
$$;

-- Staff: try every waiting e-Transfer again now (any age, except ones staff undid).
create or replace function public.staff_etransfer_retry()
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  for r in select id from public.etransfers where status = 'check' and coalesce(note, '') not like 'Undone%' order by received_at loop
    begin
      if private.etransfer_match(r.id) then n := n + 1; end if;
    exception when others then null;
    end;
  end loop;
  return n;
end;
$$;
revoke all on function public.staff_etransfer_retry() from public, anon;
grant execute on function public.staff_etransfer_retry() to authenticated;
