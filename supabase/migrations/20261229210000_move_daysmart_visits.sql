-- Clients can move their DaySmart visits online (Dec 29).
-- Visits brought over from DaySmart have no menu service on their line, so Move always said "please call us".
-- Nothing on those visits is changed here: no line, price or time is updated by this migration.
--   1. private.daysmart_service: the menu service a DaySmart line stands for. Used only to look up open times.
--   2. site_move_options uses it when the line has no menu service. The visit keeps its own price and wording
--      (move_price leaves a line without a menu service as it is).
--   3. client_starts_for: when a visit is being moved, it looks for room for the visit's real length.
-- Placeholder lines ("Appointment") and visits with more than one line still ask the client to call.

create or replace function private.daysmart_service(p_pet uuid, p_description text)
 returns uuid
 language sql
 stable security definer
 set search_path to ''
as $function$
  with line as (
    select lower(btrim(regexp_replace(coalesce(p_description, ''), '\s+', ' ', 'g'))) as d, species from public.pets where id = p_pet
  ), menu (species, d, name) as (values
    ('dog', 'nail trim program',                        'Monthly Nail Trim Program'),
    ('dog', 'nail trim',                                'Monthly Nail Trim Program'),
    ('dog', 'frequent flyer',                           'Monthly Nail Trim Program'),
    ('dog', 'complimentary nail trim',                  'Monthly Nail Trim Program'),
    ('dog', 'nail trim & then some',                    'Nail Trim + (nails, eyes, ears)'),
    ('dog', 'nail trim extraordinaire',                 'Everything but the bath, dog up to 40 lb'),
    ('dog', 'full service grooming',                    'Haircut Coat, up to 20 lb'),
    ('dog', 'small full service grooming',              'Haircut Coat, up to 20 lb'),
    ('dog', 'full service hand stripping',              'Haircut Coat, up to 40 lb'),
    ('dog', 'medium full service grooming',             'Haircut Coat, up to 40 lb'),
    ('dog', 'medium - large full service grooming',     'Haircut Coat, up to 50 lb'),
    ('dog', 'large full service grooming',              'Haircut Coat, over 50 lb'),
    ('dog', 'x-large full service',                     'Haircut Coat, over 50 lb'),
    ('dog', 'small shedding full service',              'Shedding Coat, up to 20 lb'),
    ('dog', 'large shedding full service',              'Shedding Coat, over 50 lb'),
    ('dog', 'medium bath',                              'Short Coat, up to 40 lb'),
    ('dog', 'medium - large dog short haired bath',     'Short Coat, up to 50 lb'),
    ('dog', 'large dog short haired bath',              'Short Coat, over 50 lb'),
    ('cat', 'feline nail trim program',                 'Monthly Nail Trim Program'),
    ('cat', 'feline nail trim extraordinaire',          'Feline Everything but the bath'),
    ('cat', 'feline complimentary ear & eye cleaning',  'Eye and Ear Care'),
    ('cat', 'feline combing session',                   'Feline Combing and Deshedding'),
    ('cat', 'long haired feline full service',          'Long Haired Feline Full Service'),
    ('cat', 'short haired feline full service',         'Short Haired Feline Full Service'),
    ('cat', 'hairless feline full service',             'Hairless Feline Full Service')
  )
  select s.id from line l join menu m on m.species = l.species and m.d = l.d
    join public.services s on s.name = m.name and s.active
   order by s.online_bookable desc, s.sort_order limit 1
$function$;
revoke all on function private.daysmart_service(uuid, text) from public;

