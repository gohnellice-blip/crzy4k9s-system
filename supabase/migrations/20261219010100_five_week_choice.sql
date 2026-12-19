-- Every 5 weeks as a real choice (Ellice, Dec 18: a client with two dogs finds 4 weeks too soon and 6 too long).
-- Clients can now pick every 2, 3, 4, 5 or 6 weeks in "How often?". Five weeks is still inside the
-- "6 weeks or less" full-service rule, so it is on-schedule pricing (no Catch-up). Staff could already
-- build a 5-week annual schedule; this lets the client's own preference say 5 as well.
--
-- Changes: client_preferences.how_often accepts '5'; site_onboard accepts howOften = '5'. Nothing else.
-- Safe to run twice.
-- To undo: re-run site_onboard from 20261204003500_onboarding.sql, then
--   update public.client_preferences set how_often = '4' where how_often = '5';  (only after asking Ellice)
--   and put the old check back (2, 3, 4, 6, help).

alter table public.client_preferences drop constraint if exists client_preferences_how_often_check;
alter table public.client_preferences add constraint client_preferences_how_often_check
  check (how_often in ('2', '3', '4', '5', '6', 'help'));

CREATE OR REPLACE FUNCTION public.site_onboard(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p ->> 'code'); d jsonb; days jsonb := '[]'::jsonb; alt jsonb := '[]'::jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if (p ->> 'kind') = 'welcome' then
    update public.clients set welcomed_at = coalesce(welcomed_at, now()) where id = c.id;
  elsif (p ->> 'kind') = 'prefs' then
    -- Keep only what we expect: real weekdays, real time windows, this client's own pets.
    for d in select * from jsonb_array_elements(coalesce(p -> 'days', '[]'::jsonb)) loop
      if (d ->> 'day') in ('mon', 'tue', 'wed', 'thu', 'fri', 'sat') then
        days := days || jsonb_build_array(jsonb_build_object('day', d ->> 'day',
          'when', coalesce((select jsonb_agg(w) from jsonb_array_elements_text(coalesce(d -> 'when', '[]'::jsonb)) w
                             where w in ('morning', 'midday', 'after2')), '[]'::jsonb)));
      end if;
    end loop;
    if jsonb_array_length(days) = 0 then return jsonb_build_object('ok', false, 'error', 'days'); end if;
    if coalesce(p ->> 'howOften', '') not in ('2', '3', '4', '5', '6', 'help') then return jsonb_build_object('ok', false, 'error', 'often'); end if;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into alt
      from jsonb_array_elements_text(coalesce(p -> 'alternate', '[]'::jsonb)) x
     where exists (select 1 from public.pets pt where pt.id::text = x and pt.client_id = c.id);
    insert into public.client_preferences (client_id, days, how_often, same_groomer, earlier_ok, alternate, notes, updated_at)
    values (c.id, days, p ->> 'howOften', coalesce((p ->> 'sameGroomer')::boolean, true), coalesce((p ->> 'earlierOk')::boolean, false),
            alt, nullif(left(btrim(coalesce(p ->> 'notes', '')), 1000), ''), now())
    on conflict (client_id) do update set days = excluded.days, how_often = excluded.how_often, same_groomer = excluded.same_groomer,
      earlier_ok = excluded.earlier_ok, alternate = excluded.alternate, notes = excluded.notes, updated_at = now();
  else
    return jsonb_build_object('ok', false, 'error', 'kind');
  end if;
  return public.site_needs(p ->> 'code') || jsonb_build_object('saved', true);
end;
$function$
;
