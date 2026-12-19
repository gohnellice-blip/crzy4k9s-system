-- Care Within Reach form v4, two more lines (her approved wording, Dec 19, 5:38 pm). PR #266 merged just before
-- these were added, so they come in their own migration. Safe to run twice.

-- Her approved wording (Dec 19, 5:38 pm, "yes approved wording"):
--   * point 7 adds the late-arrival rule (more than 10 minutes late without telling us = a missed visit);
--   * the monthly section says the visits are booked ahead for the year, like regular clients.
update public.app_settings
   set value = jsonb_set(value, '{points}', (
         select jsonb_agg(case when p ->> 0 = 'Missed visits' and p ->> 1 not like '%10 minutes late%'
                               then jsonb_build_array(p ->> 0, (p ->> 1) || ' Arriving more than 10 minutes late without telling us counts as a missed visit.')
                               else p end order by o)
           from jsonb_array_elements(value -> 'points') with ordinality t(p, o)))
 where key = 'care_form';
update public.app_settings
   set value = jsonb_set(value, '{monthly,text}', to_jsonb(replace(value #>> '{monthly,text}',
         'It is not an occasional or drop-in visit:',
         'Monthly visits are booked ahead for the year, like our regular clients. It is not an occasional or drop-in visit:')))
 where key = 'care_form' and value #>> '{monthly,text}' not like '%booked ahead for the year%';
