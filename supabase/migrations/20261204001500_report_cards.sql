-- =====================================================================
-- Groom report cards (Ellice, Dec 3)
--
-- Plain English:
--   * After a groom, staff fill in a report card per pet: quick taps for
--     coat, skin, ears, eyes, nails and how they did (dogs and cats have their
--     own options), "All is well ✓" in one tap, home-care tips, a note and
--     an after photo. Save as a draft, or send it to the client.
--   * The tap options live in app_settings ('report_card_options'), so they
--     can be changed later without a rebuild.
--   * Clients see sent report cards under Visits & balance.
-- =====================================================================

alter table public.client_reports add column if not exists checks jsonb not null default '{}'::jsonb;

insert into public.app_settings (key, value) values ('report_card_options', $json$
{
  "dog": {
    "sections": [
      { "key": "coat", "label": "Coat", "well": "Healthy", "options": ["Healthy", "Dry", "Oily", "Shedding heavily", "Tangles", "Matting", "Flaking"] },
      { "key": "skin", "label": "Skin", "well": "Healthy", "options": ["Healthy", "Redness", "Hot spot", "Bumps", "Scabs", "Lump noted", "Fleas or flea dirt"] },
      { "key": "ears", "label": "Ears", "well": "Clean", "options": ["Clean", "Waxy", "Red", "Odour"] },
      { "key": "eyes", "label": "Eyes", "well": "Clear", "options": ["Clear", "Tear staining", "Discharge", "Red"] },
      { "key": "nails", "label": "Nails & paws", "well": "Trimmed", "options": ["Trimmed", "Were long", "Quick is long", "Dry pads", "Red between toes"] },
      { "key": "mood", "label": "How they did", "well": "Did great!", "options": ["Did great!", "Relaxed", "A little nervous", "Needed breaks"] }
    ],
    "homeCare": ["Brush 2-3 times a week", "Brush daily", "Keep ears dry after swimming or baths", "Nail trim every 4 weeks",
                 "Next groom in 6 weeks", "Ask us about at-home coat care products", "Please check the spot we noted with your vet"]
  },
  "cat": {
    "sections": [
      { "key": "coat", "label": "Coat", "well": "Healthy", "options": ["Healthy", "Dry", "Oily or greasy", "Shedding heavily", "Tangles", "Matting", "Flaking"] },
      { "key": "skin", "label": "Skin", "well": "Healthy", "options": ["Healthy", "Redness", "Scabs", "Lump noted", "Fleas or flea dirt"] },
      { "key": "ears", "label": "Ears", "well": "Clean", "options": ["Clean", "Waxy", "Red", "Odour"] },
      { "key": "eyes", "label": "Eyes", "well": "Clear", "options": ["Clear", "Tear staining", "Discharge", "Red"] },
      { "key": "nails", "label": "Nails", "well": "Trimmed", "options": ["Trimmed", "Were long", "Curling into pad"] },
      { "key": "sanitary", "label": "Sanitary area", "well": "Clean", "options": ["Clean", "Needed a tidy"] },
      { "key": "mood", "label": "How they did", "well": "Did great!", "options": ["Did great!", "Relaxed", "A little nervous", "Needed breaks"] }
    ],
    "homeCare": ["Comb 2-3 times a week", "Comb daily", "Nail trim every 4-6 weeks", "Next groom in 6 weeks",
                 "Ask us about at-home coat care products", "Please check the spot we noted with your vet"]
  }
}
$json$::jsonb) on conflict (key) do nothing;

-- Staff can put report-card photos in the client's private folder.
drop policy if exists "staff: add pet uploads" on storage.objects;
create policy "staff: add pet uploads" on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-uploads' and (select private.is_staff()));

-- Clients: their sent report cards (newest first), for Visits & balance.
create or replace function public.site_reports(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'reports', coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'pet', p.name, 'species', p.species,
      'date', private.local_date(coalesce(a.starts_at, r.sent_at)),
      'checks', r.checks, 'note', coalesce(r.body, ''), 'homeCare', coalesce(r.recommendations, ''),
      'photos', case when c.auth_user_id = (select auth.uid()) then to_jsonb(r.photo_paths) else '[]'::jsonb end,
      'by', coalesce(s.display_name, '')) order by r.sent_at desc)
    from public.client_reports r join public.pets p on p.id = r.pet_id
    left join public.appointments a on a.id = r.appointment_id
    left join public.staff s on s.id = r.author_id
   where p.client_id = c.id and r.status = 'sent' and r.kind = 'report_card'), '[]'::jsonb));
end;
$$;
revoke all on function public.site_reports(text) from public;
grant execute on function public.site_reports(text) to anon, authenticated;
