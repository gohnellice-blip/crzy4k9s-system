-- Pawdrey made easy (Ellice, Dec 29: "super intuitive and easy for everyone using it", no AI, no new subscription).
-- Fixed wording and rules only. Every price and time still comes from the same functions the website uses.
--   1. The hello offers 1, 2, 3 (book, move or cancel, prices).
--   2. Pets and services are picked by number too.
--   3. Common questions get an answer taken from the blog posts, with a link to read more (web/app.js opens ?post=...).
--   4. Texts Pawdrey couldn't answer are listed for staff on the Texts screen.
-- Safe to run twice. To undo: rename private.text_helper_core back to private.text_helper.

-- 1. The texts Pawdrey didn't get ---------------------------------------------------------------------------------------

create table if not exists public.helper_missed (
  message_id uuid primary key references public.messages (id) on delete cascade,
  created_at timestamptz not null default now(),
  problem text,                 -- set when the helper hit an error rather than not understanding
  answer text,                  -- what staff would like it to say next time
  done_at timestamptz,
  done_by uuid
);
alter table public.helper_missed enable row level security;
revoke all on public.helper_missed from public, anon, authenticated;

create or replace function public.staff_helper_missed()
returns table (id uuid, client_id uuid, phone text, name text, body text, at timestamptz)
language sql stable security definer set search_path to '' as $function$
  select h.message_id, m.client_id, m.phone, coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), ''), m.phone), m.body, m.created_at
    from public.helper_missed h join public.messages m on m.id = h.message_id left join public.clients c on c.id = m.client_id
   where private.is_staff() and h.done_at is null and h.created_at > now() - interval '60 days'
   order by m.created_at desc limit 50
$function$;
revoke all on function public.staff_helper_missed() from public, anon;
grant execute on function public.staff_helper_missed() to authenticated;

create or replace function public.staff_helper_missed_done(p_id uuid, p_answer text default null)
returns void language plpgsql security definer set search_path to '' as $function$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.helper_missed set answer = left(nullif(btrim(coalesce(p_answer, '')), ''), 600), done_at = now(), done_by = auth.uid()
   where message_id = p_id;
end;
$function$;
revoke all on function public.staff_helper_missed_done(uuid, text) from public, anon;
grant execute on function public.staff_helper_missed_done(uuid, text) to authenticated;

-- 2. Common questions ---------------------------------------------------------------------------------------------------

-- Which common question a text asks (a key in helper_templates, "faq_..."), or null. Health worries, asking for a person and
-- anything about a day or a price are never answered from here.
create or replace function private.text_question(t text)
returns text language sql stable set search_path to '' as $function$
  select case
    when t ~ '\m(human|sick|vomit|bleed|blood|got cut|nick|injur|hurt|limp|rash|infect|itch|scratch|lump|bite|bitten|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse|how much|price|cost)|\m(bit (him|her|me|someone|my|a)|bites|snap(s|ped)|growl)\M' then null
    when length(t) > 240 then null
    when t ~ '^(hi|hey|hello)?[,! ]*(i''?m|we''?re|we are|i am|just) (here|outside|arrived|at the door|out front)( now| for| with|[.,!? ]*$)' or t ~ '\mdoor (is |was )?locked\M'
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

-- 3. Choosing by number --------------------------------------------------------------------------------------------------

-- "2", "#2", "2 please" = 2. Anything else = null.
create or replace function private.text_number(t text)
returns integer language sql immutable set search_path to '' as $function$
  select substring(t from '^(?:#|no\.? ?|number |option )?(\d{1,2})[ .,!)]*(?:please|pls|thanks|thank you|thx)?[ .!]*$')::int
$function$;

create or replace function private.pick_words(n integer)
returns text language sql immutable set search_path to '' as $function$
  select case n when 1 then '1' when 2 then '1 or 2' when 3 then '1, 2 or 3' else '1 to ' || n end
$function$;

