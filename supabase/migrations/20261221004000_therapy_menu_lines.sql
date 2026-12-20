-- Skin therapy and hydro ozone menu lines (Ellice, Dec 20: "$150/hr", "keep pay per visit",
-- triple oil included in the therapies, and "Yes, add them to the menu").
--   * NEW column services.menu_section: puts a service in its own section of the public menu page
--     without making it bookable online. 'therapy' = Skin therapy and hydro ozone.
--   * NEW services, dogs only, staff-booked only (online_bookable false, no client add-on mode),
--     three weight bands each (up to 30 lb, up to 50 lb, over 50 lb):
--       Skin Therapy Bath, Hydro Ozone Therapy Bath, Hydro Ozone Spa, Recovery Finish, Extra Care (add-ons)
--       Between-Groom Therapy Visit (specialist: a flat-price visit with no haircut, regulars only)
--   * NEW add-on "Take-Home Skin Kit" $39.99 (triple oil 1 oz + hydration spray), only with a therapy visit, staff only.
--     It is an add-on, not a retail row, so it never shows in the online shop on its own.
--   * site_price_list also lists rows with a menu_section, and returns 'section'.
-- Adds live prices to the menu. No text or email is sent. Safe to run twice.

alter table public.services add column if not exists menu_section text
  check (menu_section is null or menu_section in ('therapy'));
comment on column public.services.menu_section is
  'Shows the service in its own section of the public menu page, even if it is not bookable online. therapy = Skin therapy and hydro ozone.';

insert into public.services (name, category, species, size_label, max_lbs, base_price, planned_minutes,
                             groomers_needed, needs_consult, online_bookable, can_add_on, active, sort_order, notes, menu_section)
select v.name, v.cat, 'dog', v.band, v.lbs, v.price, v.mins, 1, false, false, false, true, v.sort, v.notes, 'therapy'
  from (values
    ('Skin Therapy Bath, up to 30 lb',            'add_on',     'Up to 30 lb',  30,  74.99, 25, 600, 'Add-on to a groom, in place of the regular bath. Regulars only. Triple oil included.'),
    ('Skin Therapy Bath, up to 50 lb',            'add_on',     'Up to 50 lb',  50, 110.99, 35, 601, 'Add-on to a groom, in place of the regular bath. Regulars only. Triple oil included.'),
    ('Skin Therapy Bath, over 50 lb',             'add_on',     'Over 50 lb', null, 157.99, 45, 602, 'Add-on to a groom, in place of the regular bath. Regulars only. Triple oil included.'),
    ('Hydro Ozone Therapy Bath, up to 30 lb',     'add_on',     'Up to 30 lb',  30, 143.99, 50, 610, 'Add-on to a groom: skin therapy bath plus hydro ozone soak. Regulars only, never on a reset groom.'),
    ('Hydro Ozone Therapy Bath, up to 50 lb',     'add_on',     'Up to 50 lb',  50, 193.99, 65, 611, 'Add-on to a groom: skin therapy bath plus hydro ozone soak. Regulars only, never on a reset groom.'),
    ('Hydro Ozone Therapy Bath, over 50 lb',      'add_on',     'Over 50 lb', null, 267.99, 85, 612, 'Add-on to a groom: skin therapy bath plus hydro ozone soak. Regulars only, never on a reset groom.'),
    ('Hydro Ozone Spa, up to 30 lb',              'add_on',     'Up to 30 lb',  30,  81.99, 30, 620, 'Add-on to a groom: hydro ozone soak after the regular bath, healthy coats. Regulars only.'),
    ('Hydro Ozone Spa, up to 50 lb',              'add_on',     'Up to 50 lb',  50,  95.99, 35, 621, 'Add-on to a groom: hydro ozone soak after the regular bath, healthy coats. Regulars only.'),
    ('Hydro Ozone Spa, over 50 lb',               'add_on',     'Over 50 lb', null, 122.99, 45, 622, 'Add-on to a groom: hydro ozone soak after the regular bath, healthy coats. Regulars only.'),
    ('Recovery Finish, up to 30 lb',              'add_on',     'Up to 30 lb',  30,  32.99, 10, 630, 'Mineral Mist and Derma Gel S.O.S. where needed. Tell the client before adding.'),
    ('Recovery Finish, up to 50 lb',              'add_on',     'Up to 50 lb',  50,  51.99, 15, 631, 'Mineral Mist and Derma Gel S.O.S. where needed. Tell the client before adding.'),
    ('Recovery Finish, over 50 lb',               'add_on',     'Over 50 lb', null,  76.99, 20, 632, 'Mineral Mist and Derma Gel S.O.S. where needed. Tell the client before adding.'),
    ('Extra Care, up to 30 lb',                   'add_on',     'Up to 30 lb',  30,  37.99, 15, 640, 'With a therapy line: senior, sore, anxious or nervous dogs.'),
    ('Extra Care, up to 50 lb',                   'add_on',     'Up to 50 lb',  50,  50.99, 20, 641, 'With a therapy line: senior, sore, anxious or nervous dogs.'),
    ('Extra Care, over 50 lb',                    'add_on',     'Over 50 lb', null,  75.99, 30, 642, 'With a therapy line: senior, sore, anxious or nervous dogs.'),
    ('Between-Groom Therapy Visit, up to 30 lb',  'specialist', 'Up to 30 lb',  30, 208.99,  75, 650, 'No haircut. Dogs already groomed here on a schedule only. Therapy bath, ozone soak, dry, comb, ears.'),
    ('Between-Groom Therapy Visit, up to 50 lb',  'specialist', 'Up to 50 lb',  50, 284.99, 100, 651, 'No haircut. Dogs already groomed here on a schedule only. Therapy bath, ozone soak, dry, comb, ears.'),
    ('Between-Groom Therapy Visit, over 50 lb',   'specialist', 'Over 50 lb', null, 395.99, 135, 652, 'No haircut. Dogs already groomed here on a schedule only. Therapy bath, ozone soak, dry, comb, ears.')
  ) as v(name, cat, band, lbs, price, mins, sort, notes)
 where not exists (select 1 from public.services s where s.name = v.name);

insert into public.services (name, category, species, size_label, base_price, planned_minutes,
                             groomers_needed, needs_consult, online_bookable, can_add_on, active, sort_order, notes, menu_section)
select 'Take-Home Skin Kit', 'add_on', 'dog', 'Any', 39.99, 1, 1, false, false, false, true, 660,
       'Triple oil 1 oz + hydration spray, with a skin therapy or hydro ozone visit. Shelf price for both: $49.98.', 'therapy'
 where not exists (select 1 from public.services where name = 'Take-Home Skin Kit');

create or replace function public.site_price_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', s.name, 'category', s.category, 'species', s.species, 'coat', s.coat_type,
           'maxLbs', s.max_lbs, 'price', s.base_price, 'alacarte', s.alacarte_price, 'family', s.program_family,
           'addOn', s.can_add_on, 'section', s.menu_section) order by s.sort_order, s.name), '[]'::jsonb)
    from public.services s
   where s.active and not s.needs_consult
     and (s.category = 'retail' or s.menu_section is not null
          or (s.online_bookable and s.category in ('groom', 'bath_tidy', 'nails', 'program', 'consult', 'add_on')))
$$;
revoke all on function public.site_price_list() from public;
grant execute on function public.site_price_list() to anon, authenticated;
