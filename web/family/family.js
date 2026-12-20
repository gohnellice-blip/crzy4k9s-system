// Family Circle: a private family page for asking helpers for time and leaving notes.
// Everything is checked by the database (public.family_* functions): this page only shows what it is given.
// One screen, no tabs. Opened inside the staff app's Family page with ?in=staff (same sign-in, no second login).
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';

const db = createClient(SUPABASE_URL, SUPABASE_KEY);
const TZ = 'America/Toronto';
const $ = (id) => document.getElementById(id);
const EMBED = new URLSearchParams(location.search).get('in') === 'staff';
if (EMBED) document.body.classList.add('embedded');

function el(tag, attrs = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'style') e.style.cssText = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of kids.flat()) if (c != null && c !== false) e.append(c.nodeType ? c : String(c));
  return e;
}

// ---------- times (always Toronto) ----------
const fmtDay = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric' });
const fmtTime = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, hour: 'numeric', minute: '2-digit', hour12: true });
const fmtStamp = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true });
const partsFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
const time = (d) => fmtTime.format(new Date(d)).replace(/\s?([ap])\.?m\.?/i, (m, x) => ' ' + x.toLowerCase() + 'm');
const day = (d) => fmtDay.format(new Date(d));
const stamp = (d) => fmtStamp.format(new Date(d)).replace(/\s?([ap])\.?m\.?/i, (m, x) => ' ' + x.toLowerCase() + 'm');
const span = (a, b) => day(a) + ' · ' + time(a) + ' to ' + time(b);
function torontoParts(d) {
  const p = Object.fromEntries(partsFmt.formatToParts(new Date(d)).map((x) => [x.type, x.value]));
  return { date: `${p.year}-${p.month}-${p.day}`, time: `${p.hour}:${p.minute}` };
}
// "2026-12-22" + "14:30" in Toronto -> ISO moment.
function zoned(dateStr, timeStr) {
  const [y, m, d] = dateStr.split('-').map(Number); const [hh, mm] = timeStr.split(':').map(Number);
  const guess = Date.UTC(y, m - 1, d, hh, mm);
  const p = torontoParts(guess);
  const [py, pm, pd] = p.date.split('-').map(Number); const [ph, pmi] = p.time.split(':').map(Number);
  const offset = Date.UTC(py, pm - 1, pd, ph, pmi) - guess;
  return new Date(guess - offset).toISOString();
}
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

// ---------- plain-words errors ----------
const WORDS = {
  not_family: 'This page is private. Ask Ellice to add your email.',
  end_before_start: 'The end time needs to be after the start time.',
  too_long: 'Up to 24 hours at a time.',
  in_the_past: 'That time has already passed.',
  already_closed: 'That one was already answered or cancelled. Pull down to refresh.',
  not_yours_to_answer: 'That one is not yours to answer.',
  staff_email: 'That email belongs to a staff login. Add them as a helper instead.',
  email_needed: 'Type an email address.',
  name_needed: 'Type a name (up to 40 letters).',
  helper_is_staff: 'Pick who this helper is in the staff list.',
  all_weeks_taken: 'Every one of those weeks already has family time booked, so nothing new was added.',
  weeks_1_to_26: 'A repeat can run up to 26 weeks. Pick an earlier end date.',
  family_full_helpers: 'There are already two helpers. Only three people can use this.',
  family_full_parent: 'There is already a parent. Only three people can use this.',
};
const say = (err) => { const m = err?.message || String(err); return WORDS[m] || m; };
async function rpc(fn, args) {
  const { data, error } = await db.rpc(fn, args);
  if (error) throw error;
  return data;
}

// ---------- state ----------
let home = null;      // family_home()
let open = null;      // family_open_times()
let pick = null;      // helper id for the open-times strip ('' = either)
const me = () => home?.me;
const isHelper = () => me()?.role === 'helper';
const member = (id) => home?.members.find((m) => m.id === id);
const nameOf = (id) => member(id)?.name || 'Either helper';
const helpers = () => (home?.members || []).filter((m) => m.role === 'helper');
const DEFAULT_COLORS = ['#8fa58a', '#c9a27e', '#9aa7b8', '#b59fb8'];
function colorOf(id) {
  const m = member(id); if (!m) return 'var(--oat)';
  return m.color || DEFAULT_COLORS[(home.members.indexOf(m)) % DEFAULT_COLORS.length];
}
const who = (id) => el('span', { class: 'who' }, el('span', { class: 'dot', style: 'background:' + colorOf(id) }), nameOf(id));
const STATUS = { asked: ['Asked', ''], suggested: ['New time suggested', ''], confirmed: ['Confirmed', 'ok'], declined: ["Can't make it", 'off'], cancelled: ['Cancelled', 'off'] };
const pill = (s) => el('span', { class: 'pill ' + STATUS[s][1] }, STATUS[s][0]);

