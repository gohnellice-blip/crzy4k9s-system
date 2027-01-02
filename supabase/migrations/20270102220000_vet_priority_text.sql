-- A vet clinic can text PRIORITY about a pet who badly needs care (Ellice, Jan 1, 2027; it's on the printed vet team sheet).
-- It becomes an urgent staff note, and they get one short reply instead of the new-client hello. Nothing is booked or promised.
-- In a conversation with Shauntra or Ellice, or with the helper off, the note is still made and no automatic reply is sent.
create or replace function private.text_priority(t text)
returns boolean language sql immutable set search_path to '' as $$
  select coalesce(t ~ '^priority\M' or t ~ '\mpriority (care )?(request|case|pet)\M', false)
$$;
revoke all on function private.text_priority(text) from public;

update public.app_settings set value = value || jsonb_build_object(
  'priority', '{hi}Thank you for reaching out. We''ve flagged this as a priority request for Shauntra and Ellice, and one of them will get back to you as soon as they can.')
 where key = 'helper_templates';

do $do$
declare d text; a text;
begin
  d := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure);
  if d not like '%text_priority%' then
    a := '  -- Shauntra or Ellice are in a conversation with them (their own text, and no quiet day since)';
    if position(a in d) = 0 then raise exception 'texts_incoming has changed: update this migration'; end if;
    execute replace(d, a, $q$  -- PRIORITY: a vet clinic asking us to help a pet soon (Ellice, Jan 1).
  if private.text_priority(t) then
    insert into public.staff_notes (author_id, to_id, body, urgent)
    values (null, null, left('🚨 Priority request from ' || coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), ''), 'someone new') || ' (' || v_phone
      || '): "' || left(p_body, 300) || '"', 500), true);
    if not private.in_talk(v_phone) then
      begin perform private.helper_reply('priority', c, v_phone); exception when others then null; end;   -- never lose a message: the note is made
    end if;
    return new_id;
  end if;
  -- What a clinic adds after that (the pet's details) waits for a person: no new-client hello.
  if cid is null and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'outgoing' and m.template = 'helper_priority'
                               and m.status not in ('cancelled', 'skipped', 'draft', 'failed') and m.created_at > now() - interval '24 hours') then return new_id; end if;
$q$ || a);
  end if;
end $do$;
