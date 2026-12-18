# Archive and cleanup plan

Written Dec 16, 2026. **Nothing here has been moved or deleted.** Each item waits for Ellice's OK.
Rule of thumb: *archive* (move to an `archive/` folder, still in history) rather than delete. GitHub keeps every
old version anyway, so deleting from the repo is reversible; deleting from Supabase, Google or DaySmart is not.

## In this repository

| Item | Why it's outdated | Suggested action | When |
| --- | --- | --- | --- |
| `docs/step-1-foundation.md` | One-time setup steps from Dec 2 ("22 empty tables", "logins come later"). | Move to `docs/archive/`. | Any time |
| `docs/step-2-service-menu-and-prices.md` | Prices and staff rules there have changed many times since (one price list, programs, single services). | Move to `docs/archive/`. Current prices live in the database. | Any time |
| `docs/plans-ready-when-asked.md` | Still useful, but mixes finished, current and future plans. | Keep; trim finished parts after the trial. | After trial |
| `README.md` | Says the client app is "still the separate crzy4k9s-app repository", but the client site now lives in `web/`. | Update the wording and point to `CLAUDE.md`. | With this PR's follow-up |
| `tools/daysmart_import/prepare.py` | The older report-based import; `from_backup.py` replaced it. | Move to `tools/archive/`. | After the fresh load works |
| `tests/` file names (`zzzz…_test.sql`) | Long z-prefixes were used to force run order. Works, but hard to read. | Rename to numbered names (`010_…`). Low value; do only if tests are being touched anyway. | Later |
| 33 images in `web/images/` not used by any page (about 3.8 MB), for example `beforeandaftergroompic.webp`, `c-astronaut.webp`, `d-teeth.webp` | Possibly old versions or saved for future posts. | Ellice confirms which to keep for future posts; move the rest to an archive folder outside the website. | Any time |

## Outside this repository

| Item | Suggested action | When |
| --- | --- | --- |
| Old `crzy4k9s-app` GitHub repository | Mark it "Archived" in GitHub settings (read-only, nothing lost). | After the trial passes |
| Google Sheet (old client site backend) | Download a copy, then make it read-only. Keep for a year. | After the trial passes |
| WaiverMaster | Export all signed waivers first, store them outside GitHub, then cancel. | After the trial passes |
| DaySmart | Final full backup (XML) and reports, store outside GitHub for 7 years (tax records), then cancel. | After the trial passes |
| Classic Claude chat (the long "main") | Don't delete. Use it as an archive to look things up. Move decisions over gradually (see `working-with-claude.md`). | Ongoing |
| Supabase TEST client data | One TEST client exists. Leave it until test mode is switched off, then remove it in a reviewed pull request. | When going live |
