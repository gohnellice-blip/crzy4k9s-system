-- Ellice, Dec 19 ("ok", wording thread):
-- 1. Pricing policy: Reset pricing starts about 10 weeks (71 days) after the last groom, as the live
--    price rules do (PR #240), not "four weeks" past the planned date. New wording = new policy version,
--    so clients agree again the next time they sign in. The web side (index.html + POLICY_VERSION) changes with it.
-- 2. VIP perk: the early annual schedule opens "before non-VIP clients", not "before everyone else".
--    Only that one line changes, and only if it still says "before everyone else" (Settings edits are kept).
update public.app_settings set value = to_jsonb('Policies v3.7 - 2026-12-19'::text) where key = 'policy_version';

update public.app_settings
   set value = jsonb_set(value, '{perks}', (
     select jsonb_agg(case when x #>> '{}' ilike '%before everyone else%'
                           then to_jsonb(replace(x #>> '{}', 'before everyone else', 'before non-VIP clients'))
                           else x end order by n)
       from jsonb_array_elements(value -> 'perks') with ordinality as t(x, n)))
 where key = 'rewards' and value -> 'perks' @> '[]'::jsonb
   and exists (select 1 from jsonb_array_elements_text(value -> 'perks') p where p ilike '%before everyone else%');
