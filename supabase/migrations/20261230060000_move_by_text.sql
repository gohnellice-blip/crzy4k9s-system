-- Moving a visit by text (Ellice, Dec 29: "Yes, build step 1"). The helper names the visit, says any fee first, offers open
-- times with the same groomer, and moves it only after the client picks. A fee or a higher estimate needs a clear YES.
-- The rules, fee and times are the website's own (site_move, fee_decision, move_starts); nothing new is decided here.

-- Open times for moving this visit (the visit never blocks itself), within the hours they asked for.
create or replace function private.move_times(p_appt uuid, p_from date, p_days integer, w jsonb)
returns text[] language plpgsql security definer set search_path to '' as $function$
declare d date; out_ text[] := '{}'; part text[]; first_day date := greatest(p_from, private.local_date(now())); cur timestamptz;
begin
  select starts_at into cur from public.appointments where id = p_appt;
  perform set_config('crzy.skip_rules', '', true);
  perform set_config('crzy.moving', p_appt::text, true);
  for d in select g::date from generate_series(first_day, least(p_from + p_days - 1, private.move_last_day(p_appt)), interval '1 day') g loop
    select array_agg(v order by v) into part from (select to_char(x at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') v
      from private.move_starts(p_appt, d) x where x <> cur and x > now()) z
     where (not w ? 'after' or substr(v, 12, 5) >= w ->> 'after') and (not w ? 'before' or substr(v, 12, 5) <= w ->> 'before');
    out_ := out_ || coalesce(part, '{}');
    exit when (w ->> 'soon')::boolean and (select count(distinct left(v, 10)) from unnest(out_) v) >= 3;
  end loop;
  perform set_config('crzy.moving', '', true);
  return out_;
end;
$function$;

-- What moving costs right now, in words, and whether it needs a clear YES.
create or replace function private.move_fee_words(p_appt uuid, p_told timestamptz)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare d jsonb := private.fee_decision(p_appt, 'cancel', p_told); owed numeric; k text;
begin
  owed := coalesce((d ->> 'full_fee')::numeric, 0);
  k := case when coalesce((d ->> 'policy_percent')::int, 0) = 0 or owed <= 0 then 'move_fee_none'
            when (d ->> 'courtesy')::boolean then 'move_fee_courtesy'
            when (d ->> 'pass_available')::boolean then 'move_fee_pass'
            else 'move_fee_due' end;
  return jsonb_build_object('ask', k <> 'move_fee_none', 'fee', case when k = 'move_fee_due' then owed else 0 end,
    'line', replace(replace(private.helper_text(k), '{fee}', private.money_text(owed)), '{hours}', case when (d ->> 'hours_notice')::numeric < 24 then '24' else '48' end));
end;
$function$;

-- The visit in words: pets and what they come for.
create or replace function private.move_say(p_appt uuid)
returns jsonb language sql stable security definer set search_path to '' as $function$
  select jsonb_build_object('pet', (select string_agg(x.name, ' & ' order by x.n) from (select p.name, min(m.n) n from private.move_lines(p_appt) m join public.pets p on p.id = m.pet_id group by p.id, p.name) x),
    'service', (select case when count(distinct private.service_say(m.found_as)) = 1 then min(private.service_say(m.found_as)) else 'visit' end from private.move_lines(p_appt) m where m.main),
    'when', (select private.say_time(starts_at) from public.appointments where id = p_appt))
$function$;

-- Offer times for one visit (or ask which day).
create or replace function private.move_offer(c public.clients, p_phone text, p_appt uuid, p_told timestamptz, w jsonb)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare a public.appointments; o jsonb; v jsonb; f jsonb; times text[] := '{}'; picks text[]; days date[]; d date; nw jsonb := w - 'after' - 'before'; k text := 'move_times';
        one_day boolean := false; opts text := ''; i int; from_ date; whenw text;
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

  if not w ?| array['days', 'from'] then
    if private.helper_reply('move_day', c, p_phone, v || jsonb_build_object('fee_line', f ->> 'line')) is null then return false; end if;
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
    opts := opts || case when i > 1 then ', ' else '' end || i || ') ' || private.say_time(picks[i]::timestamp at time zone 'America/Toronto');
  end loop;
  whenw := case when cardinality(days) = 1 then 'on ' || trim(to_char(days[1], 'FMDay, FMMonth FMDD')) else 'then' end;
  if private.helper_reply(k, c, p_phone, v || jsonb_build_object('fee_line', f ->> 'line', 'options', opts,
       'dayw', case when w ?| array['after', 'before', 'near'] then 'at that time ' || case when cardinality(days) = 1 then whenw else '' end else whenw end,
       'pick', case cardinality(picks) when 1 then '1' when 2 then '1 or 2' else '1, 2 or 3' end)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'move_offer', jsonb_build_object('appt', a.id, 'told', p_told, 'when', w, 'times', to_jsonb(picks), 'options', opts), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_offer', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

-- Move it, or first ask for a YES to the exact fee / higher estimate. p_yes = what they already said yes to.
create or replace function private.move_do(c public.clients, p_phone text, p_appt uuid, p_start text, p_told timestamptz, w jsonb, p_yes jsonb)
returns boolean language plpgsql security definer set search_path to '' as $function$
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

create or replace function private.text_move(c public.clients, p_phone text, p_body text, p_at timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; w jsonb; src jsonb := '{}'; m text[]; k int; appt uuid; told timestamptz; pets uuid[]; ids uuid[]; opts text := ''; n int := 0; r record; sday date; curt text;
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
      if t ~ '^(#|option |number )?[1-3][.!)]*$' then
        appt := (s.data -> 'appts' ->> (substring(t from '[1-3]')::int - 1))::uuid;
        if appt is null then return false; end if;
        return private.move_offer(c, p_phone, appt, told, s.data -> 'when');
      end if;
    end if;
    if t ~ '^(keep|keep it|keep it as is|leave it|no|n|nope|no thanks|no thank you|no,? keep it|never ?mind|nvm)[.! ]*$' then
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
      if t ~ '^(yes|yep|yeah|yup|sure|ok|okay|perfect|sounds good|great|that works|works for me|yes please|[4-9])[ .!👍]*$' then
        return private.helper_reply('which_time', c, p_phone, jsonb_build_object('options', s.data ->> 'options',
          'pick', case jsonb_array_length(s.data -> 'times') when 1 then '1' when 2 then '1 or 2' else '1, 2 or 3' end)) is not null;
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

  -- Asking to move. Not: "is there a fee to move?", "change my number", "move all", someone else's words.
  -- "Can Mochi come Friday instead?" with a visit booked means moving it (unless we were just offering times for a new one).
  if t ~ '\minstead\M' and private.text_when(t) <> '{}' and s.phone is null
     and not exists (select 1 from public.text_sessions x where x.phone = p_phone and x.kind in ('offer', 'ask_day', 'which_pet') and x.updated_at > now() - interval '3 hours')
     and exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()) then
    null;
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
    opts := opts || case when n > 1 then ', ' else '' end || n || ') ' || coalesce(r.v ->> 'pet', 'Visit') || ' ' || (r.v ->> 'when');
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
    elsif not w ?| array['days', 'from'] and (w ?| array['after', 'before', 'near'] or t ~ '\m(that|same) day\M') then
      -- Only a time: the same day.
      w := w || jsonb_build_object('days', jsonb_build_array(sday));
      if not w ?| array['after', 'before', 'near'] and t ~ '\mlater\M' then w := w || jsonb_build_object('after', curt);
      elsif not w ?| array['after', 'before', 'near'] and t ~ '\mearlier\M' then w := w || jsonb_build_object('before', curt); end if;
    end if;
    return private.move_offer(c, p_phone, ids[1], p_at, w);
  end if;
  if private.helper_reply('move_which', c, p_phone, jsonb_build_object('options', opts, 'pick', case n when 2 then '1 or 2' else '1, 2 or 3' end)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'move_which', jsonb_build_object('appts', to_jsonb(ids), 'told', p_at, 'when', w), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'move_which', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

update public.app_settings set value = value || jsonb_build_object(
  'move_times', '{pet}''s {service} is booked {when}. {fee_line} Open times: {options}. Reply {pick} to move it, or KEEP to leave it as is.',
  'move_other', '{pet}''s {service} is booked {when}. {fee_line} Nothing is open {dayw}. Closest: {options}. Reply {pick} to move it, or KEEP to leave it as is.',
  'move_day', 'Sure, {first}! {pet}''s {service} is booked {when}. {fee_line} Which day would you like instead? Text a day (e.g. "Thursday after 2"), NEXT for our next openings, or KEEP to leave it as is. More times: {link}',
  'move_which', 'Which visit would you like to move, {first}? {options}. Reply {pick}. For a different one: {link}',
  'move_confirm', 'Move {pet}''s {service} from {when} to {new}? {fee_line} {price_line}Reply YES to move it, or KEEP to leave it as is.',
  'move_done', 'Done, {first}! {pet}''s {service} is now {day} at {time}. {fee_line}Need a change? {link}',
  'move_fee_none', 'There''s no fee to move it.',
  'move_fee_due', 'That''s less than {hours} hours'' notice, so a {fee} fee (HST included) applies and is added to your next visit.',
  'move_fee_courtesy', 'That''s less than 48 hours'' notice, but as a one-time courtesy the {fee} fee is waived.',
  'move_fee_pass', 'That''s less than 48 hours'' notice. Your Life Happens Pass covers the {fee} fee, so there''s nothing to pay.',
  'move_price', 'The estimate goes from {was} to {price} + HST. ')
 where key = 'helper_templates';

-- The text entry point, unchanged except for the new step after cancelling.
CREATE OR REPLACE FUNCTION public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text;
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

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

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
