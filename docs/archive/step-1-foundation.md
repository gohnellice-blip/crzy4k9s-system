# Step 1 · Foundation

## What this step adds

**22 empty tables**, grouped like the Blueprint:

| Group | Tables |
| --- | --- |
| People and pets | staff, clients, pets, pet_health, pet_care_notes (staff only), client_reports (for clients) |
| Services and prices | services, service_staff, price_rules |
| Booking | appointments, appointment_items, appointment_staff, staff_hours, time_off |
| Money | payments, balances, goodwill |
| Paperwork and messages | agreements, requests, messages |
| Admin | tasks, staff_notes |

**Who sees what**, enforced by the database itself:

- **Staff (Ellice and Shauntra):** see and change everything. Only the owner can add or change staff accounts.
- **Booking requests and alerts:** go only to staff marked "receives requests" (Ellice).
- **Staff notes and client reports are completely separate places.** Staff notes (coat condition, temperament, handling, owner wishes, groomer notes) are never visible to clients. Report cards, recommendations and home-care notes are written in their own place, and a client sees one once it's marked "sent".
- **A logged-in client:** sees only their own household and their sent reports. They can send appointment and cancel requests for themselves.
- **Visitors who aren't logged in:** see nothing.

## Tested before merging

Both files were run on a local copy of Postgres set up like Supabase. These checks passed:

- A client sees only their own client record, pet, appointment and sent report card: no staff notes, no drafts, and none of the staff list.
- A client can't send a request for another client, or change their own record.
- Shauntra sees every client and every note, and can edit prices.
- Shauntra can't change her own role to owner; Ellice can edit staff details.
- A visitor who isn't logged in is refused.

## After you merge

1. In Supabase, open **Database → Tables**. You should see the 22 tables, all empty.
2. Open **Advisors → Security Advisor** and click **Rerun linter**. Tell Claude if anything shows as an error.
3. Create the two staff logins:
   - **Authentication → Users → Add user → Send invitation**, once for Ellice's email and once for Shauntra's.
   - Each of you opens the invitation email and sets a password.
4. Link those logins to staff:
   - Copy each person's **User UID** from the Users list.
   - In **Table Editor → staff → Insert row**, add one row per person:

| Field | Ellice | Shauntra |
| --- | --- | --- |
| id | Ellice's User UID | Shauntra's User UID |
| display_name | Ellice | Shauntra |
| role | owner | groomer |
| receives_requests | true | false |

Logging in to actually use the system comes with the staff screens in a later step.
