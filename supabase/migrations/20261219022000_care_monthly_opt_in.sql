-- Care Within Reach: monthly care becomes its own opt-in section of the program form (her ask, Dec 18 late),
-- and point 1 no longer talks about style or length. Safe to run twice.

-- 1. Did they ask to be considered for monthly care when they applied or signed?
alter table public.care_members add column if not exists monthly_ask boolean not null default false;

-- 2. The form, version 2. Replaced only while it is still the first version (nobody has edited it).
update public.app_settings set value = jsonb_build_object(
  'version', 'Care Within Reach form v2 - 2026-12-18',
  'title', value ->> 'title',
  'intro', value ->> 'intro',
  'points', jsonb_build_array(
    jsonb_build_array('Comfort grooming, in your pet''s best interest', 'Every visit is about your pet''s comfort and the health of their skin and coat. By signing, you give us permission to make the grooming decisions we believe are in your pet''s best interest once we see them. That may be a short clip, or no haircut at all. We will always do our best to send them home comfortable and looking cute.'),
    jsonb_build_array('What a visit covers', 'A bath, brush-out, mat removal, nails, eyes, ears and a hygiene tidy. A haircut is included when we feel the coat needs one.'),
    jsonb_build_array('Matted coats', 'Skin under matting is often red, dry or irritated, and we can only see it once the coat comes off. Clipping a matted coat carries a higher chance of nicks and irritation. We work at your pet''s pace and will pause or stop if a visit becomes unsafe or too stressful for them.'),
    jsonb_build_array('Health', 'We are groomers, not veterinarians, and we don''t diagnose. If we see something that should be checked, we will tell you, and we may ask that your pet sees a vet before we continue. Our vaccination and vet-clinic requirements are the same as for every client.'),
    jsonb_build_array('What you pay', 'You pay the amount you chose, plus HST, at each visit. You can change your choice at any time, no questions asked.'),
    jsonb_build_array('Keeping your spot', 'We text a reminder before your visit. Please reply YES at least 48 hours before. If you can''t come, tell us at least 48 hours ahead. That is not counted as a missed visit, and we will book you into the next spot that opens.'),
    jsonb_build_array('Missed visits', 'Spots are few and another pet is always waiting. A missed visit, or a cancellation with less than 48 hours'' notice, moves you to the bottom of the waiting list and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends.'),
    jsonb_build_array('Photos', 'The photos you send are used only to understand what your pet needs. We will not share them, or your pet''s story, without asking you first.'),
    jsonb_build_array('Limited spots', 'Because spots are limited, we choose which pets are offered one, when, and what care is given, and a place may be paused or ended. We will always tell you kindly and clearly. Our regular salon policies also apply.')),
  'monthly', jsonb_build_object(
    'title', 'Monthly care (optional)',
    'text', 'After the first visit, we may offer your pet a place in monthly care: a nails, eyes and ears visit every 4 weeks for $10 plus HST. Places are few. It is a commitment, for pets who need it and come every month. It is not an occasional or drop-in visit: if the monthly visits aren''t kept, the place goes to the next pet waiting. If your pet''s coat needs a full groom again, we''ll let you know and book it with you. You can say no. If the coat becomes uncomfortable for your pet, we may need to pause the monthly visits until it has been cared for.',
    'tick', 'Yes, I''d like my pet considered for monthly care, and I can commit to a visit every 4 weeks.'))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v1 - 2026-12-18';

-- 3. The application keeps their answer; the staff board shows it. Both are the 20261219021000 functions with one field added.
CREATE OR REPLACE FUNCTION public.site_care_apply(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s jsonb := private.care_settings(); c public.clients := private.client_by_code(p ->> 'code'); pet public.pets;
        v_pick numeric; v_needs text[]; v_name text := left(private.site_clean(p ->> 'signed_as'), 120); form jsonb;
begin
  if private.site_clean(p ->> 'website') is not null then return jsonb_build_object('ok', true); end if;   -- spam trap
  if coalesce(s ->> 'applications', 'off') <> 'on' then
    return jsonb_build_object('ok', false, 'why', case when s ->> 'applications' = 'paused' then 'paused' else 'off' end);
  end if;
  if c.id is null then return jsonb_build_object('ok', false, 'why', 'notfound'); end if;
  if c.blocked_at is not null or c.status <> 'active' then return jsonb_build_object('ok', false, 'why', 'call'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active' and merged_into is null;
    v_pick := round((p ->> 'pick')::numeric, 2);
  exception when others then return jsonb_build_object('ok', false, 'why', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'why', 'pet'); end if;
  if v_pick is null or v_pick < 0 or v_pick > 500 then return jsonb_build_object('ok', false, 'why', 'pick'); end if;
  if coalesce((p ->> 'honour')::boolean, false) is not true then return jsonb_build_object('ok', false, 'why', 'honour'); end if;
  if coalesce((p ->> 'agree')::boolean, false) is not true or v_name is null then return jsonb_build_object('ok', false, 'why', 'sign'); end if;
  if exists (select 1 from public.care_members where pet_id = pet.id and status not in ('ended', 'declined')) then
    return jsonb_build_object('ok', false, 'why', 'already');
  end if;
  if (select count(*) from public.care_members where client_id = c.id and source = 'client' and created_at > now() - interval '1 day') >= 6
     or (select count(*) from public.care_members where source = 'client' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', false, 'why', 'busy');
  end if;
  select coalesce(array_agg(x), '{}') into v_needs from jsonb_array_elements_text(case when jsonb_typeof(p -> 'needs') = 'array' then p -> 'needs' else '[]'::jsonb end) x
   where x in ('matting', 'nails', 'bath', 'skin', 'eyes', 'senior', 'other');
  select value into form from public.app_settings where key = 'care_form';
  insert into public.care_members (client_id, pet_id, status, need, pick, referred_by, needs, client_note, source,
                                   consent_at, consent_name, consent_version, monthly_ask)
  values (c.id, pet.id, 'applied',
          -- A starting suggestion only, from what they ticked. Staff set the real level from the photos.
          case when v_needs && array['matting', 'eyes'] then 'urgent' when v_needs && array['nails', 'bath', 'skin', 'senior'] then 'overdue' else 'maintenance' end,
          v_pick, left(private.site_clean(p ->> 'referred_by'), 120), v_needs,
          left(private.site_clean(p ->> 'note'), 1000), 'client', now(), v_name, form ->> 'version', coalesce((p ->> 'monthly')::boolean, false));
  return jsonb_build_object('ok', true);
end;
$function$;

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
               and a.starts_at > now() - interval '12 months') as fulls
      from public.care_members cm join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
      left join public.staff st on st.id = cm.staff_id left join public.services sv on sv.id = cm.service_id
  ), j as (
    select m.status, m.need, m.listed_at, m.ended_at, m.created_at, jsonb_build_object('id', m.id, 'client_id', m.client_id, 'client', m.client,
      'pet_id', m.pet_id, 'pet', m.pet, 'species', m.species, 'weight_lbs', m.weight_lbs, 'need', m.need, 'status', m.status,
      'pick', m.pick, 'staff_id', m.staff_id, 'groomer', m.groomer, 'service_id', m.service_id, 'service', m.service,
      'referred_by', m.referred_by, 'note', m.note, 'needs', to_jsonb(m.needs), 'monthly_ask', m.monthly_ask, 'client_note', m.client_note, 'source', m.source,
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
