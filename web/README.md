# The website and staff screens

Plain HTML, CSS and JavaScript, served by Cloudflare Pages (build output folder: `web`).

- `/` : the client site, copied as-is from crzy4k9s-app (landing page, new-client intake, call back,
  feedback, lost link, personal links, cancel and "+" requests, Staff 1 / Staff 2 pages).
  The only change: instead of the Google Sheet, it talks to the new system through two doors,
  `site_post` and `site_get` (see `supabase/migrations/20261203000900_site_api.sql`).
  Every client-visible word is unchanged.
- `/staff/` : the staff screens (sign in, day view, Start/Done, booking).

While test mode is on (`app_settings.test_mode` in the database, `TEST_MODE` in `config.js`),
every new client is created as a TEST client.
Both must be switched together: the client site follows the database setting, the staff screen follows `config.js`.