// ---------- sign in ----------
let codeEmail = '';
$('email-form').addEventListener('submit', async (e) => {
  e.preventDefault(); $('signin-error').hidden = true;
  const email = $('email').value.trim().toLowerCase();
  $('send-code').disabled = true;
  const { error } = await db.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
  $('send-code').disabled = false;
  if (error) return showSigninError('The code could not be sent (' + error.message + '). Wait a minute and try again.');
  codeEmail = email; $('code-form').hidden = false; $('code').focus();
  $('code-sent').textContent = 'We emailed a code to ' + email + '. Use the newest email if you asked twice.';
});
$('code-form').addEventListener('submit', async (e) => {
  e.preventDefault(); $('signin-error').hidden = true;
  const { error } = await db.auth.verifyOtp({ email: codeEmail, token: $('code').value.replace(/\D/g, ''), type: 'email' });
  if (error) return showSigninError('That code did not work. Check the newest email, or ask for a new code.');
  start();
});
function showSigninError(t) { $('signin-error').textContent = t; $('signin-error').hidden = false; }
function showSignin() { $('signin').hidden = false; $('app').hidden = true; $('open-settings').hidden = true; }

async function start() {
  const { data } = await db.auth.getSession();
  if (!data.session) { if (EMBED) return draw(el('div', { class: 'card' }, el('p', {}, 'Sign in to the staff app first.'))); return showSignin(); }
  try {
    home = await rpc('family_home');
  } catch (err) {
    if (err.message === 'not_family') {
      // Staff before the first helper exists: offer setup. Anyone else: a private-page note.
      const badge = await rpc('family_badge').catch(() => null);
      if (badge?.can_set_up) return drawFirstSetup();
      $('signin').hidden = true; $('app').hidden = false;
      return draw(el('div', { class: 'card' }, el('h2', {}, 'This page is private'),
        el('p', { class: 'small' }, 'This login is not on the family list. Ask Ellice to add your email.'),
        EMBED ? null : el('button', { class: 'btn soft', onclick: signOut }, 'Sign out')));
    }
    return draw(el('p', { class: 'error' }, 'Could not load: ' + say(err)));
  }
  $('signin').hidden = true; $('app').hidden = false; $('open-settings').hidden = false;
  render();
}
async function signOut() { await db.auth.signOut(); location.reload(); }
async function refresh() {
  try { home = await rpc('family_home'); open = null; render(); } catch (err) { toast(say(err)); }
}
document.addEventListener('visibilitychange', () => { if (!document.hidden && home) refresh(); });
// The staff app asks for a refresh when its Family page is opened again.
window.addEventListener('message', (e) => { if (e.origin === location.origin && e.data === 'family-refresh' && home) refresh(); });

function draw(...nodes) { $('app').hidden = false; $('app').replaceChildren(...nodes.flat().filter(Boolean)); }
function toast(t) { const n = el('div', { class: 'card', style: 'border-color:var(--clay)' }, t); $('app').prepend(n); setTimeout(() => n.remove(), 5000); }

$('open-settings').addEventListener('click', () => settingsSheet());
function render() { drawHome(); }

// ---------- visits ----------
const live = () => home.visits.filter((v) => ['asked', 'suggested', 'confirmed'].includes(v.status));
function needsMe(v) {
  if (new Date(v.ends_at) < new Date()) return false;
  if (isHelper()) return v.status === 'asked' && (v.helper_id === me().id || (!v.helper_id && !v.declined_by.includes(me().id)));
  return v.status === 'suggested';
}
function visitRow(v) {
  return el('button', { class: 'visit', onclick: () => openVisit(v) },
    el('div', { class: 'when' }, span(v.starts_at, v.ends_at), pill(v.status)),
    el('div', { class: 'small' }, who(v.helper_id), v.series_id ? ' · weekly' : '', v.place ? ' · ' + v.place : '', v.note ? ' · "' + v.note + '"' : ''));
}

// ---------- the one screen ----------
const MON = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, month: 'short' });
const DOW = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short' });
function dateBlock(d) {
  return el('div', { class: 'dateblk' }, el('span', { class: 'mo' }, MON.format(new Date(d)).replace('.', '')),
    el('span', { class: 'dd' }, torontoParts(d).date.slice(8).replace(/^0/, '')), el('span', { class: 'wd' }, DOW.format(new Date(d)).replace('.', '')));
}
function avatar(id, big) {
  const n = nameOf(id);
  return el('span', { class: 'avatar' + (big ? ' big' : ''), style: 'background:' + colorOf(id), title: n }, id ? n.trim().charAt(0).toUpperCase() : '?');
}
function greeting() {
  const h = Number(torontoParts(Date.now()).time.slice(0, 2));
  return (h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening') + (me()?.name ? ', ' + me().name : '');
}
function tile(icon, label, onclick, extra) {
  return el('button', { class: 'tile', onclick }, el('span', { class: 'tile-ico', 'aria-hidden': 'true' }, icon), el('span', {}, label), extra || null);
}
const ICON_CAL = () => { const t = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); t.setAttribute('viewBox', '0 0 24 24'); t.innerHTML = '<path d="M4 6h16v14H4zM4 10h16M9 3v4M15 3v4M12 13v5M9.5 15.5h5"/>'; return t; };
const ICON_NOTE = () => { const t = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); t.setAttribute('viewBox', '0 0 24 24'); t.innerHTML = '<path d="M5 5h14v10H10l-5 4z"/>'; return t; };
const ICON_HEART = () => { const t = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); t.setAttribute('viewBox', '0 0 24 24'); t.innerHTML = '<path d="M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z"/>'; return t; };

