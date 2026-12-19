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

1. Staff screen > **More** > **Settings** > **Accountant login** > type her email > **Save**.
2. Tell her: open app.crzy4k9s.ca/staff/, type your email, tap **Email me a sign-in code**, type the code.

Her first sign-in creates her login and links it as the accountant (trigger `link_accountant` on `auth.users`,
matching `app_settings.accountant_email`). If she already has a login with that email (for example as a client),
Save links it straight away. One accountant login at a time: saving a new email replaces the old one.

## Turn it off

Settings > Accountant login > **Remove**.

## Where it's defined

`supabase/migrations/20261218046000_accountant_login.sql` and `20261219000100_accountant_names_and_codes.sql`, tested in `tests/*_accountant_login_test.sql`.
The staff screen shows her Reports only (`isAcct()` in `web/staff/app.js`).

## Accountant pack

Reports > Download > **Accountant pack**: one .zip for the dates picked (summary, every payment, month by month,
refunds, gift cards still owed, what clients still owed, goodwill visits, and a read-me). Staff choose client and pet
names (default) or reference numbers only; the accountant gets whatever the names setting allows. Gift card codes in the
pack always show only their last 4 characters. Built in the browser (`repPack` in `web/staff/app.js`), no library.
