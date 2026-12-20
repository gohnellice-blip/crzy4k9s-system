# Family area

A small private space, separate from the salon's clients, where a parent asks two staff members ("helpers")
for time to look after a child, and the family leaves notes for each other. It has its own look (sage and warm
neutrals) and its own page at app.crzy4k9s.ca/family/. Helpers open it from the round sage family button at the end of the Mine/All row in the staff app, so
there is no second app or login for them.

No names or family details are in this repository. People are added in the app by staff.

## How it is walled off

| Piece | Rule |
| --- | --- |
| Tables | Schema `family` (members, hours, visits, notes, info). Not exposed by the data API; no table rights for `anon` or `authenticated`; RLS on with no policies. |
| Access | Only through `public.family_*` functions. Each checks that the signed-in person is an active family member (setup: staff). |
| Parent login | Made from an email staff add; signs in at /family/ with an emailed code. Never staff and never a client, so every salon function refuses it. A staff email can't be added as a parent. |
| Three people only | Two helpers and one parent at most, enforced on the table itself (trigger `family_members_three`). Switching someone off frees their place. |
| Helpers | Active staff (owner or groomer) added as helpers. The accountant and look-only reviewer logins never get the family button. |
| Open times | Worked out in the database: a helper's family hours, minus grooming visits, breaks, time off and other family visits. Only start and end times leave it, never a client, pet or reason. |
| Salon calendar | A confirmed family visit adds time off called "Personal" for that helper, so online booking skips it. Cancelling or changing the visit removes it. |
| Deleting | Nothing is deleted: people are switched off, visits are cancelled, notes are hidden. |

## Using it (staff, first time)

1. Staff app > round sage **family** button beside Mine/All (shows for staff before anyone is set up) > type your name > **Start the family area**.
2. The gear at the top > **Who can use this** > add the other helper (pick them from the staff list) and the parent (name and email).
3. Each helper sets **My family hours** under the gear at the top.
4. Tell the parent: open app.crzy4k9s.ca/family/, type your email, tap **Email me a code**, type the code. It can be saved to the phone's home screen.

## How a visit goes

- Parent picks an open time (or any time; times outside open hours are flagged for the helper) and sends a request. "Either" lets whichever helper answers first take it.
- Helper answers **Yes**, **Suggest another time** or **Can't**. Helpers can also offer a time, or add one already agreed.
- Either side can cancel; the parent can change a time (it goes back to "asked").
- Repeat every week until a date (up to 26 weeks), for parents and helpers. Weeks where that helper already has family time are skipped. "Cancel this and the rest of the repeat" stops a series. (`20261220050000_family_repeats.sql`)
- Home has a month calendar: filled dot = confirmed, ring = waiting; tap a day to see it or add a time.

## Where it's defined

`supabase/migrations/20261220020000_family_area.sql`, tested in `tests/*_family_area_test.sql`.
Page: `web/family/` (`family.js`, `family.css`). One screen, no tabs: action tiles, answers waiting, next visit, month calendar, coming up, notes, open times; the gear holds hours, people and setup. Only the parent, in a browser (never in the staff app), sees an "Add to home screen" card until it is installed or dismissed. Staff button: `countFamily()`, `#open-family` and `#family-page` in `web/staff/`.

Limit added in `20261220040000_family_three_people.sql`.

Not built yet: email or phone reminders (the family button shows a count; the parent sees answers when they open the page).
