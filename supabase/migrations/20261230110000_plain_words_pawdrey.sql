-- Pawdrey in plain words (Ellice, Dec 30: the numbers are "unnecessary confusion"; "essential info only.. dont repeat").
-- Fixed wording and rules only: no AI, no new subscription. Every price, time and fee still comes from the website's functions.
--   1. No more "Reply 1, 2 or 3": pets, visits and times are said and answered in words. "1" now means 1 o'clock.
--   2. The client's name, the full introduction and "still learning" are said once per conversation; after that it signs "- Pawdrey".
--   3. An estimate is given only when it's new to them, different from last time, or they ask.
--   4. C and X the way clients already send them ("C thank you", "X sorry, something came up"), and a pet who has died.
-- Safe to run twice. To undo: run the same functions and wording again from 20261230080000 and earlier.

-- 1. Small helpers ------------------------------------------------------------------------------------------------------

-- "a", "a or b", "a, b or c"
create or replace function private.or_list(p text[])
returns text language sql immutable set search_path to '' as $function$
  select case when coalesce(cardinality(p), 0) < 2 then p[1]
              else array_to_string(p[1:cardinality(p) - 1], ', ') || ' or ' || p[cardinality(p)] end
$function$;

-- The client's pets in the order they are listed in a text.
create or replace function private.pet_list(p_client uuid)
returns uuid[] language sql stable security definer set search_path to '' as $function$
  select coalesce(array_agg(p.id order by p.name, p.id), '{}') from public.pets p
   where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
$function$;

-- Health or behaviour worries: a person answers.
create or replace function private.text_worry(t text)
returns boolean language sql immutable set search_path to '' as $function$
  select t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|cut (him|her|them|it|his|her|their|my)self|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|bit (him|her|me|someone|my|a)|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)'
$function$;

-- Someone has died (never a phone or a car).
create or replace function private.text_loss(t text)
returns boolean language sql immutable set search_path to '' as $function$
  select t ~ '\m(passed away|passed over|rainbow bridge|euthani[sz]ed|(put|putting) .{1,20} (down|to sleep)|(is|are) no longer with us|(has|have|had|just) died|died (today|yesterday|last|this|on|in|suddenly|peacefully)|(he|she|they|dog|cat) died|had to say goodbye)\M|\mdied[.! ]*$'
     and t !~ '\m(phone|cell|car|battery|laptop|computer|van|truck|put (it|that|this|me|us) down)\M'
$function$;

-- What's left after a C or X is only good manners ("thank you, see you Tuesday!"), nothing to answer.
create or replace function private.text_manners(p_client uuid, p text)
returns boolean language plpgsql stable security definer set search_path to '' as $function$
declare t text := regexp_replace(p, '\(sent with [^)]*\)', ' ', 'g'); r record;
begin
  if t ~ '^\W*(at )?(what|which) (time|day)\W*$' then return true; end if;   -- the confirmation says the day and time
  if t ~ '\?' then return false; end if;
  for r in select regexp_replace(lower(name), '([^a-z0-9 ])', '\\\1', 'g') w from public.pets where client_id = p_client loop
    t := regexp_replace(t, '\m' || r.w || '(''?s)?\M', ' ', 'g');
  end loop;
  t := regexp_replace(t, '\m(thanks|thank|thx|ty|you|so|very|much|both|again|all|ladies|girls|boys|guys|ellice|shauntra|yes|yep|ok|okay|great|perfect|good|sounds|awesome|confirm(ed|ing)?|reply|see|seeing|then|there|soon|we''?ll|i''?ll|we|i|will|be|is|are|the|for|my|our|this|that|it|her|him|his|to|and|at|on|appointments?|appts?|visits?|notification|looking|forward|have|a|day|night|week|weekend|happy|merry|holidays?|christmas|thanksgiving|easter|new|year|tomorrow|today|tonight|next|stay|safe|well|please|hi|hello|hey|with|sent|(mon|tues|wednes|thurs|fri|satur|sun)day|\d{1,2}(st|nd|rd|th))\M', ' ', 'g');
  return t !~ '[a-z0-9]';
end;
$function$;

-- What they paid (or were told) last time for this same service: what they expect to pay again.
create or replace function private.expected_price(p_pet uuid, p_service uuid)
returns numeric language sql stable security definer set search_path to '' as $function$
  select coalesce(i.final_price, i.quoted_price) from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description)) = p_service
     and coalesce(i.final_price, i.quoted_price) > 0
     and (a.status = 'done' or (a.status = 'booked' and a.starts_at > now()))
   order by a.starts_at desc limit 1
$function$;

-- The estimate for a day, only when it's certain, and only when they need it (Ellice, Dec 30): the service is new to the pet,
-- or the price isn't what they paid last time. p_said = an estimate we already gave them in this conversation.
create or replace function private.est_line(p_pets uuid[], p_svcs uuid[], p_day date, p_said numeric)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare i int; total numeric := 0; was numeric := 0; late int; cat text; pr numeric; isnew boolean := false; many text := case when cardinality(p_pets) > 1 then ' in total' else '' end;
begin
  for i in 1 .. cardinality(p_pets) loop
    select category into cat from public.services where id = p_svcs[i];
    late := private.days_late_for(p_pets[i], p_day);
    pr := private.service_price(p_pets[i], p_svcs[i], p_day, late);
    if pr is null or private.estimate_held(p_pets[i]) or (cat in ('groom', 'bath_tidy') and late >= 8 and private.program_pick(p_pets[i], p_svcs[i], p_day) is null) then
      return '{"line": ""}';
    end if;
    total := total + pr;
    pr := private.expected_price(p_pets[i], p_svcs[i]);
    if pr is null then isnew := true; end if;
    was := was + coalesce(pr, 0);
  end loop;
  return jsonb_build_object('total', total, 'line', case when total <= 0 or total = p_said or (not isnew and total = was) then ''
    when isnew and p_said is null then ' The estimate is ' || private.money_text(total) || ' + HST' || many || '.'
    else ' The estimate is now ' || private.money_text(total) || ' + HST' || many || '.' end);
end;
$function$;

-- "I'm not sure which visit": the one they mean, by pet, day, or "the first one". Null when it could be more than one.
create or replace function private.pick_visit(c public.clients, t text, p_appts jsonb)
returns uuid language plpgsql stable security definer set search_path to '' as $function$
declare ids uuid[]; hit uuid[]; pets uuid[] := private.text_pets(c.id, t); day date := private.parse_day(t); dow text := substring(t from '\m(sun|mon|tue|wed|thu|fri|sat)');
begin
  select array_agg(v::uuid order by n) into ids from jsonb_array_elements_text(p_appts) with ordinality x(v, n);
  if t ~ '\m(first|1st|next|sooner|earlier|earliest)\M' and t !~ '\mnext (week|month|\w+day)\M' then return ids[1]; end if;
  if t ~ '\m(second|2nd)\M' then return ids[2]; end if;
  if t ~ '\m(third|3rd)\M' then return ids[3]; end if;
  if t ~ '\m(last|later|latest)\M' then return ids[cardinality(ids)]; end if;
  select array_agg(a.id) into hit from public.appointments a
   where a.id = any (ids) and (cardinality(pets) > 0 or day is not null)
     and (cardinality(pets) = 0 or exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = any (pets)))
     and (day is null or private.local_date(a.starts_at) = day or (dow is not null and lower(to_char(a.starts_at at time zone 'America/Toronto', 'Dy')) = dow and t !~ '\d'));
  -- "Mochi to Friday": Friday is where it's going, so the pet alone says which one.
  if hit is null and cardinality(pets) > 0 then
    select array_agg(a.id) into hit from public.appointments a
     where a.id = any (ids) and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = any (pets));
  end if;
  return case when cardinality(hit) = 1 then hit[1] end;
end;
$function$;

create or replace function private.text_ask(p_phone text, p_client uuid, p_kind text, p_data jsonb)
returns void language sql security definer set search_path to '' as $function$
  insert into public.text_sessions (phone, client_id, kind, data, updated_at) values (p_phone, p_client, p_kind, jsonb_strip_nulls(p_data), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = excluded.kind, data = excluded.data, updated_at = now()
$function$;

-- Something we told them in the last few hours, so it isn't said again.
create or replace function private.just_said(p_phone text, p_words text, p_window interval default interval '3 hours')
returns boolean language sql stable security definer set search_path to '' as $function$
  select exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed')
    and m.created_at > now() - p_window and (m.template like 'helper\_%' or m.template in ('busy', 'after_hours', 'new_number')) and position(p_words in m.body) > 0)
$function$;

-- 2. Every Pawdrey reply goes through here ------------------------------------------------------------------------------
-- {hi} = "Hi Hana! " the first time, then nothing. {sure} = the same the first time, then "Sure! " once. {cf} = ", Hana" the first time.

