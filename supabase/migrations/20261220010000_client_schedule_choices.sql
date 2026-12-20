-- Client scheduling choices (Ellice, Dec 19: wording "ok"). Step 2 of next year's schedule.
--
-- Plain English:
--   * "When do you like to come in?" gets the same choices staff have on the scheduling profile:
--     times Morning (9-12) / Midday (12-3) / Afternoon (3-5) / Evening (5 PM or later) instead of After 2,
--     "Earliest you can arrive", "How set are these times?", "Keeping to the schedule" and
--     "If we're closed on your usual day".
--   * Saved with the rest of their answers in client_preferences (one per household), read back through
--     site_needs (unchanged: it already returns every column). Nothing reads the new answers for booking yet.
--   * Old "after2" answers become "afternoon" + "evening" (2 PM or later covered both). site_onboard still accepts
--     "after2" from an older screen. A save that leaves out a new answer keeps what was saved before.
--
-- Changes: 4 new columns on client_preferences; site_onboard (copied from 20261219010100_five_week_choice.sql).
-- Safe to run twice.
-- To undo: re-run site_onboard from 20261219010100_five_week_choice.sql; drop the 4 columns.

alter table public.client_preferences add column if not exists earliest_time time;
alter table public.client_preferences add column if not exists firm boolean;
alter table public.client_preferences add column if not exists spacing text;
alter table public.client_preferences add column if not exists holiday text;
alter table public.client_preferences drop constraint if exists client_preferences_spacing_check;
alter table public.client_preferences add constraint client_preferences_spacing_check check (spacing in ('exact', 'week_either'));
alter table public.client_preferences drop constraint if exists client_preferences_holiday_check;
alter table public.client_preferences add constraint client_preferences_holiday_check check (holiday in ('same_week', 'next_week', 'either'));
comment on column public.client_preferences.earliest_time is 'Client: earliest they can arrive. Null = not said.';
comment on column public.client_preferences.firm is 'Client: true = these are the only times that work; false = best, but flexible; null = not said.';
comment on column public.client_preferences.spacing is 'Client: exact or week_either; null = not said.';
comment on column public.client_preferences.holiday is 'Client: when we are closed on their usual day: same_week, next_week or either; null = not said.';

update public.client_preferences cp
   set days = (select coalesce(jsonb_agg(case when x.d -> 'when' ? 'after2'
                 then jsonb_set(x.d, '{when}', (select coalesce(jsonb_agg(distinct w), '[]'::jsonb) from (
                        select jsonb_array_elements_text(x.d -> 'when') w union select 'afternoon' union select 'evening') y where w <> 'after2'))
                 else x.d end order by x.o), '[]'::jsonb)
                 from jsonb_array_elements(cp.days) with ordinality x(d, o))
 where exists (select 1 from jsonb_array_elements(cp.days) e where e -> 'when' ? 'after2');

CREATE OR REPLACE FUNCTION public.site_onboard(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p ->> 'code'); d jsonb; days jsonb := '[]'::jsonb; alt jsonb := '[]'::jsonb;
  old public.client_preferences; et time; fm boolean; sp text; hd text;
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
                             where w in ('morning', 'midday', 'afternoon', 'evening', 'after2')), '[]'::jsonb)));
      end if;
    end loop;
    if jsonb_array_length(days) = 0 then return jsonb_build_object('ok', false, 'error', 'days'); end if;
    if coalesce(p ->> 'howOften', '') not in ('2', '3', '4', '5', '6', 'help') then return jsonb_build_object('ok', false, 'error', 'often'); end if;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into alt
      from jsonb_array_elements_text(coalesce(p -> 'alternate', '[]'::jsonb)) x
     where exists (select 1 from public.pets pt where pt.id::text = x and pt.client_id = c.id);
    -- Dec 20 choices: a key left out keeps what they saved before (an older screen can't wipe them).
    select * into old from public.client_preferences where client_id = c.id;
    et := old.earliest_time; fm := old.firm; sp := old.spacing; hd := old.holiday;
    if p ? 'earliestTime' then
      begin
        et := nullif(p ->> 'earliestTime', '')::time;
      exception when others then return jsonb_build_object('ok', false, 'error', 'time');
      end;
      if et is not null and (et < time '09:00' or et > time '20:00') then return jsonb_build_object('ok', false, 'error', 'time'); end if;
    end if;
    if p ? 'firm' then fm := case p ->> 'firm' when 'true' then true when 'false' then false else null end; end if;
    if p ? 'spacing' then sp := case when p ->> 'spacing' in ('exact', 'week_either') then p ->> 'spacing' end; end if;
    if p ? 'holiday' then hd := case when p ->> 'holiday' in ('same_week', 'next_week', 'either') then p ->> 'holiday' end; end if;
    insert into public.client_preferences (client_id, days, how_often, same_groomer, earlier_ok, alternate, notes,
                                           earliest_time, firm, spacing, holiday, updated_at)
    values (c.id, days, p ->> 'howOften', coalesce((p ->> 'sameGroomer')::boolean, true), coalesce((p ->> 'earlierOk')::boolean, false),
            alt, nullif(left(btrim(coalesce(p ->> 'notes', '')), 1000), ''), et, fm, sp, hd, now())
    on conflict (client_id) do update set days = excluded.days, how_often = excluded.how_often, same_groomer = excluded.same_groomer,
      earlier_ok = excluded.earlier_ok, alternate = excluded.alternate, notes = excluded.notes,
      earliest_time = excluded.earliest_time, firm = excluded.firm, spacing = excluded.spacing, holiday = excluded.holiday, updated_at = now();
  else
    return jsonb_build_object('ok', false, 'error', 'kind');
  end if;
  return public.site_needs(p ->> 'code') || jsonb_build_object('saved', true);
end;
$function$
;
