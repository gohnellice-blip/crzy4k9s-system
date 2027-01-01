-- =====================================================================
-- Words from our clients (Ellice OK'd "build it", Jan 1, 2027).
--
-- Plain English:
-- * Clients who have had a finished visit can write what went well and what could be better, once per
--   visit day. Other clients can add ONE comment under it, which they can change or take down.
-- * Everything, good or bad, goes up at 9 the next morning, so there is time to cool off or to call.
--   A change waits until the next morning too.
-- * The word check runs here, so no screen can skip it: name-calling, phone numbers and emails are sent
--   back to be changed, slurs and threats are refused, and doubtful ones wait until staff read them.
--   Plain criticism is never stopped or held.
-- * Staff can reply once, ask for a wrong fact to be fixed (hidden meanwhile, 7 days), and hide threats or
--   private details right away. Spam, fakes and unfixed wrong facts stay or go by TWO staff agreeing.
--   Everything hidden is kept, with a history of who did what.
-- * Staff can stop one person from writing. One switch ("client_words") shows or hides the whole thing.
--   It is OFF when this is merged: clients see nothing new.
-- * No texts are ever sent. No visit, price, fee or booking changes. Safe to run twice.
-- =====================================================================

insert into public.app_settings (key, value) values ('client_words', 'false') on conflict (key) do nothing;

create or replace function private.words_on() returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'client_words'), false);
$$;

-- A row with no parent is what a client wrote about a visit; a row with a parent is a comment under it.
create table if not exists public.client_words (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.client_words (id) on delete cascade,
  client_id uuid not null references public.clients (id) on delete cascade,
  visit_day date,
  well text, better text, body text,
  name_line text,                          -- only with their own tick; empty = "A client"
  state text not null default 'ok' check (state in ('ok', 'held', 'asked', 'hidden')),
  reason text check (reason in ('untrue', 'threats', 'private', 'spam', 'fake')),
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  goes_up_at timestamptz not null,
  withdrawn_at timestamptz,
  state_at timestamptz not null default now(),
  record_says text, client_says text, asked_at timestamptz, respond_by date,
  votes uuid[] not null default '{}',
  reply text, reply_name text, reply_at timestamptz,
  seen_at timestamptz,
  check (case when parent_id is null then visit_day is not null and body is null and coalesce(well, better) is not null
              else body is not null and well is null and better is null end),
  check (coalesce(char_length(well), 0) <= 1500 and coalesce(char_length(better), 0) <= 1500 and coalesce(char_length(body), 0) <= 600
     and coalesce(char_length(reply), 0) <= 800 and coalesce(char_length(record_says), 0) <= 600 and coalesce(char_length(client_says), 0) <= 600)
);
create unique index if not exists client_words_one_per_visit on public.client_words (client_id, visit_day) where parent_id is null;
create unique index if not exists client_words_one_comment on public.client_words (client_id, parent_id) where parent_id is not null;
create index if not exists client_words_parent on public.client_words (parent_id);