CREATE OR REPLACE FUNCTION public.site_move_options(p_code text, p_appt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; i public.appointment_items; s public.services; pet public.pets;
  hrs numeric; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if (select count(*) from public.appointment_items where appointment_id = a.id) <> 1 then
    return jsonb_build_object('ok', false, 'error', 'call_multi');
  end if;
  select * into i from public.appointment_items where appointment_id = a.id;
  select * into s from public.services where id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description)) and active;
  select * into pet from public.pets where id = i.pet_id and status = 'active';
  if s.id is null or pet.id is null or not s.online_bookable or s.needs_consult then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := case when a.status = 'booked' then private.fee_decision(a.id, 'cancel') end;   -- the same rule as a cancel
  return jsonb_build_object('ok', true, 'ticket', a.id,
    -- Times to show first and last (Dec 20): a visit from next year's schedule opens on its own week, and can move
    -- up to a week past its planned date even when that is more than 60 days away.
    'windowFrom', greatest(private.local_date(now()), private.local_date(a.starts_at) - 7),
    'lastDay', private.move_last_day(a.id),
    'pet', jsonb_build_object('id', pet.id, 'name', pet.name, 'species', pet.species),
    'service', jsonb_build_object('id', s.id, 'name', coalesce(i.description, s.name)),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end,
    'price', i.quoted_price,
    'keepsPrice', i.service_id is null,   -- a visit from DaySmart keeps its price wherever it moves
    'feePercent', coalesce((d ->> 'policy_percent')::integer, 0),
    'feeFull', coalesce((d ->> 'full_fee')::numeric, 0),
    'pass', coalesce((d ->> 'pass_available')::boolean, false),
    'courtesy', coalesce((d ->> 'courtesy')::boolean, false),
    'fee', case when coalesce((d ->> 'pass_available')::boolean, false) or coalesce((d ->> 'courtesy')::boolean, false) then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end);
end;
$function$;

CREATE OR REPLACE FUNCTION private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
 RETURNS SETOF timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  pet public.pets; svc public.services; t timestamptz;
  busy boolean; notice interval; earliest timestamptz;
  empty_start time; sw uuid[];
  last_only boolean;
  mins integer;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null or p_who is null then return; end if;
  -- Moving a visit: look for room for its real length, not the menu's planned minutes, so a time that is shown fits.
  mins := coalesce((select (extract(epoch from (a.ends_at - a.starts_at)) / 60)::integer from public.appointments a
                     where a.id = nullif(current_setting('crzy.moving', true), '')::uuid
                       and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p_pet)),
                   svc.planned_minutes);
  last_only := private.last_spot_only(p_pet, p_service, p_day);   -- 105
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  earliest := now() + notice;
  -- Only a real client booking makes a day a working day (personal time never opens a day).
  busy := exists (select 1 from unnest(p_who) x where private.working_day(x, p_day));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  -- Last spot only: never opens a day either (105).
  if last_only and not busy then return; end if;
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st
                  where st >= earliest and private.online_end_ok(p_who, st, st + make_interval(mins => mins), p_pet, p_service)
                    and (not last_only or private.last_spot_ok(p_who, st, p_day));
    return;
  end if;
  sw := private.slot_who(p_pet, p_service, p_who);
  if sw is null then return; end if;
  if not busy then
    -- Condensing: a brand-new day only when no working day within 2 weeks has room.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, p_who) then return; end if;
    -- ...never before that groomer's empty-day start (Ellice 11 am), and only the first time that works.
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (p_who)), '00:00'::time);
    for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                           (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
              where g >= earliest and private.local_time(g) >= empty_start loop
      if private.slot_free(sw, t, mins, svc.category, pet.species = 'cat')
         and private.online_end_ok(p_who, t, t + make_interval(mins => mins), p_pet, p_service) then
        return next t; return;
      end if;
    end loop;
    return;
  end if;
  -- A working day: only times right beside a booking for everyone involved, then the full check on those few.
  for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                         (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
            where g >= earliest
              and not exists (select 1 from unnest(p_who) x where not private.beside_booking(x, g, mins)) loop
    if (not last_only or private.last_spot_ok(p_who, t, p_day))
       and private.online_end_ok(p_who, t, t + make_interval(mins => mins), p_pet, p_service)
       and private.slot_free(sw, t, mins, svc.category, pet.species = 'cat') then
      return next t;
    end if;
  end loop;
end;
$function$;
