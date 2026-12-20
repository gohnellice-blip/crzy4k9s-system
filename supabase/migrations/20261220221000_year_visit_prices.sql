-- Fable break-it test, round 3, finding H2 (Dec 20, Ellice: "prices ok as long as they follow our rules").
--
-- Plain English: next year's visits were priced at whatever the pet last paid, so a pet whose last groom was at
-- Reset pricing kept Reset all year, and a pet whose last visit was free showed $0.00. Now each published visit gets
-- the on-schedule price, by our pricing rules, in this order:
--   1. The visit is a menu service: its on-schedule price for this pet (private.price_for with 0 days late), which is
--      the pet's kept price where one is on file, else the menu price. Program services (monthly nails, etc.) use the
--      program price when the pet is on its program.
--   2. Otherwise (DaySmart service names): the pet's kept price for that kind of visit (groom, bath and tidy, nails,
--      Nail Trim & Then Some, Everything but the bath), as kept prices are the price these clients keep.
--   3. Otherwise: the last regular price paid for the same thing, never a Catch-up or Reset price, never a
--      VIP free visit, never $0.
--   4. Nothing to go on: no price (staff set it), never $0.
-- Catch-up/Reset don't apply ahead of time: the year is built on each pet's schedule. VIP free visits and Touch-Ups
-- stay as they are (added at the visit, not on the schedule).
-- Clients also see each visit's estimate on "Your visits for the year" (estimates, plus HST, subject to change).
-- Changed: private.year_visit_price, site_year_status (adds estimate). New (same as PR 297): private.year_service.
-- To undo: re-run private.year_visit_price and site_year_status from 20261220034700_year_publish_confirm.sql.

create or replace function private.year_service(p_pet uuid, p_what text)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.services s join public.pets p on p.id = p_pet
   where s.name = p_what and s.active and s.species in ('any', p.species)
   order by s.online_bookable desc, s.sort_order limit 1
$$;
revoke all on function private.year_service(uuid, text) from public, anon, authenticated;

create or replace function private.year_visit_price(p_pet uuid, p_what text)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare svc public.services; k text; v numeric; pick jsonb;
begin
  select * into svc from public.services where id = private.year_service(p_pet, p_what);
  -- 1. A menu service: its on-schedule price for this pet.
  if svc.id is not null then
    if svc.program_family is null then
      return private.price_for(p_pet, svc.id, 0);
    end if;
    pick := private.program_pick(p_pet, svc.id, private.local_date(now()));
    if pick ->> 'rule' = 'program' then return (pick ->> 'price')::numeric; end if;
  end if;
  -- 2. The pet's kept price for this kind of visit.
  k := case when p_what ilike '%then some%' then 'then_some'
            when p_what ilike '%extraordinaire%' or p_what ilike '%everything but%' then 'ebb'
            when p_what ilike '%nail%' or p_what ilike '%frequent flyer%' then 'nails'
            when p_what ilike '%bath%' and p_what not ilike '%full service%' then 'bath_tidy'
            when p_what ilike '%full service%' or p_what ilike '%groom%' or p_what ilike '%strip%' then 'groom' end;
  select price into v from public.pet_kept_prices where pet_id = p_pet and kind = k and price > 0;
  if v is not null then return v; end if;
  -- 3. The last regular price paid for the same thing (not Catch-up/Reset, not a free or VIP visit, not $0).
  select coalesce(i.final_price, i.quoted_price) into v
    from public.appointment_items i join public.appointments a on a.id = i.appointment_id
   where i.pet_id = p_pet and a.status = 'done' and i.description is not distinct from p_what
     and i.perk is null and coalesce(i.notes, '') not in ('Catch-up', 'Reset') and coalesce(i.final_price, i.quoted_price) > 0
   order by a.starts_at desc limit 1;
  return v;   -- 4. null = no price to go on; staff set it
end;
$$;
revoke all on function private.year_visit_price(uuid, text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.site_year_status(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); s jsonb; y public.schedule_year_clients; dl date; vdl date; vip boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  s := coalesce((select value from public.app_settings where key = 'year_planning'), '{}'::jsonb);
  dl := nullif(s ->> 'prefsDeadline', '')::date; vdl := nullif(s ->> 'vipDeadline', '')::date;
  vip := coalesce((private.client_rewards(c.id) ->> 'member')::boolean, false);
  select yc.* into y from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
   where yc.client_id = c.id and d.status in ('publishing', 'published') and yc.released_at is null and yc.visits > 0
   order by yc.published_at desc limit 1;
  return jsonb_build_object('ok', true,
    'deadline', case when dl >= private.local_date(now()) then
                  case when vip and vdl >= private.local_date(now()) then vdl else dl end end,
    'vip', vip,
    'year', case when y.draft_id is not null then jsonb_build_object(
      'confirmed', y.confirmed_at is not null,
      'visits', (select coalesce(jsonb_agg(jsonb_build_object(
                    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD "at" FMHH12:MI AM'),
                    'estimate', (select sum(i.quoted_price) from public.appointment_items i where i.appointment_id = a.id),
                    'pets', (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id
                              where i.appointment_id = a.id)) order by a.starts_at), '[]'::jsonb)
                   from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
                  where dv.draft_id = y.draft_id and dv.client_id = c.id and a.status = 'booked' and a.starts_at > now())) end);
end;
$function$;
