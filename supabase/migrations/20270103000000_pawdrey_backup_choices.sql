-- =====================================================================
-- Pawdrey understands more of how people answer "which day?" (Ellice, Jan 1, 2027: "I want pawdrey to understand as much as
-- possible to be helpful").
--
-- Plain English:
-- * "Monday or Friday? If not, the following week" is a backup choice, not a no. Pawdrey looks at the first choice, and at the
--   backup only when the first has nothing open.
-- * Politeness isn't a no either: "no worries if not", "if you don't mind", "not urgent", "can't wait to see you".
-- * More ways to say a day: "the 11th or the 13th", "Monday to Wednesday", "early next week", "the week of the 18th",
--   "before the 20th", "Monday morning or Tuesday afternoon", "any day except Friday", "not before 10".
-- * An answer to our own "Which days work best?" counts without the word "book", even the next day.
-- * "Either works" takes the first time offered.
-- * A real no ("I can't do Thursday", "Friday is bad for us", "Thursday isn't good") still goes to a person.
-- No new wording, prices, fees or settings, and merging texts nobody. Nothing is booked until they pick a time.
-- Safe to run twice. Undo: see the end of this file.
-- =====================================================================

-- Is one offered time ("2027-01-05T09:30") what they asked for? Their hours, hours that go with one day only, and days they ruled out.
create or replace function private.text_fits(v text, w jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select (not x ? 'after' or substr(v, 12, 5) >= x ->> 'after') and (not x ? 'before' or substr(v, 12, 5) <= x ->> 'before')
     and not coalesce(w -> 'skip' @> to_jsonb(extract(dow from left(v, 10)::date)::int), false)
    from (select coalesce(w -> 'each' -> left(v, 10), w) as x) z
$$;

-- Takes the politeness out ("no worries if not", "if you don't mind") and marks a backup choice with the word "else"
-- ("Monday, if not the following week" = "monday else the following week"; "Friday if Monday doesn't work" = "monday else friday"),
-- so that a "not" that's left really is one.
create or replace function private.text_soft(p text)
returns text language plpgsql immutable set search_path = '' as $$
declare t text := ' ' || coalesce(p, '') || ' '; seg text; cut text; a text; b text; r record;
        dy text := '(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?s?';
        dd text; no_ text := '(?:not|no|none|nothing|neither|cannot|can''t|won''t|don''t|doesn''t|isn''t|aren''t|couldn''t|wouldn''t|unavailable|unable|taken|full|booked(?: up)?)';
begin
  dd := '\m(?:' || dy || '|today|tonight|tomorrow|(?:the )?\d{1,2}(?:st|nd|rd|th)|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]* \d{1,2})\M';
  t := regexp_replace(t, '\m(can|don|won|doesn|isn|aren|couldn|wouldn|didn)t\M', '\1''t', 'g');
  t := regexp_replace(t, '\mdo not\M', 'don''t', 'g');
  t := regexp_replace(t, '\mdoes not\M', 'doesn''t', 'g');
  if t !~ ('\m' || no_ || '\M|\m(otherwise|failing that|back ?up|second choice|plan b)\M') then return btrim(t); end if;

  -- Hours said the other way round: "not before 10", "no later than 3"
  t := regexp_replace(t, '\m(?:but |just )?(?:not|no|nothing|none|don''t have anything) (?:any )?(?:before|earlier than|sooner than)(?= (?:at )?(?:\d|noon|lunch))(?! \d{1,2}(?:st|nd|rd|th))', 'after', 'g');
  t := regexp_replace(t, '\m(?:but |just )?(?:not|no|nothing) (?:any )?(?:after|later than|past)(?= (?:at )?(?:\d|noon|lunch))(?! \d{1,2}(?:st|nd|rd|th))', 'before', 'g');
  t := regexp_replace(t, '\m(?:but |just )?(?:not|no|nothing) (?:before|earlier than|sooner than|until)(?= (?:the )?(?:\d{1,2}(?:st|nd|rd|th)|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]* \d))', 'starting', 'g');
  t := regexp_replace(t, '\m(?:if |as long as )?(?:it''s |it is |that''s )?(?:but |just )?not (?:(?:too|super|crazy|very|really|so) )?early(?: in the (?:morning|day))?\M|\m(?:but |just )?not first thing(?: in the morning)?\M', 'after 10 am', 'g');
  t := regexp_replace(t, '(?<!if )\m(?:but |just )?not (?:in )?(?:the )?mornings?\M', 'afternoon', 'g');
  t := regexp_replace(t, '(?<!if )\m(?:but |just )?not (?:in )?(?:the )?afternoons?\M', 'morning', 'g');

  -- Politeness
  t := regexp_replace(t, '\m(?:(?:it''s |that''s )?(?:no|not an?) (?:problem|worries|worry|big deal|issue|rush|stress|pressure|hurry|emergency)(?: at all)?|(?:don''t worry|it''s (?:ok|okay|fine)|that''s (?:ok|okay|fine)|all good|totally (?:ok|okay|fine)|i understand|we understand)(?: about it)?)(?: if (?:not|no|nothing|(?:you|it|that|this)[^.,!?;]*(?:n''t|not|cannot)\M[^.,!?;]*))\M', ' ', 'g');
  t := regexp_replace(t, '\m(?:it''s |that''s )?(?:no|not an?|not in an?|in no|no big) (?:problem|worries|worry|big deal|deal|issue|rush|stress|pressure|hurry|emergency)(?: at all)?\M', ' ', 'g');
  t := regexp_replace(t, '\mdon''t worry[^.,!?;]*', ' ', 'g');
  t := regexp_replace(t, '\m(?:if )?(?:(?:you|it|they|i|we) )?(?:(?:really|honestly|also|would) )?(?:don''t|doesn''t|wouldn''t|won''t|not) (?:really )?mind\M', ' ', 'g');
  t := regexp_replace(t, '\m(?:(?:it|that|day|time|which day) )?(?:really )?(?:doesn''t|don''t) (?:really )?(?:matter|care)\M', ' ', 'g');
  t := regexp_replace(t, '\m(?:it )?(?:doesn''t|don''t) (?:have|need) to be[^.,!?;]*', ' ', 'g');
  t := regexp_replace(t, '\m(?:(?:i|we) )?(?:don''t|doesn''t) (?:really )?have (?:a|any|much of a) (?:\w+ )?(?:preference|plans)\M', ' ', 'g');
  t := regexp_replace(t, '\m(?:(?:i|we) )?(?:don''t|didn''t|doesn''t) (?:want|mean) to (?:be an? )?(?:bother|rush|pester|push|trouble|impose|burden|nuisance)[^.,!?;]*', ' ', 'g');
  t := regexp_replace(t, '\m(?:(?:i''m|i am|we''re|we are|it''s|that''s) )?not (?:too |super |that |very |really |at all )?(?:picky|fussy|particular|urgent)(?: (?:about|on|with|when|which)[^.,!?;]*)?', ' ', 'g');
  t := regexp_replace(t, '\m(?:(?:i''m|i am|we''re|we are) )?not (?:really |too |entirely |totally )?sure(?= *(?:[.,!?;-]|(?:maybe|perhaps|what|when|which|how|if you|yet)\M|$))(?: (?:what|when|which|how)[^.,!?;]*)?', ' ', 'g');
  t := regexp_replace(t, '\m(?:if|as long as|assuming|provided|(?:i )?hope|hopefully|hoping) (?:this |it |that |you |we |i |it''s |that''s |you''re |i''m |this is |is |are |am )*(?:not|isn''t|aren''t) (?:(?:too|already|fully|all|super|that|so|completely) )?(?:busy|full|booked(?: up)?|swamped|much (?:of a |of an )?(?:trouble|bother|hassle|work|to ask)|an? (?:bother|problem|hassle|trouble|issue|imposition|inconvenience)|trouble|late|short notice|soon|inconvenient|bothering you)(?: notice| to ask| for you)?\M', ' ', 'g');
  t := regexp_replace(t, '\mcan''t wait\M[^.,!?;]*', ' ', 'g');
  t := regexp_replace(t, '\m(?:can''t|cannot|couldn''t|didn''t) (?:reply|respond|answer|talk|text|call|get back)[^.,!?;]*', ' ', 'g');
  t := regexp_replace(t, '\mwhy not\M|\mwhy don''t (?:we|i|you)\M', ' ', 'g');
  t := regexp_replace(t, '\m(can|do|wo|could|would|are|is)n?''t (you|we|there)\M', '\1 \2', 'g');
  t := regexp_replace(t, '\mwo (you|we|there)\M', 'will \1', 'g');

  -- A backup choice
  t := regexp_replace(t, '\m(?:or else|otherwise|failing that|(?:as |for )?an? back ?up|back ?up|second choice|plan b)\M(?: is| would be)?', ' else ', 'g');
  if t !~ '\m(fees?|charged?|cancel\w*|refund|penalty|no.?show)\M' then
    for r in select x[1] as s from regexp_matches(t, '\mif ([^.,!?;]*)', 'g') x loop
      seg := regexp_replace(r.s, '\m(then|how about|what about|maybe|perhaps|could|can|would|i could|we could|i can|we can|i''ll|we''ll)(?![''a-z]).*$', '');
      if seg !~ ('\m' || no_ || '\M') or seg ~ '^(i|we|he|she|they|i''m|we''re|my|our|his|her)\M' then continue; end if;
      cut := regexp_replace(seg, '\m' || no_ || '\M(?: (?:work|works|working|available|availability|possible|good|open|openings?|free|an option|doable|ok|okay|luck|suitable|suit|there|then))*(?: out)?(?: (?:for )?(?:you|us|me|everyone))?(?![a-z])', '¦');
      a := split_part(cut, '¦', 1); b := split_part(cut, '¦', 2);
      if a ~ dd then
        t := ' ' || a || ' else ' || replace(t, 'if ' || seg, ' ' || b || ' ');
      elsif b ~ dd and a <> '' and a !~ '^(that|this|it|those|these|they)\M' and b !~ '^ *(do|make|have|get|fit|manage)? ?(that|this|it|those|these|them|either)\M' then
        t := ' ' || b || ' else ' || replace(t, 'if ' || seg, ' ');
      elsif b ~ dd and seg ~ '^(no|nothing)\M' and seg !~ '^(no|nothing)( then)? *$' and r.s = seg then
        t := ' ' || b || ' else ' || replace(t, 'if ' || seg, ' ');
      else
        t := replace(t, 'if ' || seg, ' else ' || case when b ~ '[a-z0-9]' and (b ~ dd or b ~ '\m(week|month|mornings?|afternoons?|evenings?|noon)\M' or b ~ '\d') then b else '' end || ' ');
      end if;
    end loop;
  end if;
  return btrim(regexp_replace(regexp_replace(t, '^[\s.,!?;-]*else\M', ' '), '\s+', ' ', 'g'));
end;
$$;

-- One way of writing each thing: "Mondays" = "Monday", "Mon to Wed" = each of those days, "Jan 11 or 13" = "Jan 11 or Jan 13", "Tuesday am" = morning.
create or replace function private.text_days(p text)
returns text language plpgsql immutable set search_path = '' as $$
declare t text := p; m text[]; i int; j int; part text; dn text := '(sun|mon|tues|wednes|thurs|fri|satur)day';
        months text := '(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*';
begin
  t := regexp_replace(t, '\m(sun|mon|tues|wednes|thurs|fri|satur)days\M', '\1day', 'g');
  t := regexp_replace(t, '\m(tues|thurs|thu|wed|fri|sat|sun)\M(?=\.? *(?:or|and|to|thru|through|-|/|&|,|am\M|pm\M|aft|morn|$))', '\1day', 'g');
  t := replace(replace(replace(t, 'thuday', 'thursday'), 'wedday', 'wednesday'), 'satday', 'saturday');
  m := regexp_match(t, '\m' || dn || '(?: ?- ?| to | thru | through | until | till )' || dn || '\M');
  if m is null then m := regexp_match(t, '\mbetween ' || dn || ' and ' || dn || '\M'); end if;
  if m is not null then
    i := array_position(array['sun','mon','tues','wednes','thurs','fri','satur'], m[1]) - 1; j := array_position(array['sun','mon','tues','wednes','thurs','fri','satur'], m[2]) - 1;
    select string_agg((array['sunday','monday','tuesday','wednesday','thursday','friday','saturday'])[(i + g) % 7 + 1], ' ' order by g) into part from generate_series(0, (j - i + 7) % 7) g;
    t := regexp_replace(t, '\m(between |from )?' || m[1] || 'day(?: ?- ?| to | thru | through | until | till | and )' || m[2] || 'day\M', part);
  end if;
  t := regexp_replace(t, '\m' || dn || ',? am\M', '\1day morning', 'g');
  t := regexp_replace(t, '\m' || dn || ',? pm\M', '\1day afternoon', 'g');
  t := regexp_replace(t, '\mafts?\M', 'afternoon', 'g'); t := regexp_replace(t, '\m(morn|mornin)\M', 'morning', 'g');
  for i in 1 .. 3 loop
    t := regexp_replace(t, '\m' || months || '(\.?) (\d{1,2})(st|nd|rd|th)?( ?, ?or | or | and |, ?| ?& ?| ?/ ?)(\d{1,2})(st|nd|rd|th)?(?![\d:]| ?(?:am|pm|weeks?|days?|dogs?|cats?)\M)', '\1 \3\4 or \1 \6\7');
    t := regexp_replace(t, '\m(\d{1,2}(?:st|nd|rd|th))( ?, ?or | and |, ?| ?& ?| ?/ ?)(the )?(\d{1,2}(?:st|nd|rd|th))\M', '\1 or the \4');
  end loop;
  return t;
end;
$$;

create or replace function private.text_when_one(p text)
returns jsonb language plpgsql stable set search_path = '' as $$
declare t text := p; today date := (now() at time zone 'America/Toronto')::date; o jsonb := '{}'; wds int[]; m text[]; mon date; d date; n int; ds date[];
        months text := '(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*'; words text[] := array['one','two','three','four','five','six','seven','eight'];
        mn text := '(jan(?:uary)?|feb(?:ruary)?|march|april|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
        dn text := '(sun|mon|tues|wednes|thurs|fri|satur)day'; i int; j int; part text; d2 date; span int; skip jsonb;
        clock text := '(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m|p\.m|a|p)?';
begin
  mon := today - (extract(isodow from today)::int - 1) + 7;   -- next Monday
  select array_agg(distinct array_position(array['sun','mon','tue','wed','thu','fri','sat'], left(x[1], 3)) - 1) into wds
    from regexp_matches(t, '\m(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?s?\M', 'g') x;
  if t !~ ('\m' || months || '\.?\s+\d') and t !~ ('\d(st|nd|rd|th)?\s+(of\s+)?' || months || '\M') and t !~ '(st|nd|rd|th) one\M' then
    t := regexp_replace(t, '\m(?:the )?(\d{1,2})(st|nd|rd|th)\M', 'the \1\2', 'g');
  end if;

  t := regexp_replace(t, '\m(same )?as (the )?last (time|visit|one|groom)\M', ' ', 'g');
  skip := case when t ~ '\mweekdays?\M' then '[0, 6]'::jsonb when t ~ '\mweekends\M' then '[1, 2, 3, 4, 5]'::jsonb end;
  -- From one date to another: "Jan 11 to 15", "between the 11th and the 15th"
  m := regexp_match(t, '\m' || months || '\.? (\d{1,2})(?:st|nd|rd|th)?(?: ?- ?| to | through | thru | until | and )(?:the )?(?:' || months || '\.? )?(\d{1,2})(?:st|nd|rd|th)?(?![\d:]| ?(?:am|pm)\M)');
  if m is not null and (t !~ (' and (the )?(' || months || '\.? )?' || m[4] || '(st|nd|rd|th)?\M') or t ~ '\mbetween\M') then
    d := private.parse_day(m[1] || ' ' || m[2]); d2 := private.parse_day(coalesce(m[3], m[1]) || ' ' || m[4]);
  else
    m := regexp_match(t, '\m(?:the )?(\d{1,2}(?:st|nd|rd|th))(?: ?- ?| to | through | thru | until )(?:the )?(\d{1,2}(?:st|nd|rd|th))\M');
    if m is null then m := regexp_match(t, '\mbetween (?:the )?(\d{1,2}(?:st|nd|rd|th)) (?:and|or) (?:the )?(\d{1,2}(?:st|nd|rd|th))\M'); end if;
    if m is not null then d := private.parse_day('the ' || m[1]); d2 := private.parse_day('the ' || m[2]); end if;
  end if;
  span := d2 - d;
  if span between 1 and 31 then
    if wds is null then o := jsonb_build_object('from', d, 'n', span + 1);
    else select array_agg(g::date order by g) into ds from generate_series(d, d2, interval '1 day') g where extract(dow from g)::int = any (wds); end if;
  -- Two weeks named together: "this week or next", "next week or the week after"
  elsif t ~ '\mthis week or next\M' or t ~ '\mnext week (or|and|then) (the )?(week after|following|one after|week following)' or t ~ '\mnext (two|2|couple( of)?|few) weeks\M|\mover the next (two|2) weeks\M' then
    d := case when t ~ '\mnext week (or|and|then)' then mon else today end; span := case when d = mon then 13 else greatest(mon + 6 - today, 14) end;
    if t ~ '\mthis week or next\M' then span := mon + 6 - today; end if;
    if wds is null then o := jsonb_build_object('from', d, 'n', span);
    else select array_agg(g::date order by g) into ds from generate_series(greatest(d, today + 1), d + span - 1, interval '1 day') g where extract(dow from g)::int = any (wds); end if;
  elsif t ~ '\mday after tomorrow\M|\mtomorrow (or|and) (the )?(next day|day after|following day)\M' then
    ds := case when t ~ '\mtomorrow (or|and)' then array[today + 1, today + 2] else array[today + 2] end;
  -- "A week from Monday", "Monday after next", "Monday or the following Monday"
  elsif cardinality(wds) = 1 and t !~ '\d(st|nd|rd|th)\M' and t ~ ('\m(a|one|two|three|\d) weeks? (from|after) (next |this )?' || dn || '\M|\m' || dn || ' after next\M|\m' || dn || ' (or|and) the (following|next|one after)( one| ' || dn || ')?( after)?( that)?(?! week)') then
    m := regexp_match(t, '\m(a|one|two|three|\d) weeks? (?:from|after)\M');
    n := 7 * coalesce(case when m[1] in ('a', 'one') then 1 when m[1] ~ '^\d' then m[1]::int else array_position(words, m[1]) end, 1);
    d := today + ((wds[1] - extract(dow from today)::int + 6) % 7) + 1;
    ds := case when m is null and t !~ '\mafter next\M' then array[d, d + 7] else array[d + n] end;
  -- "The week of January 11"
  elsif t ~ '\mweek of\M' and private.parse_day(regexp_replace(t, '^.*\mweek of (the )?', 'the ')) is not null then
    d := private.parse_day(regexp_replace(t, '^.*\mweek of (the )?', 'the ')); d := d - (extract(isodow from d)::int - 1);
    if wds is null or t ~ ('\mweek of ' || dn) then o := jsonb_build_object('from', greatest(d, today), 'n', 6 - greatest(today - d, 0));
    else select array_agg(d + ((w + 6) % 7) order by (w + 6) % 7) into ds from unnest(wds) w; end if;
  -- "In 2 or 3 weeks", "in a week or two"
  elsif t ~ '\m(\d|one|two|three|four|five|six) ?(or|to|-) ?(\d|two|three|four|five|six|seven|eight) weeks\M|\ma week or (two|2|so)\M' and t !~ '\m(ago|every|old|last|past)\M' then
    m := regexp_match(t, '\m(\d|one|two|three|four|five|six) ?(?:or|to|-) ?(\d|two|three|four|five|six|seven|eight) weeks\M');
    i := coalesce(case when m[1] ~ '^\d' then m[1]::int else array_position(words, m[1]) end, 1); j := coalesce(case when m[2] ~ '^\d' then m[2]::int else array_position(words, m[2]) end, 2);
    o := jsonb_build_object('from', greatest(today, today + 7 * i - 2), 'n', greatest(7 * (j - i), 0) + 5, 'target', today + 7 * i);
  -- Part of a week
  elsif wds is null and t ~ '\m(early|earlier|beginning of|start of|first (half|part) of|mid|middle of|late|later|end of|latter part of|second half of)( in)?( the)? next week\M' then
    o := case when t ~ '\m(early|earlier|beginning|start|first)\M' then jsonb_build_object('from', mon, 'n', 3)
              when t ~ '\m(mid|middle)\M' then jsonb_build_object('from', mon + 1, 'n', 3) else jsonb_build_object('from', mon + 2, 'n', 4) end;
  elsif wds is null and t ~ '\m(later|late|end of|later in|end)( the)?( this)? week\M' and t !~ '\mweekend' then
    d := mon - 4;   -- this week's Thursday; on a Friday or later, next week's
    if today > d then d := d + 7; end if;
    o := case when t ~ '\mlater\M' and today + 1 < mon - 2 then jsonb_build_object('from', today + 1, 'n', mon - 2 - today) else jsonb_build_object('from', d, 'n', 2) end;
  -- Part of a month, or a whole one
  elsif wds is null and t !~ ('\m' || months || '\.? \d') and t !~ '\d{1,2}(st|nd|rd|th)\M'
     and t ~ ('\m(in|of|during|for|early|mid|late|sometime|anytime|until) ?-?(in |early |mid |late )?(' || mn || '|(the |this |next )month)\M|\m(later|earlier) (in )?(this|the|next) month\M') and t !~ '\m(last|every) month\M' then
    part := substring(t from '\m(?:in|of|during|for|early|mid|late|sometime|anytime|until) ?-?(?:in |early |mid |late )?(' || '(?:' || substr(mn, 2) || ')\M');
    d := case when part is not null then make_date(extract(year from today)::int, array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(part, 3)), 1)
              when t ~ '\mnext month\M' then (date_trunc('month', today) + interval '1 month')::date else date_trunc('month', today)::date end;
    if (d + interval '1 month')::date <= today then d := (d + interval '1 year')::date; end if;
    d2 := (d + interval '1 month')::date - 1;
    if t ~ '\m(early|earlier|beginning|start|first)\M' then d2 := d + 9; elsif t ~ '\m(mid|middle)\M' then d2 := d + 19; d := d + 10; elsif t ~ '\m(late|later|end)\M' then d := d + 20; end if;
    if d2 < today then d := today; end if;   -- that part has gone by: from now on
    d := greatest(d, today); d2 := greatest(d2, d);
    o := jsonb_build_object('from', d, 'n', d2 - d + 1);
  -- "Before the 20th", "by Friday"
  elsif t ~ ('\m(before|by|no later than) (the )?(next )?(' || dn || '|\d{1,2}(st|nd|rd|th)|' || months || '\.? \d)') and coalesce(cardinality(wds), 0) <= 1 then
    d := private.parse_day(t);
    if d = today and wds is not null then d := d + 7; end if;
    if t ~ '\mnext week\M' or (d is not null and t ~ ('\m' || dn || '\M.*\m(before|by)\M')) then d := null; end if;
    if d is not null then o := jsonb_build_object('from', today, 'n', greatest(d - today + case when t ~ '\mbefore\M' then 0 else 1 end, 1)); end if;
  elsif t ~ '\mweekends\M' then
    o := jsonb_build_object('from', today, 'n', 42, 'soon', true);
  elsif t ~ '\m(before|by) the weekend\M' and wds is null then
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
          or t ~ '\m(soonest|earliest|asap|as soon as|any ?time|any day|any weekday|weekdays|every ?day|whenever|whatever works|sooner|soon)\M' then
      o := jsonb_build_object('from', today, 'n', 42, 'soon', true);
    end if;
  end if;
  if ds is not null then o := jsonb_build_object('days', to_jsonb(ds)); elsif o ? 'from' and skip is not null then o := o || jsonb_build_object('skip', skip); end if;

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
                  regexp_match(t, '\m(\d{1,2}):(\d{2})\s*(am|pm|a\.m|p\.m)?'), regexp_match(t, '\m(\d{1,2})()\s*(am|pm|a\.m|p\.m)\M'),
                  case when o ?| array['days', 'from'] then regexp_match(t, '\m(\d{1,2})()() or \d{1,2}\M') end);
    if m is not null then
      o := o || jsonb_strip_nulls(jsonb_build_object('near', private.text_clock(m[1], m[2], m[3]), 'nearHour', case when coalesce(m[2], '') = '' then true end));
    elsif t ~ '\m(noon|lunch|lunchtime|midday)\M' then
      if t ~ '\mafter (noon|lunch)' then o := o || '{"after": "12:00"}'; elsif t ~ '\mbefore (noon|lunch)' then o := o || '{"before": "12:00"}';
      else o := o || '{"near": "12:00"}'; end if;
    elsif t ~ '\mmornings?\M' and t ~ '\m(afternoons?|evenings?)\M' then null;   -- "morning or afternoon": any time
    elsif t ~ '\mlate(r in the)? morning\M' then o := o || '{"after": "10:30", "before": "12:00"}';
    elsif t ~ '\mearl(y|ier in the) morning\M|\mfirst thing\M' then o := o || '{"before": "10:30"}';
    elsif t ~ '\mearl(y|ier in the) afternoon\M' then o := o || '{"after": "12:00", "before": "14:30"}';
    elsif t ~ '\mlate(r in the)? afternoon\M|\mend of (the )?day\M' then o := o || '{"after": "14:30", "before": "17:00"}';
    elsif t ~ '\mmornings?\M' then o := o || '{"before": "12:00"}';
    elsif t ~ '\mafternoons?\M' then o := o || '{"after": "12:00", "before": "17:00"}';
    elsif t ~ '\m(evenings?|tonight|after (work|school))\M' then o := o || '{"after": "16:30"}';
    end if;
  end if;
  return o;