// ---------- "Add to home screen" card: only for the parent, only in a browser (never inside the staff app) ----------
let installPrompt = null;
window.addEventListener('beforeinstallprompt', (e) => { e.preventDefault(); installPrompt = e; if (home) drawHome(); });
window.addEventListener('appinstalled', () => { installPrompt = null; localStorage.setItem('family-install-hidden', '1'); if (home) drawHome(); });
const standalone = () => window.matchMedia('(display-mode: standalone)').matches || window.navigator.standalone === true;
const isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
function installCard() {
  if (EMBED || isHelper() || standalone() || localStorage.getItem('family-install-hidden')) return null;
  const hide = () => { localStorage.setItem('family-install-hidden', '1'); drawHome(); };
  const steps = isIOS
    ? el('ol', { class: 'install-steps' }, el('li', {}, 'Open this page in Safari.'), el('li', {}, 'Tap the Share button (the square with an arrow).'), el('li', {}, 'Tap Add to Home Screen, then Add.'))
    : installPrompt ? null
    : el('ol', { class: 'install-steps' }, el('li', {}, 'Open your browser menu (⋮ or ⋯).'), el('li', {}, 'Tap Install app or Add to Home screen.'));
  return el('div', { class: 'card install' },
    el('img', { src: 'icon-192.png', alt: '', class: 'install-icon' }),
    el('div', { class: 'install-text' },
      el('h3', {}, 'Add Family Circle to your home screen'),
      el('p', { class: 'small' }, 'It opens like an app, straight to this page, and you stay signed in.'),
      steps,
      installPrompt ? el('button', { class: 'btn small', onclick: async () => { installPrompt.prompt(); await installPrompt.userChoice.catch(() => null); installPrompt = null; drawHome(); } }, 'Install') : null,
      el('button', { class: 'link', style: 'margin-left:8px;font-size:14px', onclick: hide }, installPrompt ? 'Not now' : 'Got it')));
}

let notesOpen = false;
function drawHome() {
  const now = new Date();
  const waiting = live().filter(needsMe);
  const upcoming = live().filter((v) => new Date(v.ends_at) > now && !waiting.includes(v));
  const next = upcoming.find((v) => v.status === 'confirmed');
  const newNotes = home.notes.filter((n) => n.new).length;
  $('subtitle').textContent = greeting();

  const actions = el('div', { class: 'tiles' },
    tile(ICON_CAL(), isHelper() ? 'Offer a time' : 'Ask for time', () => askSheet({})),
    tile(ICON_NOTE(), 'Leave a note', () => { const b = document.getElementById('note-box'); b?.scrollIntoView({ behavior: 'smooth', block: 'center' }); setTimeout(() => b?.focus(), 300); },
      newNotes ? el('span', { class: 'badge' }, newNotes) : null),
    tile(ICON_HEART(), 'Good to know', () => infoSheet()));

  const nextCard = next
    ? el('button', { class: 'hero', onclick: () => openVisit(next) }, dateBlock(next.starts_at),
        el('div', { class: 'hero-text' }, el('div', { class: 'eyebrow' }, 'Next visit'),
          el('div', { class: 'hero-when' }, time(next.starts_at) + ' to ' + time(next.ends_at)),
          el('div', { class: 'hero-who' }, avatar(next.helper_id), nameOf(next.helper_id), next.place ? ' · ' + next.place : '')),
        el('span', { class: 'chev', 'aria-hidden': 'true' }, '›'))
    : el('div', { class: 'hero empty' }, el('div', { class: 'hero-text' }, el('div', { class: 'eyebrow' }, 'Next visit'),
        el('div', { class: 'hero-when' }, 'Nothing booked yet'), el('div', { class: 'small' }, isHelper() ? 'Offer a time and it shows up here.' : 'Ask for time and it shows up here.')));

  const coming = el('div', { class: 'card' }, el('h2', {}, 'Coming up'),
    upcoming.length ? el('div', { class: 'up-list' }, ...upcoming.slice(0, 6).map(upRow)) : el('p', { class: 'muted' }, 'Nothing else booked.'),
    upcoming.length > 6 ? el('p', { class: 'small' }, 'And ' + (upcoming.length - 6) + ' more on the calendar.') : null);

  draw(
    installCard(),
    actions,
    waiting.length ? el('p', { class: 'section-label' }, isHelper() ? 'Waiting for your answer' : 'New times for you') : null,
    ...waiting.map((v) => answerCard(v)),
    el('div', { class: 'dash' },
      el('div', { class: 'col' }, nextCard, monthCard(), coming),
      el('div', { class: 'col' }, notesCard(), openTimesCard())),
  );
  if (newNotes) rpc('family_seen').then(() => { home.notes.forEach((n) => { n.new = false; }); }).catch(() => {});
}
function upRow(v) {
  return el('button', { class: 'up', onclick: () => openVisit(v) }, dateBlock(v.starts_at),
    el('div', { class: 'up-text' }, el('div', { class: 'when' }, time(v.starts_at) + ' – ' + time(v.ends_at)),
      el('div', { class: 'small' }, avatar(v.helper_id), ' ', nameOf(v.helper_id), v.series_id ? ' · weekly' : '')),
    pill(v.status));
}

