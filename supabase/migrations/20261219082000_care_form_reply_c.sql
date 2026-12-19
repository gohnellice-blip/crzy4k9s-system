-- Care Within Reach form, point 6 (Ellice, Dec 19: "yes reply c ... just make it consistent"). Every reminder text says
-- "Reply C to confirm", and a YES reply answers an offer, not a visit. The form now says the same. Form v4.
-- Only that sentence and the version change. Safe to run twice.
update public.app_settings
   set value = jsonb_set(
         jsonb_set(value, '{points}', (
           select jsonb_agg(case when p ->> 0 = 'Keeping your spot'
                                 then jsonb_build_array(p ->> 0, replace(p ->> 1, 'Please reply YES at least 48 hours before.',
                                                                         'Please reply C to confirm at least 48 hours before.'))
                                 else p end order by o)
             from jsonb_array_elements(value -> 'points') with ordinality t(p, o))),
         '{version}', to_jsonb('Care Within Reach form v4 - 2026-12-19'::text))
 where key = 'care_form' and value::text like '%Please reply YES at least 48 hours before.%';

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
