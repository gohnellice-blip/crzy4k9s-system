-- Pawdrey answers more of what clients really ask (practice chat with Ellice, Dec 30).
--   1. "Do I have anything booked?" and its cousins answer with the booked visits instead of starting a booking.
--   2. "When was Mochi last in?" answers with the last visit.
--   3. A close typo of a pet's name ("miocho") still finds the pet; "my cat"/"a cat" picks the only cat.
--   4. Right after a health worry, "can I come in?" stays with that worry instead of starting a booking.
--   5. "Either" or "any" answers "which pet?" the same as "both".
--   6. "How much will it be?" with one visit booked gives that visit's estimate.
-- Fixed wording and rules only: no AI, no new subscription. Safe to run twice.
-- To undo: re-create these functions and templates from 20261230110000.

-- How far apart two words are (letters added, dropped or swapped), for pet-name typos. No extension needed.
create or replace function private.edit_distance(a text, b text)
returns int language plpgsql immutable set search_path to '' as $function$
declare la int := length(a); lb int := length(b); prev int[]; cur int[]; i int; j int;
begin
  if a = b then return 0; end if;
  prev := array(select generate_series(0, lb));
  for i in 1 .. la loop
    cur := array_fill(0, array[lb + 1]); cur[1] := i;
    for j in 1 .. lb loop
      cur[j + 1] := least(prev[j + 1] + 1, cur[j] + 1, prev[j] + case when substr(a, i, 1) = substr(b, j, 1) then 0 else 1 end);
    end loop;
    prev := cur;
  end loop;
  return prev[lb + 1];
end;
$function$;

-- "a, b and c"
create or replace function private.and_list(p text[])
returns text language sql immutable set search_path to '' as $function$
  select case when coalesce(cardinality(p), 0) < 2 then p[1]
              else array_to_string(p[1:cardinality(p) - 1], ', ') || ' and ' || p[cardinality(p)] end
$function$;

CREATE OR REPLACE FUNCTION private.text_pets(p_client uuid, t text)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record; found uuid[] := '{}'; n int; rest text := t; sp record; fz uuid[];
        common text[] := array['test','the','and','sir','miss','mister','lady','lord','baby','little','big','old','boy','girl','day','will','may','can',
          'free','spot','dog','cat','pet','pup','puppy','kitten','kitty','king','queen','prince','princess','for','you','our','her','his','him','not','get',
          'today','tomorrow','monday','tuesday','wednesday','thursday','friday','saturday','sunday','week','weekend','month','afternoon','evening','tonight',
          'visit','visits','appointment','appointments','appt','appts','booked','booking','groomed','grooming','come','coming','open','opening','much','what',
          'when','where','there','here','have','need','want','would','could','should','about','just','like','know','think','still','been','being','alive','well',
          'with','that','this','does','came','last','first','soon','back','home','love','they','them','then','than','your','sure','okay','yes','thanks','thank',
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
  -- A close typo of one pet's name ("miocho" for Mochi): same first letter, at most 2 letters off, and only one pet fits.
  select array_agg(distinct id) into fz from (
    select p.id from public.pets p,
      lateral regexp_split_to_table(regexp_replace(lower(p.name), '^test\s+', ''), '[^a-z0-9]+') nm,
      lateral regexp_split_to_table(t, '[^a-z0-9]+') wd
    where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
      and length(nm) >= 4 and length(wd) >= 4 and left(nm, 1) = left(wd, 1) and nm <> wd
      and not (wd = any (common)) and abs(length(nm) - length(wd)) <= 2 and private.edit_distance(nm, wd) <= 2) z;
  if cardinality(fz) = 1 then return fz; end if;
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
  -- "the cat", "a cat nail trim", "my dog": the only pet of that kind; "the cats" with two cats: both of them.
  for sp in select * from (values ('dog', '(dogs?|doggy|pupp?(y|ies)|pups?)', '(dogs|pups|puppies)'),
                                  ('cat', '(cats?|kitty|kitties|kittens?)', '(cats|kitties|kittens)')) v(s, rx, prx) loop
    if t ~ ('\m' || sp.rx || '(''s)?\M') then
      select count(*) into n from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = sp.s;
      if n = 1 or (n = 2 and t ~ ('\m' || sp.prx || '\M')) then
        found := found || array(select p.id from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species = sp.s order by p.name);
      end if;
    end if;
  end loop;
  return coalesce(found, '{}');
end;
$function$
;

CREATE OR REPLACE FUNCTION private.text_helper_core(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; pets uuid[]; npets int; petname text; petlist text; a public.appointments; g text;
        kind text; w jsonb; k int; follow boolean; named boolean; est text; x uuid; price numeric; want text; declined boolean := false; n2 int; lst text[]; lastat timestamptz;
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
  follow := s.kind in ('offer', 'which_pet', 'ask_day') and s.client_id = c.id;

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
$function$
;

CREATE OR REPLACE FUNCTION private.text_helper(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; q text; ok boolean; bad text; site text := coalesce(private.texting() ->> 'site', 'https://app.crzy4k9s.ca/');
        hello text := '^(hi|hello|hey|hi there|hey there|hello there|hi again|good (morning|afternoon|evening))( (ladies|pawdrey|ellice|shauntra|guys))?[.!?👋 ]*$';
begin
  if c.id is not null then
    select * into s from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours';
    -- Which pet? "All of them" is every pet; a number can't be a pet, so we ask again.
    if s.kind = 'which_pet' and t ~ '^(both|all|all (of them|\d|three|four)|everyone|either( one| of them)?|any( one| of them)?|whichever|whatever|(i )?don''?t (mind|care)|doesn''?t matter)( is fine| works)?( please)?[ .?!]*$' then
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
$function$
;

-- The wording (shown to Ellice Dec 30)
update public.app_settings set value = value || jsonb_build_object(
  'booked_list', '{hi}You have {n} visits booked: {list}. Need a change? {link}',
  'booked_many', '{hi}You have {n} visits booked. The next is {next}. See them all: {link}',
  'last_visit', '{hi}{pet}''s last visit with us was {day}.',
  'no_past', '{hi}I don''t see a past visit for {pet} in our records, so I''ve passed this to Shauntra and Ellice. They''ll reply as soon as they can.',
  'health_follow', 'Shauntra and Ellice have your message and will reply as soon as they can. If it''s an emergency, please call your vet or the nearest emergency vet right away.')
where key = 'helper_templates';
