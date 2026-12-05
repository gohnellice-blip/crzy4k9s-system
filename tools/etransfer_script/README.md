# E-Transfers close visits by themselves

`Code.gs` runs inside the crzy4k9s@gmail.com Google account (Google Apps Script), every 15 minutes.
It reads only Interac e-Transfer notification emails and sends the date, amount and sender's name to
`public.etransfers_incoming` (migration `20261204003100_closing_and_etransfers.sql`). The database matches
each one to an open visit (same last name or a name the client paid from before, within 30 days, amount
covers the total with tax, tips up to about 45%) and closes it as paid by e-Transfer. Anything unclear
waits on the staff screen's "To close" list.

- The secret is in Supabase's private schema (`private.settings`, key `etransfer_secret`) and in the
  script's Script properties. It is never in GitHub.
- The first run also sends every e-Transfer since `FIRST_DAY` (the backlog).
- Processed emails get the Gmail label "Crzy4k9s recorded". Remove the label from an email to send it again.

## Setup (once)
1. Supabase → SQL Editor → New query: `select value from private.settings where key = 'etransfer_secret';` → Run → copy the value.
2. Signed in as crzy4k9s@gmail.com, go to script.google.com → New project → name it "Crzy4k9s e-Transfers".
3. Replace everything in `Code.gs` with this file's `Code.gs`. Save.
4. Project Settings (gear) → Script properties → Add `ETRANSFER_SECRET` = the value from step 1, and
   `SUPABASE_KEY` = the publishable key from `web/config.js`. Save.
5. Back in the editor, choose `setUp` in the function menu → Run → allow access when Google asks.
