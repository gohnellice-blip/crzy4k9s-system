# Step 2, Part 1: the service menu and the price calculator

## What this adds

- **The full service menu** (54 services) with the prices decided on Dec 2 and 3, 2026:
  - Dogs, by size (up to 20 / 30 / 40 / 50 lb, over 50 lb) and coat type: full service, short coat, shedding coat, curly or dense coat, bath and tidy.
  - Complex Coat Care (3 levels), cat full service, Two-Groomer Matting Removal for cats (3 levels, two groomers booked).
  - Nails and nail packages, add-ons, puppy and kitten programs, consultations, the themed photo package.
- **The price rules**: handling levels ($25 / $50 / $75), Catch-up and Reset, regular and specialist cancellation fees, late arrivals, bath-and-tidy in a row, two misses in 12 months, the silent-miss follow-up.
- **One calculator, `quote_price`**: base price + handling level + timing step (each worked out on the base and added, never multiplied), rounded to the nearest .99. Specialist work, nails, add-ons and the rest stay at their fixed prices.

## Draft prices

Every dog price is a draft, built from "book time" at $100 an hour. Real groom times collected in January and February decide the final prices before March 1. Changing a price later is a one-line update.

## Not included yet

- **Ozone bath** and **sedated grooms with the vet**: still being assessed.
- **Hand stripping**: no separate service. For skin health it's priced as the dog's regular groom; for style goals it's Complex Coat Care.
- **Who does what** (dogs: Ellice; full cat grooms: Shauntra; cat nails: both): added once the staff logins exist.
- **Staff hours, breaks, nail blocks and day limits**: Step 2, Part 2, also after the staff logins.

## Checks run

55 automatic checks pass, including the examples in the Pricing and Policy Framework:
a small dog at Level 2 is $159.99, with Catch-up $183.99 and Reset $219.99;
up to 40 lb Catch-up $194.99 and Reset $247.99; a handling level of 4 is refused.

## After merging

In Supabase, open **Database → Migrations**. A fourth entry ending in `20261203000100` should appear.
Then open **Table Editor → services**: you should see the full menu.

## Part 1b: changes after review (Dec 3)

- "Pelt Care" renamed, finally **Two-Groomer Matting Removal** (migration 20261203000300).
- Spot matting is a **flat $39** (dog or cat); the per-15-minute dematting add-on is removed.
- Hand stripping is no longer a separate service.

After merging, Supabase → Database → Migrations shows a fifth entry ending in `20261203000200`.

# Step 2, Part 2a: who does which service, and day limits

- Dogs: Ellice. Cats: Shauntra. Services for both species (nails, Then Some, the Nail Trim Extraordinaire, programs, consultations, ear cleaning, balm, triple oil) follow the pet: dogs with Ellice, cats with Shauntra. Cat nail trims: either.
- Two-Groomer Matting Removal: Shauntra works, Ellice holds; both are booked.
- Day limits: open no earlier than 9 AM, closed by 8 PM, full service finished by 6 PM (evenings planned separately). Ellice up to 4 days a week. Shauntra up to 6 hours and 8 cats a day.
- Available days: Monday to Friday for both, Saturday for Ellice. No planned breaks; bookings decide which days are worked.

After merging: Supabase → Database → Migrations shows an entry ending in `20261203000400`; Table Editor → service_staff and staff_hours are filled in.
