# Crzy4k9s & Cats 2 — business system

The new system that will replace DaySmart, WaiverMaster and the Google Sheet:
one home for clients, pets, appointments, prices, payments, notes and texts.

The full design is the **Crzy4k9s System Blueprint** (Claude doc).
This repository holds the database changes and, later, the staff and client
screens served at app.crzy4k9s.ca.

## How changes happen

1. Claude prepares a change as a **pull request** with a plain-English description.
2. Ellice reviews it and clicks **Merge**.
3. Supabase applies any database change automatically (GitHub integration, "Deploy to production" on `main`).

Nothing reaches the live database until a pull request is merged.

## What's where

| Folder | What it holds |
| --- | --- |
| `supabase/migrations/` | Numbered database changes, applied in order. Never edit one that's already merged; add a new one instead. |
| `docs/` | Plain-English notes for each build step, including what to check after merging. |

## Important

- This repository is **public**. It must never contain client information,
  DaySmart exports, passwords or keys.
- The live client app is still the separate `crzy4k9s-app` repository. It is not
  touched during this build.
