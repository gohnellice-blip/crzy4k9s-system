-- Paste-in 111 (Ellice, Dec 14): single services, add-ons, spa upgrade, take-home items. Safe to run twice.
-- No appointment, kept price or client record is touched.

alter table public.services add column if not exists can_add_on boolean not null default false;

update public.services set name = 'Nail Grinding', base_price = 15, can_add_on = true, species = 'dog',
       notes = 'Add-on only: with a dog nail trim, full service or monthly visit.'
 where category = 'add_on' and name in ('Nail Buffing', 'Nail Grinding');
update public.services set species = 'dog', can_add_on = true where category = 'add_on' and name = 'Triple Oil Application';
update public.services set notes = 'Starting price.' where category = 'add_on' and name = 'Ear Cleaning';

insert into public.services (name, category, species, base_price, size_label, sort_order, online_bookable, planned_minutes, can_add_on, notes)
select v.name, v.category, v.species, v.price, 'Any', v.sort, v.online, v.mins, v.addon, v.notes
  from (values
    ('Eye Cleaning',                     'add_on', 'any', 12::numeric, 407, true,  5, false, null),
    ('Eye and Ear Care',                 'add_on', 'any', 32,          408, true, 15, false, null),
    ('Eye Trim',                         'add_on', 'any', 44,          409, true, 15, false, 'Only the hair in front of the eyes. Time varies.'),
    ('Impawfect Paw Tidy',               'add_on', 'any', 44,          410, true, 15, false, 'Long hair around and on top of the paws. No nails, no bath.'),
    ('Sanitary Trim',                    'add_on', 'any', 16,          411, true, 10, false, null),
    ('Spa Upgrade',                      'add_on', 'dog', 15,          412, true, 10, true,  'Add-on only.'),
    ('Breath Spray',                     'add_on', 'any', 6,           413, true,  2, true,  'Add-on, by request.'),
    ('Soos Rescue Cream (take home)',    'retail', 'any', 19.99,       601, false, 5, false, null),
    ('Triple Oil, 1 oz (take home)',     'retail', 'any', 29.99,       602, false, 5, false, null),
    ('Hydration Spray (take home)',      'retail', 'any', 19.99,       603, false, 5, false, null),
    ('Mini Balm (take home)',            'retail', 'any', 8.99,        604, false, 5, false, null)
  ) as v(name, category, species, price, sort, online, mins, addon, notes)
 where not exists (select 1 from public.services s where s.name = v.name);

-- The public price list also carries take-home items and says which services are add-ons only.
create or replace function public.site_price_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', s.name, 'category', s.category, 'species', s.species, 'coat', s.coat_type,
           'maxLbs', s.max_lbs, 'price', s.base_price, 'alacarte', s.alacarte_price, 'family', s.program_family,
           'addOn', s.can_add_on) order by s.sort_order, s.name), '[]'::jsonb)
    from public.services s
   where s.active and not s.needs_consult
     and (s.category = 'retail' or (s.online_bookable and s.category in ('groom', 'bath_tidy', 'nails', 'program', 'consult', 'add_on')))
$$;
revoke all on function public.site_price_list() from public;
grant execute on function public.site_price_list() to anon, authenticated;
