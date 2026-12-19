-- Break-it testing (Dec 18): "plan the year" added weeks in UTC, so a plan that starts at 11:00 AM in
-- winter put every visit between the March and November clock changes at 12:00 PM (and the reverse for a
-- plan started in summer). Now the weeks are added on the Toronto clock, so 11:00 AM stays 11:00 AM.
--
-- To undo: re-run plan_year_preview from the migration that last defined it.

CREATE OR REPLACE FUNCTION public.plan_year_preview(p_pet uuid, p_service uuid, p_staff uuid, p_first timestamp with time zone, p_weeks integer DEFAULT 6, p_count integer DEFAULT 9)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k integer; want timestamptz; got timestamptz; out jsonb := '[]'::jsonb;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform set_config('crzy.skip_rules', '', true);
  for k in 0 .. least(greatest(coalesce(p_count, 9), 1), 26) - 1 loop
    want := ((p_first at time zone 'America/Toronto') + make_interval(days => 7 * p_weeks * k)) at time zone 'America/Toronto';
    got := private.closest_slot(p_pet, p_service, p_staff, want);
    out := out || jsonb_build_object('wanted', want, 'proposed', got,
      'note', case when got is null then 'Nothing open near this date: pick one by hand'
                   when got = want then '' else 'Moved to the closest open time' end);
  end loop;
  return out;
end;
$function$

;