-- Proof: the exact words, who and when. Kept even if the row above goes.
create table if not exists public.client_words_history (
  id bigint generated always as identity primary key,
  word_id uuid not null, at timestamptz not null default now(),
  client_id uuid, client_name text, by_name text, action text not null, detail text, words text
);
create index if not exists client_words_history_word on public.client_words_history (word_id);
create index if not exists client_words_history_client on public.client_words_history (client_id, at);
create table if not exists public.client_words_blocks (
  client_id uuid primary key references public.clients (id) on delete cascade, at timestamptz not null default now(), by_name text
);
-- When the Home card last asked, so it stays a few times a year at most.
create table if not exists public.client_words_asks (
  client_id uuid primary key references public.clients (id) on delete cascade,
  visit_day date not null, asked_at timestamptz not null default now(), dismissed boolean not null default false
);
-- Nobody reads these tables directly: only the functions below do.
do $$ declare t text; begin
  foreach t in array array['client_words', 'client_words_history', 'client_words_blocks', 'client_words_asks'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- When two client records are merged, their words (and a stop) go along.
create or replace function private.words_follow_merge() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.merged_into is not null and old.merged_into is null then
    update public.client_words w set client_id = new.merged_into where w.client_id = new.id and not exists (
      select 1 from public.client_words k where k.client_id = new.merged_into
         and k.parent_id is not distinct from w.parent_id and k.visit_day is not distinct from w.visit_day);
    insert into public.client_words_blocks (client_id, at, by_name)
      select new.merged_into, at, by_name from public.client_words_blocks where client_id = new.id on conflict do nothing;
    insert into public.client_words_asks (client_id, visit_day, asked_at, dismissed)
      select new.merged_into, visit_day, asked_at, dismissed from public.client_words_asks where client_id = new.id on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists clients_words_follow_merge on public.clients;
create trigger clients_words_follow_merge after update of merged_into on public.clients for each row execute function private.words_follow_merge();

-- ---------- the word check: ok, insult, private (phone or email), stop (slur or threat), held (someone should read it) ----------
-- Slurs are kept as fingerprints, so the words themselves aren't printed in public code.
-- Keep this list narrow. "Maine Coon", "eye gook", "the clipper burned her" and "I felt stupid" must always pass.
create or replace function private.words_check(p text) returns text language plpgsql immutable set search_path = '' as $$
declare
  t text := regexp_replace(lower(translate(coalesce(p, ''), '’‘', '''''')), '\s+', ' ', 'g');
  plain text := translate(t, '013457@$!', 'oieastasi');
  us text := '(you|u|ya|your|ellice|shauntra)';
  prints text[] := (select coalesce(array_agg(distinct left(md5(w), 12)), '{}') from (
    select regexp_split_to_table(t, '[^a-z]+') w union select regexp_split_to_table(plain, '[^a-z]+')) x where w <> '');
begin
  if prints && array[
    '2b5a15d9f8f1',
    '9cf5fe74d04d',
    'c592eff5625d',
    'cb205edee16b',
    'bf4b7336538d',
    '038e807e75bb',
    'fcc961a36cca',
    '4a7bc11ea8e4',
    '066fc7b468bb',
    '6d892e8e395f',
    '9271d6eecedd',
    '3d3817de53ed',
    'c35312fb3a7e',
    'bf4b3ba0692b',
    '2d2b0783a2ca',
    '4817b427887a',
    '37eee4e91ccb',
    'caa9176f29c3',
    '1d123b3c5603',
    '9caca7f2d136',
    'cfc4489a4710',
    '5c157ce616cf',
    'bdd7c9d7e041',
    'a37620bc5641',
    '7a4da5e0170f',
    'f9e06fb9d5ff',
    '032e5aeaf28a',
    '848908bf8a95',
    'a066ac9d2178'] then return 'stop'; end if;
  if t ~ ('\m(i|we)(''?ll| will|''?m going to| am going to|''?re going to|''?m gonna| should| want to|''?m coming to) (\w+ )?(kill|hurt|shoot|stab|strangle|punch|beat|burn) ' || us || '\M')
     or t ~ '\mkill (yourself|urself|yourselves)\M'
     or t ~ ('\m(hope|wish) ' || us || '( both| all)? (die|get (shot|stabbed|raped|killed|cancer))\M')
     or t ~ '\mburn (your|the|that) (shop|salon|place|house|business)( down)?\M'
     or t ~ '\mi know where (you|u|ellice|shauntra) lives?\M'
     or t ~ ('\mrape ' || us || '\M') then return 'stop'; end if;
  if t ~ '\m(idiots?|morons?|imbeciles?|assholes?|arseholes?|bitch(es)?|bastards?|scumbags?|dumbass(es)?|jackass(es)?|dickheads?|douchebags?|cunts?|whores?|sluts?|pieces? of (shit|crap|garbage))\M'
     or plain ~ '\m(assholes?|bitch(es)?|cunts?|whores?)\M' then return 'insult'; end if;
  if t ~ '(^|\D)(\+?1[ .-]*)?\(?\d{3}\)?[ .-]*\d{3}[ .-]*\d{4}(\D|$)' or t ~ '[a-z0-9._%+-]+@[a-z0-9-]+\.[a-z]{2,}' then return 'private'; end if;
  if prints && array[
    'f5ab462e064d',
    'b9da657f3b91',
    '55c07f5e3965',
    'fe557e0df2aa',
    '7990139b8697',
    '47cc5ebe9e62',
    '0fc54732b7e7',
    '41cb610fdc67',
    'd855ac619827',
    '6899847968d3',
    '2ea43ddb53da',
    '8513e41172d9',
    '2ea76074f435',
    '89116b7f25f9',
    'ef3d0c75bead',
    '7cd64dfef74a',
    'dae7d4d46fc4',
    'd10cfbe9939b'] then return 'held'; end if;
  if t ~ ('\m(die|kill|shoot|stab|strangle|punch|rape|gun)\M.{0,40}\m' || us || '\M') or t ~ ('\m' || us || '\M.{0,40}\m(die|kill|shoot|stab|strangle|punch|rape|gun)\M')
     or t ~ '\m(watch your backs?|come after you|coming for you|get what''?s coming|you(''?ll| will) (pay|be sorry|regret))\M'
     or t ~ '[a-z][*#]+[a-z]' or t ~ '(https?://|www\.)' then return 'held'; end if;
  return 'ok';
end $$;

-- ---------- small helpers ----------
create or replace function private.words_next_morning() returns timestamptz language sql stable set search_path = '' as $$
  select ((now() at time zone 'America/Toronto')::date + 1 + time '09:00') at time zone 'America/Toronto';
$$;
create or replace function private.words_log(w public.client_words, p_by text, p_action text, p_detail text default null) returns void
language sql security definer set search_path = '' as $$
  insert into public.client_words_history (word_id, client_id, client_name, by_name, action, detail, words)
  select w.id, w.client_id, btrim(c.first_name || ' ' || coalesce(c.last_name, '')), p_by, p_action, p_detail,
         concat_ws(E'\n', 'Went well: ' || w.well, 'Could be better: ' || w.better, w.body)
    from public.clients c where c.id = w.client_id;
$$;
-- Can they write at all? Staff's own household never can (that would be a fake review).
create or replace function private.words_can_write(p_client uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments where client_id = p_client and status = 'done')
     and not exists (select 1 from public.staff where personal_client_id = p_client)
     and not exists (select 1 from public.client_words_blocks where client_id = p_client);
$$;
-- Their newest finished visit day in the last p_days, if they haven't written about it.
create or replace function private.words_open_visit(p_client uuid, p_days int) returns date language sql stable security definer set search_path = '' as $$
  select v.d from (select max((starts_at at time zone 'America/Toronto')::date) d from public.appointments
                    where client_id = p_client and status = 'done' and starts_at <= now()) v
   where v.d >= (now() at time zone 'America/Toronto')::date - p_days
     and not exists (select 1 from public.client_words w where w.client_id = p_client and w.parent_id is null and w.visit_day = v.d
       and (w.withdrawn_at is null or w.state = 'hidden'));   -- took it down? They may write again
$$;
create or replace function private.words_pets(p_client uuid, p_day date) returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct p.name order by p.name), '{}') from public.appointments a
    join public.appointment_items i on i.appointment_id = a.id join public.pets p on p.id = i.pet_id
   where a.client_id = p_client and a.status = 'done' and (a.starts_at at time zone 'America/Toronto')::date = p_day;