end;
$$;


-- When do they mean? The days and hours they name, a backup if they gave one ("else"), days they ruled out ("skip"), and hours
-- that go with one day only ("each"). {"bad": true} = they said no to something: a person answers.
create or replace function private.text_when(p text)
returns jsonb language plpgsql stable set search_path = '' as $$
declare t text := private.text_days(private.text_soft(p)); a text; b text; o jsonb; alt jsonb; m text[]; q text; x jsonb; ds text[] := '{}'; each_ jsonb := '{}'; n int := 0; hrs int := 0; k text; base date; skip jsonb;
        today date := (now() at time zone 'America/Toronto')::date;
        dy text := '(?:sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(?:day|nesday|rsday|urday|sday)?s?';
        mo text := '(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.? \d';
begin
  -- "Any day next week except Friday"
  m := regexp_match(t, '(?:\m(?:but not|just not|except(?: for)?|besides|other than|excluding|apart from|aside from)|(?<=any day|every day|everyday|anytime|any time|weekday|weekdays|next week|this week) but)(?: on| a| the)* (' || dy || '(?:(?:,? or |,? and |, ?| ?& ?| ?/ ?)' || dy || ')*)\M(?! (?:is|are|was|would|works? (?:best|better)|preferred)\M)');
  if m is not null then
    q := regexp_replace(replace(t, m[1], '¦'), '(but not|just not|except( for)?|besides|other than|excluding|apart from|aside from|but)( on| a| the)* ?¦', ' ');
    x := private.text_when_one(q);
    if x ? 'from' then
      select jsonb_agg(distinct array_position(array['sun','mon','tue','wed','thu','fri','sat'], left(y[1], 3)) - 1) into skip from regexp_matches(m[1], '\m(sun|mon|tue|wed|thu|fri|sat)[a-z]*', 'g') y;
      t := q;
    end if;
  end if;

  a := split_part(t, ' else ', 1); b := case when strpos(t, ' else ') > 0 then replace(substr(t, strpos(t, ' else ') + 6), ' else ', ' ') end;
  if t ~ '\melse$' then a := regexp_replace(a, '\melse$', ''); end if;
  o := private.text_when_one(a);

  -- Days and dates mixed ("Tuesday or the 14th", "tomorrow or Friday"), or different hours on each ("Monday morning or Tuesday after 2").
  if not o ? 'from' and a !~ '\m(between|through|thru)\M' and a !~ ('\m(after|before|by|from|since) (the )?(' || mo || '|\d{1,2}(st|nd|rd|th)|' || dy || '\M)') then
    for q in select z from regexp_split_to_table(a, case when a ~ ('\m' || mo) or a ~ '\d(st|nd|rd|th)\M' then '\s*(?:\mor\M|\mand\M|/|&)\s*' else '\s*(?:\mor\M|\mand\M|[,/&;.])\s*' end
                                       || '(?=(?:maybe |even |on |the |this |next )*(?:' || dy || '\M|today|tonight|tomorrow|' || mo || '|\d{1,2}(?:st|nd|rd|th)\M))') z loop
      x := private.text_when_one(q || case when a ~ '\mnext week\M' and q !~ '\mnext week\M' then ' next week' else '' end);
      if x ? 'from' then n := 0; exit; end if;
      if x ? 'days' then
        n := n + 1;
        if x ?| array['after', 'before', 'near'] then hrs := hrs + 1; end if;
        for k in select jsonb_array_elements_text(x -> 'days') loop
          if k <> all (ds) then ds := ds || k; each_ := each_ || jsonb_build_object(k, x - 'days'); end if;
        end loop;
      end if;
    end loop;
    if n > 1 and cardinality(ds) >= coalesce(jsonb_array_length(o -> 'days'), 0) then
      select array_agg(v order by v) into ds from unnest(ds) v;
      if cardinality(ds) > coalesce(jsonb_array_length(o -> 'days'), 0) then o := o || jsonb_build_object('days', to_jsonb(ds)); end if;
      if hrs = n and (select count(distinct v) from jsonb_each(each_) e(j, v)) > 1 then
        o := jsonb_build_object('days', to_jsonb(ds), 'each', each_);
      end if;
    end if;
  end if;

  if b is not null then
    if not o ?| array['days', 'from'] then
      o := private.text_when_one(a || ' ' || b);
    else
      b := regexp_replace(b, '\m(the )?(' || dy || ') after( that)?\M(?! (?:\d|noon|lunch|work|school|next))', '\2 the week after', 'g');   -- "the Thursday after"
      base := coalesce((o -> 'days' ->> 0)::date, (o ->> 'from')::date);
      base := base - (extract(isodow from base)::int - 1);   -- the Monday of the week they asked for first
      if b ~ '\m(that|same) week\M' and b !~ '\mafter\M' then
        alt := (private.text_when_one(regexp_replace(b, '\m(that|same) week\M', ' ', 'g')) - array['days', 'from', 'n', 'target', 'soon'])
               || jsonb_build_object('from', greatest(base, today), 'n', base + 6 - greatest(base, today));
      elsif b ~ '\m(following week|week after|week following|one after)\M' and b !~ '\mafter next\M' then
        x := private.text_when_one(regexp_replace(b, '\m(the )?(following week|week after( that)?|week following|one after)\M', ' ', 'g'));
        alt := (x - array['days', 'from', 'n', 'target', 'soon']) || jsonb_build_object('from', base + 7, 'n', 6);
        if x ? 'days' and jsonb_array_length(x -> 'days') <= 6 then   -- "if not, Tuesday the following week"
          alt := (alt - array['from', 'n']) || jsonb_build_object('days', (select jsonb_agg(base + 7 + extract(isodow from v::date)::int - 1 order by extract(isodow from v::date)) from jsonb_array_elements_text(x -> 'days') v));
        end if;
      else
        alt := private.text_when_one(b || case when a ~ '\mnext week\M' and b !~ '\m(week|month|today|tomorrow)\M|\d(st|nd|rd|th)\M' and b !~ ('\m' || mo) then ' next week' else '' end);
        if alt <> '{}' and not alt ?| array['days', 'from'] then alt := (o - array['after', 'before', 'near', 'nearHour', 'each', 'else']) || alt; end if;
      end if;
      if alt ?| array['days', 'from'] then o := o || jsonb_build_object('else', alt); end if;
    end if;
  end if;
  if skip is not null and o ? 'from' then o := o || jsonb_build_object('skip', coalesce(o -> 'skip', '[]') || skip); end if;

  if o <> '{}' and (t ~ '\m(not|can''?t|cannot|won''?t|don''?t|doesn''?t|isn''?t|aren''?t|couldn''?t|wouldn''?t|except|besides|unable|unavailable|no longer|no good)\M|\m(any(thing| ?day)?|every ?day) but\M'
       or (skip is null and t ~ ('\m(any|every) ?day\M[a-z ]{0,25}\mbut ' || dy || ' *($|[.,!?])'))
       or t ~ ('\mno ' || dy || '\M')
       or (not o ?| array['after', 'before', 'near'] and (t ~ ('\m' || dy || '(?: is| are|''s| would be)(?: a| really| too| very)* (bad|terrible|tough|hard|out|impossible)\M')
           or t ~ '\m(i''?m|we''?re|i am|we are|i''?ll be|we''?ll be) (away|busy|working|out of town|gone|booked|tied up)\M' or t ~ ('\m(i|we) (have to )?work (on )?' || dy || '\M')))) then
    o := '{"bad": true}';
  end if;
  return o;
