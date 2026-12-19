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
