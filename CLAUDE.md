# Read this first: Crzy4k9s & Cats 2 system, source of truth

Last checked: December 16, 2026 (repo, live database and Supabase settings, read-only).
Keep this file short. Update the "Current status" and "Known gaps" sections whenever something changes.

## What this is

The system that replaces DaySmart Pet, WaiverMaster and the Google Sheet for Crzy4k9s & Cats 2
(Holland Landing, Ontario). Ellice grooms dogs and owns the system; Shauntra grooms cats.
One home for clients, pets, bookings, prices, payments, notes, report cards and texts.

## How it's built (plain language)

| Piece | What it is | Where it lives |
| --- | --- | --- |
| Database and rules | Supabase (Postgres), project `crzy4k9s`, Canada region, Pro plan. Every business rule (no double bookings, fees, who sees what) is enforced here, so a screen can't break it. | `supabase/migrations/` (one file per change, applied in order, never edited after merging) |
| Client site and staff screens | Plain HTML/CSS/JavaScript, no build step, hosted on Cloudflare Pages at app.crzy4k9s.ca. Client site at `/`, staff screens at `/staff/`. | `web/` |
| Texting | Supabase Edge Function `quo` sends texts through Quo (OpenPhone) every 5 minutes and receives replies. | `supabase/functions/quo/` |
| e-Transfer matching | Read-only Google Apps Script in the business Gmail reads Interac notices every 15 minutes; the database matches them to visits, and staff confirm each one. | `tools/etransfer_script/` |
| DaySmart import | Python script that loads DaySmart's full XML backup. Safe to re-run: it only fills blanks, never overwrites. | `tools/daysmart_import/from_backup.py` |
| Automatic checks | 80 test files build a throwaway database and check the rules. | `tests/run_tests.sh` |

Scheduled jobs in the database: texts every 5 min, a 6 PM closing nudge, VIP birthdays daily.

## How changes happen

1. Claude makes a change on a branch and opens a pull request with a plain-English description.
2. Ellice reviews and clicks Merge.
3. Supabase applies database changes from `main` automatically; Cloudflare publishes `web/`.
   Ellice's rule (Dec 16): changes must apply on merge. Never ask her to paste SQL by hand. If a change can't apply automatically, say why in the PR.

## Hard rules for anyone working here

- **This repository is public.** Never commit client information, DaySmart exports, backups, passwords or keys.
  `.gitignore` blocks spreadsheets and CSVs; the import tool refuses to write inside the repo.
- Don't change the live database by hand. Every change is a new migration in a pull request.
- Before any delete or schema change, ask Ellice.
- Business voice: clinical and factual for science; warm only for pet moments. Never "force free",
  "fear free", "natural" or "clean" as marketing claims. "Certified" only for Ellice's ISB Pet Skin
  Academy Introductory Science certificate and pet CPR. Never diagnose; defer to vets.

## Current status (Dec 16, 2026)

- All 110 migrations in the repo are applied to the live database. Versions match one for one (checked Dec 16 with Supabase's migration list).
  Older PR titles say "paste-in 115", "paste-in 117" and so on: that was a separate numbering for SQL pasted by hand, not a migration count.
- Loaded from DaySmart on Dec 3: about 1,750 clients, 2,200 pets, 4,180 appointments (3,547 done,
  246 upcoming), rabies/health records for 622 pets.
- **Test mode is ON** (`app_settings.test_mode` and `web/config.js`). New clients are created as TEST.
- **Texting is ON but test-only**: texts go only to 2 test numbers; everything else is marked "skipped".
- 363 past appointments are still "booked" (not closed), oldest Jan 5, 2026. Most are DaySmart history
  waiting for the backlog close-out.
- Payments recorded so far are e-Transfers only (203).

## Known gaps (see `docs/daysmart-trial-checklist.md` for the full list)

- No receipts (print or email).
- No money reports (daily/weekly totals by payment method, HST collected, by groomer).
- No deposits.
- No export button inside the app (Supabase backups cover data safety; see `docs/backup-plan.md`).
- Card payments are recorded by hand; the TD terminal is not connected.

## Other docs

- `docs/daysmart-trial-checklist.md`: what's ready for the 2–4 week side-by-side trial, and the must-haves.
- `docs/backup-plan.md`: backups, test restore, and the list of secrets (names only).
- `docs/archive-cleanup-plan.md`: what's outdated and where it should go (nothing deleted yet).
- `docs/rules-scheduling-cancellations-checkout.md`: the booking, cancellation and checkout rules.
- `docs/plans-ready-when-asked.md`: e-Transfer close-out, TD terminal, telling clients, 2027 schedule.
- `docs/working-with-claude.md`: how to get the most out of Claude for this project.