$$;
create or replace function private.words_up(w public.client_words) returns boolean language sql stable set search_path = '' as $$
  select w.state = 'ok' and w.withdrawn_at is null and w.goes_up_at <= now();
$$;
-- What the writer sees about their own words.
create or replace function private.words_mine(w public.client_words) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', w.id, 'parent', w.parent_id, 'well', w.well, 'better', w.better, 'body', w.body, 'names', w.name_line is not null,
    'day', w.visit_day, 'pets', case when w.parent_id is null then to_jsonb(private.words_pets(w.client_id, w.visit_day)) end,
    'state', case when w.state = 'ok' and w.goes_up_at > now() then 'waiting' when w.state = 'ok' then 'up' else w.state end,
    'reason', case when w.state = 'hidden' then w.reason end,
    'record', case when w.state = 'asked' then w.record_says end, 'said', case when w.state = 'asked' then w.client_says end, 'by', w.respond_by);
$$;

-- ---------- the client side ----------
-- The page. Anyone can read it. p: { code?, before? }
create or replace function public.site_words(p jsonb) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pretend boolean := coalesce(c.is_test, false);   -- pretend households are only ever seen by pretend households
  can boolean; d date; list jsonb;
begin
  if not private.words_on() then return jsonb_build_object('on', false); end if;
  can := c.id is not null and private.words_can_write(c.id);
  d := case when can then private.words_open_visit(c.id, 90) end;
  select coalesce(jsonb_agg(x.j order by x.at desc, x.id), '[]') into list from (
    select w.id, w.goes_up_at as at, jsonb_build_object('id', w.id, 'at', w.goes_up_at, 'name', w.name_line, 'month', to_char(w.visit_day, 'FMMonth YYYY'),
      'well', w.well, 'better', w.better, 'edited', w.edited_at is not null, 'mine', w.client_id is not distinct from c.id,
      'reply', case when w.reply is not null then jsonb_build_object('by', w.reply_name, 'text', w.reply) end,
      'comments', (select coalesce(jsonb_agg(jsonb_build_object('name', k.name_line, 'text', k.body, 'edited', k.edited_at is not null,
            'mine', k.client_id is not distinct from c.id,
            'reply', case when k.reply is not null then jsonb_build_object('by', k.reply_name, 'text', k.reply) end) order by k.created_at), '[]')
          from public.client_words k join public.clients kc on kc.id = k.client_id where k.parent_id = w.id and private.words_up(k) and (pretend or not kc.is_test))) as j
      from public.client_words w join public.clients wc on wc.id = w.client_id
     where w.parent_id is null and private.words_up(w) and (pretend or not wc.is_test)
       and (p ->> 'before' is null or w.goes_up_at < (p ->> 'before')::timestamptz
            or (w.goes_up_at = (p ->> 'before')::timestamptz and w.id > (p ->> 'beforeId')::uuid))
     order by w.goes_up_at desc, w.id limit 21) x;
  return jsonb_build_object('on', true, 'more', jsonb_array_length(list) > 20,
    'words', (select coalesce(jsonb_agg(e order by o), '[]') from jsonb_array_elements(list) with ordinality z(e, o) where o <= 20),
    'google', (select value #>> '{}' from public.app_settings where key = 'google_review_link'),
    'me', case when c.id is not null then jsonb_build_object('can', can, 'first', split_part(c.first_name, ' ', 1),
      'visit', case when d is not null then jsonb_build_object('day', d, 'pets', private.words_pets(c.id, d)) end,
      'mine', (select coalesce(jsonb_agg(private.words_mine(w) order by w.created_at desc), '[]') from public.client_words w where w.client_id = c.id and w.withdrawn_at is null)) end);
end $$;

-- Write or change. p: { code, id? (change my words), parent? (my comment under this one), well, better, body, honest, names }
create or replace function public.site_words_save(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  w public.client_words; up public.client_words;
  par uuid := nullif(p ->> 'parent', '')::uuid;
  a text := nullif(btrim(coalesce(p ->> 'well', '')), ''); b text := nullif(btrim(coalesce(p ->> 'better', '')), '');
  t text := nullif(btrim(coalesce(p ->> 'body', '')), '');
  nm text; d date; chk text; changed boolean;
begin
  if not private.words_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'signin'); end if;
  if not private.words_can_write(c.id) then return jsonb_build_object('ok', false, 'error', 'cannot'); end if;
  if par is not null then
    a := null; b := null;
    if t is null then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
    if char_length(t) > 600 then return jsonb_build_object('ok', false, 'error', 'long'); end if;
    select * into up from public.client_words where id = par and parent_id is null;
    if up.id is null or not private.words_up(up) then return jsonb_build_object('ok', false, 'error', 'gone'); end if;
    select * into w from public.client_words where parent_id = par and client_id = c.id for update;
  else
    t := null;
    if a is null and b is null then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
    if greatest(char_length(a), char_length(b)) > 1500 then return jsonb_build_object('ok', false, 'error', 'long'); end if;
    if not coalesce((p ->> 'honest')::boolean, false) then return jsonb_build_object('ok', false, 'error', 'honest'); end if;
    if nullif(p ->> 'id', '') is not null then
      select * into w from public.client_words where id = (p ->> 'id')::uuid and client_id = c.id and parent_id is null for update;
      if w.id is null then return jsonb_build_object('ok', false, 'error', 'gone'); end if;
      d := w.visit_day;
    else
      d := private.words_open_visit(c.id, 90);
      if d is null then return jsonb_build_object('ok', false, 'error', 'again'); end if;
      select * into w from public.client_words where client_id = c.id and parent_id is null and visit_day = d for update;   -- one they took down
    end if;
  end if;
  if w.state = 'hidden' then return jsonb_build_object('ok', false, 'error', 'hidden'); end if;
  if (select count(*) from public.client_words_history where client_id = c.id and by_name is null and at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('ok', false, 'error', 'busy');
  end if;
  chk := private.words_check(concat_ws(E'\n', a, b, t));
  if chk in ('insult', 'private', 'stop') then return jsonb_build_object('ok', false, 'error', chk); end if;
  if coalesce((p ->> 'names')::boolean, false) then
    nm := split_part(c.first_name, ' ', 1);
    if par is null then nm := nm || coalesce(' and ' || (select string_agg(x, ' and ') from unnest(private.words_pets(c.id, d)) x), ''); end if;
  end if;
  if w.id is null then
    insert into public.client_words (parent_id, client_id, visit_day, well, better, body, name_line, state, goes_up_at)
    values (par, c.id, case when par is null then d end, a, b, t, nm, case when chk = 'held' then 'held' else 'ok' end, private.words_next_morning())
    returning * into w;
    perform private.words_log(w, null, 'wrote');
  else
    changed := (w.well, w.better, w.body) is distinct from (a, b, t) or w.withdrawn_at is not null;
    if changed then
      -- A fix after we asked about a fact is always read by staff first.
      update public.client_words set well = a, better = b, body = t, name_line = nm, edited_at = now(), withdrawn_at = null, seen_at = null, votes = '{}',
             state = case when asked_at is not null or chk = 'held' then 'held' else 'ok' end, state_at = now(), goes_up_at = private.words_next_morning()
       where id = w.id returning * into w;
      perform private.words_log(w, null, 'changed');
    else
      update public.client_words set name_line = nm where id = w.id returning * into w;
    end if;
  end if;
  update public.client_words_asks set dismissed = true where client_id = c.id;
  return jsonb_build_object('ok', true, 'state', w.state);
exception when unique_violation then return jsonb_build_object('ok', false, 'error', 'again');
end $$;

-- Take my words down, or answer the salon's question about a fact. p: { code, id, act: 'remove' | 'explain', text? }
create or replace function public.site_words_act(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); w public.client_words; t text := nullif(left(btrim(coalesce(p ->> 'text', '')), 600), '');
begin
  if not private.words_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'signin'); end if;
  select * into w from public.client_words where id = (p ->> 'id')::uuid and client_id = c.id for update;
  if w.id is null then return jsonb_build_object('ok', false, 'error', 'gone'); end if;
  if p ->> 'act' = 'remove' then
    if w.withdrawn_at is null then
      update public.client_words set withdrawn_at = now() where id = w.id;
      perform private.words_log(w, null, 'took it down');
    end if;
  elsif p ->> 'act' = 'explain' and w.state = 'asked' and t is not null then
    update public.client_words set client_says = t, seen_at = null where id = w.id;
    perform private.words_log(w, null, 'explained', t);
  else return jsonb_build_object('ok', false, 'error', 'empty'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- The Home card after a visit: everyone is asked the same way, at most once every 4 months. p: { code, no? }
create or replace function public.site_words_ask(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); d date; k public.client_words_asks; note text;
begin
  if c.id is null or not private.words_on() then return jsonb_build_object('on', private.words_on()); end if;
  select case when state = 'asked' then 'asked' else 'hidden' end into note from public.client_words
   where client_id = c.id and withdrawn_at is null and ((state = 'asked' and client_says is null) or (state = 'hidden' and state_at > now() - interval '14 days'))
   order by state limit 1;
  select * into k from public.client_words_asks where client_id = c.id;
  if coalesce((p ->> 'no')::boolean, false) then
    update public.client_words_asks set dismissed = true where client_id = c.id;
    return jsonb_build_object('on', true, 'note', note);
  end if;
  d := case when private.words_can_write(c.id) then private.words_open_visit(c.id, 14) end;
  -- Never ask when a pet from that visit has since passed away.
  if d is null or exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id join public.pets x on x.id = i.pet_id
       where a.client_id = c.id and (a.starts_at at time zone 'America/Toronto')::date = d and x.status = 'passed_away')
     or (k.visit_day = d and k.dismissed) or (k.visit_day <> d and k.asked_at > now() - interval '4 months') then
    return jsonb_build_object('on', true, 'note', note);
  end if;
  insert into public.client_words_asks (client_id, visit_day) values (c.id, d)
    on conflict (client_id) do update set visit_day = excluded.visit_day, asked_at = now(), dismissed = false
    where public.client_words_asks.visit_day <> excluded.visit_day;
  return jsonb_build_object('on', true, 'note', note, 'ask', jsonb_build_object('day', d, 'pets', private.words_pets(c.id, d)));
end $$;

-- ---------- the staff side ----------
-- Does this one need a person? held = read it first; answer = they fixed or explained, or 7 days are up; agree = a second yes; new = not read yet.
create or replace function private.words_need(w public.client_words) returns text language sql stable set search_path = '' as $$
  select case when w.withdrawn_at is not null or w.state = 'hidden' then null
    when w.asked_at is not null then case when w.state = 'held' or w.client_says is not null or (now() at time zone 'America/Toronto')::date > w.respond_by then 'answer' end
    when w.state = 'held' then 'held' when cardinality(w.votes) > 0 then 'agree' when w.seen_at is null then 'new' end;
$$;
create or replace function public.staff_words() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object('on', private.words_on(),
    'google', (select value #>> '{}' from public.app_settings where key = 'google_review_link'),
    'blocked', (select coalesce(jsonb_agg(jsonb_build_object('id', b.client_id, 'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')), 'at', b.at, 'by', b.by_name) order by b.at desc), '[]')
                  from public.client_words_blocks b join public.clients c on c.id = b.client_id),
    'count', (select count(*) from public.client_words w where private.words_need(w) is not null),
    'words', (select coalesce(jsonb_agg(x.j order by x.urgent desc, x.created_at desc), '[]') from (
      select w.created_at, private.words_need(w) is not null as urgent, to_jsonb(w) - 'votes' || jsonb_build_object('need', private.words_need(w), 'up', private.words_up(w),
        'client', btrim(c.first_name || ' ' || coalesce(c.last_name, '')), 'phone', c.phone, 'pets', private.words_pets(w.client_id, w.visit_day),
        'votes', cardinality(w.votes), 'my_vote', (select auth.uid()) = any (w.votes), 'blocked', exists (select 1 from public.client_words_blocks b where b.client_id = w.client_id),
        'under', (select concat_ws(' / ', u.well, u.better) from public.client_words u where u.id = w.parent_id),
        'history', (select coalesce(jsonb_agg(jsonb_build_object('at', h.at, 'by', coalesce(h.by_name, h.client_name), 'action', h.action, 'detail', h.detail, 'words', h.words) order by h.id), '[]')
                      from public.client_words_history h where h.word_id = w.id)) as j
        from public.client_words w join public.clients c on c.id = w.client_id
       order by (private.words_need(w) is not null) desc, w.created_at desc limit 200) x));
