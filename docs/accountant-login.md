# Accountant login (SH-30)

A login for the salon's accountant that opens **Reports only** and can **only look**.

## What it can and can't do

| Can | Can't |
| --- | --- |
| Sign in at app.crzy4k9s.ca/staff/ and see Reports for any dates | See the calendar, clients, pets, notes, texts, settings or gift card lists |
| Use every Reports tab and download (CSV, print/PDF) | Change, add or delete anything (refunds, sales, fees, bookings) |
| See each payment by a client reference (C- and 6 characters) | See phone numbers, emails or addresses (never in the report) |
| See client names, only if staff switch that on in Settings | See full gift card codes (only the last 4 characters) |

Every staff action and every table rule in the database checks "is this active staff?". The accountant
always answers no, even if her row is marked active by mistake. Only `staff_money_report` lets her in,
and it hides names unless `app_settings.accountant_sees_names` is `true`.

## Turn it on (staff, about 3 minutes, no SQL)

1. Supabase dashboard > project **crzy4k9s** > **Authentication** > **Users** > **Add user** > **Create new user**.
2. Her email, a password, tick **Auto Confirm User**. Create. Give her the password yourself (phone or in person);
   never save it in GitHub or a doc.
3. Staff screen > **More** > **Settings** > **Accountant login** > type the same email > **Link**.
4. Choose **Reference numbers** (default) or **Client names** for what she sees.

One accountant login at a time: linking a new email replaces the old one.

## Turn it off

Settings > Accountant login > **Remove**, or delete the user in Supabase > Authentication > Users.

## Where it's defined

`supabase/migrations/20261218046000_accountant_login.sql`, tested in `tests/*_accountant_login_test.sql`.
The staff screen shows her Reports only (`isAcct()` in `web/staff/app.js`).

## Accountant pack

Reports > Download > **Accountant pack**: one .zip for the dates picked (summary, every payment, month by month,
refunds, gift cards still owed, what clients still owed, goodwill visits, and a read-me). Staff choose reference
numbers (default) or client names; the accountant gets whatever the names setting allows. Gift card codes in the
pack always show only their last 4 characters. Built in the browser (`repPack` in `web/staff/app.js`), no library.
