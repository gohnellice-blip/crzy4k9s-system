-- The texting helper books what the client asked for (Ellice, Dec 29: "want helper to be able to book appt, i told it who it
-- was for ... much smarter and capable"). Fixed wording and rules only: every price and time still comes from the same
-- functions the website uses, and a visit is only booked after the client picks an offered time.
--
-- Now understood: the service they name (nails, bath, groom...), part of a pet's name, more than one pet, "after 2",
-- "mornings", "next opening", "next week", "in 6 weeks", "the first one" / "2:15 works", and a new day after an offer.
-- Asking to MOVE a visit gets the move link instead of being read as a new booking.

-- 1. What they want ----------------------------------------------------------------------------------------------------

-- The kind of visit named: nails, nails_plus, ebb, bath, groom, meet, usual, other (a person answers) or null (not said).
create or replace function private.text_kind(t text)
returns text language sql immutable set search_path to '' as $function$
  select case
    when t ~ '\m(matt?ed|matting|mats|dematt?ing|teeth|tooth|dental|glands?|anal|de-?shed(ding)?|ozone|spa|fleas?|ticks?|shaved?|photos?|gift cards?)\M' then 'other'
    when t ~ '\m(meet (and|&|n) greet|meet-and-greet)\M' then 'meet'
    when t ~ '\meverything but (the )?bath\M' then 'ebb'
    when t ~ '\m(same (as|thing)|the same|the usual|usual)\M' then 'usual'
    when t ~ '\m(groom(ing|s)?|hair ?cuts?|full service|cut)\M' then 'groom'
    when t ~ '\m(bath(e|s)?|bath and tidy|wash)\M' then 'bath'
    when t ~ '\mnails?\M' and t ~ '\m(ears?|eyes?)\M' then 'nails_plus'
    when t ~ '\m(nails?|claws?)\M' then 'nails'
    when t ~ '\m(ears?|eyes?|paws?|sanitary)\M' then 'other'
    when t ~ '\mtrim\M' then 'groom'
  end
$function$;

-- The menu line for that kind of visit and this pet. Null = we can't be sure (their page asks what's missing).
create or replace function private.text_kind_service(p_pet uuid, p_kind text)
returns uuid language plpgsql stable security definer set search_path to '' as $function$
declare pet public.pets; ids uuid[]; u uuid;
begin
  select * into pet from public.pets where id = p_pet;
  u := private.usual_service(p_pet);
  if coalesce(p_kind, 'usual') = 'usual' then return u; end if;
  if p_kind = 'groom' then
    if exists (select 1 from public.services where id = u and category = 'groom') then return u; end if;
    -- Their last full service here, when the size still fits. Coat type is never guessed.
    select s.id into u from public.appointments a join public.appointment_items i on i.appointment_id = a.id
      join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
     where i.pet_id = p_pet and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult and s.category = 'groom'
       and (i.service_id is not null or exists (select 1 from public.pet_kept_prices k where k.pet_id = p_pet and k.kind = 'groom'))
       and not (pet.weight_lbs is not null and s.max_lbs is not null and pet.weight_lbs > s.max_lbs)
     order by a.starts_at desc limit 1;
    return u;
  end if;
  select array_agg(s.id order by s.max_lbs nulls last, s.sort_order) into ids from public.services s
   where s.active and s.online_bookable and not s.needs_consult and s.species in ('any', pet.species)
     and (pet.weight_lbs is null or s.max_lbs is null or s.max_lbs >= pet.weight_lbs)
     and case p_kind when 'nails' then s.program_family = 'nails' and s.name = 'Nail Trim, single'
                     when 'nails_plus' then s.program_family = 'then_some'
                     when 'ebb' then s.program_family = 'ebb'
                     when 'bath' then s.category = 'bath_tidy'
                     when 'meet' then s.category = 'consult' and s.base_price = 0
                     else false end;
  -- Several sizes and no weight on file: don't guess.
  if pet.weight_lbs is null and cardinality(ids) > 1 then return null; end if;
  return ids[1];
end;
$function$;

