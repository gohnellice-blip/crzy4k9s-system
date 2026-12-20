# Crzy4k9s & Cats 2 system: technical notes

Last checked: December 18, 2026 (repo at main `a5c53c4`, 113 migrations).

**This file is not the source of truth for rules, status or plans.** Those live in one place only:
Ellice's private project docs (`project-docs\` on her laptop: start with `NEXT_CHAT_BRIEF.md`, rules in `RULES.md`).
This repository is public, so those docs are never copied here. If you can't reach them, ask before deciding
anything about business rules, wording, prices or status. Never restate a business rule in this repo.

## How it's built

| Piece | What it is | Where it lives |
| --- | --- | --- |
| Database and rules | Supabase (Postgres), Canada region. Business rules are enforced in the database so a screen can't break them. | `supabase/migrations/` (one file per change, applied in order, never edited after merging) |
| Client site and staff screens | Plain HTML/CSS/JavaScript, no build step, Cloudflare Pages at app.crzy4k9s.ca. Client site at `/`, staff screens at `/staff/`. | `web/` |
| Texting | Supabase Edge Function `quo` sends texts through Quo and receives replies. | `supabase/functions/quo/` |
| e-Transfer matching | Read-only Google Apps Script reads Interac notices; the database matches them to visits; staff confirm each one. | `tools/etransfer_script/` |
| DaySmart import | Python script that loads DaySmart's full XML backup. Only fills blanks, never overwrites. | `tools/daysmart_import/from_backup.py` |
| Automatic checks | Test files build a throwaway database and check the rules. | `tests/run_tests.sh` |

## How changes happen

1. Claude makes a change on a branch and opens a pull request with a plain-English description.
2. Ellice reviews it and clicks Merge. Claude never merges.
3. **Merging applies any new migration to the live database automatically** (Supabase GitHub integration on `main`),
   and Cloudflare publishes `web/`. So a PR with a migration is a live database change the moment it merges:
   say so plainly in the PR, and get Ellice's OK for that exact change first.

## Hard rules for this repository

- **It is public.** Never commit client (owner) names, or pet names from client records. Exception: a pet's first name on a
  photo or story Ellice has approved (project-docs `RULES.md` §0). Never commit DaySmart exports, backups, passwords, keys or anything from
  the private project docs. `.gitignore` blocks spreadsheets and CSVs; the import tool refuses to write inside the repo.
- Don't change the live database by hand. Every change is a new migration in a pull request. Migrations are safe to run twice.
- Run `node --check` on a copy of every changed web JS file before a PR (`web/staff/app.js` is a module: one duplicate
  `const` blanks the whole staff screen).
- No scratch files in the repo. Archive, don't delete: superseded docs go to `docs/archive/` with a line in its README.

## Other docs here (technical only)

- `docs/backup-plan.md`: backups, test restore, and the list of secrets (names only).
- `docs/test-reviewer-login.md`: the look-only TEST reviewer role.
- `docs/accountant-login.md`: the look-only accountant role (Reports only, emailed-code sign-in, names on unless switched off).
- `docs/family-area.md`: the private family area (its own page at `/family/`, family button for helpers), walled off from client data.
- `docs/archive/`: old docs kept for history; don't rely on them.
