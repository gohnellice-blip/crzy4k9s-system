-- Shauntra comes first: "Shauntra and Ellice", "Shauntra or Ellice" in every client text.
update public.app_settings
   set value = replace(replace(value::text, 'Ellice and Shauntra', 'Shauntra and Ellice'), 'Ellice or Shauntra', 'Shauntra or Ellice')::jsonb
 where key in ('text_templates', 'helper_templates');
