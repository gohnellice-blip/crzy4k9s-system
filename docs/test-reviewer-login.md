# TEST reviewer login (for Fable or any outside reviewer)

A login to the staff screens that can **only look** and **only sees pretend TEST clients**.

## What it can and can't do

| Can | Can't |
| --- | --- |
| Sign in at app.crzy4k9s.ca/staff/ | See any real client, pet, visit, note, payment or text |
| See TEST households (names start with "TEST"), their pets, visits, notes and money | Change, add or delete anything (bookings, clients, prices, fees, settings) |
| See the service menu, prices and booking rules | Send or queue a text |
| | See Ellice's or Shauntra's link codes, time off, or the texting phone numbers |
| | Be booked: it has no services or hours and is marked not active |

Every staff action in the database checks "is this active staff?". A reviewer always answers no,
so buttons that change things will show an error. That is expected.

## Turn it on (Ellice, about 2 minutes, no SQL)

1. Supabase dashboard > project **crzy4k9s** > **Authentication** > **Users**.
2. **Add user** > **Create new user**.
3. Email: `fable-test@crzy4k9s.ca` (exactly this; the inbox doesn't need to exist).
4. Choose a password. Tick **Auto Confirm User**. Create.
5. Give the email and password to the reviewer yourself. Don't save the password in GitHub or a doc.

The login is linked as "TEST Reviewer (Fable)" automatically.

To give the reviewer something to look at, sign in as yourself and use the existing
"fill a test day" button; it only creates TEST households.

## Turn it off

Supabase dashboard > Authentication > Users > find `fable-test@crzy4k9s.ca` > **Delete user**.
The reviewer's staff row is removed with it. To turn it on again later, repeat "Turn it on".

## Where it's defined

`supabase/migrations/20261216000100_test_reviewer.sql`, tested in `tests/*_test_reviewer_test.sql`.
