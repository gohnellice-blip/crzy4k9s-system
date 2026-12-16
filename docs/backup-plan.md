# Backup plan: code and data

Written Dec 16, 2026. Goal: if anything goes wrong (a bad change, a mistaken delete, an account problem),
the business loses at most one day of data and can be back up in an afternoon.

## What needs protecting

| What | Where it lives now | Already backed up? |
| --- | --- | --- |
| Code (screens, database changes, scripts) | GitHub, this repository | Yes. Every change is a commit; GitHub keeps full history. |
| Client, pet, booking and payment data | Supabase database `crzy4k9s` (Canada) | Yes, daily, kept 7 days (Pro plan). Not yet tested. |
| Pet uploads (photos, vaccine files) | Supabase Storage, bucket `pet-uploads` (empty today) | **No.** Database backups don't include Storage files. |
| Secrets (keys and passwords) | Supabase, Google Apps Script, Quo, Cloudflare | Only in those services. List below; values go in a password manager. |
| DaySmart's own data | DaySmart | Keep the last full XML backup until DaySmart is cancelled, then keep it for 7 years (outside GitHub). |

## The plan

### 1. Daily (automatic, already on)
Supabase Pro takes a backup every day and keeps the last 7.
Check it's working: Supabase → **Database → Backups**. You should see 7 recent dates.

### 2. Weekly export you own (set up once, before the trial)
Supabase's daily backups can't be downloaded, and they live in the same account as the live data.
So once a week we also save our own copy somewhere else.

- **What:** a full copy of the database (`supabase db dump`, data and structure), plus any Storage files once there are some.
- **Where:** a "Crzy4k9s backups" folder on Ellice's computer that syncs to Google Drive. **Never in GitHub** (this repo is public).
- **How:** Claude sets up a small script on Ellice's computer and runs it with her the first time. After that it's a weekly
  calendar reminder (Monday morning) to run it, or a scheduled task on the computer. Keep the last 8 weeks.
- **Needs:** the database password (Supabase → Project Settings → Database). It stays on the computer, never in chat or GitHub.

### 3. One test restore (before the trial starts, about 30 minutes)
A backup you've never restored is a hope, not a backup.
1. Supabase → **Database → Backups** → pick yesterday's backup → **Restore to a new project**
   (never "Restore" on the live project: that replaces live data and takes the system offline).
2. In the new project, Claude counts clients, pets, appointments and payments and compares them with the live numbers.
3. Delete the test project afterwards (it costs money while it exists). Write the date and result at the bottom of this file.
4. Also open the newest weekly export and confirm it isn't empty.

### 4. Optional upgrade: Point-in-Time Recovery
Restores to any minute instead of last night. About US$100/month on Supabase plus a compute upgrade.
Not needed for the trial; worth reconsidering once DaySmart is cancelled and this is the only record.

## Secrets: names only (values never go in GitHub, chat or docs)

| Name | Lives in | What it's for |
| --- | --- | --- |
| `QUO_API_KEY` | Supabase → Edge Functions → Secrets | Sending texts through Quo |
| `QUO_WEBHOOK_SECRET` | Supabase → Edge Functions → Secrets | Checking that incoming texts really come from Quo |
| `SUPABASE_SERVICE_ROLE_KEY` | Provided by Supabase automatically | Full database access for the texting function. Never copy it anywhere. |
| `etransfer_secret` | Supabase table `private.settings`, and the Apps Script's Script properties as `ETRANSFER_SECRET` | Lets the Gmail script hand e-Transfers to the database |
| `SUPABASE_KEY` (publishable key) | `web/config.js`, Apps Script properties | Designed to be public; the database rules decide what it can see |
| Database password | Supabase → Project Settings → Database | Needed for the weekly export |
| Account logins | Supabase, GitHub, Cloudflare, Quo, Google (business Gmail), TD Merchant, DaySmart | Turn on two-step sign-in for each. Keep in a password manager both owners can reach. |

If a secret ever leaks (pasted in chat, committed, emailed): make a new one in that service, update where it's used, and tell Claude which one changed.

## Test restore log
| Date | Backup used | Result | Who |
| --- | --- | --- | --- |
| | | | |
