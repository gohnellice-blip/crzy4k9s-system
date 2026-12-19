-- Ellice, Dec 19 (branding plan, "yes rename"): plain names everywhere plus a short list of signature names.
-- This file renames menu items and the wording that carries those names. Nothing else changes:
-- prices, minutes, staff, booking rules, fees and every appointment stay exactly as they are.
-- Past and upcoming visits keep the name they were booked under.
-- Not renamed here on purpose: "Nail Trim, single" (clients already see it as "Nail trim"), and the cat
-- full services (visits copied from DaySmart are matched to the menu by those exact names).
-- Safe to run twice.

-- 1. Menu names
update public.services set name = replace(name, 'Full Service, ', 'Haircut Coat, ')
 where species = 'dog' and category = 'groom' and name like 'Full Service, %';
update public.services set name = 'Monthly Nail Trim Program'         where name = 'Nail Trim, 4-week plan';
update public.services set name = 'Nail Trim + (nails, eyes, ears)'   where name = 'Nail Trim and Then Some (nails, eyes, ears)';
update public.services set name = 'Meet & Greet, complimentary'       where name = 'FREE Meet & Greet';
update public.services set name = 'Skin and Coat Consultation'        where name = 'Specialist Consultation';

-- 2. Settings that carry those names or wording (only the words change; a Settings edit is kept otherwise).
update public.app_settings
   set value = replace(value::text, 'Full Service, up to 20 lb', 'Haircut Coat, up to 20 lb')::jsonb
 where key = 'easy_dog_services' and value::text like '%Full Service, up to 20 lb%';

update public.app_settings
   set value = replace(value::text, 'a FREE meet & greet', 'a complimentary meet & greet')::jsonb
 where key = 'helper_templates' and value::text like '%a FREE meet & greet%';

-- VIP perks: the complimentary visit is a Touch-Up Visit, and the pass has one name.
update public.app_settings
   set value = replace(replace(value::text,
         'A complimentary nails, eyes & ears visit between grooms',
         'A complimentary Touch-Up Visit (nails, eyes and ears) between grooms'),
         'A \"life happens\" pass once a year', 'A Life Happens Pass once a year')::jsonb
 where key = 'rewards'
   and (value::text like '%A complimentary nails, eyes & ears visit between grooms%' or value::text like '%A \\"life happens\\" pass once a year%');

-- Care Within Reach form: the every-4-weeks visits are called Monthly Care Within Reach.
update public.app_settings
   set value = replace(replace(replace(value::text,
         '"Monthly care (optional)"', '"Monthly Care Within Reach (optional)"'),
         'a place in monthly care:', 'a place in Monthly Care Within Reach:'),
         'considered for monthly care,', 'considered for Monthly Care Within Reach,')::jsonb
 where key = 'care_form' and value::text like '%onthly care%';

-- 3. Functions that find a menu item by its name, or write one of these names: teach them the new names.
--    Only the quoted names change. Nothing else in any function is touched.
do $patch$
declare
  pairs constant text[] := array[
    ['''Nail Trim and Then Some%''',  '''Nail Trim +%'''],
    ['''Nail Trim, 4-week plan''',    '''Monthly Nail Trim Program'''],
    ['''Full Service, up to 20 lb''', '''Haircut Coat, up to 20 lb'''],
    ['''VIP complimentary visit: nails, eyes & ears''', '''VIP complimentary Touch-Up Visit (nails, eyes, ears)'''],
    ['''Your VIP "life happens" pass covers the late-cancellation fee this time. ''',
     '''Your Life Happens Pass covers the late-cancellation fee this time. ''']];
  f record; def text; r text[]; hit boolean;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.prokind = 'f'
              and exists (select 1 from unnest(array['Nail Trim and Then Some%''', '''Nail Trim, 4-week plan''',
                    '''Full Service, up to 20 lb''', '''VIP complimentary visit: nails, eyes & ears''',
                    '''Your VIP "life happens" pass covers the late-cancellation fee this time. ''']) x where position(x in p.prosrc) > 0)
  loop
    def := pg_get_functiondef(f.oid); hit := false;
    foreach r slice 1 in array pairs loop
      if position(r[1] in def) > 0 then def := replace(def, r[1], r[2]); hit := true; end if;
    end loop;
    if hit then execute def; end if;
  end loop;
end
$patch$;