-- How we say a service in a text.
create or replace function private.service_say(p_service uuid)
returns text language sql stable security definer set search_path to '' as $function$
  select case when s.category = 'groom' then 'full service visit'
              when s.category = 'bath_tidy' then 'Bath and Tidy'
              when s.program_family = 'nails' then 'nail trim'
              when s.program_family = 'then_some' then 'Nail Trim + (nails, eyes, ears)'
              when s.program_family = 'ebb' then 'Everything but the bath visit'
              when s.name like 'Touch-Up%' then 'Touch-Up Visit'
              when s.name like 'Meet & Greet%' then 'meet & greet'
              when s.category = 'program' then 'Puppies & Kittens 2 visit'
              else s.name end
    from public.services s where s.id = p_service
$function$;

-- 2. Which pets --------------------------------------------------------------------------------------------------------

-- The client's pets named in a text: the whole name, or one part of it when only one pet has it ("Biscuit" for Sir Biscuit).
create or replace function private.text_pets(p_client uuid, t text)
returns uuid[] language plpgsql stable security definer set search_path to '' as $function$
declare r record; found uuid[] := '{}'; n int; rest text := t;
        common text[] := array['test','the','and','sir','miss','mister','lady','lord','baby','little','big','old','boy','girl','day','will','may','can',
          'free','spot','dog','cat','pet','pup','puppy','kitten','kitty','king','queen','prince','princess','for','you','our','her','his','him','not','get',
          'book','time','next','one','now','all','both','nail','nails','bath','trim','groom','please','thanks','hello','good','happy','sunny','morning'];