end $$;

-- p_act: seen · show · reply (empty text removes it) · ask_fix (text = what our record shows) · hide (reason) · stop_person · allow_person
create or replace function public.staff_words_act(p_id uuid, p_act text, p_text text default null, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  w public.client_words; uid uuid := (select auth.uid()); me text; t text := nullif(btrim(coalesce(p_text, '')), ''); v uuid[]; done text := 'ok';
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select split_part(display_name, ' ', 1) into me from public.staff where id = uid;
  if p_act = 'allow_person' then   -- p_id is the client here: their words may be long gone
    delete from public.client_words_blocks where client_id = p_id;
    return jsonb_build_object('done', 'ok');
  end if;
  select * into w from public.client_words where id = p_id for update;
  if w.id is null then raise exception 'not_found' using hint = 'Those words are gone. Please refresh.'; end if;
  if char_length(t) > 600 then raise exception 'too_long' using hint = 'Please keep it under 600 characters.'; end if;
  if p_act = 'seen' then
    update public.client_words set seen_at = now() where id = w.id;
    return jsonb_build_object('done', 'ok');
  elsif p_act = 'show' then
    update public.client_words set state = 'ok', state_at = now(), reason = null, votes = '{}', asked_at = null, respond_by = null, record_says = null, client_says = null, seen_at = now() where id = w.id;
  elsif p_act = 'reply' then
    update public.client_words set reply = t, reply_name = case when t is not null then me end, reply_at = case when t is not null then now() end, seen_at = now() where id = w.id;
  elsif p_act = 'ask_fix' then
    if t is null then raise exception 'need_text' using hint = 'Write what our record shows first. They will read it.'; end if;
    if w.state = 'hidden' then raise exception 'hidden' using hint = 'This one is already hidden.'; end if;
    update public.client_words set state = 'asked', state_at = now(), reason = 'untrue', record_says = t, client_says = null, asked_at = now(), votes = '{}',
      respond_by = (now() at time zone 'America/Toronto')::date + 7, seen_at = now() where id = w.id;
  elsif p_act = 'hide' then
    if p_reason is null or p_reason not in ('untrue', 'threats', 'private', 'spam', 'fake') then raise exception 'need_reason' using hint = 'Pick a reason. Being unhappy with us isn''t one.'; end if;
    if w.state = 'hidden' then raise exception 'hidden' using hint = 'This one is already hidden.'; end if;
    if p_reason = 'untrue' and private.words_need(w) is distinct from 'answer' then
      raise exception 'ask_first' using hint = 'Ask them to fix it first. They get 7 days.';
    end if;
    if p_reason in ('threats', 'private') then v := array[uid];
    else
      -- Both agree first: two different people.
      v := case when w.reason is not distinct from p_reason then w.votes else '{}' end;
      if not uid = any (v) then v := v || uid; end if;
      if cardinality(v) < 2 then done := 'need_second'; end if;
    end if;
    update public.client_words set reason = p_reason, votes = v, seen_at = now(),
      state = case when done = 'ok' then 'hidden' else state end, state_at = case when done = 'ok' then now() else state_at end where id = w.id;
  elsif p_act = 'stop_person' then
    insert into public.client_words_blocks (client_id, by_name) values (w.client_id, me) on conflict do nothing;
  else raise exception 'unknown_action'; end if;
  perform private.words_log(w, me, case p_act when 'show' then 'let it show' when 'reply' then case when t is null then 'removed the reply' else 'replied' end
    when 'ask_fix' then 'asked them to fix a fact' when 'stop_person' then 'stopped them from writing'
    else case when done = 'ok' then 'hid it' else 'asked to hide it' end end, coalesce(t, p_reason));
  return jsonb_build_object('done', done);
end $$;

revoke all on function private.words_on(), private.words_follow_merge(), private.words_check(text), private.words_next_morning(), private.words_log(public.client_words, text, text, text),
  private.words_can_write(uuid), private.words_open_visit(uuid, int), private.words_pets(uuid, date), private.words_up(public.client_words),
  private.words_mine(public.client_words), private.words_need(public.client_words) from public, anon, authenticated;
revoke all on function public.site_words(jsonb), public.site_words_save(jsonb), public.site_words_act(jsonb), public.site_words_ask(jsonb) from public;
grant execute on function public.site_words(jsonb), public.site_words_save(jsonb), public.site_words_act(jsonb), public.site_words_ask(jsonb) to anon, authenticated;
revoke all on function public.staff_words(), public.staff_words_act(uuid, text, text, text) from public, anon;
grant execute on function public.staff_words(), public.staff_words_act(uuid, text, text, text) to authenticated;
