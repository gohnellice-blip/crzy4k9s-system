-- =====================================================================
-- VIP: remove the 10 and 25 visit milestone notes (Ellice, Dec 5).
-- Plain English: the perk list now says "A birthday text for each pet",
-- and staff no longer get the milestone reminder.
-- =====================================================================
update public.app_settings
   set value = jsonb_set(value, '{perks}', (
     select jsonb_agg(case when x #>> '{}' like 'A birthday text for each pet%' then to_jsonb('A birthday text for each pet'::text) else x end)
       from jsonb_array_elements(value -> 'perks') x))
 where key = 'rewards';
