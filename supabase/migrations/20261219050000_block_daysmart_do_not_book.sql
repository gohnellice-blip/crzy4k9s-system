-- Ellice, Dec 19: block the clients whose DaySmart notes say "do not book", whether the note is old or not.
-- One client whose note is only about one dog is left out (the warning stays in staff notes), and so are
-- the "close but not do not book" notes. The list was found in the DaySmart backups (Dec 3 and Dec 18).
--
-- The repo is public, so clients are matched by their DaySmart client ID only. No names here.
-- Same mechanism as staff_block_client (paste-in 102, 20261212000900_blocked_list.sql):
--   clients.blocked_at is set, and a 'block' row goes in client_blocks with a staff-only reason.
-- What a block does: stops online and text booking only. Visits already booked stay, staff can still book,
-- no text is sent. Undo for any one client: client page > Details > Unblock.
--
-- Safe to run twice, and safe if an ID isn't in the database (it is skipped):
--   * a client already blocked is left alone (no second record);
--   * a record that was merged into another is followed to the client it was merged into.

do $$
declare
  ds_ids text[] := array[
    '2137', '2155', '2407', '2454', '2512', '2546', '2558', '2615',
    '2817', '2970', '2987', '3088', '3159', '3227', '3277', '3425',
    '3466', '3514', '3555', '3714', '3733', '3883', '3892', '3906'];
  why constant text := 'DaySmart DO NOT BOOK note (see staff notes)';
  ds text; target uuid; nxt uuid; hops int; done int := 0; skipped int := 0; missing int := 0;
begin
  foreach ds in array ds_ids loop
    select id, merged_into into target, nxt from public.clients where daysmart_client_id = ds;
    if target is null then
      missing := missing + 1;
      continue;
    end if;
    hops := 0;
    while nxt is not null and hops < 10 loop      -- follow a merge to the client that was kept
      target := nxt;
      select merged_into into nxt from public.clients where id = target;
      hops := hops + 1;
    end loop;
    if exists (select 1 from public.clients where id = target and blocked_at is not null) then
      skipped := skipped + 1;
      continue;
    end if;
    update public.clients set blocked_at = now() where id = target;
    insert into public.client_blocks (client_id, action, reason, by_staff) values (target, 'block', why, null);
    done := done + 1;
  end loop;
  raise notice 'DaySmart do-not-book: % blocked, % already blocked, % not found', done, skipped, missing;
end;
$$;
