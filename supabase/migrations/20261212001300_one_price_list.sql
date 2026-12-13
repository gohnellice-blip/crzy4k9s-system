-- Paste-in 106: one price list for the whole site (Dec 12, 2026).
-- Ellice: "info should never contradict throughout the site and system; any conflicts need to be resolved."
-- The new-client questions used to show their own typed-in prices (some out of date, e.g. "up to 10 lb $99",
-- "up to 50 lb $199.99"). From now on they read the live service menu, the same list booking and staff use.
--  * public.site_price_list(): the online menu (names, coat, weight limit, price). No client data. Open to the public site.
--  * private.pet_age_months(): reads the new age buttons ("6 - 8 MONTHS" = puppy/kitten program; "9 MONTHS - 8 YEARS" = adult).

create or replace function public.site_price_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', s.name, 'category', s.category, 'species', s.species, 'coat', s.coat_type,
           'maxLbs', s.max_lbs, 'price', s.base_price) order by s.sort_order, s.name), '[]'::jsonb)
    from public.services s
   where s.active and s.online_bookable and not s.needs_consult
     and s.category in ('groom', 'bath_tidy', 'nails', 'program', 'consult', 'add_on')
$$;
revoke all on function public.site_price_list() from public;
grant execute on function public.site_price_list() to anon, authenticated;

create or replace function private.pet_age_months(p_pet uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pet public.pets; n numeric; note text;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.birth_date is not null then return round((current_date - pet.birth_date) / 30.44, 1); end if;
  note := coalesce(pet.age_note, '');
  -- The new-client form's age ranges.
  if note ~* '5 months and under' then return 5; end if;
  if note ~* '^\s*6 *- *8 months' then return 7; end if;            -- 106: puppy/kitten program age
  if note ~* '(6|9) months *- *8 y' then return 48; end if;         -- an adult, exact age unknown (106: new "9 MONTHS - 8 YEARS")
  if note ~* '(over )?8 *- *13' then return 126; end if;            -- about 10 1/2
  if note ~* 'over 13' then return 160; end if;                     -- a senior
  begin n := substring(note from '([0-9]+(?:\.[0-9]+)?)')::numeric;
  exception when others then n := null; end;
  if n is null then return null; end if;
  if note ~* 'month|mo\M' then return n; end if;
  return n * 12;
end;
$function$;
