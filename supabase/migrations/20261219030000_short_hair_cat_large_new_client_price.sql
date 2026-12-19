-- Short hair cat full service OVER 15 lb: $149.99 -> $169.99 for new cats, existing cats keep theirs (Dec 19, 2026).
-- Ellice (Dec 19, decision card): "Raise to $169.99 for new cats". Same rule as 20261219013000 (up to 15 lb):
--  1. Every active cat that already had the over-15 lb short hair full service (done, or booked before this change)
--     and has no kept full groom price yet gets a kept price of $149.99 (pet_kept_prices kind 'groom').
--     Cats with a kept price already (DaySmart prices, or the $109.99 kept short hair price) are never overwritten;
--     a kept groom price covers every full service size for that cat, so they keep it here too.
--  2. Then the menu price goes up. Visits already booked keep the price they were booked at.
--  Unchanged on purpose: up to 15 lb ($129.99 since 20261219013000), long hair, hairless and every other price.
--  Safe to run twice.

insert into public.pet_kept_prices (pet_id, kind, price, source, note)
select p.id, 'groom', 149.99, 'staff',
       'Kept short hair over 15 lb price: had this service before the Dec 2026 price change'
         || coalesce(' (last done ' || to_char(max(private.local_date(a.starts_at)) filter (where a.status = 'done'), 'Mon DD, YYYY') || ')', '')
  from public.appointment_items i
  join public.appointments a on a.id = i.appointment_id
  join public.pets p on p.id = i.pet_id
  join public.clients c on c.id = p.client_id
  join public.services s on s.id = i.service_id
 where p.species = 'cat' and p.status = 'active' and p.merged_into is null and not coalesce(c.is_test, false)
   and a.status in ('done', 'booked')
   and s.name = 'Short Haired Feline Full Service, over 15 lb'
 group by p.id
on conflict (pet_id, kind) do nothing;

update public.services set base_price = 169.99
 where name = 'Short Haired Feline Full Service, over 15 lb' and base_price = 149.99;
