-- "Ok, see you then" confirms (Ellice, Jan 1, 2027): clients often answer a reminder with "ok see you" or "thank you", not C.
--   1. After a reminder that asks for C, a plain yes, thanks or "see you then" confirms that visit, with the usual "Confirmed" text.
--      Not when it asks something, wants a change, names another day or time, or when a person has texted them since.
--   2. While Shauntra or Ellice are texting with someone, Pawdrey answers questions and requests only, not plain statements.
--   3. "See you Tuesday" when the visit is Monday: they get their visit's day and time, and it's on the staff list.
-- No new wording. No price, fee or booking rule changes. Safe to run twice.

create or replace function private.text_confirms(p_client uuid, p_starts timestamptz, p_body text)
returns boolean language plpgsql stable security definer set search_path to '' as $function$
declare t text := replace(private.text_normalize(p_body), '’', ''''); loc timestamp := p_starts at time zone 'America/Toronto';
        today date := (now() at time zone 'America/Toronto')::date; d text; m text[]; h int; sig text;
begin
  if t is null or t ~ '\?|\m(what|which|when|how|where|why|who)\M' then return false; end if;
  if t ~ '^[\s👍👌✅🏻🏼🏽🏾🏿]+$' and t ~ '[👍👌✅]' then return true; end if;
  -- Any day, date or time they name has to be this visit's.
  for d in select (regexp_matches(t, '\m(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\M', 'g'))[1] loop
    if d <> trim(to_char(loc, 'day')) then return false; end if;
  end loop;
  if t ~ '\m(today|tonight)\M' and loc::date <> today then return false; end if;
  if t ~ '\mtomorrow\M' and loc::date <> today + 1 then return false; end if;
  t := regexp_replace(t, '\m' || left(trim(to_char(loc, 'month')), 3) || '[a-z]*\.? ' || extract(day from loc)::int || '(st|nd|rd|th)?\M', ' ', 'g');
  for m in select regexp_matches(t, '\m(\d{1,2})(st|nd|rd|th)\M', 'g') loop
    if m[1]::int <> extract(day from loc)::int then return false; end if;
  end loop;
  for m in select regexp_matches(t, '(?:^|[^\d:])(\d{1,2})(?::(\d{2}))? ?(am|pm|a\.m\.|p\.m\.)?(?![\d:a-z])', 'g') loop
    h := m[1]::int;
    if h % 12 <> extract(hour from loc)::int % 12 or coalesce(m[2]::int, 0) <> extract(minute from loc)::int
       or (left(m[3], 1) is not null and left(m[3], 1) <> case when extract(hour from loc) >= 12 then 'p' else 'a' end) then return false; end if;
  end loop;
  t := regexp_replace(t, '(^|[^\d:])\d{1,2}(:\d{2})? ?(am|pm|a\.m\.|p\.m\.)?(?![\d:a-z])', '\1 ', 'g');
  t := regexp_replace(t, '\mcan''?t wait\M', ' ', 'g');
  -- Good wishes alone don't confirm.
  sig := regexp_replace(t, '\mgood (morning|afternoon|evening|night|day)\M|\mhave an? [a-z]+( [a-z]+)?|\mhappy new year\M', ' ', 'g');
  if sig !~ '\m(ok|okay|k|yes|yep|yup|yeah|sure|thanks?|thankyou|thx|ty|great|perfect|awesome|sounds good|all good|got it|see (you|ya|u)|seeing you|be there|will do|looking forward|noted|confirm(ed|ing)?|absolutely|definitely|of course|no problem|works|fine|wonderful|excellent)\M' then return false; end if;
  t := regexp_replace(t, '\m(no problem|of course|yup|yeah|sure|k|ya|u|thankyou|got|do|noted|absolutely|definitely|works|fine|cool|nice|lovely|wonderful|excellent|amazing|he''?ll|she''?ll|they''?ll|you''?ll|he|she|they|us|me|can''?t wait|really|just|from|pawdrey|guys|reminder|letting|know|in|of|time|early bird|xo+|appreciated?|bye|cheers)\M', ' ', 'g');
  return private.text_manners(p_client, t);
end;
$function$;
revoke all on function private.text_confirms(uuid, timestamptz, text) from public;

do $do$
declare d text := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure); a text; b text;
begin
  if d not like '%text_confirms%' then
    a := '  -- Next year''s visits (Dec 20';
    b := '    handled := private.text_helper(c, v_phone, p_body);';
    if position(a in d) = 0 or position(b in d) = 0 then raise exception 'texts_incoming has changed: update this migration'; end if;
    d := replace(d, a, $q$  -- "Ok, see you then" after a reminder that asked for C: the same as C, for that visit only.
  if cid is not null and not staffing then
    select ap.id into eo.appointment_id from public.appointments ap
     where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now()
       and exists (select 1 from public.messages r where r.appointment_id = ap.id and r.phone = v_phone and r.direction = 'outgoing'
                    and r.template in ('reminder_3day', 'care_confirm_nudge') and r.status in ('sending', 'sent', 'delivered') and r.created_at > now() - interval '5 days'
                    and not exists (select 1 from public.messages x where x.phone = v_phone and x.direction = 'outgoing' and x.created_at > r.created_at
                                     and x.status not in ('cancelled', 'skipped', 'draft', 'failed')
                                     and coalesce(x.template, '') not in ('reminder_3day', 'care_confirm_nudge', 'reminder_1hr', 'quo_auto')))
     order by private.text_confirms(cid, ap.starts_at, p_body) desc, ap.starts_at limit 1;
    if eo.appointment_id is not null and private.text_confirms(cid, (select starts_at from public.appointments where id = eo.appointment_id), p_body) then
      perform private.queue_reply('confirmed', cid, v_phone, eo.appointment_id, interval '1 hour');
      return new_id;
    elsif eo.appointment_id is not null and t ~ '\m(see (you|ya|u)|be there)\M' and t !~ '\?' and t ~ '\d|\m(mon|tues|wednes|thurs|fri|satur|sun)day\M|\m(today|tonight|tomorrow)\M' then
      -- "See you Tuesday" when it's Monday: say when the visit is, and put it on the staff list.
      insert into public.helper_missed (message_id) values (new_id) on conflict (message_id) do nothing;
      if private.text_helper_core(c, v_phone, 'when is my next appointment') then return new_id; end if;
    end if;
  end if;
$q$ || a);
    execute d;
  end if;

  d := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure);
  if d not like '%telling Shauntra or Ellice something%' then
    a := E'  begin\n    handled := private.text_helper(c, v_phone, p_body);';
    if position(a in d) = 0 then raise exception 'texts_incoming has changed: update this migration'; end if;
    execute replace(d, a, $q$  -- They're telling Shauntra or Ellice something, not asking Pawdrey: no automatic reply.
  if staffing and t !~ '\?' and not private.text_worry(t)
     and t !~ '\m(how|what|when|where|(can|could|may) (i|you|we)|do you|are you|is there|book|cancel|reschedule|move|price|prices|cost|hours|address|call me|human|menu|help)\M' then return new_id; end if;
$q$ || a);
  end if;
end $do$;
