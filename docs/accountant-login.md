# Accountant login (SH-30)

A login for the salon's accountant that opens **Reports only** and can **only look**.

## What it can and can't do

| Can | Can't |
| --- | --- |
| Sign in at app.crzy4k9s.ca/staff/ with an emailed code (no password) and see Reports for any dates | See the calendar, client records, notes, texts, settings or gift card lists |
| Use every Reports tab and download, including the Accountant pack | Change, add or delete anything (refunds, sales, fees, bookings) |
| See client names and pet names on payments, goodwill visits and what's owed (on by default) | See phone numbers, emails or addresses (never in the report) |
| See a client reference (C- and 6 characters) on every line | See full gift card codes (only the last 4 characters) |

Every staff action and every table rule in the database checks "is this active staff?". The accountant
always answers no, even if her row is marked active by mistake. Only `staff_money_report` lets her in.
Staff can switch names off (Settings > Accountant login > "Reference numbers only"); then the report leaves
client and pet names out for her (`app_settings.accountant_sees_names` = `false`).

## Turn it on (staff, 1 minute, no Supabase step, no password)

1. Staff screen > **More** > **Settings** > **Accountant login** > type her email > **Save**. If the accountant is a client too,
   use the email on the client file, so one sign-in opens both.
2. She signs in on the client site with an emailed code. Her Home has an **Accounting** button at the top.
   (An accountant who isn't a client signs in at app.crzy4k9s.ca/staff/ with **Email me a sign-in code**.)

Her first sign-in creates her login and links it as the accountant (trigger `link_accountant` on `auth.users`,
matching `app_settings.accountant_email`). If she already has a login with that email, Save links it straight away.
One accountant login at a time: saving a new email replaces the old one.

## Two emails: her own accounting page

- `/accounting/` is her own page: sign in with the accounting email and a code, add it to the home screen with its own icon. It opens
  `/staff/?books`, with its own saved sign-in (`crzy4k9s-books`), so it never touches the client or staff sign-ins on that device.
- Settings > Accountant login > **Is she a client too?**: the email on her client file. Her own client Home then shows the Accounting icon
  (`app_settings.accountant_client`, `accountant_home()` answers `door`). It is only a signpost: the pets' sign-in can't open Reports.
- The accounting email typed on the client site's sign-in goes to the same place.

## Accounting mode (one email for both)

- `/staff/?accounting` uses the client site's saved sign-in (`crzy4k9s-auth`), one copy for both pages, so neither signs the
  other out. Anyone who isn't the accountant is sent back to the client site. The database decides either way.
- **Tell us what you need** saves to `accountant_notes`. Staff see it in Notifications ("From your accountant"), answer, and mark
  it done; the answer shows in accounting mode, with a count on the Accounting button. Nothing is texted or emailed.
- Dates before January 2027 show a note that they are incomplete here (also in the pack's read-me).

## Turn it off

Settings > Accountant login > **Remove**.

## Where it's defined

`supabase/migrations/20261218046000_accountant_login.sql` `20261219000100_accountant_names_and_codes.sql`
and `20270102100000_accounting_mode.sql`, tested in `tests/*_accountant_login_test.sql`.
The staff screen shows her Reports only (`isAcct()` in `web/staff/app.js`).

## Accountant pack

Reports > Download > **Accountant pack**: one .zip for the dates picked (summary, every payment, month by month,
refunds, gift cards still owed, what clients still owed, goodwill visits, and a read-me). Staff choose client and pet
names (default) or reference numbers only; the accountant gets whatever the names setting allows. Gift card codes in the
pack always show only their last 4 characters. Built in the browser (`repPack` in `web/staff/app.js`), no library.