-- The client's pets in the order they are listed in a text.
create or replace function private.pet_list(p_client uuid)
returns uuid[] language sql stable security definer set search_path to '' as $function$
  select coalesce(array_agg(p.id order by p.name, p.id), '{}') from public.pets p
   where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
$function$;

-- "1) Biscuit, 2) Mochi, 3) both" for the which-pet question.
create or replace function private.pet_menu(p_client uuid)
returns jsonb language sql stable security definer set search_path to '' as $function$
  select jsonb_build_object('pick', private.pick_words(count(*)::int + 1),
           'petlist', string_agg(n || ') ' || p.name, ', ' order by n) || ', ' || (count(*) + 1) || ') ' || case when count(*) = 2 then 'both' else 'all of them' end)
    from unnest(private.pet_list(p_client)) with ordinality x(id, n) join public.pets p on p.id = x.id
$function$;

create or replace function private.text_ask(p_phone text, p_client uuid, p_kind text, p_data jsonb)
returns void language sql security definer set search_path to '' as $function$
  insert into public.text_sessions (phone, client_id, kind, data, updated_at) values (p_phone, p_client, p_kind, jsonb_strip_nulls(p_data), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = excluded.kind, data = excluded.data, updated_at = now()
$function$;

-- "What would you like for Mochi?" with only the services we're sure fit every pet chosen.
create or replace function private.ask_service(c public.clients, p_phone text, p_pets uuid[], p_want text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare k text; x uuid; svcs uuid[]; seen text[] := '{}'; kinds text[] := '{}'; opts text := ''; say text; names text; n int := 0;
begin
  select string_agg(p.name, ' & ' order by array_position(p_pets, p.id)) into names from public.pets p where p.id = any (p_pets);
  if not private.client_ready(c) then
    delete from public.text_sessions where phone = p_phone;
    return private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', names)) is not null;
  end if;
  foreach k in array array['usual', 'groom', 'bath', 'ebb', 'nails', 'nails_plus'] loop
    svcs := '{}';
    foreach x in array p_pets loop svcs := svcs || private.text_kind_service(x, k); end loop;
    if array_position(svcs, null) is not null or svcs::text = any (seen) then continue; end if;
    select case when count(distinct private.service_say(s)) = 1 then min(private.service_say(s)) end into say from unnest(svcs) s;
    if k = 'usual' then say := 'the usual' || coalesce(' (' || say || ')', ''); end if;
    if say is null then continue; end if;
    n := n + 1; seen := seen || svcs::text; kinds := kinds || k;
    opts := opts || n || ') ' || say || ', ';
  end loop;
  if n = 0 then
    delete from public.text_sessions where phone = p_phone;
    return private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', names)) is not null;
  end if;
  opts := opts || (n + 1) || ') something else';
  perform private.text_ask(p_phone, c.id, 'which_service', jsonb_build_object('pets', to_jsonb(p_pets), 'kinds', to_jsonb(kinds), 'want', p_want));
  return private.helper_reply('which_service', c, p_phone, jsonb_build_object('pet', names, 'options', opts, 'pick', private.pick_words(n + 1))) is not null;
end;
$function$;

-- 1 or 3 from the hello: straight to the service with one pet, otherwise which pet first.
create or replace function private.ask_pet(c public.clients, p_phone text, p_want text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare pets uuid[] := private.pet_list(c.id);
begin
  if cardinality(pets) = 0 then return private.helper_reply('needs_details', c, p_phone, '{"pet": "your pet"}') is not null; end if;
  if cardinality(pets) = 1 then return private.ask_service(c, p_phone, pets, p_want); end if;
  perform private.text_ask(p_phone, c.id, 'which_pet', jsonb_build_object('menu', true, 'want', p_want));
  return private.helper_reply('which_pet', c, p_phone) is not null;
end;
$function$;

-- 4. The helper: numbers and common questions first, then everything it already understood --------------------------------

do $do$
begin
  if to_regprocedure('private.text_helper_core(public.clients, text, text)') is null then
    alter function private.text_helper(public.clients, text, text) rename to text_helper_core;
  end if;
end $do$;

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; k int := private.text_number(t); q text; pets uuid[]; x uuid; kind text;
        last_out text; ok boolean; bad text; site text := coalesce(private.texting() ->> 'site', 'https://app.crzy4k9s.ca/');
begin
  if c.id is not null then
    select * into s from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours';
    select m.template into last_out from public.messages m
     where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft') and m.created_at > now() - interval '24 hours'
     order by m.created_at desc limit 1;

    -- Changed their mind: nothing more to ask.
    if s.kind in ('which_service', 'menu_change') and t ~ '^(no thanks|no thank you|no|nope|never ?mind|nvm|not now)[ .!]*$' then
      delete from public.text_sessions where phone = p_phone;
      return true;
    end if;
    -- Which pet?
    if s.kind = 'which_pet' then
      pets := private.pet_list(c.id);
      if k is not null then
        if k < 1 or k > cardinality(pets) + 1 then return private.helper_reply('which_pet', c, p_phone) is not null; end if;
        if k <= cardinality(pets) then pets := pets[k:k]; end if;
        if coalesce((s.data ->> 'menu')::boolean, false) then return private.ask_service(c, p_phone, pets, s.data ->> 'want'); end if;
        perform private.text_ask(p_phone, c.id, 'which_pet', s.data || jsonb_build_object('pets', to_jsonb(pets)));
        return private.text_helper_core(c, p_phone, case when s.data ->> 'want' = 'price' then 'how much' else 'book' end);
      elsif coalesce((s.data ->> 'menu')::boolean, false) then
        pets := private.text_pets(c.id, t);
        if t ~ '^(both|all|all of them|everyone)[ .!]*$' then pets := private.pet_list(c.id); end if;
        if coalesce(cardinality(pets), 0) > 0 and private.text_kind(t) is null and private.text_when(t) = '{}' and t !~ '\?' then
          return private.ask_service(c, p_phone, pets, s.data ->> 'want');
        end if;
      end if;

    -- Which service?
    elsif s.kind = 'which_service' then
      select array_agg(v::uuid order by n) into pets from jsonb_array_elements_text(s.data -> 'pets') with ordinality z(v, n);
      if k is not null then
        kind := s.data -> 'kinds' ->> (k - 1);
        if k = jsonb_array_length(s.data -> 'kinds') + 1 then
          delete from public.text_sessions where phone = p_phone;
          return private.helper_reply('other_service', c, p_phone) is not null;
        elsif k < 1 or kind is null then
          return private.ask_service(c, p_phone, pets, s.data ->> 'want');
        end if;
      elsif t !~ '\?' and t !~ '^(how|what|why|when|who|do|does|is|are|can|could)\M' and coalesce(cardinality(private.text_pets(c.id, t)), 0) = 0 then
        kind := private.text_kind(t);
      end if;
      if kind is not null and s.data ->> 'want' = 'price' then
        -- After the estimate, naming a day books that same service.
        perform private.text_ask(p_phone, c.id, 'ask_day', jsonb_build_object('pets', to_jsonb(pets), 'kind', kind));
        foreach x in array pets loop
          if kind = 'other' or private.estimate_held(x) or private.service_price(x, private.text_kind_service(x, kind), private.local_date(now()), private.days_late_for(x, private.local_date(now()))) is null then
            delete from public.text_sessions where phone = p_phone;
            return private.helper_reply('handoff', c, p_phone) is not null;
          end if;
        end loop;
        foreach x in array pets loop perform private.text_price(c, p_phone, x, kind); end loop;
        return true;
      elsif kind is not null then
        perform private.text_ask(p_phone, c.id, 'ask_day', jsonb_build_object('pets', to_jsonb(pets), 'kind', kind));
        -- A day in the same text ("nails Thursday") is used; otherwise the next openings.
        return private.text_helper_core(c, p_phone, case when k is null and private.text_when(t) <> '{}' then p_body else 'next' end);
      end if;
      -- Something else in words ("Thursday after 2", "nails for Mochi"): the pets still count.
      if private.text_when(t) <> '{}' or private.text_kind(t) is not null and private.text_question(t) is null and t !~ '^(how|what|why)\M' then perform private.text_ask(p_phone, c.id, 'ask_day', jsonb_build_object('pets', to_jsonb(pets))); end if;

    -- Move or cancel?
    elsif s.kind = 'menu_change' and k in (1, 2) then
      delete from public.text_sessions where phone = p_phone;
      if k = 1 then ok := private.text_move(c, p_phone, 'move my appointment', now());
      else ok := private.text_cancel(c, p_phone, 'cancel my appointment', now()); end if;
      return ok or private.helper_reply('handoff', c, p_phone) is not null;
    end if;

    -- 1, 2 or 3 right after the hello
    if k between 1 and 3 and last_out in ('busy', 'after_hours', 'helper_menu', 'passed') then
      if k = 1 then return private.ask_pet(c, p_phone, 'book'); end if;
      if k = 3 then return private.ask_pet(c, p_phone, 'price'); end if;
      if not exists (select 1 from public.appointments a where a.client_id = c.id and a.status in ('booked', 'requested') and a.starts_at > now()) then
        return private.helper_reply('no_appt', c, p_phone, '{"pet": "my pet"}') is not null;
      end if;
      perform private.text_ask(p_phone, c.id, 'menu_change', '{}');
      return private.helper_reply('menu_change', c, p_phone) is not null;
    end if;
    -- "Menu", or another "hi" soon after the hello
    if t ~ '^(menu|main menu|options|start over)[.!? ]*$'
       or (t ~ '^(hi|hello|hey|hi there|hey there|hello there|good (morning|afternoon|evening))[.!👋 ]*$' and s.kind is distinct from 'staff'
           and exists (select 1 from public.messages m where m.phone = p_phone and m.template in ('busy', 'after_hours') and m.status not in ('cancelled', 'skipped', 'draft')
                         and m.created_at > now() - interval '3 hours')) then
      delete from public.text_sessions z where z.phone = p_phone and z.kind not in ('human', 'staff');
      return private.helper_reply('menu', c, p_phone) is not null;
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
  -- Not understood: on the staff list, unless it's only a hello or a yes/no, or Shauntra or Ellice are already talking with them.
  if not ok and (bad is not null or (t ~ '[a-z]{3}' and t !~ '^(hi|hello|hey|hi there|hey there|hello there|good (morning|afternoon|evening)|yes|no|nope|yep|yeah|confirm(ed)?)[.!👋 ]*$'
       and not exists (select 1 from public.text_sessions z where z.phone = p_phone and z.kind in ('staff', 'human') and z.updated_at > now() - interval '3 hours'))) then
    insert into public.helper_missed (message_id, problem)
    select m.id, bad from public.messages m where m.phone = p_phone and m.direction = 'incoming' and m.body = p_body order by m.created_at desc limit 1
    on conflict (message_id) do nothing;
  end if;
  return ok;
end;
$function$;

-- The which-pet question always lists the pets with numbers.
do $do$
declare d text := pg_get_functiondef('private.helper_reply(text, public.clients, text, jsonb, boolean)'::regprocedure);
begin
  if d not like '%private.pet_menu%' then
    if d not like '%  body := private.helper_text(p_key);%' then raise exception 'helper_reply has changed: update this migration'; end if;
    execute replace(d, '  body := private.helper_text(p_key);',
      '  if p_key = ''which_pet'' and c.id is not null then p_vars := p_vars || coalesce(private.pet_menu(c.id), ''{}''); end if;' || chr(10) || '  body := private.helper_text(p_key);');
  end if;
end $do$;

-- 5. The wording ----------------------------------------------------------------------------------------------------------

update public.app_settings set value = value || jsonb_build_object(
  'busy', 'Hi, I''m Pawdrey 🐾, an automated helper Ellice designed to help 24/7! We''re with pets right now. Reply 1 to book, 2 to move or cancel, 3 for prices, or just ask me. If I can''t help, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
  'after_hours', 'Hi, I''m Pawdrey 🐾, an automated helper Ellice designed to help 24/7! We''re closed right now. Reply 1 to book, 2 to move or cancel, 3 for prices, or just ask me. If I can''t help, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)')
 where key = 'text_templates';

update public.app_settings set value = value || jsonb_build_object(
  'menu', 'Hi {first}! Reply 1 to book, 2 to move or cancel, 3 for prices, or just ask me.',
  'which_pet', 'Happy to help, {first}! Which pet? {petlist}. Reply {pick}.',
  'which_service', 'What would you like for {pet}? {options}. Reply {pick}.',
  'other_service', 'Everything we offer is here: {link} Or tell me what you need, and I''ll pass it to Shauntra and Ellice if I can''t help.',
  'menu_change', 'Sure, {first}! Reply 1 to move a visit or 2 to cancel one.',
  'faq_door', 'Please ring the bell! Our door stays locked, even during open hours, so the pet on the table gets our full attention. We may need a moment to reach the door.',
  'faq_sedate', 'We can''t sedate pets. Only a vet can give or prescribe that. Every visit is one-on-one, we take breaks, and we stop if they''re too stressed. If your vet has prescribed something, follow their instructions and tell us when you book. {post}',
  'faq_meds', 'We don''t give medication. Please give any medication before your visit, and tell us if anything has changed.',
  'faq_mats', 'Don''t panic, and please put the scissors down! Mats often sit tight against the skin, so it''s easy to cut skin by mistake. If there''s more than a spot or two, or it won''t come out easily, book a visit and we''ll go over the options with you. {post}',
  'faq_flakes', 'Flakes are common, and they''re a sign the skin isn''t at its best. We look at the skin at every visit and tell you what we see. If they keep coming back, or the skin is red, scabby or smells, please see your vet first. {post}',
  'faq_often', 'Every 3 weeks is perfect, every 4 is great for most coats, and every 6 is good. We don''t book full service further apart than 6 weeks, but our single services and monthly programs are here for you too. {post}',
  'faq_nails_often', 'Dogs: at least once a month. Cats: every 3 to 4 weeks works well for most. {post}',
  'faq_glands', 'We don''t express anal glands. They''re inside the body, so your vet is the right person to look. Scooting, licking or trouble going to the bathroom are all reasons to call them. {post}',
  'faq_teeth', 'We don''t brush teeth. Brushing works because it''s daily, so once every few weeks can''t keep up. Ask your vet to check their mouth first, then brush at home with a toothpaste made for pets. {post}',
  'faq_stay', 'Most pets do better when their person isn''t there. For short visits like nail trims and Puppies & Kittens 2, you''re welcome to wait in the front room. Cats are groomed in our enclosed cat room, so watching isn''t possible for cats. {post}',
  'faq_bring', 'Just your pet, and treats if you like! We have toys, blankets and comfy beds here. {post}',
  'faq_long', 'About an hour for cats and roughly 1.5 hours for small dogs. Large, complex or matted pets can take three hours or more. Your pet sets the pace, and we''ll text you when they''re ready. {post}',
  'faq_vaccines', 'Yes, rabies vaccination is required, unless your vet has given an exemption. Puppies and kittens can start after their first set of vaccines.',
  'faq_puppy', 'The ideal start is around 3 months, or when your vet says it''s safe, once they''ve had their first set of vaccines. The first visit is short, and complimentary up to 5 months. {post}',
  'faq_catbath', 'Not every cat, but many greatly benefit. Long-haired, older, heavier and hairless cats often need help keeping their skin and coat clean and comfortable. {post}',
  'faq_shed', 'They all shed, and shedding well is a sign of healthy skin. Some coats need more help letting go of old hair than others. If shedding ever stops, let us know and check with your vet. {post}',
  'faq_nervous', 'That''s completely understandable! Every visit is one-on-one and at your pet''s pace. We take breaks, let them settle, and stop if they''re too stressed. We''ll always tell you how it went. {post}')
 where key = 'helper_templates';