// Notes live on the home screen: write one, see the latest three, open the rest in place.
function notesCard() {
  const box = el('textarea', { id: 'note-box', class: 'note-box', placeholder: 'Leave a note for the family', maxlength: 2000, rows: 2 });
  const go = el('button', { class: 'btn small' }, 'Post');
  go.addEventListener('click', async () => {
    if (!box.value.trim()) return;
    go.disabled = true;
    try { await rpc('family_note_add', { p_body: box.value }); await refresh(); } catch (err) { toast(say(err)); go.disabled = false; }
  });
  const shown = notesOpen ? home.notes : home.notes.slice(0, 3);
  return el('div', { class: 'card' }, el('h2', {}, 'Notes'),
    el('div', { class: 'note-compose' }, box, go),
    shown.length ? el('div', { class: 'bubbles' }, ...shown.map(noteRow)) : el('p', { class: 'muted' }, 'No notes yet.'),
    home.notes.length > 3 ? el('button', { class: 'link', onclick: () => { notesOpen = !notesOpen; drawHome(); } }, notesOpen ? 'Show fewer' : 'Show all ' + home.notes.length + ' notes') : null);
}

// Open times for the next two weeks, as tap-to-ask chips (was the Times tab).
function openTimesCard() {
  if (pick === null) pick = isHelper() ? me().id : '';
  const hs = helpers();
  const list = el('div', {}, el('p', { class: 'muted' }, 'Loading open times...'));
  const seg = isHelper() || hs.length < 2 ? null : el('div', { class: 'seg', role: 'group', 'aria-label': 'Who' },
    ...hs.map((h) => el('button', { class: pick === h.id ? 'on' : '', onclick: () => { pick = h.id; drawHome(); } }, h.name)),
    el('button', { class: pick === '' ? 'on' : '', onclick: () => { pick = ''; drawHome(); } }, 'Either'));
  const card = el('div', { class: 'card' }, el('h2', {}, isHelper() ? 'My open times' : 'Open times'),
    el('p', { class: 'small', style: 'margin:0 0 8px' }, isHelper() ? 'Next two weeks. Tap one to offer it.' : 'Next two weeks. Tap one to ask.'), seg, list);
  (async () => {
    try { open = open || await rpc('family_open_times', { p_days: 14 }); } catch (err) { list.replaceChildren(el('p', { class: 'error' }, say(err))); return; }
    const rows = [];
    for (const h of open) if (!pick || h.helper_id === pick) for (const w of h.windows) rows.push({ ...w, helper_id: h.helper_id });
    rows.sort((a, b) => new Date(a.starts_at) - new Date(b.starts_at));
    if (!rows.length) { list.replaceChildren(el('p', { class: 'muted' }, isHelper() ? 'No open times. Set your family hours with the gear at the top.' : 'No open times in the next two weeks. You can still ask for a different time.')); return; }
    const byDay = new Map();
    for (const r of rows) { const k = torontoParts(r.starts_at).date; if (!byDay.has(k)) byDay.set(k, []); byDay.get(k).push(r); }
    list.replaceChildren(el('div', { class: 'open-days' }, ...[...byDay.entries()].slice(0, 7).map(([k, rs]) => el('div', { class: 'open-day' },
      el('div', { class: 'day' }, day(rs[0].starts_at)),
      el('div', { class: 'slots' }, ...rs.map((r) => el('button', { class: 'slot', onclick: () => askSheet({ window: r }) },
        !pick ? el('span', { class: 'dot', style: 'background:' + colorOf(r.helper_id) }) : null,
        time(r.starts_at) + ' – ' + time(r.ends_at))))))));
  })();
  return card;
}

// ---------- month calendar (overview) ----------
let monthAt = null; // 'YYYY-MM' shown
function monthCard() {
  const today = torontoParts(Date.now()).date;
  if (!monthAt) monthAt = today.slice(0, 7);
  const [y, m] = monthAt.split('-').map(Number);
  const first = new Date(Date.UTC(y, m - 1, 1)); const daysIn = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const byDay = new Map();
  for (const v of live()) { const k = torontoParts(v.starts_at).date; if (!byDay.has(k)) byDay.set(k, []); byDay.get(k).push(v); }
  const label = new Intl.DateTimeFormat('en-CA', { month: 'long', year: 'numeric', timeZone: 'UTC' }).format(first);
  const step = (d) => { const t = new Date(Date.UTC(y, m - 1 + d, 1)); monthAt = t.toISOString().slice(0, 7); drawHome(); };
  const cells = [];
  for (let i = 0; i < first.getUTCDay(); i++) cells.push(el('span', { class: 'cal-cell empty' }));
  for (let d = 1; d <= daysIn; d++) {
    const k = `${monthAt}-${String(d).padStart(2, '0')}`; const vs = byDay.get(k) || [];
    cells.push(el('button', { class: 'cal-cell' + (k === today ? ' today' : '') + (vs.length ? ' has' : ''), 'aria-label': k + (vs.length ? ', ' + vs.length + ' care time' + (vs.length > 1 ? 's' : '') : ''),
      onclick: () => dayList(k, vs) },
      el('span', { class: 'cal-num' }, d),
      el('span', { class: 'cal-dots' }, ...vs.slice(0, 3).map((v) => el('span', { class: 'dot' + (v.status === 'confirmed' ? '' : ' ring'), style: 'background:' + (v.status === 'confirmed' ? colorOf(v.helper_id) : 'transparent') + ';border-color:' + colorOf(v.helper_id) })))));
  }
  return el('div', { class: 'card' },
    el('div', { class: 'cal-head' }, el('button', { class: 'link', 'aria-label': 'Previous month', onclick: () => step(-1) }, '‹'), el('h2', {}, label),
      el('button', { class: 'link', 'aria-label': 'Next month', onclick: () => step(1) }, '›')),
    el('div', { class: 'cal-grid' }, ...['S', 'M', 'T', 'W', 'T', 'F', 'S'].map((x) => el('span', { class: 'cal-dow' }, x)), ...cells),
    el('p', { class: 'small', style: 'margin:8px 0 0' }, 'Filled dot = confirmed · ring = waiting. Tap a day to see it or add a time.'));
}
function dayList(k, vs) {
  const d = new Date(k + 'T12:00:00');
  sheet(new Intl.DateTimeFormat('en-CA', { weekday: 'long', month: 'long', day: 'numeric' }).format(d),
    vs.length ? el('div', { class: 'card' }, ...vs.map((v) => el('button', { class: 'visit', onclick: () => openVisit(v) },
      el('div', { class: 'when' }, time(v.starts_at) + ' to ' + time(v.ends_at), pill(v.status)),
      el('div', { class: 'small' }, who(v.helper_id), v.series_id ? ' · weekly' : '', v.place ? ' · ' + v.place : '')))) : el('p', { class: 'muted' }, 'Nothing booked this day.'),
    el('button', { class: 'btn', onclick: () => { closeSheet(); askSheet({ onDay: k }); } }, isHelper() ? 'Offer a time this day' : 'Ask for time this day'));
}

