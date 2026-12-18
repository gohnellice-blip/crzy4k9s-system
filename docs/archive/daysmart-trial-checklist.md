# DaySmart replacement: trial readiness checklist

Checked Dec 16, 2026 by reading the code and the live database (read-only). These marks say whether the feature
**exists and is wired up**, not that it has been clicked through on a real day. The dry run below confirms that.

**Trial plan:** run both systems side by side for 2–4 weeks. DaySmart stays the official record (and keeps sending
its reminders) until the trial passes. Every visit goes into both. At each day's end, compare the two.

## Pass / fail

| Area | Status | What's there / what's missing |
| --- | --- | --- |
| Booking (staff) | ✅ Pass | Day, week and month views; book, move (drag), edit, rebook; no double bookings (enforced in the database); nail-day overlaps; day limits; personal time. |
| Booking (clients online) | ✅ Pass, held | Request and instant booking on a client's plan, single services, meet & greet. Off to the public while test mode is on. |
| Reminders and confirmation texts | ✅ Built, held | Confirmations, reminders, changes, cancellations through Quo; replies and STOP handled; quiet hours. Texting is in **test-only** mode (2 test numbers). Keep it that way during the trial so clients don't get two reminders. |
| Client records | ✅ Pass | About 1,750 clients from DaySmart with phones, emails, addresses, text consent, staff notes, duplicates merge, blocked list. |
| Pet records | ✅ Pass | About 2,200 pets with breed, weight, birthday, vet; care notes kept staff-only; visit history and summaries per pet. |
| Vaccines | ✅ Pass (rabies) | Rabies date tracked and asked for at onboarding/check-in (622 pets have a record). Other vaccines are not tracked as separate fields. |
| Notes | ✅ Pass | Staff-only pet care notes and staff notes; client-visible report cards are kept separate. |
| Report cards | ✅ Built | Dog and cat report cards with home-care options; the client sees them once sent. None sent yet. |
| Waivers / agreements | 🟡 Partial | House rules, policy agreement and vet consent at onboarding. Old WaiverMaster forms can be imported. Not yet used by real clients. |
| Payments: recording | ✅ Pass | Close a visit with cash, debit, credit or e-Transfer, split payments, tips, HST. |
| Payments: e-Transfer | ✅ Pass | Gmail notices auto-match to visits; staff confirm or undo each one. 203 matched so far. |
| Payments: card terminal | 🟡 Manual | The TD terminal still takes cards; staff type the amount into the visit. No automatic link (plan exists). |
| Receipts | ❌ Missing | No printed or emailed receipt. During the trial, DaySmart (or the TD terminal slip) covers receipts. |
| Money reports | ❌ Missing | No daily/weekly totals by payment method, HST collected, tips, or per groomer. There is an e-Transfer scorecard and a "to close" list only. **Needed to compare against DaySmart each day.** |
| Deposits | ❌ Not built | No deposit taking or tracking. Only matters if you take deposits today (please confirm). |
| Cancellations and late fees | ✅ Pass | 48/24-hour policy, fee shown and confirmed before cancelling, recorded as a balance (never charged automatically), staff can waive. |
| No-shows | ✅ Pass | Staff-only; records the fee as a balance; reliability tracking for VIP. |
| Closing the day | 🟡 Backlog | Unclosed visits show on a list and a 6 PM nudge. **363 past visits are still open** (oldest Jan 5), mostly DaySmart history. |
| Data out of DaySmart | ✅ Pass | Full XML backup import works and is safe to re-run (last load Dec 3). Needs one fresh load right before the trial. |
| Data out of the new system | 🟡 Partial | Supabase daily backups exist; no export button and no weekly copy yet (see `backup-plan.md`). |
| Staff logins and phones | ✅ Pass | Ellice and Shauntra logins; staff screens install on a phone like an app. |

## Must-haves before the trial starts (ranked)

1. **Backups proven.** Set up the weekly export and do one test restore (`backup-plan.md`). About an hour with Claude.
   Real client data will be entered for the first time, so this comes first.
2. **Fresh DaySmart load.** Take a new DaySmart Pet Cloud Backup and re-run the import so both systems start from the
   same bookings. It only fills what's missing, so nothing entered in the new system is overwritten.
3. **Daily money summary on the staff screen.** Totals for a day (and week) by payment method, with HST and tips,
   per groomer. This is how you'll know each evening if the two systems agree. Small build (one pull request).
4. **Close the backlog.** Close everything before the trial's start date in one step ("Old DaySmart visits": paid,
   method not recorded) so the "to close" list only shows trial visits. Plan already written in `plans-ready-when-asked.md`.
5. **Decide test mode and texting for the trial.** Recommended: keep texts test-only (DaySmart keeps reminding),
   but turn test mode off so real clients you add aren't marked TEST. This is Ellice's call.
6. **A 30-minute dry run with Claude.** One fake day: book, move, check in, close with cash + debit + e-Transfer,
   cancel with a fee, mark a no-show, write a report card. Fix anything that stumbles.

## Nice-to-have during the trial (not blocking)

- Receipts by email (DaySmart covers this meanwhile).
- Deposits, if you use them.
- Other vaccines beyond rabies, if you want them tracked.
- TD terminal weekly match (plan exists).

## Daily side-by-side routine (5 minutes at closing)

1. Every visit today is closed in both systems.
2. Totals by payment method match (new money summary vs DaySmart end-of-day).
3. Tomorrow's bookings match.
4. Jot anything odd in one running note for Claude. Review together weekly.

**Trial passes when:** two weeks in a row with no missed bookings, totals match every day (or the difference is explained),
and both of you are comfortable with the staff screens. Then: DaySmart reminders off, texting live, clients told in waves.
