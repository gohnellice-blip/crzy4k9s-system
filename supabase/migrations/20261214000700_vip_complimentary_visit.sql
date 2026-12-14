-- 117 (Dec 14): the VIP perk is a "complimentary" visit (Ellice: "free" sounded misleading).
-- 1) Perk text on the VIP card. 2) The label saved on a booked VIP visit (site_book), wording only.
-- 0 visits carry the old label today, so nothing already booked changes. Safe to run twice.
update public.app_settings set value = jsonb_set(value, '{perks,0}',
  to_jsonb('A complimentary nails, eyes & ears visit between grooms (book it right here)'::text))
 where key = 'rewards' and value -> 'perks' ->> 0 ilike '%nails, eyes & ears visit between grooms%';

do $do$
declare d text; n text;
begin
  d := pg_get_functiondef('public.site_book(jsonb)'::regprocedure);
  n := replace(replace(d, '⭐ VIP free visit: nails, eyes & ears', 'VIP complimentary visit: nails, eyes & ears'),
               'VIP free visit: nails, eyes & ears', 'VIP complimentary visit: nails, eyes & ears');
  if n <> d then execute n; end if;   -- only the wording inside the function changes
end
$do$;

-- Checks: perk line says "complimentary"; the booking function no longer says "free visit" (expect false).
select value -> 'perks' ->> 0 as first_perk from public.app_settings where key = 'rewards';
select prosrc ilike '%free visit%' as still_says_free from pg_proc where oid = 'public.site_book(jsonb)'::regprocedure;