create or replace function private.helper_reply(p_key text, c clients, p_phone text, p_vars jsonb DEFAULT '{}'::jsonb, p_footer boolean DEFAULT true)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare body text; k text; s jsonb := private.texting(); new_id uuid; cv uuid; known boolean; nm text; who text;
begin
  if p_key = 'late' and c.id is not null then
    select v.appointment_id into cv from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where a.client_id = c.id and a.status = 'booked' and a.starts_at between now() - interval '2 hours' and now() + interval '3 hours'
     order by abs(extract(epoch from a.starts_at - now())) limit 1;
    if cv is not null then
      update public.care_visits v set late_told_at = coalesce(v.late_told_at, now())
        from public.appointments a where a.id = v.appointment_id and v.appointment_id = cv and a.starts_at > now();
      if private.helper_text('late_care') is not null then p_key := 'late_care'; end if;
    end if;
  end if;
  if p_key = 'which_pet' and c.id is not null then
    p_vars := p_vars || jsonb_build_object('petlist', (select private.or_list(array_agg(p.name order by x.n) || case when count(*) = 2 then 'both' else 'all of them' end)
                from unnest(private.pet_list(c.id)) with ordinality x(id, n) join public.pets p on p.id = x.id));
  end if;
  body := private.helper_text(p_key);
  if body is null then return null; end if;
  if not coalesce((s ->> 'enabled')::boolean, false) or p_phone is null or not private.text_allowed(p_phone) then return null; end if;
  -- Have we introduced ourselves in this conversation?
  known := exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed')
                     and m.created_at > now() - interval '24 hours' and (m.template like 'helper\_%' or m.template in ('busy', 'after_hours', 'new_number')));
  nm := nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), '');
  body := replace(body, '{hi}', case when known then '' else 'Hi' || coalesce(' ' || nm, '') || '! ' end);
  body := replace(body, '{sure}', case when not known then 'Hi' || coalesce(' ' || nm, '') || '! ' when private.just_said(p_phone, 'Sure! ') then '' else 'Sure! ' end);
  body := replace(body, '{cf}', case when known or nm is null then '' else ', ' || nm end);
  for k in select jsonb_object_keys(p_vars) loop
    body := replace(body, '{' || k || '}', coalesce(p_vars ->> k, ''));
  end loop;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{booklink}', case when c.id is not null then 'Book anytime: ' || coalesce(s ->> 'site', '') || '?c=' || coalesce(c.link_code, '')
                                           else 'To get started: ' || coalesce(s ->> 'site', '') end);
  body := replace(body, '{when}', case when private.is_open_at(now()) then '' else ', ' || private.next_open_words(now()) end);
  if private.just_said(p_phone, 'Estimates are subject to change') then body := replace(body, ' Estimates are subject to change based on condition.', ''); end if;
  -- The full note once per conversation, then just the name. "Ask for Shauntra or Ellice" is left out when the text says they'll reply.
  who := coalesce(nullif((select value ->> 'name' from public.app_settings where key = 'helper_templates'), ''), 'Automated helper');
  body := body || case when known then ' - ' || who
                       when p_key = 'loss' then ' - ' || who || case when who = 'Automated helper' then '' else ', automated helper' end
                       when p_footer and body !~ 'as soon as (they|we) can' then coalesce(private.helper_text('footer'), '')
                       else coalesce(private.helper_text('footer_note'), '') end;
  insert into public.messages (client_id, direction, phone, body, template, status, send_after)
  values (c.id, 'outgoing', p_phone, body, 'helper_' || p_key, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;

create or replace function private.queue_reply(p_template text, p_client uuid, p_phone text, p_appt uuid DEFAULT NULL::uuid, p_window interval DEFAULT '03:00:00'::interval)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare body text; new_id uuid;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return null; end if;
  if p_phone is null or not private.text_allowed(p_phone) then return null; end if;
  if exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
              and m.template = p_template and m.created_at > now() - p_window) then return null; end if;
  body := private.text_fill(p_template, p_appt, p_client);
  if body is null then return null; end if;
  body := replace(body, '{pet}', coalesce((select p.name from public.pets p where p.id = (private.pet_list(p_client))[1]), 'a visit'));
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after)
  values (p_client, p_appt, 'outgoing', p_phone, body, p_template, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;

-- 3. Understanding the answers ------------------------------------------------------------------------------------------

create or replace function private.text_pick(t text, p_times jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare n int := coalesce(jsonb_array_length(p_times), 0); k int; m text[]; w jsonb; hits int[];
        yes text := '(yes|yep|yeah|yup|sure|ok|okay|please|pls|perfect|great|good|works?|book|take|i''?ll take|sounds good|do|fine|would|will|thanks|thank you)';
begin
  if n = 0 then return null; end if;
  -- A number is an hour: "1", "1 is good" = 1 o'clock (Dec 30: the times are no longer numbered).
  m := regexp_match(t, '^(?:(?:yes|ok|okay|sure|i''?ll take|let''?s do|can i (?:get|have|do|take)|book|take)[, ]*)?(?:the )?(\d{1,2})[ ,]*(?:please|pls|thanks|thank you|thx|works( for (me|us))?|is (good|great|perfect|fine)|good|great|perfect)?[ ,.!)]*(?:please|pls|thanks|thank you|thx)?[ .!)]*$');
  if m is not null then
    select array_agg(i::int) into hits from jsonb_array_elements_text(p_times) with ordinality x(v, i)
     where substr(v, 12, 2)::int = m[1]::int or substr(v, 12, 2)::int = m[1]::int + 12;
    return case when cardinality(hits) = 1 then hits[1] end;
  end if;
  if t ~ '^(the )?(earlier|earliest)( one| time)?( please| pls| works)?[ .!]*$' then return 1; end if;
  if t ~ '^(the )?(later|latest)( one| time)?( please| pls| works)?[ .!]*$' then return n; end if;
  if length(t) > 60 or t ~ '\m(too|not|can''?t|cant|no|later|earlier|instead|else|but|before|after|none|neither|how|what|when|who|cancel|move|next|don''?t)\M' or t ~ '\?' then return null; end if;
  if t ~ '\m(first|1st)\M' then return 1; end if;
  if t ~ '\m(second|2nd)\M' then return case when n >= 2 then 2 end; end if;
  if t ~ '\m(third|3rd)\M' then return case when n >= 3 then 3 end; end if;
  if t ~ '\mlast\M' then return n; end if;
  if t ~ '\mmiddle\M' then return case when n = 3 then 2 end; end if;
  -- "Wednesday" when only one of the times we gave is on a Wednesday.
  m := regexp_match(t, '^(?:(?:yes|ok|okay|sure|let''?s do|book|the)[, ]+)*(?:on )?(sun|mon|tue|wed|thu|fri|sat)[a-z]*(?: (?:one|please|pls|thanks|works|work|is (?:good|great|fine|perfect)|sounds good|then|that|for|me|us))*[ .!]*$');
  if m is not null then
    select array_agg(i::int) into hits from jsonb_array_elements_text(p_times) with ordinality x(v, i) where lower(to_char(left(v, 10)::date, 'Dy')) = m[1];
    if cardinality(hits) = 1 and (n > 1 or t ~ ('\m' || yes || '\M')) then return hits[1]; end if;
  end if;
  w := private.text_when(t);
  if w ? 'near' or (w ? 'days' and (t ~ ('\m' || yes || '\M') or (n > 1 and t ~ '\d(st|nd|rd|th)?\M' and t !~ '\?'))) then
    select array_agg(i::int) into hits from jsonb_array_elements_text(p_times) with ordinality x(v, i)
     where (not w ? 'near' or substr(v, 12, 5) = w ->> 'near' or ((w ->> 'nearHour')::boolean and substr(v, 12, 2) = left(w ->> 'near', 2)))
       and (not w ? 'days' or (w -> 'days') ? left(v, 10));
    return case when cardinality(hits) = 1 then hits[1] end;
  end if;
  if n = 1 and (t ~ ('^' || yes || '([ ,]+(' || yes || '|that|it|one|for|me|us|is))*[ .!]*$') or t ~ '^(that|it) (works|is (good|great|perfect|fine))[ .!]*$' or t ~ '^👍+$') then return 1; end if;
  return null;
end;
$function$;

create or replace function private.text_when(p text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare t text := p; today date := (now() at time zone 'America/Toronto')::date; o jsonb := '{}'; wds int[]; m text[]; mon date; d date; n int; ds date[];
        months text := '(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*'; words text[] := array['one','two','three','four','five','six','seven','eight'];
        clock text := '(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m|p\.m|a|p)?';
begin
  mon := today - (extract(isodow from today)::int - 1) + 7;   -- next Monday
  select array_agg(distinct array_position(array['sun','mon','tue','wed','thu','fri','sat'], left(x[1], 3)) - 1) into wds
    from regexp_matches(t, '\m(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?s?\M', 'g') x;
  if t !~ ('\m' || months || '\.?\s+\d') and t !~ ('\d(st|nd|rd|th)?\s+(of\s+)?' || months || '\M') and t !~ '(st|nd|rd|th) one\M' then
    t := regexp_replace(t, '\m(?:the )?(\d{1,2})(st|nd|rd|th)\M', 'the \1\2', 'g');
  end if;

  t := regexp_replace(t, '\m(same )?as (the )?last (time|visit|one|groom)\M', ' ', 'g');
  if t ~ '\m(before|by) the weekend\M' and wds is null then
    n := mon - 3 - today;   -- up to and including Friday (next week's, once it's the weekend)
    o := case when n >= 0 then jsonb_build_object('from', today, 'n', n + 1) else jsonb_build_object('from', mon, 'n', 5) end;
  elsif t ~ '\m(week after next|two weeks from now)\M' then
    o := jsonb_build_object('from', mon + 7, 'n', 6);
  elsif t ~ '\mnext week\M' then
    if wds is null then o := jsonb_build_object('from', mon, 'n', 6);
    else select array_agg(mon + ((w + 6) % 7) order by (w + 6) % 7) into ds from unnest(wds) w; end if;
  elsif t ~ '\mnext month\M' and t !~ '\d' then
    o := jsonb_build_object('from', (date_trunc('month', today) + interval '1 month')::date, 'n', 14);
  elsif t ~ '\m(in|about|around)? ?(a|an|one|two|three|four|five|six|seven|eight|\d{1,2}|a couple( of)?|couple( of)?) (weeks?|wks?|days?)\M' and t !~ '\m(ago|every|old|last|past)\M' then
    m := regexp_match(t, '\m(a couple(?: of)?|couple(?: of)?|one|two|three|four|five|six|seven|eight|an|a|\d{1,2}) (weeks?|wks?|days?)\M');
    n := case when m[1] like '%couple%' then 2 when m[1] in ('a', 'an') then 1 when m[1] ~ '^\d' then m[1]::int else array_position(words, m[1]) end;
    if m[2] like 'd%' then ds := array[today + n];
    else o := jsonb_build_object('from', greatest(today, today + 7 * n - 3), 'n', 7, 'target', today + 7 * n); end if;
  elsif cardinality(wds) >= 2 and private.parse_day(regexp_replace(t, '\m(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(day|nesday|rsday|urday|sday)?s?\M', ' ', 'g')) is null then
    select array_agg(x order by x) into ds from (select today + ((w - extract(dow from today)::int + 6) % 7) + 1 as x from unnest(wds) w) y;
  elsif t ~ '\mweekend\M' and wds is null then
    ds := array[mon - 2];   -- the Saturday
    if ds[1] < today then ds := array[ds[1] + 7]; end if;
  else
    d := private.parse_day(t);
    -- "Tuesday" said on a Tuesday means next week's, unless they say today.
    if d = today and wds is not null and t !~ '\m(today|tonight|this)\M' and t !~ ('\m' || months || '\.?\s+\d') then d := d + 7; end if;
    if d is not null and t ~ ('\m(after|starting|from|past) (on )?(the )?(' || months || '|\d{1,2}(st|nd|rd|th))\M') then
      o := jsonb_build_object('from', case when t ~ '\m(after|past)\M' then d + 1 else d end, 'n', 14);
    elsif d is not null then ds := array[d];
    elsif t ~ '\mthis week\M' then o := jsonb_build_object('from', today, 'n', mon - today);
    elsif t ~ '^next( ones?| please)?[.!? ]*$' or t ~ '\m(next|first|earliest|soonest) (available|availability|openings?|open|free|spots?|times?|slots?|possible)\M'
          or t ~ '\m(soonest|earliest|asap|as soon as|any ?time|any day|whenever|soon)\M' then
      o := jsonb_build_object('from', today, 'n', 42, 'soon', true);
    end if;
  end if;
  if ds is not null then o := jsonb_build_object('days', to_jsonb(ds)); end if;

  -- The time of day, once dates are out of the way.
  t := regexp_replace(t, '\m' || months || '\.?\s+\d{1,2}(st|nd|rd|th)?\M', ' ', 'g');
  t := regexp_replace(t, '\m(the\s+)?\d{1,2}(st|nd|rd|th)\M', ' ', 'g');
  t := regexp_replace(t, '\m\d{1,2}\s+(of\s+)?' || months || '\M', ' ', 'g');
  t := regexp_replace(t, '\m\d{1,2} (weeks?|wks?|days?|dogs?|cats?|pets?|months?|years?|lbs?|pounds)\M', ' ', 'g');
  m := regexp_match(t, '\mbetween ' || clock || '\s*(?:and|to|-)\s*' || clock);
  if m is not null then
    o := o || jsonb_strip_nulls(jsonb_build_object('after', private.text_clock(m[1], m[2], m[3]), 'before', private.text_clock(m[4], m[5], m[6])));
  else
    m := regexp_match(t, '\m(?:after|past|later than|from)\s+' || clock || '(?:\M|$)');
    if m is not null then o := o || jsonb_strip_nulls(jsonb_build_object('after', private.text_clock(m[1], m[2], m[3]))); end if;
    m := regexp_match(t, '\m(?:before|by|until|till)\s+' || clock || '(?:\M|$)');
    if m is not null then o := o || jsonb_strip_nulls(jsonb_build_object('before', private.text_clock(m[1], m[2], m[3]))); end if;
  end if;
  if not (o ? 'after' or o ? 'before') then
    m := coalesce(regexp_match(t, '\m(?:at|around|about|like|do)\s+' || clock || '(?:\M|$)'), regexp_match(t, '@\s*' || clock || '(?:\M|$)'),
                  regexp_match(t, '\m(\d{1,2}):(\d{2})\s*(am|pm|a\.m|p\.m)?'), regexp_match(t, '\m(\d{1,2})()\s*(am|pm|a\.m|p\.m)\M'));
    if m is not null then
      o := o || jsonb_strip_nulls(jsonb_build_object('near', private.text_clock(m[1], m[2], m[3]), 'nearHour', case when coalesce(m[2], '') = '' then true end));
    elsif t ~ '\m(noon|lunch|lunchtime|midday)\M' then
      if t ~ '\mafter (noon|lunch)' then o := o || '{"after": "12:00"}'; elsif t ~ '\mbefore (noon|lunch)' then o := o || '{"before": "12:00"}';
      else o := o || '{"near": "12:00"}'; end if;
    elsif t ~ '\mmornings?\M' then o := o || '{"before": "12:00"}';
    elsif t ~ '\mafternoons?\M' then o := o || '{"after": "12:00", "before": "17:00"}';
    elsif t ~ '\m(evenings?|tonight|after (work|school))\M' then o := o || '{"after": "16:30"}';
    end if;
  end if;
  if o <> '{}' and p ~ '\m(not|can''?t|cannot|cant|won''?t|don''?t|doesn''?t|except|besides|unable|no longer)\M|\m(any(thing| ?day)?) but\M' then o := '{"bad": true}'; end if;
  return o;
end;
$function$;

create or replace function private.text_question(t text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case
    when t ~ '\m(human|sick|vomit|bleed|blood|got cut|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse|how much|price|cost)|\m(bit (him|her|me|someone|my|a)|bites|snap(s|ped)|growl)\M' then null
    when length(t) > 240 then null
    when t ~ '^(hi|hey|hello)?[,! ]*(i''?m|we''?re|we are|i am|just) (here|outside|arrived|at the door|out front)( now| for| with|[.,!? ]*$)' or t ~ '^(hi|hey|hello)?[,! ]*here[.! ]*$' or t ~ '\mdoor (is |was )?locked\M'
         or (t ~ '\m(i''?m|we''?re|im) here\M' and t ~ '\m(no ?one|nobody|answer\w*|door|bell|knock\w*)\M') then 'faq_door'
    when private.text_when(t) ?| array['days', 'from'] then null
    when t ~ '\m(sedat(e|ed|es|ion|ive|ives)|tranquili[sz]\w*)\M' and t ~ '\m(can|could|do|does|will|would|is|are)\M' then 'faq_sedate'
    when t ~ '\m(give|giving)\M.{0,30}\m(meds?|medications?|medicine|pills?)\M' and t ~ '\m(can|could|will|would|do) you\M' then 'faq_meds'
    when t ~ '\m(can you|could you|do you|does|will you|how much)\M.{0,40}\mmat(s|ted|ting)?\M' then null   -- a service: a person answers
    when t ~ '\m(mats?|matted|matting|knots?|tangles?)\M' and t ~ '\m(cut|scissors|found|get (it|them|this|these|that) out|what (do|should|can) i|should i|how (do|can|should) i|at home)\M' then 'faq_mats'
    when t ~ '\m(dandruff|flakes|flaky|flaking|dry skin)\M' then 'faq_flakes'
    when t ~ '\mhow often\M' and t ~ '\m(nails?|claws?)\M' then 'faq_nails_often'
    when t ~ '\mhow often\M' and t ~ '\m(groom(ed|ing|s)?|come|bring|baths?|bathed|visit|should|need)\M' then 'faq_often'
    when t ~ '\m(anal|glands?)\M' and t ~ '\m(do|can|could|does|will|express|include[ds]?)\M' then 'faq_glands'
    when t ~ '\m(teeth|tooth)\M' and t ~ '\m(brush(ing)?|do|can|could|clean(ing)?)\M' and t !~ '\m(broken|loose|lost|missing|fell)\M' then 'faq_teeth'
    when t ~ '\m(can|could|may|should) (i|we) (stay|wait|watch)\M' or t ~ '\mallowed to (stay|watch)\M' then 'faq_stay'
    when t ~ '\mwhat (should|do|can) (i|we) (need to )?bring\M' or t ~ '\m(do|should) i (need to |have to )?bring any\M|\m(do|should) i (need to |have to )?bring anything\M' or t ~ '\m(can|should) i bring (a |an |his |her |their |some |the )?(blankets?|toys?|treats?|bed)\M' then 'faq_bring'
    when t ~ '\mhow long (does|do|will|would|is|are)\M' and t !~ '\m(ready|until|till|til|left|more|wait|nails?|claws?|booked?|he|she|they)\M' then 'faq_long'
    when t ~ '\m(vaccin\w*|rabies|shots)\M' and t ~ '\m(need|required?|have to|must|mandatory)\M' then 'faq_vaccines'
    when t ~ '\m(puppy|puppies|kittens?)\M' and t ~ '\m(when|how (old|young|early|soon)|what age|start|first (groom|visit|time))\M' and t !~ '\m(appointment|appointments|booked|ready|next)\M' then 'faq_puppy'
    when t ~ '\mcats?\M' and t ~ '\m(need|needs|really need|have to have|should)\M.{0,25}\mbath(s|ed|e)?\M' then 'faq_catbath'
    when t ~ '\mshed(s|ding)?\M' and t ~ '\m(stop|reduce|less|so much|a lot|like crazy|why|everywhere|control)\M' then 'faq_shed'
    when t ~ '\m(nervous|anxious|scared|afraid|terrified|frightened)\M' or t ~ '\mhates? (the |being |getting |going to the |her |his |their )?(groom\w*|baths?|nails?|dryer)\M' then 'faq_nervous'
  end
$function$;

-- 4. Offering times and booking -----------------------------------------------------------------------------------------

create or replace function private.helper_offer(c clients, p_phone text, p_pets uuid[], p_kind text, w jsonb, p_key text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare names text; svcs uuid[]; say text; est jsonb; ses public.text_sessions; same_ boolean; np int; opt text[]; i int; x uuid; k text; d date; f date; lft int;
        times text[] := '{}'; more text[]; picks text[]; days date[]; one_day boolean := false; opts text; r jsonb; items jsonb; today date := (now() at time zone 'America/Toronto')::date;
        nw jsonb := w - 'after' - 'before'; whenw text;
begin
  select string_agg(p.name, ' & ' order by array_position(p_pets, p.id)) into names from public.pets p where p.id = any (p_pets);
  if p_kind = 'other' then perform private.helper_reply('handoff', c, p_phone); return; end if;
  foreach x in array p_pets loop svcs := svcs || private.text_kind_service(x, p_kind); end loop;
  if array_position(svcs, null) is not null or not private.client_ready(c) then
    perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', names));
    return;
  end if;
  select case when count(distinct private.service_say(s)) = 1 then min(private.service_say(s)) else 'visit' end into say from unnest(svcs) s;
  if cardinality(p_pets) > 1 then
    select jsonb_agg(jsonb_build_object('pet', p, 'service', s) order by n) into items from unnest(p_pets, svcs) with ordinality z(p, s, n);
    r := public.site_household_times(jsonb_build_object('code', c.link_code, 'pets', items, 'from', coalesce((w -> 'days' ->> 0)::date, (w ->> 'from')::date, today), 'days', 1));
    -- Too many pets, a pet we book by hand, or Catch-up / Reset pricing: Shauntra or Ellice set it up.
    if not coalesce((r ->> 'ok')::boolean, false) or exists (select 1 from jsonb_array_elements(r -> 'pets') e where e ->> 'timing' is not null) then
      perform private.helper_reply('handoff', c, p_phone);
      delete from public.text_sessions where phone = p_phone;
      return;
    end if;
  end if;

  -- Further ahead than times can be booked by text: a person answers.
  if coalesce((w -> 'days' ->> 0)::date, (w ->> 'from')::date, today) > today + 60 then
    perform private.helper_reply('handoff', c, p_phone);
    delete from public.text_sessions where phone = p_phone;
    return;
  end if;

  -- The days they asked for
  if w ? 'days' then
    select array_agg(v::date order by v) into days from jsonb_array_elements_text(w -> 'days') v;
    foreach d in array days loop times := times || private.text_times(c, p_pets, svcs, d, 1, w); end loop;
    one_day := cardinality(days) = 1;
    if cardinality(times) > 0 then k := 'times'; end if;
  else
    f := coalesce((w ->> 'from')::date, today); lft := coalesce((w ->> 'n')::int, 28);
    while lft > 0 loop
      times := times || private.text_times(c, p_pets, svcs, f, least(lft, 7), w);
      exit when (w ->> 'soon')::boolean and (select count(distinct left(v, 10)) from unnest(times) v) >= 3;
      f := f + 7; lft := lft - 7;
    end loop;
    if cardinality(times) > 0 then k := 'times_soon'; end if;
  end if;

  if k is not null then
    if one_day and cardinality(times) > 3 then
      if w ? 'near' then
        if not exists (select 1 from unnest(times) v where substr(v, 12, 5) = w ->> 'near') then k := 'times_window'; end if;
        select array_agg(v order by v) into picks from (select v from unnest(times) v
          order by abs(extract(epoch from (substr(v, 12, 5)::time - (w ->> 'near')::time))), v limit 3) z;
      else
        picks := array[times[1], times[(cardinality(times) + 1) / 2], times[cardinality(times)]];
      end if;
    elsif one_day then
      picks := times;
      if w ? 'near' and not exists (select 1 from unnest(times) v where substr(v, 12, 5) = w ->> 'near') then k := 'times_window'; end if;
    else
      picks := private.text_spread(times, w, 3);
    end if;
  else
    -- Nothing there. First: other hours that same day; then the closest days, with their hours if we can.
    one_day := false;
    if days is not null and w ?| array['after', 'before'] then
      foreach d in array days loop more := more || private.text_times(c, p_pets, svcs, d, 1, nw); end loop;
      more := private.text_spread(more, case when w ? 'after' then nw || jsonb_build_object('near', w ->> 'after') else nw || jsonb_build_object('near', w ->> 'before') end, 1);
      if cardinality(more) > 0 then picks := more; k := 'times_window'; end if;
    end if;
    if days is null and w ?| array['after', 'before'] then
      more := private.text_times(c, p_pets, svcs, coalesce((w ->> 'from')::date, today), least(coalesce((w ->> 'n')::int, 7), 14), nw);
      more := private.text_spread(more, nw || jsonb_build_object('near', coalesce(w ->> 'after', w ->> 'before')), 3);
      if cardinality(more) > 0 then picks := more; k := 'times_window'; end if;
    end if;
    f := coalesce(days[cardinality(days)], (w ->> 'from')::date + coalesce((w ->> 'n')::int, 1) - 1, today) + 1;
    times := case when coalesce(cardinality(picks), 0) >= 3 then '{}'::text[] else private.text_times(c, p_pets, svcs, f, 7, w) || private.text_times(c, p_pets, svcs, f + 7, 7, w) end;
    if cardinality(times) = 0 and picks is null and w ?| array['after', 'before'] then
      times := private.text_times(c, p_pets, svcs, f, 7, nw) || private.text_times(c, p_pets, svcs, f + 7, 7, nw);
    end if;
    picks := coalesce(picks, '{}') || private.text_spread(times, w, 3 - coalesce(cardinality(picks), 0));
    k := coalesce(k, 'times_other');
  end if;
  if coalesce(cardinality(picks), 0) = 0 then
    perform private.helper_reply('no_times', c, p_phone, jsonb_build_object('pet', names));
    delete from public.text_sessions where phone = p_phone;
    return;
  end if;

  -- The estimate, only when they need it, and only when it's the same for every time offered.
  select * into ses from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours';
  -- The pet and service, unless we just said them.
  same_ := coalesce(ses.kind in ('ask_day', 'offer') and ses.data -> 'pets' = to_jsonb(p_pets) and ses.data ->> 'kind' is not distinct from p_kind, false);
  est := private.est_line(p_pets, svcs, left(picks[1], 10)::date, case when same_ then (ses.data ->> 'est')::numeric end);
  if est -> 'total' is distinct from private.est_line(p_pets, svcs, left(picks[cardinality(picks)], 10)::date, null) -> 'total' then est := '{"line": ""}'; end if;

  np := cardinality(picks);
  for i in 1 .. np loop
    opt := opt || case when one_day then lower(trim(to_char(picks[i]::timestamp, 'FMHH12:MI AM'))) else private.say_time(picks[i]::timestamp at time zone 'America/Toronto') end;
  end loop;
  opts := private.or_list(opt);
  whenw := case when cardinality(days) = 1 then trim(to_char(days[1], 'FMDay, FMMonth FMDD'))
                when days is not null then (select string_agg(trim(to_char(v, 'FMDay')), ' or ' order by v) from unnest(days) v)
                when coalesce((w ->> 'soon')::boolean, false) then 'in the next few weeks'
                when coalesce((w ->> 'n')::int, 7) > 7 then 'around then'
                when w ->> 'from' = today::text then 'before then'
                else 'that week' end;
  perform private.text_ask(p_phone, c.id, 'offer', jsonb_build_object('pets', to_jsonb(p_pets), 'services', to_jsonb(svcs), 'kind', p_kind, 'when', w,
            'times', to_jsonb(picks), 'options', opts, 'est', coalesce(case when est ->> 'line' <> '' then est -> 'total' end, case when same_ then ses.data -> 'est' end)));
  if k = 'times' and not one_day then k := 'times_soon'; end if;
  if k = 'times_soon' and coalesce((w ->> 'soon')::boolean, false) then k := 'times_next'; end if;
  perform private.helper_reply(coalesce(p_key, k), c, p_phone,
    jsonb_build_object('for', case when same_ or p_key = 'taken' then '' else ' for ' || names || '''s ' || say end, 'est', est ->> 'line', 'day', whenw,
      'dayw', case when days is null then whenw else 'on ' || whenw end, 'options', opts,
      'next', case when np = 1 then 'The next opening' else 'The next openings' end, 'are', case when np = 1 then 'is' else 'are' end,
      'ask', case when np = 1 then 'Would that work?' else 'Which works best?' end,
      'another', case when private.just_said(p_phone, 'tell me another day') then '' else ' Or tell me another day.' end));
end;
$function$;

create or replace function private.helper_book(c clients, p_phone text, s text_sessions, p_pick integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; petname text; hold boolean := false; pets uuid[]; svcs uuid[]; items jsonb; ids uuid[]; g text; booked boolean;
        args jsonb; say text; est text;
begin
  select array_agg(v::uuid order by n) into pets from jsonb_array_elements_text(coalesce(s.data -> 'pets', jsonb_build_array(s.data -> 'pet'))) with ordinality x(v, n);
  select array_agg(v::uuid order by n) into svcs from jsonb_array_elements_text(coalesce(s.data -> 'services', jsonb_build_array(s.data -> 'service'))) with ordinality x(v, n);
  select string_agg(p.name, ' & ' order by array_position(pets, p.id)) into petname from public.pets p where p.id = any (pets);
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  -- An estimate that differs from what they expect and wasn't given yet (worked out before this visit is booked).
  if not svcs @> array[null::uuid] then est := private.est_line(pets, svcs, left(start_txt, 10)::date, (s.data ->> 'est')::numeric) ->> 'line'; end if;
  -- 114 (Ellice, Dec 14): a time picked by text books instantly when the online rules allow it.
  -- Catch-up / Reset pricing can't be agreed by text, so those (and anything the rules hold) stay a request staff go over.
  if cardinality(pets) = 1 then
    args := jsonb_build_object('code', c.link_code, 'pet', pets[1], 'service', svcs[1], 'start', start_txt);
    r := public.site_book(args || '{"notes": "Booked by text"}');
    if r ->> 'error' = 'timing' then
      hold := true;
      r := public.site_book(args || '{"notes": "Requested by text", "timingOk": "true"}');
    end if;
  else
    select jsonb_agg(jsonb_build_object('pet', p, 'service', v) order by n) into items from unnest(pets, svcs) with ordinality x(p, v, n);
    r := public.site_book_household(jsonb_build_object('code', c.link_code, 'pets', items, 'start', start_txt, 'notes', 'Booked by text'));
  end if;
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, pets, s.data ->> 'kind', jsonb_build_object('days', jsonb_build_array(left(start_txt, 10))), 'taken');
    elsif r ->> 'error' in ('blocked', 'noshow_fee', 'fees', 'timing') then   -- blocked, no-show fee to pay, or fees to agree to (103)
      delete from public.text_sessions where phone = p_phone;
      perform private.helper_reply('handoff', c, p_phone);
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  -- Made just now, in this same step (a household can be two visits, one per groomer).
  select array_agg(a.id) into ids from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client' and a.created_at = now()
     and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = any (pets));
  booked := r ->> 'status' = 'booked' and not hold;
  if r ->> 'status' = 'booked' and hold then   -- booked only because staff must still go over a Catch-up/Reset price
    update public.appointments set status = 'requested' where id = any (ids);
    update public.requests set status = 'pending' where appointment_id = any (ids) and kind = 'appointment';
  end if;
  update public.requests set details = details || jsonb_build_object('booked', case when booked then 'Booked by text' else 'Requested by text (waiting for approval)' end)
   where appointment_id = any (ids) and kind = 'appointment';
  -- The helper's own reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = any (ids) and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  select string_agg(distinct st.display_name, ' & ') into g from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = any (ids);
  select case when count(distinct private.service_say(v)) = 1 then min(private.service_say(v)) else 'visit' end into say from unnest(svcs) v;
  perform private.helper_reply(case when booked then 'booked' else 'requested' end, c, p_phone,
    jsonb_build_object('pet', petname, 'service', say, 'groomer', coalesce(g, 'us'), 'est', coalesce(est, ''),
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;

create or replace function private.text_price(c clients, p_phone text, p_pet uuid, p_kind text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare petname text; booked_at timestamptz; price numeric; svc public.services; late integer; last_visit date; v jsonb;
begin
  select name into petname from public.pets where id = p_pet;
  if private.estimate_held(p_pet) then return false; end if;   -- estimate pending: Shauntra or Ellice answer
  if p_kind = 'other' then return false; end if;
  if p_kind is null or p_kind = 'usual' then
    -- Already booked: the estimate on that visit.
    select a2.starts_at, sum(i.quoted_price) into booked_at, price
      from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
     where i.pet_id = p_pet and a2.status = 'booked' and a2.starts_at > now()
     group by a2.id, a2.starts_at order by a2.starts_at limit 1;
    if booked_at is not null and price is not null then
      perform private.helper_reply('price_booked', c, p_phone, jsonb_build_object('pet', petname, 'price', private.money_text(price),
        'day', trim(to_char(booked_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD'))));
      return true;
    end if;
  end if;
  select * into svc from public.services where id = private.text_kind_service(p_pet, p_kind);
  if svc.id is null then
    if p_kind is not null and p_kind <> 'usual' then return false; end if;   -- they named a service we can't price for sure
    perform private.helper_reply('price_unknown', c, p_phone, jsonb_build_object('pet', petname));
    return true;
  end if;
  late := private.days_late_for(p_pet, private.local_date(now()));
  price := private.service_price(p_pet, svc.id, private.local_date(now()), late);
  if price is null then return false; end if;
  select max(private.local_date(a2.starts_at)) into last_visit
    from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
   where i.pet_id = p_pet and private.visit_happened(a2);
  if not exists (select 1 from public.appointments a3 join public.appointment_items i3 on i3.appointment_id = a3.id where i3.pet_id = p_pet and a3.status = 'booked' and a3.starts_at > now()) then
    perform private.text_ask(p_phone, c.id, 'ask_day', jsonb_build_object('pets', jsonb_build_array(p_pet), 'kind', p_kind, 'est', price));
  end if;
  v := jsonb_build_object('pet', petname, 'service', private.service_say(svc.id), 'price', private.money_text(price));
  if svc.category not in ('groom', 'bath_tidy') or last_visit is null then
    perform private.helper_reply('price_plain', c, p_phone, v);
  elsif late >= 8 then
    perform private.helper_reply('price_late', c, p_phone, v || jsonb_build_object('timing', case when late > 28 then 'reset' else 'catch-up' end));
  else
    perform private.helper_reply('price', c, p_phone, v || jsonb_build_object('by', trim(to_char(last_visit + 42 + 7, 'FMMonth FMDD'))));
  end if;
  return true;
end;
$function$;

-- 5. Moving and cancelling ---------------------------------------------------------------------------------------------

create or replace function private.move_offer(c clients, p_phone text, p_appt uuid, p_told timestamp with time zone, w jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; o jsonb; v jsonb; f jsonb; times text[] := '{}'; picks text[]; days date[]; d date; nw jsonb := w - 'after' - 'before'; k text := 'move_times';
        one_day boolean := false; opt text[]; opts text; i int; from_ date; whenw text; s public.text_sessions; intro text;
begin
  select * into a from public.appointments where id = p_appt and client_id = c.id and status = 'booked' and starts_at > now();
  if a.id is null then return false; end if;
  -- A short-notice Care Within Reach change counts as a missed visit: a person explains that.
  if exists (select 1 from public.care_visits z where z.appointment_id = a.id) and a.starts_at < now() + interval '48 hours' then
    delete from public.text_sessions where phone = p_phone;
    return private.helper_reply('handoff', c, p_phone) is not null;
  end if;
  o := public.site_move_options(c.link_code, a.id);
  -- Visits we move by hand, or two visits at the same time: their page or a person.
  if not coalesce((o ->> 'ok')::boolean, false) or o ->> 'sameTime' is not null then return false; end if;
  v := private.move_say(a.id); f := private.move_fee_words(a.id, p_told);

  -- The visit and any fee are said once: not again when they answer with a day.
  select * into s from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours' and data ->> 'appt' = a.id::text;
  intro := case when s.kind like 'move\_%' then '' when s.kind = 'cancel' then (f ->> 'line') || ' '
                else (v ->> 'pet') || '''s ' || (v ->> 'service') || ' is booked ' || (v ->> 'when') || '. ' || (f ->> 'line') || ' ' end;
  if not w ?| array['days', 'from'] then
    if private.helper_reply('move_day', c, p_phone, v || jsonb_build_object('visit', intro)) is null then return false; end if;
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (p_phone, c.id, 'move_day', jsonb_build_object('appt', a.id, 'told', p_told, 'when', w), now())
    on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_day', data = excluded.data, updated_at = now();
    return true;
  end if;

  if w ? 'days' then
    select array_agg(x::date order by x) into days from jsonb_array_elements_text(w -> 'days') x;
    foreach d in array days loop times := times || private.move_times(a.id, d, 1, w); end loop;
    one_day := cardinality(days) = 1;
    if cardinality(times) = 0 and w <> nw then
      k := 'move_other';
      foreach d in array days loop times := times || private.move_times(a.id, d, 1, nw); end loop;
    end if;
    from_ := days[cardinality(days)] + 1;
  else
    from_ := (w ->> 'from')::date;
    times := private.move_times(a.id, from_, coalesce((w ->> 'n')::int, 7), w);
    if cardinality(times) = 0 and w <> nw then
      k := 'move_other';
      times := private.move_times(a.id, from_, coalesce((w ->> 'n')::int, 7), nw);
    end if;
    from_ := from_ + coalesce((w ->> 'n')::int, 7);
  end if;
  if w ? 'near' and one_day and cardinality(times) > 0 and not exists (select 1 from unnest(times) x where substr(x, 12, 5) = w ->> 'near') then k := 'move_other'; end if;
  if cardinality(times) = 0 then   -- the next two weeks after that
    k := 'move_other'; one_day := false;
    times := private.move_times(a.id, from_, 14, w || '{"soon": true}');
    if cardinality(times) = 0 and w <> nw then times := private.move_times(a.id, from_, 14, nw || '{"soon": true}'); end if;
  end if;
  if cardinality(times) = 0 then
    delete from public.text_sessions where phone = p_phone;
    return private.helper_reply('no_times', c, p_phone, v) is not null;
  end if;

  if one_day and cardinality(times) <= 3 then picks := times;
  elsif one_day and (w ? 'near' or (k = 'move_other' and w ?| array['after', 'before'])) then
    select array_agg(x order by x) into picks from (select x from unnest(times) x
      order by abs(extract(epoch from (substr(x, 12, 5)::time - coalesce(w ->> 'near', w ->> 'after', w ->> 'before')::time))), x limit 3) z;
  elsif one_day then picks := array[times[1], times[(cardinality(times) + 1) / 2], times[cardinality(times)]];
  else picks := private.text_spread(times, w, 3); end if;

  for i in 1 .. cardinality(picks) loop
    opt := opt || private.say_time(picks[i]::timestamp at time zone 'America/Toronto');
  end loop;
  opts := private.or_list(opt);
  whenw := case when cardinality(days) = 1 then 'on ' || trim(to_char(days[1], 'FMDay, FMMonth FMDD')) else 'then' end;
  if private.helper_reply(k, c, p_phone, v || jsonb_build_object('visit', intro, 'options', opts,
       'dayw', case when w ?| array['after', 'before', 'near'] then 'at that time ' || case when cardinality(days) = 1 then whenw else '' end else whenw end,
       'ask', case cardinality(picks) when 1 then 'Would you like that' else 'Which would you like' end)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'move_offer', jsonb_build_object('appt', a.id, 'told', p_told, 'when', w, 'times', to_jsonb(picks), 'options', opts), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_offer', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

create or replace function private.move_do(c clients, p_phone text, p_appt uuid, p_start text, p_told timestamp with time zone, w jsonb, p_yes jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v jsonb := private.move_say(p_appt); f jsonb := private.move_fee_words(p_appt, p_told); mp jsonb; r jsonb; up boolean; newt text;
begin
  if not exists (select 1 from public.appointments where id = p_appt and client_id = c.id and status = 'booked' and starts_at > now()) then
    delete from public.text_sessions where phone = p_phone;
    return false;
  end if;
  mp := private.move_price(p_appt, left(p_start, 10)::date);
  up := coalesce((mp ->> 'price')::numeric > (mp ->> 'current')::numeric, false);
  newt := private.say_time(p_start::timestamp at time zone 'America/Toronto');
  if ((f ->> 'ask')::boolean or up) and (p_yes is null or p_yes -> 'fee' is distinct from f -> 'fee' or p_yes ->> 'line' is distinct from f ->> 'line' or (up and p_yes -> 'price' is distinct from mp -> 'price')) then
    if private.helper_reply('move_confirm', c, p_phone, v || jsonb_build_object('new', newt, 'fee_line', f ->> 'line',
         'price_line', case when up then replace(replace(private.helper_text('move_price'), '{was}', private.money_text((mp ->> 'current')::numeric)), '{price}', private.money_text((mp ->> 'price')::numeric)) else '' end)) is null then return false; end if;
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (p_phone, c.id, 'move_confirm', jsonb_build_object('appt', p_appt, 'told', p_told, 'when', w, 'start', p_start,
              'yes', jsonb_build_object('fee', f -> 'fee', 'line', f ->> 'line', 'price', mp -> 'price')), now())
    on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_confirm', data = excluded.data, updated_at = now();
    return true;
  end if;
  r := public.site_move(jsonb_build_object('code', c.link_code, 'ticket', p_appt, 'start', p_start, 'acknowledged', 'true',
         'fee', f -> 'fee', 'price', mp -> 'price'));
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then return private.move_offer(c, p_phone, p_appt, p_told, jsonb_build_object('days', jsonb_build_array(left(p_start, 10)))); end if;
    delete from public.text_sessions where phone = p_phone;
    return private.helper_reply('handoff', c, p_phone) is not null;
  end if;
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = p_appt and status = 'queued' and template = 'moved';
  update public.requests set details = details || jsonb_build_object('booked', replace(details ->> 'booked', 'Moved online', 'Moved by text'))
   where appointment_id = p_appt and kind = 'appointment' and created_at = now();
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply('move_done', c, p_phone, v || jsonb_build_object(
    'day', trim(to_char(p_start::timestamp, 'FMDay, FMMonth FMDD')), 'time', lower(trim(to_char(p_start::timestamp, 'FMHH12:MI AM'))),
    'fee_line', case when (r ->> 'fee')::numeric > 0 then replace(private.helper_text('cancel_fee_line'), '{fee}', private.money_text((r ->> 'fee')::numeric)) else '' end));
  return true;
end;
$function$;

create or replace function private.text_move(c clients, p_phone text, p_body text, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; w jsonb; src jsonb := '{}'; m text[]; k int; appt uuid; told timestamptz; pets uuid[]; ids uuid[]; opt text[]; opts text; n int := 0; r record; sday date; curt text;
        care text := '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)';
begin
  select * into s from public.text_sessions where phone = p_phone and client_id = c.id and kind like 'move\_%' and updated_at > now() - interval '3 hours';
  -- We asked them something else since then: their answer is to that.
  if s.phone is not null and exists (select 1 from public.messages x where x.phone = p_phone and x.direction = 'outgoing'
       and x.created_at > s.updated_at and x.template in ('new_estimate', 'earlier', 'care_offer', 'year_booked')) then s := null; end if;
  if t ~ care or t ~ '\mhuman\M' or t ~ '\m(talk|speak) to\M' then return false; end if;

  if s.phone is not null then
    appt := (s.data ->> 'appt')::uuid; told := (s.data ->> 'told')::timestamptz;
    if s.kind = 'move_which' then
      appt := private.pick_visit(c, t, s.data -> 'appts');
      if appt is not null then return private.move_offer(c, p_phone, appt, told, s.data -> 'when'); end if;
      if t ~ '^(both|all|all of them|\d{1,2})[ .!]*$' then
        if t ~ '^\d' then return private.helper_reply('move_which', c, p_phone, jsonb_build_object('options', s.data ->> 'options')) is not null; end if;
        delete from public.text_sessions where phone = p_phone;
        return private.helper_reply('handoff', c, p_phone) is not null;
      end if;
    end if;
    if t ~ '^((just |please )?(keep|leave)( it)?( as( it)? is)?( please)?|no|n|nope|no thanks|no thank you|no,? keep it|never ?mind|nvm)[.! ]*$' then
      if s.kind = 'move_offer' and t ~ '^(no|n|nope)[.! ]*$' then
        return private.move_offer(c, p_phone, appt, told, '{}');   -- none of those: which day, then?
      end if;
      delete from public.text_sessions where phone = p_phone;
      if appt is null then return true; end if;
      return private.helper_reply('cancel_kept', c, p_phone, private.move_say(appt), false) is not null;
    end if;
    if s.kind = 'move_confirm' and t ~ '^(yes|y|yep|yeah|yes please|yes,? move( it)?( please)?)[.! ]*$' then
      return private.move_do(c, p_phone, appt, s.data ->> 'start', told, s.data -> 'when', s.data -> 'yes');
    end if;
    -- "ok" is enough when nothing is charged and the estimate stays; otherwise we ask for the YES again.
    if s.kind = 'move_confirm' and t ~ '^(ok|okay|k|sure|please do|sounds good|👍)[.! ]*$' then
      return private.move_do(c, p_phone, appt, s.data ->> 'start', told, s.data -> 'when',
        case when (s.data -> 'yes' ->> 'fee')::numeric = 0
                  and (s.data -> 'yes' ->> 'price')::numeric is not distinct from (private.move_price(appt, left(s.data ->> 'start', 10)::date) ->> 'current')::numeric then s.data -> 'yes' end);
    end if;
    if s.kind = 'move_offer' then
      k := private.text_pick(t, s.data -> 'times');
      if k is not null then return private.move_do(c, p_phone, appt, s.data -> 'times' ->> (k - 1), told, s.data -> 'when', null); end if;
      if t ~ '^(yes|yep|yeah|yup|sure|ok|okay|perfect|sounds good|great|that works|works for me|yes please|\d{1,2})[ .!👍]*$' then
        return private.helper_reply('which_time', c, p_phone, jsonb_build_object('options', s.data ->> 'options')) is not null;
      end if;
    end if;
    -- Another day or time for the same move ("the week after?", "after 2").
    if s.kind in ('move_offer', 'move_day', 'move_confirm') and t !~ '\m(move|reschedule|cancel|book|how much|price|nails?|groom|bath)\M' then
      w := private.text_when(t);
      if w ? 'bad' then return false; end if;
      if t ~ '\m(week after|following week)\M' and t !~ '\mafter next\M' and coalesce(s.data -> 'when' ->> 'from', s.data -> 'when' -> 'days' ->> 0) is not null then
        w := (w - array['days', 'from', 'n', 'target', 'soon']::text[]) || jsonb_build_object('from', date_trunc('week', coalesce(s.data -> 'when' ->> 'from', s.data -> 'when' -> 'days' ->> 0)::date)::date + 7, 'n', 6);
      end if;
      if w <> '{}' then
        if not w ?| array['days', 'from'] then w := coalesce(s.data -> 'when', '{}') - array['after', 'before', 'near', 'nearHour']::text[] || w; end if;
        return private.move_offer(c, p_phone, appt, told, w);
      end if;
    end if;
  end if;

  -- "Keep it" after we couldn't find another time: nothing changes.
  if s.phone is null and t ~ '^(no,? )?((just |please )?(keep|leave)( it| that| the appointment)( as( it)? is)?|keep)( please)?[.! ]*$' and private.just_said(p_phone, 'keep it') then
    select ap.id into appt from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now() order by ap.starts_at limit 1;
    if appt is not null then return private.helper_reply('cancel_kept', c, p_phone, private.move_say(appt), false) is not null; end if;
  end if;
  -- Asking to move. Not: "is there a fee to move?", "change my number", "move all", someone else's words.
  -- "Can Mochi come Friday instead?" with a visit booked means moving it (unless we were just offering times for a new one).
  if t ~ '\minstead\M' and private.text_when(t) <> '{}' and s.phone is null
     and not exists (select 1 from public.text_sessions x where x.phone = p_phone and x.kind in ('offer', 'ask_day', 'which_pet') and x.updated_at > now() - interval '3 hours')
     and exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()) then
    null;
  elsif t ~ '\m(different|another|other) (day|time|date)\M' and s.phone is null and t !~ '\m(book|cat|dog)\M'
     and not exists (select 1 from public.text_sessions x where x.phone = p_phone and x.kind in ('offer', 'ask_day', 'which_pet') and x.updated_at > now() - interval '3 hours')
     and exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()) then
    null;   -- "Can we do a different day?"
  elsif t !~ '\m(move|moving|reschedule|re-schedule|rescheduling|switch|change|push|bump)\M' then return false; end if;
  if t ~ '\m(don''?t|do not|not|never|didn''?t|if|fee|fees|policy|charge|charged|cancel|how (much|late|do)|all|everything|every|number|address|email|e-mail|card|name|food|moved|house)\M' then return false; end if;
  -- An add-on or another service is a change to the visit, not a move.
  if t ~ '\m(change|switch)\M' and private.text_kind(t) is not null and private.text_when(t) = '{}' then
    if not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()) then return false; end if;
    return private.helper_reply('handoff', c, p_phone) is not null;
  end if;

  -- "from Friday to Monday", "my Friday appointment to Monday", "Monday instead of Friday".
  if t ~ '\minstead of\M' then
    src := private.text_when(regexp_replace(t, '^.*\minstead of\M', '')); w := private.text_when(regexp_replace(t, '\minstead of\M.*$', ''));
  else
    t := regexp_replace(t, '\mto (\d{1,2}(:\d{2})?( ?(am|pm))?)([ .!?]*)$', 'to at \1\5');   -- "move it to 2"
    m := regexp_match(t, '^(.*)\m(?:to|for|till|until)\M(.*)$');
    if m is not null and private.text_when(m[2]) <> '{}' then
      w := private.text_when(m[2]); src := private.text_when(m[1]);
    else
      w := private.text_when(t);
    end if;
  end if;
  if w ? 'bad' or src ? 'bad' then return false; end if;
  sday := (src -> 'days' ->> 0)::date;
  -- "Move my Friday appointment" / "reschedule Friday" when Friday is the booked day: that names the visit, not the new day.
  if sday is null and jsonb_array_length(coalesce(w -> 'days', '[]')) = 1 and m is null
     and exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now() and private.local_date(ap.starts_at) = (w -> 'days' ->> 0)::date) then
    sday := (w -> 'days' ->> 0)::date; w := '{}';
  end if;
  -- "Tuesday" for a visit two Tuesdays away still names that visit.
  if sday is not null and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now() and private.local_date(ap.starts_at) = sday) then
    select min(private.local_date(ap.starts_at)) into sday from public.appointments ap
     where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now() and extract(dow from private.local_date(ap.starts_at)) = extract(dow from sday)
       and t !~ '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d+.*\m(to|for|till|until)\M';
    if sday is null then return false; end if;
  end if;
  pets := private.text_pets(c.id, t);
  for r in select ap.id, private.move_say(ap.id) as v from public.appointments ap
            where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()
              and (sday is null or private.local_date(ap.starts_at) = sday)
              and (cardinality(pets) = 0 or exists (select 1 from public.appointment_items i where i.appointment_id = ap.id and i.pet_id = any (pets)))
            order by ap.starts_at limit 3 loop
    n := n + 1; ids := ids || r.id;
    opt := opt || (coalesce(r.v ->> 'pet', 'the visit') || ' on ' || (r.v ->> 'when'));
  end loop;
  if n = 0 then
    -- "Move it to Friday" while we're still offering times for a new visit: a new day for that one.
    if exists (select 1 from public.text_sessions x where x.phone = p_phone and x.kind in ('offer', 'ask_day') and x.updated_at > now() - interval '3 hours') then return false; end if;
    if exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()) then return false; end if;
    return private.helper_reply('no_appt', c, p_phone, jsonb_build_object('pet', coalesce((select p.name from public.pets p where p.id = any (pets) limit 1), 'my pet'))) is not null;
  elsif n = 1 then
    select private.local_date(ap.starts_at), to_char(ap.starts_at at time zone 'America/Toronto', 'HH24:MI') into sday, curt from public.appointments ap where ap.id = ids[1];
    m := regexp_match(t, '\m(a|an|one|two|three|\d{1,2}) (weeks?|wks?|days?)\M');
    if m is not null and t ~ '\m(back|later|out|forward|earlier|sooner|up)\M' and t !~ '\m(in|next) (a|an|one|two|three|\d{1,2}) ' then
      -- "Push it back a week": counted from the visit, not from today.
      k := case m[1] when 'a' then 1 when 'an' then 1 when 'one' then 1 when 'two' then 2 when 'three' then 3 else null end;
      k := coalesce(k, case when m[1] ~ '^\d+$' then m[1]::int end) * case when m[2] like 'd%' then 1 else 7 end * case when t ~ '\m(earlier|sooner|forward|up)\M' then -1 else 1 end;
      w := (w - array['days', 'from', 'n', 'target', 'soon']::text[]) || jsonb_build_object('days', jsonb_build_array(greatest(sday + k, private.local_date(now()))));
    elsif t ~ '\m(week after|week following|following week)\M' and not w ?| array['days', 'from'] then
      w := w || jsonb_build_object('from', date_trunc('week', sday)::date + 7, 'n', 6);
    elsif not w ?| array['days', 'from'] and (w ?| array['after', 'before', 'near'] or t ~ '\m(that|same) day\M') then
      -- Only a time: the same day.
      w := w || jsonb_build_object('days', jsonb_build_array(sday));
      if not w ?| array['after', 'before', 'near'] and t ~ '\mlater\M' then w := w || jsonb_build_object('after', curt);
      elsif not w ?| array['after', 'before', 'near'] and t ~ '\mearlier\M' then w := w || jsonb_build_object('before', curt); end if;
    end if;
    return private.move_offer(c, p_phone, ids[1], p_at, w);
  end if;
  opts := private.or_list(opt);
  if private.helper_reply('move_which', c, p_phone, jsonb_build_object('options', opts)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'move_which', jsonb_build_object('appts', to_jsonb(ids), 'told', p_at, 'when', w, 'options', opts), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_which', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

create or replace function private.text_cancel(c clients, p_phone text, p_body text, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; a public.appointments; fee numeric; petname text; pet_ids uuid[];
        ids uuid[]; opts text := ''; r record; n int := 0; day date; named uuid; by_day date; told timestamptz; wh jsonb; opt text[];
begin
  select * into s from public.text_sessions where phone = p_phone and client_id = c.id and kind in ('cancel', 'cancel_which')
     and updated_at > now() - interval '3 hours';
  -- We asked them something else since then: a YES or NO answers that.
  if s.phone is not null and exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
       and m.created_at > s.updated_at and m.template in ('new_estimate', 'earlier', 'care_offer', 'year_booked')) then
    s := null;
  end if;

  if s.kind = 'cancel_which' then
    told := (s.data ->> 'told')::timestamptz;
    named := private.pick_visit(c, t, s.data -> 'appts');
    if named is not null then return private.cancel_ask(c, p_phone, named, told); end if;
    if t ~ '^\d{1,2}[ .!)]*$' then return private.helper_reply('cancel_which', c, p_phone, jsonb_build_object('options', s.data ->> 'options')) is not null; end if;
    if t ~ '^(both|all|all of them)( please)?[ .!]*$' then
      delete from public.text_sessions where phone = p_phone;
      return private.helper_reply('handoff', c, p_phone) is not null;
    end if;
    if t ~ '^(no|n|nope|no thanks|no thank you|neither|none|keep (it|them|both)|never ?mind|nvm)[.! ]*$' then
      delete from public.text_sessions where phone = p_phone;
      return true;
    end if;
  end if;

  if s.kind = 'cancel' then
    select * into a from public.appointments where id = (s.data ->> 'appt')::uuid;
    select string_agg(distinct p.name, ' & '), array_agg(distinct p.id) into petname, pet_ids
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
    if t ~ '^(no|n|nope|no thanks|no thank you|keep it|no,? keep it|never ?mind|nvm)[.! ]*$' then
      delete from public.text_sessions where phone = p_phone;
      if a.status = 'booked' then
        perform private.helper_reply('cancel_kept', c, p_phone, jsonb_build_object('pet', petname, 'when', private.say_time(a.starts_at)), false);
        return true;
      end if;
      return false;
    end if;
    -- A fee needs a clear yes; "ok" or a thumbs-up is enough when nothing is charged.
    if t ~ '^(yes|y|yep|yeah|yes please|yes,? cancel( it)?( please)?)[.! ]*$'
       or (s.data ->> 'ask' <> 'cancel_fee' and t ~ '^(ok|okay|k|sure|please do|(please )?cancel( it)?( please)?|👍)[.! ]*$') then
      if a.status is distinct from 'booked' or a.starts_at <= now() then
        delete from public.text_sessions where phone = p_phone;
        return false;
      end if;
      told := (s.data ->> 'told')::timestamptz;
      begin
        fee := private.client_cancel(c, a, (s.data ->> 'fee')::numeric, told, 'by text');
      exception when others then
        if sqlerrm = 'fee_changed' then return private.cancel_ask(c, p_phone, a.id, told); end if;
        raise;
      end;
      -- The helper's own reply replaces the automatic "is cancelled" text.
      update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
       where appointment_id = a.id and status = 'queued' and template = 'cancelled';
      delete from public.text_sessions where phone = p_phone;
      if cardinality(pet_ids) = 1 then
        by_day := private.keep_price_by(pet_ids[1]);
        insert into public.text_sessions (phone, client_id, kind, data, updated_at)
        values (p_phone, c.id, 'ask_day', jsonb_build_object('pets', jsonb_build_array(pet_ids[1])), now());
      end if;
      perform private.helper_reply('cancel_done', c, p_phone, jsonb_build_object('pet', petname, 'when', private.say_time(a.starts_at),
        'fee_line', case when fee > 0 then replace(private.helper_text('cancel_fee_line'), '{fee}', private.money_text(fee)) else '' end,
        'price_line', case when by_day is not null then replace(replace(private.helper_text('cancel_price'), '{pet}', petname),
                                                                '{by}', trim(to_char(by_day, 'FMDay, FMMonth FMDD'))) else '' end,
        'rebook', private.helper_text(case when cardinality(pet_ids) = 1 then 'cancel_rebook' else 'cancel_rebook_many' end)), false);
      return true;
    end if;
    -- "Can we do Thursday instead?": they'd rather move it. Any fee is said before they pick.
    if a.status = 'booked' and a.starts_at > now() and t !~ '\m(cancel|book|nails?|groom|bath|how much|price)\M' and not private.text_worry(t) then
      wh := private.text_when(t);
      if t ~ '\m(week after|week following|following week)\M' and not wh ?| array['days', 'from'] and not wh ? 'bad' then
        wh := wh || jsonb_build_object('from', date_trunc('week', private.local_date(a.starts_at))::date + 7, 'n', 6);
      end if;
      if wh ?| array['days', 'from'] or t ~ '\m(move|reschedule|different|another|other|later|earlier)\M' and not wh ? 'bad' then
        return private.move_offer(c, p_phone, a.id, (s.data ->> 'told')::timestamptz, wh);
      end if;
    end if;
  end if;

  -- Asking to cancel. Not: "any cancellations?", "is there a fee if I cancel?", "don't cancel", "cancel all" (their page does that).
  if t !~ '(\m(cancel|cancle|cancell)\M|\m(can''?t|cannot|can not|won''?t be able to|unable to) make (it|my|our|the|his|her|their)\M)' then return false; end if;
  if t ~ '\m(don''?t|do not|not|never|didn''?t|if|fee|fees|policy|charge|charged|how (much|late|do)|cancel texts?|all|everything|every)\M' then return false; end if;
  -- Health or behaviour worries always go to a person (same words as the helper).
  if t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|cut (him|her|them|it|his|her|their|my)self|nick|injur|hurt|limp|rash|infection|itch|scratch|lump|bite|bitten|bit (him|her|me|someone|my|a)|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)' then return false; end if;

  day := private.parse_day(t);
  select p.id into named from public.pets p
   where p.client_id = c.id and p.merged_into is null
     and exists (select 1 from regexp_split_to_table(regexp_replace(lower(p.name), '^test\s+', ''), '\s*&\s*') w
                  where w <> '' and t ~ ('\m' || regexp_replace(w, '([^a-z0-9 ])', '\\\1', 'g') || '\M'))
   order by length(p.name) desc limit 1;
  for r in select ap.id, ap.starts_at, (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = ap.id) pets
             from public.appointments ap
            where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()
              and (day is null or private.local_date(ap.starts_at) = day)
              and (named is null or exists (select 1 from public.appointment_items i where i.appointment_id = ap.id and i.pet_id = named))
            order by ap.starts_at limit 3 loop
    n := n + 1; ids := ids || r.id;
    opt := opt || (coalesce(r.pets, 'the visit') || ' on ' || private.say_time(r.starts_at));
  end loop;
  if n = 0 then
    -- Nothing booked at all: say so. Something booked that doesn't match, or a request still waiting: the usual replies.
    if exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()) then return false; end if;
    return private.helper_reply('no_appt', c, p_phone, jsonb_build_object('pet', coalesce((select name from public.pets where id = named), 'my pet'))) is not null;
  elsif n = 1 then
    return private.cancel_ask(c, p_phone, ids[1], p_at);
  end if;
  opts := private.or_list(opt);
  if private.helper_reply('cancel_which', c, p_phone, jsonb_build_object('options', opts)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'cancel_which', jsonb_build_object('appts', to_jsonb(ids), 'told', p_at, 'options', opts), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'cancel_which', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

-- X on a reminder (what clients have always sent): never a silent "not coming". It names the visit and asks, or moves it.
create or replace function private.text_x(c public.clients, p_phone text, t text, p_at timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare rest text := btrim(regexp_replace(t, '^(sorry[,. ]+)?(reply )?x\M', ''), ' .,!-:'); pets uuid[]; appt uuid; w jsonb;
begin
  if not (t ~ '^(sorry[,. ]+)?(reply )?x(\M|$)' or t ~ '\m(meant|supposed|hit|press|pressed|reply|replied)\M.{0,20}\mx\M') then return false; end if;
  if private.text_worry(t) then return false; end if;   -- a person answers
  if t !~ '^(sorry[,. ]+)?(reply )?x(\M|$)' then rest := ''; end if;
  pets := private.text_pets(c.id, rest);
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.status = 'booked' and a.starts_at > now()
     and (cardinality(pets) = 0 or exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = any (pets)))
   order by a.starts_at limit 1;
  if appt is null then return false; end if;
  if rest ~ '\m(all|everything|every|future|further)\M' then return private.helper_reply('handoff', c, p_phone) is not null; end if;
  w := private.text_when(rest);
  if w ? 'bad' then w := '{}'; end if;
  if rest ~ '\m(week after|week following|following week)\M' and not w ?| array['days', 'from'] then
    select w || jsonb_build_object('from', date_trunc('week', private.local_date(a.starts_at))::date + 7, 'n', 6) into w from public.appointments a where a.id = appt;
  end if;
  if rest ~ '\m(another|other|different|later|earlier|new) (time|day|date|one|spot)\M|\m(move|push|change|reschedul\w*|re-schedul\w*|switch|bump|rebook)\M'
     and rest !~ '\m(i|we)(''ll| will) (call|text|reschedule|rebook|let you know|be in touch)\M' then
    -- "Is there another time next week?" / "Can we push it to the 11th?"
    if not (w ?| array['days', 'from']) then w := '{}'; end if;
    return private.move_offer(c, p_phone, appt, p_at, w) or private.helper_reply('handoff', c, p_phone) is not null;
  end if;
  return private.cancel_ask(c, p_phone, appt, p_at) or private.helper_reply('handoff', c, p_phone) is not null;
end;
$function$;

-- A cancel question nobody answered: the visit is still booked, so Shauntra and Ellice hear about it (once).
create or replace function private.pawdrey_followups()
returns integer language plpgsql security definer set search_path to '' as $function$
declare r record; n int := 0;
begin
  for r in select z.phone, z.kind, cl.first_name, cl.last_name, a.starts_at,
                  (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id) pets
             from public.text_sessions z join public.clients cl on cl.id = z.client_id
             join public.appointments a on a.id = coalesce(z.data ->> 'appt', z.data -> 'appts' ->> 0)::uuid
            where z.kind in ('cancel', 'cancel_which') and z.updated_at < now() - interval '3 hours' and a.status = 'booked' and a.starts_at > now()
            for update of z skip locked loop
    insert into public.staff_notes (author_id, to_id, body, urgent)
    values (null, null, left('Asked to cancel but didn''t answer Pawdrey: ' || btrim(r.first_name || ' ' || coalesce(r.last_name, '')) || ' · ' || coalesce(r.pets, 'pet') || ' · '
      || private.say_time(r.starts_at) || case when r.kind = 'cancel_which' then ' (or another visit)' else '' end || '. Still booked: please check with them.', 500), r.starts_at < now() + interval '48 hours');
    delete from public.text_sessions where phone = r.phone;
    n := n + 1;
  end loop;
  return n;
end;
$function$;
revoke all on function private.pawdrey_followups() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'pawdrey-followups';
    perform cron.schedule('pawdrey-followups', '*/15 * * * *', 'select private.pawdrey_followups();');
  end if;
end $$;

-- 6. A pet who has died: one short line, both groomers told, and automatic texts to that family wait until staff tick the note done.
alter table public.clients add column if not exists loss_note_id uuid references public.staff_notes (id) on delete set null;

create or replace function private.text_loss_told(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare note uuid;
begin
  if exists (select 1 from public.clients x join public.staff_notes n on n.id = x.loss_note_id where x.id = c.id and not n.done) then return true; end if;   -- already told: stay quiet
  if private.helper_reply('loss', c, p_phone) is null then return false; end if;
  insert into public.staff_notes (author_id, to_id, body, urgent)
  values (null, null, left('💔 ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' texted: "' || left(p_body, 200)
    || '" Please reply yourselves and look at their booked visits. Automatic texts to them are paused until this note is ticked done.', 500), true)
  returning id into note;
  update public.clients set loss_note_id = note where id = c.id;
  update public.messages set status = 'cancelled', error = 'Paused: they told us a pet has died'
   where client_id = c.id and direction = 'outgoing' and status = 'queued' and private.pauses_for_loss(template) and template <> 'helper_loss';
  delete from public.text_sessions where phone = p_phone;
  return true;
end;
$function$;

-- The texts the system starts or answers by itself. Never the ones staff send or that a visit needs (ready, closed, cancelled...).
create or replace function private.pauses_for_loss(p_template text)
returns boolean language sql immutable set search_path to '' as $function$
  select coalesce(p_template like 'helper\_%' or p_template like 'year\_%' or p_template like 'prefs\_%' or p_template like 'care\_%'
    or p_template in ('reminder_3day', 'reminder_1hr', 'due_visit', 'vip_birthday', 'earlier', 'busy', 'after_hours', 'passed', 'unclear', 'change', 'confirmed'), false)
$function$;

create or replace function private.pause_for_loss()
returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  if new.direction = 'outgoing' and new.status = 'queued' and new.client_id is not null and private.pauses_for_loss(new.template)
     and exists (select 1 from public.clients c join public.staff_notes n on n.id = c.loss_note_id where c.id = new.client_id and not n.done) then
    new.status := 'skipped'; new.error := 'Paused: they told us a pet has died (tick the note done to start again)';
  end if;
  return new;
end;
$function$;
revoke all on function private.pause_for_loss() from public, anon, authenticated;
drop trigger if exists messages_pause_for_loss on public.messages;
create trigger messages_pause_for_loss before insert on public.messages for each row execute function private.pause_for_loss();

-- 7. The helper ----------------------------------------------------------------------------------------------------------

create or replace function private.text_helper_core(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; pets uuid[]; npets int; petname text; petlist text; a public.appointments; g text;
        kind text; w jsonb; k int; follow boolean; named boolean; est text; x uuid; price numeric; want text; declined boolean := false;
begin
  select * into s from public.text_sessions where phone = p_phone and updated_at > now() - interval '3 hours';

  -- "HUMAN" anywhere in the text (or asking for a person) pauses the helper for a day
  if t ~ '^(hi |hey |hello )?(ellice|shauntra)( (and|or) (ellice|shauntra))?( please)?[?.! ]*$' or t ~ '\mis (ellice|shauntra) (in|there|here|around|available|free|working)\M'
     or t ~ '^(human|person|real person|staff)[.! ]*$' or t ~ '\mhuman\M' or t ~ '\m(talk|speak|chat) (to|with) (a |someone|somebody|a real|ellice|shauntra|a person|a human)' then
    insert into public.text_sessions (phone, client_id, kind, updated_at) values (p_phone, c.id, 'human', now() + interval '21 hours')
    on conflict (phone) do update set kind = 'human', updated_at = now() + interval '21 hours';
    perform private.helper_reply('human', c, p_phone, '{}'::jsonb, false);
    return true;
  end if;

  -- Picking one of the times we just offered (before "ok" and "perfect" are taken as a thank-you)
  if s.kind = 'offer' and s.client_id = c.id then
    k := private.text_pick(t, s.data -> 'times');
    if k is not null then
      perform private.helper_book(c, p_phone, s, k);
      return true;
    end if;
    if s.data ? 'options'
       and t ~ '^(yes|yep|yeah|yup|sure|ok|okay|perfect|sounds good|great|that works|works for me|book it|yes please|\d{1,2})[ .!👍]*$' then
      perform private.helper_reply('which_time', c, p_phone, jsonb_build_object('options', s.data ->> 'options'));
      return true;
    end if;
  end if;

  -- Thanks / ok: no reply needed
  if t ~ '^(ok|okay|great|perfect|awesome|amazing|yay)?[,.! ]*(thanks|thank you|thx|ty)( so much| very much| a lot| again| both| ladies)?[.!😊🙂👍❤️💜🙏 ]*$' or t ~ '^(thanks|thank you|thx|ty|ok|okay|k|kk|great|perfect|sounds good|awesome|cool|see you|see ya)[.!😊🙂👍❤️💜 ]*$' or t ~ '^[👍❤️💜😊🙂🙏 ]+$'
     or (t ~ '^((ok|okay|thanks|thank you|great|perfect|awesome)[,.! ]*)*see (you|ya|u)\M' and t !~ '\?') then
    return true;
  end if;

  -- Running late
  if c.id is not null and t ~ '\m(running late|run late|be late|i''?m late|im late|running behind|stuck in traffic|be there in|few min(ute)?s late|bit late|little late|late today|on (my|our) way)' then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status = 'booked'
       and ap.starts_at between now() - interval '2 hours' and now() + interval '3 hours' order by ap.starts_at limit 1;
    if a.id is not null then
      insert into public.staff_notes (author_id, to_id, body, urgent)
      select null, z.staff_id, left('🚗 ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' texted: "' || left(p_body, 200) || '" (booked ' ||
             lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))) || ')', 500), false
        from public.appointment_staff z where z.appointment_id = a.id;
      perform private.helper_reply('late', c, p_phone);
      return true;
    end if;
    return false;
  end if;

  -- Health or behaviour worries always go to a person
  if t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|cut (him|her|them|it|his|her|their|my)self|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|bit (him|her|me|someone|my|a)|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)' then
    -- A person answers; the client is pointed to their vet in case it's urgent (no advice, no diagnosing).
    perform private.helper_reply('health', c, p_phone, '{}'::jsonb, false);
    return true;
  end if;

  kind := private.text_kind(t);
  w := private.text_when(t);
  if c.id is not null then pets := private.text_pets(c.id, t); end if;
  named := coalesce(cardinality(pets), 0) > 0;

  -- Facts anyone can ask (new numbers too)
  if t ~ '^(your |what |ur )?(hours|open hours|opening hours)\??[.!?]*$' or (t ~ '\m(what (are )?(your )?hours|are you open|when do you (open|close)|what time do you (open|close)|open (on|today|tomorrow|saturday|sunday))'
       and not (c.id is not null and (named or kind is not null or t ~ '\m(anything|something|spots?|times?|slots?|have|got) open\M'))) then
    perform private.helper_reply('hours', c, p_phone); return true;
  end if;
  if t ~ '\m(where are you|your address|the address|located|location|directions|parking|where is the (salon|shop))' then
    perform private.helper_reply('address', c, p_phone); return true;
  end if;
  if t ~ '\m(how (can|do|should) i pay|do you (take|accept)|e-?transfer|payment)' then
    perform private.helper_reply('payment', c, p_phone); return true;
  end if;
  if t ~ '\mdo you (do|groom|take|see) cats\M' or (t ~ '\mcat groom' and not (c.id is not null and w <> '{}')) then
    perform private.helper_reply('cats', c, p_phone); return true;
  end if;
  if c.id is null then return false; end if;

  -- Their pets
  select count(*), string_agg(p.name, ', ' order by p.name) into npets, petlist
    from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  if not named and npets = 1 then
    select array[p.id] into pets from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  end if;

  -- Is my pet ready? / how's it going?
  -- (Not when they name another day: "can I come tomorrow?" is a booking question.)
  if t ~ '\m(ready|done yet|finished|how is (she|he|it|my)|how''?s (she|he|it|my)|how are (they|we)|can i (come|pick)|pick (him|her|them|up)|pickup)'
     and coalesce(private.parse_day(t), (now() at time zone 'America/Toronto')::date) = (now() at time zone 'America/Toronto')::date
     and not (t ~ '\mcan i come\M' and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked'
              and (ap.starts_at at time zone 'America/Toronto')::date = (now() at time zone 'America/Toronto')::date)) then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'done')
       and (ap.starts_at at time zone 'America/Toronto')::date = (now() at time zone 'America/Toronto')::date and ap.starts_at <= now() + interval '30 minutes'
     order by ap.starts_at desc limit 1;
    if a.id is not null and a.status = 'booked' then
      select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
      perform private.helper_reply('in_care', c, p_phone, jsonb_build_object('pet', petname,
        'end', lower(trim(to_char(a.ends_at at time zone 'America/Toronto', 'FMHH12:MI AM')))));
      return true;
    end if;
    return false;   -- done / unclear: a person answers
  end if;

  -- When is my appointment? (the named pet's, when they name one)
  if t ~ '^(so )?what time( is it| (is|are) (it|we|that)( on)?)?( tomorrow| today| again| (on )?(mon|tues|wednes|thurs|fri|satur|sun)day)?[?.! ]*$' or t ~ '\m(when is my|when''?s my|when is (his|her|their)|what time is my|what time.{0,20}(appointment|appt)|my next|next (appointment|appt|visit|groom)|do i have an? (appointment|appt)|am i booked|are we (still )?(on|good|booked)|still (on|booked|good) for|what day (is|am))' then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()
       and (not named or exists (select 1 from public.appointment_items i where i.appointment_id = ap.id and i.pet_id = any (pets)))
     order by ap.starts_at limit 1;
    select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
    if a.id is not null and a.status = 'requested' then
      perform private.helper_reply('pending_appt', c, p_phone, jsonb_build_object('pet', petname,
        'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')),
        'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM')))));
    elsif a.id is null then
      x := pets[1];
      select p.name into petname from public.pets p where p.id = x;
      perform private.helper_reply('no_appt', c, p_phone, jsonb_build_object('pet', coalesce(petname, 'your pet')));
    else
      select string_agg(distinct st.display_name, ' & ') into g from public.appointment_staff z join public.staff st on st.id = z.staff_id where z.appointment_id = a.id;
      perform private.helper_reply('next_appt', c, p_phone, jsonb_build_object('pet', petname,
        'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')),
        'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))), 'groomer', coalesce(g, 'us')));
    end if;
    return true;
  end if;

  -- A question we asked them a moment ago: what they said then still counts.
  follow := s.kind in ('offer', 'which_pet', 'ask_day') and s.client_id = c.id;

  -- How much?
  want := case when t ~ '\m(how much|prices?|cost|charge|what do you charge|rates?)\M' then 'price' when follow and s.kind = 'which_pet' and named then s.data ->> 'want' end;
  if want = 'price' then
    if follow and kind is null then kind := s.data ->> 'kind'; end if;
    if follow and not named and s.data ? 'pets' then select array_agg(v::uuid) into pets from jsonb_array_elements_text(s.data -> 'pets') v; end if;
    if npets = 0 then return false; end if;
    if coalesce(cardinality(pets), 0) = 0 then
      insert into public.text_sessions (phone, client_id, kind, data, updated_at)
      values (p_phone, c.id, 'which_pet', jsonb_strip_nulls(jsonb_build_object('want', 'price', 'kind', kind)), now())
      on conflict (phone) do update set client_id = excluded.client_id, kind = 'which_pet', data = excluded.data, updated_at = now();
      perform private.helper_reply('which_pet', c, p_phone, jsonb_build_object('petlist', petlist));
      return true;
    end if;
    if cardinality(pets) > 1 then
      -- Several pets: only when each one has a sure price; otherwise a person answers.
      foreach x in array pets loop
        if kind = 'other' or private.estimate_held(x) or private.service_price(x, private.text_kind_service(x, kind), private.local_date(now()), private.days_late_for(x, private.local_date(now()))) is null then return false; end if;
      end loop;
      if follow and s.kind = 'which_pet' then delete from public.text_sessions where phone = p_phone; end if;
      foreach x in array pets loop perform private.text_price(c, p_phone, x, kind); end loop;
      return true;
    end if;
    if follow and s.kind = 'which_pet' then delete from public.text_sessions where phone = p_phone; end if;
    return private.text_price(c, p_phone, pets[1], kind);
  end if;

  -- Moving a visit: their page shows the times and any fee. Never read as a new booking.
  if t ~ '\m(move|moving|reschedule|re-schedule|rebook|switch|change|push|bump)\M' and s.kind is distinct from 'offer' and s.kind is distinct from 'ask_day'
     and (named or w <> '{}' or t ~ '\m(reschedule|re-schedule|appointment|appointments|visit|time|day|it)\M') and t !~ '\m(number|address|email|e-mail|card|name|food)\M' then
    if t ~ '\mrebook\M' and t !~ '\m(move|change|switch)\M' and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()) then
      null;   -- nothing booked: "rebook" means a new visit
    else
      return private.queue_reply('change', c.id, p_phone, null, interval '1 hour') is not null;
    end if;
  end if;

  -- "Mochi was so happy after her groom Thursday, thank you": kind words, not a booking.
  if t !~ '\?' and t ~ '\m(was|were|looks?|looked|smells?|loved?|loves|did (a|an|such|so))\M'
     and t !~ '\m(can|could|book|need|needs|want|wants|wondering|open|openings?|available|fit|squeeze|get|due|like to|would)\M' then return false; end if;

  if w ? 'bad' or t ~ '\m(can''?t|cannot|cant|won''?t|unable)\M' then return false; end if;   -- "I can't do Thursday": a person answers

  -- Booking: which pet, which service, which day, in whatever order they tell us.
  if follow and t ~ '^(no thanks|no thank you|never ?mind|not now|no,? (that''?s|thats) (ok|okay|fine|all))[ .!]*$' then
    delete from public.text_sessions where phone = p_phone;
    return true;   -- nothing more to ask
  end if;
  if follow and s.kind = 'offer' and t ~ '^(no|nope|none|neither)( thanks| thank you| of (those|these|them))?( work| works)?( for (me|us))?[ .!]*$' then
    w := '{}'; declined := true;
  elsif not (t ~ '\m(can you (see|take|fit|squeeze|get|do|groom|book)|could you (see|take|fit|squeeze|do)|do you have (any )?(room|space|openings?|availability|spots?|time)|any (openings?|availability|spots?|room|space|times?)|available|availability|openings?|book|rebook|appointment|come in|coming in|bring (him|her|them|my)|can (i|we) (come|bring|book|get|drop)|drop (him|her|them) off)'
          or ((w ?| array['days', 'from']) and t ~ '\m(come|coming|bring|drop|see|fit|squeeze|spots?|space|room|openings?|open|free|groom|grooming|nails?|bath|trim|haircut|tidy|in)\M')
          or (kind is not null and (w ?| array['days', 'from'] or t ~ '\m(need|needs|want|wants|like|due|get|schedule|looking|please|do)\M'))
          or (follow and (named or kind is not null or w <> '{}' or t ~ '\m(week after|following week)\M'))) then
    return false;
  end if;
  if npets = 0 then return false; end if;
  if follow then
    -- "Biscuit too": as well as the pet we were talking about.
    if named and s.data ? 'pets' and t ~ '\m(too|also|as well|add)\M' then
      select array_agg(v order by n) into pets from (select v, min(n) n from (
        select v::uuid v, n from jsonb_array_elements_text(s.data -> 'pets') with ordinality z(v, n)
        union all select v, n + 100 from unnest(pets) with ordinality y(v, n)) q group by v) q2;
    end if;
    -- "What about the week after?": the week after the one we were talking about.
    if t ~ '\m(the )?(week after|following week)\M' and t !~ '\mafter next\M' and coalesce(s.data -> 'when' ->> 'from', s.data -> 'when' -> 'days' ->> 0) is not null then
      w := (w - array['days', 'from', 'n', 'target', 'soon']::text[]) || jsonb_build_object('from', date_trunc('week', coalesce(s.data -> 'when' ->> 'from', s.data -> 'when' -> 'days' ->> 0)::date)::date + 7, 'n', 6);
    end if;
    kind := coalesce(kind, s.data ->> 'kind');
    if not named and s.data ? 'pets' then select array_agg(v::uuid order by n) into pets from jsonb_array_elements_text(s.data -> 'pets') with ordinality z(v, n); end if;
    -- A new day keeps their hours; new hours keep their day.
    if s.data ? 'when' and not declined then
      if not w ?| array['days', 'from'] then w := (s.data -> 'when') - array['after', 'before', 'near', 'nearHour']::text[] || w; end if;
      if not w ?| array['after', 'before', 'near'] then w := w || jsonb_strip_nulls(jsonb_build_object('after', s.data -> 'when' -> 'after', 'before', s.data -> 'when' -> 'before', 'near', s.data -> 'when' -> 'near')); end if;
    end if;
  end if;
  -- "Nails for one and a groom for the other": a person sorts that out.
  if cardinality(pets) > 1 and named and t ~ '\m(nails?|claws?)\M' and t ~ '\m(groom(ing|s)?|hair ?cuts?|full service|bath(s)?)\M' then kind := 'other'; end if;
  if kind = 'other' then   -- matting, teeth, glands...: never offered as something else
    perform private.helper_reply('handoff', c, p_phone);
    return true;
  end if;
  if coalesce(cardinality(pets), 0) = 0 then
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (p_phone, c.id, 'which_pet', jsonb_strip_nulls(jsonb_build_object('kind', kind, 'when', w)), now())
    on conflict (phone) do update set client_id = excluded.client_id, kind = 'which_pet', data = excluded.data, updated_at = now();
    perform private.helper_reply('which_pet', c, p_phone, jsonb_build_object('petlist', petlist));
    return true;
  end if;
  if not w ?| array['days', 'from'] then
    -- Nails for one pet, cut for another, or a service we can't be sure of: helper_offer sorts that out once there's a day.
    select string_agg(p.name, ' & ' order by array_position(pets, p.id)), min(private.service_say(private.text_kind_service(p.id, kind)))
      into petname, g from public.pets p where p.id = any (pets);
    if (select count(distinct private.service_say(private.text_kind_service(p.id, kind))) from public.pets p where p.id = any (pets)) > 1 then g := 'visit'; end if;
    foreach x in array pets loop if private.text_kind_service(x, kind) is null or not private.client_ready(c) then g := null; end if; end loop;
    if g is null then
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
      return true;
    end if;
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (p_phone, c.id, 'ask_day', jsonb_strip_nulls(jsonb_build_object('pets', to_jsonb(pets), 'kind', kind, 'when', w, 'est', case when follow and s.data -> 'pets' = to_jsonb(pets) and s.data ->> 'kind' is not distinct from kind then s.data -> 'est' end)), now())
    on conflict (phone) do update set client_id = excluded.client_id, kind = 'ask_day', data = excluded.data, updated_at = now();
    perform private.helper_reply('ask_day', c, p_phone, jsonb_build_object('pet', petname, 'service', g,
      'hint', case when private.just_said(p_phone, 'You can say') then '' else ' You can say "Thursday after 2" or "your next opening".' end,
      'other', case when kind is null and not private.just_said(p_phone, 'something different') then ' If you''d like something different, like just a nail trim, tell me that too.' else '' end));
    return true;
  end if;
  perform private.helper_offer(c, p_phone, pets, kind, w);
  return true;