function answerCard(v) {
  const reply = el('input', { placeholder: 'Add a short reply (optional)' });
  const act = (action, extra = {}) => async () => {
    try { await rpc('family_answer', { p_visit: v.id, p_action: action, p_reply: reply.value || null, ...extra }); await refresh(); }
    catch (err) { toast(say(err)); }
  };
  const asker = member(v.asked_by)?.name || 'Family';
  return el('div', { class: 'card wait' },
    el('h3', {}, isHelper() ? (v.helper_id ? 'Request from ' + asker : 'Request from ' + asker + ' (either helper)') : nameOf(v.helper_id) + ' suggests'),
    el('div', { class: 'when' }, span(v.starts_at, v.ends_at)),
    el('div', { class: 'small' }, [v.place, v.note && '"' + v.note + '"', v.reply && 'Reply: "' + v.reply + '"'].filter(Boolean).join(' · ')),
    isHelper() && v.outside_open ? el('div', { class: 'small' }, 'This is outside your family hours or overlaps something on your calendar.') : null,
    reply,
    isHelper()
      ? el('div', {}, el('button', { class: 'btn', onclick: act('yes') }, 'Yes'),
          el('button', { class: 'btn soft', onclick: () => suggestSheet(v, reply.value) }, 'Suggest another time'),
          el('button', { class: 'btn soft', onclick: act('cant') }, "Can't"),
          el('p', { class: 'small' }, 'Yes also blocks this time on your grooming calendar as "Personal".'))
      : el('div', { class: 'row-btns' }, el('button', { class: 'btn', onclick: act('accept') }, 'Yes, that works'),
          el('button', { class: 'btn soft', onclick: act('decline') }, 'No thanks')));
}

function openVisit(v) {
  const reply = el('input', { placeholder: 'Reason or note (optional)' });
  const mine = isHelper() ? (v.helper_id === me().id || !v.helper_id) : true;
  const cancel = async () => {
    if (!confirm('Cancel this time?')) return;
    try { await rpc('family_answer', { p_visit: v.id, p_action: 'cancel', p_reply: reply.value || null }); closeSheet(); await refresh(); }
    catch (err) { toast(say(err)); }
  };
  const cancelRest = async () => {
    if (!confirm('Cancel this time and every later one in this weekly repeat?')) return;
    try { await rpc('family_answer', { p_visit: v.id, p_action: 'cancel_rest', p_reply: reply.value || null }); closeSheet(); await refresh(); }
    catch (err) { toast(say(err)); }
  };
  sheet('Care time',
    el('div', {}, who(v.helper_id), pill(v.status)),
    el('p', { class: 'when' }, span(v.starts_at, v.ends_at)),
    v.place ? el('p', { class: 'small' }, 'Where: ' + v.place) : null,
    v.note ? el('p', { class: 'small pre' }, 'Note: ' + v.note) : null,
    v.reply ? el('p', { class: 'small pre' }, 'Reply: ' + v.reply) : null,
    el('p', { class: 'small' }, 'Asked by ' + (member(v.asked_by)?.name || 'family')),
    needsMe(v) ? answerCard(v) : null,
    !isHelper() && ['asked', 'confirmed'].includes(v.status) ? el('button', { class: 'btn soft', onclick: () => askSheet({ change: v }) }, 'Change the time') : null,
    mine && ['asked', 'suggested', 'confirmed'].includes(v.status) ? el('div', {}, reply, el('button', { class: 'btn soft', onclick: cancel }, 'Cancel this time'),
      v.series_id ? el('button', { class: 'btn soft', onclick: cancelRest }, 'Cancel this and the rest of the repeat') : null) : null,
  );
}

