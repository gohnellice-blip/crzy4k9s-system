-- Short hair cat full service: new price for new cats, existing cats keep theirs (Dec 19, 2026).
-- Ellice (Dec 19): "yes raise SH cats" = Short Haired Feline Full Service (up to 15 lb) $109.99 -> $129.99
-- for NEW cats. Cats who already had this service keep their price (Ellice, Dec 18: existing clients keep their price).
--
--  1. Kept price first: every active cat that already had a short hair full service (done, or booked before
--     this change) and has no kept full groom price yet gets a kept price of $109.99. This uses the existing
--     kept-price system (pet_kept_prices kind 'groom', 20261204002100 + 20261213000200), so:
--       - estimates, online booking, Plan the year and staff booking all use it automatically;
--       - staff can see, change or remove it on the pet's details, like every other kept price;
--       - a kept price that already exists (for example from DaySmart) is never overwritten.
--  2. Then the menu price goes up. Visits that are already booked keep the price they were booked at
--     (quoted prices are stored on each visit and are not recalculated).
--  Unchanged on purpose: the over-15 lb short hair price ($149.99), long hair, hairless and every other price.
--  Safe to run twice.

-- 1. Existing short hair cats keep $109.99.
insert into public.pet_kept_prices (pet_id, kind, price, source, note)
select p.id, 'groom', 109.99, 'staff',
       'Kept short hair price: had a short hair full service before the Dec 2026 price change'
         || coalesce(' (last done ' || to_char(max(private.local_date(a.starts_at)) filter (where a.status = 'done'), 'Mon DD, YYYY') || ')', '')
  from public.appointment_items i
  join public.appointments a on a.id = i.appointment_id
  join public.pets p on p.id = i.pet_id
  join public.clients c on c.id = p.client_id
  left join public.services s on s.id = i.service_id
 where p.species = 'cat' and p.status = 'active' and p.merged_into is null and not coalesce(c.is_test, false)
   and a.status in ('done', 'booked')
   and (s.name = 'Short Haired Feline Full Service'
        or (i.service_id is null and i.description ~* '^\s*short\s+haired\s+feline\s+full\s+service\s*$'))
 group by p.id
on conflict (pet_id, kind) do nothing;

-- 2. New menu price (estimates only, "starting at", plus HST, as for every menu price).
update public.services set base_price = 129.99
 where name = 'Short Haired Feline Full Service' and base_price = 109.99;