begin
  -- Whole names first, longest first, so "Bella Rose" isn't also read as "Bella".
  for r in select p.id, btrim(w) as w from public.pets p,
             lateral regexp_split_to_table(regexp_replace(lower(p.name), '^test\s+', ''), '\s*[&/]\s*') w
            where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat') and btrim(w) <> ''
            order by length(w) desc loop
    -- A pet called "Will" or "May" only counts when it isn't just part of the sentence.
    if r.w in ('will', 'may', 'can', 'in', 'free', 'spot', 'next', 'sunny', 'happy', 'day') and rest ~ ('\m(will|may|can|in|free|spot|next|sunny|happy|day)\M (i|you|we|the|a|be|it|for|open)\M') then continue; end if;
    if rest ~ ('\m' || regexp_replace(r.w, '([^a-z0-9 ])', '\\\1', 'g') || '\M') then
      if not r.id = any (found) then found := found || r.id; end if;
      rest := regexp_replace(rest, '\m' || regexp_replace(r.w, '([^a-z0-9 ])', '\\\1', 'g') || '\M', ' ', 'g');
    end if;
  end loop;
  -- Then one word of a longer name, only when a single pet has that word.
  for r in select w, min(id::text)::uuid as id, count(distinct id) as pets from (
             select p.id, regexp_split_to_table(lower(p.name), '[^a-z0-9]+') w from public.pets p
              where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')) x
            where length(w) >= 3 and not (w = any (common)) group by w loop
    if r.pets = 1 and not r.id = any (found) and rest ~ ('\m' || r.w || '\M') then found := found || r.id; end if;
  end loop;
  if cardinality(found) > 0 then return found; end if;
  -- "both", "the cat", "both dogs": only when that can mean one thing.
  select count(*) into n from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  if t ~ '\mboth\M' then
    if n = 2 then return array(select p.id from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat') order by p.name); end if;
  end if;
  -- "the dogs", "my cats", "the boys": all of them, when there are two (more than two: we ask).
  if n = 2 and (t ~ '\m(the|my|our) (pets|animals|boys|girls|kids|babies|pups|puppies|kittens|kitties)\M'
     or (t ~ '\m(the|my|our) dogs\M' and not exists (select 1 from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = 'cat'))
     or (t ~ '\m(the|my|our) cats\M' and not exists (select 1 from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = 'dog'))) then
    return array(select p.id from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat') order by p.name);
  end if;
  foreach r.w in array array['dog', 'cat'] loop
    if (t ~ ('\m(the|my|our) ' || r.w || '\M') and (select count(*) from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = r.w) = 1)
       or (t ~ ('\mboth (the |my |our )?' || r.w || 's\M') and (select count(*) from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = r.w) = 2) then
      return array(select p.id from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = r.w order by p.name);
    end if;
  end loop;
  return '{}';
end;
$function$;

-- 3. When --------------------------------------------------------------------------------------------------------------

-- "2", "2:30", "2pm" as a clock time. No am/pm: 1 to 7 is the afternoon, 8 to 12 as said.
create or replace function private.text_clock(h text, m text, ap text)
returns text language sql immutable set search_path to '' as $function$
  select case when h::int between 1 and 12 and coalesce(nullif(m, ''), '0')::int < 60 then
    to_char(make_time(case when ap like 'p%' and h::int < 12 then h::int + 12 when ap like 'a%' and h::int = 12 then 0
                           when ap like 'a%' or ap like 'p%' then h::int when h::int between 1 and 7 then h::int + 12 else h::int end,
                      coalesce(nullif(m, ''), '0')::int, 0), 'HH24:MI') end
$function$;

-- Days and times named in a text: {days:[...]} or {from, n, target}, plus {after, before, near, nearHour}. {bad:true} = they
-- ruled something out ("not Thursday"), which a person should read.
create or replace function private.text_when(p text)
returns jsonb language plpgsql stable set search_path to '' as $function$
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
  if t ~ '\m(week after next|two weeks from now)\M' then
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

-- Which offered time a reply means: "2", "the first one", "2:15 works", "Friday is good". Null = not a pick.
create or replace function private.text_pick(t text, p_times jsonb)
returns integer language plpgsql stable set search_path to '' as $function$
declare n int := coalesce(jsonb_array_length(p_times), 0); k int; m text[]; w jsonb; hits int[];
        yes text := '(yes|yep|yeah|yup|sure|ok|okay|please|pls|perfect|great|good|works?|book|take|i''?ll take|sounds good|do|fine|thanks|thank you)';
begin
  if n = 0 then return null; end if;
  m := regexp_match(t, '^(?:(?:yes|ok|okay|sure|i''?ll take|let''?s do|can i (?:get|have|do|take)|book|take)[, ]*)?(?:#|no\.? ?|number |option |opt )?([1-3])[ ,]*(?:please|pls|thanks|thank you|thx|works( for (me|us))?|is (good|great|perfect|fine)|good|great|perfect)?[ ,.!)]*(?:please|pls|thanks|thank you|thx)?[ .!)]*$');
  if m is not null then k := m[1]::int; return case when k <= n then k end; end if;
  if t ~ '^(the )?(earlier|earliest)( one| time)?( please| pls| works)?[ .!]*$' then return 1; end if;
  if t ~ '^(the )?(later|latest)( one| time)?( please| pls| works)?[ .!]*$' then return n; end if;
  if length(t) > 60 or t ~ '\m(too|not|can''?t|cant|no|later|earlier|instead|else|but|before|after|none|neither|how|what|when|who|cancel|move|next|don''?t)\M' or t ~ '\?' then return null; end if;
  if t ~ '\m(first|1st)\M' then return 1; end if;
  if t ~ '\m(second|2nd)\M' then return case when n >= 2 then 2 end; end if;
  if t ~ '\m(third|3rd)\M' then return case when n >= 3 then 3 end; end if;
  if t ~ '\mlast\M' then return n; end if;
  if t ~ '\mmiddle\M' then return case when n = 3 then 2 end; end if;
  w := private.text_when(t);
  if w ? 'near' or (w ? 'days' and t ~ ('\m' || yes || '\M')) then
    select array_agg(i::int) into hits from jsonb_array_elements_text(p_times) with ordinality x(v, i)
     where (not w ? 'near' or substr(v, 12, 5) = w ->> 'near' or ((w ->> 'nearHour')::boolean and substr(v, 12, 2) = left(w ->> 'near', 2)))
       and (not w ? 'days' or (w -> 'days') ? left(v, 10));
    return case when cardinality(hits) = 1 then hits[1] end;
  end if;
  if n = 1 and (t ~ ('^' || yes || '([ ,]+(' || yes || '|that|it|one|for|me|us|is))*[ .!]*$') or t ~ '^(that|it) (works|is (good|great|perfect|fine))[ .!]*$' or t ~ '^👍+$') then return 1; end if;
  return null;
end;
$function$;

-- 4. Offering times ----------------------------------------------------------------------------------------------------

-- Open times from p_from for p_days, for one pet or several together, inside the hours they asked for.
create or replace function private.text_times(c public.clients, p_pets uuid[], p_services uuid[], p_from date, p_days integer, w jsonb)
returns text[] language plpgsql stable security definer set search_path to '' as $function$
declare r jsonb; items jsonb; out_ text[]; last_day date := (now() at time zone 'America/Toronto')::date + 60;
begin
  if p_from > last_day then return '{}'; end if;
  if cardinality(p_pets) = 1 then
    r := public.site_available(c.link_code, p_pets[1], p_services[1], p_from, least(p_days, last_day - p_from + 1));
  else
    select jsonb_agg(jsonb_build_object('pet', p, 'service', s) order by i) into items from unnest(p_pets, p_services) with ordinality x(p, s, i);
    r := public.site_household_times(jsonb_build_object('code', c.link_code, 'pets', items, 'from', p_from, 'days', p_days));
  end if;
  if not coalesce((r ->> 'ok')::boolean, false) then return '{}'; end if;
  select array_agg(v order by v) into out_ from jsonb_array_elements(r -> 'days') d, jsonb_array_elements_text(d -> 'times') v
   where (not w ? 'after' or substr(v, 12, 5) >= w ->> 'after') and (not w ? 'before' or substr(v, 12, 5) <= w ->> 'before');
  return coalesce(out_, '{}');
end;
$function$;

-- One time per day (the closest to the time they asked for), up to p_max days.
create or replace function private.text_spread(p_times text[], w jsonb, p_max integer)
returns text[] language sql immutable set search_path to '' as $function$
  select coalesce(array_agg(v order by v), '{}') from (
    select v from (select distinct on (left(v, 10)) v from unnest(p_times) v
                    order by left(v, 10), case when w ? 'near' then abs(extract(epoch from (substr(v, 12, 5)::time - (w ->> 'near')::time))) else 0 end, v) d
     order by case when w ? 'target' then abs(left(v, 10)::date - (w ->> 'target')::date) else 0 end, v limit p_max) z
$function$;

drop function if exists private.helper_offer(public.clients, text, uuid, date, text);

create or replace function private.helper_offer(c public.clients, p_phone text, p_pets uuid[], p_kind text, w jsonb, p_key text default null)
returns void language plpgsql security definer set search_path to '' as $function$
declare names text; svcs uuid[]; say text; est text := ''; total numeric := 0; late int; i int; x uuid; k text; d date; f date; lft int;
        times text[] := '{}'; more text[]; picks text[]; days date[]; one_day boolean := false; opts text := ''; r jsonb; items jsonb; today date := (now() at time zone 'America/Toronto')::date;
        cat text; hold boolean := false; nw jsonb := w - 'after' - 'before'; whenw text;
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

  -- The estimate, when it's certain for every time offered (never a held estimate or Catch-up / Reset pricing).
  for i in 1 .. cardinality(p_pets) loop
    select category into cat from public.services where id = svcs[i];
    d := left(picks[cardinality(picks)], 10)::date;
    late := private.days_late_for(p_pets[i], d);
    if private.estimate_held(p_pets[i]) or (cat in ('groom', 'bath_tidy') and late >= 8 and private.program_pick(p_pets[i], svcs[i], d) is null) then hold := true; end if;
    if private.service_price(p_pets[i], svcs[i], d, late) is distinct from private.service_price(p_pets[i], svcs[i], left(picks[1], 10)::date, private.days_late_for(p_pets[i], left(picks[1], 10)::date)) then hold := true; end if;
    total := total + coalesce(private.service_price(p_pets[i], svcs[i], d, late), 0);
  end loop;
  if not hold and total > 0 then est := ' (estimate ' || private.money_text(total) || ' + HST' || case when cardinality(p_pets) > 1 then ' in total' else '' end || ')'; end if;

  for i in 1 .. cardinality(picks) loop
    opts := opts || case when i > 1 then ', ' else '' end || i || ') ' ||
            case when one_day then lower(trim(to_char(picks[i]::timestamp, 'FMHH12:MI AM'))) else private.say_time(picks[i]::timestamp at time zone 'America/Toronto') end;
  end loop;
  whenw := case when cardinality(days) = 1 then trim(to_char(days[1], 'FMDay, FMMonth FMDD'))
                when days is not null then (select string_agg(trim(to_char(v, 'FMDay')), ' or ' order by v) from unnest(days) v)
                when coalesce((w ->> 'soon')::boolean, false) then 'in the next few weeks'
                when coalesce((w ->> 'n')::int, 7) > 7 then 'around then'
                else 'that week' end;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'offer', jsonb_build_object('pets', to_jsonb(p_pets), 'services', to_jsonb(svcs), 'kind', p_kind, 'when', w,
            'times', to_jsonb(picks), 'options', opts), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'offer', data = excluded.data, updated_at = now();
  if k = 'times' and not one_day then k := 'times_soon'; end if;
  perform private.helper_reply(coalesce(p_key, k), c, p_phone,
    jsonb_build_object('pet', names, 'service', say, 'est', est, 'day', whenw, 'dayw', case when days is null then whenw else 'on ' || whenw end, 'options', opts,
      'one', case cardinality(picks) when 1 then 'it' else 'one' end, 'pick', case cardinality(picks) when 1 then '1' when 2 then '1 or 2' else '1, 2 or 3' end));
end;
$function$;

-- 5. Booking the time they pick ----------------------------------------------------------------------------------------

create or replace function private.helper_book(c public.clients, p_phone text, s public.text_sessions, p_pick integer)
returns void language plpgsql security definer set search_path to '' as $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; petname text; hold boolean := false; pets uuid[]; svcs uuid[]; items jsonb; ids uuid[]; g text; booked boolean;
        args jsonb; say text;
begin
  select array_agg(v::uuid order by n) into pets from jsonb_array_elements_text(coalesce(s.data -> 'pets', jsonb_build_array(s.data -> 'pet'))) with ordinality x(v, n);
  select array_agg(v::uuid order by n) into svcs from jsonb_array_elements_text(coalesce(s.data -> 'services', jsonb_build_array(s.data -> 'service'))) with ordinality x(v, n);
  select string_agg(p.name, ' & ' order by array_position(pets, p.id)) into petname from public.pets p where p.id = any (pets);
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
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
    jsonb_build_object('pet', petname, 'service', say, 'groomer', coalesce(g, 'us'),
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;

-- 6. The price of a visit ----------------------------------------------------------------------------------------------

create or replace function private.text_price(c public.clients, p_phone text, p_pet uuid, p_kind text)
returns boolean language plpgsql security definer set search_path to '' as $function$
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

-- 7. Reading the text ---------------------------------------------------------------------------------------------------

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; pets uuid[]; npets int; petname text; petlist text; a public.appointments; g text;
        kind text; w jsonb; k int; follow boolean; named boolean; est text; x uuid; price numeric; want text; declined boolean := false;
begin
  select * into s from public.text_sessions where phone = p_phone and updated_at > now() - interval '3 hours';

  -- "HUMAN" anywhere in the text (or asking for a person) pauses the helper for a day
  if t ~ '^(human|person|real person|staff)[.! ]*$' or t ~ '\mhuman\M' or t ~ '\m(talk|speak) to (a |someone|somebody|a real|ellice|shauntra|a person|a human)' then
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
    if jsonb_array_length(s.data -> 'times') > 1 and s.data ? 'options'
       and t ~ '^(yes|yep|yeah|yup|sure|ok|okay|perfect|sounds good|great|that works|works for me|book it|yes please|[4-9])[ .!👍]*$' then
      perform private.helper_reply('which_time', c, p_phone, jsonb_build_object('options', s.data ->> 'options',
        'pick', case jsonb_array_length(s.data -> 'times') when 2 then '1 or 2' else '1, 2 or 3' end));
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
  if t ~ '\m(when is my|when''?s my|when is (his|her|their)|what time is my|what time.{0,20}(appointment|appt)|my next|next (appointment|appt|visit|groom)|do i have an? (appointment|appt)|am i booked|are we (still )?(on|good|booked)|still (on|booked|good) for|what day (is|am))' then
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
  want := case when t ~ '\m(how much|price|cost|charge|what do you charge|rates?)\M' then 'price' when follow and s.kind = 'which_pet' and named then s.data ->> 'want' end;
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
    select string_agg(p.name, ' & ' order by array_position(pets, p.id)), min(private.service_say(private.text_kind_service(p.id, kind))),
           sum(case when private.estimate_held(p.id) then null else private.service_price(p.id, private.text_kind_service(p.id, kind), private.local_date(now()), 0) end)
      into petname, g, price from public.pets p where p.id = any (pets);
    foreach x in array pets loop if private.text_kind_service(x, kind) is null or not private.client_ready(c) then g := null; end if; end loop;
    if g is null then
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
      return true;
    end if;
    -- Only a price that can't change with the day (nails and the like) is given before they pick one.
    est := case when cardinality(pets) = 1 and price > 0 and not private.estimate_held(pets[1])
                 and (select category from public.services where id = private.text_kind_service(pets[1], kind)) = 'nails'
                 and coalesce(private.program_pick(pets[1], private.text_kind_service(pets[1], kind), private.local_date(now())) ->> 'rule', 'regular') in ('regular', 'kept')
                then ' (estimate ' || private.money_text(price) || ' + HST)' else '' end;
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (p_phone, c.id, 'ask_day', jsonb_strip_nulls(jsonb_build_object('pets', to_jsonb(pets), 'kind', kind, 'when', w)), now())
    on conflict (phone) do update set client_id = excluded.client_id, kind = 'ask_day', data = excluded.data, updated_at = now();
    perform private.helper_reply('ask_day', c, p_phone, jsonb_build_object('pet', petname, 'service', g, 'est', est));
    return true;
  end if;
  perform private.helper_offer(c, p_phone, pets, kind, w);
  return true;
end;
$function$;

-- 8. The name and the wording ------------------------------------------------------------------------------------------

-- The helper's name lives in one place: helper_templates.name. Every reply is signed with it.
create or replace function private.helper_text(p_key text)
returns text language sql stable security definer set search_path to '' as $function$
  select replace(value ->> p_key, '{helper}', case when coalesce(value ->> 'name', '') = '' then 'Automated helper' else (value ->> 'name') || ', automated helper' end)
    from public.app_settings where key = 'helper_templates'
$function$;

update public.app_settings set value = value || jsonb_build_object(
  'footer', ' - {helper} (still learning, may make mistakes). Text HUMAN and Shauntra or Ellice will reply as soon as they can.',
  'times', 'Hi {first}! Open times for {pet}''s {service}{est} on {day}: {options}. Reply {pick} to book {one}, or tell me another day. More times: {link}',
  'times_soon', 'Hi {first}! Openings for {pet}''s {service}{est}: {options}. Reply {pick} to book {one}, or tell me another day. More times: {link}',
  'times_other', 'Sorry {first}, nothing is open for {pet}''s {service} {dayw}. Closest openings{est}: {options}. Reply {pick} to book {one}, or see more: {link}',
  'times_window', 'Sorry {first}, nothing is open at that time {dayw}. Closest for {pet}''s {service}{est}: {options}. Reply {pick} to book {one}, or see more: {link}',
  'no_times', 'Hi {first}, I couldn''t find an opening for {pet} around then, so I''ve passed this to Shauntra and Ellice. They''ll reply as soon as they can.',
  'taken', 'Sorry {first}, that time was just taken! Closest for {pet}: {options}. Reply {pick}, or see more: {link}',
  'which_time', 'Which time would you like, {first}? {options}. Reply {pick}.',
  'which_pet', 'Happy to check, {first}! Which pet: {petlist}? (You can name more than one.)',
  'ask_day', 'Happy to check, {first}! Which day for {pet}''s {service}{est}? (e.g. "Tuesday" or "Thursday after 2") Or text NEXT for our next openings.',
  'booked', 'You''re booked, {first}! {pet}''s {service} is {day} at {time} with {groomer}. Need a change? {link}',
  'requested', 'Got it, {first}! I''ve requested {pet}''s {service} on {day} at {time}. We''ll confirm as soon as we can.')
 where key = 'helper_templates';