// One sheet for: parent asks, parent changes a time, helper offers.
function askSheet({ window: w = null, change = null, onDay = null }) {
  const helperMode = isHelper();
  const startAt = change ? change.starts_at : w ? w.starts_at : null;
  let endAt = change ? change.ends_at : w ? new Date(Math.min(new Date(w.ends_at), new Date(w.starts_at).getTime() + 3 * 3600000)).toISOString() : null;
  const s = startAt ? torontoParts(startAt) : torontoParts(Date.now() + 86400000);
  const e = endAt ? torontoParts(endAt) : { time: '' };
  const dateIn = el('input', { type: 'date', value: onDay || s.date });
  const startIn = el('input', { type: 'time', value: startAt ? s.time : '09:00', step: 900 });
  const endIn = el('input', { type: 'time', value: endAt ? e.time : '12:00', step: 900 });
  const helperSel = helperMode || change ? null : el('select', {},
    el('option', { value: '' }, 'Either helper'),
    ...helpers().map((h) => el('option', { value: h.id, selected: (w ? w.helper_id : pick) === h.id }, h.name)));
  const placeSel = el('select', {}, ...['', 'Our place', 'Your place', 'Other'].map((p) => el('option', { value: p, selected: change?.place === p }, p || 'Where (optional)')));
  const noteIn = el('textarea', { placeholder: 'Anything they should know (optional)' }, change?.note || '');
  // Weekly repeat (parent and helpers): every week on the same day and time, until a date. Weeks that
  // already have family time with that helper are skipped by the database.
  const repeatOn = change ? null : el('input', { type: 'checkbox', style: 'width:auto;margin-right:8px' });
  const untilIn = change ? null : el('input', { type: 'date' });
  const untilWrap = change ? null : el('div', { hidden: true }, el('label', { class: 'field-label' }, 'Until'), untilIn);
  const repeatNote = el('p', { class: 'small', hidden: true });
  const weeksFor = () => {
    if (!repeatOn?.checked || !untilIn.value) return 1;
    const days = Math.round((Date.parse(untilIn.value) - Date.parse(dateIn.value)) / 86400000);
    return Math.max(1, Math.floor(days / 7) + 1);
  };
  const showRepeat = () => {
    if (!repeatOn) return;
    untilWrap.hidden = !repeatOn.checked;
    if (repeatOn.checked && !untilIn.value) {
      const d = new Date(dateIn.value + 'T12:00:00'); d.setDate(d.getDate() + 7 * 9); untilIn.value = d.toISOString().slice(0, 10);
    }
    const n = weeksFor();
    repeatNote.hidden = !repeatOn.checked;
    repeatNote.textContent = n > 26 ? 'That is ' + n + ' weeks. A repeat can run up to 26 weeks.'
      : 'Every ' + DAYS[new Date(dateIn.value + 'T12:00:00').getDay()] + ', ' + n + ' week' + (n === 1 ? '' : 's') + '. Weeks that already have family time are skipped.';
  };
  repeatOn?.addEventListener('change', showRepeat); untilIn?.addEventListener('change', showRepeat); dateIn.addEventListener('change', showRepeat);
  const agreed = helperMode ? el('input', { type: 'checkbox', style: 'width:auto;margin-right:8px' }) : null;
  const msg = el('p', { class: 'error', hidden: true });
  const go = el('button', { class: 'btn' }, change ? 'Send the new time' : helperMode ? 'Offer this time' : 'Send request');
  go.addEventListener('click', async () => {
    msg.hidden = true; go.disabled = true;
    try {
      const a = zoned(dateIn.value, startIn.value); let b = zoned(dateIn.value, endIn.value);
      if (new Date(b) <= new Date(a)) b = new Date(new Date(b).getTime() + 86400000).toISOString(); // overnight
      const n = weeksFor(); let made = null;
      if (change) await rpc('family_answer', { p_visit: change.id, p_action: 'change', p_starts: a, p_ends: b, p_reply: noteIn.value || null });
      else if (helperMode) made = await rpc('family_offer', { p_starts: a, p_ends: b, p_place: placeSel.value || null, p_note: noteIn.value || null, p_agreed: agreed.checked, p_weeks: n });
      else made = await rpc('family_ask', { p_helper: helperSel.value || null, p_starts: a, p_ends: b, p_place: placeSel.value || null, p_note: noteIn.value || null, p_weeks: n });
      closeSheet(); await refresh();
      if (made && n > 1) toast('Added ' + made.length + ' of ' + n + ' weeks.' + (made.length < n ? ' ' + (n - made.length) + ' already had family time and were skipped.' : ''));
    } catch (err) { msg.textContent = say(err); msg.hidden = false; }
    go.disabled = false;
  });
  sheet(change ? 'Change the time' : helperMode ? 'Offer a time' : 'Ask for time',
    helperSel ? el('label', { class: 'field-label' }, 'Who') : null, helperSel,
    el('label', { class: 'field-label' }, 'Day'), dateIn,
    el('div', { class: 'two' }, el('div', {}, el('label', { class: 'field-label' }, 'From'), startIn), el('div', {}, el('label', { class: 'field-label' }, 'To'), endIn)),
    change ? null : el('label', { class: 'field-label' }, 'Where'), change ? null : placeSel,
    el('label', { class: 'field-label' }, change ? 'Note (optional)' : 'Note'), noteIn,
    repeatOn ? el('label', { class: 'small', style: 'display:flex;align-items:center;margin-top:12px' }, repeatOn, 'Repeat every week') : null,
    untilWrap, repeatNote,
    agreed ? el('label', { class: 'small', style: 'display:flex;align-items:center;margin-top:10px' }, agreed, 'We already agreed on this (add it as confirmed)') : null,
    msg, go);
}

