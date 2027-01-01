-- Pawdrey: a past client who texts in gets their own link to come back (Ellice, Jan 1, 2027: the same onboarding for everyone).
-- Their link opens the "welcome back" steps. Blocked clients still get no link. Safe to run twice.
do $do$
declare d text; a text;
begin
  d := pg_get_functiondef('private.setup_line(public.clients, text, text)'::regprocedure);
  if position('c.status <> ''active'' or p_body' in d) > 0 then
    execute replace(d, 'c.status <> ''active'' or p_body', 'c.merged_into is not null or p_body');
  elsif position('c.merged_into is not null' in d) = 0 then raise exception 'setup_line has changed: update this migration'; end if;

  d := pg_get_functiondef('private.text_helper(public.clients, text, text)'::regprocedure);
  if d not like '%A past client who wants to come back%' then
    a := '  -- Kind words: thank them';
    if position(a in d) = 0 then raise exception 'text_helper has changed: update this migration'; end if;
    execute replace(d, a, $q$  -- A past client who wants to come back: passed on, with their own link.
  if c.status = 'archived' and c.blocked_at is null and c.merged_into is null and bad is null and s.kind is distinct from 'staff' and not private.text_worry(t)
     and t ~ '\m(book|booking|appointment|appt|openings?|available|availability|come in|bring|get (him|her|them) in|groom(ed|ing)?|nails?|bath)\M' then
    return private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', 'a visit')) is not null;
  end if;
$q$ || a);
  end if;
end $do$;