end;
$function$;

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; q text; ok boolean; bad text; site text := coalesce(private.texting() ->> 'site', 'https://app.crzy4k9s.ca/');
        hello text := '^(hi|hello|hey|hi there|hey there|hello there|hi again|good (morning|afternoon|evening))( (ladies|pawdrey|ellice|shauntra|guys))?[.!?👋 ]*$';
begin
  if c.id is not null then
    select * into s from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours';
    -- Which pet? "All of them" is every pet; a number can't be a pet, so we ask again.
    if s.kind = 'which_pet' and t ~ '^(both|all|all (of them|\d|three|four)|everyone)( please)?[ .!]*$' then
      perform private.text_ask(p_phone, c.id, 'which_pet', s.data || jsonb_build_object('pets', to_jsonb(private.pet_list(c.id))));
      return private.text_helper_core(c, p_phone, case when s.data ->> 'want' = 'price' then 'how much' else 'book' end);
    elsif s.kind = 'which_pet' and t ~ '^\d{1,2}[ .!)]*$' then
      return private.helper_reply('which_pet', c, p_phone) is not null;
    end if;
    -- "Menu", or another "hi" soon after we introduced ourselves
    if t ~ '^(menu|main menu|options|start over|help)[.!? ]*$'
       or (t ~ hello and s.kind is distinct from 'staff' and exists (select 1 from public.messages m where m.phone = p_phone and m.status not in ('cancelled', 'skipped', 'draft')
             and (m.template in ('busy', 'after_hours') or m.template like 'helper\_%') and m.created_at > now() - interval '3 hours')) then
      delete from public.text_sessions z where z.phone = p_phone and z.kind not in ('human', 'staff');
      return private.helper_reply('menu', c, p_phone) is not null;
    end if;
    -- "Can you call me?"
    if t ~ '\m(call|phone|ring) me\M|\mgive (me|us) a (call|ring)\M|\mcall (me |us )?back\M' and t !~ '\m(don''?t|do not|no need|didn''?t)\M' and t !~ '\mhuman\M' and not private.text_worry(t) then
      return private.helper_reply('call_me', c, p_phone) is not null;
    end if;
  end if;

  q := private.text_question(t);
  if q is not null and private.helper_text(q) is not null then
    return private.helper_reply(q, c, p_phone, jsonb_build_object('post', site || '?post=' || substr(q, 5))) is not null;
  end if;

  begin
    ok := private.text_helper_core(c, p_phone, p_body);
  exception when others then
    ok := false; bad := left(sqlerrm, 300);   -- never lose a message: it goes to the list below and to a person
  end;
  if ok then return true; end if;
  -- Kind words: thank them, nothing to sort out. Anything that might be a complaint, a question or a request goes to a person.
  if c.id is not null and bad is null and s.kind is distinct from 'staff' and t !~ '\?|\d' and not private.text_worry(t)
     and t !~ '\m(but|not|n''t|didn''?t|unhappy|disappoint\w*|upset|wrong|short|uneven|book|need|needs|want|wants|can|could|would|cancel|move|late|if|when|instead|too|refund|money)\M'
     and t ~ '\m(merry christmas|happy (new year|holidays?|easter|thanksgiving|birthday|valentine\w*|mother''?s day)|(you|you''?re|you are|you guys are|you both are) (the best|amazing|awesome|wonderful|great)|great job|(looks?|looked|smells?) (so |absolutely |really |just |very )?(great|amazing|beautiful|good|fantastic|cute|adorable|handsome|gorgeous|lovely|wonderful)|(love|loves|loved) (her|his|the|their|it|how)|so happy)\M' then
    return private.helper_reply('kind', c, p_phone) is not null;
  end if;
  -- Not understood: on the staff list, unless it's only a hello or a yes/no, or Shauntra or Ellice are already talking with them.
  if (bad is not null or (t ~ '[a-z]{3}' and t !~ hello and t !~ '^(yes|no|nope|yep|yeah|confirm(ed)?)[.! ]*$'
       and not exists (select 1 from public.text_sessions z where z.phone = p_phone and z.kind in ('staff', 'human') and z.updated_at > now() - interval '3 hours'))) then
    insert into public.helper_missed (message_id, problem)
    select m.id, bad from public.messages m where m.phone = p_phone and m.direction = 'incoming' and m.body = p_body order by m.created_at desc limit 1
    on conflict (message_id) do nothing;
  end if;
  return false;