function suggestSheet(v, replyText) {
  const s = torontoParts(v.starts_at), e = torontoParts(v.ends_at);
  const dateIn = el('input', { type: 'date', value: s.date });
  const startIn = el('input', { type: 'time', value: s.time, step: 900 });
  const endIn = el('input', { type: 'time', value: e.time, step: 900 });
  const reply = el('input', { value: replyText || '', placeholder: 'Short reply (optional)' });
  const msg = el('p', { class: 'error', hidden: true });
  const go = el('button', { class: 'btn' }, 'Suggest this time');
  go.addEventListener('click', async () => {
    try {
      const a = zoned(dateIn.value, startIn.value); let b = zoned(dateIn.value, endIn.value);
      if (new Date(b) <= new Date(a)) b = new Date(new Date(b).getTime() + 86400000).toISOString();
      await rpc('family_answer', { p_visit: v.id, p_action: 'suggest', p_starts: a, p_ends: b, p_reply: reply.value || null });
      closeSheet(); await refresh();
    } catch (err) { msg.textContent = say(err); msg.hidden = false; }
  });
  sheet('Suggest another time', el('p', { class: 'small' }, 'They asked for ' + span(v.starts_at, v.ends_at) + '.'),
    el('label', { class: 'field-label' }, 'Day'), dateIn,
    el('div', { class: 'two' }, el('div', {}, el('label', { class: 'field-label' }, 'From'), startIn), el('div', {}, el('label', { class: 'field-label' }, 'To'), endIn)),
    el('label', { class: 'field-label' }, 'Reply'), reply, msg, go);
}

// ---------- Notes ----------
function noteRow(n) {
  const mine = n.author_id === me().id;
  return el('div', { class: 'note' + (n.new ? ' new' : '') },
    el('div', { class: 'meta' }, who(n.author_id), ' · ' + stamp(n.created_at),
      mine ? el('button', { class: 'link', style: 'margin-left:8px;font-size:12px', onclick: () => hideNote(n) }, 'Remove') : null),
    el('div', { class: 'text' }, n.body));
}
async function hideNote(n) {
  if (!confirm('Remove this note?')) return;
  try { await rpc('family_note_hide', { p_note: n.id }); await refresh(); } catch (err) { toast(say(err)); }
}
// ---------- Good to know (shared card) and Settings, both as sheets over the one screen ----------
function infoSheet() {
  const info = el('textarea', { placeholder: 'Routines, what to bring, who to call...', maxlength: 4000, style: 'min-height:160px' }, home.info?.body || '');
  const saveInfo = el('button', { class: 'btn' }, 'Save');
  saveInfo.addEventListener('click', async () => {
    try { home.info = await rpc('family_info_save', { p_body: info.value }); closeSheet(); drawHome(); toast('Saved.'); }
    catch (err) { toast(say(err)); }
  });
  sheet('Good to know',
    el('p', { class: 'small' }, 'One shared card everyone can edit. Keep it to routines and contacts; nothing medical.'),
    info, saveInfo,
    home.info?.updated_by ? el('p', { class: 'small' }, 'Last changed by ' + nameOf(home.info.updated_by) + ', ' + stamp(home.info.updated_at)) : null);
}
function settingsSheet() {
  const people = el('div', { class: 'card' }, el('h2', {}, 'Our family'),
    ...home.members.map((m) => el('div', { style: 'padding:4px 0;display:flex;align-items:center;gap:8px' }, avatar(m.id), el('strong', {}, m.name), el('span', { class: 'small' }, m.role === 'helper' ? 'helper' : 'parent'))));
  sheet('Settings',
    isHelper() ? hoursCard() : null,
    people,
    isHelper() ? setupCard() : null,
    EMBED ? null : el('button', { class: 'btn soft', onclick: signOut }, 'Sign out'));
}

function hoursCard() {
  let rows = home.hours.filter((h) => h.member_id === me().id).map((h) => ({ ...h }));
  const box = el('div');
  const msg = el('p', { class: 'small' });
  const drawRows = () => box.replaceChildren(...rows.map((r, i) => el('div', { class: 'hours-row' },
    el('select', { onchange: (e) => { r.weekday = Number(e.target.value); } }, ...DAYS.map((d, k) => el('option', { value: k, selected: k === r.weekday }, d))),
    el('div', { class: 'hours-times' },
      el('input', { type: 'time', value: r.start, step: 900, 'aria-label': 'From', onchange: (e) => { r.start = e.target.value; } }),
      el('span', { class: 'small' }, 'to'),
      el('input', { type: 'time', value: r.end, step: 900, 'aria-label': 'To', onchange: (e) => { r.end = e.target.value; } }),
      el('button', { class: 'link', 'aria-label': 'Remove these hours', onclick: () => { rows.splice(i, 1); drawRows(); } }, '✕')))),
  );
  drawRows();
  const save = async () => {
    try { await rpc('family_hours_save', { p_rows: rows.map(({ weekday, start, end }) => ({ weekday, start, end })) }); msg.textContent = 'Saved.'; open = null; await refresh(); settingsSheet(); }
    catch (err) { msg.textContent = say(err); }
  };
  return el('div', { class: 'card' }, el('h2', {}, 'My family hours'),
    el('p', { class: 'small' }, 'When you\'re happy to help. Grooming visits, breaks and time off are taken out automatically, and no client details are ever shown here.'),
    box,
    el('button', { class: 'btn small soft', onclick: () => { rows.push({ weekday: 1, start: '17:30', end: '20:00' }); drawRows(); } }, '+ Add hours'),
    el('button', { class: 'btn small', onclick: save }, 'Save hours'), msg);
}

