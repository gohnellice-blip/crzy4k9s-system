-- Care Within Reach form, version 3 (her rulings, Dec 18 late): the program is for pets not on a regular paid schedule;
-- a blanket right to change the program or end a place; a recommended full groom may pause the monthly visits.
-- Safe to run twice.

-- 1. The form. Replaced only while it is still version 2 (nobody has edited it).
update public.app_settings set value = value
  || jsonb_build_object('version', 'Care Within Reach form v3 - 2026-12-18')
  || jsonb_build_object('points', (value -> 'points') - 8 || jsonb_build_array(jsonb_build_array('Who it is for, and changes',
       'Care Within Reach is for pets who are not on a regular paid grooming schedule with us. Spots are limited, so we choose which pets are offered one, when, and what care is given. We may change the program, or pause or end a pet''s place in it, at any time and for any reason. We will always tell you kindly and clearly. Our regular salon policies also apply.')))
  || jsonb_build_object('monthly', (value -> 'monthly') || jsonb_build_object('text',
       replace(value #>> '{monthly,text}', 'we''ll let you know and book it with you. You can say no. If the coat becomes uncomfortable for your pet, we may need to pause the monthly visits until it has been cared for.',
               'we''ll let you know and book it with you, and we may pause the monthly visits until it has been done.')))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v2 - 2026-12-18';

-- 2. Staff board: each pet also shows how many regular (non-program) visits it has had or has booked in the last
-- 12 months. Same function as 20261219022000 with that one field added.
CREATE OR REPLACE FUNCTION public.staff_care_board()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s jsonb := private.care_settings(); today date := (now() at time zone 'America/Toronto')::date;
        d1 date; d2 date; res jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  d1 := private.care_day(today);
  if d1 < today then d1 := private.care_day((date_trunc('month', today) + interval '1 month')::date); end if;
  d2 := private.care_day((date_trunc('month', d1) + interval '1 month')::date);
  with m as (
    select cm.*, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) as client, p.name as pet, p.species, p.weight_lbs,
           st.display_name as groomer, sv.name as service,
           (select count(*) from public.pet_uploads u where u.pet_id = cm.pet_id and u.kind = 'photo') as photos,
           (select jsonb_build_object('id', a.id, 'starts_at', a.starts_at, 'kind', v.kind)
              from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'booked' and a.starts_at > now() - interval '12 hours'
             order by a.starts_at limit 1) as next_visit,
           (select max(a.starts_at) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'done') as last_visit,
           (select count(*) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and v.kind = 'full' and a.status in ('booked', 'done')
               and a.starts_at > now() - interval '12 months') as fulls,
           -- Regular (non-program) visits done or booked for this pet in the last 12 months: the program is not for pets on a paid schedule.
           (select count(distinct a.id) from public.appointments a join public.appointment_items i on i.appointment_id = a.id
             where i.pet_id = cm.pet_id and a.status in ('booked', 'done') and a.starts_at > now() - interval '12 months'
               and not exists (select 1 from public.care_visits v where v.appointment_id = a.id)) as paid_visits
      from public.care_members cm join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
      left join public.staff st on st.id = cm.staff_id left join public.services sv on sv.id = cm.service_id
  ), j as (
    select m.status, m.need, m.listed_at, m.ended_at, m.created_at, jsonb_build_object('id', m.id, 'client_id', m.client_id, 'client', m.client,
      'pet_id', m.pet_id, 'pet', m.pet, 'species', m.species, 'weight_lbs', m.weight_lbs, 'need', m.need, 'status', m.status,
      'pick', m.pick, 'staff_id', m.staff_id, 'groomer', m.groomer, 'service_id', m.service_id, 'service', m.service,
      'referred_by', m.referred_by, 'note', m.note, 'needs', to_jsonb(m.needs), 'monthly_ask', m.monthly_ask, 'paid_visits', m.paid_visits, 'client_note', m.client_note, 'source', m.source,
      'misses', m.misses, 'listed_at', m.listed_at, 'review_on', m.review_on, 'review_due', m.review_on <= today,
      'consent_at', m.consent_at, 'consent_name', m.consent_name, 'photos', m.photos, 'next_visit', m.next_visit,
      'last_visit', m.last_visit, 'fulls', m.fulls, 'ended_reason', m.ended_reason, 'ended_at', m.ended_at) as row
      from m
  )
  select jsonb_build_object(
    'settings', s,
    'care_days', jsonb_build_array(d1, d2),
    'spots', coalesce((select jsonb_agg(jsonb_build_object('staff_id', st.id, 'name', st.display_name,
                 'this', private.care_spots_used(st.id, d1), 'next', private.care_spots_used(st.id, d2),
                 'ongoing', (select count(*) from public.care_members x where x.status = 'ongoing' and x.staff_id = st.id))
                 order by st.display_name desc)
               from public.staff st where st.active and st.role not in ('reviewer', 'accountant')
                 and exists (select 1 from public.appointment_staff x where x.staff_id = st.id)), '[]'::jsonb),
    'applied', coalesce((select jsonb_agg(row order by created_at) from j where status = 'applied'), '[]'::jsonb),
    'waiting', coalesce((select jsonb_agg(row order by private.care_need_rank(need), listed_at) from j where status = 'waiting'), '[]'::jsonb),
    'ongoing', coalesce((select jsonb_agg(row order by row ->> 'client') from j where status = 'ongoing'), '[]'::jsonb),
    'served', coalesce((select jsonb_agg(row order by listed_at desc) from j where status = 'served'), '[]'::jsonb),
    'closed', coalesce((select jsonb_agg(row order by ended_at desc nulls last) from
                 (select * from j where status in ('ended', 'declined') order by ended_at desc nulls last limit 30) z), '[]'::jsonb),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'member_id', o.member_id, 'status', o.status,
                 'slot_start', o.slot_start, 'slot_end', o.slot_end, 'reply_by', o.reply_by, 'staff_id', o.staff_id,
                 'booked', o.booked_appointment is not null,
                 'client_id', cm.client_id, 'pet_id', cm.pet_id, 'pet', p.name,
                 'client', btrim(c.first_name || ' ' || coalesce(c.last_name, ''))) order by o.slot_start)
               from public.care_offers o join public.care_members cm on cm.id = o.member_id
               join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
              where o.status in ('offered', 'accepted') and o.slot_start > now()), '[]'::jsonb))
    into res;
  return res;
end;
$function$;