end;
$function$;

-- The numbered menus are gone.
drop function if exists private.ask_pet(public.clients, text, text);
drop function if exists private.ask_service(public.clients, text, uuid[], text);
drop function if exists private.pet_menu(uuid);
drop function if exists private.pick_words(integer);
drop function if exists private.text_number(text);

-- 8. Incoming texts: a pet who died, C and X come first ------------------------------------------------------------------

create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text; t text; rest text; cre text;
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select * into c from public.clients
   where v_phone is not null
     and (private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone))
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;
  via_alt := c.id is not null and private.e164(c.phone) is distinct from v_phone;
  -- Someone picking up for a client today: their reply goes to Shauntra and Ellice, nothing automatic.
  if c.id is null and v_phone is not null then
    select cl.* into c from public.messages m join public.clients cl on cl.id = m.client_id
     where m.phone = v_phone and m.template = 'ready_pickup' and m.created_at > now() - interval '3 days'
     order by m.created_at desc limit 1;
    pickup := c.id is not null;
  end if;
  cid := c.id;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;
  if pickup then return new_id; end if;
  -- STOP from the second number only stops texts to that number.
  if via_alt and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_alt_on = false where id = cid;
    update public.messages set status = 'cancelled', error = 'Second number replied STOP' where phone = v_phone and status = 'queued';
    return new_id;
  end if;
  -- A "texts only" second number: their replies come to Shauntra and Ellice, nothing automatic.
  if via_alt and coalesce(c.text_alt_access, 'full') = 'texts_only' then return new_id; end if;

  if cid is not null and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
    return new_id;
  elsif cid is not null and word in ('START', 'UNSTOP') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null;
    return new_id;
  end if;
  if c.text_stopped_at is not null then return new_id; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return new_id; end if;
  -- A phone "reaction" (e.g. 'Liked "…"', '👍 to "…"'): saved for us to see, no automatic reply.
  -- Except ❓ (a question): on their own text, we answer that text; on ours, they get a short "passed along".
  rx := btrim(regexp_replace(coalesce(p_body, ''), '[\u200B-\u200D\u2060\uFEFF]', '', 'g'));
  if rx ~* '^(\S{1,8}\s+to|liked|loved|laughed at|emphasi[sz]ed|disliked|questioned|reacted \S{1,8} to)\s+["“”'']' then
    if rx ~ '^(❓|❔|\?)\s+to\s' or rx ~* '^questioned\s' then
      quoted := btrim(coalesce(substring(rx from '["“”'']\s*(.*?)\s*["“”'']\s*$'), ''));
      if quoted <> '' and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'incoming' and m.id <> new_id
                                    and btrim(m.body) = quoted and m.created_at > now() - interval '2 days') then
        p_body := quoted;
        word := upper(quoted);
      else
        if not staffing then perform private.queue_reply('unclear', cid, v_phone, null, interval '3 hours'); end if;
        return new_id;
      end if;
    else
      return new_id;
    end if;
  end if;
  -- Shauntra or Ellice replied in the last 3 hours (Quo app or staff screen): the helper still answers questions
  -- (address, hours, times…), but never adds a text of its own ("hello", "passed along") while they're talking.
  staffing := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours');
  -- The client asked for a person (HUMAN): we've been told; the helper still answers what it can.
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  t := private.text_normalize(p_body);
  if cid is not null then
    begin
      if private.text_loss(t) then handled := private.text_loss_told(c, v_phone, p_body); end if;
      -- X, as clients have always answered a reminder (Dec 30).
      if not handled and not exists (select 1 from public.text_sessions where phone = v_phone and kind in ('offer', 'move_offer') and updated_at > now() - interval '3 hours') then
        handled := private.text_x(c, v_phone, t, least(coalesce(p_at, now()), now()));
      end if;
    exception when others then
      handled := false;   -- never lose a message: the usual replies take over
    end;
    if handled then return new_id; end if;
    -- C with something added: "C thank you!" is a C; "C can I drop him off early?" confirms and passes the question on.
    cre := '^((yes|yep|ok|okay|reply)[,. ]+)*(c|confirm|confirmed|confirming)(?![''a-z])';
    if nxt is not null and (t ~ cre or (t ~ '(^|[ .!])c[.! ]*$' and t !~ '\?' and length(t) < 80))
       and not exists (select 1 from public.text_sessions where phone = v_phone and kind in ('offer', 'move_offer', 'which_pet', 'ask_day') and updated_at > now() - interval '3 hours') then
      rest := btrim(case when t ~ cre then regexp_replace(t, cre, '') else regexp_replace(t, 'c[.! ]*$', '') end, ' .,!-:');
      if private.text_manners(cid, rest) then
        word := 'C';
      elsif rest ~ '\m(cancel|reschedul\w*|re-schedul\w*|can''?t|cannot|won''?t|unable|instead)\M' then
        p_body := rest;   -- not a yes: cancelling or moving, or a person
      elsif not exists (select 1 from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
                         where yc.client_id = cid and d.status in ('publishing', 'published') and yc.confirmed_at is null and yc.released_at is null and yc.visits > 0) then
        if private.helper_reply('confirmed_note', c, v_phone, (select jsonb_build_object('what', case when p_body like '%?%' then 'question' else 'note' end,
             'pet', (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id),
             'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')), 'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))))
             from public.appointments a where a.id = nxt)) is not null then
          update public.care_visits set confirmed_at = coalesce(confirmed_at, now()) where appointment_id = nxt;
          return new_id;
        end if;
      end if;
    end if;
  end if;

  -- Cancelling by text (Ellice, Dec 29): we name the visit and any fee, and only a YES cancels it.
  if cid is not null then
    begin
      handled := private.text_cancel(c, v_phone, p_body, least(coalesce(p_at, now()), now()));
    exception when others then
      handled := false;   -- never lose a message: the usual replies take over
    end;
    if handled then return new_id; end if;
    -- Moving by text (Ellice, Dec 29): any fee is said first, and only their pick (and a YES to a fee) moves it.
    begin
      handled := private.text_move(c, v_phone, p_body, least(coalesce(p_at, now()), now()));
    exception when others then
      handled := false;
    end;
    if handled then return new_id; end if;
  end if;

  -- A new estimate waiting for their OK: YES approves it, NO passes it to us.
  if cid is not null and exists (select 1 from public.estimate_approvals e where e.client_id = cid and e.status = 'pending'
                                   and e.asked_at > now() - interval '2 days') then
    if word ~ '^(YES|Y|OK|OKAY|SURE|APPROVED?|SOUNDS GOOD|👍)[.!]*$' then
      nxt := private.estimate_answer(cid, true, 'Text YES from ' || v_phone);
      perform private.queue_reply('estimate_ok', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    elsif word ~ '^(NO|N|NOPE)[.!]*$' then
      nxt := private.estimate_answer(cid, false, 'Text NO from ' || v_phone);
      perform private.queue_reply('estimate_no', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    end if;
  end if;
  -- A Care Within Reach spot we offered: YES holds it for us to book, NO passes it to the next pet on the list.
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍|NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$' then
    care := private.care_offer_answer(cid, word !~ '^(NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$');
    if care = 'booked' then
      return new_id;   -- the usual "is booked" text follows by itself
    elsif care = 'accepted' then
      perform private.queue_reply('care_offer_yes', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'gone' then
      perform private.queue_reply('care_offer_gone', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'declined' then
      perform private.queue_reply('care_offer_no', cid, v_phone, null, interval '10 minutes');
      return new_id;
    end if;
  end if;
  -- An earlier time we offered: YES moves them if it's still free (they get the "moved" text), otherwise "just taken".
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍)[.!]*$' then
    select * into eo from public.earlier_offers
     where client_id = cid and status = 'offered' and offered_at > now() - interval '2 days'
     order by offered_at desc limit 1;
    if found then
      if not private.earlier_accept(eo.id) then
        perform private.queue_reply('earlier_taken', cid, v_phone, eo.appointment_id, interval '10 minutes');
      end if;
      return new_id;
    end if;
  end if;
  -- Next year's visits (Dec 20, Ellice: "yes to reply c for confirming"): C confirms the published year, with the
  -- usual thank-you text. A visit in the next 14 days is confirmed by the same C, as before.
  if cid is not null and word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍')
     and not exists (select 1 from public.text_sessions where phone = v_phone and kind = 'offer' and updated_at > now() - interval '3 hours')
     and exists (select 1 from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
                  where yc.client_id = cid and d.status in ('publishing', 'published') and yc.confirmed_at is null
                    and yc.released_at is null and yc.visits > 0) then
    update public.schedule_year_clients yc set confirmed_at = now(), confirmed_by = 'client'
      from public.schedule_drafts d
     where d.id = yc.draft_id and d.status in ('publishing', 'published') and yc.client_id = cid
       and yc.confirmed_at is null and yc.released_at is null;
    perform private.queue_reply('year_confirmed', cid, v_phone, null, interval '10 minutes');
    if nxt is not null then perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour'); end if;
    return new_id;
  end if;
  if word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍') and nxt is not null
     and not exists (select 1 from public.text_sessions where phone = v_phone and kind = 'offer' and updated_at > now() - interval '3 hours') then
    perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour');
    return new_id;
  elsif cid is not null and word ~ '^(X|CANCEL|CHANGE|MOVE|RESCHEDULE)( (PLEASE|PLS|IT|MY APPOINTMENT|APPOINTMENT))?[.!]*$' then
    perform private.queue_reply('change', cid, v_phone, null, interval '1 hour');
    return new_id;
  end if;

  begin
    handled := private.text_helper(c, v_phone, p_body);
  exception when others then
    handled := false;   -- the helper must never lose a message
  end;
  if handled then return new_id; end if;
  if staffing then return new_id; end if;   -- they're talking with Shauntra or Ellice: no extra text

  -- Never leave a client hanging: the "hello" once in a while, otherwise a short "passed along" (max every 3 h).
  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif human then
    perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
  elsif t !~ '^(hi|hello|hey|hi there|hey there|hello there|hi again|good (morning|afternoon|evening))( (ladies|pawdrey|ellice|shauntra|guys))?[.!?👋 ]*$' then
    -- Something Pawdrey doesn't know: say so, once in a while; it's on their list and in Texts (Dec 30).
    if exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'outgoing' and m.template = 'helper_unknown' and m.created_at > now() - interval '3 hours') then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    else
      perform private.helper_reply('unknown', c, v_phone);
    end if;
  elsif private.is_open_at(now()) then
    if private.queue_reply('busy', cid, v_phone, null, interval '3 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  else
    if private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  end if;
  return new_id;
end;
$function$;

revoke all on function private.or_list(text[]), private.text_worry(text), private.text_loss(text), private.text_manners(uuid, text), private.expected_price(uuid, uuid),
  private.est_line(uuid[], uuid[], date, numeric), private.pick_visit(public.clients, text, jsonb), private.just_said(text, text, interval), private.text_x(public.clients, text, text, timestamptz),
  private.text_loss_told(public.clients, text, text), private.pauses_for_loss(text) from public;

-- 9. The wording (approved by Ellice, Dec 30) ----------------------------------------------------------------------------

update public.app_settings set value = (value - array['menu_change', 'which_service', 'other_service']) || jsonb_build_object(
  'footer', ' - {helper} (still learning, may make mistakes). Ask for Shauntra or Ellice anytime and they''ll reply as soon as they can.',
  'footer_note', ' - {helper} (still learning, may make mistakes).',
  'menu', '{hi}What can I help with?',
  'which_pet', '{sure}Is this for {petlist}?',
  'ask_day', '{sure}Which day works for {pet}''s {service}?{hint}{other}',
  'times', '{hi}On {day}, I have {options}{for}.{est} {ask}{another}',
  'times_soon', '{hi}I have {options}{for}.{est} {ask}{another}',
  'times_next', '{hi}{next}{for} {are} {options}.{est} {ask}{another}',
  'times_other', '{hi}Sorry, nothing is open {dayw}{for}. The closest I have is {options}.{est} {ask}{another}',
  'times_window', '{hi}Sorry, nothing is open at that time {dayw}{for}. The closest I have is {options}.{est} {ask}{another}',
  'taken', 'Sorry, that time was just taken. The closest I have is {options}.{est} {ask}',
  'which_time', 'Just to be sure, did you mean {options}?',
  'no_times', '{hi}I couldn''t find an opening for {pet} around then, so I''ve passed this to Shauntra and Ellice. They''ll reply as soon as they can.',
  'booked', 'You''re booked! {pet}''s {service} is {day} at {time} with {groomer}.{est} Need a change? {link}',
  'requested', 'Got it! I''ve requested {pet}''s {service} on {day} at {time}. We''ll confirm as soon as we can.',
  'needs_details', '{hi}To book {pet} by text, we need a few more details first: {link}',
  'price', '{hi}{pet}''s {service} estimate is {price} + HST if {pet} comes in by {by}; catch-up pricing after that. Estimates are subject to change based on condition.',
  'price_late', '{hi}{pet}''s {service} estimate is {price} + HST, including {timing} pricing since it''s been a while. Estimates are subject to change based on condition.',
  'price_plain', '{hi}{pet}''s {service} estimate is {price} + HST. Estimates are subject to change based on condition.',
  'price_booked', '{hi}{pet}''s estimate for {day} is {price} + HST. Estimates are subject to change based on condition.',
  'price_unknown', '{hi}We''d love to meet {pet} at a complimentary meet & greet to give an estimate. Book one here: {link}',
  'next_appt', '{hi}{pet}''s next appointment is {day} at {time} with {groomer}. Need a change? {link}',
  'pending_appt', '{hi}{pet}''s request for {day} at {time} is waiting to be confirmed. We''ll be in touch as soon as we can.',
  'no_appt', '{hi}Nothing''s booked right now. Tell me a day (e.g. "Can you see {pet} Tuesday?") or see open times: {link}') || jsonb_build_object(
  'in_care', '{hi}{pet} is still with us until about {end}. We''ll text you when {pet}''s ready!',
  'late', 'Thanks for the heads-up{cf}! We''ve told your groomer. Since you told us first, there''s no late fee if you''re here within 20 min. Over 20 min: $20 + HST if we can still fit you in; if we can''t, it''s a late cancellation (50% of the visit + HST). Drive safe!',
  'late_care', 'Thanks for letting us know{cf}! We''ve told your groomer. We''ll still do the visit if the day allows, and if we can''t fit it in, we''ll find you a new time. Drive safe!',
  'health', 'Thanks for letting us know{cf}. I''ve passed this to Shauntra and Ellice. If it''s an emergency, please call your vet or the nearest emergency vet right away.',
  'human', 'Got it{cf}! Shauntra and Ellice will reply as soon as they can. Meanwhile, I can still help with open times, prices, your appointment, hours and address.',
  'handoff', '{hi}I''ve passed this to Shauntra and Ellice, and they''ll reply as soon as they can.',
  'unknown', 'I''m not sure about that one{cf}, so I''ve passed it to Shauntra and Ellice. They''ll reply as soon as they can.',
  'call_me', 'I''ve passed that to Shauntra and Ellice{cf}. They''ll get back to you as soon as they can.',
  'kind', 'Thank you{cf}! I''ll pass that along to Shauntra and Ellice.',
  'loss', 'I''m so sorry{cf}. I''ve passed this to Shauntra and Ellice.',
  'confirmed_note', 'Thanks{cf}! {pet}''s visit {day} at {time} is confirmed. I''ve passed your {what} to Shauntra and Ellice, and they''ll reply as soon as they can.',
  'cancel_free', 'No problem{cf}. {pet} is booked {when}. There''s no fee to cancel. Should I cancel it? Reply YES or NO. If you''d rather move it, just tell me a day.',
  'cancel_nofee', '{hi}{pet} is booked {when}. There''s no further fee to cancel. Reply YES to cancel or NO to keep it.',
  'cancel_fee', '{hi}{pet} is booked {when}. That''s less than {hours} hours'' notice, so a late-cancellation fee of {fee} (HST included) applies. It''s added to your next visit. Reply YES to cancel and accept the fee, or NO to keep it.',
  'cancel_pass', '{hi}{pet} is booked {when}. That''s less than 48 hours'' notice. Your Life Happens Pass covers the {fee} late-cancellation fee, so there''s nothing to pay. Reply YES to cancel and use your pass, or NO to keep it.',
  'cancel_courtesy', '{hi}{pet} is booked {when}. That''s less than 48 hours'' notice, but as a one-time courtesy the {fee} late-cancellation fee is waived. Reply YES to cancel or NO to keep it.',
  'cancel_done', 'Done! {pet}''s visit {when} is cancelled. {fee_line}{price_line}{rebook}',
  'cancel_kept', 'No problem! {pet} is still booked {when}.',
  'cancel_which', '{sure}Which visit do you mean: {options}?',
  'move_which', '{sure}Which visit do you mean: {options}?',
  'move_day', '{sure}{visit}Which day would you like instead? You can also say "your next opening", or "keep it" to leave it as is.',
  'move_times', '{hi}{visit}I have {options}. {ask}, or should I keep it as is?',
  'move_other', '{hi}{visit}Sorry, nothing is open {dayw}. The closest I have is {options}. {ask}, or should I keep it as is?',
  'move_done', 'Done! {pet}''s {service} is now {day} at {time}. {fee_line}Need a change? {link}')
 where key = 'helper_templates';

update public.app_settings set value = value || jsonb_build_object(
  'busy', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re with pets right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" If I can''t help, Shauntra or Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
  'after_hours', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re closed right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" If I can''t help, Shauntra or Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
  'new_number', 'Hi! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. New to us? Start here: {site} Or tell us what you need, and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
  'passed', 'Thanks! I''ve passed this to Shauntra and Ellice, and they''ll reply as soon as they can.',
  'unclear', 'Sorry if that wasn''t clear! I''ve passed it to Shauntra and Ellice, and they''ll reply as soon as they can.')
 where key = 'text_templates';