end;
$$;

create or replace function private.text_times(c clients, p_pets uuid[], p_services uuid[], p_from date, p_days integer, w jsonb)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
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
   where private.text_fits(v, w);
  return coalesce(out_, '{}');
end;
$$;

create or replace function private.text_spread(p_times text[], w jsonb, p_max integer)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $$
  select coalesce(array_agg(v order by v), '{}') from (
    select v from (select distinct on (left(v, 10)) v from unnest(p_times) v
                    order by left(v, 10), case when coalesce(w -> 'each' -> left(v, 10), w) ? 'near' then abs(extract(epoch from (substr(v, 12, 5)::time - (coalesce(w -> 'each' -> left(v, 10), w) ->> 'near')::time))) else 0 end, v) d
     order by case when w ? 'target' then abs(left(v, 10)::date - (w ->> 'target')::date) else 0 end, v limit p_max) z
$$;

create or replace function private.move_times(p_appt uuid, p_from date, p_days integer, w jsonb)
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare d date; out_ text[] := '{}'; part text[]; first_day date := greatest(p_from, private.local_date(now())); cur timestamptz;
begin
  select starts_at into cur from public.appointments where id = p_appt;
  perform set_config('crzy.skip_rules', '', true);
  perform set_config('crzy.moving', p_appt::text, true);
  for d in select g::date from generate_series(first_day, least(p_from + p_days - 1, private.move_last_day(p_appt)), interval '1 day') g loop
    select array_agg(v order by v) into part from (select to_char(x at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') v
      from private.move_starts(p_appt, d) x where x <> cur and x > now()) z
     where private.text_fits(v, w);
    out_ := out_ || coalesce(part, '{}');
    exit when (w ->> 'soon')::boolean and (select count(distinct left(v, 10)) from unnest(out_) v) >= 3;
  end loop;
  perform set_config('crzy.moving', '', true);
  return out_;
end;
$$;

create or replace function private.text_pick(t text, p_times jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $$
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
  -- "Either works", "any of those": the first one.
  if t ~ '^(oh |yes,? |ok,? |okay,? |honestly,? )?(either|any|whichever)( one| time| day)?( of (them|those|these))?( (is|are|would be|will be|would|will))?( (works?|fine|good|great|ok|okay|perfect))?( for (me|us))?[ ,.!]*(please|thanks|thank you)?[ .!]*$' then return 1; end if;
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
  if w ?| array['bad', 'else', 'each', 'skip'] then return null; end if;   -- more than a pick
  if w ? 'near' or (w ? 'days' and (t ~ ('\m' || yes || '\M') or (n > 1 and t ~ '\d(st|nd|rd|th)?\M' and t !~ '\?'))) then
    select array_agg(i::int) into hits from jsonb_array_elements_text(p_times) with ordinality x(v, i)
     where (not w ? 'near' or substr(v, 12, 5) = w ->> 'near' or ((w ->> 'nearHour')::boolean and substr(v, 12, 2) = left(w ->> 'near', 2)))
       and (not w ? 'days' or (w -> 'days') ? left(v, 10));
    return case when cardinality(hits) = 1 then hits[1] end;
  end if;
  if n = 1 and (t ~ ('^' || yes || '([ ,]+(' || yes || '|that|it|one|for|me|us|is))*[ .!]*$') or t ~ '^(that|it) (works|is (good|great|perfect|fine))[ .!]*$' or t ~ '^👍+$') then return 1; end if;
  return null;
end;
$$;

create or replace function private.helper_offer(c clients, p_phone text, p_pets uuid[], p_kind text, w jsonb, p_key text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare names text; svcs uuid[]; say text; est jsonb; ses public.text_sessions; same_ boolean; np int; opt text[]; i int; x uuid; k text; d date; f date; lft int;
        times text[] := '{}'; more text[]; picks text[]; days date[]; one_day boolean := false; opts text; r jsonb; items jsonb; today date := (now() at time zone 'America/Toronto')::date;
        nw jsonb := w - 'after' - 'before' - 'each'; whenw text; alt jsonb := w -> 'else';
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
    -- Their own backup choice comes first ("if not, the following week"), at the hours they asked for unless they gave others.
    if alt is not null and coalesce((alt -> 'days' ->> 0)::date, (alt ->> 'from')::date, today) <= today + 60 then
      if not alt ?| array['after', 'before', 'near', 'each'] then
        alt := alt || jsonb_strip_nulls(jsonb_build_object('after', w -> 'after', 'before', w -> 'before', 'near', w -> 'near', 'nearHour', w -> 'nearHour'));
      end if;
      if alt ? 'days' then
        for d in select v::date from jsonb_array_elements_text(alt -> 'days') v order by 1 loop more := more || private.text_times(c, p_pets, svcs, d, 1, alt); end loop;
      else
        f := (alt ->> 'from')::date; lft := least(coalesce((alt ->> 'n')::int, 7), 42);
        while lft > 0 loop more := more || private.text_times(c, p_pets, svcs, f, least(lft, 7), alt); f := f + 7; lft := lft - 7; end loop;
      end if;
      more := private.text_spread(more, alt, 3);
      if cardinality(more) > 0 then picks := more; k := 'times_other'; end if;
    end if;
    if picks is null and days is not null and w ?| array['after', 'before', 'each'] then
      foreach d in array days loop more := more || private.text_times(c, p_pets, svcs, d, 1, nw); end loop;
      more := private.text_spread(more, case when w ? 'after' then nw || jsonb_build_object('near', w ->> 'after') else nw || jsonb_build_object('near', w ->> 'before') end, 1);
      if cardinality(more) > 0 then picks := more; k := 'times_window'; end if;
    end if;
    if picks is null and days is null and w ?| array['after', 'before'] then
      more := private.text_times(c, p_pets, svcs, coalesce((w ->> 'from')::date, today), least(coalesce((w ->> 'n')::int, 7), 14), nw);
      more := private.text_spread(more, nw || jsonb_build_object('near', coalesce(w ->> 'after', w ->> 'before')), 3);
      if cardinality(more) > 0 then picks := more; k := 'times_window'; end if;
    end if;
    f := coalesce(days[cardinality(days)], (w ->> 'from')::date + coalesce((w ->> 'n')::int, 1) - 1, today) + 1;
    times := case when coalesce(cardinality(picks), 0) >= 3 or k = 'times_other' then '{}'::text[] else private.text_times(c, p_pets, svcs, f, 7, w) || private.text_times(c, p_pets, svcs, f + 7, 7, w) end;
    if cardinality(times) = 0 and picks is null and w ?| array['after', 'before', 'each'] then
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
$$;

create or replace function private.move_offer(c clients, p_phone text, p_appt uuid, p_told timestamp with time zone, w jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare a public.appointments; o jsonb; v jsonb; f jsonb; times text[] := '{}'; picks text[]; days date[]; d date; nw jsonb := w - 'after' - 'before' - 'each'; alt jsonb := w -> 'else'; k text := 'move_times';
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

  -- Nothing on the days they asked for, but they gave a backup: that's what we look at.
  if alt ?| array['days', 'from'] then
    if not alt ?| array['after', 'before', 'near', 'each'] then
      alt := alt || jsonb_strip_nulls(jsonb_build_object('after', w -> 'after', 'before', w -> 'before', 'near', w -> 'near', 'nearHour', w -> 'nearHour'));
    end if;
    if w ? 'days' then
      for d in select x::date from jsonb_array_elements_text(w -> 'days') x loop times := times || private.move_times(a.id, d, 1, w); end loop;
    else
      times := private.move_times(a.id, (w ->> 'from')::date, coalesce((w ->> 'n')::int, 7), w);
    end if;
    w := case when cardinality(times) > 0 then w - 'else' else alt end; nw := w - 'after' - 'before' - 'each'; times := '{}';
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
$$;

create or replace function private.text_move(c clients, p_phone text, p_body text, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t text := private.text_normalize(p_body); s public.text_sessions; w jsonb; src jsonb := '{}'; m text[]; k int; appt uuid; told timestamptz; pets uuid[]; ids uuid[]; opt text[]; opts text; n int := 0; r record; sday date; curt text;
        care text := '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)';
begin
  select * into s from public.text_sessions where phone = p_phone and client_id = c.id and kind like 'move\_%' and updated_at > now() - interval '3 hours';
  -- We asked them something else since then: their answer is to that.
  if s.phone is not null and exists (select 1 from public.messages x where x.phone = p_phone and x.direction = 'outgoing'
       and x.created_at > s.updated_at and x.template in ('new_estimate', 'earlier', 'care_offer', 'year_booked')) then s := null; end if;
  -- The politeness out, a backup choice marked "else". "Friday if Monday doesn't work" turns that order round, so their page or a person sorts out that one.
  if t !~ '\m(fee|fees|policy|charged?)\M' and private.text_soft(t) !~ '\melse\M.*\m(move|moving|reschedule|re-schedule|rescheduling|switch|change|push|bump)\M' then
    t := regexp_replace(private.text_soft(t), '\m(if (at all )?possible|if (you can|that''?s (ok|okay|possible|alright)|it''?s (ok|okay|possible|alright)))( please)?(?= *([.,!?]|$))', '', 'g');
  end if;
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
        if not w ?| array['days', 'from'] then w := coalesce(s.data -> 'when', '{}') - array['after', 'before', 'near', 'nearHour', 'each']::text[] || w; end if;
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
    elsif not w ?| array['days', 'from'] and (w ?| array['after', 'before', 'near', 'each'] or t ~ '\m(that|same) day\M') then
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
$$;

create or replace function private.text_helper_core(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t text := private.text_normalize(p_body); s public.text_sessions; pets uuid[]; npets int; petname text; petlist text; a public.appointments; g text;
        kind text; w jsonb; k int; follow boolean; named boolean; est text; x uuid; price numeric; want text; declined boolean := false; n2 int; lst text[]; lastat timestamptz; asked boolean;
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

  -- Right after a health worry, "can I come in?" belongs to that worry: a person answers it.
  if private.just_said(p_phone, 'call your vet') and t ~ '\m(can (i|we) (come|bring|stop)|come (in|by|down|over|see)|see you|bring (him|her|them)|drop (him|her|them))' then
    perform private.helper_reply('health_follow', c, p_phone, '{}'::jsonb, false);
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
  if t ~ '\m(how (can|do|should) i pay|do you (take|accept) .{0,25}\m(cards?|credit|debit|visa|mastercard|amex|cash|interac|che(que|ck)s?|tap|apple pay)\M|e-?transfer|payment)' then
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
  if t ~ '^(so )?what time( is it| (is|are) (it|we|that)( on)?)?( tomorrow| today| again| (on )?(mon|tues|wednes|thurs|fri|satur|sun)day)?[?.! ]*$' or t ~ '\m(when is my|when''?s my|when is (his|her|their)|what time is my|what time.{0,20}(appointment|appt)|my next|next (appointment|appt|visit|groom)|do i have an? (appointment|appt)|am i booked|are we (still )?(on|good|booked)|still (on|booked|good) for|what day (is|am))'
     or t ~ '\m((do|did) (i|we) have ([a-z]+ ){0,3}(appointments?|appts?|visits?|book[a-z]*)|did (i|we) (already )?book\M|book(ed)? already|anyth[a-z]* booked|booked (in )?for anyth[a-z]*|upcoming (appointments?|appts?|visits?)|(appointments?|appts?|visits?) (coming( up)?|upcoming|scheduled)|what(''?s| is| do (i|we) have) (booked|coming up|scheduled)|when (are|am) (we|i) (coming|due|in)( in)?( next)?|when (do|will) (i|we) see you|(remind me|i forg[eo]t) (when|what time)|is my (appointment|appt|visit) (confirmed|booked|still on)|am i confirmed|what time (do|should) (i|we) (bring|drop|come)|drop ?-?off time|check (if|whether|when|what)[a-z ]{0,20}(book|appointment|appt))'
     or (named and t ~ '\m(is|are) [a-z]+ (booked|coming)( in)?\M' and t !~ '\m(can|could|want|need|to book|book (him|her|them|me|us))\M') then
    select count(*) into n2 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()
       and (not named or exists (select 1 from public.appointment_items i where i.appointment_id = ap.id and i.pet_id = any (pets)));
    if n2 > 1 then
      select array_agg(x.one order by x.at) into lst from (
        select ap.starts_at as at, coalesce(string_agg(distinct p.name, ' & '), 'your pet') || ' on ' || private.say_time(ap.starts_at)
               || case when ap.status = 'requested' then ' (waiting to be confirmed)' else '' end as one
          from public.appointments ap
          left join public.appointment_items i on i.appointment_id = ap.id left join public.pets p on p.id = i.pet_id
         where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()
           and (not named or exists (select 1 from public.appointment_items i2 where i2.appointment_id = ap.id and i2.pet_id = any (pets)))
         group by ap.id, ap.starts_at, ap.status order by ap.starts_at limit 4) x;
      if n2 <= 4 then
        perform private.helper_reply('booked_list', c, p_phone, jsonb_build_object('n', n2::text, 'list', private.and_list(lst)));
      else
        perform private.helper_reply('booked_many', c, p_phone, jsonb_build_object('n', n2::text, 'next', lst[1]));
      end if;
      return true;
    end if;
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

  -- When was the last visit?
  if t ~ '\m(when was|when did|how long (since|ago)|what (day|date) was)\M' and t ~ '\m(last|here|in|groomed|seen|visit[a-z]*|came|come)\M' and t !~ '\mnext\M' then
    if coalesce(cardinality(pets), 0) = 0 then return false; end if;   -- can't tell which pet: a person answers
    select max(a2.starts_at) into lastat from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
     where i.pet_id = any (pets) and private.visit_happened(a2);
    select string_agg(distinct p.name, ' & ') into petname from public.pets p where p.id = any (pets);
    if lastat is null then
      perform private.helper_reply('no_past', c, p_phone, jsonb_build_object('pet', petname), false);
    else
      perform private.helper_reply('last_visit', c, p_phone, jsonb_build_object('pet', petname,
        'day', trim(to_char(lastat at time zone 'America/Toronto', 'FMDay, FMMonth FMDD'))
               || case when to_char(lastat at time zone 'America/Toronto', 'YYYY') <> to_char(now() at time zone 'America/Toronto', 'YYYY')
                       then to_char(lastat at time zone 'America/Toronto', ', YYYY') else '' end));
    end if;
    return true;
  end if;

  -- A question we asked them a moment ago: what they said then still counts.
  follow := coalesce(s.kind in ('offer', 'which_pet', 'ask_day') and s.client_id = c.id, false);

  -- How much?
  want := case when t ~ '\m(how much|prices?|cost|charge|what do you charge|rates?)\M' then 'price' when follow and s.kind = 'which_pet' and named then s.data ->> 'want' end;
  if want = 'price' then
    if follow and kind is null then kind := s.data ->> 'kind'; end if;
    if follow and not named and s.data ? 'pets' then select array_agg(v::uuid) into pets from jsonb_array_elements_text(s.data -> 'pets') v; end if;
    if npets = 0 then return false; end if;
    -- "How much will it be?": the booked visit they mean, when there's exactly one.
    if coalesce(cardinality(pets), 0) = 0 and kind is null and t ~ '\m(will (it|that|this) be|is (it|that) going to be|do (i|we) owe|for (the|my|our|her|his) (visit|appointment|appt))\M'
       and (select count(*) from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()) = 1 then
      select array_agg(distinct i.pet_id) into pets from public.appointments ap join public.appointment_items i on i.appointment_id = ap.id
       where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now() and i.pet_id is not null;
    end if;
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
    if t ~ '\mrebook\M' and t !~ '\m(move|change|switch)\M' then
      null;   -- nothing booked: "rebook" means a new visit
    else
      return private.queue_reply('change', c.id, p_phone, null, interval '1 hour') is not null;
    end if;
  end if;

  -- "Mochi was so happy after her groom Thursday, thank you": kind words, not a booking.
  if t !~ '\?' and t ~ '\m(was|were|looks?|looked|smells?|loved?|loves|did (a|an|such|so))\M'
     and t !~ '\m(can|could|book|need|needs|want|wants|wondering|open|openings?|available|fit|squeeze|get|due|like to|would|hoping|hope|thinking|prefer)\M' then return false; end if;

  if w ? 'bad' or private.text_soft(t) ~ '\m(can''?t|cannot|won''?t|unable)\M' then return false; end if;   -- "I can't do Thursday": a person answers

  -- Booking: which pet, which service, which day, in whatever order they tell us.
  if follow and t ~ '^(no thanks|no thank you|never ?mind|not now|no,? (that''?s|thats) (ok|okay|fine|all))[ .!]*$' then
    delete from public.text_sessions where phone = p_phone;
    return true;   -- nothing more to ask
  end if;
  -- We asked them which day (our last text, even yesterday's), or they've nothing booked: naming days is enough, without "book".
  -- "We found another groomer Monday" names a day too, but it's news, not a request.
  asked := length(t) <= 220
    and t !~ '\m(found|another groomer|somewhere else|questions?|moved|left|already|went|been|gave|saw|booked)\M'
    and (t !~ '\m(was|were|had|did|got)\M' or t ~ '\?|\m(hoping|thinking|wondering|looking|could|can|would|any|anything)\M')
    and (coalesce((select m.body ~* '\m(which|what) (days?|times?)\M' from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
                     and m.status not in ('cancelled', 'skipped', 'draft', 'failed') and m.created_at > now() - interval '7 days' order by m.created_at desc limit 1), false)
         or (w ?| array['days', 'from'] and (named or t ~ '\?' or length(t) <= 40
             or (t ~ '\m(works?|possible|prefer(red|ably)?|ideally|best|better|good|great|ideal|please|any|anything|either|hoping|thinking)\M'
                 and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now())))));
  if follow and s.kind = 'offer' and t ~ '^(no|nope|none|neither)( thanks| thank you| of (those|these|them))?( work| works)?( for (me|us))?[ .!]*$' then
    w := '{}'; declined := true;
  elsif not (t ~ '\m(can you (see|take|fit|squeeze|get|do|groom|book)|could you (see|take|fit|squeeze|do)|do you have (any )?(room|space|openings?|availability|spots?|time)|any (openings?|availability|spots?|room|space|times?)|available|availability|openings?|book|rebook|appointment|come in|coming in|bring (him|her|them|my)|can (i|we) (come|bring|book|get|drop)|drop (him|her|them) off)'
          or ((w ?| array['days', 'from']) and t ~ '\m(come|coming|bring|drop|see|fit|squeeze|spots?|space|room|openings?|open|free|groom|grooming|nails?|bath|trim|haircut|tidy|in)\M')
          or (kind is not null and (w ?| array['days', 'from'] or t ~ '\m(need|needs|want|wants|like|due|get|schedule|looking|please|do)\M'))
          or (asked and w <> '{}')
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
      if not w ?| array['days', 'from'] then w := (s.data -> 'when') - array['after', 'before', 'near', 'nearHour', 'each']::text[] || w; end if;
      if not w ?| array['after', 'before', 'near', 'each'] then w := w || jsonb_strip_nulls(jsonb_build_object('after', s.data -> 'when' -> 'after', 'before', s.data -> 'when' -> 'before', 'near', s.data -> 'when' -> 'near')); end if;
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
$$;
-- Undo: run again the create-function blocks of text_helper_core (20261230120000_pawdrey_answers.sql); text_when, text_pick,
-- helper_offer, move_offer and text_move (20261230110000_plain_words_pawdrey.sql); text_times and text_spread
-- (20261230050000_smarter_text_booking.sql); move_times (20261230060000_move_by_text.sql).
-- Then: drop function private.text_soft(text), private.text_days(text), private.text_when_one(text), private.text_fits(text, jsonb);
