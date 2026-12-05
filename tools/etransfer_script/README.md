# E-Transfers close visits by themselves (and a person checks each one)

`Code.gs` runs inside the crzy4k9s@gmail.com Google account (Google Apps Script), every 15 minutes.
It is **read-only**: `appsscript.json` gives it Gmail read permission only, so it cannot send, delete,
move, label or change any email. It reads only Interac e-Transfer notifications and sends the date,
amount and sender's name to `public.etransfers_incoming`.

The database matches each one to an open visit (same last name or a name the client paid from before,
within 30 days, amount covers the total with tax, tips up to about 45%) and closes it as paid by
e-Transfer. Every automatic match then waits on the staff screen ("Auto-matched: please check") until
Shauntra or Ellice taps **Looks right** or **Undo** (Undo puts everything back). Anything unclear waits
on "E-Transfers to check". Nothing is guessed.

- Secret: Supabase private schema (`private.settings`, key `etransfer_secret`) and the script's Script
  properties. Never in GitHub.
- The first run sends every e-Transfer since `FIRST_DAY` (the backlog). Later runs re-read the last
  3 days; duplicates are ignored.

## Setup (once). No "Deploy" needed: it runs on a timer.
1. Supabase → SQL Editor → New query: `select value from private.settings where key = 'etransfer_secret';` → Run → copy the value.
2. Signed in as crzy4k9s@gmail.com, go to script.google.com → New project → name it "Crzy4k9s e-Transfers".
3. Project Settings (gear) → tick "Show appsscript.json manifest file in editor".
4. Editor → `appsscript.json` → replace everything with this folder's `appsscript.json`. Save.
5. Editor → `Code.gs` → replace everything with this folder's `Code.gs`. Save.
6. Project Settings → Script properties → add `ETRANSFER_SECRET` (step 1) and `SUPABASE_KEY` (the publishable key in `web/config.js`). Save.
7. Editor → choose `setUp` → Run → allow access. Google should list only: read your email, connect to an external service, run when you're not present.
