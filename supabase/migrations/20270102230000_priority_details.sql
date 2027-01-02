-- PRIORITY texts from vet clinics (20270102220000): the reply now asks for the pet's details (Ellice, Jan 1, 2027).
-- Their answer waits for a person. That already held for numbers we don't know; now also for 3 hours on a client's number
-- (clinic staff who are clients), except a C or X about their own visit, or STOP.
update public.app_settings set value = value || jsonb_build_object(
  'priority', '{hi}Thank you for reaching out. We''ve flagged this as a priority request for Shauntra and Ellice, and one of them will get back to you as soon as they can. '
    || 'To help us plan, please send anything you haven''t yet: your name and clinic, the pet''s type, age and size, their coat and skin condition, any pain or health concerns, and how soon they need care. Photos help too.')
 where key = 'helper_templates';

do $do$
declare d text; a text;
begin
  d := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure);
  if d not like '%priority_details%' then
    a := '  if cid is null and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = ''outgoing'' and m.template = ''helper_priority''';
    if position(a in d) = 0 or position('private.helper_reply(''priority'', c, v_phone)' in d) = 0 then raise exception 'texts_incoming has changed: update this migration'; end if;
    d := replace(d, 'private.helper_reply(''priority'', c, v_phone)', 'private.helper_reply(''priority'', c, v_phone, ''{}''::jsonb, false)');   -- the short sign-off
    execute replace(d, a, $q$  -- priority_details: on a client's number, for 3 hours, unless it's C or X about their own visit.
  if cid is not null and word not in ('C', 'CONFIRM', 'CONFIRMED', 'X') and not private.text_human_only(t)
     and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'outgoing' and m.template = 'helper_priority'
                   and m.status not in ('cancelled', 'skipped', 'draft', 'failed') and m.created_at > now() - interval '3 hours') then return new_id; end if;
$q$ || a);
  end if;
end $do$;
