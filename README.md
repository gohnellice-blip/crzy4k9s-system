# Crzy4k9s & Cats 2 — business system

The new system that will replace DaySmart, WaiverMaster and the Google Sheet:
one home for clients, pets, appointments, prices, payments, notes and texts.

This repository holds the database changes and the staff and client screens
served at app.crzy4k9s.ca. Technical notes: `CLAUDE.md`. Business rules, status
and plans are kept privately, not in this public repository.

## How changes happen

1. Claude prepares a change as a **pull request** with a plain-English description.
2. Ellice reviews it and clicks **Merge**.
3. Supabase applies any database change automatically (GitHub integration, "Deploy to production" on `main`).

Nothing reaches the live database until a pull request is merged.

## What's where

| Folder | What it holds |
| --- | --- |
| `supabase/migrations/` | Numbered database changes, applied in order. Never edit one that's already merged; add a new one instead. |
| `web/` | The client site (`/`) and staff screens (`/staff/`). |
| `docs/` | Technical notes; old docs in `docs/archive/`. |

## Important

- This repository is **public**. It must never contain client information,
  DaySmart exports, passwords or keys.