// Setup: staff who are helpers add helpers and parents. Names typed here stay in the private database.
function setupCard() {
  const card = el('div', { class: 'card' }, el('h2', {}, 'Who can use this'), el('p', { class: 'muted' }, 'Loading...'));
  rpc('family_admin').then((a) => drawSetup(card, a)).catch((err) => card.replaceChildren(el('h2', {}, 'Who can use this'), el('p', { class: 'error' }, say(err))));
  return card;
}
function drawSetup(card, a) {
  // Three places at most (two helpers, one parent); the database enforces it too.
  const hasParent = a.members.some((m) => m.role === 'parent');
  const helperCount = a.members.filter((m) => m.role === 'helper').length;
  const full = hasParent && helperCount >= 2;
  const role = el('select', {}, hasParent ? null : el('option', { value: 'parent' }, 'Parent (signs in here by email code)'), helperCount >= 2 ? null : el('option', { value: 'helper' }, 'Helper (staff login)'));
  const name = el('input', { placeholder: 'Name to show', maxlength: 40 });
  const email = el('input', { type: 'email', placeholder: 'Their email' });
  const staffSel = el('select', { hidden: true }, ...a.staff.map((s) => el('option', { value: s.id }, s.name)));
  const sync = () => { email.hidden = role.value !== 'parent'; staffSel.hidden = role.value !== 'helper'; };
  role.addEventListener('change', sync); sync();
  const msg = el('p', { class: 'error', hidden: true });
  const add = async () => {
    msg.hidden = true;
    try {
      const r = await rpc('family_admin_save', { p_id: null, p_role: role.value, p_name: name.value, p_email: role.value === 'parent' ? email.value : null, p_staff: role.value === 'helper' ? staffSel.value : null, p_color: null });
      drawSetup(card, r); await refresh(); settingsSheet();
    } catch (err) { msg.textContent = say(err); msg.hidden = false; }
  };
  const remove = async (m) => {
    if (!confirm('Switch off ' + m.name + '? Their upcoming times are cancelled. Nothing is deleted.')) return;
    try { drawSetup(card, await rpc('family_admin_remove', { p_id: m.id })); await refresh(); settingsSheet(); } catch (err) { toast(say(err)); }
  };
  card.replaceChildren(el('h2', {}, 'Who can use this'),
    ...a.members.map((m) => el('div', { style: 'display:flex;justify-content:space-between;align-items:center;padding:6px 0;border-top:1px solid var(--line)' },
      el('div', {}, el('strong', {}, m.name), el('div', { class: 'small' }, m.role === 'helper' ? 'Helper' : 'Parent · ' + m.email + (m.signed_in ? ' · signed in' : ' · not signed in yet'))),
      m.id === me()?.id ? null : el('button', { class: 'link', onclick: () => remove(m) }, 'Switch off'))),
    ...(full ? [el('p', { class: 'small' }, 'All three places are filled (two helpers and one parent). Nobody else can get in. To change someone, switch them off first.')]
      : [el('p', { class: 'section-label' }, 'Add someone'), role, el('div', { style: 'margin-top:8px' }, name), el('div', { style: 'margin-top:8px' }, email, staffSel),
        el('button', { class: 'btn small', onclick: add }, 'Add'), msg,
        el('p', { class: 'small' }, 'Only three people can use this: two helpers and one parent. A parent opens app.crzy4k9s.ca/family/ and signs in with this email.')]));
}

// Before anyone is set up: a staff member adds themselves as the first helper.
async function drawFirstSetup() {
  $('signin').hidden = true;
  let a; try { a = await rpc('family_admin'); } catch (err) { return draw(el('p', { class: 'error' }, say(err))); }
  const { data: { user } } = await db.auth.getUser();
  const mine = a.staff.find((s) => s.id === user.id);
  const name = el('input', { value: mine?.name || '', maxlength: 40 });
  const go = el('button', { class: 'btn' }, 'Start the family area');
  go.addEventListener('click', async () => {
    try { await rpc('family_admin_save', { p_id: null, p_role: 'helper', p_name: name.value, p_email: null, p_staff: user.id, p_color: null }); start(); }
    catch (err) { toast(say(err)); }
  });
  draw(el('div', { class: 'card' }, el('h2', {}, 'Set up the family area'),
    el('p', { class: 'small' }, 'You\'ll be the first helper. Then add the other helper and the parent under the gear at the top. Nothing here is visible to clients.'),
    el('label', { class: 'field-label' }, 'Your name here'), name, go));
}

// ---------- sheet ----------
function sheet(title, ...nodes) { $('sheet-title').textContent = title; $('sheet-body').replaceChildren(...nodes.flat().filter(Boolean)); $('sheet-wrap').hidden = false; }
function closeSheet() { $('sheet-wrap').hidden = true; }
$('sheet-close').addEventListener('click', closeSheet);
$('sheet-wrap').addEventListener('click', (e) => { if (e.target === $('sheet-wrap')) closeSheet(); });
document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeSheet(); });

start();
