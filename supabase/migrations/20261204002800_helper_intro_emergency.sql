-- =====================================================================
-- 1. The helper introduces itself (Ellice's wording), and when we're busy
--    or closed it says it can still help with simple questions.
-- 2. The emergency contact must have a different phone number from the client.
-- =====================================================================

update public.app_settings set value = value || jsonb_build_object(
  'busy', 'Hi, I''m an automated helper designed by Ellice. Thank you for messaging! We''re with pets right now, but I can still help with open times, your next appointment, prices, our hours and address: just ask (e.g. "Can you see my pup Tuesday?"). Anything else has been passed along to Shauntra and Ellice, who will respond at their soonest convenience. Reply HUMAN anytime to reach them. (I''m still being tested, so I may make mistakes.)',
  'after_hours', 'Hi, I''m an automated helper designed by Ellice. Thank you for messaging! We''re closed right now, but I can still help with open times, your next appointment, prices, our hours and address: just ask (e.g. "Can you see my pup Tuesday?"). Anything else has been passed along to Shauntra and Ellice, who will respond at their soonest convenience. Reply HUMAN anytime to reach them. (I''m still being tested, so I may make mistakes.)',
  'new_number', 'Hi, I''m an automated helper designed by Ellice. Thank you for reaching out to Crzy4k9s & Cats 2! New to us? Start here: {site} Or tell us what you''re looking for, and Shauntra and Ellice will respond at their soonest convenience. (I''m still being tested, so I may make mistakes.)'
) where key = 'text_templates';

update public.app_settings set value = value || jsonb_build_object(
  'footer',  ' (I''m an automated helper designed by Ellice, still being tested, so I may make mistakes. Reply HUMAN anytime to reach Shauntra and Ellice.)',
  'handoff', 'Thank you for messaging, {first}! I''ve passed your message along to Shauntra and Ellice, who will respond at their soonest convenience.',
  'human',   'No problem, {first}! I''ve let Shauntra and Ellice know, and they''ll respond at their soonest convenience. I''ll stay quiet for today.'
) where key = 'helper_templates';

-- Emergency contact: a different phone number from the client's own.
create or replace function private.check_emergency_phone() returns trigger
language plpgsql set search_path = '' as $$
declare mine text := private.phone_digits(new.phone);
        theirs text := private.phone_digits(regexp_replace(coalesce(new.alternate_contact, ''), '[^0-9]', '', 'g'));
begin
  if current_setting('app.no_texts', true) = 'on' then return new; end if;     -- DaySmart refreshes: leave as is
  if tg_op = 'UPDATE' and new.alternate_contact is not distinct from old.alternate_contact
     and new.phone is not distinct from old.phone then return new; end if;
  if length(mine) = 10 and theirs = mine then
    raise exception 'emergency_phone_same' using hint = 'The emergency contact needs a different phone number from the client''s.';
  end if;
  return new;
end;
$$;
drop trigger if exists clients_emergency_phone on public.clients;
create trigger clients_emergency_phone before insert or update on public.clients
  for each row execute function private.check_emergency_phone();
revoke all on function private.check_emergency_phone() from public;
