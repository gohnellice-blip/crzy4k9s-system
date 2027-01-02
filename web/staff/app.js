// Crzy4k9s staff screens, part 1: sign in, the day's schedule, one-tap Start and Done.
// The publishable (anon) key below is meant to be public: what each person can see
// is enforced by the database's access rules, not by hiding this key.
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_KEY, TEST_MODE } from '../config.js';

if (SUPABASE_KEY.startsWith('PASTE')) {
  document.body.append(Object.assign(document.createElement('p'), { textContent: 'Setup step missing: the Supabase key has not been added yet.', className: 'error' }));
  throw new Error('Supabase key missing');
}
// Accounting mode (Jan 1, 2027): the accountant is a client too, and opens Reports from her client Home (/staff/?accounting).
// It uses the client site's own saved sign-in, one copy for both, so neither page can sign the other out.
const ACCOUNTING = new URLSearchParams(location.search).has('accounting');
// Or from her own accounting page (/accounting/), with a separate email and its own saved sign-in (/staff/?books).
const BOOKS = !ACCOUNTING && new URLSearchParams(location.search).has('books');
const CLIENT_AUTH = 'crzy4k9s-auth', ACCT_KEY = 'crzy4k9s-accounting';
const clientSignIn = {
  getItem: (k) => {
    if (k !== ACCT_KEY) return null;
    try {
      const a = JSON.parse(localStorage.getItem(CLIENT_AUTH) || 'null');
      if (!a?.access_token) return null;
      const c = JSON.parse(atob(a.access_token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
      return JSON.stringify({ ...a, token_type: 'bearer', expires_in: 3600, user: { id: c.sub, email: c.email, aud: 'authenticated' } });
    } catch { return null; }
  },
  setItem: (k, v) => {
    if (k !== ACCT_KEY) return;
    const a = JSON.parse(v);
    localStorage.setItem(CLIENT_AUTH, JSON.stringify({ access_token: a.access_token, refresh_token: a.refresh_token, expires_at: a.expires_at }));
  },
  removeItem: (k) => { if (k === ACCT_KEY) localStorage.removeItem(CLIENT_AUTH); },
};
const db = createClient(SUPABASE_URL, SUPABASE_KEY, ACCOUNTING ? { auth: { storageKey: ACCT_KEY, storage: clientSignIn } }
  : BOOKS ? { auth: { storageKey: 'crzy4k9s-books' } } : undefined);
// Two people saving the same time at the same moment: the database keeps one and refuses the other.
// Say so in plain words instead of showing the raw database error (break-it testing, Dec 18).
{
  const rawRpc = db.rpc.bind(db);
  db.rpc = (fn, args, opts) => rawRpc(fn, args, opts).then((r) => {
    if (r && r.error && r.error.code === '23P01') r.error.message = 'That time was just taken for that groomer. Nothing was saved. Refresh and pick another time.';
    return r;
  });
}
const TZ = 'America/Toronto';
const $ = (id) => document.getElementById(id);

let me = null;          // { id, display_name }
// SH-30: the accountant's look-only login sees Reports and nothing else (the database refuses everything else anyway).
const isAcct = () => me?.role === 'accountant';
// Ellice runs the admin (Dec 17): she sees everyone's notifications (and clears Shauntra's for her), client requests
// and the red "something is broken" line. Shauntra sees only what's hers. Ellice = the login that can track others / gets requests.
const isLead = () => !!(me && (me.can_track_others || me.receives_requests));
let teamList = [];      // active staff [{ id, display_name }] (for 🤝 helped)
let day = todayInToronto();
// Remembered on this phone/computer between visits (falls back quietly if storage is blocked).
const saved = (k, d) => { try { return localStorage.getItem('c4k9.' + k) ?? d; } catch { return d; } };
const remember = (k, v) => { try { localStorage.setItem('c4k9.' + k, v); } catch { /* ignore */ } };
let showMine = saved('showMine', 'true') === 'true';
let personalToday = []; // personal time on the day showing
let personalClientIds = new Set(); // staff's own "personal" client records
let personalOf = new Map(); // staff id -> their own "personal" client record
let visitNews = new Map(); // appointment id -> { client, pets, consult }: who has never been here before this visit

// ---------- dates in Toronto time ----------
function todayInToronto() {
  return new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date()); // YYYY-MM-DD
}
function offsetMinutes(at) {
  const name = new Intl.DateTimeFormat('en-US', { timeZone: TZ, timeZoneName: 'shortOffset' })
    .formatToParts(at).find((p) => p.type === 'timeZoneName').value; // e.g. GMT-5
  const m = name.match(/GMT([+-])(\d+)(?::(\d+))?/);
  if (!m) return 0;
  const mins = Number(m[2]) * 60 + Number(m[3] || 0);
  return m[1] === '-' ? -mins : mins;
}
function torontoMidnight(dateStr) {
  const guess = new Date(dateStr + 'T00:00:00Z');
  return new Date(guess.getTime() - offsetMinutes(guess) * 60000);
}
function addMonths(dateStr, n) {
  const [y, m] = dateStr.split('-').map(Number);
  const d = new Date(Date.UTC(y, m - 1 + n, 1, 12));
  return d.toISOString().slice(0, 10);
}
function addDays(dateStr, n) {
  const d = new Date(dateStr + 'T12:00:00Z');
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
const timeFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });
const monthFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, month: 'long', year: 'numeric' });
const dateFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'long', month: 'short', day: 'numeric' });
const shortDayFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric' });
const narrow = window.matchMedia('(max-width: 480px)');
const money = (n) => (n == null ? '' : '$' + Number(n).toFixed(2));
// 107: monthly services: year-plan price / regular price (the system picks the right one when it's booked).
const svcPrice = (s) => s.alacarte_price != null ? money(s.base_price) + ' on schedule / ' + money(s.alacarte_price) : money(s.base_price);
const minutesBetween = (a, b) => Math.round((new Date(b) - new Date(a)) / 60000);

// ---------- small safe DOM helper ----------
function el(tag, attrs = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v);
  }
  for (const k of kids) if (k != null) e.append(k);
  return e;
}

// ---------- sign in ----------
async function start() {
  const { data } = await db.auth.getSession();
  if (data.session) await enter();
  else if (BOOKS) location.replace('../accounting/');
  else show('login');
}
function show(which) {
  $('login').hidden = which !== 'login';
  $('day').hidden = which !== 'day';
  document.body.classList.toggle('signed-out', which !== 'day');
  document.body.classList.toggle('signed-in', which === 'day');
}
$('login-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('login-error').hidden = true;
  const { error } = await db.auth.signInWithPassword({ email: $('email').value.trim(), password: $('password').value });
  if (error) { $('login-error').textContent = 'That email and password did not match. Try again.'; $('login-error').hidden = false; return; }
  await enter();
});
// Sign in with a code emailed to you (Dec 19): no password needed. Same codes as the client site.
// The accountant signs in this way; staff can too. A new email only gets in if staff set it up (the database decides).
let codeEmail = '';
$('email-code').addEventListener('click', async () => {
  const email = $('email').value.trim().toLowerCase();
  $('login-error').hidden = true;
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) { $('login-error').textContent = 'Type your email first.'; $('login-error').hidden = false; return; }
  $('email-code').disabled = true;
  const { error } = await db.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
  $('email-code').disabled = false;
  if (error) { $('login-error').textContent = 'The code could not be sent (' + error.message + '). Wait a minute and try again.'; $('login-error').hidden = false; return; }
  codeEmail = email;
  $('code-form').hidden = false; $('login-code').focus();
  $('code-sent').textContent = 'We emailed a code to ' + email + '. Type it here. Use the newest email if you asked twice.';
});
$('code-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('login-error').hidden = true;
  const token = $('login-code').value.replace(/\D/g, '');
  const { error } = await db.auth.verifyOtp({ email: codeEmail, token, type: 'email' });
  if (error) { $('login-error').textContent = 'That code did not work. Check the newest email, or tap Email me a sign-in code again.'; $('login-error').hidden = false; return; }
  await enter();
});
$('sign-out').addEventListener('click', async () => { await db.auth.signOut(); me = null; show('login'); });

async function enter() {
  const { data: { user } } = await db.auth.getUser();
  const { data: staff, error } = await db.from('staff').select('id, display_name, role, can_track_others, receives_requests').eq('id', user.id).maybeSingle();
  // Accounting mode is only for the accountant: anyone else goes back to their own Home, still signed in there.
  if (ACCOUNTING && !error && staff?.role !== 'accountant') { location.replace('../'); return; }
  if (BOOKS && !error && staff?.role !== 'accountant') { await db.auth.signOut({ scope: 'local' }); location.replace('../accounting/'); return; }
  if (error || !staff) {
    if (!ACCOUNTING) await db.auth.signOut();
    $('login-error').textContent = error
      ? 'Signed in, but the staff list could not be read (' + error.message + '). Send Claude a screenshot of this.'
      : 'This login (' + user.email + ') is not set up as staff.';
    $('login-error').hidden = false; show('login'); return;
  }
  me = staff;
  if (isAcct()) { enterAccountant(); return; }
  teamList = (await db.from('staff').select('id, display_name').eq('active', true).order('display_name')).data || [];
  const ps = await db.from('staff').select('id, personal_client_id');
  personalOf = new Map((ps.data || []).filter((r) => r.personal_client_id).map((r) => [r.id, r.personal_client_id]));
  personalClientIds = new Set((ps.data || []).map((r) => r.personal_client_id).filter(Boolean));
  loadMessages();
  countTexts();
  countFamily();
  await Promise.all([loadWorkDays(), loadSignup(), loadPrefersCall(), loadHelperOff(), loadSentBy(), loadWhoSee()]);
  $('who').textContent = 'Signed in as ' + me.display_name;
  // TEST reviewer login (Dec 16): look-only, pretend TEST clients only. Buttons that change things will refuse.
  if (me.role === 'reviewer') $('who').textContent = 'Signed in as ' + me.display_name + ' · LOOK ONLY, pretend TEST clients only';
  show('day');
  await load();
}

// ---------- 📊 Accountant login (SH-30): Reports only, look only ----------
// Client names show only if staff switch them on (Settings). The database hides them, not this screen.
const ACCT_KIND = { need: 'I need something', missing: 'Something is missing', idea: 'I have an idea' };
// Visits are cashed out here from January 2027. Anything earlier is mostly in DaySmart.
const BOOKS_START = '2027-01-01';
const booksNote = (from) => (from < BOOKS_START ? 'These dates are not complete here. This system only has some e-Transfers from before January 2027. '
  + 'For 2026, please use the DaySmart reports.' : null);
let acctCard = null;      // kept while the dates change, so a half-typed note is never lost
function accountantCard() {
  if (acctCard) return acctCard;
  const hello = el('h3', {}, 'Welcome to accounting mode!');
  const list = el('div', { class: 'acct-notes' }), msg = el('p', { class: 'line', role: 'status' });
  const text = el('textarea', { rows: '4', maxlength: '2000', 'aria-label': 'What do you need?', placeholder: 'For example: a report by quarter, or a number you can\'t find' });
  let kind = 'need';
  const seg = el('div', { class: 'seg' }, ...Object.entries(ACCT_KIND).map(([v, t]) => el('button', { type: 'button', class: v === kind ? 'on' : '', onclick: (e) => {
    kind = v; for (const b of seg.children) b.classList.toggle('on', b === e.currentTarget);
  } }, t)));
  const draw = (d) => {
    if (d.name) hello.textContent = 'Hi ' + d.name + '! Welcome to accounting mode.';
    fill(list, d.notes.length ? el('p', { class: 'mini-label' }, 'What you\'ve told us') : null, ...d.notes.map((n) => el('div', { class: 'acct-note' },
      el('p', { class: 'line' }, shortDate.format(new Date(n.at)) + ' · ' + ACCT_KIND[n.kind] + (n.done ? ' · Done' : n.reply ? '' : ' · We\'re on it')),
      el('p', {}, n.body), n.reply ? el('p', { class: 'acct-reply' }, el('strong', {}, n.reply_by + ': '), n.reply) : null)));
  };
  const send = el('button', { class: 'primary', type: 'button', onclick: async () => {
    if (!text.value.trim()) { msg.textContent = 'Type what you need first.'; text.focus(); return; }
    send.disabled = true;
    const { data, error } = await db.rpc('accountant_ask', { p_kind: kind, p_body: text.value });
    send.disabled = false;
    if (error) { msg.textContent = 'That did not send: ' + (error.hint || error.message) + ' Your words are still here.'; return; }
    text.value = ''; msg.textContent = 'Got it, thank you! Shauntra and Ellice will see it in the system, and the answer will show up here.'; draw(data);
  } }, 'Send');
  const form = el('details', { class: 'acct-tell' }, el('summary', {}, 'Tell us what you need'), seg, text, send, msg, list);
  acctCard = el('section', { class: 'rep-card acct-hello' }, hello,
    el('p', {}, 'We\'re working on making this better for you. Just tell us how!'),
    el('p', { class: 'line' }, 'Look around and download anything. Nothing you tap here can change our records.'), form);
  db.rpc('accountant_home').then(({ data, error }) => {
    if (error || !data?.accountant) return;
    draw(data);
    if (data.answers > 0) { form.open = true; db.rpc('accountant_seen').then(() => {}); }
  });
  return acctCard;
}
function enterAccountant() {
  document.body.classList.add('accountant');
  $('who').textContent = 'Signed in as ' + me.display_name + ' · look only';
  show('day');
  openPage('more');
  showMore('reports');
}

// ---------- ⏳ Sign-up not finished (Dec 11) ----------
// Clients must finish the welcome, their details and the policies before they can book online.
// Clients who still have a visit (e.g. copied from DaySmart) but never did it get a small badge on the visit and client page.
let signupMissing = new Map(); // client_id -> ['details', 'policies', ...]
async function loadSignup() {
  if (!me || isAcct()) return;
  const { data, error } = await db.rpc('staff_onboarding');
  if (error || !Array.isArray(data)) return;
  signupMissing = new Map();
  for (const r of data) {
    const miss = [!r.welcomed ? 'welcome' : '', !r.details_ok ? 'details' : '', !r.policies_ok ? 'policies' : ''].filter(Boolean);
    if (miss.length) signupMissing.set(r.client_id, miss);
  }
}
setInterval(() => { if (me && !document.hidden) { loadSignup(); loadPrefersCall(); loadHelperOff(); } }, 5 * 60000);
function signupBadge(clientId) {
  const miss = signupMissing.get(clientId);
  if (!miss) return null;
  const text = 'Still needed: ' + miss.map((m) => ({ welcome: 'welcome', details: 'their details', policies: 'policies agreed' })[m]).join(', ')
    + '. They finish it when they sign in on the client site.';
  return el('button', { class: 'badge-chip signup', title: text, onclick: (e) => { e.stopPropagation(); toast('⏳ ' + text); } }, '⏳ Sign-up not finished');
}

// ---------- 📞 Prefers a phone call (Jan 1): optional, a reminder for staff only. Automatic texts don't change. ----------
let prefersCall = new Set(); // client ids
async function loadPrefersCall() {
  if (!me || isAcct()) return;
  const { data, error } = await db.from('clients').select('id').eq('prefers_call', true);
  if (!error && Array.isArray(data)) prefersCall = new Set(data.map((r) => r.id));
}
// ---------- Who sent them (Jan 1): a vet clinic (from its QR code), a friend, or how they found us. Optional. ----------
let sentBy = new Map(); // client id → who
async function loadSentBy() {
  if (!me || isAcct()) return;
  const { data, error } = await db.from('clients').select('id, referred_by').not('referred_by', 'is', null);
  if (!error && Array.isArray(data)) sentBy = new Map(data.map((r) => [r.id, r.referred_by]));
}
function callBadge(clientId) {
  return prefersCall.has(clientId) ? el('span', { class: 'badge-chip quiet' }, '📞 Prefers a phone call') : null;
}

// ---------- Pawdrey off for one client (Jan 1): they texted HUMAN, or staff switched it off. Reminders still go out. ----------
let helperOff = new Set(); // client ids
function setHelperOff(r) { if (r.data?.ok) helperOff = new Set(r.data.off || []); return r; }
async function loadHelperOff() {
  if (!me || isAcct()) return;
  setHelperOff(await db.rpc('staff_helper_off'));
}

// ---------- the day ----------
$('prev').addEventListener('click', () => { slideCal(-1); day = view === 'month' ? addMonths(day, -1) : addDays(day, view === 'week' ? -7 : -1); $('booked-banner').hidden = true; load(); });
$('next').addEventListener('click', () => { slideCal(1); day = view === 'month' ? addMonths(day, 1) : addDays(day, view === 'week' ? 7 : 1); $('booked-banner').hidden = true; load(); });
$('go-today').addEventListener('click', () => { day = todayInToronto(); $('booked-banner').hidden = true; slideCal(0); load(); });
// Tap the date to jump to any date (the phone's own date picker).
$('today').addEventListener('click', () => {
  const pick = $('jump-date');
  pick.value = day;
  try { pick.showPicker(); } catch { pick.focus(); pick.click(); }
});
$('jump-date').addEventListener('change', (e) => {
  const v = e.target.value;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(v) || v === day) return;
  slideCal(v > day ? 1 : -1); day = v; $('booked-banner').hidden = true; load();
});
$('show-mine').addEventListener('click', () => { showMine = true; remember('showMine', true); load(); });
$('show-all').addEventListener('click', () => { showMine = false; remember('showMine', false); load(); });
// Testing only: hidden once test mode is off (config.js), and asks first.
$('test-tools').hidden = !TEST_MODE;
$('make-test').addEventListener('click', async () => {
  if (!await ask('Add pretend TEST appointments to ' + day + '? They show on the real calendar until removed.')) return;
  $('status').textContent = 'Adding test appointments...';
  const { data, error } = await db.rpc('create_test_day', { p_day: day });
  $('status').textContent = error ? 'Could not add test appointments: ' + error.message
    : data === 0 ? 'This day already has test appointments.' : 'Added ' + data + ' test appointments.';
  load();
});

let loadToken = 0;  // a newer load (fast swiping) wins; an older one that finishes late draws nothing
async function load() {
  if (isAcct()) return;
  const token = ++loadToken;
  navLabels();
  // Phones get the short day name ("Fri, Dec 11") so the date, arrows and Mine | Everyone fit on one line.
  $('date-label').textContent = (narrow.matches ? shortDayFmt : dateFmt).format(torontoMidnight(day).getTime() + 12 * 3600000);
  if (!$('booking').hidden) {
    $('booking-day').textContent = $('date-label').textContent;
    if (bk.client) refreshBooking('day');
  }
  $('show-mine').classList.toggle('on', showMine);
  $('show-all').classList.toggle('on', !showMine);
  $('view-list').classList.toggle('on', view === 'list');
  $('view-timeline').classList.toggle('on', view === 'timeline');
  $('view-week').classList.toggle('on', view === 'week');
  $('view-month').classList.toggle('on', view === 'month');
  $('month').hidden = view !== 'month';
  $('week').hidden = view !== 'week';
  if (view === 'month' || view === 'week') {
    $('timeline').hidden = true; $('list').hidden = true; $('empty').hidden = true; $('closed-day').hidden = true;
    $('next-day-peek').hidden = true;
    if (view === 'month') { $('date-label').textContent = monthFmt.format(torontoMidnight(day.slice(0, 8) + '01').getTime() + 12 * 3600000); await drawMonth(); }
    else await drawWeekView();
    countRequests(); countRabies(); countToClose();
    return;
  }
  const from = torontoMidnight(day).toISOString();
  const to = torontoMidnight(addDays(day, 1)).toISOString();
  const { data, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes, arrived_at, ready_at, picked_up_at, pickup_due_at, start_reason,
             clients ( first_name, last_name, phone ),
             appointment_items ( description, quoted_price, final_price, planned_minutes, pet_id, services ( category ), pets ( name, species, birth_date, pet_care_notes ( kind ) ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) ),
             visit_help ( staff_id, started_at, ended_at )`)
    .gte('starts_at', from).lt('starts_at', to)
    .in('status', ['booked', 'done'])
    .order('starts_at');
  if (token !== loadToken) return;
  if (error) { $('status').textContent = 'Could not load the day: ' + error.message; return; }
  const off = await db.from('time_off').select('id, staff_id, starts_at, ends_at, reason, staff ( display_name )')
    .lt('starts_at', to).gt('ends_at', from).order('starts_at');
  const offAll = (off.data || []).filter((t) => !showMine || t.staff_id === me.id);
  // A whole day off (8+ hours) or a day someone never works (Sundays, Shauntra's Saturdays) shows as CLOSED, not as times.
  const fullDay = (t) => minutesBetween(t.starts_at, t.ends_at) >= 480
    || (new Date(t.starts_at) <= new Date(from) && new Date(t.ends_at) >= new Date(to));
  personalToday = offAll.filter((t) => !fullDay(t));
  closedToday = closedNames(day, offAll.filter(fullDay), data);
  await markNews(data, from);
  if (token !== loadToken) return;
  const isMine = (a) => a.appointment_staff.some((s) => s.staff_id === me.id);
  const rows = showMine ? data.filter(isMine) : data;
  $('timeline').hidden = view !== 'timeline';
  $('list').hidden = view !== 'list';
  drawClosed();
  // "Mine" still shows the other groomer's visits as small rows (so 🤝 I helped is one tap away).
  if (view === 'timeline') { drawTimeline(rows); $('empty').hidden = rows.length + personalToday.length + closedToday.length > 0; }
  else render(rows, showMine ? data.filter((a) => !isMine(a)) : []);
  drawHome(rows);
  if (view === 'list') { markRabies(rows, day); markPetPolicies(rows); }
  if (view === 'timeline') markRabiesGrid(rows, day);
  countRequests();
  countRabies();
  countToClose();
}

// ---------- CLOSED days ----------
let closedToday = []; // [{ name, why }]
let workDays = null;  // name -> Set of weekdays (0 = Sunday) they normally work
async function loadWorkDays() {
  if (isAcct()) return;
  const { data } = await db.from('staff_hours').select('weekday, kind, effective_to, staff ( display_name, active )');
  workDays = {};
  for (const h of data || []) {
    if (h.kind !== 'work' || h.effective_to || !h.staff?.active) continue;
    (workDays[h.staff.display_name] ??= new Set()).add(h.weekday);
  }
}
function closedNames(d, fullBlocks, appts) {
  const out = [];
  const wd = new Date(d + 'T12:00:00Z').getUTCDay();
  const names = Object.keys(workDays || {}).filter((n) => !showMine || n === me.display_name);
  for (const n of names) {
    const busy = appts.some((a) => a.appointment_staff.some((x) => x.staff?.display_name === n));
    const block = fullBlocks.find((t) => (t.staff?.display_name || '') === n);
    if (block) out.push({ name: n, why: (block.reason || '').replace(/^Holiday:\s*/, '') });
    else if (!busy && !workDays[n].has(wd)) out.push({ name: n, why: '' });
  }
  return out;
}
function drawClosed() {
  const box = $('closed-day');
  box.hidden = !closedToday.length;
  box.replaceChildren(...closedToday.map((c) => el('div', { class: 'closed-row ' + (c.name === 'Shauntra' ? 'shauntra' : 'ellice') },
    el('strong', {}, 'CLOSED'), ' ', (showMine ? '' : c.name), c.why && !/^(not working|time block)/i.test(c.why) ? ' · ' + c.why : '')));
}

function personalCard(t) {
  const name = t.staff?.display_name || '';
  const box = el('div');
  const card = el('article', { class: 'card personal k-' + blockKind(t) + (name === 'Shauntra' ? ' shauntra' : ' ellice') },
    el('div', { class: 'card-top' }, el('span', { class: 'time' }, timeFmt.format(new Date(t.starts_at)) + ' – ' + timeFmt.format(new Date(t.ends_at))),
      el('span', { class: 'who-tags' }, el('span', { class: 'who-tag ' + (name === 'Shauntra' ? 'shauntra' : 'ellice') }, name))),
    el('div', { class: 'pet' }, blockKind(t) === 'block' ? 'Time block' : 'Personal'),
    t.reason ? el('div', { class: 'line' }, t.reason) : null,
    el('div', { class: 'small-actions' }, el('button', { class: 'mini', onclick: () => {
      box.replaceChildren(el('div', { class: 'confirm' }, el('p', {}, 'Remove this personal time?'),
        el('button', { class: 'secondary', onclick: async () => {
          const { error } = await db.from('time_off').delete().eq('id', t.id);
          if (error) box.append(el('p', { class: 'error' }, error.message)); else load();
        } }, 'Yes, remove'),
        el('button', { class: 'link', onclick: () => box.replaceChildren() }, 'Keep it')));
    } }, 'Remove')), box);
  return card;
}

function render(rows, others = []) {
  const list = $('list');
  list.replaceChildren();
  $('empty').hidden = rows.length + others.length + personalToday.length + closedToday.length > 0;
  const items = [...rows.map((a) => ({ at: a.starts_at, a })), ...others.map((a) => ({ at: a.starts_at, other: a })), ...personalToday.map((t) => ({ at: t.starts_at, t }))]
    .sort((x, y) => new Date(x.at) - new Date(y.at));
  for (const item of items) {
    if (item.t) { list.append(personalCard(item.t)); continue; }
    if (item.other) { list.append(otherCard(item.other)); continue; }
    const a = item.a;
    const running = !!a.arrived_at && !a.ready_at;
    const finished = !!a.ready_at;
    const planned = a.appointment_items.reduce((t, i) => t + (i.planned_minutes || 0), 0);
    const price = a.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0);
    const pets = [...new Set(a.appointment_items.map((i) => petLabel(i.pets)))].filter(Boolean).join('  ');

    const kind = kindOf(a);
    const card = el('article', { id: 'appt-' + a.id, class: 'card appt k-' + kind + (running ? ' running' : '') + (finished ? ' finished' : '') + (a.id === justBooked ? ' new' : ''),
      onclick: (e) => { if (!e.target.closest('button, input, a, select, label')) openSheet(a.id); } },
      el('div', { class: 'card-top' },
        el('span', { class: 'time' }, timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
        el('span', { class: 'who-tags' }, ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
          .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
      el('div', { class: 'pet' }, pets || (personalClientIds.has(a.client_id) ? personalTitle(a) : 'No pet listed'), el('span', { class: 'chev', 'aria-hidden': 'true' }, '›')),
      ...a.appointment_items.map((i) => el('div', { class: 'svc' }, personalClientIds.has(a.client_id) ? personalLine(a) : i.description)),
      newsOf(a) ? newsLine(newsOf(a), 'chip-size') : null,
      el('div', { class: 'meta' },
        el('span', {}, [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ')),
        el('span', {}, planned + ' min'),
        el('span', { class: 'est' }, money(price))),
    );

    // 🔔 Here → 🐾 Ready → picked up (at cash out), and 🤝 helped (paste-in 90).
    const steps = stepsBox(a, load);
    if (steps) card.append(steps);
    const help = helpChips(a, load);
    if (help) card.append(help);
    list.append(card);
  }
}

// Someone else's visit, shown small in "Mine": time, pet, who. Tap to open; 🤝 helped right there.
function otherCard(a) {
  const pets = [...new Set(a.appointment_items.map((i) => i.pets ? (i.pets.species === 'cat' ? '🐱 ' : '🐶 ') + i.pets.name : ''))].filter(Boolean).join('  ');
  const names = a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean);
  return el('article', { class: 'card appt other' + (names.includes('Shauntra') ? ' other-shauntra' : ' other-ellice'),
    onclick: (e) => { if (!e.target.closest('button')) openSheet(a.id); } },
    el('div', { class: 'other-line' },
      el('span', { class: 'time' }, timeFmt.format(new Date(a.starts_at))),
      el('span', { class: 'other-pet' }, pets || 'Visit'),
      el('span', { class: 'who-tags' }, ...names.map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
    helpChips(a, load));
}

let openCloseFor = null;   // open Cash out for this appointment when its detail opens
let openPanelFor = null;   // { id, which }: open Move / Cancel / No-show / Late when the full visit opens

// ---------- The visit sheet (audit plan stage 8): tap a visit → the few things you need, in one place ----------
// Like DaySmart's pop-up: who/when, the badges that matter now, the next step, and five actions.
// "More about this visit" opens the full page (nothing was removed from it).
async function openSheet(id) {
  const { data: a, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes, arrived_at, ready_at, picked_up_at, pickup_due_at, start_reason,
             clients ( id, first_name, last_name, phone ),
             appointment_items ( description, notes, quoted_price, final_price, planned_minutes, pet_id, service_id, services ( category ), pets ( id, name, species, pet_care_notes ( kind ) ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) ),
             visit_help ( staff_id, started_at, ended_at )`)
    .eq('id', id).single();
  if (error) { openDetail(id); return; }
  const c = a.clients || {};
  const name = [c.first_name, c.last_name].filter(Boolean).join(' ');
  const pets = [...new Map(a.appointment_items.filter((i) => i.pets).map((i) => [i.pets.id, i.pets])).values()];
  const [rw, fees] = await Promise.all([
    db.rpc('staff_rewards', { p_client: a.client_id }),
    db.from('balances').select('amount').eq('client_id', a.client_id).eq('status', 'open')]);
  const owing = (fees.data || []).reduce((t, f) => t + Number(f.amount), 0);
  const noteCount = pets.reduce((t, p) => t + (p.pet_care_notes || []).length, 0) + (a.notes ? 1 : 0);
  const isPersonal = personalClientIds.has(a.client_id);
  if (!isPersonal) await markNews([a], a.starts_at);
  const news = newsOf(a);
  const badges = [
    rw.data?.member ? el('span', { class: 'badge-chip vip' }, ico('star'), 'VIP' + (rw.data.pass_ready ? ' · pass unused' : '')) : null,
    owing > 0 ? el('span', { class: 'badge-chip money' }, '💲 Owes ' + money(owing)) : null,
    news ? newsLine(news, 'chip-size') : null,
    news && !news.client && pets.length > 1 ? el('span', { class: 'badge-chip new' }, 'New: ' + pets.filter((p) => news.pets.includes(p.id)).map((p) => p.name).join(', ')) : null,
    noteCount ? el('span', { class: 'badge-chip notes' }, '📌 ' + noteCount + (noteCount === 1 ? ' note' : ' notes')) : null,
    callBadge(a.client_id),
    signupBadge(a.client_id),
  ].filter(Boolean);
  const digits = (c.phone || '').replace(/\D/g, '');
  let close = () => {};
  const full = (which) => { close(); if (which) openPanelFor = { id: a.id, which }; openDetail(a.id); };
  const icon = (emoji, label, onclick, extra = {}) => el('button', { class: 'sheet-icon', onclick, ...extra }, iconFor(emoji), label);
  const booked = a.status === 'booked';
  const contact = el('div', { class: 'sheet-contact', hidden: true },
    digits ? el('a', { class: 'd-btn', href: 'tel:' + digits }, '📞 Call ' + (c.phone || '')) : el('p', { class: 'muted' }, 'No phone number on file.'),
    digits ? el('button', { class: 'd-btn', onclick: () => { close(); openTexts({ client_id: a.client_id, phone: c.phone, name }); } }, '💬 Text') : null);
  // The four things you open a visit for (Ellice, Dec 18): Edit, Contact, Cash out, Notes. The rest sits one row down.
  const canAgain = a.appointment_items.some((i) => i.pet_id);
  const icons = el('div', { class: 'sheet-icons sheet-main' },
    booked ? icon('✏️', 'Edit', () => { close(); openEditSheet(a.id); }) : null,
    icon('📞', 'Contact', () => { contact.hidden = !contact.hidden; }),
    booked ? icon('💳', 'Cash out', () => { close(); openCloseFor = a.id; openDetail(a.id); }) : null,
    icon('📝', 'Notes', () => { close(); openNoteSheet({ client: { id: a.client_id, ...c }, pets, appt: a }, () => openSheet(a.id)); }),
    !booked && canAgain ? icon('🔁', 'Book again', () => { close(); bookAgain(a); }) : null);
  const steps = stepsBox(a, () => { close(); load(); openSheet(a.id); });
  close = sheet(pets.map((p) => petIcon(p.species) + ' ' + p.name).join('  ·  ') || (isPersonal ? personalTitle(a) : 'Visit'),
    el('p', { class: 'sheet-when' }, dateFmt.format(new Date(a.starts_at)) + ' · ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
    el('p', { class: 'sheet-who' }, el('button', { class: 'link', onclick: () => { close(); openClient(a.client_id); } }, name || 'Client'),
      ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
        .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n))),
    el('p', { class: 'line' }, isPersonal ? personalLine(a).replace(/^Personal$/, 'Personal appointment') : a.appointment_items.map((i) => i.description).join(' + ')),
    isPersonal && providerOf(a)?.contact ? el('p', { class: 'line see-contact' }, providerOf(a).contact) : null,
    isPersonal ? el('button', { class: 'd-btn', onclick: () => { close(); openWhoSheet(a, () => openSheet(a.id)); } }, providerOf(a) ? 'Change who or what for' : 'Add who it\'s with and what for') : null,
    badges.length ? el('div', { class: 'sheet-badges' }, ...badges) : null,
    sheetRabies(a, () => { close(); load(); openSheet(a.id); }),
    steps, icons, contact,
    booked ? el('div', { class: 'small-actions sheet-more-actions' },
      el('button', { class: 'mini', onclick: () => { close(); openReschedule(a.id); } }, 'Move'),
      el('button', { class: 'mini', onclick: () => full('cancel') }, 'Cancel'),
      canAgain ? el('button', { class: 'mini', onclick: () => { close(); bookAgain(a); } }, 'Book again') : null,
      el('button', { class: 'mini', onclick: () => full('noshow') }, 'No-show'),
      el('button', { class: 'mini', onclick: () => full('late') }, 'Late'),
      el('button', { class: 'mini', onclick: () => { close(); openCancelAll({ client: { id: a.client_id, ...c }, pets, pet: pets.length === 1 ? pets[0] : null }); } }, 'Cancel all…')) : null,
    el('button', { class: 'd-btn sheet-full', onclick: () => full() }, 'More about this visit ›'));
}

// Edit a visit without leaving the calendar: add a pet, add or change a service, add a product,
// price, length, groomer, note. Same controls and rules as the full visit page.
async function openEditSheet(id, said) {
  const { data: a, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes,
             clients ( id, first_name, last_name, phone ),
             appointment_items ( id, description, notes, quoted_price, final_price, planned_minutes, pet_id, service_id, pets ( id, name, species ) ),
             appointment_staff ( staff_id, staff ( display_name ) )`)
    .eq('id', id).single();
  if (error || a.status !== 'booked') { openDetail(id); return; }
  const pets = [...new Map(a.appointment_items.filter((i) => i.pets).map((i) => [i.pets.id, i.pets])).values()];
  const total = a.appointment_items.reduce((t, i) => t + Number(i.quoted_price || 0), 0);
  let close = () => {};
  const again = (msg) => { close(); load(); openEditSheet(a.id, msg || 'Saved.'); };
  close = sheet('Edit visit',
    el('p', { class: 'sheet-when' }, dateFmt.format(new Date(a.starts_at)) + ' · ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))
      + ' · ' + a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean).join(' + ')),
    said ? el('p', { class: 'edit-saved', role: 'status' }, '✓ ' + said) : null,
    editControls(a, pets, { after: again, sheet: true, move: () => { close(); openReschedule(a.id); } }),
    careVisitRow(a, again),
    el('p', { class: 'd-row total edit-total' }, el('span', {}, 'Total before HST'), el('strong', {}, money(total))),
    el('button', { class: 'd-btn sheet-full', onclick: () => { close(); openSheet(a.id); } }, 'Done'));
}

// ---------- Find a client: contact, pets, notes, coming up + past visits ----------
const visitWhen = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
function visitRows(rows, empty) {
  if (!rows || !rows.length) return [el('p', { class: 'muted' }, empty)];
  return rows.map((v) => el('button', { class: 'visit-row', onclick: () => openDetail(v.id) },
    el('span', { class: 'visit-when' }, visitWhen.format(new Date(v.starts_at))),
    el('span', { class: 'visit-what' }, [...new Set((v.appointment_items || []).map((i) => i.pets?.name).filter(Boolean))].join(', ')
      + ' · ' + (v.appointment_items || []).map((i) => i.description).join(' + ')),
    el('span', { class: 'who-tags' }, ...(v.appointment_staff || []).map((s) => s.staff?.display_name).filter(Boolean)
      .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))));
}
let findTimer = null, findToken = 0;
// Search finds EVERY client, however long ago they came (Ellice, Dec 17): an old client may call to rebook.
const findArchived = true;
async function findClients() {
  const box = $('find-results');
  const q = $('find-client').value.trim().replace(/[%,()]/g, '');
  const token = ++findToken;
  if (q.length < 2) { box.replaceChildren(); return; }
  const digits = q.replace(/\D/g, '');
  let people = db.from('clients').select('id, first_name, last_name, phone, status, pets ( name, species, status )').limit(8)
    .or(digits.length >= 3 ? `phone.ilike.%${digits.slice(-4)}%` : `first_name.ilike.%${q}%,last_name.ilike.%${q}%`);
  if (!findArchived) people = people.eq('status', 'active');
  let byPet = digits.length >= 3 ? null
    : db.from('pets').select('name, species, status, clients!inner ( id, first_name, last_name, phone, status )').ilike('name', `%${q}%`).limit(8);
  if (byPet && !findArchived) byPet = byPet.eq('status', 'active').eq('clients.status', 'active');
  const [c, p, own] = await Promise.all([people, byPet || Promise.resolve({ data: [] }), findPersonal(q)]);
  const seen = new Map();
  const petLine = (list) => list.filter((x) => findArchived || x.status === 'active').map((x) => petIcon(x.species) + ' ' + x.name).join('  ');
  for (const r of c.data || []) seen.set(r.id, { ...r, petNames: petLine(r.pets || []) });
  for (const r of p.data || []) if (r.clients && !seen.has(r.clients.id)) seen.set(r.clients.id, { ...r.clients, petNames: petIcon(r.species) + ' ' + r.name });
  for (const id of personalClientIds) seen.delete(id);   // our own records open as staff cards instead
  // Last visit under each name (like DaySmart's "Last visited on …").
  const ids = [...seen.keys()];
  if (ids.length) {
    const { data: last } = await db.from('appointments').select('client_id, starts_at').in('client_id', ids).eq('status', 'done')
      .order('starts_at', { ascending: false }).limit(200);
    for (const v of last || []) { const r = seen.get(v.client_id); if (r && !r.lastVisit) r.lastVisit = v.starts_at; }
    const { data: coming } = await db.from('appointments').select('client_id, starts_at').in('client_id', ids).eq('status', 'booked')
      .gte('starts_at', new Date().toISOString()).order('starts_at').limit(200);
    for (const v of coming || []) { const r = seen.get(v.client_id); if (r && !r.nextVisit) r.nextVisit = v.starts_at; }
  }
  if (token !== findToken) return;   // typed on while this one loaded
  const cards = teamList.filter((m) => m.display_name.toLowerCase().startsWith(q.toLowerCase())).map(staffTile);
  if (!seen.size && !own.length && !cards.length) { box.replaceChildren(el('p', { class: 'line' }, 'Nobody matches "' + q + '".')); return; }
  box.replaceChildren(...cards,
    ...(own.length ? [el('p', { class: 'mini-label' }, 'Personal appointments'), ...own.map((x) => agendaRow(x, { date: true }, openSheet))] : []),
    ...(own.length && seen.size ? [el('p', { class: 'mini-label' }, 'Clients and pets')] : []),
    ...[...seen.values()].map((r) => el('button', { class: 'tile', onclick: () => openClient(r.id) },
    el('span', { class: 'tile-main' }, [r.first_name, r.last_name].filter(Boolean).join(' ')),
    el('span', { class: 'tile-sub' }, [r.petNames, r.phone, r.nextVisit ? 'next visit ' + visitWhen.format(new Date(r.nextVisit)) : '',
      r.lastVisit ? 'last visit ' + shortDate.format(new Date(r.lastVisit)) : r.nextVisit ? '' : 'no visits yet'].filter(Boolean).join(' · ')))));
}
// Our own appointments (hairdresser, a vet recheck...) are found by what the note says. Coming up first; if none, the latest past ones.
const PERSONAL_PICK = 'id, client_id, starts_at, ends_at, status, notes, away_before_min, away_after_min, appointment_items ( description, pet_id, pets ( name, species ) ), appointment_staff ( staff_id, staff ( display_name ) )';
const personalRow = (a) => ({ at: a.starts_at, kind: kindOf(a), a, personal: true, text: personalTitle(a), who: a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean) });
async function findPersonal(q) {
  const mine = [...personalClientIds];
  if (!mine.length) return [];
  const now = new Date().toISOString();
  const has = (words) => words.filter(Boolean).join(' ').toLowerCase().includes(q.toLowerCase());
  // "Personal" is in every note, so only match on the title itself, or on who, for and why.
  const filled = (id) => { const d = detailOf.get(id), p = providers.get(d?.provider_id); return d && has([p?.name, p?.kind, d.what, ...(d.for_who || [])]); };
  const ids = [...detailOf.keys()].filter(filled).slice(0, 100);
  const find = async (next) => {
    const ask1 = (by) => { const k = by(db.from('appointments').select(PERSONAL_PICK).in('client_id', mine).in('status', ['booked', 'done']));
      return next ? k.gte('starts_at', now).order('starts_at').limit(8) : k.lt('starts_at', now).order('starts_at', { ascending: false }).limit(8); };
    const got = await Promise.all([ask1((k) => k.ilike('notes', `%${q}%`)), ids.length ? ask1((k) => k.in('id', ids)) : { data: [] }]);
    const rows = [...new Map(got.flatMap((r) => r.data || []).map((a) => [a.id, a])).values()].filter((a) => has([noteTitle(a)]) || filled(a.id));
    return rows.sort((x, y) => (next ? 1 : -1) * (new Date(x.starts_at) - new Date(y.starts_at))).slice(0, next ? 8 : 3);
  };
  const up = await find(true);
  return (up.length ? up : await find(false)).map(personalRow);
}

// ---------- staff cards (Jan 1): our own schedule on one page, like a client card ----------
const staffTile = (m) => el('button', { class: 'staff-card ' + (m.display_name === 'Shauntra' ? 'shauntra' : 'ellice'), onclick: () => openStaffCard(m) },
  el('span', { class: 'sc-av', 'aria-hidden': 'true' }, m.display_name[0]), el('span', {}, el('strong', {}, m.display_name), el('small', {}, 'Schedule and personal')));
function drawStaffCards() {
  $('staff-cards').replaceChildren(...teamList.slice().sort((x, y) => (x.display_name === 'Shauntra' ? -1 : y.display_name === 'Shauntra' ? 1 : x.display_name.localeCompare(y.display_name))).map(staffTile),
    el('button', { class: 'staff-card see-card', onclick: openWhoWeSee }, el('span', {}, el('strong', {}, 'Who we see'), el('small', {}, 'Doctors, vets and others we go to'))));
}
async function openStaffCard(m, show = 'all') {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const from = torontoMidnight(todayInToronto()).toISOString();
  const pid = personalOf.get(m.id);
  const [own, off, visits, travel] = await Promise.all([
    pid ? db.from('appointments').select(PERSONAL_PICK).eq('client_id', pid).eq('status', 'booked').gte('starts_at', from).order('starts_at').limit(40) : { data: [] },
    db.from('time_off').select('staff_id, starts_at, ends_at, reason').eq('staff_id', m.id).gte('starts_at', from).order('starts_at').limit(200),
    db.from('appointments').select(`id, client_id, starts_at, ends_at, status, notes, clients ( first_name, last_name ), appointment_items ( description, pet_id, services ( category ), pets ( name, species ) ),
        appointment_staff!inner ( staff_id, staff ( display_name ) )`).eq('appointment_staff.staff_id', m.id).eq('status', 'booked').gte('starts_at', from).order('starts_at').limit(80),
    db.from('app_settings').select('value').eq('key', 'personal_travel_minutes').maybeSingle(), loadWhoSee()]);
  const wrong = own.error || visits.error;
  if (wrong) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, 'Could not load the schedule: ' + wrong.message), closeBtn())); return; }
  const rows = notPersonal(visits.data || []);
  await markNews(rows, from);
  const dflt = Number(travel.data?.value ?? 30);
  const clock = (iso, mins) => timeFmt.format(new Date(new Date(iso).getTime() + mins * 60000));
  const personal = [...(own.data || []).map((a) => ({ ...personalRow(a), add: !providerOf(a), sub: personalLine(a), more: 'Leave ' + clock(a.starts_at, -(a.away_before_min ?? dflt)) + ' · back ' + clock(a.ends_at, a.away_after_min ?? dflt) })),
    ...(off.data || []).filter((t) => minutesBetween(t.starts_at, t.ends_at) < 480 && blockKind(t) === 'personal')
      .map((t) => ({ at: t.starts_at, kind: 'personal', t, text: t.reason || 'Personal', who: [], sub: 'Until ' + timeFmt.format(new Date(t.ends_at)) }))]
    .sort((x, y) => new Date(x.at) - new Date(y.at));
  const clients = rows.map((a) => ({ at: a.starts_at, kind: kindOf(a), a, text: clientName(a) || 'Visit', who: [] }));
  const next = [...personal, ...clients].filter((x) => new Date(x.at) > new Date()).sort((x, y) => new Date(x.at) - new Date(y.at))[0];
  const again = () => openStaffCard(m, show);
  const line = (x) => agendaRow(x, { date: true, tags: false, sub: x.sub }, x.add ? () => openWhoSheet(x.a, again) : openSheet);
  const body = el('div');
  const draw = () => {
    const kids = [];
    if (show !== 'clients') kids.push(el('h3', { class: 'sc-h' }, 'Personal coming up'), ...(personal.length ? personal.slice(0, show === 'all' ? 5 : 60).map(line) : [el('p', { class: 'muted' }, 'Nothing personal booked.')]));
    if (show === 'all' && personal.length > 5) kids.push(el('button', { class: 'mini', onclick: () => pick('personal') }, 'All ' + personal.length + ' personal appointments'));
    if (show !== 'personal') {
      let week = '';
      for (const x of clients) {
        const mon = mondayOf(dayOf(x.at));
        if (mon !== week) { week = mon; kids.push(el('h3', { class: 'sc-h' }, 'Clients · week of ' + shortDayFmt.format(torontoMidnight(mon).getTime() + 12 * 3600000).replace(/^\w+,\s*/, ''))); }
        kids.push(line(x));
      }
      if (!clients.length) kids.push(el('p', { class: 'muted' }, 'No client visits booked.'));
      if (clients.length && (visits.data || []).length === 80) kids.push(el('p', { class: 'line' }, 'Showing the next ' + clients.length + ' visits. Later ones are in the calendar.'));
    }
    body.replaceChildren(...kids);
  };
  const seg = el('div', { class: 'cal-seg wide' }, ...[['all', 'Everything'], ['clients', 'Clients'], ['personal', 'Personal']].map(([v, t]) => el('button', { 'data-v': v, onclick: () => pick(v) }, t)));
  const pick = (v) => { show = v; for (const b of seg.children) b.classList.toggle('on', b.dataset.v === v); draw(); };
  box.replaceChildren(el('div', { class: 'detail-card staff-page ' + (m.display_name === 'Shauntra' ? 'shauntra' : 'ellice') },
    el('div', { class: 'sc-top' }, el('span', { class: 'sc-av', 'aria-hidden': 'true' }, m.display_name[0]),
      el('div', {}, el('h2', {}, m.display_name), el('p', {}, next ? 'Next: ' + visitWhen.format(new Date(next.at)) + ' · ' + next.text : 'Nothing coming up.')), closeBtn()),
    seg, body));
  box.scrollTop = 0;
  pick(show);
}
$('find-client').addEventListener('input', () => { clearTimeout(findTimer); findTimer = setTimeout(findClients, 250); });

// ---------- 👤 The CLIENT page (screen 3, Dec 12): one top card + 4 tabs ----------
// Top: name, pets, the badges that matter, Call · Text · + Book. Tabs: Visits · Pets · Notes · Details.
// Everything about the client and pets lives here; the visit page keeps only visit things.
const UP_NAMES = { note: '📝 Note', photo: '📷 Photo', profile_photo: 'Profile photo', vaccine_proof: '💉 Rabies proof', vet_call: '📞 Call their vet to confirm rabies' };
const RABIES_WORDS = { vaccinated: '✓ Vaccinated', vet_note: '✓ Vet note (can\'t vaccinate)', not_vaccinated: '✖ Not vaccinated', unknown: 'Not on file' };
// ---------- 💉 Rabies verified by staff (Dec 17) ----------
// A record counts only once staff verify it (clinic call, certificate photo, or in person) with a valid-until date.
// The stop is at the groom: 🔔 Here won't start a visit until every pet on it is verified. Booking is unchanged.
const RABIES_STATE = {
  verified: ['ok', '💉 Rabies verified'], exemption: ['ok', '💉 Vet exemption'],
  to_verify: ['warn', '💉 Rabies to verify'], missing: ['warn', '💉 Rabies missing'],
  expired: ['warn', '💉 Rabies expired: update needed'], not_vaccinated: ['stop', '💉 Not vaccinated'],
  // SH-8 (Dec 18): young pets and the grace visit after a record runs out.
  young_ok: ['ok', '💉 Young: first vaccines ✓'], young_to_verify: ['warn', '💉 Young: first vaccines to confirm'],
  expired_grace: ['warn', '💉 Rabies expired (grace visit)'],
};
// Can this visit start? (Flagged states still show a chip: see RABIES_OK.)
const RABIES_GROOM = ['verified', 'exemption', 'young_ok', 'expired_grace', 'expired'];
const RABIES_HOW = { clinic_call: 'called the clinic', certificate_photo: 'certificate photo', in_person: 'certificate in person' };
const ymdLabel = (d) => (d ? shortDate.format(new Date(d + 'T12:00:00')) : '');
async function rabiesStates(petIds, onDay) {
  const ids = [...new Set(petIds.filter(Boolean))];
  if (!ids.length) return {};
  const { data } = await db.rpc('staff_rabies_states', { p_pets: ids, p_on: onDay || null });
  return data || {};
}
function rabiesChip(r, onclick) {
  const [cls, label] = RABIES_STATE[r?.state] || RABIES_STATE.missing;
  const until = r?.until && ['verified', 'exemption', 'expired'].includes(r.state) ? ' · ' + (r.state === 'expired' ? 'ran out ' : 'until ') + ymdLabel(r.until) : '';
  return el(onclick ? 'button' : 'span', { class: 'rabies-chip r-' + cls, ...(onclick ? { onclick: (e) => { e.stopPropagation(); onclick(); } } : {}) }, label + until);
}
// Pet file: the rabies line, with Verify one tap away.
function rabiesFact(p, h, after) {
  const box = el('div', { class: 'fact wide rabies-fact' }, el('span', {}, 'Rabies'), el('strong', {}, '…'));
  const pet = { id: p.id, name: p.name, species: p.species, clinic: h.vet_clinic || '' };
  rabiesStates([p.id]).then((m) => {
    const r = m[p.id] || { state: 'missing' };
    box.replaceChildren(el('span', {}, 'Rabies'), rabiesChip(r),
      r.checked_at ? el('small', { class: 'muted' }, ' ' + (RABIES_HOW[r.how] || '') + ', ' + ymdLabel(r.checked_at.slice(0, 10))) : null,
      r.state !== 'not_vaccinated' || (r.four_months && r.four_months > todayInToronto()) ? el('button', { class: 'chip', onclick: () => verifyRabies({ ...pet, four: r.four_months }, after) }, r.state === 'verified' || r.state === 'exemption' ? 'Update' : 'Verify') : null);
  });
  return box;
}
// Day list: a chip under each pet that isn't verified for that day.
async function markRabies(rows, day) {
  const m = await rabiesStates(rows.flatMap((a) => a.appointment_items.map((i) => i.pet_id)), day);
  for (const a of rows) {
    const card = document.getElementById('appt-' + a.id);
    if (!card || a.arrived_at) continue;
    const chips = a.appointment_items.filter((i) => i.pet_id && m[i.pet_id] && !RABIES_OK.includes(m[i.pet_id].state))
      .filter((i, n, all) => all.findIndex((x) => x.pet_id === i.pet_id) === n)
      .map((i) => rabiesChip(m[i.pet_id], () => verifyRabies({ id: i.pet_id, name: i.pets?.name || 'Pet', species: i.pets?.species, clinic: m[i.pet_id].clinic, four: m[i.pet_id].four_months }, load)));
    card.querySelector('.rabies-row')?.remove();
    card.querySelector('.rabies-block')?.remove();
    if (chips.length) card.querySelector('.meta')?.after(el('div', { class: 'rabies-row' }, ...chips));
    // Dec 19: Ready is where the rabies stop happens now, so say so right above it.
    const stops = a.appointment_items.some((i) => i.pet_id && m[i.pet_id] && !['verified', 'exemption', 'young_ok', 'expired_grace'].includes(m[i.pet_id].state));
    const ready = card.querySelector('.ready-ask');
    if (stops && ready) ready.before(el('p', { class: 'rabies-block' }, el('b', {}, 'Rabies not checked. '), 'Verify before grooming, or Ready will ask you to.'));
  }
}
// Day grid (Dec 18, SH-8): a small 💉 on every visit not yet started whose pet's rabies isn't confirmed.
// Amber = to verify / no info; red = not vaccinated. Tapping the visit opens it; the sheet shows the chips.
const RABIES_OK = ['verified', 'exemption', 'young_ok'];
async function markRabiesGrid(rows, onDay) {
  const m = await rabiesStates(rows.flatMap((a) => a.appointment_items.map((i) => i.pet_id)), onDay);
  for (const a of rows) {
    const block = document.querySelector('#timeline .tl-block[data-appt="' + a.id + '"]');
    if (!block) continue;
    block.querySelector('.tl-rabies')?.remove();
    if (a.arrived_at || a.status === 'done') continue;
    const bad = a.appointment_items.map((i) => m[i.pet_id]).filter((r) => r && !RABIES_OK.includes(r.state));
    if (!bad.length) continue;
    const stop = bad.some((r) => r.state === 'not_vaccinated');
    block.prepend(el('span', { class: 'tl-rabies ' + (stop ? 'r-stop' : 'r-warn'), title: stop ? 'Not vaccinated' : 'Rabies not confirmed' }, '💉'));
  }
}
// Visit sheet: one chip per pet whose rabies isn't confirmed, with Verify one tap away.
function sheetRabies(a, after) {
  const box = el('div', { class: 'rabies-row sheet-rabies' });
  if (a.arrived_at || a.status !== 'booked') return box;
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(a.starts_at));
  const items = (a.appointment_items || []).filter((i, n, all) => i.pet_id && all.findIndex((x) => x.pet_id === i.pet_id) === n);
  rabiesStates(items.map((i) => i.pet_id), day).then((m) => {
    const todo = items.filter((i) => m[i.pet_id] && !RABIES_OK.includes(m[i.pet_id].state));
    const chips = todo.map((i) => {
      const chip = rabiesChip(m[i.pet_id], m[i.pet_id].state === 'not_vaccinated' ? null
        : () => verifyRabies({ id: i.pet_id, name: i.pets?.name || 'Pet', species: i.pets?.species, clinic: m[i.pet_id].clinic, four: m[i.pet_id].four_months }, after));
      return items.length > 1 ? el('span', {}, petIcon(i.pets?.species) + ' ' + (i.pets?.name || '') + ' ', chip) : chip;
    });
    if (chips.length) box.replaceChildren(...chips);
    if (chips.length) db.rpc('staff_rabies_overrides', { p_appointment: a.id }).then(({ data }) => {
      for (const o of data || []) box.append(el('small', { class: 'muted' }, '💉 Override (' + (o.stage === 'here' ? 'groom' : 'booking') + '): ' + o.reason + ' · ' + (o.by || 'staff')));
    });
  });
  return box;
}
// Ready (or old 🔔 Here) was stopped: verify each pet on the visit, or override with a reason and carry on.
async function rabiesStop(a, carryOn = null) {
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(a.starts_at));
  const items = (a.appointment_items || []).filter((i) => i.pet_id);
  const m = await rabiesStates(items.map((i) => i.pet_id), day);
  const todo = items.filter((i, n) => items.findIndex((x) => x.pet_id === i.pet_id) === n && m[i.pet_id] && !RABIES_GROOM.includes(m[i.pet_id].state));
  let close;
  // Staff can override any stop (SH-8): one line on why, kept with their name. The visit stays flagged.
  const why = el('input', { type: 'text', maxlength: '300', placeholder: 'Why, e.g. vet confirmed by phone, paperwork to follow' });
  const msg = el('p', { class: 'error' });
  close = sheet('💉 Rabies first',
    el('p', { class: 'line' }, 'Grooming can\'t go ahead until rabies is verified, valid through ' + ymdLabel(day) + '.'),
    ...todo.map((i) => el('div', { class: 'rabies-q' },
      el('strong', {}, petIcon(i.pets?.species) + ' ' + (i.pets?.name || 'Pet')), rabiesChip(m[i.pet_id]),
      el('button', { class: 'chip', onclick: () => { close(); verifyRabies({ id: i.pet_id, name: i.pets?.name || 'Pet', species: i.pets?.species, clinic: m[i.pet_id].clinic, four: m[i.pet_id].four_months }, load); } }, 'Verify'))),
    el('details', { class: 'c-more-inline' }, el('summary', {}, 'Override for this visit'),
      el('label', { class: 'mini-label' }, 'Reason (required)', why),
      el('button', { class: 'secondary', onclick: async (e) => {
        msg.textContent = ''; const btn = e.currentTarget; btn.disabled = true;
        const { data, error } = await db.rpc('staff_rabies_override', { p_appointment: a.id, p_reason: why.value });
        btn.disabled = false;
        if (error || !data?.ok) { msg.textContent = error ? 'Could not save: ' + error.message : data.message; return; }
        close(); toast('Override kept');
        if (carryOn) carryOn(); else if (await visitStep(a, 'here')) load();
      } }, 'Override and carry on'), msg));
}
// The verify card.
async function verifyRabies(pet, after) {
  const { data: ups } = await db.from('pet_uploads').select('path, kind, created_at').eq('pet_id', pet.id).eq('kind', 'vaccine_proof')
    .order('created_at', { ascending: false }).limit(1);
  const photo = ups?.[0]?.path;
  const signed = photo ? (await db.storage.from('pet-uploads').createSignedUrl(photo, 3600)).data?.signedUrl : null;
  let how = photo ? 'certificate_photo' : 'clinic_call';
  const hows = el('div', { class: 'note-choices' }, ...Object.entries({ clinic_call: '📞 Called the clinic', certificate_photo: '📷 Certificate photo', in_person: '👀 Saw it in person' })
    .map(([k, label]) => el('button', { class: 'chip' + (k === how ? ' on' : ''), onclick: (e) => {
      how = k; for (const b of hows.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget);
    } }, label)));
  const until = el('input', { type: 'date', min: todayInToronto() });
  const note = el('input', { type: 'text', placeholder: 'What the clinic said', maxlength: '500' });
  const msg = el('p', { class: 'error' });
  const save = async (outcome, btn) => {
    msg.textContent = ''; btn.disabled = true;
    const { data, error } = await db.rpc('staff_rabies_verify', { p_pet: pet.id, p_outcome: outcome, p_how: outcome === 'no_record' ? null : how,
      p_valid_until: outcome === 'no_record' ? null : (until.value || null), p_note: note.value.trim() || null });
    btn.disabled = false;
    if (error || !data?.ok) { msg.textContent = error ? 'Could not save: ' + error.message : data.message; return; }
    close(); toast(outcome === 'no_record' ? 'Kept: still to verify' : 'Rabies verified ✓'); countRabies(); after?.();
  };
  const more = el('details', { class: 'c-more-inline' }, el('summary', {}, 'Something else?'),
    el('label', { class: 'mini-label' }, 'Note', note),
    el('button', { class: 'secondary', onclick: (e) => save('exemption', e.currentTarget) }, 'Vet exemption note seen (date above = review date)'),
    el('button', { class: 'secondary', onclick: (e) => save('no_record', e.currentTarget) }, 'Clinic has no record (needs a note)'));
  // Young pets (under 4 months): clinic + first set of vaccines is enough (SH-8).
  const young = pet.four && pet.four > todayInToronto();
  const clinicIn = el('input', { type: 'text', maxlength: '120', placeholder: 'Vet clinic', value: pet.clinic || '' });
  const firstVax = async (outcome, btn) => {
    msg.textContent = ''; btn.disabled = true;
    const { data, error } = await db.rpc('staff_first_vaccines', { p_pet: pet.id, p_outcome: outcome, p_how: outcome === 'verified' ? how : null, p_clinic: clinicIn.value.trim() || null });
    btn.disabled = false;
    if (error || !data?.ok) { msg.textContent = error ? 'Could not save: ' + error.message : data.message; return; }
    close(); toast(outcome === 'verified' ? 'First vaccines confirmed ✓' : 'Kept: first vaccines to confirm'); countRabies(); after?.();
  };
  const youngBox = young ? el('div', { class: 'd-box' },
    el('p', { class: 'line' }, 'Young: turns 4 months on ' + ymdLabel(pet.four) + '. Until then the clinic + first set of vaccines is enough.'),
    el('label', { class: 'mini-label' }, 'Vet clinic', clinicIn),
    el('button', { class: 'primary', onclick: (e) => firstVax('verified', e.currentTarget) }, 'First vaccines confirmed (how below)'),
    el('button', { class: 'secondary', onclick: (e) => firstVax('said', e.currentTarget) }, 'Owner says first vaccines are done')) : null;
  const close = sheet('💉 ' + petIcon(pet.species) + ' ' + pet.name + ': rabies',
    el('p', { class: 'line' }, 'Clinic: ' + (pet.clinic || 'not on file')), youngBox,
    signed ? el('a', { href: signed, target: '_blank', rel: 'noopener' }, photo.toLowerCase().endsWith('.pdf') ? 'Open the certificate (PDF)' : el('img', { src: signed, alt: 'Certificate', class: 'upload-thumb' })) : null,
    el('div', { class: 'mini-label' }, 'How did you confirm it?'), hows,
    el('label', { class: 'mini-label' }, 'Valid until (required)', until),
    el('button', { class: 'primary', onclick: (e) => save('verified', e.currentTarget) }, 'Verified'),
    more, msg);
}
// The list: photos and call requests first, then visits coming up grouped by clinic, then records running out.
async function openRabiesList() {
  const { data, error } = await db.rpc('staff_rabies_queue');
  if (error) { toast('Could not load: ' + error.message); return; }
  if (!isLead()) await loadMyPetsSoon();
  const rows = (data || []).filter((r) => isLead() || myPetsSoon.has(r.pet));
  let close;
  const line = (r) => el('button', { class: 'rabies-line', onclick: () => { close(); verifyRabies({ id: r.pet, name: r.name, species: r.species, clinic: r.clinic, four: r.four_months }, () => openRabiesList()); } },
    el('span', {}, petIcon(r.species) + ' ' + r.name + ' · ' + r.client_name),
    el('span', { class: 'muted' }, r.section === 'turning4' ? '4 months on ' + ymdLabel(r.four_months) : r.section === 'expiring' ? 'runs out ' + ymdLabel(r.until) : r.next_visit ? 'visit ' + ymdLabel(r.next_visit) : r.photo ? 'photo sent' : 'asked us to call'),
    el('span', { class: 'chev', 'aria-hidden': 'true' }, '›'));
  const head = (t) => el('h4', { class: 'rabies-head' }, t);
  const kids = [];
  const sent = rows.filter((r) => r.section === 'photos');
  if (sent.length) kids.push(head('Sent by the client'), ...sent.map(line));
  const none = rows.filter((r) => r.section === 'visits' && r.state === 'missing');
  if (none.length) kids.push(head('No rabies info at all (' + none.length + ')'), ...none.map(line));
  const visits = rows.filter((r) => r.section === 'visits' && r.state !== 'missing');
  const clinics = [...new Set(visits.map((r) => r.clinic))];
  if (visits.length) kids.push(head('Visits coming up (' + visits.length + ')'));
  for (const c of clinics) {
    kids.push(el('div', { class: 'rabies-clinic' }, el('strong', {}, c || 'No clinic on file')), ...visits.filter((r) => r.clinic === c).map(line));
  }
  const four = rows.filter((r) => r.section === 'turning4');
  if (four.length) kids.push(head('Turning 4 months: ask for rabies (' + four.length + ')'), ...four.map(line));
  const out = rows.filter((r) => r.section === 'expiring');
  if (out.length) kids.push(head('Running out in 30 days'), ...out.map(line));
  close = sheet('💉 Rabies to verify', ...(kids.length ? kids : [el('p', { class: 'line' }, '✓ Nothing to verify.')]));
}
async function countRabies() {
  if (!isLead()) await loadMyPetsSoon();
  const { data } = await db.rpc('staff_rabies_queue');
  let soon = (data || []).filter((r) => r.soon);
  // Shauntra: only pets on HER visits in the next 2 weeks (Ellice sees everyone's and can verify them for her).
  if (!isLead()) soon = soon.filter((r) => myPetsSoon.has(r.pet));
  // No rabies info at all (Dec 18, SH-8) is its own row, ahead of "to verify".
  needs.rabiesMissing = soon.filter((r) => r.section !== 'turning4' && r.state === 'missing').length;
  needs.rabiesFour = soon.filter((r) => r.section === 'turning4').length;
  needs.rabies = soon.length - needs.rabiesMissing - needs.rabiesFour;
  drawNeeds();
}
// Pets on my own visits in the next 2 weeks (for Shauntra's rabies count and list).
let myPetsSoon = new Set();
async function loadMyPetsSoon() {
  if (!me || isLead()) return;
  const now = new Date();
  const { data } = await db.from('appointments').select('appointment_items ( pet_id ), appointment_staff!inner ( staff_id )')
    .eq('appointment_staff.staff_id', me.id).eq('status', 'booked')
    .gte('starts_at', now.toISOString()).lt('starts_at', new Date(now.getTime() + 15 * 86400000).toISOString());
  myPetsSoon = new Set((data || []).flatMap((a) => a.appointment_items.map((i) => i.pet_id)).filter(Boolean));
}
// Staff booking: show the chosen pet's rabies status (booking is never stopped by it, except "not vaccinated").
async function bookingRabies() {
  let slot = $('pet-rabies');
  if (!slot) { slot = el('div', { id: 'pet-rabies', class: 'rabies-row' }); $('pet-tiles').after(slot); }
  slot.replaceChildren();
  const p = bk.pet;
  if (!p) return;
  const m = await rabiesStates([p.id]);
  if (bk.pet !== p || !m[p.id]) return;
  slot.replaceChildren(rabiesChip(m[p.id], m[p.id].state === 'not_vaccinated' ? null : () => verifyRabies({ id: p.id, name: p.name, species: p.species, clinic: m[p.id].clinic, four: m[p.id].four_months }, bookingRabies)),
    !RABIES_OK.includes(m[p.id].state) ? el('span', { class: 'muted' },
      m[p.id].stop_on && ['missing', 'not_vaccinated'].includes(m[p.id].state) ? ' Booking needs rabies info, a vet exemption, or an override reason.'
      : m[p.id].state === 'not_vaccinated' ? ' Can\'t be groomed.' : ' Can book; verify before the visit starts.') : null);
}

let clientTab = 'visits';
async function openClient(id, tab) {
  if (tab) clientTab = tab;
  document.querySelectorAll('.sheet-back').forEach((b) => b.remove());
  const box = $('detail');
  const keep = box.hidden ? 0 : box.scrollTop;
  box.hidden = false; document.body.classList.add('detail-open');
  if (!box.querySelector('.client-page[data-id="' + id + '"]'))
    box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const nowIso = new Date().toISOString();
  const pick = 'id, starts_at, ends_at, status, notes, appointment_items ( description, notes, final_price, quoted_price, pet_id, service_id, pets ( id, name, species ) ), appointment_staff ( staff_id, staff ( display_name ) )';
  const prefsLoaded = Promise.all([loadPrefersCall(), loadHelperOff(), loadSentBy()]);   // the client may have just changed it
  const [cl, up, past, fees, rwRes, vnotes, changes, acts] = await Promise.all([
    db.from('clients').select(`id, first_name, last_name, phone, email, address, alternate_contact, staff_notes, text_consent, text_stopped_at,
        text_alt_name, text_alt_phone, text_alt_on, text_alt_access, status, blocked_at, inactive_reason, inactive_at, call_me, pickup_people,
        pets ( id, name, species, breed, weight_lbs, birth_date, age_note, status, estimate_hold, needs_both_groomers, shauntra_ok, merged_into,
               pet_health ( vet_clinic, vet_notes, rabies_status, rabies_expires ),
               pet_care_notes ( kind, body, created_at ) )`).eq('id', id).single(),
    db.from('appointments').select(pick).eq('client_id', id).eq('status', 'booked').gte('starts_at', nowIso).order('starts_at').limit(30),
    db.from('appointments').select(pick).eq('client_id', id).eq('status', 'done').order('starts_at', { ascending: false }).limit(3),
    db.from('balances').select('amount, kind').eq('client_id', id).eq('status', 'open'),
    db.rpc('staff_rewards', { p_client: id }),
    db.from('appointments').select('id, starts_at, notes').eq('client_id', id).not('notes', 'is', null).neq('notes', '').order('starts_at', { ascending: false }).limit(20),
    db.from('detail_changes').select('field, old_value, new_value, at, pet_id, staff ( display_name )').eq('client_id', id).order('at', { ascending: false }).limit(15),
    db.from('cancel_all_actions').select('id, created_at, reason, reason_detail, scope, visits, fees_total, by_client, pet_id, undone_at')
      .eq('client_id', id).is('undone_at', null).gte('created_at', new Date(Date.now() - 30 * 86400000).toISOString()).order('created_at', { ascending: false }),
  ]);
  if (cl.error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, cl.error.message), closeBtn())); return; }
  await prefsLoaded;
  const c = cl.data;
  const name = [c.first_name, c.last_name].filter(Boolean).join(' ');
  const digits = (c.phone || '').replace(/\D/g, '');
  const pets = (c.pets || []).filter((p) => p.status === 'active').sort((x, y) => x.name.localeCompare(y.name));
  const owing = (fees.data || []).reduce((t, f) => t + Number(f.amount), 0);
  const noShowOwed = (fees.data || []).some((f) => f.kind === 'no_show_fee');   // can't book online until paid (103)
  const rw = rwRes.data;
  const again = (t) => openClient(id, t);
  const section = (title, ...kids) => el('section', { class: 'd-box' }, title ? el('h3', {}, calmTitle(title)) : null, ...kids);
  const health = (p) => (Array.isArray(p.pet_health) ? p.pet_health[0] : p.pet_health) || {};

  // ---- top card ----
  const badges = [
    c.blocked_at ? el('button', { class: 'badge-chip blocked', onclick: () => { clientTab = 'details'; drawTab(); } }, '⛔ Blocked from booking online ›') : null,
    rw?.member ? el('span', { class: 'badge-chip vip' }, ico('star'), 'VIP' + (rw.pass_ready ? ' · pass unused' : '')) : null,
    owing > 0 ? el('button', { class: 'badge-chip money', onclick: () => openFees(c.id, name, again) }, '💲 Owes ' + money(owing) + (noShowOwed ? ' · can\'t book online until the no-show fee is paid' : '') + ' ›') : null,
    callBadge(c.id),
    signupBadge(c.id),
    !c.text_consent ? el('span', { class: 'badge-chip quiet' }, '🔕 Texts off') : null,
    c.status !== 'active' ? el('button', { class: 'badge-chip quiet', onclick: () => makeActive(c, null, again) },
      'Inactive' + (c.inactive_reason ? ' · ' + c.inactive_reason : '') + ' · Make active again ›') : null,
  ].filter(Boolean);
  const cancelAll = (pet) => openCancelAll({ client: c, pets, pet }, again);
  const round = (emoji, label, attrs) => el(attrs.href ? 'a' : 'button', { class: 'c-round', ...attrs }, iconFor(emoji), label);
  const top = el('div', { class: 'c-top' },
    el('div', { class: 'c-title' }, el('h2', {}, name), el('div', { class: 'c-top-right' }, closeBtn())),
    el('div', { class: 'c-pets' }, ...pets.map((p) => el('button', { class: 'c-pet-chip', onclick: () => { clientTab = 'pets'; drawTab(); } },
      petIcon(p.species) + ' ' + p.name + (birthdayNear(p, todayInToronto()) ? ' 🎂' : '')))),
    badges.length ? el('div', { class: 'sheet-badges' }, ...badges) : null,
    el('div', { class: 'c-rounds' },
      digits ? round('📞', 'Call', { href: 'tel:' + digits }) : null,
      digits ? round('💬', 'Text', { onclick: () => openTexts({ client_id: c.id, phone: c.phone, name }) }) : null,
      round('📝', 'Note', { onclick: () => openNoteSheet({ client: c, pets }, () => again('notes')) }),
      round('🛍️', 'Sell', { onclick: () => openSell({ id: c.id, name }) }),
      round('＋', 'Book', { class: 'c-round book', onclick: async () => {
        closeDetail(); view = 'list'; remember('view', view); await load();
        $('new-appt').click(); await chooseClient({ id: c.id, first_name: c.first_name, last_name: c.last_name, phone: c.phone });
        $('booking').scrollIntoView({ behavior: 'smooth' });
      } }),
      c.status === 'active' ? round('✖', 'Cancel all', { onclick: () => cancelAll(null) }) : null));

  // ---- Visits ----
  const visitLine = (v) => el('button', { class: 'c-visit', onclick: () => openSheet(v.id) },
    el('span', { class: 'c-visit-when' }, visitWhen.format(new Date(v.starts_at))),
    el('span', { class: 'c-visit-what' }, [...new Set((v.appointment_items || []).map((i) => i.pets?.name).filter(Boolean))].join(', ')
      + ' · ' + (v.appointment_items || []).map((i) => i.description).join(' + ')),
    el('span', { class: 'c-visit-end' },
      ...(v.appointment_staff || []).map((s) => s.staff?.display_name).filter(Boolean).map((n) => el('span', { class: 'dot ' + (n === 'Shauntra' ? 'shauntra' : 'ellice'), title: n })),
      v.status === 'done' ? el('strong', {}, money(v.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0))) : null));
  const visitsTab = () => {
    const [next, ...later] = up.data || [];
    const pastBox = el('div', {}, ...((past.data || []).length ? past.data.map(visitLine) : [el('p', { class: 'muted' }, 'No past visits on file.')]));
    const showAll = (past.data || []).length === 3 ? el('button', { class: 'link c-all', onclick: async (e) => {
      e.target.textContent = 'Loading...';
      const all = await db.from('appointments').select(pick).eq('client_id', id).eq('status', 'done').order('starts_at', { ascending: false }).limit(200);
      pastBox.replaceChildren(...(all.data || []).map(visitLine)); e.target.remove();
    } }, 'Show all past visits') : null;
    const planSlot = el('div', { class: 'rc-slot' });
    const lastAppt = next ? (up.data || [])[up.data.length - 1] : (past.data || [])[0];
    const plan = !later.length && lastAppt && pets.length
      ? section('🗓 Pre-booked schedule',
          el('p', { class: 'muted' }, next ? 'Only one visit booked ahead.' : 'Nothing booked ahead.'),
          el('button', { class: 'd-btn', onclick: () => openPlanYear(lastAppt, pets, planSlot) }, 'Annual schedule from ' + shortDate.format(new Date(lastAppt.starts_at))), planSlot)
      : null;
    return [
      ...(acts.data || []).map((x) => cancelAllDone(x, c, again)),
      next ? el('div', { class: 'c-next' },
        el('div', { class: 'mini-label' }, 'Next visit'),
        el('button', { class: 'c-next-main', onclick: () => openSheet(next.id) },
          el('strong', {}, dateFmt.format(new Date(next.starts_at)) + ' · ' + timeFmt.format(new Date(next.starts_at))),
          el('span', {}, [...new Set(next.appointment_items.map((i) => i.pets?.name).filter(Boolean))].join(', ') + ' · ' + next.appointment_items.map((i) => i.description).join(' + ')),
          el('span', { class: 'who-tags' }, ...next.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
            .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
        el('div', { class: 'c-next-acts' },
          el('button', { class: 'chip', onclick: () => openReschedule(next.id, () => again('visits')) }, '↪ Move'),
          el('button', { class: 'chip', onclick: () => cancelAll(null) }, '✖ Cancel all…'),
          el('button', { class: 'chip', onclick: () => openSheet(next.id) }, 'Open ›')))
        : section(null, el('p', { class: 'line' }, 'Nothing booked ahead.')),
      later.length ? section('📅 Upcoming (' + later.length + ')', ...later.map(visitLine)) : null,
      section('🕘 Past visits', pastBox, showAll),
      plan,
      rw?.member ? section('⭐ VIP', el('p', { class: 'line' }, rw.name + ': ' + rw.kept + ' kept in a row.'
          + (rw.pass_ready ? ' Life-happens pass unused this year.' : ' Life-happens pass used this year.')),
          el('button', { class: 'mini', onclick: async (ev) => {
            ev.target.disabled = true;
            const { error } = await db.rpc('staff_vip_bandanas', { p_on: !rw.bandanas });
            ev.target.textContent = error ? 'Didn\'t save' : (rw.bandanas ? '✓ Bandanas now off for clients' : '✓ Bandanas back on for clients');
          } }, rw.bandanas ? 'Out of bandanas?' : 'Bandanas back in stock?'))
        : rw && rw.kept > 0 ? section(null, el('p', { class: 'line' }, rw.name + ': ' + rw.kept + ' of ' + rw.needed + ' visits kept on time.')) : null,
    ];
  };

  // ---- Pets ----
  const fact = (label, value, cls = '') => el('div', { class: 'fact ' + cls }, el('span', {}, label), el('strong', {}, value || '—'));
  const petsTab = () => (pets.length ? pets : [null]).map((p) => {
    if (!p) return section(null, el('p', { class: 'muted' }, 'No pets on file.'));
    const h = health(p);
    const missing = [!p.weight_lbs && 'weight', !p.breed && 'breed', !(p.birth_date || p.age_note) && 'age', !h.vet_clinic && 'vet',
      ].filter(Boolean);
    const keptSlot = el('div');
    db.from('pet_kept_prices').select('pet_id, kind, price, source').eq('pet_id', p.id).then(({ data }) => keptSlot.replaceChildren(keptPriceBox(p, data || [])));
    return el('section', { class: 'd-box c-pet' },
      el('div', { class: 'c-pet-head' }, el('h3', {}, petIcon(p.species) + ' ' + p.name + (birthdayNear(p, todayInToronto()) ? ' 🎂' : '')),
        el('button', { class: 'chip', onclick: () => editPet(p, () => again('pets')) }, '✏️ Edit')),
      el('div', { class: 'facts' },
        fact('Breed', p.breed, p.breed ? '' : 'missing'), fact('Weight', p.weight_lbs ? p.weight_lbs + ' lb' : '', p.weight_lbs ? '' : 'missing'),
        fact('Age', ageText(p)), fact('Vet', h.vet_clinic, h.vet_clinic ? '' : 'missing'),
        rabiesFact(p, h, () => again('pets'))),
      h.vet_notes ? el('div', { class: 'alert health' }, '⚕ ' + h.vet_notes) : null,
      missing.length ? el('p', { class: 'd-missing' }, 'Ask the owner for: ' + missing.join(', ')) : null,
      el('div', { class: 'c-chips' }, shauntraBox(p), bothBox(p), strictBox(p), usualLevelBox(p)),
      keptSlot,
      summariesBox(p),
      el('div', { class: 'retire-row' },
        el('button', { class: 'chip', onclick: () => cancelAll(p) }, '✖ Cancel all for ' + p.name + '…')));
  });
  const restingPets = (c.pets || []).filter((p) => p.status !== 'active' && !p.merged_into);
  const petsTabAll = () => [...petsTab(), restingPets.length ? section('Inactive pets',
    ...restingPets.map((p) => el('div', { class: 'retire-row' },
      el('span', {}, petIcon(p.species) + ' ' + p.name + ' · ' + (p.status === 'passed_away' ? '🌈 passed away' : 'archived') + ' '),
      el('button', { class: 'mini', onclick: () => makeActive(c, p, again) }, 'Make active again')))) : null];

  // ---- Notes (one list; filter by pet / client / visits) ----
  let noteFilter = 'all';
  const notesTab = () => {
    const list = el('div', { class: 'c-notes' });
    const items = [];
    for (const p of pets) for (const n of p.pet_care_notes || [])
      items.push({ key: 'pet:' + p.id, at: n.created_at, tag: '📌 ' + p.name + (n.kind !== 'groomer_note' ? ' · ' + (NOTE_NAMES[n.kind] || 'Note') : ''), cls: 'pet',
        body: n.body.replace(/^(DaySmart checkboxes: |From DaySmart: )/, '') });
    for (const v of vnotes.data || []) items.push({ key: 'visit', at: v.starts_at, tag: '📝 Visit ' + shortDate.format(new Date(v.starts_at)), cls: 'visit', body: v.notes, open: v.id });
    const clientLines = (c.staff_notes || '').replace(/^From DaySmart:\n/, '').split('\n').map((x) => x.trim()).filter(Boolean);
    const uploadsSlot = el('div');
    const draw = () => {
      const show = (k) => noteFilter === 'all' || noteFilter === k;
      const rows = items.filter((x) => show(x.key)).sort((x, y) => (y.at || '').localeCompare(x.at || ''));
      list.replaceChildren(
        show('client') && clientLines.length ? el('div', { class: 'c-note client' }, el('span', { class: 'c-note-tag' }, '🔒 About ' + (c.first_name || 'the client')),
          ...clientLines.map((l) => el('p', {}, l))) : null,
        ...rows.map((x) => el(x.open ? 'button' : 'div', { class: 'c-note ' + x.cls, ...(x.open ? { onclick: () => openSheet(x.open) } : {}) },
          el('span', { class: 'c-note-tag' }, x.tag + (x.at && x.cls === 'pet' ? ' · ' + shortDate.format(new Date(x.at)) : '')), el('p', {}, x.body))),
        !rows.length && !(show('client') && clientLines.length) ? el('p', { class: 'muted' }, 'No notes here yet.') : null);
      uploadsSlot.hidden = !(noteFilter === 'all' || noteFilter.startsWith('pet:'));
    };
    const filters = [['all', 'All'], ...pets.map((p) => ['pet:' + p.id, petIcon(p.species) + ' ' + p.name]), ['client', '🔒 Client'], ['visit', '📝 Visits']];
    const seg = el('div', { class: 'note-choices' }, ...filters.map(([k, label]) => el('button', { class: 'chip' + (k === noteFilter ? ' on' : ''), onclick: (e) => {
      noteFilter = k; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); draw();
    } }, label)));
    // Photos and rabies proof the client sent (last 4 months).
    if (pets.length) db.from('pet_uploads').select('id, pet_id, kind, path, note, created_at').in('pet_id', pets.map((p) => p.id)).neq('kind', 'profile_photo')
      .gte('created_at', new Date(Date.now() - 120 * 86400000).toISOString()).order('created_at', { ascending: false }).limit(20)
      .then(async ({ data }) => {
        if (!data?.length) return;
        const paths = data.filter((u) => u.path).map((u) => u.path);
        const signed = paths.length ? ((await db.storage.from('pet-uploads').createSignedUrls(paths, 3600)).data || []) : [];
        uploadsSlot.replaceChildren(el('div', { class: 'mini-label' }, 'From the client'), ...data.map((u) => {
          const url = (signed.find((x) => x.path === u.path) || {}).signedUrl;
          return el('div', { class: 'c-note upload' }, el('span', { class: 'c-note-tag' }, (UP_NAMES[u.kind] || 'Upload') + ' · ' + (pets.find((p) => p.id === u.pet_id)?.name || '') + ' · ' + shortDate.format(new Date(u.created_at))),
            u.note ? el('p', {}, u.note) : null,
            url ? el('a', { href: url, target: '_blank', rel: 'noopener' }, (u.path || '').toLowerCase().endsWith('.pdf') ? 'Open the PDF' : el('img', { src: url, alt: 'From the client', class: 'upload-thumb' })) : null);
        }));
      });
    draw();
    return [section(null, el('button', { class: 'd-btn c-add-note', onclick: () => openNoteSheet({ client: c, pets }, () => again('notes')) }, '＋ Add a note'),
      el('p', { class: 'muted' }, 'Private: only staff see notes.'), seg, list, uploadsSlot)];
  };

  // ---- Details ----
  const detailsTab = () => [
    section('Contact', el('div', { class: 'facts' },
      c.call_me ? fact('Goes by', c.call_me) : null,
      fact('Phone', c.phone, c.phone ? '' : 'missing'),
      fact('Text reminders', c.text_consent ? 'On' : c.text_stopped_at ? 'Off (they replied STOP)' : 'Off'),
      prefersCall.has(c.id) ? fact('Best way to reach them', 'Phone call') : null,
      sentBy.has(c.id) ? fact('Sent by', sentBy.get(c.id)) : null,
      helperOff.has(c.id) ? fact('Pawdrey (automated helper)', 'Off: only the two of you reply') : null,
      offersFact(c.id),
      lessonsFact(c.id),
      fact('Address', c.address, c.address ? 'wide' : 'wide missing'),
      fact('Emergency contact', c.alternate_contact, 'wide'),
      c.text_alt_phone ? fact('Also texts', c.text_alt_name + ', ' + c.text_alt_phone + (c.text_alt_on ? '' : ' (replied STOP)')
        + (c.text_alt_access === 'full' ? ' · full access' : ' · texts only'), 'wide') : null,
      fact('Email (for e-Transfers)', c.email, 'wide'),
      (c.pickup_people || []).length ? fact('Saved pickup people', c.pickup_people.map((x) => x.name + ', ' + x.phone).join(' · '), 'wide') : null),
      el('button', { class: 'd-btn c-edit', onclick: () => editClient(c, () => again('details')) }, '✏️ Edit contact details')),
    scheduleProfileSection(c),
    blockSection(c, name, () => again('details')),
    section('Sign-up', signupMissing.has(c.id)
      ? el('div', {}, signupBadge(c.id), el('p', { class: 'muted' }, 'They finish it when they sign in on the client site.'))
      : el('p', { class: 'line' }, '✓ Welcome, details and policies all done.')),
    (changes.data || []).length ? section('📜 Changes made by staff', ...changes.data.map((x) => el('div', { class: 'line-item small' },
      el('span', {}, el('b', {}, (x.pet_id ? (pets.find((p) => p.id === x.pet_id)?.name || 'Pet') + ' · ' : '') + x.field), ' ',
        (x.old_value || '—') + ' → ' + (x.new_value || '—')),
      el('span', { class: 'muted' }, shortDate.format(new Date(x.at)) + (x.staff?.display_name ? ' · ' + x.staff.display_name : ''))))) : null,
  ];

  const TABS = [['visits', 'Visits'], ['pets', 'Pets'], ['notes', 'Notes'], ['details', 'Details']];
  const tabs = el('div', { class: 'c-tabs', role: 'tablist' });
  const body = el('div', { class: 'c-body' });
  function drawTab() {
    tabs.replaceChildren(...TABS.map(([k, label]) => el('button', { role: 'tab', class: 'c-tab' + (k === clientTab ? ' on' : ''), 'aria-selected': String(k === clientTab),
      onclick: () => { clientTab = k; drawTab(); } }, label)));
    const kids = ({ visits: visitsTab, pets: petsTabAll, notes: notesTab, details: detailsTab })[clientTab]();
    body.replaceChildren(...kids.filter(Boolean));
  }
  drawTab();
  box.replaceChildren(el('div', { class: 'detail-card client-page', 'data-id': c.id }, top, tabs, body));
  box.scrollTop = keep && !tab ? keep : 0;
}

// 📨 Past visit summaries for one pet (Ellice, Dec 14: staff need them for reference). Exactly what the client was sent,
// newest first, all of them. Loads when opened so the client page stays quick.
const SUMMARY_LABELS = { coat: 'Coat', skin: 'Skin', ears: 'Ears', eyes: 'Eyes', nails: 'Nails', sanitary: 'Sanitary area', mood: 'How they did' };
function summariesBox(p) {
  const list = el('div', { class: 'c-summaries' }, el('p', { class: 'muted' }, 'Loading...'));
  const box = el('details', { class: 'c-more-inline c-summaries-box' }, el('summary', {}, '📨 Visit summaries sent'), list);
  let loaded = false;
  box.addEventListener('toggle', async () => {
    if (!box.open || loaded) return;
    loaded = true;
    const { data, error } = await db.from('client_reports')
      .select('id, sent_at, created_at, checks, body, recommendations, photo_paths, author:staff ( display_name )')
      .eq('pet_id', p.id).eq('kind', 'report_card').eq('status', 'sent').order('sent_at', { ascending: false });
    if (error) { list.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    if (!(data || []).length) { list.replaceChildren(el('p', { class: 'muted' }, 'None sent yet for ' + p.name + '.')); return; }
    const paths = data.flatMap((r) => r.photo_paths || []);
    const signed = paths.length ? ((await db.storage.from('pet-uploads').createSignedUrls(paths, 3600)).data || []) : [];
    const url = (path) => (signed.find((x) => x.path === path) || {}).signedUrl;
    list.replaceChildren(...data.map((r) => {
      const checks = r.checks || {};
      if (window.CrzyAssess?.isAssessment(checks)) {   // skin and coat assessment (SH-16): same layout the client sees, plus print
        const d = { pet: p.name, species: p.species, date: shortDate.format(new Date(r.sent_at || r.created_at)), by: r.author?.display_name || '',
          checks, note: r.body, homeCare: r.recommendations, photos: (r.photo_paths || []).map(url).filter(Boolean) };
        const doc = el('div', { class: 'as-doc' }); doc.innerHTML = window.CrzyAssess.html(d);
        return el('details', { class: 'c-summary' }, el('summary', {}, '🔬 Assessment · ' + d.date + (d.by ? ' · ' + d.by : '')), doc,
          el('button', { class: 'd-btn', type: 'button', onclick: () => { if (!window.CrzyAssess.print(d)) toast('Allow pop-ups to print.'); } }, '🖨 Print or save as PDF'));
      }
      const keys = Object.keys(SUMMARY_LABELS).concat(Object.keys(checks).filter((k) => !(k in SUMMARY_LABELS)));
      return el('details', { class: 'c-summary' },
        el('summary', {}, shortDate.format(new Date(r.sent_at || r.created_at)) + (r.author?.display_name ? ' · ' + r.author.display_name : '')),
        ...keys.filter((k) => (checks[k] || []).length).map((k) => el('p', { class: 'line' }, el('strong', {}, (SUMMARY_LABELS[k] || k) + ': '), checks[k].join(', '))),
        r.recommendations ? el('p', { class: 'line' }, el('strong', {}, 'At home: '), r.recommendations.split('\n').filter(Boolean).join(' · ')) : null,
        (r.body || '').trim() ? el('p', { class: 'line' }, '“' + r.body.trim() + '”') : null,
        ...(r.photo_paths || []).map((path) => url(path) ? el('img', { class: 'upload-thumb', src: url(path), alt: p.name + ' after the groom' }) : null));
    }));
  });
  return box;
}

// ✏️ Edit contact details (paste-in 94): every change is checked and written down.
function editClient(c, after) {
  const inp = (label, key, attrs = {}) => {
    const i = el('input', attrs); i.value = c[key] || '';
    return { key, i, node: el('label', { class: 'mini-label' }, label, i) };
  };
  const f = [inp('First name', 'first_name', { autocomplete: 'off' }), inp('Last name', 'last_name', { autocomplete: 'off' }),
    inp('Phone', 'phone', { type: 'tel', inputmode: 'tel' }), inp('Address', 'address', { autocomplete: 'off' }),
    inp('Emergency contact (name + phone)', 'alternate_contact', { autocomplete: 'off' }), inp('Email (for e-Transfers)', 'email', { type: 'email' })];
  const texts = el('input', { type: 'checkbox' }); texts.checked = !!c.text_consent;
  const calls = el('input', { type: 'checkbox' }); calls.checked = prefersCall.has(c.id);
  const ref = el('input', { autocomplete: 'off', maxlength: '120' }); ref.value = sentBy.get(c.id) || '';
  const pawdrey = el('input', { type: 'checkbox' }); pawdrey.checked = !helperOff.has(c.id);
  const msg = el('p', { class: 'error' });
  const close = sheet('✏️ ' + ([c.first_name, c.last_name].filter(Boolean).join(' ') || 'Client'),
    ...f.map((x) => x.node),
    el('label', { class: 'mini-label' }, 'Sent by (vet clinic, friend; optional)', ref),
    el('label', { class: 'check' }, texts, ' Text reminders on'),
    c.text_stopped_at && !c.text_consent ? el('p', { class: 'muted' }, 'They replied STOP: only they can turn texts back on (by texting START).') : null,
    el('label', { class: 'check' }, calls, ' Prefers a phone call (optional)'),
    el('p', { class: 'muted' }, 'A reminder for us to call instead of text. Automatic texts like reminders still go out.'),
    el('label', { class: 'check' }, pawdrey, ' Pawdrey can reply to them'),
    el('p', { class: 'muted' }, 'Off: their questions wait for the two of you. Reminders still go out. They can text HUMAN or HELPER to change it too.'),
    el('p', { class: 'muted' }, 'Only staff make these changes; each one is written down with your name.'),
    el('button', { class: 'primary', onclick: async (ev) => {
      const p = {};
      for (const x of f) if ((x.i.value.trim()) !== (c[x.key] || '')) p[x.key] = x.i.value.trim();
      if (texts.checked !== !!c.text_consent) p.text_consent = texts.checked;
      if (calls.checked !== prefersCall.has(c.id)) p.prefers_call = calls.checked;
      if (ref.value.trim() !== (sentBy.get(c.id) || '')) p.referred_by = ref.value.trim();
      const pawChanged = pawdrey.checked === helperOff.has(c.id);
      if (!Object.keys(p).length && !pawChanged) { close(); return; }
      ev.target.disabled = true; msg.textContent = '';
      if (pawChanged) {
        const h = setHelperOff(await db.rpc('staff_helper_off', { p_client: c.id, p_off: !pawdrey.checked }));
        if (h.error || !h.data?.ok) { ev.target.disabled = false; msg.textContent = h.error ? 'Could not save: ' + h.error.message : (h.data?.message || 'That didn\'t save. Try again.'); return; }
        if (!Object.keys(p).length) { close(); toast('Saved ✓'); after?.(); return; }
      }
      const { data, error } = await db.rpc('staff_update_client', { p_client: c.id, p });
      ev.target.disabled = false;
      if (error || !data?.ok) { msg.textContent = error ? 'Could not save: ' + error.message : (data?.message || 'That didn\'t save. Try again.'); return; }
      if ('prefers_call' in p) prefersCall[p.prefers_call ? 'add' : 'delete'](c.id);
      if ('referred_by' in p) { if (p.referred_by) sentBy.set(c.id, p.referred_by); else sentBy.delete(c.id); }
      close(); toast('Saved ✓'); after?.();
    } }, 'Save'), msg);
}
// ✏️ Edit a pet's facts (paste-in 94).
function editPet(p, after) {
  const h = (Array.isArray(p.pet_health) ? p.pet_health[0] : p.pet_health) || {};
  const val = { name: p.name, breed: p.breed, weight_lbs: p.weight_lbs ?? '', birth_date: p.birth_date || '', vet_clinic: h.vet_clinic };
  const field = (label, key, attrs = {}) => { const i = el('input', attrs); i.value = val[key] ?? ''; return { key, i, node: el('label', { class: 'mini-label' }, label, i) }; };
  const f = [field('Name', 'name'), field('Breed', 'breed'), field('Weight (lb)', 'weight_lbs', { type: 'number', step: '0.1', min: '0.5', inputmode: 'decimal' }),
    field('Birthday', 'birth_date', { type: 'date', max: todayInToronto() }), field('Vet clinic', 'vet_clinic')];
  const msg = el('p', { class: 'error' });
  const close = sheet('✏️ ' + petIcon(p.species) + ' ' + p.name, ...f.map((x) => x.node),
    el('p', { class: 'muted' }, 'Each change is written down with your name. Rabies is verified on the pet\'s 💉 Rabies card.'),
    el('button', { class: 'primary', onclick: async (ev) => {
      const out = {};
      for (const x of f) if (String(x.i.value).trim() !== String(val[x.key] ?? '')) out[x.key] = String(x.i.value).trim();
      if (!Object.keys(out).length) { close(); return; }
      ev.target.disabled = true; msg.textContent = '';
      const { data, error } = await db.rpc('staff_update_pet', { p_pet: p.id, p: out });
      ev.target.disabled = false;
      if (error || !data?.ok) { msg.textContent = error ? 'Could not save: ' + error.message : (data?.message || 'That didn\'t save. Try again.'); return; }
      close(); toast('Saved ✓'); after?.();
    } }, 'Save'), msg);
}

// 📝 One "Add a note" with three clear places it can go. Nothing here is ever sent to the client.
function openNoteSheet({ client, pets = [], appt = null }, after) {
  const text = el('textarea', { rows: '3', placeholder: 'Type the note' });
  const choices = [
    ...(appt ? [{ key: 'visit', label: '📝 This visit only' }] : []),
    ...pets.map((p) => ({ key: 'pet:' + p.id, label: '📌 Always for ' + p.name })),
    { key: 'client', label: '🔒 About ' + (client.first_name || 'the client') },
  ];
  let pick = choices[0].key;
  const seg = el('div', { class: 'note-choices' }, ...choices.map((c) => el('button', { class: 'chip' + (c.key === pick ? ' on' : ''), onclick: (e) => {
    pick = c.key; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget);
  } }, c.label)));
  const msg = el('p', { class: 'error' });
  const stamp = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, month: 'short', day: 'numeric', year: 'numeric' }).format(new Date()) + ' (' + me.display_name + '): ';
  const close = sheet('📝 Add a note', el('p', { class: 'line' }, 'Private: only staff see notes. Where should it go?'), seg, text,
    el('button', { class: 'primary', onclick: async () => {
      const body = text.value.trim();
      if (!body) { msg.textContent = 'Type the note first.'; return; }
      let error = null;
      if (pick === 'visit') {
        ({ error } = await db.rpc('set_appointment_notes', { p_appointment: appt.id, p_notes: [appt.notes, body].filter(Boolean).join(' · ') }));
      } else if (pick.startsWith('pet:')) {
        ({ error } = await db.from('pet_care_notes').insert({ pet_id: pick.slice(4), kind: 'groomer_note', body: stamp + body, author_id: me.id, appointment_id: appt?.id || null }));
      } else {
        const cur = (await db.from('clients').select('staff_notes').eq('id', client.id).single()).data?.staff_notes || '';
        ({ error } = await db.from('clients').update({ staff_notes: (cur ? cur + '\n' : '') + stamp + body }).eq('id', client.id));
      }
      if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
      close(); toast('Note saved'); after?.();
    } }, 'Save note'), msg);
}

// ---------- Visit times from steps you already take (paste-in 90) ----------
// 🔔 Here when the doorbell rings (arrival; starts the clock), 🐾 Ready when the pet is ready
// (offers the "ready for pickup" text), picked up = cash out on the day (done in the database).
const dayOf = (iso) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(iso));
const canTrack = (a) => a.appointment_staff.some((s) => s.staff_id === me.id || me.can_track_others);
async function visitStep(a, step) {
  const { error } = await db.rpc('staff_visit_step', { p_appointment: a.id, p_step: step });
  if (error && /RABIES:/.test(error.message)) { rabiesStop(a); return false; }
  if (error) { toast('Could not save: ' + error.message); return false; }
  return true;
}
async function readyNow(a) {
  if (!a.ready_at && canTrack(a) && !(await visitStep(a, 'ready'))) return;
  if ((a.clients?.phone || '').replace(/\D/g, '')) await sendTemplate(a, 'ready');
}
// Late pickup (Dec 19): the pickup time comes from the ready text. Amber once it has passed (red stays for emergencies).
function pickupChip(a) {
  if (!a.pickup_due_at || a.picked_up_at || a.status !== 'booked') return null;
  const late = minutesBetween(a.pickup_due_at, new Date());
  return late >= 1 ? el('span', { class: 'pickup-chip late' }, '⏰ Late pickup · ' + late + ' min')
                   : el('span', { class: 'pickup-chip' }, '⏰ Pickup by ' + timeFmt.format(new Date(a.pickup_due_at)));
}
function lateText(a) {
  const m = minutesBetween(a.starts_at, a.arrived_at);
  return m >= 5 ? ' (' + m + ' min after booked)' : m <= -10 ? ' (' + -m + ' min early)' : '';
}
// 🐾 Ready (Dec 19, Option C): one question, roughly when did you start? Saves start + ready together,
// then offers the ready text as before. The rabies stop happens here now (it used to be on 🔔 Here).
function readyAsk(a, after) {
  const now = new Date();
  const booked = new Date(a.starts_at);
  const at = (mins) => new Date(booked.getTime() + mins * 60000);
  const picks = [[0, 'On time (' + timeFmt.format(booked) + ')'], [15, '15 min late'], [30, '30 min late']].filter(([m]) => at(m) < now);
  let chosen = picks.length ? at(0) : null;
  const other = el('input', { type: 'time', step: 300, value: hhmm(picks.length ? a.starts_at : new Date(now.getTime() - 5 * 60000).toISOString()) });
  const otherBox = el('label', { class: 'mini-label', hidden: !!picks.length }, 'Started at', other);
  const why = el('input', { type: 'text', maxlength: '300', placeholder: 'Optional, e.g. client late, finished another pet, cleanup break' });
  const msg = el('p', { class: 'error' });
  const seg = el('div', { class: 'note-choices' });
  const choose = (btn, when) => {
    for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    chosen = when; otherBox.hidden = when !== null;
  };
  seg.append(...picks.map(([m, label], n) => el('button', { type: 'button', class: 'chip' + (n === 0 ? ' on' : ''), onclick: (e) => choose(e.currentTarget, at(m)) }, label)),
    el('button', { type: 'button', class: 'chip' + (picks.length ? '' : ' on'), onclick: (e) => choose(e.currentTarget, null) }, 'Pick a time'));
  const hasPhone = !!(a.clients?.phone || '').replace(/\D/g, '');
  let close;
  const save = async (e) => {
    msg.textContent = '';
    const started = chosen || (other.value ? new Date(atTime(a.starts_at, other.value)) : null);
    if (!started) { msg.textContent = 'Pick when you started.'; return; }
    if (started >= new Date()) { msg.textContent = 'The start has to be before now.'; return; }
    const btn = e.currentTarget;  // gone after an await, so keep it
    btn.disabled = true;
    const { error } = await db.rpc('staff_ready_start', { p_appointment: a.id, p_started: started.toISOString(), p_reason: why.value });
    btn.disabled = false;
    if (error && /RABIES:/.test(error.message)) { close(); rabiesStop(a, () => readyAsk(a, after)); return; }
    if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
    close();
    if (hasPhone) await sendTemplate(a, 'ready');
    after?.();
  };
  close = sheet('🐾 Ready',
    el('p', { class: 'line' }, 'Roughly when did you start?'), seg, otherBox,
    el('label', { class: 'mini-label' }, 'Reason (optional)', why),
    el('button', { class: 'primary', onclick: save }, hasPhone ? 'Save and text owner' : 'Save'), msg,
    el('p', { class: 'muted' }, 'You can fix the start later in ⏱ Times.'));
}
function stepsBox(a, after) {
  if (!canTrack(a) || !['booked', 'done'].includes(a.status)) return null;
  const today = todayInToronto();
  const d = dayOf(a.starts_at);
  const t = (iso) => timeFmt.format(new Date(iso));
  const booked = minutesBetween(a.starts_at, a.ends_at);
  const box = el('div', { class: 'actions steps' });
  if (!a.arrived_at && !a.ready_at) {
    if (d > today) return null;
    // Dec 19 (Ellice, Option C): no start tap. Ready asks roughly when you started.
    if (d === today) box.append(
      el('span', { class: 'clock' }, 'Booked ' + t(a.starts_at)),
      el('button', { class: 'big finish ready-ask', onclick: () => readyAsk(a, after) }, ico('ready'), 'Ready'));
    if (d < today || new Date(a.ends_at) < new Date()) {
      box.append(
        el('button', { class: 'secondary times-ok', onclick: async () => {
          const { error } = await db.rpc('staff_fix_visit_times', { p_appointment: a.id, p_arrived: a.starts_at, p_ready: a.ends_at, p_picked_up: null });
          if (error) toast('Could not save: ' + error.message); else after();
        } }, '✓ Booked times were right'),
        el('button', { class: 'link', onclick: () => openDetail(a.id) }, '⏱ Fix times'));
    }
  } else if (!a.ready_at) {
    box.append(
      el('span', { class: 'clock' }, 'Started ' + t(a.arrived_at) + lateText(a) + ' · ' + minutesBetween(a.arrived_at, new Date()) + ' min so far'),
      el('button', { class: 'big finish', onclick: async () => { await readyNow(a); after(); } }, ico('ready'), 'Ready'),
      el('button', { class: 'link', onclick: async () => { if (await ask('Undo the start?')) { if (await visitStep(a, 'undo_here')) after(); } } }, 'Undo'));
  } else {
    box.append(
      el('span', { class: 'clock' }, '🐾 Ready ' + t(a.ready_at)
        + (a.arrived_at ? ' · started ' + t(a.arrived_at) + (a.start_reason ? ' (' + a.start_reason + ')' : '') + ' · ' + minutesBetween(a.arrived_at, a.ready_at) + ' min (booked ' + booked + ')' : '')
        + (a.picked_up_at ? ' · 👋 picked up ' + t(a.picked_up_at) : '')),
      pickupChip(a) || '',
      a.status === 'booked' ? el('button', { class: 'big cashout', onclick: () => { openCloseFor = a.id; openDetail(a.id); } }, ico('cashout'), 'Cash out') : '',
      el('button', { class: 'link', onclick: async () => { if (await ask('Undo 🐾 Ready?')) { if (await visitStep(a, 'undo_ready')) after(); } } }, 'Undo'));
  }
  return box;
}
// 🤝 Helped: on someone else's visit (Ellice doing nails for Shauntra's dog, Shauntra helping Ellice).
// One tap starts the helper clock, one tap stops it. Ellice can also record Shauntra's help.
function helpChips(a, after) {
  if (!['booked', 'done'].includes(a.status)) return null;
  const today = dayOf(a.starts_at) === todayInToronto();
  const onVisit = new Set(a.appointment_staff.map((s) => s.staff_id));
  const help = a.visit_help || [];
  const chips = [];
  for (const m of teamList.filter((m) => !onVisit.has(m.id) && (m.id === me.id || me.can_track_others))) {
    const mine = help.filter((h) => h.staff_id === m.id);
    if (!today && !mine.length) continue;
    const open = mine.find((h) => !h.ended_at);
    const mins = mine.filter((h) => h.ended_at).reduce((n, h) => n + minutesBetween(h.started_at, h.ended_at), 0);
    const who = m.id === me.id ? 'I' : m.display_name;
    const label = open ? (m.id === me.id ? 'Helping' : who + ' helping') + ' · ' + minutesBetween(open.started_at, new Date()) + ' min · tap when done'
      : who + ' helped' + (mins ? ' · ' + mins + ' min' : '');
    const chip = el('button', { class: 'help-chip ' + (m.display_name === 'Shauntra' ? 'shauntra' : 'ellice') + (open ? ' on' : ''),
      onclick: async () => {
        const { error } = await db.rpc('staff_help', { p_appointment: a.id, p_on: !open, p_staff: m.id });
        if (error) { toast('Could not save: ' + error.message); return; }
        if (open && Date.now() - new Date(open.started_at) < 60000) toast('Tapped by mistake: nothing saved.');
        after();
      } }, open ? null : ico('helped'), label);
    chip.disabled = !today;   // other days: only removing is possible
    chips.push(chip);
    if (mine.length) chips.push(el('button', { class: 'link', onclick: async () => {
      if (!await ask('Remove ' + (m.id === me.id ? 'your' : m.display_name + '\'s') + ' helped time on this visit?')) return;
      const { error } = await db.rpc('staff_help_remove', { p_appointment: a.id, p_staff: m.id });
      if (error) toast('Could not remove: ' + error.message); else after();
    } }, '✕ remove'));
  }
  return chips.length ? el('div', { class: 'help-row' }, ...chips) : null;
}

// ---------- New estimate: the client OKs any increase before we go ahead ----------
function estimateAlert(a, est) {
  const box = el('div', { class: 'alert estimate' });
  const last = est.last;
  if (last?.status === 'pending' && !est.needs_ok) {
    box.append(el('strong', {}, '⏳ Waiting for the client to OK the new estimate'), el('div', {}, money(last.new_total) + ' + HST: ' + last.reason));
  } else if (last?.status === 'pending') {
    box.append(el('strong', {}, '⏳ Waiting for the client to OK ' + money(last.new_total) + ' + HST'),
      el('div', {}, 'The total is now ' + money(est.total) + ', so ask again with the new amount.'));
  } else if (last?.status === 'declined' && !est.needs_ok) {
    box.append(el('strong', {}, '📞 The client said NO to ' + money(last.new_total) + '. Call them to talk it through.'));
    return box;
  } else {
    box.append(el('strong', {}, '⚠️ New estimate not OK\'d yet'),
      el('div', {}, 'Now ' + money(est.total) + ' + HST. The client agreed to ' + money(est.agreed) + '. Please get their OK before going ahead.'));
  }
  if (!est.needs_ok) return box;
  const reason = el('input', { placeholder: 'Reason the client will see (e.g. matting behind the ears)', maxlength: 200 });
  const msg = el('p', { class: 'error' });
  const go = (how) => async (ev) => {
    msg.textContent = '';
    if (!reason.value.trim()) { msg.textContent = 'Add a short reason first.'; reason.focus(); return; }
    ev.target.disabled = true;
    const { error } = await db.rpc('staff_estimate_ok', { p_appt: a.id, p_how: how, p_reason: reason.value });
    if (error) { msg.textContent = error.message; ev.target.disabled = false; return; }
    openDetail(a.id);
  };
  box.append(reason, el('div', { class: 'small-actions' },
    el('button', { class: 'mini', onclick: go('text') }, '📱 Text them for OK'),
    el('button', { class: 'mini', onclick: go('in_person') }, '✓ OK\'d in person'),
    el('button', { class: 'mini', onclick: go('phone') }, '✓ OK\'d by phone')), msg);
  return box;
}

// ---------- Pets who need both Shauntra and Ellice (e.g. some cats for nail trims) ----------
function bothBox(p) {
  const box = el('div', { class: 'both-line' });
  const draw = () => box.replaceChildren(...[
    p.needs_both_groomers ? el('strong', { class: 'both-badge' }, '👭 Needs both Shauntra and Ellice') : null,
    el('button', { class: 'mini', onclick: async (ev) => {
      ev.target.disabled = true;
      const { error } = await db.from('pets').update({ needs_both_groomers: !p.needs_both_groomers }).eq('id', p.id);
      if (error) { ev.target.textContent = 'Didn\'t save'; return; }
      p.needs_both_groomers = !p.needs_both_groomers; draw();
    } }, p.needs_both_groomers ? 'Only one groomer needed' : '👭 Needs both of us?')].filter(Boolean));
  draw();
  return box;
}

// ---------- Easy dog for Shauntra (Dec 10): one colour chip, tap to change ----------
// Grey 🐾 Auto = the strict automatic rule. Red 🐾 Shauntra ✓ = OK even with a note (20 lb, easy service,
// on schedule still apply). Purple 🐾 Ellice only = never offered to Shauntra.
const SHAUNTRA_CHIP = {
  auto: { label: '🐾 Auto', next: 'yes', value: null, tip: 'Automatic: Shauntra only gets small, easy, on-schedule dogs with no notes. Tap to change.' },
  yes: { label: '🐾 Shauntra ✓', next: 'no', value: true, tip: 'Shauntra can take this dog, even with a note. Tap to change.' },
  no: { label: '🐾 Ellice only', next: 'auto', value: false, tip: 'Always with Ellice. Tap to change.' },
};
// "Strictly on schedule" (Ellice, Dec 18): complex coats and behaviour cases get no extra week before Catch-up pricing.
function strictBox(p) {
  const chip = el('button', { class: 'who-chip' });
  const draw = (on) => {
    chip.className = 'who-chip ' + (on ? 'who-no' : 'who-auto'); chip.dataset.on = on ? '1' : '';
    chip.textContent = on ? 'Strictly on schedule' : 'One week of leeway';
    chip.title = on ? 'No extra week: Catch-up pricing starts the day after this pet\'s schedule. Tap to give the usual week of leeway.'
      : 'Catch-up pricing starts one week past this pet\'s schedule. Tap if this pet has to stay strictly on schedule (complex coat, behaviour).';
    chip.setAttribute('aria-label', chip.title);
  };
  chip.addEventListener('click', async () => {
    const next = !chip.dataset.on;
    chip.disabled = true;
    const { error } = await db.from('pets').update({ strict_schedule: next }).eq('id', p.id);
    chip.disabled = false;
    if (error) { chip.textContent = 'Didn\'t save, tap again'; return; }
    draw(next);
  });
  // Read separately, so the page still opens on a database that doesn't have this setting yet.
  db.from('pets').select('strict_schedule').eq('id', p.id).single().then(({ data, error }) => {
    if (error) { chip.remove(); return; }
    draw(data.strict_schedule === true);
  });
  return el('div', { class: 'both-line' }, chip);
}
// Usual handling level (Ellice, Dec 21): saved once on the pet, filled into every new booking.
function usualLevelBox(p) {
  const chip = el('button', { class: 'who-chip who-auto' });
  let cur = { level: 0, note: '' };
  const draw = () => {
    chip.className = 'who-chip ' + (cur.level ? 'who-no' : 'who-auto');
    chip.textContent = cur.level ? 'Usual: ' + LEVEL_NAMES[cur.level] : 'Usual handling: none';
    chip.title = (cur.note ? cur.note + '. ' : '') + 'Fills in on every new booking; staff can still change it per visit. Tap to change.';
    chip.setAttribute('aria-label', chip.title);
  };
  chip.addEventListener('click', () => {
    const level = segPick([[0, 'None'], [1, 'Level 1 +$25'], [2, 'Level 2 +$50'], [3, 'Level 3 +$75']], cur.level);
    const note = el('input', { maxlength: '120', placeholder: 'Why (optional), e.g. can\'t stand alone' }); note.value = cur.note;
    const msg = el('p', { class: 'error' });
    const close = sheet('Usual handling level · ' + p.name, level.node, el('p', { class: 'line level-help' }, LEVEL_HELP), note,
      el('p', { class: 'muted' }, 'Fills in on every new booking for ' + p.name + '. You can still change it for a visit or at checkout.'),
      el('button', { class: 'primary', onclick: async (ev) => {
        ev.target.disabled = true; msg.textContent = '';
        const next = { usual_level: Number(level.value), usual_level_note: note.value.trim() || null };
        const { error } = await db.from('pets').update(next).eq('id', p.id);
        ev.target.disabled = false;
        if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
        cur = { level: next.usual_level, note: next.usual_level_note || '' }; draw(); close(); toast('Saved ✓');
      } }, 'Save'), msg);
  });
  // Read separately, so the page still opens on a database that doesn't have this setting yet.
  db.from('pets').select('usual_level, usual_level_note').eq('id', p.id).single().then(({ data, error }) => {
    if (error) { chip.remove(); return; }
    cur = { level: data.usual_level || 0, note: data.usual_level_note || '' }; draw();
  });
  return el('div', { class: 'both-line' }, chip);
}
function shauntraBox(p) {
  if (p.species !== 'dog') return null;
  const chip = el('button', { class: 'who-chip' });
  const draw = (v) => {
    chip.className = 'who-chip who-' + v; chip.textContent = SHAUNTRA_CHIP[v].label;
    chip.title = SHAUNTRA_CHIP[v].tip; chip.setAttribute('aria-label', SHAUNTRA_CHIP[v].tip); chip.dataset.v = v;
  };
  chip.addEventListener('click', async () => {
    const next = SHAUNTRA_CHIP[chip.dataset.v].next;
    chip.disabled = true;
    const { error } = await db.from('pets').update({ shauntra_ok: SHAUNTRA_CHIP[next].value }).eq('id', p.id);
    chip.disabled = false;
    if (error) { chip.textContent = 'Didn\'t save, tap again'; return; }
    draw(next);
  });
  // Read separately, so the visit still opens even if this setting can't be read.
  db.from('pets').select('shauntra_ok').eq('id', p.id).single().then(({ data, error }) => {
    if (error) { chip.remove(); return; }
    draw(data.shauntra_ok === true ? 'yes' : data.shauntra_ok === false ? 'no' : 'auto');
  });
  return el('div', { class: 'both-line' }, chip);
}

// ---------- ✖ Cancel all (SH-9, Ellice Dec 17): one action, a reason, then cancel only / + pet / + whole household ----------
// Fees follow the normal cancel rule visit by visit and go on file (never chased). Passed away = never a fee. No texts while it runs.
// Nothing is deleted; Undo (30 days) and "Make active again" put things back. Replaces the old Moved away / Passed away / Rehomed buttons.
const CANCEL_REASONS = [['passed_away', '🌈 Passed away'], ['rehomed', 'Rehomed'], ['moved_away', 'Moved away'], ['not_coming_back', 'Not coming back'],
  ['taking_a_break', 'Taking a break'], ['not_happy', 'Not happy with the service'], ['other', 'Other']];
const cancelReasonLabel = (k) => (CANCEL_REASONS.find((r) => r[0] === k) || [k, k])[1].replace('🌈 ', '');
function openCancelAll({ client, pets, pet }, after) {
  const who = [client.first_name, client.last_name].filter(Boolean).join(' ') || 'this client';
  let reason = null, petId = pet?.id || '', choice = null;
  const detail = el('input', { placeholder: 'More detail (optional; needed for Other)', maxlength: '300' });
  const reasons = el('div', { class: 'seg seg-wrap' });
  const petSel = el('select', {}, el('option', { value: '' }, 'Whole household'), ...(pets || []).map((p) => el('option', { value: p.id }, p.name)));
  petSel.value = petId;
  const choices = el('div', { class: 'ca-choices' });
  const list = el('div', { class: 'ca-list' });
  const summary = el('p', { class: 'line' });
  const charge = el('input', { type: 'checkbox', checked: true });
  const chargeRow = el('label', { class: 'check-row', hidden: true }, charge, ' Put the fee on file (never chased; sorted out if they come back)');
  const msg = el('p', { class: 'error' });
  const go = el('button', { class: 'big start', disabled: true }, 'Cancel all');
  let preview = null;
  const petName = () => (pets || []).find((p) => p.id === petId)?.name;
  const drawReasons = () => reasons.replaceChildren(...CANCEL_REASONS.map(([k, t]) => el('button', { class: k === reason ? 'on' : '', onclick: () => {
    reason = k;
    choice = ['passed_away', 'rehomed'].includes(k) ? 'pet' : ['moved_away', 'not_coming_back', 'not_happy'].includes(k) ? 'client' : 'visits';
    if (choice === 'pet' && !petId && (pets || []).length === 1) { petId = pets[0].id; petSel.value = petId; }
    drawReasons(); drawChoices(); refresh();
  } }, t)));
  const drawChoices = () => {
    const opt = (k, text, off) => el('label', { class: 'check-row' + (off ? ' muted' : '') },
      el('input', { type: 'radio', name: 'ca-choice', checked: choice === k, disabled: !!off, onchange: () => { choice = k; refresh(); } }), ' ' + text);
    const n = petName();
    choices.replaceChildren(
      opt('visits', 'Cancel the visits only'),
      opt('pet', n ? 'Cancel + mark ' + n + (reason === 'passed_away' ? ' passed away' : ' archived') : 'Cancel + mark a pet passed away or archived (pick the pet above)', !n),
      opt('client', 'Cancel + make ' + who + ' inactive (all their pets archived)'));
  };
  const refresh = async () => {
    msg.textContent = ''; go.disabled = true;
    if (choice === 'pet' && !petId) { choice = 'visits'; drawChoices(); }
    if (!reason) { list.replaceChildren(el('p', { class: 'muted' }, 'Pick a reason first.')); summary.textContent = ''; return; }
    list.replaceChildren(el('p', { class: 'muted' }, 'Loading the visits...'));
    const { data, error } = await db.rpc('staff_cancel_all_preview', { p_client: client.id, p_pet: choice === 'client' ? null : (petId || null), p_reason: reason });
    if (error) { list.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    preview = data;
    list.replaceChildren(...(data.visits.length ? data.visits.map((v) => el('label', { class: 'check-row ca-visit' },
      el('input', { type: 'checkbox', checked: true, 'data-id': v.id, onchange: drawSummary }),
      ' ' + v.when + ' · ' + v.pets + (v.shared ? ' (only ' + petName() + ' comes off; the visit stays)' : '')
        + (v.status === 'requested' ? ' · request' : '') + (Number(v.fee) > 0 ? ' · fee ' + money(v.fee) : ''))) : [el('p', { class: 'muted' }, 'No upcoming visits.')]));
    drawSummary();
  };
  const ticked = () => [...list.querySelectorAll('input[type=checkbox]:checked')].map((x) => x.dataset.id);
  const drawSummary = () => {
    if (!preview) return;
    const ids = ticked();
    const fee = preview.visits.filter((v) => ids.includes(v.id)).reduce((t, v) => t + Number(v.fee), 0);
    chargeRow.hidden = !(fee > 0);
    const n = petName();
    summary.textContent = 'Cancels ' + ids.length + ' visit' + (ids.length === 1 ? '' : 's')
      + (choice === 'pet' && n ? ' and marks ' + n + (reason === 'passed_away' ? ' passed away' : ' archived') : '')
      + (choice === 'client' ? ' and makes ' + who + ' inactive' : '')
      + '. Fee: ' + (fee > 0 ? money(fee) + (charge.checked ? ' on file' : ' (not charged, kept as waived)') : 'none') + '. No texts go out.'
      + (ids.length ? ' DaySmart is still the live calendar: cancel these there too.' : '')
      + (reason === 'passed_away' ? ' A "card and flowers" to-do is added.' : '');
    go.textContent = 'Yes, cancel ' + ids.length + ' visit' + (ids.length === 1 ? '' : 's') + (choice === 'visits' ? '' : ' + mark ' + (choice === 'pet' ? 'pet' : 'inactive'));
    go.disabled = !reason || (reason === 'other' && !detail.value.trim()) || (choice === 'visits' && !ids.length);
  };
  charge.addEventListener('change', drawSummary);
  detail.addEventListener('input', drawSummary);
  petSel.addEventListener('change', () => {
    petId = petSel.value;
    if (!petId && choice === 'pet') choice = 'visits';
    if (petId && choice === 'visits' && ['passed_away', 'rehomed'].includes(reason)) choice = 'pet';
    drawChoices(); refresh();
  });
  let close = () => {};
  go.addEventListener('click', async () => {
    go.disabled = true; msg.textContent = '';
    const body = { client: client.id, scope: choice, reason, detail: detail.value.trim(), visits: ticked(), charge: charge.checked };
    if (choice !== 'client' && petId) body.pet = petId;
    if (choice === 'pet') body.pet_status = reason === 'passed_away' ? 'passed_away' : 'archived';
    if (choice === 'client' && petId && reason === 'passed_away') { body.pet = petId; body.pet_status = 'passed_away'; }
    const { data, error } = await db.rpc('staff_cancel_all', { p: body });
    if (error) { msg.textContent = 'Didn\'t save: ' + error.message; go.disabled = false; return; }
    close();
    toast('✓ ' + data.cancelled + ' visit' + (data.cancelled === 1 ? '' : 's') + ' cancelled');
    const { data: act } = await db.from('cancel_all_actions').select('id, created_at, reason, reason_detail, scope, visits, fees_total, by_client, pet_id, undone_at').eq('id', data.action).single();
    if (after) after('visits');   // the client page shows it at the top of Visits, with Undo
    else { load(); if (act) sheet('✓ Done', cancelAllDone(act, client, null)); }
  });
  close = sheet('✖ Cancel all for ' + who,
    el('p', { class: 'mini-label' }, '1. Why?'), reasons, detail,
    el('p', { class: 'mini-label' }, '2. For'), petSel,
    el('p', { class: 'mini-label' }, '3. Then'), choices,
    el('p', { class: 'mini-label' }, '4. Visits (untick any to keep)'), list,
    chargeRow, summary, msg, go);
  drawReasons(); drawChoices(); refresh();
}

// A recent cancel all: what it did, Undo (30 days), and the goodbye text (staff tap; off until Ellice OKs the wording).
function cancelAllDone(x, client, after) {
  const box = el('section', { class: 'd-box ca-done' });
  const n = (x.visits || []).length;
  const when = shortDate.format(new Date(x.created_at));
  const undo = el('button', { class: 'chip', onclick: async () => {
    if (!await ask('Undo this cancel all? Visits come back if their time is still free, and statuses go back.')) return;
    undo.disabled = true;
    const { data, error } = await db.rpc('staff_cancel_all_undo', { p_action: x.id });
    if (error) { tell('Didn\'t undo: ' + error.message); undo.disabled = false; return; }
    tell('✓ Undone. ' + data.restored + ' visit' + (data.restored === 1 ? '' : 's') + ' back.'
      + ((data.not_restored || []).length ? '\nNot put back: ' + data.not_restored.join('; ') + '. Book those again by hand.' : ''));
    if (after) after('visits'); else load();
    box.remove();
  } }, '↩ Undo');
  const textSlot = el('div');
  const textBtn = el('button', { class: 'chip', onclick: async () => {
    const { data, error } = await db.rpc('staff_goodbye_text', { p_action: x.id, p_send: false });
    if (error) { textSlot.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    textSlot.replaceChildren(el('p', { class: 'text-preview' }, data.body),
      data.sent ? el('p', { class: 'muted' }, '✓ Already sent.')
      : !data.on ? el('p', { class: 'muted' }, 'Goodbye texts are off until Ellice OKs the wording.')
      : el('div', { class: 'rc-buttons' },
          el('button', { class: 'd-btn', onclick: async (e) => {
            e.target.disabled = true;
            const r = await db.rpc('staff_goodbye_text', { p_action: x.id, p_send: true });
            textSlot.replaceChildren(el('p', { class: r.error ? 'error' : 'muted' }, r.error ? r.error.message : '✓ Sent.'));
          } }, 'Send'),
          el('button', { class: 'mini', onclick: () => textSlot.replaceChildren() }, 'Skip')));
  } }, '💬 Goodbye text…');
  box.append(el('p', { class: 'line' }, '✖ Cancelled all on ' + when + (x.by_client ? ' (by the client online)' : '') + ': '
      + cancelReasonLabel(x.reason) + (x.reason_detail ? ' ("' + x.reason_detail + '")' : '') + ' · ' + n + ' visit' + (n === 1 ? '' : 's')
      + (Number(x.fees_total) > 0 ? ' · fee on file ' + money(x.fees_total) : '')
      + (x.scope === 'client' ? ' · household inactive' : '')),
    el('div', { class: 'c-next-acts' }, undo, textBtn), textSlot);
  return box;
}

async function makeActive(client, pet, after) {
  const who = pet ? pet.name : [client.first_name, client.last_name].filter(Boolean).join(' ');
  if (!await ask('Make ' + who + ' active again?' + (pet ? '' : ' Their pets stay as they are; bring each pet back from the Pets tab.'))) return;
  const { error } = await db.rpc('staff_make_active', { p_client: client.id, p_pet: pet ? pet.id : null });
  if (error) { tell('Didn\'t save: ' + error.message); return; }
  toast('✓ ' + who + ' is active again');
  if (after) after(pet ? 'pets' : null);
}

// ---------- VIP: what's due for each pet today ----------
function vipAlert(a, rw, pets, withStock = true) {
  // One line per perk due today, its button(s) on the right (calm screens, Dec 18).
  const box = el('section', { class: 'd-box d-vip' },
    el('h3', {}, 'VIP to do today', el('small', {}, rw.kept + ' kept in a row')));
  const here = new Set(pets.map((p) => p.id));
  const many = pets.length > 1;
  const give = (p, kind, label) => el('button', { class: 'mini', onclick: async (ev) => {
    ev.target.disabled = true;
    const { error } = await db.rpc('staff_vip_given', { p_pet: p.id, p_kind: kind, p_appt: a.id });
    ev.target.textContent = error ? 'Didn\'t save' : '✓ ' + label;
  } }, label);
  const row = (p, text, ...btns) => el('div', { class: 'vip-line' }, el('span', {}, (many ? p.name + ': ' : '') + text), el('span', { class: 'vip-btns' }, ...btns));
  for (const p of (rw.pets || []).filter((x) => here.has(x.id))) {
    if (p.gift_due) box.append(row(p, 'Yearly gift (their choice)',
      rw.bandanas ? give(p, 'gift_bandana', 'Bandana given') : null, give(p, 'gift_balm', 'Paw balm given')));
    if (p.report_due) box.append(row(p, 'Yearly skin & coat report', give(p, 'coat_report', 'Report given')));
    // Birthday month: a birthday photo + birthday bandana at this visit (Ellice, Dec 6). Send the photo with the visit summary.
    if (p.birth_date && !p.birthday_done && Number(p.birth_date.slice(5, 7)) === new Date(a.starts_at).getMonth() + 1)
      box.append(row(p, 'Birthday month: birthday photo + birthday bandana', give(p, 'birthday', 'Done')));
  }
  if (withStock) box.append(el('button', { class: 'mini', onclick: async (ev) => {
    ev.target.disabled = true;
    const { error } = await db.rpc('staff_vip_bandanas', { p_on: !rw.bandanas });
    ev.target.textContent = error ? 'Didn\'t save' : (rw.bandanas ? '✓ Bandanas now off for clients' : '✓ Bandanas back on for clients');
  } }, rw.bandanas ? 'Out of bandanas?' : 'Bandanas back in stock?'));
  return box;
}

// ---------- Plan the year: same groomer, same weekday and time, every few weeks ----------
const localInput = (iso) => {
  const d = new Date(iso); const pad = (n) => String(n).padStart(2, '0');
  return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + 'T' + pad(d.getHours()) + ':' + pad(d.getMinutes());
};
async function openPlanYear(a, pets, slot) {
  if (slot.childElementCount) { slot.replaceChildren(); return; }
  // Pets on this visit start ticked (two dogs groomed together are planned together, back to back).
  const onVisit = new Map(a.appointment_items.filter((i) => i.pet_id).map((i) => [i.pet_id, i.service_id]));
  if (!onVisit.size && pets[0]) onVisit.set(pets[0].id, null);
  const [{ data: svcs }, { data: pref }] = await Promise.all([
    db.from('services').select('id, name, species, category, program_family, planned_minutes').eq('active', true)
      .in('category', ['groom', 'bath_tidy', 'nails', 'program']).order('sort_order'),
    db.from('client_preferences').select('how_often').eq('client_id', a.client_id).maybeSingle()]);
  const rows = pets.map((pet) => {
    const tick = el('input', { type: 'checkbox' }); tick.checked = onVisit.has(pet.id);
    const svcSel = el('select', {}, ...(svcs || []).filter((x) => x.species === 'any' || x.species === pet.species)
      .map((x) => el('option', { value: x.id }, x.name)));
    const had = onVisit.get(pet.id);
    if (had && [...svcSel.options].some((o) => o.value === had)) svcSel.value = had;
    return { pet, tick, svcSel };
  });
  const chosen = () => rows.filter((r) => r.tick.checked);
  const weeks = el('select');
  const fillWeeks = () => {
    const was = Number(weeks.value) || null;
    const four = chosen().some((r) => rebookKind((svcs || []).find((x) => x.id === r.svcSel.value)).max === 4);
    const opts = four ? [4] : [2, 3, 4, 5, 6];
    weeks.replaceChildren(...opts.map((w) => el('option', { value: w }, 'Every ' + w + ' weeks')));
    const want = [was, Number(pref?.how_often)].find((w) => opts.includes(w));
    weeks.value = String(want || opts[opts.length - 1]);
  };
  rows.forEach((r) => { r.tick.addEventListener('change', fillWeeks); r.svcSel.addEventListener('change', fillWeeks); });
  fillWeeks();
  // The business year runs March 1 to the end of February (Ellice, Dec 18).
  const firstDay = () => new Date(new Date(a.starts_at).getTime() + Number(weeks.value) * 7 * 86400000);
  const febEnd = (y) => new Date(Date.UTC(y, 2, 1) - 86400000).toISOString().slice(0, 10);
  const until = el('select');
  const fillUntil = () => {
    const f = firstDay(); const later = new Date(f.getTime() + 120 * 86400000);
    const y = later.getUTCFullYear() + (later.getUTCMonth() >= 2 ? 1 : 0);
    const pickOpt = (d) => el('option', { value: d }, 'To the end of February ' + d.slice(0, 4));
    until.replaceChildren(pickOpt(febEnd(y - 1)), pickOpt(febEnd(y)), pickOpt(febEnd(y + 1)));
    if (until.options[0].value < f.toISOString().slice(0, 10)) until.options[0].remove();
    until.value = febEnd(y);
  };
  fillUntil();
  weeks.addEventListener('change', fillUntil);
  const preferWorking = el('input', { type: 'checkbox' }); preferWorking.checked = true;
  const staffId = a.appointment_staff[0]?.staff_id || null;
  const list = el('div', { class: 'plan-list' });
  const msg = el('p', { class: 'error' });
  let planned = [];   // [{ pet, svc }] in the order they go
  const preview = async () => {
    planned = chosen().map((r) => ({ pet: r.pet, svc: r.svcSel.value }));
    if (!planned.length) { msg.textContent = 'Tick at least one pet.'; return; }
    msg.textContent = ''; list.replaceChildren(el('p', { class: 'muted' }, 'Finding the times... (this checks every rule, give it a few seconds)'));
    const { data, error } = await db.rpc('plan_year_preview_many', {
      p_items: planned.map((x) => ({ pet: x.pet.id, service: x.svc })), p_staff: staffId,
      p_first: firstDay().toISOString(), p_weeks: Number(weeks.value), p_until: until.value, p_prefer_working: preferWorking.checked });
    if (error) { list.replaceChildren(); msg.textContent = error.message; return; }
    const warn = (data.existing || []).map((x) => el('p', { class: 'error' },
      x.pet + ' already has an annual schedule (every ' + x.weeks + ' weeks, ' + (x.status === 'sent' ? 'waiting for the client' : x.visitsAhead + ' visits ahead') + '). Booking this adds a second one.'));
    const after = planned.length > 1 ? (v, i) => planned.slice(1).map((x, j) => x.pet.name + ' ' + timeFmt.format(new Date(v.starts[j + 1]))).join(', ') : null;
    list.replaceChildren(...warn, ...data.visits.map((v, i) => {
      const inp = el('input', { type: 'datetime-local', class: 'plan-time' }); if (v.proposed) inp.value = localInput(v.proposed);
      // Minutes after the first pet's start, so an edited time moves every pet together.
      inp.dataset.offsets = JSON.stringify((v.starts || [v.proposed]).map((t) => t && v.proposed ? (Date.parse(t) - Date.parse(v.proposed)) / 60000 : 0));
      const dayChip = v.day ? el('span', { class: 'badge-chip' + (v.day === 'new' ? ' new' : '') }, v.day === 'new' ? 'New day' : 'Working day') : null;
      return el('div', { class: 'plan-row' },
        el('span', { class: 'mini-label' }, 'Visit ' + (i + 1)), inp,
        el('button', { class: 'link', type: 'button', onclick: (e) => e.target.closest('.plan-row').remove() }, 'Remove'),
        el('small', { class: v.proposed ? 'muted' : 'error' }, dayChip, dayChip ? ' ' : '',
          planned.length > 1 && v.proposed ? (planned[0].pet.name + ' first, then ' + after(v, i)).replace(/\.?$/, '. ') : '', v.note || ''));
    }));
    list.append(
      el('p', { class: 'muted' }, data.visits.length + ' visits to ' + shortDayFmt.format(new Date(data.until + 'T12:00:00Z')) + '. "New day" means nothing else is booked that day yet.'),
      el('div', { class: 'rc-buttons' },
        el('button', { class: 'big start', type: 'button', onclick: () => save(false) }, 'Send to client to approve'),
        el('button', { class: 'd-btn', type: 'button', onclick: () => save(true) }, 'Book them all now')));
  };
  const save = async (bookNow) => {
    const inputs = [...list.querySelectorAll('.plan-time')].filter((i) => i.value);
    if (!inputs.length) { msg.textContent = 'Add at least one visit.'; return; }
    msg.textContent = '';
    let booked = 0, missed = 0;
    for (const [n, x] of planned.entries()) {
      const times = inputs.map((i) => new Date(new Date(i.value).getTime() + (JSON.parse(i.dataset.offsets || '[]')[n] || 0) * 60000).toISOString());
      const { data, error } = await db.rpc('plan_year_save', { p_pet: x.pet.id, p_service: x.svc, p_staff: staffId,
        p_weeks: Number(weeks.value), p_times: times, p_book_now: bookNow });
      if (error) { msg.textContent = x.pet.name + ': ' + error.message; return; }
      const m = (data.visits || []).filter((v) => !v.booked).length;
      booked += times.length - m; missed += m;
    }
    const names = planned.map((x) => x.pet.name).join(' and ');
    if (bookNow) {
      slot.replaceChildren(el('p', { class: 'ok' }, '✓ Booked ' + booked + ' visits for ' + names + '.' + (missed ? ' ' + missed + ' had no open time nearby: book those by hand.' : '')));
      load();
    } else {
      slot.replaceChildren(el('p', { class: 'ok' }, '✓ Sent. ' + names + "'s owner will see the list on their page to approve."));
    }
  };
  slot.replaceChildren(el('div', { class: 'rc-card' },
    el('div', { class: 'mini-label' }, pets.length > 1 ? 'Pets (ticked pets go back to back)' : 'Pet'),
    ...rows.map((r) => el('div', { class: 'plan-pet' }, el('label', { class: 'check' }, el('span', {}, r.pet.name), r.tick), r.svcSel)),
    el('div', { class: 'mini-label' }, 'How often'), weeks,
    el('div', { class: 'mini-label' }, 'Until'), until,
    el('label', { class: 'check' }, el('span', {}, 'Prefer days already being worked (up to 3 days either side)'), preferWorking),
    el('p', { class: 'muted' }, 'Same groomer, weekday and time as this visit. Every date is checked against the booking rules.'),
    el('button', { class: 'd-btn', type: 'button', onclick: preview }, 'Show the dates'), list, msg));
}

// ---------- visit summaries (were "report cards", renamed Dec 14): quick taps, "All is well", home care, note, photo ----------
let rcOptions = null;
async function openReportCard(a, pet, slot) {
  if (slot.childElementCount) { slot.replaceChildren(); return; }  // tap again to close
  slot.replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  if (!rcOptions) {
    const { data } = await db.from('app_settings').select('value').eq('key', 'report_card_options').maybeSingle();
    rcOptions = data?.value || null;
  }
  const opts = rcOptions && rcOptions[pet.species === 'cat' ? 'cat' : 'dog'];
  if (!opts) { slot.replaceChildren(el('p', { class: 'error' }, 'Visit summary options are missing (run step 25).')); return; }
  const { data: existing } = await db.from('client_reports').select('id, checks, body, recommendations, photo_paths, status')
    .eq('pet_id', pet.id).eq('appointment_id', a.id).eq('kind', 'report_card').maybeSingle();
  const checks = JSON.parse(JSON.stringify(existing?.checks || {}));
  let care = (existing?.recommendations || '').split('\n').filter(Boolean);
  let photos = existing?.photo_paths || [];
  const chipsFor = (list, isOn, toggle) => el('div', { class: 'chips' }, ...list.map((o) => {
    const b = el('button', { class: 'chip' + (isOn(o) ? ' on' : ''), type: 'button' }, o);
    b.addEventListener('click', () => { toggle(o); b.classList.toggle('on', isOn(o)); });
    return b;
  }));
  const sectionsBox = el('div');
  const draw = () => sectionsBox.replaceChildren(...opts.sections.map((sec) => el('div', { class: 'rc-sec' },
    el('div', { class: 'mini-label' }, sec.label),
    chipsFor(sec.options, (o) => (checks[sec.key] || []).includes(o), (o) => {
      const cur = checks[sec.key] || [];
      // Picking the healthy answer clears the others; picking a concern clears "healthy".
      checks[sec.key] = cur.includes(o) ? cur.filter((x) => x !== o)
        : o === sec.well ? [o] : [...cur.filter((x) => x !== sec.well), o];
      draw();
    }))));
  draw();
  const allWell = el('button', { class: 'big finish', type: 'button' }, 'All is well ✓');
  allWell.addEventListener('click', () => { opts.sections.forEach((sec) => { checks[sec.key] = [sec.well]; }); draw(); });
  const careBox = chipsFor(opts.homeCare, (o) => care.includes(o), (o) => { care = care.includes(o) ? care.filter((x) => x !== o) : [...care, o]; });
  const note = el('textarea', { rows: 3, placeholder: 'A personal note for the owner (optional)' });
  note.value = existing?.body || '';
  const file = el('input', { type: 'file', accept: 'image/*' });
  const photoNote = el('p', { class: 'muted' }, photos.length ? photos.length + ' photo(s) attached' : '');
  const msg = el('p', { class: 'error' });
  const save = async (send) => {
    msg.textContent = '';
    if (send && !opts.sections.some((sec) => (checks[sec.key] || []).length)) { msg.textContent = 'Tap at least one answer (or All is well) first.'; return; }
    if (file.files[0]) {
      const path = a.client_id + '/' + pet.id + '/report-' + Date.now() + '.jpg';
      const up = await db.storage.from('pet-uploads').upload(path, file.files[0], { contentType: file.files[0].type || 'image/jpeg' });
      if (up.error) { msg.textContent = 'Photo did not upload: ' + up.error.message; return; }
      photos = [...photos, path]; file.value = '';
    }
    const row = { pet_id: pet.id, appointment_id: a.id, kind: 'report_card', title: 'Visit summary',
      checks, body: note.value.trim() || ' ', recommendations: care.join('\n'), photo_paths: photos, author_id: me.id,
      status: send ? 'sent' : (existing?.status || 'draft'), sent_at: send ? new Date().toISOString() : null, updated_at: new Date().toISOString() };
    const res = existing?.id ? await db.from('client_reports').update(row).eq('id', existing.id)
                             : await db.from('client_reports').insert(row);
    if (res.error) { msg.textContent = res.error.message; return; }
    slot.replaceChildren(el('p', { class: 'ok' }, send ? '✓ Sent to the client.' : '✓ Draft saved.'));
  };
  slot.replaceChildren(el('div', { class: 'rc-card' },
    el('h4', {}, '📨 Visit summary for ' + pet.name + ' (goes to the client)' + (existing?.status === 'sent' ? ' (already sent: sending again updates it)' : '')),
    allWell, sectionsBox,
    el('div', { class: 'mini-label' }, 'Home care'), careBox,
    note, el('div', { class: 'mini-label' }, 'After photo (optional)'), file, photoNote, msg,
    el('div', { class: 'rc-buttons' },
      el('button', { class: 'd-btn', type: 'button', onclick: () => save(false) }, 'Save draft'),
      el('button', { class: 'big start', type: 'button', onclick: () => save(true) }, 'Send to client'))));
}

// ---------- skin and coat assessment (SH-16, Dec 18): the written plan the paid Skin and Coat Consultation promises ----------
// Saved like a visit summary (kind 'report_card') with checks.form = ['assessment']; the shared
// ../assessment.js holds the chip lists, the pet outline and the client/print layout.
async function isPaidConsult(a, pet) {
  const svcs = await ensureServices();
  return a.appointment_items.some((i) => i.pet_id === pet.id && (svcs.find((s) => s.id === i.service_id) || {}).category === 'consult'
    && Number((svcs.find((s) => s.id === i.service_id) || {}).base_price) > 0)
    || a.appointment_items.some((i) => i.pet_id === pet.id && /specialist consult|skin and coat consult|assessment/i.test(i.description || ''));
}
async function openAssessment(a, pet, slot) {
  if (slot.childElementCount) { slot.replaceChildren(); return; }  // tap again to close
  const CA = window.CrzyAssess;
  if (!CA) { slot.replaceChildren(el('p', { class: 'error' }, 'The assessment form did not load. Refresh the page.')); return; }
  slot.replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  const species = pet.species === 'cat' ? 'cat' : 'dog';
  const O = CA.options(species);
  const { data: existing } = await db.from('client_reports').select('id, checks, body, recommendations, photo_paths, status')
    .eq('pet_id', pet.id).eq('appointment_id', a.id).eq('kind', 'report_card').maybeSingle();
  if (existing && !CA.isAssessment(existing.checks) && Object.keys(existing.checks || {}).length) {
    slot.replaceChildren(el('p', { class: 'error' }, 'A visit summary was already started for ' + pet.name + ' on this visit. Only one can go with a visit.')); return;
  }
  const k = JSON.parse(JSON.stringify(existing?.checks || {}));
  k.form = ['assessment'];
  let care = (existing?.recommendations || '').split('\n').filter(Boolean);
  let photos = existing?.photo_paths || [];
  let marks = CA.parseMarks(k.marks);
  const one = (key) => (k[key] || [])[0] || '';

  // Chips: many = tap several; single = one answer. "Nothing noted" clears the rest (and the rest clear it).
  const chips = (key, list, { single = false, nothing = false } = {}) => {
    const box = el('div', { class: 'chips' });
    const draw = () => box.replaceChildren(...(nothing ? [CA.NOTHING] : []).concat(list).map((o) => {
      const on = (k[key] || []).includes(o);
      return el('button', { class: 'chip' + (on ? ' on' : ''), type: 'button', onclick: () => {
        const cur = k[key] || [];
        if (on) k[key] = cur.filter((x) => x !== o);
        else if (single) k[key] = [o];
        else if (o === CA.NOTHING) { k[key] = [o]; delete k[key + '_where']; }
        else k[key] = [...cur.filter((x) => x !== CA.NOTHING), o];
        draw();
      } }, o);
    }));
    draw();
    return box;
  };
  const text = (key, placeholder, rows = 2) => {
    const t = el('textarea', { rows, placeholder });
    t.value = one(key);
    t.addEventListener('input', () => { k[key] = t.value.trim() ? [t.value.trim()] : []; });
    return t;
  };
  const lbl = (s) => el('div', { class: 'mini-label' }, s);
  const group = (title, ...kids) => el('div', { class: 'as-group' }, el('h5', {}, title), ...kids);

  // Pet outline: tap to drop a numbered mark, then say what it is ("watch this growth").
  const mapBox = el('div', { class: 'as-map-edit' });
  const markList = el('div', { class: 'as-mark-list' });
  const drawMap = () => {
    mapBox.innerHTML = CA.outlineSvg(species, marks);
    const svg = mapBox.querySelector('svg');
    svg.addEventListener('click', (ev) => {
      const pt = svg.createSVGPoint(); pt.x = ev.clientX; pt.y = ev.clientY;
      const p = pt.matrixTransform(svg.getScreenCTM().inverse());
      marks.push({ x: Math.round(Math.max(12, Math.min(388, p.x))), y: Math.round(Math.max(12, Math.min(228, p.y))), label: '' });
      drawMap();
      const inputs = markList.querySelectorAll('input'); inputs[inputs.length - 1]?.focus();
    });
    markList.replaceChildren(...marks.map((m, i) => {
      const inp = el('input', { type: 'text', placeholder: 'What is here? e.g. Watch this growth', value: m.label });
      inp.addEventListener('input', () => { m.label = inp.value; });
      return el('div', { class: 'as-mark-row' }, el('span', { class: 'as-dot' }, String(i + 1)), inp,
        el('button', { class: 'link', type: 'button', 'aria-label': 'Remove mark ' + (i + 1), onclick: () => { marks.splice(i, 1); drawMap(); } }, 'Remove'));
    }));
  };
  drawMap();

  const careBox = (() => {
    const box = el('div', { class: 'chips' });
    const draw = () => box.replaceChildren(...O.home.map((o) => el('button', { class: 'chip' + (care.includes(o) ? ' on' : ''), type: 'button',
      onclick: () => { care = care.includes(o) ? care.filter((x) => x !== o) : [...care, o]; draw(); } }, o)));
    draw();
    return box;
  })();
  const amount = el('input', { type: 'number', min: '0', step: '0.01', inputmode: 'decimal', placeholder: 'e.g. 109.99', value: one('est_amount') });
  const estSvc = el('input', { type: 'text', placeholder: 'Service (blank = the service picked above)', value: one('est_service') });
  const note = el('textarea', { rows: 3, placeholder: 'A personal note for the owner (optional)' });
  note.value = (existing?.body || '').trim();
  const file = el('input', { type: 'file', accept: 'image/*', multiple: true });
  const photoNote = el('p', { class: 'muted' }, photos.length ? photos.length + ' photo(s) attached' : '');
  const msg = el('p', { class: 'error' });

  const collect = () => {
    k.about = [pet.breed, ageText(pet), pet.weight_lbs ? pet.weight_lbs + ' lb' : ''].filter(Boolean);
    k.marks = CA.packMarks(marks);
    k.est_amount = amount.value ? [Number(amount.value).toFixed(2).replace(/\.00$/, '')] : [];
    k.est_service = estSvc.value.trim() ? [estSvc.value.trim()] : [];
    for (const key of Object.keys(k)) if (Array.isArray(k[key]) && !k[key].length) delete k[key];
    k.form = ['assessment'];
  };
  const preview = () => ({ pet: pet.name, species, date: shortDate.format(new Date(a.starts_at)), by: me.display_name,
    checks: k, note: note.value, homeCare: care.join('\n'), photos: [] });
  const save = async (send) => {
    msg.textContent = '';
    collect();
    if (send && !(k.skin || []).length && !(k.coat || []).length) { msg.textContent = 'Answer Skin and Coat first (or tap Nothing noted).'; return; }
    for (const f of file.files || []) {
      const path = a.client_id + '/' + pet.id + '/assessment-' + Date.now() + '-' + Math.random().toString(36).slice(2, 6) + '.jpg';
      const up = await db.storage.from('pet-uploads').upload(path, f, { contentType: f.type || 'image/jpeg' });
      if (up.error) { msg.textContent = 'Photo did not upload: ' + up.error.message; return; }
      photos = [...photos, path];
    }
    file.value = '';
    const row = { pet_id: pet.id, appointment_id: a.id, kind: 'report_card', title: CA.TITLE,
      checks: k, body: note.value.trim() || ' ', recommendations: care.join('\n'), photo_paths: photos, author_id: me.id,
      status: send ? 'sent' : (existing?.status || 'draft'), sent_at: send ? new Date().toISOString() : (existing?.status === 'sent' ? undefined : null),
      updated_at: new Date().toISOString() };
    if (row.sent_at === undefined) delete row.sent_at;
    const res = existing?.id ? await db.from('client_reports').update(row).eq('id', existing.id)
                             : await db.from('client_reports').insert(row);
    if (res.error) { msg.textContent = res.error.message; return; }
    slot.replaceChildren(el('div', { class: 'rc-card' }, el('p', { class: 'ok' }, send ? '✓ Sent. ' + pet.name + '\'s assessment is in the client\'s Visits.' : '✓ Draft saved.'),
      el('button', { class: 'd-btn', type: 'button', onclick: () => { if (!CA.print(preview())) toast('Allow pop-ups to print.'); } }, '🖨 Print or save as PDF')));
  };

  slot.replaceChildren(el('div', { class: 'rc-card as-card' },
    el('h4', {}, '🔬 Skin and coat assessment for ' + pet.name + ' (goes to the client)' + (existing?.status === 'sent' ? ' (already sent: sending again updates it)' : '')),
    el('p', { class: 'muted' }, [pet.breed, ageText(pet), pet.weight_lbs ? pet.weight_lbs + ' lb' : ''].filter(Boolean).join(' · ') || 'Breed, age and weight come from the pet\'s record.'),
    group('About', lbl('Coat type'), chips('coat_type', O.coatType)),
    group('Owner', lbl('Their goals (their words)'), text('goals', 'e.g. less shedding in the house'),
      lbl('Products they use now'), text('products_now', 'Their words', 1),
      lbl('Bathing at home'), chips('bathing', O.bathing, { single: true }),
      lbl(species === 'cat' ? 'Combing at home' : 'Brushing at home'), chips('brushing', O.brushing, { single: true }),
      lbl('Conditions their vet has diagnosed (their words)'), text('vet_dx', 'Leave blank if none mentioned', 1)),
    group('What we observed', lbl('Skin'), chips('skin', O.skin, { nothing: true }), lbl('Skin: where'), chips('skin_where', O.areas),
      lbl('Coat'), chips('coat', O.coat, { nothing: true }), lbl('Coat: where'), chips('coat_where', O.areas),
      lbl('Nails, feet, ears and eyes'), chips('feet', O.feet, { nothing: true })),
    group('Mark the spot (optional)', el('p', { class: 'muted' }, 'Tap the outline to add a numbered mark, then say what it is. Say which side if it matters.'), mapBox, markList),
    group('How ' + pet.name + ' did', chips('mood', O.mood), text('mood_note', 'One warm line (optional), e.g. leaned right into the brushing by the end', 1)),
    group('Our recommendations', lbl('Service'), chips('service', O.service, { single: true }), lbl('How often'), chips('every', O.every, { single: true }),
      lbl('At home'), careBox, lbl('Products'), chips('products', O.products)),
    group('Vet check (only if needed)', el('p', { class: 'muted' }, 'Shows the client "We are groomers, not vets" and sends them to their vet. Never a diagnosis.'),
      chips('vet', O.vet), lbl('Where'), chips('vet_where', O.areas)),
    group('Estimate', lbl('Starting at ($, before HST)'), amount, estSvc),
    group('Next steps', chips('next', O.next)),
    note, lbl('Photos (optional, several allowed)'), file, photoNote, msg,
    el('div', { class: 'rc-buttons' },
      el('button', { class: 'd-btn', type: 'button', onclick: () => save(false) }, 'Save draft'),
      el('button', { class: 'd-btn', type: 'button', onclick: () => { collect(); if (!CA.print(preview())) toast('Allow pop-ups to print.'); } }, '🖨 Print'),
      el('button', { class: 'big start', type: 'button', onclick: () => save(true) }, 'Send to client'))));
}

// ---------- kept prices (a pet's own full groom / bath & tidy price) ----------
function keptPriceBox(pet, kept) {
  const box = el('div', { class: 'kept-box' });
  const get = (k) => kept.find((x) => x.kind === k);
  const draw = () => {
    const g = get('groom'), b = get('bath_tidy');
    box.replaceChildren(
      el('span', { class: 'mini-label' }, '💲 Kept price'),
      el('span', {}, g || b ? [g && 'Full groom ' + money(g.price), b && 'Bath & tidy ' + money(b.price)].filter(Boolean).join(' · ') : 'Menu prices'),
      el('button', { class: 'mini', onclick: edit }, g || b ? 'Change' : 'Set'),
      el('span', { class: 'hold-line' },
        pet.estimate_hold ? el('strong', { class: 'hold-badge' }, '⏸ Estimate pending: ' + pet.estimate_hold) : null,
        el('button', { class: 'mini', onclick: hold }, pet.estimate_hold ? 'Clear hold' : 'Estimate pending…')));
  };
  // Estimate pending: clients see no price for this pet, the text helper passes price questions to you,
  // and every booking waits for your OK.
  const hold = async () => {
    let v = null;
    if (!pet.estimate_hold) {
      v = (prompt('Estimate pending for ' + pet.name + '. Short reason (only staff see it):', 'Discuss options') || '').trim();
      if (!v) return;
    }
    const res = await db.from('pets').update({ estimate_hold: v ? v.slice(0, 200) : null }).eq('id', pet.id);
    if (res.error) { tell(res.error.message); return; }
    pet.estimate_hold = v;
    draw();
  };
  const edit = () => {
    const gi = el('input', { type: 'number', step: '0.01', min: '0', placeholder: 'Menu price', value: get('groom')?.price ?? '' });
    const bi = el('input', { type: 'number', step: '0.01', min: '0', placeholder: 'Menu price', value: get('bath_tidy')?.price ?? '' });
    const msg = el('p', { class: 'error' });
    const save = async () => {
      for (const [kind, input] of [['groom', gi], ['bath_tidy', bi]]) {
        const v = input.value.trim();
        const res = v === '' ? await db.from('pet_kept_prices').delete().eq('pet_id', pet.id).eq('kind', kind)
          : await db.from('pet_kept_prices').upsert({ pet_id: pet.id, kind, price: Number(v), source: 'staff', updated_by: me.id, updated_at: new Date().toISOString() });
        if (res.error) { msg.textContent = res.error.message; return; }
        kept = kept.filter((x) => x.kind !== kind).concat(v === '' ? [] : [{ pet_id: pet.id, kind, price: Number(v) }]);
      }
      draw();
    };
    box.replaceChildren(el('div', { class: 'kept-edit' },
      el('label', {}, 'Full groom $', gi), el('label', {}, 'Bath & tidy $', bi),
      el('p', { class: 'muted' }, 'Leave a box empty to use the menu price. Applies to new bookings; booked visits keep their price.'),
      el('div', { class: 'rc-buttons' }, el('button', { class: 'd-btn', onclick: save }, 'Save'), el('button', { class: 'mini', onclick: draw }, 'Cancel')), msg));
  };
  draw();
  return box;
}

// ---------- appointment details (tap a card or a timeline block) ----------
const shortDate = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: 'short', day: 'numeric' });
const NOTE_NAMES = { coat_condition: 'Coat & skin', temperament: 'Temperament', handling: 'Handling', owner_wants: 'Owner wants', owner_does_not_want: 'Owner does NOT want', groomer_note: 'Groomer note' };
function ageText(p) {
  if (p.birth_date) {
    const months = Math.floor((Date.now() - new Date(p.birth_date + 'T12:00:00Z')) / (30.44 * 86400000));
    return months < 24 ? months + ' months' : Math.floor(months / 12) + ' years';
  }
  return p.age_note || '';
}
// Personal appointments: the time away from the salon (appointment + travel) is what blocks bookings.
async function awaySection(a, section) {
  const st = await db.from('app_settings').select('value').eq('key', 'personal_travel_minutes').maybeSingle();
  const dflt = Number(st.data?.value ?? 30);
  let before = a.away_before_min ?? dflt, after = a.away_after_min ?? dflt;
  const line = el('p', { class: 'away-line' });
  const saved = el('span', { class: 'muted' });
  const show = () => {
    const leave = new Date(new Date(a.starts_at).getTime() - before * 60000);
    const back = new Date(new Date(a.ends_at).getTime() + after * 60000);
    line.textContent = 'Leave the salon at ' + timeFmt.format(leave) + '  ·  Back at ' + timeFmt.format(back);
  };
  const pick = (label, value, onPick) => {
    const sel = el('select', { 'aria-label': label },
      ...[0, 15, 30, 45, 60, 90, 120].map((m) => el('option', { value: m, ...(m === value ? { selected: '' } : {}) }, m ? m + ' min' : 'None')));
    sel.addEventListener('change', async () => {
      onPick(Number(sel.value)); show(); saved.textContent = 'Saving...';
      const { error } = await db.from('appointments').update({ away_before_min: before, away_after_min: after }).eq('id', a.id);
      saved.textContent = error ? 'Could not save: ' + error.message : 'Saved ✓ Clients can\'t book you in this time.';
    });
    return el('label', { class: 'away-pick' }, label, ' ', sel);
  };
  show();
  return section('🚗 Time away from the salon', line,
    el('div', { class: 'away-row' },
      pick('Travel before', before, (m) => { before = m; }),
      pick('Travel after', after, (m) => { after = m; })),
    saved);
}
// "From the client's profile" (pet profiles, Dec 20): what the family wrote on their pet page. Clients see this; staff-only notes stay below.
function fromProfile(p) {
  const traits = p.traits || [], spots = p.gentle_spots || [], marks = p.gentle_marks || [];
  const finish = [p.finish_bandana === 'yes' ? 'Bandana, please' : p.finish_bandana === 'no' ? 'No bandana' : '',
    p.finish_scent === 'free' ? 'Scent free' : p.finish_scent === 'regular' ? 'Usual spritz' : ''].filter(Boolean).join(' · ');
  if (!p.remember && !p.relax && !p.bio && !traits.length && !spots.length && !finish && !p.cut_photo_path && !p.cut_note) return null;
  // How we like the cut (Dec 21): the family's chosen photo, signed for an hour.
  let cut = null;
  if (p.cut_photo_path || p.cut_note) {
    const pic = el('div', { class: 'fp-cut-photo' });
    if (p.cut_photo_path) db.storage.from('pet-uploads').createSignedUrl(p.cut_photo_path, 3600).then(({ data }) => {
      if (data?.signedUrl) pic.append(el('img', { src: data.signedUrl, alt: 'How the family likes the cut' })); else pic.remove();
    });
    cut = el('div', { class: 'fp-cut' }, el('strong', {}, 'How we like the cut'), p.cut_photo_path ? pic : null, p.cut_note ? el('p', {}, p.cut_note) : null);
  }
  const CA = window.CrzyAssess;
  let map = null;
  if (marks.length) { map = el('div', { class: 'fp-map' }); map.innerHTML = CA.petOutline(p.species, marks, p.name + ': spots to be gentle with'); }
  return el('div', { class: 'from-profile' },
    el('div', { class: 'mini-label' }, "From the client's profile"),
    traits.length ? el('div', { class: 'fp-chips' }, ...traits.map((t) => el('span', { class: 'fp-chip' }, t))) : null,
    p.bio ? el('p', { class: 'fp-bio' }, '\u201c' + p.bio + '\u201d') : null,
    p.remember ? el('div', { class: 'fp-remember' }, el('strong', {}, 'Please remember'), el('p', {}, p.remember)) : null,
    // Each mark with what the family noticed there (round 3): "Back paw, left side: chewing or licking it · new this month".
    marks.length ? el('div', {}, el('strong', {}, 'Gentle with:'), el('ol', { class: 'fp-marks' },
        ...marks.map((m, i) => el('li', {}, CA.gentleLine(String(m).split('|')[2], (p.gentle_notes || [])[i])))))
      : spots.length ? el('p', {}, el('strong', {}, 'Gentle with: '), spots.map((k) => CA.areaName(k).toLowerCase()).join(', ')) : null,
    map,
    p.relax ? el('p', {}, el('strong', {}, 'Helps them relax: '), p.relax) : null,
    finish ? el('p', { class: 'fp-finish' }, el('strong', {}, 'Finishing touches: '), finish) : null,
    cut);
}
async function openDetail(id) {
  document.querySelectorAll('.sheet-back').forEach((b) => b.remove());   // the visit sheet hands over to the full page
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const { data: a, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes, source, cancel_reason,
             pickup_name, pickup_phone, away_before_min, away_after_min, arrived_at, ready_at, picked_up_at, pickup_due_at, start_reason, flea_check_at, fleas_found,
             visit_help ( staff_id, started_at, ended_at ),
             clients ( id, first_name, last_name, phone, email, address, alternate_contact, text_consent, staff_notes, text_alt_name, text_alt_phone, text_alt_on, text_alt_access, call_me ),
             appointment_items ( id, description, notes, quoted_price, final_price, planned_minutes, pet_id, service_id,
               pets ( id, name, species, breed, weight_lbs, birth_date, age_note, coat_type, estimate_hold, needs_both_groomers, remember, relax, likes, traits, gentle_spots, gentle_marks, gentle_notes, bio, fleas_found_at, fleas_cleared_at,
                      finish_bandana, finish_scent, cut_photo_path, cut_note,
                      pet_health ( vet_clinic, vet_notes, rabies_status, rabies_expires ),
                      pet_care_notes ( kind, body, created_at ) ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) )`)
    .eq('id', id).single();
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, 'Could not open it: ' + error.message), closeBtn())); return; }
  const c = a.clients || {};
  const pets = [...new Map(a.appointment_items.filter((i) => i.pets).map((i) => [i.pets.id, i.pets])).values()];
  const [fees, ups] = await Promise.all([
    db.from('balances').select('kind, amount, reason, created_at').eq('client_id', a.client_id).eq('status', 'open'),
    // Notes and photos the client sent about these pets (this visit, or the last 4 months).
    pets.length ? db.from('pet_uploads').select('id, pet_id, appointment_id, kind, path, note, created_at')
      .in('pet_id', pets.map((p) => p.id)).neq('kind', 'profile_photo').gte('created_at', new Date(Date.now() - 120 * 86400000).toISOString())
      .order('created_at', { ascending: false }).limit(30) : Promise.resolve({ data: [] }),
  ]);
  const upList = ups.data || [];
  const paths = upList.filter((u) => u.path).map((u) => u.path);
  const signed = paths.length ? ((await db.storage.from('pet-uploads').createSignedUrls(paths, 3600)).data || []) : [];
  const urlFor = (path) => (signed.find((x) => x.path === path) || {}).signedUrl;
  const kind = kindOf(a);
  const digits = (c.phone || '').replace(/\D/g, '');
  const price = a.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0);
  const section = (title, ...kids) => el('section', { class: 'd-box' }, el('h3', {}, calmTitle(title)), ...kids);
  const fact = (label, value, cls = '') => el('div', { class: 'fact ' + cls }, el('span', {}, label), el('strong', {}, value || '—'));
  const owing = (fees.data || []).reduce((t, f) => t + Number(f.amount), 0);
  const again = () => { openDetail(a.id); load(); };

  // 1. Header: who, when, what kind, who's grooming.
  const head = el('div', { class: 'd-top' },
    el('div', { class: 'd-top-text' },
      el('h2', {}, ...(pets.length ? pets.flatMap((p, n) => [n ? ' · ' : null, ico(p.species === 'cat' ? 'cat' : 'dog', 'pet-ic'), p.name]) : [kind === 'personal' || personalClientIds.has(a.client_id) ? personalTitle(a) : 'No pet listed'])),
      el('div', { class: 'd-when' }, dateFmt.format(new Date(a.starts_at)) + '  ·  ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
      c.call_me ? el('div', { class: 'd-goes-by' }, 'Client goes by ' + c.call_me) : null,
      prefersCall.has(a.client_id) ? el('div', { class: 'd-goes-by' }, '📞 Prefers a phone call') : null,
      el('div', { class: 'd-tags' }, kindTag(kind), ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
        .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
    closeBtn());

  // 2. Five icons, like the visit sheet (screen 3, Dec 12). Rare texts live in one "💬 Text…" sheet.
  const cname = [c.first_name, c.last_name].filter(Boolean).join(' ');
  const textMenu = () => {
    let close;
    const opt = (label, fn) => el('button', { class: 'd-btn text-opt', onclick: () => { close(); fn(); } }, label);
    close = sheet('💬 Text ' + (c.first_name || 'the client'),
      el('div', { class: 'text-menu' },
        opt('💬 Open the conversation', () => openTexts({ client_id: a.client_id, phone: c.phone, name: cname })),
        ['booked', 'done'].includes(a.status) && a.ready_at ? opt('🐾 Send "ready" again', () => textReady(a)) : null,
        a.status === 'booked' ? opt('⏰ Offer an earlier time', () => textEarlier(a)) : null,
        dueVisitOpt(a.status === 'done' ? opt('📅 Due for a visit', () => textDueVisit(a)) : null, a.client_id)));
  };
  const dIcon = (emoji, label, attrs) => el(attrs.href ? 'a' : 'button', { class: 'sheet-icon', ...attrs }, iconFor(emoji), label);
  const actions = el('div', { class: 'sheet-icons d-icons' },
    dIcon('📝', 'Notes', { onclick: () => openNoteSheet({ client: { id: a.client_id, ...c }, pets, appt: a }, () => openDetail(a.id)) }),
    digits ? dIcon('📞', 'Call', { href: 'tel:' + digits }) : null,
    digits ? dIcon('💬', 'Text…', { onclick: textMenu }) : null,
    a.appointment_items.some((i) => i.pet_id) && a.status !== 'requested' ? dIcon('🔁', 'Book again', { onclick: () => bookAgain(a) }) : null,
    dIcon('👤', 'Client', { onclick: () => openClient(a.client_id, 'visits') }),
    a.status === 'done' && window.CrzyReceipt ? dIcon('🧾', 'Receipt', { onclick: () => printReceipt(a.id) }) : null);
  const undoSlot = el('div', {});
  if (a.status === 'done') undoCashOutLink(a).then((x) => { if (x) undoSlot.append(x); });

  // 3. Alerts first, so nothing important is buried.
  const alerts = [];
  if (owing > 0) alerts.push(el('div', { class: 'alert money' }, '💲 Owing ' + money(owing) + ' — add to today\'s bill'));
  for (const p of pets) {
    const h = Array.isArray(p.pet_health) ? p.pet_health[0] : p.pet_health;
    if (h?.vet_notes) alerts.push(el('div', { class: 'alert health' }, '⚕ ' + p.name + ': ' + h.vet_notes));
  }
  if (a.notes) alerts.push(el('div', { class: 'alert note' }, '📝 ' + a.notes));
  // Fleas (Dec 20): a pet who had fleas can't be booked again until staff confirm they were treated.
  for (const p of pets) if (fleaHeld(p)) alerts.push(el('div', { class: 'alert health' },
    '🚫 ' + p.name + ': fleas found ' + shortDate.format(new Date(p.fleas_found_at)) + '. No new bookings until treated. ',
    el('button', { class: 'mini', onclick: () => fleasClearedSheet(p, () => openDetail(a.id)) }, 'Treated: OK to book')));
  // Left behind (Dec 20): anything this family left with us and hasn't got back yet.
  const lb = (await db.from('appointments').select('id, left_behind, left_behind_at').eq('client_id', a.client_id)
    .not('left_behind', 'is', null).is('left_behind_returned_at', null).order('left_behind_at', { ascending: false }).limit(5)).data || [];
  for (const x of lb) alerts.push(el('div', { class: 'alert note' }, '🎒 Left with us: ' + x.left_behind + ' (' + shortDate.format(new Date(x.left_behind_at)) + ') ',
    el('button', { class: 'mini', onclick: async () => { const r = await db.rpc('staff_left_behind_returned', { p_appointment: x.id }); if (r.error) tell(r.error.message); else openDetail(a.id); } }, 'Given back')));
  if (a.pickup_phone) alerts.push(el('div', { class: 'alert note' }, '👋 Picking up: ' + a.pickup_name + ', ' + a.pickup_phone + ' (gets the ready text)'));
  // Rewards: members get their perks; others see how close they are.
  const rw = (await db.rpc('staff_rewards', { p_client: a.client_id })).data;
  // ⭐ VIP right in the header, no scrolling (audit plan stage 8).
  if (rw?.member) head.querySelector('.d-tags')?.append(el('span', { class: 'badge-chip vip' }, ico('star'), 'VIP' + (rw.pass_ready ? ' · pass unused' : '')));
  // VIP perks due at THIS visit only; the VIP card (status, bandanas) is on the client page.
  let vipBox = null;
  if (rw?.member) { const v = vipAlert(a, rw, pets, false); if (v.querySelector('.vip-line')) vipBox = v; }

  // New estimate: any price above what the client agreed to needs their OK first.
  if (a.status === 'booked') {
    const est = (await db.rpc('staff_estimate_status', { p_appt: a.id })).data;
    if (est?.needs_ok || est?.last?.status === 'pending' || est?.last?.status === 'declined') alerts.push(estimateAlert(a, est));
  }

  // 4. Today's services and estimate.
  const services = section('Today',
    ...a.appointment_items.map((i) => el('div', { class: 'line-item' + (i.final_price != null && Number(i.final_price) === 0 && Number(i.quoted_price) > 0 ? ' not-charged' : '') },
      el('span', {}, i.description, i.planned_minutes ? el('small', {}, '  ' + i.planned_minutes + ' min') : null),
      el('strong', {}, i.final_price != null && Number(i.final_price) === 0 && Number(i.quoted_price) > 0 ? 'not charged' : money(i.final_price ?? i.quoted_price)))),
    ...(a.status === 'done'
      ? [el('div', { class: 'line-item total' }, el('span', {}, 'Charged (before tax)'), el('strong', {}, money(price))),
         el('div', { class: 'line-item' }, el('span', {}, 'HST 13%'), el('strong', {}, money(Math.round(price * 0.13 * 100) / 100))),
         el('div', { class: 'line-item total' }, el('span', {}, 'Total with tax'), el('strong', {}, money(Math.round(price * 1.13 * 100) / 100)))]
      : [el('div', { class: 'line-item total' }, el('span', {}, 'Estimate (before tax)'), el('strong', {}, money(price)))]));

  // 5. Each pet: the notes you need while grooming + the visit summary. Facts, prices and chips are on the client page.
  const petBoxes = pets.map((p) => {
    const notes = p.pet_care_notes || [];
    const rcSlot = el('div', { class: 'rc-slot' });
    const rcBtn = ['booked', 'done'].includes(a.status)
      ? el('button', { class: 'd-btn rc-open', onclick: () => openReportCard(a, p, rcSlot) }, 'Visit summary for the client') : null;
    // A paid Skin and Coat Consultation gets the written skin and coat assessment instead (SH-16).
    if (rcBtn) isPaidConsult(a, p).then((yes) => { if (yes) rcBtn.replaceWith(el('button', { class: 'd-btn rc-open as-open', onclick: () => openAssessment(a, p, rcSlot) }, 'Skin and coat assessment for the client')); });
    const sub = [p.breed, p.weight_lbs ? p.weight_lbs + ' lb' : null].filter(Boolean).join(' · ');
    const polSlot = el('div', { class: 'pol-slot' });
    if (kind !== 'personal') drawPetPolicies(p, polSlot);
    return section(el('span', {}, p.name, sub ? el('small', {}, sub) : null),
      fromProfile(p),
      polSlot,
      notes.length ? el('div', { class: 'care-notes' }, ...notes.map((n) =>
        el('div', { class: 'care-note' }, el('span', {}, NOTE_NAMES[n.kind] || 'Note'), n.body.replace(/^(DaySmart checkboxes: |From DaySmart: )/, ''))))
        : el('p', { class: 'muted' }, 'No notes for ' + p.name + '.'),
      rcBtn, rcSlot,
      el('button', { class: 'link', onclick: () => openClient(a.client_id, 'pets') }, 'Facts, prices, edit › client page'));
  });

  // 5b. What the client sent: notes, photos, rabies proof.
  const forVisit = upList.filter((u) => u.appointment_id === a.id);   // older uploads: client page, Notes tab
  const fromClient = forVisit.length ? section('From the client (for this visit)',
    ...forVisit.map((u) => {
      const pet = pets.find((p) => p.id === u.pet_id);
      const url = u.path ? urlFor(u.path) : null;
      const isPdf = (u.path || '').toLowerCase().endsWith('.pdf');
      return el('div', { class: 'upload-item' },
        el('div', { class: 'mini-label' }, UP_NAMES[u.kind] + (pet ? ' · ' + pet.name : '') + ' · ' + shortDate.format(new Date(u.created_at))
          + (u.appointment_id === a.id ? ' · for this visit' : '')),
        u.note ? el('p', {}, u.note) : null,
        url ? el('a', { href: url, target: '_blank', rel: 'noopener' }, isPdf ? 'Open the PDF' : el('img', { src: url, alt: 'Photo from the client', class: 'upload-thumb' })) : null);
    })) : null;

  // 7c. Actual times: fill in or fix Start/Done afterwards (e.g. you were at the door, not the screen).
  const timesBox = ['booked', 'done'].includes(a.status) ? timesSection(a, section) : null;

  // 8. Changes: closed until you ask for them.
  // ✏️ Change this visit: Move / Cancel / No-show / Late in plain sight; edit + cash out one tap away.
  const changes = a.status === 'booked'
    ? el('section', { class: 'd-box d-change' }, el('h3', {}, 'Change this visit'), manageControls(a),
        el('details', { class: 'd-edit', ...(openCloseFor === a.id ? { open: '' } : {}) },
          el('summary', {}, 'More: ', el('b', {}, 'Cash out · Add pet, service or product · Length · Groomer · Note')), editControls(a, pets)))
    : null;

  const awayBox = kind === 'personal' && a.status === 'booked' ? await awaySection(a, section) : null;
  const reportBox = kind !== 'personal' && ['booked', 'done'].includes(a.status) ? await reportSection(a, pets, section) : null;
  const changeLog = await visitHistory(a, section);

  // Visit things only (screen 3, Dec 12). Calm layout (Ellice OK'd Dec 18): who/when → Here (+ I helped) → 5 icons →
  // alerts → VIP to do → today's services → pet notes + visit summary → what the client sent → change it → times, history (folded).
  // Client, pets' facts, coming up, past visits, plan the year and VIP status live on the client page (Client).
  const steps = stepsBox(a, again), helped = helpChips(a, again);
  const fleaBox = kind !== 'personal' && ['booked', 'done'].includes(a.status) && pets.length ? fleaCheckBox(a, again) : null;
  const timesMissing = !a.arrived_at && !a.ready_at && new Date(a.ends_at) < new Date();
  const card = el('div', { class: 'detail-card k-' + kind }, head,
    steps || helped ? el('div', { class: 'd-main' + (steps ? '' : ' only-help') }, steps, helped) : null, fleaBox, actions, undoSlot,
    alerts.length ? el('div', { class: 'alerts' }, ...alerts) : null, awayBox, vipBox,
    services, ...petBoxes, fromClient, changes, reportBox, foldBox(timesBox, timesMissing), foldBox(changeLog, false));
  box.replaceChildren(card);
  box.scrollTop = 0;
}
// ---------- Policies for this pet (Dec 21, Ellice approved the plan): Senior pets and Matted pets only when they apply ----------
// Everyone agrees to the main policies. Senior pets is asked automatically once a pet is a senior; Matted pets when you ask.
// Nothing here blocks booking or check-in. The family ticks the OK on their page, or on this tablet with their own name.
const POL_STATE = { on_file: ['ON FILE', 'pol-ok'], waiting: ['WAITING', 'pol-wait'], needed: ['NEEDED', 'pol-wait'], not_needed: ['NOT NEEDED', 'pol-none'] };
const polWhen = (t) => shortDate.format(new Date(t)) + ', ' + timeFmt.format(new Date(t));
async function drawPetPolicies(p, slot) {
  const r = await db.rpc('staff_pet_policies', { p_pet: p.id });
  if (r.error || !r.data) { slot.replaceChildren(); return; }
  const d = r.data;
  const redo = (res) => { if (res.error) tell(res.error.message); else drawPetPolicies(p, slot); };
  const row = (state, title, sub, ...btns) => el('div', { class: 'pol-row' },
    el('span', { class: 'pol-chip ' + POL_STATE[state][1] }, POL_STATE[state][0]),
    el('div', { class: 'pol-text' }, el('b', {}, title), sub ? el('span', {}, sub) : null,
      btns.filter(Boolean).length ? el('div', { class: 'pol-btns' }, ...btns) : null));
  const btn = (label, fn, cls = 'mini') => el('button', { class: cls, onclick: fn }, label);
  const rows = [d.main
    ? row('on_file', "Everyone's policies", d.main.version.replace(/ - .*/, '').replace('Policies ', '') + ' · signed by ' + d.main.signed_as + ' · ' + polWhen(d.main.signed_at))
    : row('needed', "Everyone's policies", 'Not agreed at this version yet. Asked on their next sign-in.')];
  for (const x of d.policies) {
    const senior = x.policy === 'Senior pets';
    const ask = () => db.rpc('staff_ask_pet_policy', { p_pet: p.id, p_policy: x.policy }).then(redo);
    const tablet = () => tabletPetPolicy(p, x.policy, d.client_name, () => drawPetPolicies(p, slot));
    const takeBack = () => db.rpc('staff_withdraw_pet_policy', { p_pet: p.id, p_policy: x.policy }).then(redo);
    let sub = '', btns = [];
    if (x.state === 'waiting') { sub = 'Asked' + (x.asked_by ? ' by ' + x.asked_by : '') + ' · ' + polWhen(x.asked_at) + ' · shows on their Home and at booking'; btns = [btn('Open on this tablet', tablet), btn('Take back', takeBack)]; }
    else if (x.state === 'on_file') { sub = 'Signed by ' + x.signed_as + ' · ' + polWhen(x.signed_at); btns = senior ? [] : [btn('Ask again', ask)]; }
    else if (x.state === 'needed') { sub = (p.species === 'cat' ? 'Cat' : 'Dog') + ', a senior. Shows on their Home and at booking.'; btns = [btn('Open on this tablet', tablet)]; }
    else { sub = senior ? 'Asked automatically from age ' + (p.species === 'cat' ? '11' : '8') + '.' : 'Ask if the coat is matted, even at drop-off.';
           btns = [btn(senior ? 'Ask now anyway' : 'Ask for matting OK', ask)]; }
    rows.push(row(x.state, x.policy, sub, ...btns));
  }
  slot.replaceChildren(el('div', { class: 'pol-box' }, el('p', { class: 'mini-label' }, 'Policies for this pet'), ...rows));
}
// The wording lives once, on the client site (#policy-apply-tpl); the tablet shows that same wording.
let applyTpl = null;
async function policyWording(policy) {
  if (!applyTpl) {
    try {
      const html = await (await fetch('/', { cache: 'no-cache' })).text();
      applyTpl = new DOMParser().parseFromString(html, 'text/html').getElementById('policy-apply-tpl');
    } catch (e) { applyTpl = null; }
  }
  const item = applyTpl && applyTpl.content.querySelector('[data-policy-apply="' + policy + '"]');
  if (!item) return null;
  const copy = document.importNode(item, true);
  copy.querySelectorAll('details').forEach((x) => { x.open = true; });
  copy.querySelectorAll('summary').forEach((x) => x.remove());
  return copy;
}
async function tabletPetPolicy(p, policy, clientName, after) {
  const words = await policyWording(policy);
  if (!words) { tell('Could not load the policy wording. Check the connection and try again.'); return; }
  const name = el('input', { type: 'text', value: clientName || '', 'aria-label': 'Family member\'s name', autocomplete: 'off' });
  const tick = el('input', { type: 'checkbox' });
  const signText = el('span', {});
  const fill = () => signText.replaceChildren('I, ', el('b', {}, name.value.trim() || '…'), ', have read the ' + policy + ' policy for ' + p.name + ' and agree.');
  name.addEventListener('input', fill); fill();
  const err = el('p', { class: 'error', hidden: '' });
  let close;
  const save = async () => {
    err.hidden = true;
    if (!tick.checked) { err.textContent = 'The family member ticks the box first.'; err.hidden = false; return; }
    const r = await db.rpc('staff_record_pet_policy', { p_pet: p.id, p_policy: policy, p_signed_as: name.value });
    if (r.error) { err.textContent = r.error.message; err.hidden = false; return; }
    close(); after();
  };
  close = sheet(policy + ' · ' + p.name,
    el('p', { class: 'muted' }, 'Hand the tablet to the family member to read and tick.'),
    el('div', { class: 'pol-words' }, words),
    el('label', { class: 'pol-name' }, 'Their name', name),
    el('label', { class: 'pol-sign' }, tick, signText),
    err,
    el('button', { class: 'primary', onclick: save }, 'I AGREE'));
}
// Day list: a small reminder chip on visits not started yet. Never blocks anything.
async function markPetPolicies(rows) {
  const ids = [...new Set(rows.flatMap((a) => a.appointment_items.map((i) => i.pet_id)).filter(Boolean))];
  if (!ids.length) return;
  const r = await db.rpc('staff_pet_policy_flags', { p_pets: ids });
  const flags = r.data || [];
  for (const a of rows) {
    const card = document.getElementById('appt-' + a.id);
    if (!card) continue;
    card.querySelector('.pol-row-chips')?.remove();
    if (a.arrived_at || a.status === 'done') continue;
    const mine = flags.filter((f) => a.appointment_items.some((i) => i.pet_id === f.pet));
    if (!mine.length) continue;
    const many = new Set(a.appointment_items.map((i) => i.pet_id).filter(Boolean)).size > 1;
    const chips = mine.map((f) => {
      const pet = a.appointment_items.find((i) => i.pet_id === f.pet)?.pets?.name || '';
      return el('span', { class: 'pol-chip pol-wait' }, (f.policy === 'Senior pets' ? 'SENIOR OK?' : 'MATTING OK?') + (many && pet ? ' · ' + pet : ''));
    });
    card.querySelector('.meta')?.after(el('div', { class: 'pol-row-chips' }, ...chips));
  }
}
// ---------- Flea check at check-in (Dec 20, Ellice: "check for fleas at check in") ----------
// Staff only. Fleas found: stop, keep the pet apart, family picks up, close the rest of the day (her protocol, never public).
const fleaHeld = (p) => !!p.fleas_found_at && (!p.fleas_cleared_at || new Date(p.fleas_cleared_at) < new Date(p.fleas_found_at));
function fleaCheckBox(a, again) {
  const save = async (found) => {
    if (found && !await ask('Fleas found?\n\nThis marks the pet: no new bookings until you confirm they were treated. Then: stop the groom, keep the pet apart, text the family to pick up, and use Close a day for the rest of today.')) return;
    const r = await db.rpc('staff_flea_check', { p_appointment: a.id, p_found: found });
    if (r.error) tell(r.error.message); else again();
  };
  if (a.flea_check_at) return el('div', { class: 'flea-row' + (a.fleas_found ? ' found' : '') },
    a.fleas_found ? '🚫 Fleas found at check-in (' + timeFmt.format(new Date(a.flea_check_at)) + ')' : '✓ Flea check done (' + timeFmt.format(new Date(a.flea_check_at)) + ')');
  if (a.status !== 'booked') return null;
  return el('div', { class: 'flea-row' }, el('span', {}, 'Flea check'),
    el('button', { class: 'mini', onclick: () => save(false) }, 'No fleas'),
    el('button', { class: 'mini', onclick: () => save(true) }, 'Fleas found'));
}
function fleasClearedSheet(p, after) {
  const how = segPick([['Vet record', 'Vet record'], ['Family told us', 'Family told us'], ['Checked clear', 'Checked clear']], 'Vet record');
  const msg = el('p', { class: 'error' });
  const close = sheet('Treated: OK to book ' + p.name,
    el('p', { class: 'line' }, 'How do you know ' + p.name + ' was treated?'), how.node, msg,
    el('button', { class: 'primary', onclick: async () => {
      const r = await db.rpc('staff_fleas_cleared', { p_pet: p.id, p_how: how.value });
      if (r.error) { msg.textContent = r.error.message; return; }
      close(); after();
    } }, 'Save'));
}
// ↩ Undo a cash out (Dec 30): wrong pay type or amount. Offered for 7 days; the database checks the rest.
async function undoCashOutLink(a) {
  const [pays, gw] = await Promise.all([
    db.from('payments').select('amount, method, taken_at').eq('appointment_id', a.id).order('amount', { ascending: false }),
    db.from('goodwill').select('id').eq('appointment_id', a.id)]);
  const list = pays.data || [];
  if (pays.error || (!list.length && !(gw.data || []).length)) return null;   // closed in DaySmart: nothing recorded here
  const at = list.length ? Math.max(...list.map((p) => +new Date(p.taken_at))) : +new Date(a.starts_at);
  if (Date.now() - at > 7 * 86400000) return null;
  const said = list.map((p) => money(p.amount) + ' ' + (METHOD_WORD[p.method] || p.method)).join(' + ') || 'free goodwill visit';
  return el('div', { class: 'undo-cash' }, el('span', { class: 'line' }, 'Cashed out: ' + said),
    el('button', { class: 'link', onclick: async (e) => {
      if (!await ask('Undo this cash out (' + said + ')?\n\nThe payment record is removed and the visit goes back on To cash out, so you can do it again. The client is not texted. This does not send money back on the terminal.')) return;
      e.target.disabled = true;
      const { error } = await db.rpc('staff_undo_cash_out', { p_appointment: a.id });
      if (error) { toast('Not undone: ' + (error.hint || error.message)); e.target.disabled = false; return; }
      toast('Cash out undone.');
      openCloseFor = a.id; await openDetail(a.id); load(); } }, 'Undo cash out'));
}
// Receipt (Dec 20): business name, address, phone and the GST/HST number once it's saved in Settings.
async function printReceipt(id) {
  const w = window.CrzyReceipt.open();
  const r = await db.rpc('staff_receipt', { p_appointment: id });
  if (r.error || !r.data) { if (w) w.close(); tell(r.error ? r.error.message : 'No payment recorded on this visit yet.'); return; }
  if (!window.CrzyReceipt.print(r.data, w)) tell('The print window was blocked. Allow pop-ups for this site, then tap Receipt again.');
}
async function hstControl() {
  const wrap = el('div', {});
  const st = (await db.from('app_settings').select('value').eq('key', 'business').maybeSingle()).data?.value || {};
  const input = el('input', { type: 'text', maxlength: '30', placeholder: 'e.g. 123456789 RT0001', value: st.hst_number || '' });
  const note = el('p', { class: 'line' }, st.hst_number ? 'Shown on every receipt.' : 'Not saved yet. Receipts leave the line off until you add it.');
  wrap.append(el('p', { class: 'mini-label' }, 'GST/HST number (on receipts)'),
    el('div', { class: 'acct-link' }, input, el('button', { class: 'secondary', onclick: async () => {
      const r = await db.rpc('staff_set_hst_number', { p_number: input.value });
      note.textContent = r.error ? 'Not saved: ' + r.error.message : (input.value.trim() ? 'Saved. Shown on every receipt.' : 'Cleared. Receipts leave the line off.');
      note.className = 'line' + (r.error ? ' error' : '');
    } }, 'Save')), note);
  return wrap;
}
// ---------- Incident and left behind (Dec 20, Ellice's OK) ----------
// Incident: a staff-only written record (what happened, vet needed, when and how the family was told). Never deleted.
// Left behind: a note on the visit, a chip on the family's next visit until it's given back, and an optional text.
const TOLD_WORD = { in_person: 'in person', phone: 'by phone', text: 'by text' };
async function reportSection(a, pets, section) {
  const inc = (await db.from('incidents').select('id, what, vet_needed, told_how, told_at, happened_at, pet_id').eq('appointment_id', a.id).order('happened_at')).data || [];
  const lbRow = (await db.from('appointments').select('left_behind, left_behind_returned_at').eq('id', a.id).single()).data || {};
  const petName = (id) => pets.find((p) => p.id === id)?.name;
  const told = (x) => x.told_at ? 'Family told ' + TOLD_WORD[x.told_how] + ', ' + changeWhen.format(new Date(x.told_at)) : null;
  const rows = inc.map((x) => el('div', { class: 'incident-row' },
    el('p', {}, el('strong', {}, '⚠ ' + changeWhen.format(new Date(x.happened_at)) + (petName(x.pet_id) ? ' · ' + petName(x.pet_id) : '')), ' ', x.what),
    x.vet_needed ? el('p', { class: 'line' }, 'Vet care needed.') : null,
    told(x) ? el('p', { class: 'line' }, told(x)) : el('p', { class: 'line' }, 'Family not told yet: ',
      ...Object.entries(TOLD_WORD).map(([k, w]) => el('button', { class: 'mini', onclick: async () => {
        const r = await db.rpc('staff_incident_told', { p_incident: x.id, p_told_how: k }); if (r.error) tell(r.error.message); else openDetail(a.id); } }, 'Told ' + w)))));
  return section('Incident or left behind',
    ...rows,
    lbRow.left_behind ? el('p', { class: 'line' }, '🎒 Left with us: ' + lbRow.left_behind + (lbRow.left_behind_returned_at ? ' · given back' : '')) : null,
    el('div', { class: 'btn-row' },
      el('button', { class: 'secondary', onclick: () => incidentSheet(a, pets) }, '⚠ Record an incident'),
      el('button', { class: 'secondary', onclick: () => leftBehindSheet(a) }, '🎒 Left behind')));
}
function incidentSheet(a, pets) {
  const what = el('textarea', { rows: '4', maxlength: '2000', placeholder: 'What happened, where, what you did (e.g. nail quicked, back left, stopped with styptic powder)' });
  const pet = pets.length > 1 ? segPick(pets.map((p) => [p.id, p.name]), pets[0].id) : null;
  const vet = el('input', { type: 'checkbox' });
  const how = segPick([['', 'Not yet'], ['in_person', 'In person'], ['phone', 'Phone'], ['text', 'Text']], '');
  const msg = el('p', { class: 'error' });
  const close = sheet('⚠ Record an incident',
    el('p', { class: 'line' }, 'Staff only. Keep it factual: families can ask to see their file. Saved with your name and the time, and never deleted.'),
    pet ? el('p', { class: 'mini-label' }, 'Pet') : null, pet ? pet.node : null,
    el('p', { class: 'mini-label' }, 'What happened'), what,
    el('label', { class: 'check' }, vet, ' Vet care needed'),
    el('p', { class: 'mini-label' }, 'Family told'), how.node, msg,
    el('button', { class: 'primary', onclick: async () => {
      msg.textContent = '';
      const r = await db.rpc('staff_incident_add', { p_appointment: a.id, p_pet: pet ? pet.value : (pets[0]?.id || null),
        p_what: what.value, p_vet_needed: vet.checked, p_told_how: how.value || null });
      if (r.error) { msg.textContent = r.error.message; return; }
      close(); openDetail(a.id);
    } }, 'Save'));
}
function leftBehindSheet(a) {
  const item = el('input', { type: 'text', maxlength: '120', placeholder: 'e.g. blue leash' });
  const msg = el('p', { class: 'error' });
  const save = async (text) => {
    msg.textContent = '';
    let r = await db.rpc('staff_left_behind', { p_appointment: a.id, p_item: item.value, p_text: false });
    if (!r.error && text) {
      r = await db.rpc('staff_left_behind', { p_appointment: a.id, p_item: item.value, p_text: true });
      if (!r.error) await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
    }
    if (r.error) { msg.textContent = (text ? 'Saved, but the text didn\'t go: ' : '') + r.error.message; return; }
    close(); openDetail(a.id);
  };
  const close = sheet('🎒 Left behind',
    el('p', { class: 'line' }, 'It shows on their next visit until you tap Given back. The text says: "Hi {first}, {pets} left their {item} with us. We\'ll keep it safe for your next visit, or pick it up anytime we\'re open."'),
    el('p', { class: 'mini-label' }, 'What was left'), item, msg,
    el('div', { class: 'btn-row' },
      el('button', { class: 'primary', onclick: () => save(true) }, 'Save and text them'),
      el('button', { class: 'secondary', onclick: () => save(false) }, 'Save only')));
}
// ---------- 🔁 Book again: last service and price filled in; pick how many weeks, then the day, then the time ----------
// Full service is pre-booked 6 weeks out at most; nails, monthly and Puppies & Kittens 2 are 4 (Ellice, Dec 14).
const rebookKind = (svc) => (svc && (svc.program_family || svc.category === 'nails' || svc.category === 'program') ? { max: 4, usual: 4 } : { max: 6, usual: 6 });
function drawRebook() {
  document.getElementById('rebook')?.remove();
  const again = bk.again;
  if (!again || !currentPet() || currentPet().id !== again.petId) return;
  const k = rebookKind(currentService());
  const usual = Math.min(again.rhythm || k.usual, k.max);
  const weeksFrom = (d) => Math.round((Date.parse(d) - Date.parse(again.day)) / 86400000) / 7;
  const goTo = async (d) => { day = d; await load(); };
  const chips = el('div', { class: 'week-chips' }, ...Array.from({ length: k.max }, (_, i) => i + 1).map((w) =>
    el('button', { class: (weeksFrom(day) === w ? 'on' : '') + (w === usual ? ' usual' : ''), onclick: () => goTo(addDays(again.day, w * 7)) }, String(w))));
  const first = day.slice(0, 8) + '01';
  const lead = new Date(first + 'T12:00:00Z').getUTCDay();
  const length = Math.round((Date.parse(addMonths(first, 1).slice(0, 8) + '01') - Date.parse(first)) / 86400000);
  const target = addDays(again.day, usual * 7);
  const today = todayInToronto();
  const cells = ['S', 'M', 'T', 'W', 'T', 'F', 'S'].map((d) => el('span', { class: 'rb-head' }, d));
  for (let i = 0; i < lead; i++) cells.push(el('span', {}));
  for (let n = 1; n <= length; n++) {
    const d = first.slice(0, 8) + String(n).padStart(2, '0');
    const cell = el('button', { class: (d === day ? 'on' : '') + (d === target ? ' target' : ''), onclick: () => goTo(d) }, String(n));
    cell.disabled = d < today;
    cells.push(cell);
  }
  $('times').before(el('div', { id: 'rebook' },
    el('p', { class: 'mini-label' }, 'Weeks after the last visit (usual: ' + usual + ')'), chips,
    el('div', { class: 'rb-month' },
      el('button', { class: 'link', onclick: () => goTo(addMonths(day, -1)) }, '‹'),
      el('strong', {}, monthFmt.format(torontoMidnight(first).getTime() + 12 * 3600000)),
      el('button', { class: 'link', onclick: () => goTo(addMonths(day, 1)) }, '›')),
    el('div', { class: 'rb-grid' }, ...cells),
    weeksFrom(day) > k.max ? el('p', { class: 'again-hint' }, 'This is past ' + k.max + ' weeks: a one-off at the higher price, not a schedule.') : null));
}
async function bookAgain(a) {
  const item = a.appointment_items.find((i) => i.pet_id && i.service_id) || a.appointment_items.find((i) => i.pet_id);
  const [{ data: pref }, { data: plans }] = await Promise.all([
    db.from('client_preferences').select('how_often').eq('client_id', a.client_id).maybeSingle(),
    db.from('schedule_plans').select('interval_weeks').eq('pet_id', item.pet_id).in('status', ['approved', 'booked']).order('created_at', { ascending: false }).limit(1)]);
  const rhythm = Number(plans?.[0]?.interval_weeks) || Number(pref?.how_often) || null;
  closeDetail();
  view = 'list'; remember('view', view);
  $('new-appt').click();
  await chooseClient({ id: a.client_id, first_name: a.clients?.first_name, last_name: a.clients?.last_name, phone: a.clients?.phone });
  await loadPets(item.pet_id);
  // Visits copied from DaySmart have no service link yet: match the menu by name instead.
  const norm = (t) => (t || '').toLowerCase().replace(/\s+/g, ' ').trim();
  const byName = (n) => bk.services.find((x) => norm(x.name) === n)?.id;
  let svc = item.service_id && [...$('service').options].some((o) => o.value === item.service_id) ? item.service_id : null;
  svc = svc || byName(norm(item.description)) || (/^nail trim( program|, up to 8-week plan)?$/.test(norm(item.description)) ? byName('monthly nail trim program') : null);
  if (svc && ![...$('service').options].some((o) => o.value === svc)) svc = null;
  if (svc) $('service').value = svc;
  const last = dayOf(a.starts_at);
  bk.again = { day: last, petId: item.pet_id, serviceId: svc, rhythm,
    price: Number(item.final_price ?? item.quoted_price) || 0, late: /catch-up|reset/i.test(item.notes || '') };
  const k = rebookKind(currentService());
  const due = addDays(last, Math.min(rhythm || k.usual, k.max) * 7);
  day = due > todayInToronto() ? due : todayInToronto();
  await load();
  const groomer = a.appointment_staff[0]?.staff_id;
  const seg = groomer && $('groomer-seg').querySelector('[data-v="' + groomer + '"]');
  if (seg && !$('groomer-row').hidden) seg.click();
  // A note above the times that the booking form doesn't overwrite.
  document.getElementById('again-hint')?.remove();
  if (!svc) $('times').before(el('p', { id: 'again-hint', class: 'again-hint' },
    '🔁 Pick the service: last time was "' + (item.description || '').replace(/\s+/g, ' ') + '" (from DaySmart, not on the new menu).'));
  $('booking').scrollIntoView({ behavior: 'smooth' });
}
// ---------- 📜 History of this visit: moves, cancels, no-shows, fees (paste-in 92) ----------
// Written by the database the moment anything changes. "We asked for this" marks a move or cancel
// as the salon's idea, so it never counts against the client (VIP, reliability).
const changeWhen = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
const SOURCE_WORD = { staff: 'by staff', client: 'by the client', daysmart: 'DaySmart copy', system: 'automatic' };
const FEE_WORD = { cancellation_fee: 'Late-cancellation fee', no_show_fee: 'No-show fee', late_fee: 'Late fee', late_pickup_fee: 'Late pickup fee', other: 'Fee' };
async function visitHistory(a, section) {
  const [vc, pc] = await Promise.all([
    db.from('visit_changes').select('id, kind, at, old_starts_at, new_starts_at, notice_hours, fee_kind, fee_amount, fee_status, reason, source, salon_asked')
      .eq('appointment_id', a.id).order('at'),
    db.from('price_changes').select('what, old_price, new_price, reason, note, changed_at, staff ( display_name )').eq('appointment_id', a.id).order('changed_at')]);
  // Price edits live here now (the separate "Price changes" list under More was removed, Dec 11).
  const data = [...(vc.error ? [] : vc.data || []),
    ...(pc.error ? [] : pc.data || []).map((c) => ({ kind: 'price', at: c.changed_at, ...c }))].sort((x, y) => new Date(x.at) - new Date(y.at));
  if (!data.length) return null;
  const notice = (h) => h == null ? '' : h >= 48 ? Math.round(h / 24) + ' days notice' : Math.max(0, Math.round(h)) + ' h notice';
  const rows = data.map((c) => {
    let text;
    if (c.kind === 'moved') text = '↪ Moved ' + changeWhen.format(new Date(c.old_starts_at)) + ' → ' + changeWhen.format(new Date(c.new_starts_at));
    else if (c.kind === 'cancelled') text = '✖ Cancelled' + (c.reason ? ' (' + c.reason + ')' : '');
    else if (c.kind === 'no_show') text = '🚫 No-show';
    else if (c.kind === 'restored') text = '↩ Put back on the calendar';
    else if (c.kind === 'cash_out_undone') text = '↩ Cash out undone' + (c.reason ? ' (' + c.reason + ')' : '');
    else if (c.kind === 'price') text = '💲 Price ' + money(c.old_price) + ' → ' + money(c.new_price) + (c.what ? ' · ' + c.what : '') + (c.reason ? ' · ' + c.reason + (c.note ? ': ' + c.note : '') : '');
    else text = '💲 ' + (FEE_WORD[c.fee_kind] || 'Fee') + ' ' + money(c.fee_amount) + (c.fee_status === 'waived' ? ' (waived)' : c.fee_status === 'paid' ? ' (paid)' : c.fee_status === 'applied' ? ' (added to a visit bill)' : '')
      + (c.reason ? ' · ' + c.reason : '');
    const meta = [changeWhen.format(new Date(c.at)), ['moved', 'cancelled'].includes(c.kind) ? notice(c.notice_hours) : '', c.kind === 'price' ? (c.staff?.display_name || '') : SOURCE_WORD[c.source] || ''].filter(Boolean).join(' · ');
    const ours = ['moved', 'cancelled'].includes(c.kind) && c.source !== 'daysmart'
      ? el('button', { class: 'chip' + (c.salon_asked ? ' on' : ''), title: 'Our idea: never counts against the client',
          onclick: async (e) => { e.target.disabled = true;
            const r = await db.rpc('staff_change_ours', { p_change: c.id, p_on: !c.salon_asked });
            if (r.error) { toast('Could not save: ' + r.error.message); e.target.disabled = false; return; }
            c.salon_asked = !c.salon_asked; e.target.classList.toggle('on', c.salon_asked); e.target.disabled = false; } },
        'We asked for this') : null;
    return el('div', { class: 'line-item small history-row' }, el('span', {}, el('b', {}, text), el('br'), el('span', { class: 'muted' }, meta)), ours);
  });
  return section('📜 History of this visit', ...rows);
}
// ---------- Actual times, set or fixed after the visit ----------
// Same rules as the Start/Done buttons: your own line always; Ellice can also do Shauntra's.
// The database checks this too, and that Done comes after Start.
const hhmm = (iso) => { const d = new Date(iso); return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0'); };
function atTime(dayIso, hm) {
  const d = new Date(dayIso); const [h, m] = hm.split(':').map(Number);
  d.setHours(h, m, 0, 0); return d.toISOString();
}
function timesSection(a, section) {
  if (!canTrack(a)) return null;
  const why = el('input', { type: 'text', maxlength: '300', value: a.start_reason || '', placeholder: 'Optional, e.g. client late, cleanup break' });
  const booked = minutesBetween(a.starts_at, a.ends_at);
  const missing = !a.arrived_at && !a.ready_at && new Date(a.ends_at) < new Date();
  const here = el('input', { type: 'time', step: 300, value: a.arrived_at ? hhmm(a.arrived_at) : '' });
  const ready = el('input', { type: 'time', step: 300, value: a.ready_at ? hhmm(a.ready_at) : '' });
  const gone = el('input', { type: 'time', step: 300, value: a.picked_up_at ? hhmm(a.picked_up_at) : '' });
  const msg = el('p', { class: 'error' });
  const took = el('p', { class: 'muted' });
  const showTook = () => {
    if (!here.value || !ready.value) { took.textContent = 'Booked for ' + booked + ' min.'; return; }
    const mins = minutesBetween(atTime(a.starts_at, here.value), atTime(a.starts_at, ready.value));
    took.textContent = mins > 0 ? 'Start to ready: ' + mins + ' min (booked ' + booked + ').' : '';
  };
  for (const i of [here, ready]) i.addEventListener('input', showTook);
  showTook();
  const save = async () => {
    msg.textContent = '';
    if (ready.value && here.value && ready.value <= here.value) { msg.textContent = 'Ready has to be after the start.'; return; }
    if (gone.value && ready.value && gone.value < ready.value) { msg.textContent = 'Picked up can\'t be before Ready.'; return; }
    const at = (v) => (v ? atTime(a.starts_at, v) : null);
    const { error } = await db.rpc('staff_fix_visit_times', { p_appointment: a.id, p_arrived: at(here.value), p_ready: at(ready.value), p_picked_up: at(gone.value), p_reason: why.value });
    if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
    openDetail(a.id); load();
  };
  const helped = (a.visit_help || []).filter((h) => h.ended_at).map((h) =>
    el('p', { class: 'muted' }, '🤝 ' + ((teamList.find((m) => m.id === h.staff_id) || {}).display_name || 'Helper') + ' helped ' + minutesBetween(h.started_at, h.ended_at) + ' min'));
  return section(missing ? '⏱ Times: not recorded yet' : '⏱ Times',
    el('div', { class: 'row3' },
      el('label', { class: 'mini-label' }, 'Started', here),
      el('label', { class: 'mini-label' }, '🐾 Ready', ready),
      el('label', { class: 'mini-label' }, '👋 Picked up', gone)),
    el('label', { class: 'mini-label' }, 'Why the start moved (optional)', why),
    took, ...helped,
    el('div', { class: 'rc-buttons' },
      el('button', { class: 'link', type: 'button', onclick: () => { here.value = hhmm(a.starts_at); ready.value = hhmm(a.ends_at); showTook(); } }, 'Fill in the booked times'),
      el('button', { class: 'secondary', type: 'button', onclick: save }, 'Save times')),
    msg);
}

// Colour key under the day, so the colours never have to be memorised.
// ---------- editing a booked appointment ----------
// Every change goes through the database's own checks (schedule rules, who can do
// what). Prices: the system's price is the default; changing it by hand is a
// deliberate extra step with a reason, and every change is logged.
const PRICE_REASONS = ['Goodwill', 'Vet staff', 'Trade', 'Care case', 'Fixing a mistake', 'Other'];
// Goodwill visits (SH-18): recorded at Cash out so the full value is kept and the value given shows in Reports.
const GOODWILL_REASONS = [['program', 'Goodwill program'], ['care_case', 'Care case'], ['vet_staff', 'Vet staff'], ['trade', 'Trade'], ['other', 'Other']];
const GOODWILL_WORD = Object.fromEntries(GOODWILL_REASONS);
const HST = 0.13;
// How clients pay (Ellice, Dec 17): no Amex or Discover.
const PAY_METHODS = [['debit', 'Debit'], ['visa', 'Visa'], ['mastercard', 'Mastercard'], ['cash', 'Cash'], ['etransfer', 'e-Transfer']];
// 🎁 Paying part or all with a gift card (SH-19 part 3, Dec 18). Look the card up, take up to the bill from it;
// the rest is paid the usual way. The database checks the balance again (and locks the card) when it's saved.
const gcCore = (x) => String(x || '').toUpperCase().replace(/[^A-Z0-9]/g, '').replace(/^CZ/, '');
function giftCardPart(billNow, onChange) {
  const on = el('input', { type: 'checkbox' });
  const code = el('input', { placeholder: 'Card code, e.g. CZ-7K4M2Q', maxlength: '12', autocapitalize: 'characters', autocomplete: 'off' });
  const amt = el('input', { type: 'number', step: '0.01', min: '0', value: '0.00' });
  const info = el('p', { class: 'line' });
  let card = null;
  const check = async () => {
    card = null; amt.value = '0.00';
    const want = gcCore(code.value);
    if (want.length !== 6) { info.textContent = 'A code has 6 letters and numbers after CZ-.'; onChange(); return; }
    info.textContent = 'Checking…';
    const { data, error } = await db.rpc('staff_gift_cards', { p_q: want });
    const hit = (data || []).find((g) => gcCore(g.code) === want);
    if (error || !hit) { info.textContent = error ? 'Could not check: ' + (error.hint || error.message) : 'No gift card has that code. Check the card.'; onChange(); return; }
    card = hit;
    info.textContent = hit.code + ' has ' + money(hit.balance) + ' left' + (hit.for ? ' · for ' + hit.for : '') + '.';
    amt.value = Math.max(0, Math.min(Number(hit.balance), billNow())).toFixed(2);
    onChange();
  };
  const box = el('div', { class: 'goodwill-box', hidden: true },
    el('div', { class: 'add-product-row' }, code, el('button', { class: 'secondary', onclick: check }, 'Check')),
    info, el('label', { class: 'mini-label' }, 'Take from the card', amt),
    el('p', { class: 'line' }, 'The rest is paid below. HST is charged on the bill as usual.'));
  on.addEventListener('change', () => { box.hidden = !on.checked; if (!on.checked) { card = null; amt.value = '0.00'; info.textContent = ''; } onChange(); });
  amt.addEventListener('input', onChange);
  code.addEventListener('keydown', (e) => { if (e.key === 'Enter') check(); });
  const used = () => (on.checked && card ? Math.max(0, Math.round(Number(amt.value || 0) * 100) / 100) : 0);
  return {
    node: el('div', {}, el('label', { class: 'check' }, on, ' 🎁 Paying with a gift card'), box),
    used,
    // A problem to show before saving, or null.
    problem: () => {
      if (!on.checked) return null;
      if (!card) return 'Check the gift card code first (or untick gift card).';
      if (used() <= 0) return 'Type how much to take from the gift card.';
      if (used() > Number(card.balance) + 0.004) return 'The card only has ' + money(card.balance) + ' left.';
      if (used() > billNow() + 0.004) return 'Take no more than the bill (' + money(billNow()) + ') from the card.';
      return null;
    },
    payment: () => (used() > 0 ? { amount: used(), method: 'gift_card', gift_card: card.code } : null),
  };
}
async function ensureServices() {
  if (!bk.services.length) {
    const { data } = await db.from('services').select('id, name, species, category, base_price, alacarte_price, program_family, planned_minutes, active, sort_order').eq('active', true).order('sort_order');
    bk.services = data || [];
  }
  return bk.services;
}
// Type to search: a search box that filters big tappable rows as you type (services, products).
function searchPick(items, { placeholder = 'Type to search', value = null, onchange = null } = {}) {
  let picked = value;
  const input = el('input', { type: 'search', class: 'pick-search', placeholder, autocomplete: 'off' });
  const list = el('div', { class: 'pick-list', role: 'listbox' });
  const draw = () => {
    const words = input.value.toLowerCase().split(/\s+/).filter(Boolean);
    const hits = items.filter((x) => words.every((w) => (x.label + ' ' + (x.group || '')).toLowerCase().includes(w)));
    list.replaceChildren(...(hits.length ? hits.map((x) =>
      el('button', { type: 'button', class: 'pick-row' + (x.id === picked ? ' on' : ''), role: 'option',
        onclick: () => { picked = x.id; draw(); if (onchange) onchange(picked); } },
        el('span', { class: 'pick-name' }, x.label), x.sub ? el('span', { class: 'pick-sub' }, x.sub) : null))
      : [el('p', { class: 'muted' }, words.length ? 'Nothing matches "' + input.value + '".' : 'Nothing to pick from yet.')]));
    const on = list.querySelector('.on'); if (on && !words.length) on.scrollIntoView({ block: 'nearest' });
  };
  input.addEventListener('input', draw);
  draw();
  return { node: el('div', { class: 'pick' }, input, list),
    get value() { return picked; }, set value(v) { picked = v; draw(); } };
}
// A row of buttons where one is on (handling level, timing, dog or cat).
function segPick(options, value) {
  let picked = value;
  const node = el('div', { class: 'seg seg-pick' });
  const draw = () => node.replaceChildren(...options.map(([v, t]) =>
    el('button', { type: 'button', class: String(v) === String(picked) ? 'on' : '', onclick: () => { picked = v; draw(); } }, t)));
  draw();
  return { node, get value() { return picked; }, set value(v) { picked = v; draw(); } };
}
// ---------- Handling level from the pet profile (Ellice, Dec 21) ----------
// A pet's usual level fills in on every booking; senior or nervous pets get a one-tap suggestion
// staff can apply or decline. Staff can always change the level per visit and at checkout.
const LEVEL_HELP = '1: a little more time or care · 2: hands-on support most of the visit (can\'t stand alone, limited sight or hearing, very anxious) · 3: constant support and breaks, or a second person.';
const LEVEL_NAMES = ['None', 'Level 1 (+$25)', 'Level 2 (+$50)', 'Level 3 (+$75)'];
const SENIOR_YEARS = { dog: 8, cat: 11 };
function petYears(p) {
  if (!p?.birth_date) return null;
  return Math.floor((Date.now() - new Date(p.birth_date + 'T12:00:00Z')) / (365.25 * 86400000));
}
// Why a pet with no usual level might need one: senior age (dogs 8+, cats 11+) or nervous traits.
function levelReasons(p) {
  if (!p) return [];
  const why = [];
  const yrs = petYears(p);
  const traits = Array.isArray(p.traits) ? p.traits : [];
  if (yrs != null && yrs >= (SENIOR_YEARS[p.species] || 99)) why.push('senior, ' + yrs + ' years');
  else if (traits.includes('Senior')) why.push('senior');
  const nervous = traits.filter((t) => /^Nervous of |^Startles easily$/.test(t));
  if (nervous.length) why.push(nervous.join(', ').toLowerCase());
  return why;
}
// Pets read with their usual level; falls back if the database doesn't have the column yet.
async function petsWithLevel(cols, filter) {
  const res = await filter(db.from('pets').select(cols + ', usual_level, usual_level_note, birth_date, traits'));
  return res.error ? await filter(db.from('pets').select(cols)) : res;
}
// Pick the weight band that fits the pet, among services sharing the same name before ", up to N lb" / ", over N lb".
const BAND_RE = /^(.*?)(?:,\s*|\s+)(?:dog\s+)?(up to|over)\s+(\d+)\s*lb$/i;
function bandFamily(name) { const m = BAND_RE.exec(name || ''); return m ? m[1] : name; }
function bandPick(list, service, weight) {
  if (!service || !weight) return null;
  const fam = bandFamily(service.name);
  const sibs = list.filter((s) => bandFamily(s.name) === fam && s.species === service.species);
  if (sibs.length < 2) return null;
  const bands = sibs.map((s) => {
    const m = BAND_RE.exec(s.name);
    return { s, kind: m ? m[2].toLowerCase() : 'up to', lb: m ? Number(m[3]) : null };
  });
  const overs = bands.filter((b) => b.kind === 'over');
  const minOver = overs.length ? Math.min(...overs.map((b) => b.lb)) : null;
  for (const b of bands) if (b.lb == null) b.lb = minOver; // an unbanded sibling is the smallest size
  const ups = bands.filter((b) => b.kind === 'up to' && b.lb != null).sort((x, y) => x.lb - y.lb);
  const fit = ups.find((b) => weight <= b.lb) || overs.sort((x, y) => y.lb - x.lb).find((b) => weight > b.lb);
  return fit ? fit.s : null;
}
function editControls(a, pets, opts = {}) {
  const panel = el('div');
  const msg = el('p', { class: 'error' });
  const run = async (fn, args) => {
    msg.textContent = '';
    const { error } = await db.rpc(fn, args);
    if (error) {
      msg.textContent = error.message;
      // A scheduling rule says no: warn, then staff can go ahead (Ellice, Dec 18: staff can override anything).
      if (['add_item', 'change_item_service', 'set_appointment_length'].includes(fn) && /would go past .* hours|has to finish by|does not work at that time|outside opening hours|starts no later than|more than \d+ cats|more than \d+ working days|has personal time/i.test(error.message)) {
        msg.replaceChildren('⚠ ' + error.message + ' ',
          el('button', { class: 'secondary anyway-btn', onclick: () => run(fn + '_anyway', args) }, 'Book anyway'));
      }
      return false;
    }
    panel.replaceChildren();
    if (opts.after) { opts.after(); return true; }
    await openDetail(a.id); load(); return true;
  };
  const box = (...kids) => { panel.replaceChildren(el('div', { class: 'confirm edit-box' }, ...kids, msg,
    el('button', { class: 'chip never-mind', onclick: () => panel.replaceChildren() }, 'Never mind'))); panel.scrollIntoView({ block: 'nearest', behavior: 'smooth' }); };
  const price = (i) => Number(i.quoted_price || 0);
  const clientPets = async () => (await petsWithLevel('id, name, species', (q) => q.eq('client_id', a.client_id).eq('status', 'active').order('name'))).data || pets;

  const lineRows = a.appointment_items.map((i) => el('div', { class: 'edit-line' },
    el('div', { class: 'edit-line-name' }, (i.pets ? petIcon(i.pets.species) + ' ' + i.pets.name + ' · ' : '') + i.description + ' · ' + money(i.quoted_price)),
    el('div', { class: 'small-actions' },
      el('button', { class: 'chip', onclick: () => changeService(i) }, 'Service'),
      el('button', { class: 'chip', onclick: () => changePrice(i) }, 'Price'),
      el('button', { class: 'chip', onclick: () => changePet(i) }, 'Pet'),
      a.appointment_items.length > 1 ? el('button', { class: 'chip', onclick: () => box(el('p', {}, 'Remove "' + i.description + '" from this appointment?'),
        el('button', { class: 'secondary', onclick: () => run('remove_item', { p_item: i.id }) }, 'Yes, remove it')) }, 'Remove') : null)));

  async function autoTiming(select, petId, serviceId) {
    const { data: e } = await db.rpc('staff_estimate', { p_pet: petId, p_service: serviceId, p_day: dayOf(a.starts_at) });
    if (e) select.value = String(e.daysLate < 8 ? 0 : e.daysLate <= 28 ? 10 : 40);
  }
  async function serviceFields(species, startLevel = 0) {
    const list = (await ensureServices()).filter((s) => (s.species === 'any' || s.species === species) && s.category !== 'retail');
    const level = segPick([[0, 'None'], [1, 'Level 1 +$25'], [2, 'Level 2 +$50'], [3, 'Level 3 +$75']], startLevel);
    const timing = segPick([[0, 'On schedule'], [10, 'Catch-up +22%'], [40, 'Reset +55%']], 0);
    const sel = searchPick(list.map((s) => ({ id: s.id, label: s.name, sub: svcPrice(s), group: CATEGORY_NAMES[s.category] || '' })),
      { placeholder: 'Type a service name', value: list[0]?.id || null, onchange: (v) => { if (sel.petId) autoTiming(timing, sel.petId, v); } });
    return { sel, level, timing, nodes: [el('p', { class: 'mini-label' }, 'Service'), sel.node, el('p', { class: 'mini-label' }, 'Handling level'), level.node,
      el('p', { class: 'line level-help' }, LEVEL_HELP + (startLevel ? ' Filled in from the pet\'s usual level.' : '')),
      el('p', { class: 'mini-label' }, 'Timing'), timing.node, el('p', { class: 'line' }, 'The system works out the price.')] };
  }
  // Pick one of the client's pets with big buttons, or add a brand new pet right here.
  function petPick(all, value, onchange) {
    let picked = value;
    const tiles = el('div', { class: 'pick-pets' });
    const form = el('div', { class: 'new-pet-inline', hidden: true });
    const draw = () => tiles.replaceChildren(
      ...all.map((p) => el('button', { type: 'button', class: 'tile' + (p.id === picked ? ' on' : ''), onclick: () => { picked = p.id; draw(); onchange(picked); } },
        el('span', { class: 'tile-main' }, petIcon(p.species) + ' ' + p.name))),
      el('button', { type: 'button', class: 'tile new-tile', onclick: () => { form.hidden = !form.hidden; if (!form.hidden) name.focus(); } }, '+ New pet'));
    const name = el('input', { placeholder: 'Pet\'s name', maxlength: '60' });
    const kind = segPick([['dog', 'Dog'], ['cat', 'Cat']], 'dog');
    const weight = el('input', { type: 'number', min: '0', step: '0.1', placeholder: 'Weight in lb (optional)' });
    const err = el('p', { class: 'error' });
    form.append(el('p', { class: 'mini-label' }, 'New pet for this client'), name, kind.node, weight, err,
      el('button', { type: 'button', class: 'secondary', onclick: async () => {
        err.textContent = '';
        if (!name.value.trim()) { err.textContent = 'Add the pet\'s name.'; return; }
        const { data, error } = await db.from('pets').insert({ client_id: a.client_id, name: name.value.trim(), species: kind.value,
          weight_lbs: weight.value ? Number(weight.value) : null }).select('id, name, species').single();
        if (error) { err.textContent = error.message; return; }
        all.push(data); picked = data.id; form.hidden = true; name.value = ''; weight.value = ''; draw(); onchange(picked);
      } }, 'Save pet'));
    draw();
    return { node: el('div', {}, tiles, form), get value() { return picked; }, species: () => all.find((p) => p.id === picked)?.species || 'dog' };
  }
  async function changeService(i) {
    const usual = i.pet_id ? (await db.from('pets').select('usual_level').eq('id', i.pet_id).maybeSingle()).data?.usual_level || 0 : 0;
    const f = await serviceFields(i.pets?.species || 'dog', usual);
    if (i.service_id) f.sel.value = i.service_id;
    f.sel.petId = i.pet_id;
    if (i.pet_id) autoTiming(f.timing, i.pet_id, f.sel.value);
    box(el('p', {}, el('strong', {}, 'Change service')), ...f.nodes,
      el('button', { class: 'secondary', onclick: () => run('change_item_service', { p_item: i.id, p_service: f.sel.value, p_needs_level: Number(f.level.value), p_days_late: Number(f.timing.value) }) }, 'Save service'));
  }
  // Add a pet: another of this client's pets (or a brand new one) joins the visit with its own service.
  async function addPet() {
    const on = new Set(a.appointment_items.map((i) => i.pet_id).filter(Boolean));
    return addService((await clientPets()).filter((p) => !on.has(p.id)), 'Add a pet to this visit');
  }
  // Add a take-home product to the visit's bill (same step Cash out uses).
  async function addProductBox() {
    const products = (await ensureServices()).filter((x) => x.category === 'retail');
    if (!products.length) { box(el('p', {}, 'No take-home products are on the menu yet.')); return; }
    const sel = searchPick(products.map((x) => ({ id: x.id, label: x.name.replace(/ \(take home\)$/, ''), sub: money(x.base_price) })),
      { placeholder: 'Type a product name', value: products[0].id });
    const qty = segPick([[1, '1'], [2, '2'], [3, '3'], [4, '4'], [5, '5']], 1);
    box(el('p', {}, el('strong', {}, 'Add a product')), sel.node,
      el('p', { class: 'mini-label' }, 'How many'), qty.node,
      el('p', { class: 'line' }, 'It goes on this visit\'s bill. The visit does not get longer.'),
      el('button', { class: 'secondary', onclick: () => run('staff_add_product', { p_appointment: a.id, p_service: sel.value, p_qty: Number(qty.value) }) }, 'Add product'));
  }
  async function addService(only, title) {
    const all = Array.isArray(only) ? only : await clientPets();
    let f = null;
    const slot = el('div', {});
    const fill = async () => {
      if (!pet.value) { f = null; slot.replaceChildren(el('p', { class: 'line' }, all.length ? 'Pick a pet first.' : 'Every pet on file is already on this visit. Tap "+ New pet" to add another.')); return; }
      f = await serviceFields(pet.species(), all.find((p) => p.id === pet.value)?.usual_level || 0); f.sel.petId = pet.value;
      slot.replaceChildren(...f.nodes); autoTiming(f.timing, pet.value, f.sel.value);
    };
    const pet = petPick(all, all[0]?.id || null, fill);
    await fill();
    box(el('p', {}, el('strong', {}, title || 'Add a service or add-on')), el('p', { class: 'mini-label' }, 'Pet'), pet.node, slot,
      el('p', { class: 'line' }, 'The appointment gets longer by the service\'s booked time.'),
      el('button', { class: 'secondary', onclick: () => {
        if (!f || !pet.value || !f.sel.value) { msg.textContent = 'Pick a pet and a service first.'; return; }
        run('add_item', { p_appointment: a.id, p_pet: pet.value, p_service: f.sel.value, p_needs_level: Number(f.level.value), p_days_late: Number(f.timing.value) });
      } }, 'Add it'));
  }
  function changePrice(i) {
    const amount = el('input', { type: 'number', step: '0.01', min: '0', value: price(i).toFixed(2) });
    const reason = el('select', {}, el('option', { value: '' }, 'Pick a reason...'), ...PRICE_REASONS.map((r) => el('option', { value: r }, r)));
    const note = el('input', { placeholder: 'Note (needed for "Other")' });
    const summary = el('p', { class: 'price-was' });
    const gwHint = el('p', { class: 'line', hidden: true }, '🤝 Free or reduced for goodwill? Leave the price as it is and tick "Goodwill visit" in Cash out instead, so the full value shows in Reports.');
    reason.addEventListener('change', () => { gwHint.hidden = !['Goodwill', 'Care case', 'Vet staff', 'Trade'].includes(reason.value); });
    const show = () => { summary.textContent = 'Was ' + money(price(i)) + '  →  now ' + money(Number(amount.value || 0)); };
    amount.addEventListener('input', show); show();
    box(el('p', {}, el('strong', {}, 'Change the price'), ' (' + i.description + ')'),
      el('p', { class: 'line' }, 'The system price is ' + money(price(i)) + '. A change is saved with your name and reason and shows on the Price changes list. A higher price needs the client\'s OK: you\'ll be asked for it next.'),
      el('label', { class: 'mini-label' }, 'New price', amount), el('label', { class: 'mini-label' }, 'Reason', reason), gwHint, note, summary,
      el('button', { class: 'secondary', onclick: () => {
        if (!reason.value) { msg.textContent = 'Pick a reason first.'; return; }
        run('change_price', { p_item: i.id, p_new_price: Number(amount.value), p_reason: reason.value, p_note: note.value || null });
      } }, 'Confirm new price'));
  }
  async function changePet(i) {
    const pet = petPick(await clientPets(), i.pet_id || null, () => {});
    box(el('p', {}, el('strong', {}, 'Which pet is "' + i.description + '" for?')), pet.node,
      el('button', { class: 'secondary', onclick: () => { if (pet.value) run('change_item_pet', { p_item: i.id, p_pet: pet.value }); } }, 'Save pet'));
  }
  function changeLength() {
    const mins = el('input', { type: 'number', step: '5', min: '5', value: String(minutesBetween(a.starts_at, a.ends_at)) });
    box(el('p', {}, el('strong', {}, 'Booked length (minutes)')), mins,
      el('p', { class: 'line' }, 'Starts at ' + timeFmt.format(new Date(a.starts_at)) + '. The schedule rules are checked again.'),
      el('button', { class: 'secondary', onclick: () => run('set_appointment_length', { p_appointment: a.id, p_minutes: Number(mins.value) }) }, 'Save length'));
  }
  async function changeGroomer() {
    const { data } = await db.from('staff').select('id, display_name').eq('active', true).order('display_name');
    const current = new Set(a.appointment_staff.map((s) => s.staff_id));
    const boxes = (data || []).map((s) => { const c = el('input', { type: 'checkbox', value: s.id }); c.checked = current.has(s.id);
      return el('label', { class: 'check ' + (s.display_name === 'Shauntra' ? 'shauntra' : 'ellice') }, c, ' ' + s.display_name); });
    box(el('p', {}, el('strong', {}, 'Who is doing this appointment?')), ...boxes,
      el('button', { class: 'secondary', onclick: () => run('change_groomers', { p_appointment: a.id,
        p_staff: boxes.map((b) => b.querySelector('input')).filter((c) => c.checked).map((c) => c.value) }) }, 'Save'));
  }
  function changeNote() {
    const t = el('textarea', { rows: '3' }); t.value = a.notes || '';
    box(el('p', {}, el('strong', {}, 'Appointment note')), t,
      el('button', { class: 'secondary', onclick: () => run('set_appointment_notes', { p_appointment: a.id, p_notes: t.value }) }, 'Save note'));
  }
  async function closeOut() {
    const full = a.appointment_items.reduce((t, i) => t + price(i), 0);
    const retailIds = new Set((await ensureServices()).filter((x) => x.category === 'retail').map((x) => x.id));
    const prodSub = a.appointment_items.filter((i) => retailIds.has(i.service_id)).reduce((t, i) => t + price(i), 0);
    const fullSvc = Math.round((full - prodSub) * 100) / 100;
    // Goodwill: the lines keep their full price; the client pays the agreed price (before HST, 0 = free) plus any products.
    const gwOn = el('input', { type: 'checkbox' });
    const gwReason = el('select', {}, ...GOODWILL_REASONS.map(([v, t]) => el('option', { value: v }, t)));
    const gwPrice = el('input', { type: 'number', step: '0.01', min: '0', max: fullSvc.toFixed(2), value: '0' });
    const gwNote = el('input', { placeholder: 'Note (needed for "Other")', maxlength: '300' });
    const gwBox = el('div', { class: 'goodwill-box', hidden: true },
      el('label', { class: 'mini-label' }, 'Why', gwReason),
      el('label', { class: 'mini-label' }, 'Their price before HST (0 = free; full price ' + money(fullSvc) + ')', gwPrice), gwNote,
      el('p', { class: 'line' }, 'The visit keeps its full price, so Reports show the value given. Products are charged as usual.'));
    const gwCharged = () => Math.min(Math.max(Number(gwPrice.value || 0), 0), fullSvc);
    const subNow = () => gwOn.checked ? gwCharged() + prodSub : full;
    const taxNow = () => Math.round(subNow() * HST * 100) / 100;
    const subCell = el('strong', {}, money(full)), taxCell = el('strong', {}, money(taxNow()));
    // Open fees (late cancel, no-show…) go on this bill, ticked by default. Fees made since paste-in 101 already include their HST.
    const feeRes = await db.from('balances').select('id, kind, amount, created_at').eq('client_id', a.client_id).eq('status', 'open').order('created_at');
    const feeTicks = (feeRes.data || []).map((f) => {
      const c = el('input', { type: 'checkbox', value: f.id }); c.checked = true;
      return { f, c, row: el('label', { class: 'd-row fee-row' }, c,
        el('span', {}, (FEE_WORD[f.kind] || 'Fee') + ' · ' + shortDayFmt.format(new Date(f.created_at))), el('strong', {}, money(f.amount))) };
    });
    // Late pickup (Dec 19): picked up after the pickup time = the fee on this bill, ticked. Untick = "No fee this time" with a reason.
    let lp = null, lpTick = null, lpWhen = null;
    const lpBox = el('div', { class: 'goodwill-box pickup-box', hidden: true });
    if (a.ready_at && a.pickup_due_at) {
      const r = await db.rpc('staff_late_pickup_check', { p_appointment: a.id, p_picked_up: new Date().toISOString() });
      if (!r.error && r.data && !r.data.recorded) lp = r.data;
    }
    if (lp) {
      lpWhen = el('input', { type: 'time', step: 60, value: hhmm(a.picked_up_at || new Date()) });
      const lpWhy = el('p', { class: 'line' });
      const lpReason = el('input', { placeholder: 'Why no fee this time? (required)', maxlength: '300', hidden: true });
      const c = el('input', { type: 'checkbox' }); c.checked = !!lp.late;
      const amt = el('strong', {});
      lpTick = { f: { id: null, amount: 0 }, c, lpReason, row: el('label', { class: 'd-row fee-row' }, c, el('span', {}, 'Late pickup fee · today'), amt) };
      const show = () => {
        lpTick.f.amount = lp.late ? Number(lp.fee) : 0;
        amt.textContent = money(lpTick.f.amount);
        lpTick.row.hidden = !lp.late;
        lpWhy.textContent = lp.why || '';
        lpReason.hidden = !lp.late || c.checked;
      };
      lpWhen.addEventListener('change', async () => {
        if (!lpWhen.value) return;
        const r = await db.rpc('staff_late_pickup_check', { p_appointment: a.id, p_picked_up: atTime(a.ready_at, lpWhen.value) });
        if (!r.error && r.data) { const was = lp.late; lp = r.data; if (lp.late && !was) c.checked = true; show(); refresh(); }
      });
      c.addEventListener('change', show);
      show();
      lpBox.append(el('p', { class: 'line' }, '⏰ Pickup time was ' + timeFmt.format(new Date(lp.due_at)) + ' (one hour after the ready text).'),
        el('label', { class: 'mini-label' }, '👋 Picked up at', lpWhen), lpWhy, lpTick.row,
        el('p', { class: 'line' }, 'Untick for "No fee this time" and add why.'), lpReason);
      lpBox.hidden = false;
      feeTicks.push(lpTick);
    }
    const feesOn = () => feeTicks.filter((t) => t.c.checked).reduce((x, t) => x + Number(t.f.amount), 0);
    const billNow = () => Math.round((subNow() + taxNow() + feesOn()) * 100) / 100;
    const totalCell = el('strong', {}, money(billNow()));
    // Take-home products (the menu's retail items). Adding one reopens Cash out with the new total.
    const products = (await ensureServices()).filter((x) => x.category === 'retail');
    const prodSel = el('select', {}, ...products.map((x) => el('option', { value: x.id }, x.name.replace(/ \(take home\)$/, '') + ' · ' + money(x.base_price))));
    const qty = el('input', { type: 'number', min: '1', max: '20', step: '1', value: '1', class: 'qty' });
    const addProduct = async () => { openCloseFor = a.id; if (!(await run('staff_add_product', { p_appointment: a.id, p_service: prodSel.value, p_qty: Number(qty.value) }))) openCloseFor = null; };
    // Tip: typed here (card tips from the TD slip), or left blank = whatever was paid over the bill.
    const tip = el('input', { type: 'number', step: '0.01', min: '0', placeholder: '0.00' });
    const amount = el('input', { type: 'number', step: '0.01', min: '0', value: billNow().toFixed(2) });
    const gc = giftCardPart(billNow, () => refresh());
    // Paying in more than one way (Dec 30): each extra part has its own amount and type; the main amount below is the rest.
    const parts = [];
    const partBox = el('div', {});
    const partsSum = () => Math.round(parts.reduce((t, p) => t + Math.max(0, Number(p.amt.value || 0)), 0) * 100) / 100;
    const elsewhere = () => Math.round((gc.used() + partsSum()) * 100) / 100;   // paid by gift card or another part
    const addPart = () => {
      const p = { method: 'cash', amt: el('input', { type: 'number', step: '0.01', min: '0', placeholder: '0.00' }) };
      const seg2 = el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
        el('button', { class: v === p.method ? 'on' : '', onclick: (e) => { p.method = v; for (const b of seg2.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
      p.amt.addEventListener('input', () => { refresh(); showCash(); });
      p.row = el('div', { class: 'goodwill-box' }, el('label', { class: 'mini-label' }, 'Part paid another way', p.amt), seg2,
        el('button', { class: 'link', onclick: () => { parts.splice(parts.indexOf(p), 1); p.row.remove(); addBtn.hidden = false; refresh(); showCash(); } }, 'Remove'));
      parts.push(p); partBox.append(p.row); addBtn.hidden = parts.length >= 3;
      p.amt.focus();
    };
    const addBtn = el('button', { class: 'link', onclick: addPart }, '+ Split the payment (part debit, part cash…)');
    const refresh = () => { subCell.textContent = money(subNow()); taxCell.textContent = money(taxNow());
      totalCell.textContent = money(billNow()); amount.value = Math.max(0, billNow() - elsewhere() + Number(tip.value || 0)).toFixed(2); };
    for (const t of feeTicks) t.c.addEventListener('change', refresh);
    tip.addEventListener('input', refresh);
    gwOn.addEventListener('change', () => { gwBox.hidden = !gwOn.checked; refresh(); });
    gwPrice.addEventListener('input', refresh);
    // A Care Within Reach visit opens with Goodwill ticked, the program reason, and their price already in.
    const careVisit = (await db.rpc('staff_care_for', { p_client: a.client_id, p_appointment: a.id })).data?.visit;
    if (careVisit && fullSvc > 0) {
      gwOn.checked = true; gwReason.value = 'program'; gwPrice.value = Math.min(Number(careVisit.price || 0), fullSvc).toFixed(2);
      gwBox.hidden = false;
      gwBox.prepend(el('p', { class: 'line' }, '🤝 Care Within Reach: ' + (CARE_KIND_WORD[careVisit.kind] || careVisit.kind) + ' for ' + careVisit.pet + '. Change the price if they chose differently today.'));
      refresh();
    }
    let method = 'debit';
    // Cash rounds to the nickel (no pennies in Canada since 2013; CRA GI-131: round the total after HST, the HST
    // itself doesn't change). Picking Cash fills in the rounded amount; a 1-2 cent difference is never a tip or "short".
    const nickel = (x) => Math.round(Math.round(x * 100) / 5) * 5 / 100;
    const cashLine = el('p', { class: 'line', hidden: true });
    const showCash = () => {
      cashLine.hidden = method !== 'cash';
      if (method !== 'cash') return;
      const due = Math.max(0, billNow() - elsewhere() + Number(tip.value || 0));
      amount.value = nickel(due).toFixed(2);
      cashLine.textContent = '🪙 Cash is rounded to the nickel: ' + money(nickel(due)) + ' (bill ' + money(due) + ').';
    };
    const seg = el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
      el('button', { 'data-v': v, class: v === method ? 'on' : '', onclick: (e) => { method = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); showCash(); } }, t)));
    tip.addEventListener('input', showCash);
    for (const t of feeTicks) t.c.addEventListener('change', showCash);
    const note = el('input', { placeholder: 'Note (optional)' });
    const shortBox = el('div', { class: 'goodwill-box short-box', hidden: true });
    box(el('p', {}, el('strong', {}, '💳 Cash out')),
      fullSvc > 0 ? el('label', { class: 'check' }, gwOn, ' 🤝 Goodwill visit (free or reduced)') : null, gwBox,
      el('div', { class: 'd-row' }, el('span', {}, 'Services and products'), subCell),
      el('div', { class: 'd-row' }, el('span', {}, 'HST 13%'), taxCell),
      lpBox,
      ...feeTicks.filter((t) => t !== lpTick).map((t) => t.row),
      el('div', { class: 'd-row total' }, el('span', {}, 'Bill'), totalCell),
      feeTicks.some((t) => t !== lpTick) ? el('p', { class: 'line' }, 'Ticked fees are added to this bill and cleared when you record the payment. Untick to leave a fee owing.') : null,
      products.length ? el('div', { class: 'add-product' }, el('p', { class: 'mini-label' }, 'Selling a take-home product?'),
        el('div', { class: 'add-product-row' }, prodSel, qty, el('button', { class: 'secondary', onclick: addProduct }, 'Add'))) : null,
      el('p', { class: 'line' }, 'Take the payment on the TD terminal first, then record it here.'),
      gc.node,
      el('label', { class: 'mini-label' }, 'Tip (from the TD slip, or what they added)', tip),
      partBox, addBtn,
      el('label', { class: 'mini-label' }, 'Amount paid, tip included (not counting a gift card or split part)', amount),
      el('p', { class: 'line' }, 'No tip typed? Anything paid over the bill is saved as the tip.'),
      el('p', { class: 'line' }, '💸 Paying by e-Transfer? Cash out as e-Transfer now: the Interac email confirms it when it arrives (tips are fine), and you hear about it if it never comes.'),
      el('p', { class: 'mini-label' }, 'How'), seg, cashLine, note, shortBox,
      el('button', { class: 'primary', onclick: async () => {
        msg.textContent = ''; shortBox.hidden = true;
        const gcProblem = gc.problem();
        if (gcProblem) { msg.textContent = gcProblem; return; }
        // Late pickup: save the pickup time and the fee (or "No fee this time") before the payment.
        if (lpTick && !lpTick.saved) {
          const reason = lpTick.lpReason.value.trim();
          if (lp.late && !lpTick.c.checked && !reason) { msg.textContent = 'Add why there is no late pickup fee this time, or tick the fee.'; lpTick.lpReason.focus(); return; }
          const r = await db.rpc('staff_late_pickup_fee', { p_appointment: a.id, p_picked_up: atTime(a.ready_at, lpWhen.value || hhmm(new Date())),
            p_no_fee_reason: lp.late && !lpTick.c.checked ? reason : null });
          if (r.error) { msg.textContent = 'Could not save the pickup: ' + (r.error.hint || r.error.message); return; }
          lpTick.saved = true; lpTick.f.id = r.data || null;
          if (!lpTick.f.id && lpTick.c.checked) { lpTick.c.checked = false; lpTick.f.amount = 0; refresh(); }
        }
        if (parts.some((p) => !(Number(p.amt.value) > 0))) { msg.textContent = 'Type the split amount, or remove it.'; return; }
        const pay = { amount: Number(amount.value), method, note: note.value || null };
        if (tip.value !== '') pay.tip = Number(tip.value);
        // Cash rounding: within 2 cents of the bill is the nickel, not a tip and not money owing.
        const cashRounded = method === 'cash' && !gwOn.checked
          && Math.abs(pay.amount + elsewhere() - (pay.tip || 0) - billNow()) <= 0.024 && Math.abs(pay.amount + elsewhere() - (pay.tip || 0) - billNow()) > 0.004;
        if (cashRounded) {
          if (pay.tip === undefined) pay.tip = 0;
          pay.note = [pay.note, 'Cash rounded to the nickel'].filter(Boolean).join(' · ');
        }
        // A tip bigger than what was paid over the bill asks first; staff can always say yes (Ellice, Dec 18).
        if (pay.tip > 0 && !gwOn.checked && pay.tip > pay.amount + elsewhere() - billNow() + 0.004
            && !await ask('The tip (' + money(pay.tip) + ') is more than what was paid over the bill (' + money(billNow()) + ').\n\nOK = save the tip as typed. Cancel = fix the amount paid.')) return;
        // A slip of the finger (1130 for 113.00) would be saved as a huge tip without a word. Ask first; staff can always say yes.
        const overBill = Math.round((pay.amount + elsewhere() - billNow()) * 100) / 100;
        if (pay.tip === undefined && !gwOn.checked && overBill > Math.max(50, billNow() * 0.5)
            && !await ask('That is ' + money(overBill) + ' more than the ' + money(billNow()) + ' bill. With no tip typed, it is saved as the tip.\n\nOK = save it as the tip. Cancel = fix the amount paid.')) return;
        const pays = [gc.payment(), ...parts.map((p) => ({ amount: Math.round(Number(p.amt.value) * 100) / 100, method: p.method, note: null })),
          pay.amount > 0 || pay.tip > 0 || !elsewhere() ? pay : null].filter(Boolean);   // card covers it all: no $0 payment
        const args = { p_appointment: a.id, p_payments: pays, p_fees: feeTicks.filter((t) => t.c.checked).map((t) => t.f.id) };
        if (gwOn.checked) {
          if (Number(gwPrice.value || 0) > fullSvc) { msg.textContent = 'Their price can\'t be more than the full price.'; return; }
          if (gwReason.value === 'other' && !gwNote.value.trim()) { msg.textContent = 'Add a note for "Other".'; return; }
          args.p_goodwill = { reason: gwReason.value, charged: gwCharged(), note: gwNote.value.trim() || null };
          if (Number(amount.value || 0) === 0) args.p_payments = pays.filter((x) => x !== pay);   // nothing else paid
        }
        // Paid less than the bill: say so and let staff choose. Never a hard stop (Ellice, Dec 18).
        const short = Math.round((billNow() - (pay.amount + elsewhere() - (pay.tip || 0))) * 100) / 100;
        if (short > 0.004 && !gwOn.checked && !cashRounded) {
          const leaveOwing = () => {
            // Fees the payment doesn't reach stay owing as they are; any part left over becomes a new balance.
            let rem = short;
            for (const t of feeTicks.filter((t) => t.c.checked).sort((x, y) => Number(y.f.amount) - Number(x.f.amount))) {
              if (Number(t.f.amount) <= rem + 0.004) { t.c.checked = false; rem = Math.round((rem - Number(t.f.amount)) * 100) / 100; }
            }
            args.p_fees = feeTicks.filter((t) => t.c.checked).map((t) => t.f.id);
            return run('close_with_payment_owing', args);
          };
          shortBox.replaceChildren(
            el('p', {}, el('strong', {}, '⚠ ' + money(short) + ' short of the ' + money(billNow()) + ' bill')),
            el('p', { class: 'line' }, 'Leave it owing: it shows on their account and on their next bill. Fees not covered stay owing too.'),
            el('button', { class: 'primary', onclick: leaveOwing }, 'Leave ' + money(short) + ' owing & cash out'),
            fullSvc > 0 ? el('button', { class: 'secondary', onclick: () => { shortBox.hidden = true; gwOn.checked = true; gwBox.hidden = false;
              msg.textContent = 'Pick the goodwill reason and their price, then record the payment again.'; gwBox.scrollIntoView({ block: 'center' }); } }, '🤝 It was goodwill') : null,
            el('button', { class: 'secondary', onclick: () => { shortBox.hidden = true; amount.focus(); } }, 'Go back and fix the amount'));
          shortBox.hidden = false; shortBox.scrollIntoView({ block: 'center' });
          return;
        }
        return run('close_with_payment', args);
      } }, 'Record payment & cash out'));
  }
  async function bookNext() {
    closeDetail();
    day = addDays(new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(a.starts_at)), 42);
    view = 'list'; remember('view', view);
    await load();
    $('new-appt').click();
    const c = a.clients || {};
    await chooseClient({ id: a.client_id, first_name: c.first_name, last_name: c.last_name, phone: c.phone });
    $('booking').scrollIntoView({ behavior: 'smooth' });
  }

  if (openCloseFor === a.id) { openCloseFor = null; setTimeout(closeOut, 0); }
  return el('div', {},
    ...lineRows,
    el('div', { class: 'edit-buttons' },
      el('button', { class: 'chip', onclick: addPet }, '+ Add pet'),
      el('button', { class: 'chip', onclick: () => addService() }, '+ Add service'),
      el('button', { class: 'chip', onclick: addProductBox }, '+ Add product'),
      el('button', { class: 'chip', onclick: changeLength }, 'Length'),
      el('button', { class: 'chip', onclick: changeGroomer }, 'Groomer'),
      el('button', { class: 'chip', onclick: changeNote }, 'Note'),
      opts.move ? el('button', { class: 'chip', onclick: opts.move }, 'Move') : null,
      opts.sheet ? null : el('button', { class: 'chip', onclick: bookNext }, 'Book next visit (6 wks)'),
      opts.sheet ? null : el('button', { class: 'chip close-chip', onclick: closeOut }, '💳 Cash out')),
    panel);
}

// ---------- To cash out: finished visits not cashed out yet, and e-Transfers to check ----------
const notPersonal = (rows) => rows.filter((a) => !personalClientIds.has(a.client_id));
// The bar on the day screen counts the last 2 weeks only, so the old DaySmart backlog doesn't look like
// something's wrong. Everything (old included) is still on "To cash out" when you tap it.
const RECENT_DAYS = 14;
// Dec 30: DaySmart visits from before the start date are on hold: off this list and its counts, and never changed.
// Same rule as private.cash_out_on_hold in the database.
let cashFrom = '';
async function loadCashFrom() {
  const { data, error } = await db.from('app_settings').select('value').eq('key', 'cash_out_from').maybeSingle();
  if (!error) cashFrom = data?.value || '';
}
const onHold = (a) => !!cashFrom && a.source === 'daysmart' && dayOf(a.starts_at) < cashFrom;
const etrOnHold = (e) => !!cashFrom && dayOf(e.received_at) < cashFrom;
async function countToClose() {
  await loadCashFrom();
  const since = new Date(Date.now() - RECENT_DAYS * 86400000).toISOString();
  const [open, etr, auto, old] = await Promise.all([
    db.from('appointments').select('id, client_id, source, starts_at, appointment_staff ( staff_id )').eq('status', 'booked').lt('ends_at', new Date().toISOString()).gte('starts_at', since).limit(2000),
    db.from('etransfers').select('id, received_at').eq('status', 'check').gte('received_at', since),
    db.from('etransfers').select('id', { count: 'exact', head: true }).eq('status', 'matched').is('reviewed_at', null).gte('received_at', since),
    db.from('appointments').select('id', { count: 'exact', head: true }).eq('status', 'booked').lt('starts_at', since)]);
  const nr = await db.from('etransfers_not_received').select('payment_id', { count: 'exact', head: true });
  // Goes in Notifications (last 2 weeks only; the old backlog is still on the full To cash out list).
  // Shauntra: only her own visits; the e-Transfer checks are Ellice's job (Dec 17).
  const mine = (a) => (a.appointment_staff || []).some((s) => s.staff_id === me.id);
  const live = notPersonal(open.data || []).filter((a) => !onHold(a));
  needs.cash = isLead() ? { n: live.length, m: (etr.data || []).filter((e) => !etrOnHold(e)).length, r: auto.count || 0, k: nr.count || 0 }
    : { n: live.filter(mine).length, m: 0, r: 0, k: 0 };
  drawNeeds();
}

async function showToClose() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const msg = el('p', { class: 'error' });
  const total = (a) => Math.round(a.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0) * 1.13 * 100) / 100;
  const who = (a) => [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ');
  const pets = (a) => [...new Set(a.appointment_items.map((i) => i.pets?.name).filter(Boolean))].join(', ');
  await loadCashFrom();
  const [open, etr, auto] = await Promise.all([
    db.from('appointments').select('id, client_id, starts_at, source, clients ( first_name, last_name ), appointment_items ( quoted_price, final_price, pets ( name ) ), appointment_staff ( staff_id )')
      .eq('status', 'booked').lt('ends_at', new Date().toISOString()).order('starts_at', { ascending: false }).limit(2000),
    db.from('etransfers').select('id, received_at, amount, sender, note').eq('status', 'check').order('received_at', { ascending: false }),
    db.from('etransfers').select('id, received_at, amount, sender, tip, appointments ( id, starts_at, clients ( first_name, last_name ), appointment_items ( quoted_price, final_price, pets ( name ) ) )')
      .eq('status', 'matched').is('reviewed_at', null).order('received_at', { ascending: false })]);
  const lead = isLead();
  const visits = notPersonal(open.data || []).filter((a) => lead || (a.appointment_staff || []).some((s) => s.staff_id === me.id));
  if (!lead) { etr.data = []; auto.data = []; }
  const [nrRes, scoreRes] = await Promise.all([
    lead ? db.from('etransfers_not_received').select('payment_id, amount, taken_at, starts_at, first_name, last_name').order('starts_at') : Promise.resolve({ data: [] }),
    db.rpc('staff_etransfer_scorecard')]);
  const again = async (fn, args) => {
    const { error } = await db.rpc(fn, args);
    if (error) { msg.textContent = error.message; return; }
    showToClose(); load();
  };
  // e-Transfers waiting: pick the visit it pays for (open visits up to 30 days before it).
  const etrBox = (e) => {
    const at = new Date(e.received_at);
    const near = visits.filter((a) => new Date(a.starts_at) <= new Date(at.getTime() + 86400000) && new Date(a.starts_at) > new Date(at.getTime() - 30 * 86400000));
    const sel = el('select', {}, el('option', { value: '' }, 'Which visit does it pay for?'),
      ...near.map((a) => el('option', { value: a.id }, shortDate.format(new Date(a.starts_at)) + ' · ' + who(a) + ' · ' + pets(a) + ' · ' + money(total(a)))));
    return el('div', { class: 'd-sec' },
      el('div', { class: 'd-row' }, el('span', {}, shortDate.format(at) + ' · ' + e.sender), el('strong', {}, money(e.amount))),
      e.note ? el('div', { class: 'line' }, e.note) : null, sel,
      el('div', { class: 'small-actions' },
        el('button', { class: 'secondary', onclick: () => sel.value ? again('staff_etransfer_assign', { p_id: e.id, p_appointment: sel.value }) : (msg.textContent = 'Pick the visit first.') }, 'Match'),
        el('button', { class: 'link', onclick: () => again('staff_etransfer_ignore', { p_id: e.id, p_note: 'Not for a visit' }) }, 'Not for a visit')));
  };
  const etrHeld = (etr.data || []).filter(etrOnHold), etrBoxes = (etr.data || []).filter((e) => !etrOnHold(e)).map(etrBox);
  // Automatic matches: a person checks each one ("Looks right" or "Undo").
  const autoRows = (auto.data || []).map((e) => {
    const a = e.appointments;
    return el('div', { class: 'd-sec' },
      el('div', { class: 'd-row' }, el('span', {}, shortDate.format(new Date(e.received_at)) + ' · ' + e.sender), el('strong', {}, money(e.amount))),
      a ? el('div', { class: 'line' }, '→ ' + who(a) + (pets(a) ? ' · ' + pets(a) : '') + ' · visit ' + shortDate.format(new Date(a.starts_at))
        + ' · ' + money(total(a)) + (Number(e.tip) > 0 ? ' + ' + money(e.tip) + ' tip' : '')) : null,
      el('div', { class: 'small-actions' },
        el('button', { class: 'secondary', onclick: () => again('staff_etransfer_ok', { p_id: e.id }) }, '✓ Looks right'),
        el('button', { class: 'link', onclick: async () => await ask('Undo this match? The payment is removed and the visit goes back on To cash out.') && again('staff_etransfer_undo', { p_id: e.id }) }, 'Undo')));
  });
  const allOk = autoRows.length > 1 ? el('button', { class: 'link', onclick: async () => {
    if (!await ask('Mark all ' + autoRows.length + ' automatic matches as checked?')) return;
    for (const e of auto.data) { const { error } = await db.rpc('staff_etransfer_ok', { p_id: e.id }); if (error) { msg.textContent = error.message; break; } }
    showToClose(); load();
  } }, 'I checked them all: mark all as right') : null;
  // Cashed out as e-Transfer at pickup, but no Interac email after 7 days.
  const nrRows = (nrRes.data || []).map((p) => el('div', { class: 'd-sec' },
    el('div', { class: 'd-row' }, el('span', {}, 'Visit ' + shortDate.format(new Date(p.starts_at)) + ' · ' + [p.first_name, p.last_name].filter(Boolean).join(' ')), el('strong', {}, money(p.amount))),
    el('div', { class: 'small-actions' },
      el('button', { class: 'secondary', onclick: () => again('staff_etransfer_found', { p_payment: p.payment_id, p_note: null }) }, 'Found it / paid'),
      el('button', { class: 'link', onclick: async () => await ask('Still owed? The payment is removed and ' + money(p.amount) + ' goes on their balance for the next visit.') && again('staff_etransfer_still_owed', { p_payment: p.payment_id }) }, 'Still owed'))));
  const sc = scoreRes.data || {};
  const score = el('p', { class: 'line' }, '📊 Last 30 days: ' + (sc.confirmed || 0) + ' e-Transfers confirmed your cash-out · '
    + (sc.auto_closed || 0) + ' cashed out visits by themselves · ' + (sc.mismatch || 0) + " didn't match · " + (sc.not_received || 0) + ' not received');
  const visitRow = (a) => el('div', { class: 'd-sec' },
    el('div', { class: 'd-row' }, el('span', {}, shortDate.format(new Date(a.starts_at)) + ' · ' + who(a) + (pets(a) ? ' · ' + pets(a) : '')), el('strong', {}, money(total(a)))),
    el('div', { class: 'small-actions' },
      el('button', { class: 'secondary', onclick: () => { openCloseFor = a.id; openDetail(a.id); } }, '💳 Cash out'),
      el('button', { class: 'link', onclick: async () => await ask('Mark this visit as never happened? No fee and no text.') && again('staff_didnt_happen', { p_appointment: a.id }) }, "Didn't happen")));
  const held = visits.filter(onHold), visitRows = visits.filter((a) => !onHold(a)).map(visitRow);
  const oldDs = visits.filter((a) => a.source === 'daysmart');
  const from = el('input', { type: 'date', value: cashFrom });
  const before = el('input', { type: 'date' });
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'd-head' }, el('h2', {}, 'To cash out'), closeBtn()), msg, lead ? score : null,
    nrRows.length ? el('h3', {}, '🔔 E-Transfers not received (' + nrRows.length + ')') : null,
    nrRows.length ? el('p', { class: 'line' }, 'Cashed out as e-Transfer at pickup, but no Interac email after 7 days.') : null, ...nrRows,
    lead ? el('h3', {}, '✅ Auto-matched e-Transfers: please check (' + autoRows.length + ')') : null,
    !lead ? null : autoRows.length ? el('p', { class: 'line' }, 'These cashed out visits by themselves. Check each is the right client and visit. Undo puts everything back.') : el('p', { class: 'muted' }, 'Nothing waiting.'),
    ...autoRows, allOk,
    lead ? el('h3', {}, '💸 E-Transfers to check (' + etrBoxes.length + ')') : null,
    etrBoxes.length ? el('button', { class: 'link', onclick: async () => {
      const { data, error } = await db.rpc('staff_etransfer_retry');
      if (error) { msg.textContent = error.message; return; }
      msg.textContent = data + ' more matched (they are now in the list above to check).'; showToClose(); load();
    } }, '↻ Try matching these again') : null,
    etrBoxes.length || !lead ? null : el('p', { class: 'muted' }, 'None. E-Transfers that match a visit cash it out by themselves.'), ...etrBoxes,
    el('h3', {}, '🧾 Visits to cash out (' + visitRows.length + ')'),
    visitRows.length ? null : el('p', { class: 'muted' }, 'All caught up!'), ...visitRows,
    held.length || etrHeld.length ? el('details', { class: 'd-box' },
      el('summary', {}, 'On hold from before ' + shortDate.format(new Date(cashFrom + 'T12:00:00')) + ': ' + held.length + ' DaySmart visit' + (held.length === 1 ? '' : 's') + (etrHeld.length ? ', ' + etrHeld.length + ' e-Transfer' + (etrHeld.length === 1 ? '' : 's') : '')),
      el('p', { class: 'line' }, 'Nothing about them has changed. They stay here until you want to go through them.'),
      ...etrHeld.map(etrBox), ...held.map(visitRow)) : null,
    lead ? el('details', { class: 'd-box' }, el('summary', {}, 'Start date for this list'),
      el('p', { class: 'line' }, 'DaySmart visits and e-Transfers from before this date are on hold. An earlier date brings them back, and e-Transfers may then cash out those visits by themselves (you check each one, with Undo).'),
      from, el('button', { class: 'secondary', onclick: () => from.value ? again('staff_set_cash_out_from', { p_from: from.value }) : (msg.textContent = 'Pick a date.') }, 'Save the start date')) : null,
    oldDs.length && lead ? el('details', { class: 'd-box' }, el('summary', {}, 'Old DaySmart visits (' + oldDs.length + '): cash out in one go'),
      el('p', { class: 'line' }, 'For tickets DaySmart never closed, paid by card or cash before the new system. Matching e-Transfers cash out first by themselves. Everything still open before this date is cashed out as "paid, method not recorded":'),
      before, el('button', { class: 'secondary', onclick: async () => {
        if (!before.value) { msg.textContent = 'Pick a date.'; return; }
        if (!await ask('Cash out every old DaySmart visit before ' + before.value + ' as paid (method not recorded)?')) return;
        const { data, error } = await db.rpc('staff_close_backlog', { p_before: before.value });
        if (error) { msg.textContent = error.message; return; }
        msg.textContent = 'Cashed out ' + data + ' old visits.'; showToClose(); load();
      } }, 'Cash out old visits')) : null));
}

// ---------- messages between Ellice and Shauntra ----------
// New messages sit at the top of the screen (urgent ones in red) until the
// person taps "Got it". The screen checks for new ones every 30 seconds and
// whenever the app is reopened.
const QUICK_MESSAGES = ['Your client is here', 'Running late', 'Client is running late', 'Can you call me?', 'Pick-up is ready', 'Need a hand when you have a sec'];
let staffList = [];
let seenMessageIds = new Set();
async function loadMessages() {
  if (isAcct()) return;
  if (!me) return;
  const since = new Date(Date.now() - 7 * 86400000).toISOString();
  const { data, error } = await db.from('staff_notes')
    .select('id, body, urgent, created_at, done, done_at, to_id, author_id, author:staff!staff_notes_author_id_fkey ( display_name ), done_by_staff:staff!staff_notes_done_by_fkey ( display_name )')
    .gte('created_at', since).order('created_at', { ascending: false }).limit(200);
  if (error) return;
  const forMe = data.filter((m) => !m.done && m.author_id !== me.id && (!m.to_id || m.to_id === me.id));
  // Notes from the other groomer go on the "Needs you" row (✉ name: first words); tap = read them + Got it.
  needs.notes = forMe;
  drawNeeds();
  if (notesBack?.isConnected) { notesBack.remove(); notesBack = null; if (forMe.length) openNotes(); }
  // Urgent: takes over the whole screen until "Got it".
  const urgentOne = forMe.find((m) => m.urgent);
  const over = $('urgent-overlay');
  over.hidden = !urgentOne;
  document.body.classList.toggle('urgent-open', !!urgentOne);
  if (urgentOne) {
    const from = urgentOne.author?.display_name || 'Message';
    over.className = 'urgent-overlay' + (from === 'Shauntra' ? ' from-shauntra' : ' from-ellice');
    over.replaceChildren(el('div', { class: 'urgent-inner' },
      el('div', { class: 'urgent-label' }, '❗ URGENT from ' + from),
      el('div', { class: 'urgent-time' }, timeFmt.format(new Date(urgentOne.created_at))),
      el('div', { class: 'urgent-body' }, urgentOne.body),
      el('button', { class: 'urgent-ok', onclick: () => clearNote(urgentOne) }, 'Got it ✓'),
      forMe.filter((m) => m.urgent).length > 1 ? el('div', { class: 'urgent-more' }, '+ ' + (forMe.filter((m) => m.urgent).length - 1) + ' more urgent') : null));
  }
  const fresh = forMe.filter((m) => !seenMessageIds.has(m.id));
  if (fresh.length && seenMessageIds.size) {
    try { navigator.vibrate?.(fresh.some((m) => m.urgent) ? [300, 150, 300] : 200); } catch { /* not supported */ }
  }
  for (const m of forMe) seenMessageIds.add(m.id);
  if (!seenMessageIds.size) seenMessageIds.add('started');
  document.title = (forMe.length ? '(' + forMe.length + ') ' : '') + 'Crzy4k9s Staff';
  $('open-message').dataset.sent = JSON.stringify(data.filter((m) => m.author_id === me.id).slice(0, 5).map((m) => ({
    body: m.body, at: m.created_at, seen: m.done ? (m.done_by_staff?.display_name || 'Seen') + ' ' + timeFmt.format(new Date(m.done_at)) : '' })));
}
setInterval(() => { if (!document.hidden) loadMessages(); }, 15000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) loadMessages(); });

let notesBack = null; // the open "Messages" sheet, so it refreshes after Got it (and stays shut once closed)
function openNotes() {
  const forMe = needs.notes || [];
  const cards = forMe.map((m) => el('div', { class: 'msg' + (m.urgent ? ' urgent' : '') + (m.author?.display_name === 'Shauntra' ? ' from-shauntra' : ' from-ellice') },
    el('div', { class: 'msg-text' },
      el('div', { class: 'msg-from' }, (m.urgent ? '❗ ' : '✉ ') + (m.author?.display_name || 'Message') + ' · ' + timeFmt.format(new Date(m.created_at))),
      el('div', { class: 'msg-body' }, m.body)),
    el('button', { class: 'msg-ok', onclick: () => clearNote(m) }, 'Got it ✓')));
  sheet('✉ Messages', ...(cards.length ? cards : [el('p', { class: 'muted' }, 'All read.')]),
    el('div', { class: 'msg-tools' },
      forMe.length > 1 ? el('button', { class: 'link', onclick: async () => { for (const m of forMe) await db.rpc('ack_staff_message', { p_id: m.id }); loadMessages(); } }, '✓ Got them all') : el('span'),
      el('button', { class: 'link', onclick: () => { notesBack?.remove(); notesBack = null; $('open-message').click(); } }, '✉ Write a message')));
  notesBack = document.body.lastElementChild;
}
$('open-message').addEventListener('click', async () => {
  if (!staffList.length) staffList = (await db.from('staff').select('id, display_name').eq('active', true).order('display_name')).data || [];
  const others = staffList.filter((s) => s.id !== me.id);
  let to = others.length === 1 ? others[0].id : '';
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const text = el('textarea', { rows: '3', placeholder: 'Type a message...' });
  const urgent = el('input', { type: 'checkbox' });
  const msg = el('p', { class: 'error' });
  const toSeg = el('div', { class: 'seg' }, ...[...others, { id: '', display_name: 'Both' }].filter((s) => s.id || others.length > 1).map((s) =>
    el('button', { class: s.id === to ? 'on' : '', onclick: (e) => { to = s.id; for (const b of toSeg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, s.display_name)));
  const send = async (body) => {
    body = (body || '').trim();
    if (!body) { msg.textContent = 'Type a message or tap a quick one.'; return; }
    const { error } = await db.from('staff_notes').insert({ author_id: me.id, body: body.slice(0, 500), to_id: to || null, urgent: urgent.checked });
    if (error) { msg.textContent = error.message; return; }
    closeDetail(); loadMessages();
    $('status').textContent = 'Message sent.';
  };
  const sent = JSON.parse($('open-message').dataset.sent || '[]');
  box.replaceChildren(el('div', { class: 'detail-card msg-card' },
    el('div', { class: 'd-top' }, el('div', { class: 'd-top-text' }, el('h2', {}, '✉ Message')), closeBtn()),
    el('div', { class: 'd-box' },
      el('p', { class: 'mini-label' }, 'To'), toSeg,
      el('p', { class: 'mini-label' }, 'Quick message (sends right away)'),
      el('div', { class: 'quick-msgs' }, ...QUICK_MESSAGES.map((q) => el('button', { class: 'chip', onclick: () => send(q) }, q))),
      el('p', { class: 'mini-label' }, 'Or write your own'), text,
      el('label', { class: 'check urgent-check' }, urgent, ' Urgent (shows in red at the top of their screen)'),
      el('button', { class: 'primary', onclick: () => send(text.value) }, 'Send'), msg),
    sent.length ? el('div', { class: 'd-box' }, el('h3', {}, 'You sent'), ...sent.map((m) => el('div', { class: 'line-item small' },
      el('span', {}, el('b', {}, timeFmt.format(new Date(m.at))), '  ' + m.body), el('strong', {}, m.seen ? '✓ ' + m.seen : 'Not seen yet')))) : null));
  text.focus();
});

function closeBtn() {
  return el('button', { class: 'd-close', 'aria-label': 'Close', onclick: closeDetail }, '✕');
}
function closeDetail() { $('detail').hidden = true; document.body.classList.remove('detail-open'); }
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !$('detail').hidden) closeDetail(); });

// ---------- move, cancel, no-show (inline, no pop-up dialogs) ----------
function manageControls(a) {
  const box = el('div');
  const row = el('div', { class: 'small-actions' },
    el('button', { class: 'mini', onclick: () => openReschedule(a.id) }, '↪ Move'),
    el('button', { class: 'mini', onclick: () => showCancel() }, 'Cancel'),
    el('button', { class: 'mini', onclick: () => showNoShow() }, 'No-show'),
    el('button', { class: 'mini', onclick: () => showLate() }, 'Late'));
  const panel = el('div');
  box.append(row, panel);

  // Short visits booked right beside this one that would be left on their own (paste-in 89).
  async function leftAlone(id) {
    const { data } = await db.rpc('staff_left_alone', { p_appointment: id });
    return data || [];
  }
  // After a move or cancel: close, unless a short visit is now on its own; then say so plainly.
  function doneWithWarning(alone) {
    if (!alone.length) { closeDetail(); load(); return; }
    const fmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
    panel.replaceChildren(el('div', { class: 'confirm alone-note' },
      el('strong', {}, '\u{1F43E} Heads up: this visit was booked next to it'),
      ...alone.map((v) => el('p', {}, (v.pets || 'A short visit') + ' \u00b7 ' + fmt.format(new Date(v.starts_at)) + ' \u00b7 ' + v.staff_name)),
      el('p', { class: 'muted' }, 'It may now be on its own that day. Nothing was changed or sent. Move it if you want to.'),
      el('button', { class: 'secondary', onclick: () => { closeDetail(); load(); } }, 'OK')));
  }

  // Move: the ↪ Reschedule sheet (openReschedule), shared with the client page and the visit sheet.
  // Notice counts from when the client told you (a call, in person), not when you get to it.
  async function showCancel(toldAt) {
    const { data, error } = await db.rpc('cancellation_preview', { p_appointment: a.id, p_told_at: toldAt || null });
    if (error) { panel.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    const p = data[0];
    const reason = el('input', { placeholder: 'Reason (optional)' });
    const msg = el('p', { class: 'error' });
    const go = async (usePass) => {
      const alone = await leftAlone(a.id);
      const args = { p_appointment: a.id, p_confirmed_fee: usePass ? p.fee_amount : p.full_fee, p_reason: reason.value || null, p_told_at: toldAt || null };
      if (p.pass_available) args.p_use_pass = usePass;
      const r = await db.rpc('cancel_appointment', args);
      if (r.error) msg.textContent = r.error.message; else doneWithWarning(alone);
    };
    const pad = (n) => String(n).padStart(2, '0');
    const local = (d) => d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + 'T' + pad(d.getHours()) + ':' + pad(d.getMinutes());
    const told = el('input', { type: 'datetime-local', value: local(new Date(p.told_at)), max: local(new Date()) });
    told.addEventListener('change', () => { if (told.value) showCancel(new Date(told.value).toISOString()); });
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('label', {}, 'When did the client tell you? ', told),
      el('p', { class: 'muted' }, 'Counted from ' + new Date(p.told_at).toLocaleString('en-CA', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })
        + ' (their page request or a cancel text counts automatically if it came first).'),
      // One line that says exactly why (paste-in 93). Older database: the plain line as before.
      p.reason ? el('p', { class: 'fee-reason' }, p.reason)
        : el('p', {}, p.hours_notice + ' hours notice. ' + (Number(p.fee_amount) > 0
          ? 'Fee: ' + money(p.fee_amount) + ' (' + p.fee_percent + '%), added to the client\'s next visit.' : 'No fee.')),
      Number(p.fee_amount) > 0 ? el('p', { class: 'muted' }, 'The fee is added to the client\'s next visit.') : null,
      reason,
      el('button', { class: 'secondary', onclick: () => go(true) },
        p.pass_available ? (/one-time courtesy/.test(p.reason || '') ? 'Confirm cancel: one-time courtesy, no fee' : 'Confirm cancel: Life Happens Pass, no fee') : 'Confirm cancel' + (Number(p.fee_amount) > 0 ? ': ' + money(p.fee_amount) + ' fee' : '')),
      // "Charge the fee instead" (Ellice, Dec 11): keep the client's once-a-year pass for something bigger.
      p.pass_available ? el('button', { class: 'link', onclick: () => go(false) }, 'Charge the fee instead (' + money(p.full_fee) + ')') : null,
      // Ellice, Dec 18: an easy, recorded way to be kind, and a way to say the salon is the one cancelling.
      Number(p.full_fee) > 0 ? el('button', { class: 'secondary', onclick: () => noFeePanel('cancel', toldAt) }, 'No fee this time') : null,
      el('button', { class: 'secondary', onclick: () => byUsPanel() }, 'We are cancelling'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Keep it'), msg));
  }
  // "No fee this time": pick a reason, it is saved with the waived fee so the client's history shows it.
  const NO_FEE_REASONS = ['Pet\'s health or surgery', 'Client ill', 'Family emergency', 'Weather', 'Other'];
  function noFeePanel(kind, toldAt) {
    const msg = el('p', { class: 'error' });
    const pick = segPick(NO_FEE_REASONS.map((r) => [r, r]), NO_FEE_REASONS[0]);
    const more = el('input', { placeholder: 'Anything to add (optional)' });
    let busy = false;
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('strong', {}, 'No fee this time'),
      el('p', { class: 'muted' }, kind === 'cancel'
        ? 'The visit is cancelled with no fee. The reason is saved on the client\'s file. A Life Happens Pass is not used up.'
        : 'The visit is marked as a no-show with no fee. The reason is saved on the client\'s file. No text is sent.'),
      pick.node, more,
      el('button', { class: 'secondary', onclick: async () => {
        if (busy) return; busy = true;
        const why = pick.value + (more.value.trim() ? ': ' + more.value.trim() : '');
        const alone = kind === 'cancel' ? await leftAlone(a.id) : [];
        const r = kind === 'cancel'
          ? await db.rpc('staff_cancel_no_fee', { p_appointment: a.id, p_why: why, p_told_at: toldAt || null })
          : await db.rpc('staff_no_show_no_fee', { p_appointment: a.id, p_why: why });
        busy = false;
        if (r.error) { msg.textContent = r.error.message; return; }
        doneWithWarning(alone);
      } }, kind === 'cancel' ? 'Cancel the visit, no fee' : 'Mark no-show, no fee'),
      el('button', { class: 'link', onclick: () => (kind === 'cancel' ? showCancel(toldAt) : showNoShow()) }, 'Back'), msg));
  }
  // "We are cancelling": never a fee, never counts against the client, their price and VIP streak are kept.
  function byUsPanel() {
    const msg = el('p', { class: 'error' });
    const why = el('input', { placeholder: 'Reason for your own records (optional)' });
    let busy = false;
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('strong', {}, 'We are cancelling'),
      el('p', { class: 'muted' }, 'No fee, and it never counts against the client. If they rebook within 3 weeks, their price and VIP streak stay as they were. No automatic text is sent, so let them know yourself.'),
      why,
      el('button', { class: 'secondary', onclick: async () => {
        if (busy) return; busy = true;
        const alone = await leftAlone(a.id);
        const r = await db.rpc('staff_cancel_by_us', { p_appointment: a.id, p_why: why.value.trim() || null });
        busy = false;
        if (r.error) { msg.textContent = r.error.message; return; }
        doneWithWarning(alone);
      } }, 'Cancel the visit, no fee'),
      el('button', { class: 'link', onclick: () => showCancel() }, 'Back'), msg));
  }
  // Late arrival policy (+ HST since 101): 10+ min late without letting us know -> $20. 20+ min late: $20 if we fit them in
  // (even if they let us know), or a 50% late cancellation if we can't.
  async function showLate() {
    const msg = el('p', { class: 'error' });
    const run = async (fit, told, over20) => {
      const args = { p_appointment: a.id, p_fit: fit };
      if (told != null) args.p_told = told;
      if (over20) args.p_over20 = true;
      const { data, error } = await db.rpc('staff_late_arrival', args);
      if (error) { msg.textContent = error.message; return; }
      if (!data.ok) { msg.textContent = data.error === 'already' ? 'A late fee is already on this visit.' : 'That didn\'t save.'; return; }
      if (data.program) toast(data.no_show ? 'Marked as a no-show. Their place has ended and they\'re texted. Forgive within 2 days if it was truly beyond their control.'
        : fit ? 'Late arrival noted. No fee.' : data.miss ? 'Cancelled. It counts as a missed visit and they\'re texted.' : 'Cancelled with no miss. Rebook them.');
      closeDetail(); load();
    };
    // Care Within Reach visit (Dec 20): never a fee. Told us first: rebook with no miss. No notice and no room: a miss.
    const { data: cv } = await db.from('care_visits').select('late_told_at').eq('appointment_id', a.id).maybeSingle();
    if (cv) {
      const told = segPick([['yes', 'Told us before their time'], ['no', 'No notice']], cv.late_told_at ? 'yes' : 'no');
      const draw = () => panel.replaceChildren(el('div', { class: 'confirm' },
        el('p', {}, 'Care Within Reach visit: no late fees. Groom if the day allows.'),
        cv.late_told_at ? el('p', { class: 'muted' }, 'They texted that they were running late before their time.') : null,
        told.node,
        ...(told.value === 'yes' ? [
          el('button', { class: 'secondary', onclick: () => run(true, true) }, 'We fit them in (noted for history, no fee)'),
          el('button', { class: 'secondary', onclick: () => run(false, true) }, 'Couldn\'t fit them in: cancel, no miss, rebook'),
        ] : [
          el('button', { class: 'secondary', onclick: () => run(true, false) }, 'Up to 20 min late, we fit them in (noted, no fee)'),
          el('button', { class: 'secondary', onclick: () => run(false, false) }, 'Up to 20 min late, couldn\'t fit: bottom of the list (they\'re texted)'),
          el('button', { class: 'secondary', onclick: () => run(false, false, true) }, 'More than 20 min late: no-show, place ends (they\'re texted)'),
        ]),
        el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
      told.node.addEventListener('click', () => setTimeout(draw, 0));
      draw();
      return;
    }
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', {}, 'Late arrival. No fee if they let us know before their time and arrived within 20 minutes.'),
      el('button', { class: 'secondary', onclick: () => run(true) }, 'We fit them in: $20 + HST late fee ($22.60)'),
      el('button', { class: 'secondary', onclick: () => run(false) }, 'Over 20 min, couldn\'t fit: cancel, 50% + HST fee'),
      el('p', { class: 'muted' }, 'Fees are plus HST and go on their next visit. An unused Life Happens Pass covers the 50% late cancellation.'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  async function showNoShow() {
    const msg = el('p', { class: 'error' });
    const passReady = (await db.rpc('staff_vip_pass_ready', { p_appointment: a.id })).data === true;
    const why = (await db.rpc('no_show_preview', { p_appointment: a.id })).data?.reason;   // paste-in 93
    // Care Within Reach visit (Dec 20): never a fee; the missed-visit text goes out on its own, so no fee text.
    const { data: careNs } = await db.from('care_visits').select('appointment_id').eq('appointment_id', a.id).maybeSingle();
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', { class: 'fee-reason' }, careNs ? 'Care Within Reach visit: no fee. A no-show ends the pet\'s place in the program, and they get a text saying so. Forgive within 2 days puts it back.' : (why || 'No-show: the full estimate is recorded as a fee.')),
      careNs ? null : el('p', { class: 'muted' }, 'The fee is added to the client\'s next visit.'),
      el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('mark_no_show', { p_appointment: a.id });
        if (r.error) { msg.textContent = r.error.message; return; }
        if (a.clients?.phone && !careNs) await sendTemplate(a, 'no_show');
        closeDetail(); load();
      } }, 'Yes, no-show'),
      // VIPs: once a year, a no-show is forgiven if they got back to us the same day (Ellice, Dec 6). No text is sent.
      passReady ? el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('mark_no_show', { p_appointment: a.id, p_vip_pass: true });
        if (r.error) { msg.textContent = r.error.message; return; }
        closeDetail(); load();
      } }, '⭐ They got back to us today: use the Life Happens Pass, no fee') : null,
      passReady ? el('p', { class: 'muted' }, 'Life Happens Pass: once a year, one late cancellation OR one no-show where they get back to us the same day.') : null,
      // Clean history and they got back to us the same day: the one-time courtesy (Ellice, Dec 18). No text is sent.
      /one-time courtesy can cover/.test(why || '') ? el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('staff_no_show_courtesy', { p_appointment: a.id });
        if (r.error) { msg.textContent = r.error.message; return; }
        closeDetail(); load();
      } }, 'They got back to us today: one-time courtesy, no fee') : null,
      careNs ? null : el('button', { class: 'secondary', onclick: () => noFeePanel('noshow') }, 'No fee this time'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  // Opened from the visit sheet's Move / Cancel / No-show / Late: open that panel straight away.
  if (openPanelFor && openPanelFor.id === a.id) {
    const w = openPanelFor.which; openPanelFor = null;
    setTimeout(() => { ({ move: () => openReschedule(a.id), cancel: showCancel, noshow: showNoShow, late: showLate })[w]?.(); box.scrollIntoView({ block: 'start' }); }, 0);
  }
  return box;
}

// ---------- ↪ RESCHEDULE (screen 3, Dec 12): week strip with busy bars → open times → one confirm card ----------
// DaySmart's Move is a blind Date + Time dropdown. Here each day shows how full the groomer is (purple/red bar),
// CLOSED days are greyed, and only times that pass the booking rules are offered (same check as the move itself).
// "Jump to a date" opens the phone's month calendar for far-off dates. No Undo (Ellice, Dec 11): the confirm card is the check.
const MOVE_PICK = `id, client_id, starts_at, ends_at, status,
  clients ( first_name, last_name, phone, text_consent ),
  appointment_items ( description, pets ( name, species ) ),
  appointment_staff ( staff_id, staff ( display_name ) )`;
const weekdayFmt = new Intl.DateTimeFormat('en-CA', { timeZone: 'UTC', weekday: 'short' });
const strip = (iso) => timeFmt.format(new Date(iso)).replace(/\s?([ap])\.m\./i, (m, x) => x.toLowerCase() === 'a' ? ' am' : ' pm');
const mondayOf = (d) => { const wd = new Date(d + 'T12:00:00Z').getUTCDay(); return addDays(d, -((wd + 6) % 7)); };
async function moveTimesFor(id, d, any) {
  const { data, error } = await db.rpc('staff_move_times', { p_appointment: id, p_day: d, p_any: any });
  return error ? { error } : { times: data || [] };
}
async function openReschedule(id, after) {
  const { data: a, error } = await db.from('appointments').select(MOVE_PICK).eq('id', id).single();
  if (error) { toast('Could not open it: ' + error.message); return; }
  if (a.status !== 'booked') { toast('Only booked visits can be moved.'); return; }
  const groomer = a.appointment_staff[0]?.staff?.display_name || '';
  const staffId = a.appointment_staff[0]?.staff_id;
  const oldDay = dayOf(a.starts_at);
  let week = mondayOf(oldDay > todayInToronto() ? oldDay : todayInToronto());
  let picked = null;
  const anyway = el('input', { type: 'checkbox' });
  const weekBox = el('div', { class: 'r-week' });
  const weekLabel = el('strong', { class: 'r-week-label' });
  const times = el('div', { class: 'r-times' });
  const jump = el('input', { type: 'date', min: todayInToronto(), 'aria-label': 'Jump to a date' });
  let close;
  const pickDay = async (d) => {
    picked = d; week = mondayOf(d); await drawWeek();
    times.replaceChildren(el('p', { class: 'line' }, 'Finding times that work...'));
    const r = await moveTimesFor(a.id, d, anyway.checked);
    if (r.error) { times.replaceChildren(el('p', { class: 'error' }, r.error.message)); return; }
    const list = r.times.filter((t) => new Date(t).getTime() !== new Date(a.starts_at).getTime());
    if (!list.length) { times.replaceChildren(el('p', { class: 'line' }, 'No times work for ' + groomer + ' that day. Try another day' + (anyway.checked ? '.' : ', or "Show times outside the rules".'))); return; }
    const hourIn = (t) => Number(new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', hour12: false }).format(new Date(t)));
    times.replaceChildren(el('p', { class: 'mini-label' }, dateFmt.format(torontoMidnight(d).getTime() + 12 * 3600000) + ' · tap a time'),
      ...[['Morning', 0, 12], ['Afternoon', 12, 17], ['Evening', 17, 24]].map(([name, f, t]) => {
        const part = list.filter((x) => hourIn(x) >= f && hourIn(x) < t);
        return part.length ? el('div', {}, el('span', { class: 'r-part' }, name),
          el('div', { class: 'times' }, ...part.map((x) => el('button', { onclick: () => { close(); confirmMove(a, x, { anyway: anyway.checked, after }); } }, strip(x))))) : null;
      }));
  };
  async function drawWeek() {
    const end = addDays(week, 7);
    const noon = (d) => torontoMidnight(d).getTime() + 12 * 3600000;
    weekLabel.textContent = shortDate.format(noon(week)).replace(/, \d{4}$/, '') + ' – ' + shortDate.format(noon(addDays(week, 6)));
    const from = torontoMidnight(week).toISOString(), to = torontoMidnight(end).toISOString();
    const [ap, off, cap] = await Promise.all([
      db.from('appointments').select('id, starts_at, ends_at, appointment_staff!inner ( staff_id )').eq('appointment_staff.staff_id', staffId)
        .gte('starts_at', from).lt('starts_at', to).in('status', ['booked', 'done']),
      db.from('time_off').select('starts_at, ends_at').eq('staff_id', staffId).lt('starts_at', to).gt('ends_at', from),
      db.from('staff').select('max_daily_minutes').eq('id', staffId).maybeSingle()]);
    const full = cap.data?.max_daily_minutes || 480;
    const mins = {}; const count = {};
    for (const v of ap.data || []) { const k = dayOf(v.starts_at); mins[k] = (mins[k] || 0) + minutesBetween(v.starts_at, v.ends_at); count[k] = (count[k] || 0) + 1; }
    const closed = new Set();
    for (const t of off.data || []) if (minutesBetween(t.starts_at, t.ends_at) >= 480)
      for (let d = dayOf(t.starts_at); d <= dayOf(new Date(new Date(t.ends_at) - 1)); d = addDays(d, 1)) closed.add(d);
    const today = todayInToronto();
    const tiles = [];
    for (let d = week; d < end; d = addDays(d, 1)) {
      const wd = new Date(d + 'T12:00:00Z').getUTCDay();
      const off = closed.has(d) || (workDays?.[groomer] && !workDays[groomer].has(wd) && !count[d]);
      const pct = Math.min(100, Math.round((mins[d] || 0) * 100 / full));
      tiles.push(el('button', { class: 'r-day' + (off ? ' closed' : '') + (d < today ? ' past' : '') + (d === picked ? ' on' : '') + (d === oldDay ? ' now' : ''),
        ...(d < today ? { disabled: '' } : {}), onclick: () => pickDay(d) },
        el('span', { class: 'r-wd' }, weekdayFmt.format(new Date(d + 'T12:00:00Z'))),
        el('span', { class: 'r-num' }, String(Number(d.slice(8)))),
        off ? el('span', { class: 'r-closed' }, 'CLOSED')
          : el('span', { class: 'm-bar ' + (groomer === 'Shauntra' ? 'shauntra' : 'ellice') + (pct >= 90 ? ' full' : '') },
              el('span', { class: 'm-fill', style: 'width:' + pct + '%' })),
        el('span', { class: 'r-count' }, off ? '' : count[d] ? count[d] + (count[d] === 1 ? ' visit' : ' visits') : 'free'),
        d === oldDay ? el('span', { class: 'r-now' }, 'now') : null));
    }
    weekBox.replaceChildren(...tiles);
  }
  jump.addEventListener('change', () => { if (jump.value) pickDay(jump.value); });
  anyway.addEventListener('change', () => { if (picked) pickDay(picked); });
  const pets = [...new Set(a.appointment_items.map((i) => i.pets && petIcon(i.pets.species) + ' ' + i.pets.name).filter(Boolean))].join(' · ');
  const plusWeeks = (w) => el('button', { class: 'chip', onclick: () => pickDay(addDays(oldDay, w * 7)) }, '+' + w + ' wks');
  close = sheet('↪ Move ' + (pets || 'this visit'),
    el('p', { class: 'line' }, 'Now: ' + dateFmt.format(new Date(a.starts_at)) + ' · ' + strip(a.starts_at) + ' ',
      groomer ? el('span', { class: 'who-tag ' + (groomer === 'Shauntra' ? 'shauntra' : 'ellice') }, groomer) : null),
    el('div', { class: 'nav move-nav' },
      el('button', { onclick: () => { week = addDays(week, -7); drawWeek(); }, 'aria-label': 'Previous week' }, '‹'), weekLabel,
      el('button', { onclick: () => { week = addDays(week, 7); drawWeek(); }, 'aria-label': 'Next week' }, '›')),
    weekBox,
    el('div', { class: 'r-jumps' }, plusWeeks(1), plusWeeks(4), plusWeeks(6), el('label', { class: 'r-jump' }, 'Date ', jump)),
    times,
    el('label', { class: 'check ignore-rules' }, anyway, ' Show times outside the rules (only for a move you have planned)'));
  await drawWeek();
  if (oldDay >= todayInToronto()) pickDay(oldDay);
}

// The ONE confirm card for every move (Reschedule sheet and drag on the grid). Nothing moves without it.
// newStaff: dragged into the other groomer's column → asks to change groomer too.
async function confirmMove(a, newIso, { anyway = false, newStaff = null, after = null } = {}) {
  const oldGroomer = a.appointment_staff[0]?.staff?.display_name || '';
  const sameTime = new Date(newIso).getTime() === new Date(a.starts_at).getTime();
  const hours = (new Date(a.starts_at) - Date.now()) / 3600000;
  const notice = hours >= 48 ? Math.round(hours / 24) + ' days notice' : Math.max(0, Math.round(hours)) + ' h notice';
  const late = !sameTime && hours < 48;
  let ours = false;
  const oursChip = el('button', { class: 'chip', onclick: (e) => { ours = !ours; e.currentTarget.classList.toggle('on', ours); } }, 'We asked for this');
  const msg = el('p', { class: 'error' });
  const tag = (n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n);
  let close;
  const go = async (ev) => {
    ev.target.disabled = true; msg.textContent = '';
    const alone = sameTime ? [] : ((await db.rpc('staff_left_alone', { p_appointment: a.id })).data || []);
    if (!sameTime) {
      const r = await db.rpc(anyway ? 'move_appointment_anyway' : 'move_appointment', { p_appointment: a.id, p_new_start: newIso });
      if (r.error) { msg.textContent = r.error.message; ev.target.disabled = false; return; }
      if (ours) {
        const vc = await db.from('visit_changes').select('id').eq('appointment_id', a.id).eq('kind', 'moved').order('at', { ascending: false }).limit(1);
        if (vc.data?.[0]) await db.rpc('staff_change_ours', { p_change: vc.data[0].id, p_on: true });
      }
    }
    if (newStaff) {
      const g = await db.rpc('change_groomers', { p_appointment: a.id, p_staff: [newStaff.id] });
      if (g.error) { msg.textContent = (sameTime ? '' : 'Moved, but the groomer didn\'t change: ') + g.error.message; ev.target.disabled = false; load(); return; }
    }
    close(); load();
    if (after) after();
    else if (!$('detail').hidden && !document.querySelector('#detail .client-page')) openDetail(a.id);
    toast(sameTime ? '✓ Now with ' + newStaff.display_name : '✓ Moved to ' + shortDayFmt.format(new Date(newIso)) + ' at ' + strip(newIso));
    if (alone.length) sheet('🐾 Heads up', el('p', { class: 'line' }, 'This visit was booked next to:'),
      ...alone.map((v) => el('p', {}, (v.pets || 'A short visit') + ' · ' + visitWhen.format(new Date(v.starts_at)) + ' · ' + v.staff_name)),
      el('p', { class: 'muted' }, 'It may now be on its own that day. Nothing was changed or sent. Move it if you want to.'));
  };
  const pets = [...new Set(a.appointment_items.map((i) => i.pets && petIcon(i.pets.species) + ' ' + i.pets.name).filter(Boolean))].join(' · ');
  close = sheet(sameTime ? 'Change groomer?' : 'Move ' + (pets || 'this visit') + '?',
    sameTime ? null : el('div', { class: 'r-confirm' },
      el('p', { class: 'r-old' }, dateFmt.format(new Date(a.starts_at)) + ' · ' + strip(a.starts_at)),
      el('p', { class: 'r-arrow' }, '↓'),
      el('p', { class: 'r-new' }, dateFmt.format(new Date(newIso)) + ' · ' + strip(newIso))),
    newStaff ? el('p', { class: 'line r-groomer' }, 'Groomer: ', tag(oldGroomer), ' → ', tag(newStaff.display_name)) : null,
    sameTime ? null : el('p', { class: 'line' }, notice + '.'),
    late ? el('p', { class: 'fee-reason' }, 'Under 48 h notice: this counts as a late change for their VIP streak, unless it was our idea. No fee is charged for a move.') : null,
    sameTime ? null : el('div', { class: 'r-ours' }, oursChip, el('span', { class: 'muted' }, ' Tap if the salon asked for the move: it never counts against the client.')),
    sameTime ? null : el('p', { class: 'line' }, a.clients?.text_consent ? '📱 They get the usual "moved" text with the new time.' : '🔕 No text: their texts are off.'),
    anyway ? el('p', { class: 'fee-reason' }, '⚠ Outside the booking rules (you chose this).') : null,
    newStaff ? el('p', { class: 'muted' }, 'The booking rules for ' + newStaff.display_name + ' are checked when you tap the button.') : null,
    el('button', { class: 'primary', onclick: go }, sameTime ? 'Change groomer' : newStaff ? 'Move + change groomer' : 'Move it'),
    el('button', { class: 'link', onclick: () => close() }, 'Keep it as it is'), msg);
}

// ---------- ✋ Drag to move on the hour grid (same day) ----------
// Press and hold a visit (½ s, the phone buzzes) → drag up/down in 15-minute steps, or into the other groomer's column.
// Green outline = that time passes the rules; red = outside the rules. Letting go opens the confirm card: nothing moves by itself.
let dragging = false, dragEnded = 0;
function makeDraggable(blockEl, a, scroller) {
  if (a.status !== 'booked' || kindOf(a) === 'personal') return;
  let timer = null, startY = 0, startX = 0, lifted = false, allowed = null, origTop = 0, shiftMin = 0, overCol = null, ghostLabel = null;
  const startMins = Math.round(hourOf(a.starts_at) * 60);
  const pxPerMin = PX_PER_HOUR / 60;
  const colOf = (x, y) => {
    blockEl.style.pointerEvents = 'none';
    const hit = document.elementFromPoint(x, y)?.closest('.tl-col');
    blockEl.style.pointerEvents = '';
    return hit;
  };
  const lift = async () => {
    lifted = true; dragging = true;
    navigator.vibrate?.(30);
    blockEl.classList.add('lifted');
    origTop = parseFloat(blockEl.style.top);
    ghostLabel = el('span', { class: 'drag-time' }, strip(a.starts_at));
    blockEl.append(ghostLabel);
    const r = await moveTimesFor(a.id, day, false);
    allowed = new Set((r.times || []).map((t) => new Date(t).getTime()));
    paint();
  };
  const newIso = () => new Date(torontoMidnight(day).getTime() + (startMins + shiftMin) * 60000).toISOString();
  const paint = () => {
    const other = overCol && overCol.dataset.name !== blockEl.closest('.tl-col').dataset.name;
    const iso = newIso();
    blockEl.classList.toggle('ok', !other && !!allowed && (shiftMin === 0 || allowed.has(new Date(iso).getTime())));
    blockEl.classList.toggle('bad', !other && !!allowed && shiftMin !== 0 && !allowed.has(new Date(iso).getTime()));
    blockEl.classList.toggle('other', !!other);
    if (ghostLabel) ghostLabel.textContent = strip(iso) + (other ? ' · ' + overCol.dataset.name : '');
  };
  const move = (x, y) => {
    const dy = y - startY;
    shiftMin = Math.round(dy / pxPerMin / 15) * 15;
    const minStart = VIEW_START * 60, maxStart = VIEW_END * 60 - 15;
    shiftMin = Math.max(minStart - startMins, Math.min(maxStart - startMins, shiftMin));
    blockEl.style.top = (origTop + shiftMin * pxPerMin) + 'px';
    const col = colOf(x, y);
    overCol = col || overCol;
    const home = blockEl.closest('.tl-col');
    blockEl.style.transform = overCol && overCol !== home ? 'translateX(' + (overCol.getBoundingClientRect().left - home.getBoundingClientRect().left) + 'px)' : '';
    // Scroll the grid when the finger reaches its top or bottom edge.
    const box = scroller.getBoundingClientRect();
    if (y < box.top + 40) scroller.scrollTop -= 12; else if (y > box.bottom - 40) scroller.scrollTop += 12;
    paint();
  };
  const reset = () => {
    blockEl.classList.remove('lifted', 'ok', 'bad', 'other');
    blockEl.style.top = origTop + 'px'; blockEl.style.transform = '';
    ghostLabel?.remove(); ghostLabel = null;
    lifted = false; shiftMin = 0; overCol = null; allowed = null;
  };
  const drop = () => {
    clearTimeout(timer);
    if (!lifted) return;
    dragEnded = Date.now(); dragging = false;
    const home = blockEl.closest('.tl-col').dataset.name;
    const other = overCol && overCol.dataset.name !== home ? teamList.find((m) => m.display_name === overCol.dataset.name) : null;
    const iso = newIso(), moved = shiftMin !== 0, outside = moved && !!allowed && !allowed.has(new Date(iso).getTime()) && !other;
    reset();
    if (!moved && !other) return;
    openSheetFree(a.id).then((full) => full && confirmMove(full, iso, { anyway: outside, newStaff: other }));
  };
  // Touch: hold still ½ s to lift; moving before that is a normal scroll / swipe.
  blockEl.addEventListener('touchstart', (e) => {
    const t = e.touches[0]; startX = t.clientX; startY = t.clientY;
    timer = setTimeout(lift, 500);
  }, { passive: true });
  blockEl.addEventListener('touchmove', (e) => {
    const t = e.touches[0];
    if (!lifted) { if (Math.abs(t.clientY - startY) > 8 || Math.abs(t.clientX - startX) > 8) clearTimeout(timer); return; }
    e.preventDefault(); move(t.clientX, t.clientY);
  }, { passive: false });
  blockEl.addEventListener('touchend', drop);
  blockEl.addEventListener('touchcancel', () => { clearTimeout(timer); if (lifted) { reset(); dragging = false; } });
  blockEl.addEventListener('contextmenu', (e) => { if (lifted || timer) e.preventDefault(); });
  // Mouse (laptop): press and hold, then drag.
  blockEl.addEventListener('mousedown', (e) => {
    if (e.button !== 0) return;
    startX = e.clientX; startY = e.clientY;
    timer = setTimeout(lift, 400);
    const mm = (ev) => { if (lifted) { ev.preventDefault(); move(ev.clientX, ev.clientY); } else if (Math.abs(ev.clientY - startY) > 6) clearTimeout(timer); };
    const mu = () => { document.removeEventListener('mousemove', mm); document.removeEventListener('mouseup', mu); drop(); };
    document.addEventListener('mousemove', mm); document.addEventListener('mouseup', mu);
  });
}
// The full appointment for the confirm card (the day grid only loads what it draws).
async function openSheetFree(id) {
  const { data, error } = await db.from('appointments').select(MOVE_PICK).eq('id', id).single();
  if (error) { toast('Could not open it: ' + error.message); return null; }
  return data;
}

// ---------- booking a new appointment ----------
// Four numbered steps: client, pet, service, time. Tapping a time shows a
// summary to confirm; after booking, a green "Booked" note stays at the top
// and the new appointment is highlighted in the day.
const bk = { client: null, pets: [], services: [], pet: null, level: 0, late: 0, staff: null, species: 'dog', pick: null, estimate: null, lateManual: false, again: null };
const CATEGORY_NAMES = { groom: 'Full grooms', bath_tidy: 'Bath & tidy', specialist: 'Specialist', nails: 'Nails', add_on: 'Add-ons', program: 'Programs', consult: 'Consults' };
const TIMING_HELP = { 0: 'Up to 1 week past 6 weeks.', 10: '8 days to 4 weeks late (+22% of base).', 40: '5 or more weeks late (+55% of base).' };
const petIcon = (sp) => (sp === 'cat' ? '🐱' : '🐶');

// ---------- Calm staff screens (Dec 18): line icons instead of emojis on buttons and headings ----------
const ICONS = {
  notes: '<path d="M14 3H6a2 2 0 00-2 2v14a2 2 0 002 2h12a2 2 0 002-2V9z"/><path d="M14 3v6h6M8 13h8M8 17h5"/>',
  call: '<path d="M22 16.9v3a2 2 0 01-2.2 2 19.8 19.8 0 01-8.6-3.1 19.5 19.5 0 01-6-6A19.8 19.8 0 012.1 4.2 2 2 0 014.1 2h3a2 2 0 012 1.7c.1.9.4 1.8.7 2.7a2 2 0 01-.5 2.1L8 9.8a16 16 0 006 6l1.3-1.3a2 2 0 012.1-.4c.9.3 1.8.6 2.7.7a2 2 0 011.7 2z"/>',
  text: '<path d="M21 15a2 2 0 01-2 2H7l-4 4V5a2 2 0 012-2h14a2 2 0 012 2z"/>',
  again: '<rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18M12 14v4M10 16h4"/>',
  client: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
  move: '<path d="M15 14l5-5-5-5"/><path d="M20 9H9a5 5 0 000 10h2"/>',
  cancel: '<path d="M18 6L6 18M6 6l12 12"/>',
  cancelall: '<circle cx="12" cy="12" r="9"/><path d="M15 9l-6 6M9 9l6 6"/>',
  sell: '<path d="M6 2L3 6v14a2 2 0 002 2h14a2 2 0 002-2V6l-3-4z"/><path d="M3 6h18M16 10a4 4 0 01-8 0"/>',
  book: '<path d="M12 5v14M5 12h14"/>',
  here: '<path d="M6 8a6 6 0 0112 0c0 7 3 9 3 9H3s3-2 3-9M10.3 21a1.94 1.94 0 003.4 0"/>',
  ready: '<path d="M20 6L9 17l-5-5"/>',
  edit: '<path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 013 3L7 19l-4 1 1-4z"/>',
  cashout: '<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M2 10h20"/>',
  helped: '<path d="M12 5v14M5 12h14"/>',
  star: '<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z"/>',
  cat: '<circle cx="12" cy="13" r="7"/><path d="M9 12h.01M15 12h.01M10.5 15.5c1 .7 2 .7 3 0"/>',
  alert: '<path d="M12 9v4M12 17h.01"/><path d="M10.3 3.9L1.8 18a2 2 0 001.7 3h17a2 2 0 001.7-3L13.7 3.9a2 2 0 00-3.4 0z"/>',
  verify: '<path d="M9 11l3 3L22 4"/><path d="M21 12v7a2 2 0 01-2 2H5a2 2 0 01-2-2V5a2 2 0 012-2h11"/>',
  dog: '<path d="M5 8c0-2 1-4 3-4l1 3h6l1-3c2 0 3 2 3 4v5a7 7 0 01-14 0z"/><path d="M10 12h.01M14 12h.01M11 15.5h2"/>',
};
function ico(name, cls = '') {
  const s = document.createElement('span');
  s.className = 'ico' + (cls ? ' ' + cls : '');
  s.setAttribute('aria-hidden', 'true');
  s.innerHTML = '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">' + (ICONS[name] || '') + '</svg>';
  return s;
}
// Buttons that used an emoji now get the matching line icon (same button, same action).
const EMOJI_ICON = { '📝': 'notes', '📞': 'call', '💬': 'text', '🔁': 'again', '👤': 'client', '↪': 'move', '✖': 'cancelall', '🛍️': 'sell', '＋': 'book', '✏️': 'edit', '💳': 'cashout' };
const iconFor = (emoji) => (EMOJI_ICON[emoji] ? ico(EMOJI_ICON[emoji]) : el('span', { 'aria-hidden': 'true' }, emoji));
// Headings and pop-up titles: no emojis (RULES §8). Pets keep their icon on the visit page header only.
const calmTitle = (t) => (typeof t !== 'string' ? t
  : t.replace(/[\p{Extended_Pictographic}\u2190-\u21FF\u2713\u2714\uFE0F\u200D]/gu, '').replace(/\s{2,}/g, ' ').replace(/^[\s·:]+|[\s·]+$/g, '').trim());
// Fold a section away under its own heading (Times, History).
function foldBox(box, open) {
  if (!box) return null;
  const h = box.querySelector(':scope > h3');
  const d = el('details', { class: 'd-box d-fold', ...(open ? { open: '' } : {}) }, el('summary', {}, h ? h.textContent : 'More'));
  if (h) h.remove();
  d.append(...box.childNodes);
  return d;
}

// ---------- what KIND of appointment (the colours used in DaySmart) ----------
// Groomers keep their own colours on name tags and column headings
// (Ellice purple, Shauntra red); the card or block colour shows the kind.
const KINDS = {
  closed:   { label: 'Closed' },
  personal: { label: 'Personal' },
  block:    { label: 'Time block' },
  strip:    { label: 'Hand strip' },
  shedding: { label: 'Shedding' },
  feline:   { label: 'Feline' },
  nails:    { label: 'Nail trim' },
  dog:      { label: 'Full service dog' },
};
function kindOf(a) {
  if (personalClientIds.has(a.client_id)) return a.status === 'done' ? 'closed' : 'personal';
  const words = a.appointment_items.map((i) => (i.description || '').toLowerCase());
  const all = words.join(' ');
  // Cats are always red, whatever the service and even once the visit is finished (Ellice, Jan 1).
  if (a.appointment_items.some((i) => i.pets?.species === 'cat') || /feline|cat\b/.test(all)) return 'feline';
  if (a.status === 'done') return 'closed';
  if (/strip/.test(all)) return 'strip';
  if (/shed|undercoat/.test(all)) return 'shedding';
  if (words.length && words.every((w) => /nail/.test(w))) return 'nails';
  return 'dog';
}
const clientName = (a) => [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ');
// A personal appointment's real title is in its note: "Personal (from DaySmart): Hairdresser" -> "Hairdresser".
const noteTitle = (a) => (a.notes || '').replace(/^\s*personal\s*(\([^)]*\))?\s*:\s*/i, '').trim();

// ---------- "Who we see" (Jan 1): who our own appointments are with, who they're for and why ----------
// The list is typed in on this screen and lives only in the database: never put a name from it in this file.
let providers = new Map();   // id -> { id, name, kind, sees, active }
let detailOf = new Map();    // appointment id -> { provider_id, for_who, what }
async function loadWhoSee() {
  const [p, d] = await Promise.all([db.from('providers').select('id, name, kind, sees, contact, active').order('name'),
    db.from('personal_details').select('appointment_id, provider_id, for_who, what').order('updated_at', { ascending: false }).limit(1000)]);
  if (!p.error && p.data) providers = new Map(p.data.map((x) => [x.id, x]));
  if (!d.error && d.data) detailOf = new Map(d.data.map((x) => [x.appointment_id, x]));
}
const providerOf = (a) => providers.get(detailOf.get(a.id)?.provider_id);
const personalTitle = (a) => providerOf(a)?.name || noteTitle(a) || detailOf.get(a.id)?.what || 'Personal';
// Under the name: why, and who it's for when it isn't the staff member themselves ("Recheck · a pet's name").
function personalLine(a) {
  const d = detailOf.get(a.id), p = providerOf(a);
  const why = d?.what || p?.kind || '';
  const own = (a.appointment_staff || []).map((s) => s.staff?.display_name);
  const who = (d?.for_who || []).filter((n) => !(own.includes(n) && d.for_who.length === 1)).join(' and ');
  return [why === personalTitle(a) ? '' : why, who].filter(Boolean).join(' · ') || 'Personal';
}
const activeProviders = () => [...providers.values()].filter((p) => p.active).sort((x, y) => x.name.localeCompare(y.name));
const nameTaken = (error) => (error.code === '23505' ? 'That name is already on the list.' : error.message);
// Tap-to-pick buttons. one = a single choice (tap again to clear it).
function tapPick(names, on, one, changed = () => {}) {
  const box = el('div', { class: 'seg who-pick' });
  const draw = () => box.replaceChildren(...names.map(([v, label]) => el('button', { type: 'button', class: on.has(v) ? 'on' : '', 'aria-pressed': String(on.has(v)),
    onclick: () => { const had = on.has(v); if (one) on.clear(); if (had) on.delete(v); else on.add(v); draw(); changed(); } }, label)));
  draw();
  return box;
}
// Fill in one of our own appointments: who it's with, who it's for, what for. Times never change here.
async function openWhoSheet(a, done = () => {}) {
  await loadWhoSee();
  const d = detailOf.get(a.id) || {};
  const own = a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean);
  const withWho = new Set(d.provider_id ? [d.provider_id] : []), forWho = new Set(d.for_who || []);
  const list = activeProviders();
  const now = providers.get(d.provider_id);
  if (now && !now.active) list.push(now);
  const newName = el('input', { placeholder: 'Name', maxlength: '80', 'aria-label': 'Name' }), newKind = el('input', { placeholder: 'What they are, e.g. Dentist', maxlength: '80', 'aria-label': 'What they are' });
  const fresh = el('div', { hidden: true }, newName, newKind);
  const forNames = [...new Set([...own, ...list.flatMap((p) => p.sees || []), ...[...detailOf.values()].flatMap((x) => x.for_who || []), ...forWho])];
  const other = el('input', { placeholder: 'Someone else (optional)', maxlength: '60', 'aria-label': 'Someone else it is for' });
  const what = el('input', { value: d.what || '', placeholder: 'e.g. Recheck', maxlength: '200' });
  const msg = el('p', { class: 'error', role: 'alert' });
  const picks = tapPick([...list.map((p) => [p.id, p.name]), ['new', '+ Someone new']], withWho, true, () => { fresh.hidden = !withWho.has('new'); if (!fresh.hidden) newName.focus(); });
  let close = () => {};
  const save = el('button', { class: 'primary', onclick: async () => {
    msg.textContent = ''; save.disabled = true;
    const fail = (t) => { msg.textContent = t; save.disabled = false; };
    let pid = [...withWho][0] || null;
    if (pid === 'new') {
      if (!newName.value.trim()) return fail('Type a name, or pick someone from the list.');
      const n = await db.from('providers').insert({ name: newName.value.trim(), kind: newKind.value.trim() || null }).select('id').single();
      if (n.error) return fail(nameTaken(n.error));
      pid = n.data.id;
    }
    const who = [...new Set([...forNames.filter((n) => forWho.has(n)), other.value.trim()].filter(Boolean))];
    const r = await db.from('personal_details').upsert({ appointment_id: a.id, provider_id: pid, for_who: who, what: what.value.trim() || null, updated_at: new Date().toISOString() });
    if (r.error) return fail(r.error.message);
    await loadWhoSee(); close(); load(); done();
  } }, 'Save');
  close = sheet(personalTitle(a) === 'Personal' ? 'Personal appointment' : personalTitle(a),
    el('p', { class: 'sheet-when' }, dateFmt.format(new Date(a.starts_at)) + ' · ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at)) + (own.length ? ' · ' + own.join(' + ') : '')),
    noteTitle(a) ? el('p', { class: 'line' }, 'Note: ' + noteTitle(a)) : null,
    el('p', { class: 'mini-label' }, 'Who is it with?'), picks, fresh,
    el('p', { class: 'mini-label' }, 'Who is it for?'), tapPick(forNames.map((n) => [n, n]), forWho, false), other,
    el('label', { class: 'mini-label' }, 'What for?', what), save, msg);
}
// The list itself, opened from CLIENTS: one row each, with the next appointment.
async function openWhoWeSee() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const mine = [...personalClientIds];
  const [, up] = await Promise.all([loadWhoSee(), mine.length ? db.from('appointments').select(PERSONAL_PICK).in('client_id', mine).eq('status', 'booked')
    .gte('starts_at', new Date().toISOString()).order('starts_at').limit(200) : { data: [] }]);
  const coming = (p) => (up.data || []).filter((a) => detailOf.get(a.id)?.provider_id === p.id);
  const row = (p) => { const next = coming(p)[0]; return el('button', { class: 'ag-row see-row k-personal', onclick: () => openProvider(p, coming(p)) },
    el('span', { class: 'ag-what' }, el('strong', {}, p.name), el('small', {}, [p.kind, (p.sees || []).join(', ')].filter(Boolean).join(' · '))),
    el('small', { class: 'see-next' }, up.error ? '' : next ? 'Next: ' + shortDate.format(new Date(next.starts_at)) : 'Nothing booked')); };
  const rows = activeProviders().map(row);
  box.replaceChildren(el('div', { class: 'detail-card staff-page' },
    el('div', { class: 'sc-top' }, el('div', {}, el('h2', {}, 'Who we see'), el('p', {}, 'The people and places we go to. Only staff can see it.')), closeBtn()),
    ...(rows.length ? rows : [el('p', { class: 'muted' }, 'Nobody on the list yet.')]),
    el('button', { class: 'secondary', onclick: () => openProvider(null, []) }, '+ Add someone')));
  box.scrollTop = 0;
}
function openProvider(p, coming) {
  const name = el('input', { value: p?.name || '', maxlength: '80' }), kind = el('input', { value: p?.kind || '', maxlength: '80', placeholder: 'e.g. Vet, Dentist' });
  const sees = el('input', { value: (p?.sees || []).join(', '), placeholder: 'Names with a comma between (optional)' });
  const contact = el('textarea', { rows: '2', maxlength: '300', placeholder: 'Optional' }); contact.value = p?.contact || '';
  const msg = el('p', { class: 'error', role: 'alert' });
  let close = () => {};
  const write = async (row) => {
    const r = p ? await db.from('providers').update(row).eq('id', p.id) : await db.from('providers').insert(row);
    if (r.error) { msg.textContent = nameTaken(r.error); return; }
    close(); await openWhoWeSee(); load();
  };
  close = sheet(p ? p.name : 'Add someone',
    el('label', { class: 'mini-label' }, 'Name', name), el('label', { class: 'mini-label' }, 'What they are', kind), el('label', { class: 'mini-label' }, 'Our pets they see', sees), el('label', { class: 'mini-label' }, 'Address or phone', contact),
    el('button', { class: 'primary', onclick: () => {
      if (!name.value.trim()) { msg.textContent = 'Type a name.'; return; }
      return write({ name: name.value.trim(), kind: kind.value.trim() || null, contact: contact.value.trim() || null, sees: [...new Set(sees.value.split(',').map((x) => x.trim()).filter(Boolean))] });
    } }, 'Save'), msg,
    ...(coming.length ? [el('p', { class: 'mini-label' }, 'Coming up'), ...coming.slice(0, 12).map((a) => agendaRow(personalRow(a), { date: true }, (id) => { close(); openSheet(id); }))] : []),
    p ? el('button', { class: 'd-btn', onclick: async () => { if (await ask('Take ' + p.name + ' off the list?\n\nAppointments already filled in keep the name.')) write({ active: false }); } }, 'Take off the list') : null);
}

// ---------- who has never been here before (Jan 1): new client, or a new pet from a client we know ----------
// An earlier visit counts when it was done or is still booked (some older visits were never closed).
// A new full service or monthly service starts with the free consult (up to 15 minutes, inside the booked time):
// it is only shown, so it never changes a price, a length or the visit itself.
const startsWithConsult = (i) => ['groom', 'bath_tidy', 'program'].includes(i.services?.category) || /full service|bath|hand strip|program|monthly|extraordinaire/i.test(i.description || '');
async function seenBefore(table, ids, from) {
  const seen = new Set();
  for (let n = 0; n < ids.length; n += 60) {
    const part = ids.slice(n, n + 60);
    // One earlier visit per client or pet is enough, so a long history never gets cut off.
    const q = table === 'clients'
      ? db.from('clients').select('id, appointments ( id )').in('id', part).in('appointments.status', ['booked', 'done']).lt('appointments.starts_at', from)
        .limit(1, { foreignTable: 'appointments' })
      : db.from('pets').select('id, appointment_items ( id, appointments!inner ( id ) )').in('id', part)
        .in('appointment_items.appointments.status', ['booked', 'done']).lt('appointment_items.appointments.starts_at', from)
        .limit(1, { foreignTable: 'appointment_items' });
    const { data, error } = await q;
    if (error) { part.forEach((id) => seen.add(id)); continue; }   // can't tell: don't call anyone new
    for (const r of data || []) if ((r.appointments || r.appointment_items || []).length) seen.add(r.id);
    const back = new Set((data || []).map((r) => r.id));
    for (const id of part) if (!back.has(id)) seen.add(id);
  }
  return seen;
}
async function markNews(rows, from) {
  const visits = rows.filter((a) => !personalClientIds.has(a.client_id)).slice().sort((x, y) => new Date(x.starts_at) - new Date(y.starts_at));
  const petsOf = (a) => [...new Set((a.appointment_items || []).map((i) => i.pet_id).filter(Boolean))];
  const [clients, pets] = await Promise.all([
    seenBefore('clients', [...new Set(visits.map((a) => a.client_id))], from),
    seenBefore('pets', [...new Set(visits.flatMap(petsOf))], from)]);
  for (const a of visits) {
    const client = !clients.has(a.client_id);
    const fresh = petsOf(a).filter((id) => !pets.has(id));
    clients.add(a.client_id); fresh.forEach((id) => pets.add(id));
    if (!client && !fresh.length) { visitNews.delete(a.id); continue; }
    visitNews.set(a.id, { client, pets: fresh,
      consult: a.appointment_items.some((i) => (client || fresh.includes(i.pet_id)) && startsWithConsult(i))
        && !a.appointment_items.some((i) => /consult/i.test(i.description || '')) });
  }
}
const newsOf = (a) => (a.status === 'done' ? null : visitNews.get(a.id) || null);
const newsWord = (n) => (n.client ? 'FIRST VISIT' : 'NEW PET');
// The yellow line: who is new, and the free consult when one is included.
const newsLine = (n, cls = '') => el('span', { class: 'news-line ' + cls }, el('b', {}, newsWord(n)), n.consult ? ' + free consult' : '');
const blockKind = (t) => (/time block|not working|christmas|holiday|closed/i.test(t.reason || '') ? 'block' : 'personal');
const kindTag = (k) => el('span', { class: 'kind-tag k-' + k }, KINDS[k].label);

// Segmented buttons (level, timing, groomer, dog/cat): one is "on" at a time.
function segment(id, onPick) {
  $(id).addEventListener('click', (e) => {
    const b = e.target.closest('button'); if (!b) return;
    for (const x of $(id).querySelectorAll('button')) x.classList.toggle('on', x === b);
    onPick(b.dataset.v);
  });
}
segment('level-seg', (v) => { bk.level = Number(v); drawLevelHint(); refreshBooking('level'); });
function setBookingLevel(v) {
  bk.level = v;
  for (const x of $('level-seg').querySelectorAll('button')) x.classList.toggle('on', Number(x.dataset.v) === v);
}
// The pet's usual level fills in; a senior or nervous pet with none gets a suggestion to apply or decline.
function applyPetLevel() {
  setBookingLevel(bk.pet?.usual_level || 0);
  drawLevelHint();
}
function drawLevelHint() {
  const p = bk.pet; const box = $('level-hint');
  if (!p) { box.replaceChildren(); return; }
  const usual = p.usual_level || 0;
  const kids = [];
  if (usual) kids.push(el('p', { class: 'line' }, '📌 ' + p.name + '\'s usual: ' + LEVEL_NAMES[usual] + (p.usual_level_note ? ' (' + p.usual_level_note + ')' : '') + '. Filled in; tap another level to change it for this visit.'));
  else {
    const why = levelReasons(p);
    bk.declined = bk.declined || {};
    if (why.length && !bk.declined[p.id] && !bk.level) kids.push(el('p', { class: 'line' }, '💡 Suggested: Level 1 (' + why.join('; ') + '). ',
      el('button', { type: 'button', class: 'chip', onclick: () => { setBookingLevel(1); drawLevelHint(); refreshBooking('level'); } }, 'Apply'), ' ',
      el('button', { type: 'button', class: 'chip', onclick: () => { bk.declined[p.id] = true; drawLevelHint(); } }, 'Decline')));
  }
  if ('usual_level' in p && bk.level !== usual) kids.push(el('p', { class: 'line' },
    el('button', { type: 'button', class: 'chip', onclick: async (ev) => {
      ev.target.disabled = true;
      const { error } = await db.from('pets').update({ usual_level: bk.level }).eq('id', p.id);
      if (error) { ev.target.disabled = false; ev.target.textContent = 'Didn\'t save, tap again'; return; }
      p.usual_level = bk.level; drawLevelHint(); toast('Saved as ' + p.name + '\'s usual ✓');
    } }, bk.level ? 'Save ' + LEVEL_NAMES[bk.level] + ' as ' + p.name + '\'s usual' : 'Clear ' + p.name + '\'s usual level')));
  box.replaceChildren(...kids);
}
segment('timing-seg', (v) => { bk.lateManual = true; bk.late = Number(v); $('timing-help').textContent = TIMING_HELP[v]; refreshBooking('timing'); });
segment('groomer-seg', (v) => { bk.staff = v; refreshBooking('groomer'); });
segment('np-species-seg', (v) => { bk.species = v; });
$('ignore-rules').addEventListener('change', async (e) => {
  if (e.target.checked && !await ask('Book outside the rules?\n\nThis skips the no-gaps rule, nail grouping, daily limits and CLOSED days. Only for a squeeze-in you have planned.')) e.target.checked = false;
  refreshBooking('rules');
});

$('new-appt').addEventListener('click', async () => {
  $('booking').hidden = false; $('new-appt').hidden = true; $('booked-banner').hidden = true;
  $('booking-day').textContent = $('date-label').textContent;
  if (!bk.services.length) {
    const { data } = await db.from('services').select('id, name, species, category, base_price, alacarte_price, planned_minutes, active, sort_order').eq('active', true).order('sort_order');
    bk.services = data || [];
  }
  searchClients();
});
$('close-booking').addEventListener('click', resetBooking);
function resetBooking() {
  document.getElementById('again-hint')?.remove();
  document.getElementById('rebook')?.remove();
  bk.again = null; bk.lateManual = false;
  $('booking').hidden = true; $('new-appt').hidden = false;
  bk.client = null; bk.pet = null; bk.pick = null;
  $('pet-area').hidden = true; $('client-search').value = '';
  $('client-pick').hidden = false; $('change-client').hidden = true; $('chosen-client').textContent = '';
  $('client-results').replaceChildren(); $('times').replaceChildren(); $('confirm-box').hidden = true;
  $('booking-msg').textContent = ''; $('notes').value = '';
}
$('change-client').addEventListener('click', () => {
  bk.client = null; $('client-pick').hidden = false; $('change-client').hidden = true;
  $('chosen-client').textContent = ''; $('pet-area').hidden = true; searchClients();
});

let searchTimer;
async function searchClients() {
  const q = $('client-search').value.trim().replace(/[%,()]/g, '');
  let query = db.from('clients').select('id, first_name, last_name, phone').eq('status', 'active').order('first_name').limit(12);
  if (q) query = query.or(`first_name.ilike.%${q}%,last_name.ilike.%${q}%`);
  const { data, error } = await query;
  if (error) { $('client-results').replaceChildren(el('p', { class: 'error' }, error.message)); return; }
  if (!data.length) {
    $('client-results').replaceChildren(el('p', { class: 'line' }, 'No client matches "' + q + '". Tap "+ New client" to add one.'));
    return;
  }
  $('client-results').replaceChildren(...data.map((c) =>
    el('button', { class: 'tile', onclick: () => chooseClient(c) },
      el('span', { class: 'tile-main' }, [c.first_name, c.last_name].filter(Boolean).join(' ')),
      c.phone ? el('span', { class: 'tile-sub' }, c.phone) : null)));
}
$('client-search').addEventListener('input', () => { clearTimeout(searchTimer); searchTimer = setTimeout(searchClients, 250); });
$('new-client-btn').addEventListener('click', () => { $('new-client').hidden = false; });
$('nc-save').addEventListener('click', async () => {
  const first = $('nc-first').value.trim();
  if (!first) { $('booking-msg').textContent = 'Add a first name.'; return; }
  const { data, error } = await db.from('clients').insert({
    first_name: TEST_MODE && !first.startsWith('TEST') ? 'TEST ' + first : first,
    last_name: $('nc-last').value.trim() || null, phone: $('nc-phone').value.trim() || null, is_test: TEST_MODE,
  }).select('id, first_name, last_name').single();
  if (error) { $('booking-msg').textContent = error.message; return; }
  $('new-client').hidden = true; chooseClient(data);
});
async function chooseClient(c) {
  bk.client = c;
  $('chosen-client').textContent = '✓ ' + [c.first_name, c.last_name].filter(Boolean).join(' ');
  $('client-pick').hidden = true; $('change-client').hidden = false;
  $('client-results').replaceChildren(); $('pet-area').hidden = false;
  await loadPets();
}
async function loadPets(selectId) {
  const { data } = await petsWithLevel('id, name, species, weight_lbs', (q) => q.eq('client_id', bk.client.id).eq('status', 'active').order('name'));
  bk.pets = data || [];
  bk.pet = bk.pets.find((p) => p.id === selectId) || bk.pets[0] || null;
  drawPets();
  applyPetLevel();
  fillServices();
}
function drawPets() {
  bookingRabies();
  if (!bk.pets.length) { $('pet-tiles').replaceChildren(el('p', { class: 'line' }, 'No pets yet. Tap "+ New pet".')); return; }
  $('pet-tiles').replaceChildren(...bk.pets.map((p) =>
    el('button', { class: 'tile' + (bk.pet && p.id === bk.pet.id ? ' on' : ''), onclick: () => { bk.pet = p; drawPets(); applyPetLevel(); fillServices(); } },
      el('span', { class: 'tile-main' }, petIcon(p.species) + ' ' + p.name),
      el('span', { class: 'tile-sub' }, p.species + (p.weight_lbs ? ' · ' + p.weight_lbs + ' lb' : '')))));
}
$('new-pet-btn').addEventListener('click', () => { $('new-pet').hidden = false; });
$('np-save').addEventListener('click', async () => {
  const name = $('np-name').value.trim();
  if (!name) { $('booking-msg').textContent = 'Add the pet\'s name.'; return; }
  const { data, error } = await db.from('pets').insert({
    client_id: bk.client.id, name, species: bk.species,
    weight_lbs: $('np-weight').value ? Number($('np-weight').value) : null,
  }).select('id').single();
  if (error) { $('booking-msg').textContent = error.message; return; }
  $('new-pet').hidden = true; $('np-name').value = ''; $('np-weight').value = '';
  loadPets(data.id);
});
function currentPet() { return bk.pet; }
function currentService() { return bk.services.find((s) => s.id === $('service').value); }
function fillServices() {
  const pet = currentPet();
  const list = pet ? bk.services.filter((s) => (s.species === pet.species || s.species === 'any') && s.category !== 'retail') : [];
  const groups = [];
  for (const s of list) {
    const label = CATEGORY_NAMES[s.category] || 'Other';
    let g = groups.find((x) => x.label === label);
    if (!g) { g = { label, items: [] }; groups.push(g); }
    g.items.push(s);
  }
  $('service').replaceChildren(...groups.map((g) => el('optgroup', { label: g.label },
    ...g.items.map((s) => el('option', { value: s.id }, s.name + ' · ' + svcPrice(s) + (s.planned_minutes ? ' · ' + s.planned_minutes + ' min' : ''))))));
  bk.family = null;
  pickBand();
  refreshBooking();
}
// Weight band: when staff pick a service family, the band that fits the pet's weight is chosen.
// Picking another band of the same family is respected (staff know best).
function pickBand() {
  const pet = currentPet(); const s = currentService(); const note = $('band-note');
  if (!s) { if (note) note.textContent = ''; return; }
  const fam = bandFamily(s.name);
  const banded = BAND_RE.test(s.name) || bk.services.some((x) => x.id !== s.id && bandFamily(x.name) === s.name);
  const sameFamily = bk.family === fam; bk.family = fam;
  let text = '';
  if (banded && !sameFamily) {
    const fit = bandPick(bk.services, s, Number(pet?.weight_lbs) || 0);
    if (fit && fit.id !== s.id) $('service').value = fit.id;
    text = pet?.weight_lbs ? '⚖ Size picked from ' + pet.name + '\'s ' + pet.weight_lbs + ' lb on file. Pick another size if needed.'
      : '⚖ No weight on file for ' + (pet?.name || 'this pet') + ': check the size.';
  } else if (banded && note) text = note.textContent;
  if (note) note.textContent = text;
}
$('service').addEventListener('change', () => { pickBand(); refreshBooking('service'); });

async function refreshBooking(changed) {
  const seq = bk.seq = (bk.seq || 0) + 1;
  const pet = currentPet(); const service = $('service').value;
  bk.pick = null; $('confirm-box').hidden = true;
  $('times').replaceChildren(); $('booking-msg').textContent = '';
  if (!pet || !service) { $('estimate').textContent = '–'; return; }
  if (changed !== 'groomer' && changed !== 'level' && changed !== 'timing') {
    const { data: who } = await db.from('service_staff').select('staff_id, role, staff ( display_name )')
      .eq('service_id', service).in('pet_species', [pet.species, 'any']);
    const leads = (who || []).filter((w) => w.role === 'lead');
    $('groomer-row').hidden = leads.length < 2;
    bk.staff = leads.length > 1 ? leads[0].staff_id : null;
    $('groomer-seg').replaceChildren(...leads.map((w, i) => el('button', { 'data-v': w.staff_id, class: i === 0 ? 'on' : '' }, w.staff?.display_name || 'Groomer')));
  }
  // The date decides Catch-up / Reset; a tap on Timing overrides it (to waive).
  if (!['timing', 'level', 'groomer', 'rules'].includes(changed)) bk.lateManual = false;
  const { data: e, error: estError } = await db.rpc('staff_estimate', { p_pet: pet.id, p_service: service, p_day: day,
    p_level: bk.level, p_late: bk.lateManual ? bk.late : null });
  if (seq !== bk.seq) return;
  if (!e) { bk.estimate = null; $('estimate').textContent = '–'; if (estError) $('booking-msg').textContent = estError.message; }
  else {
    if (!bk.lateManual) {
      bk.late = e.daysLate < 8 ? 0 : e.daysLate <= 28 ? 10 : 40;
      for (const x of $('timing-seg').querySelectorAll('button')) x.classList.toggle('on', Number(x.dataset.v) === bk.late);
      $('timing-help').textContent = (e.daysLate ? e.daysLate + ' days past 6 weeks on this date. ' : 'On schedule for this date. ') + TIMING_HELP[bk.late];
    }
    // Last time: the visit being rebooked (same service), else this pet's last visit of this service.
    const again = bk.again && bk.again.serviceId === service && bk.again.petId === pet.id ? bk.again : null;
    const last = again ? { price: again.price, day: again.day, late: again.late }
      : { price: Number(e.lastPrice) || 0, day: e.lastDay, late: e.lastWasLate };
    let price = Number(e.price);
    // Keep the client's last price (never a surcharged one); a later date never goes below it.
    if (!e.rule && !bk.level && last.price > 0 && !last.late) price = bk.late ? Math.max(price, last.price) : last.price;
    bk.estimate = price;
    const note = [last.price > 0 ? 'Last time ' + money(last.price) + (last.day ? ' (' + shortDayFmt.format(torontoMidnight(last.day).getTime() + 12 * 3600000) + ')' : '') : '',
      price !== Number(e.price) ? 'menu today ' + money(e.price) : ''].filter(Boolean).join(' · ');
    $('estimate').replaceChildren(money(price), ...(note ? [el('small', { class: 'est-last' }, note)] : []));
  }
  drawRebook();
  $('times').replaceChildren(el('p', { class: 'line' }, 'Finding open times...'));
  const { data: times, error } = await db.rpc($('ignore-rules').checked ? 'available_starts_any' : 'available_starts', { p_pet: pet.id, p_service: service, p_day: day, p_staff: bk.staff });
  if (seq !== bk.seq) return;
  $('times').replaceChildren();
  if (error) { $('booking-msg').textContent = error.message; return; }
  drawWhyNot();
  if (!times.length) { $('booking-msg').textContent = 'No open times on this day for this service. Try another day with the arrows at the top.'; return; }
  const parts = [['Morning', 0, 12], ['Afternoon', 12, 17], ['Evening', 17, 24]];
  for (const [label, from, to] of parts) {
    const inPart = times.filter((t) => { const h = Number(new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', hour12: false }).format(new Date(t))); return h >= from && h < to; });
    if (!inPart.length) continue;
    $('times').append(el('p', { class: 'mini-label' }, label),
      el('div', { class: 'times' }, ...inPart.map((t) => el('button', { 'data-t': t, onclick: () => pickTime(t) }, timeFmt.format(new Date(t))))));
  }
}

// "Why isn't a time showing?" (Dec 10): type any time, get the plain reason, for staff AND for clients online.
function drawWhyNot() {
  const pet = currentPet(); const service = $('service').value;
  if (!pet || !service) { $('why-box').replaceChildren(); return; }
  const input = el('input', { type: 'time', step: 900, value: '10:00' });
  const out = el('div', { class: 'why-out' });
  const ask = async () => {
    out.replaceChildren(el('p', { class: 'line' }, 'Checking...'));
    const { data, error } = await db.rpc('staff_why_not', { p_pet: pet.id, p_service: service, p_day: day, p_time: input.value, p_staff: bk.staff });
    if (error) { out.replaceChildren(el('p', { class: 'error' }, 'Couldn\'t check: ' + error.message)); return; }
    out.replaceChildren(
      el('p', {}, el('strong', {}, 'Booking it here: '), data.staff),
      data.online ? el('p', {}, el('strong', {}, 'Clients online: '), data.online) : null);
  };
  $('why-box').replaceChildren(el('details', { class: 'more-options why-not' },
    el('summary', {}, 'Why isn\'t a time showing?'),
    el('p', { class: 'hint' }, 'Pick a time to see why it can or can\'t be booked, here and online.'),
    el('div', { class: 'why-row' }, input, el('button', { class: 'mini', onclick: ask }, 'Check')), out));
}

// Tapping a time selects it and shows what will be booked, with one "Book it" button.
function pickTime(t) {
  bk.pick = t;
  for (const b of $('times').querySelectorAll('button')) b.classList.toggle('on', b.dataset.t === t);
  const s = currentService(); const pet = currentPet();
  const end = new Date(new Date(t).getTime() + (s?.planned_minutes || 0) * 60000);
  const groomer = $('groomer-row').hidden ? '' : ' with ' + $('groomer-seg').querySelector('.on')?.textContent;
  const msg = el('p', { class: 'error' });
  const price = el('input', { type: 'number', step: '0.01', min: '0', inputmode: 'decimal', value: bk.estimate == null ? '' : Number(bk.estimate).toFixed(2) });
  $('confirm-box').replaceChildren(
    el('p', { class: 'confirm-title' }, 'Book this?'),
    el('p', {}, el('strong', {}, petIcon(pet.species) + ' ' + pet.name), ' · ' + s.name),
    el('p', {}, $('date-label').textContent + ', ' + timeFmt.format(new Date(t)) + (s?.planned_minutes ? ' – ' + timeFmt.format(end) : '') + groomer),
    el('label', { class: 'mini-label' }, 'Estimate (plus HST), change it if needed', price),
    el('button', { class: 'primary', onclick: (e) => book(t, e.target, msg, price.value) }, 'Book it'),
    el('button', { class: 'link', onclick: () => { bk.pick = null; $('confirm-box').hidden = true; for (const b of $('times').querySelectorAll('button')) b.classList.remove('on'); } }, 'Pick a different time'),
    msg);
  $('confirm-box').hidden = false;
  $('confirm-box').scrollIntoView({ behavior: 'smooth', block: 'center' });
}
let justBooked = null;
async function book(startIso, button, msg, typed, rabiesReason) {
  const pet = currentPet(); const s = currentService();
  button.disabled = true; button.textContent = 'Booking...';
  const price = typed === '' || typed == null ? null : Number(typed);
  const { data: id, error } = await db.rpc('staff_book', {
    p_pet: pet.id, p_service: $('service').value, p_starts: startIso,
    p_level: bk.level, p_late: bk.late,
    p_staff: bk.staff, p_notes: $('notes').value || null, p_price: price, p_anyway: $('ignore-rules').checked,
    p_rabies_reason: rabiesReason || null,
  });
  if (error && /RABIES_BOOK:/.test(error.message)) {
    // Rabies stop (SH-8): verify, or override with a one-line reason that is kept.
    button.disabled = false; button.textContent = 'Book it';
    const why = el('input', { type: 'text', maxlength: '300', placeholder: 'Why, e.g. vet confirmed by phone' });
    msg.replaceChildren(el('span', {}, '💉 ' + error.message.replace(/^.*RABIES_BOOK:\s*/, '') + ' Verify it first, or override: '), why,
      el('button', { class: 'secondary', onclick: () => { if (why.value.trim()) book(startIso, button, msg, typed, why.value.trim()); } }, 'Override and book'));
    return;
  }
  if (error) { msg.textContent = error.message; button.disabled = false; button.textContent = 'Book it'; return; }
  justBooked = id;
  const banner = $('booked-banner');
  banner.replaceChildren(
    el('strong', {}, '✓ Booked'),
    el('span', {}, ' ' + pet.name + ' · ' + s.name + ' · ' + $('date-label').textContent + ' at ' + timeFmt.format(new Date(startIso)) + ' · Estimate ' + money(price ?? bk.estimate)),
    el('button', { class: 'link', onclick: () => { banner.hidden = true; } }, 'OK'));
  banner.hidden = false;
  resetBooking();
  $('booked-banner').hidden = false;
  await load();
  window.scrollTo({ top: 0, behavior: 'smooth' });
}

// ---------- timeline view: the day at a glance, one column per groomer ----------
// Available hours stay 9 AM to 8 PM (OPEN_HOUR/CLOSE_HOUR). The Day grid shows more than that, 7 AM to 9 PM
// (Dec 19, Ellice: "we do sometimes use that space to book"). The extra hours are shaded as outside available hours;
// a visit there still shows in its real place, and dragging a visit there works with the usual "outside the rules" warning.
const OPEN_HOUR = 9, CLOSE_HOUR = 20, PX_PER_HOUR = 56;
const VIEW_START = 7, VIEW_END = 21;
// The day opens on the hour grid, one column per groomer, like DaySmart (audit plan stage 7, Dec 11).
// Once per device: switch to the grid; after that whatever they pick last is remembered.
if (saved('gridDefault', '') !== '1') { remember('view', 'timeline'); remember('dayView', 'timeline'); remember('gridDefault', '1'); }
let view = saved('view', 'timeline');
if (!['list', 'timeline', 'month', 'week'].includes(view)) view = 'timeline';
$('view-list').addEventListener('click', () => { view = 'list'; remember('view', view); remember('dayView', view); load(); });
// HOME tab: back to the calendar, on today.
$('tab-today').addEventListener('click', () => { closePages(); day = todayInToronto(); load(); });

// ---------- CLIENTS and MORE: each is its own page (Ellice, Dec 17) ----------
// They sit UNDER the client/visit cards and the pop-up sheets, so whatever opens from them shows on top,
// and the bottom tabs stay visible. HOME closes them.
function setTabOn(which) {
  for (const [id, k] of [['tab-today', 'home'], ['open-clients', 'clients'], ['open-texts', 'texts'], ['open-family', 'family'], ['open-more', 'more']]) $(id).classList.toggle('on', which === k);
  // The family page sits over the calendar; HOME stays lit underneath it so the bottom bar looks the same.
  if (which === 'family') $('tab-today').classList.add('on');
}
const openPageName = () => (!$('clients-page').hidden ? 'clients' : !$('more-page').hidden ? 'more' : !$('family-page').hidden ? 'family' : 'home');
function openPage(which) {
  closeFullScreens();
  $('clients-page').hidden = which !== 'clients';
  $('more-page').hidden = which !== 'more';
  $('family-page').hidden = which !== 'family';
  document.body.classList.add('page-open');
  setTabOn(which);
}
function closePages() {
  if (isAcct()) return;
  $('clients-page').hidden = true; $('more-page').hidden = true; $('family-page').hidden = true;
  document.body.classList.remove('page-open');
  setTabOn(document.body.classList.contains('tabs-over') ? 'texts' : 'home');
}
// 👤 CLIENTS: search (finds everyone) + Active / Archived lists by last visit.
$('open-clients').addEventListener('click', () => { openPage('clients'); drawStaffCards(); loadClientList(); });
function closeFind() { $('find-client').value = ''; $('find-results').replaceChildren(); }
let clientListMode = 'active';
$('cl-active').addEventListener('click', () => { clientListMode = 'active'; loadClientList(); });
$('cl-archived').addEventListener('click', () => { clientListMode = 'archived'; loadClientList(); });
let clientListToken = 0;
async function loadClientList() {
  const token = ++clientListToken;
  const box = $('client-list');
  $('cl-active').classList.toggle('on', clientListMode === 'active');
  $('cl-archived').classList.toggle('on', clientListMode === 'archived');
  box.replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  // Worked out in the database (staff_client_list, SH-4): active = a visit in the past 12 months or one booked ahead,
  // and not marked inactive; archived = last visit 12 to 24 months ago, or marked inactive. Search still finds everyone.
  const { data, error } = await db.rpc('staff_client_list', { p_mode: clientListMode });
  if (token !== clientListToken) return;
  if (error) { box.replaceChildren(el('p', { class: 'error' }, 'Could not load the clients: ' + error.message)); return; }
  const people = (data || []).filter((c) => !personalClientIds.has(c.id));
  const name = (c) => [c.first_name, c.last_name].filter(Boolean).join(' ');
  box.replaceChildren(
    el('p', { class: 'mini-label' }, people.length + (clientListMode === 'active' ? ' active clients (a visit in the past 12 months, or a visit booked)' : ' archived clients (last visit 12 to 24 months ago, or marked inactive)')),
    ...people.map((c) => el('button', { class: 'tile', onclick: () => openClient(c.id) },
      el('span', { class: 'tile-main' }, name(c) || '(no name)'),
      el('span', { class: 'tile-sub' }, [(c.pets || []).filter((p) => p.status === 'active' || c.status !== 'active').map((p) => petIcon(p.species) + ' ' + p.name).join('  '),
        c.status !== 'active' ? 'inactive' + (c.inactive_reason ? ': ' + c.inactive_reason : '') : '',
        c.last_done ? 'last visit ' + shortDate.format(new Date(c.last_done)) : '',
        c.next_at && !c.last_done ? 'first visit ' + shortDate.format(new Date(c.next_at)) : ''].filter(Boolean).join(' · ')))));
}
// 👪 FAMILY: the private family area, drawn by /family/ in its own look (same sign-in, so no second login).
// The tab only shows for staff who are family helpers (or before anyone is set up). The database decides;
// family_badge never returns client information, and family pages never touch client tables.
async function countFamily() {
  if (!me || isAcct() || me.role === 'reviewer') return;
  const { data } = await db.rpc('family_badge');
  const show = !!(data && (data.member || data.can_set_up));
  $('open-family').hidden = !show;
  const n = data?.count || 0;
  $('family-count').hidden = !n; $('family-count').textContent = n;
}
$('open-family').addEventListener('click', () => {
  openPage('family');
  const f = $('family-frame');
  if (!f.src) f.src = '../family/?in=staff';
  else f.contentWindow?.postMessage('family-refresh', location.origin);
  setTimeout(countFamily, 4000);
});
// ☰ MORE: Notifications first, then Skin & Coat School, Reports, Blocked clients, Settings.
function showMore(which) {
  if (isAcct()) which = 'reports';
  $('more-home').hidden = which !== 'home'; $('notifs').hidden = which !== 'notifs'; $('settings').hidden = which !== 'settings';
  $('reports').hidden = which !== 'reports';
  $('more-back').hidden = which === 'home';
  $('more-title').textContent = isAcct() ? 'Accounting' : { home: 'More', notifs: 'Notifications', settings: 'Settings', reports: 'Reports' }[which];
  if (which === 'reports') drawReports();
  if (which === 'notifs') { $('requests').hidden = true; drawNotifs(); }
  if (which === 'settings') {
    $('close-day').textContent = 'Mark salon closed on ' + shortDayFmt.format(torontoMidnight(day).getTime() + 12 * 3600000) + ' (weather or emergency)';
    showSettings();
  }
  $('more-page').querySelector('.page-body').scrollTop = 0;
}
$('open-more').addEventListener('click', () => { openPage('more'); showMore('home'); });
$('more-back').addEventListener('click', () => showMore('home'));
$('open-notifs').addEventListener('click', () => showMore('notifs'));
$('open-settings').addEventListener('click', () => showMore('settings'));
$('open-blocked').addEventListener('click', () => showBlocked());
$('open-lessons').addEventListener('click', () => showLessonInterest());
$('open-photos').addEventListener('click', () => showPhotoList());
$('open-needed').addEventListener('click', () => showStillNeeded());
$('open-rabies-list').addEventListener('click', () => openRabiesList());
$('open-reports').addEventListener('click', () => showMore('reports'));
$('open-sell').addEventListener('click', () => openSell(null));
$('open-giftcards').addEventListener('click', () => openGiftCards());
$('open-care').addEventListener('click', () => openCare());
$('open-addons').addEventListener('click', () => openAddOnAsks());
$('open-orders').addEventListener('click', () => openProductOrders());
$('open-fund').addEventListener('click', () => openCareFund());
$('open-words').addEventListener('click', () => openWords());
// ---------- 📊 Reports (SH-5, Dec 18): money in, sales, HST, tips, by groomer, downloads ----------
// All the adding up happens in the database (staff_money_report), so every screen and download shows the same numbers.
const METHOD_WORD = { debit: 'Debit', visa: 'Visa', mastercard: 'Mastercard', cash: 'Cash', etransfer: 'e-Transfer', gift_card: 'Gift card', credit: 'Credit (before Visa/Mastercard)', other: 'Other' };
const KIND_WORD = { groom: 'Grooms', bath_tidy: 'Baths and tidies', nails: 'Nails', program: 'Monthly program', add_on: 'Add-ons', consult: 'Consults', retail: 'Products', other: 'DaySmart or other' };
const fill = (node, ...kids) => node.replaceChildren(...kids.filter((k) => k != null));
const rep = { range: 'month', tab: 'summary', from: null, to: null, data: null, names: true };  // names: client and pet names in the Accountant pack (off = references only)
const isoDay = (d) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(d);
function reportRange(range) {
  const today = isoDay(new Date()), [y, m] = today.split('-').map(Number);
  const pad = (n) => String(n).padStart(2, '0');
  const lastOfMonth = (yy, mm) => yy + '-' + pad(mm) + '-' + pad(new Date(Date.UTC(yy, mm, 0)).getUTCDate());
  const dow = new Date(today + 'T12:00:00Z').getUTCDay();           // 0 = Sunday
  if (range === 'today') return [today, today];
  if (range === 'week') return [addDays(today, -((dow + 6) % 7)), today]; // weeks start Monday
  if (range === 'month') return [y + '-' + pad(m) + '-01', today];
  if (range === 'lastmonth') { const ly = m === 1 ? y - 1 : y, lm = m === 1 ? 12 : m - 1; return [ly + '-' + pad(lm) + '-01', lastOfMonth(ly, lm)]; }
  if (range === 'lastquarter') { const q = Math.floor((m - 1) / 3), qy = q === 0 ? y - 1 : y, qs = q === 0 ? 10 : (q - 1) * 3 + 1;
    return [qy + '-' + pad(qs) + '-01', lastOfMonth(qy, qs + 2)]; }
  if (range === 'year') return [y + '-01-01', today];
  if (range === 'lastyear') return [(y - 1) + '-01-01', (y - 1) + '-12-31'];
  return [rep.from || today, rep.to || today];
}
const rangeLabel = (f, t) => {
  const fmt = new Intl.DateTimeFormat('en-CA', { timeZone: 'UTC', month: 'short', day: 'numeric', year: 'numeric' });
  const d = (x) => fmt.format(new Date(x + 'T12:00:00Z'));
  return f === t ? d(f) : d(f) + ' to ' + d(t);
};
async function drawReports() {
  const box = $('reports');
  const [f, t] = reportRange(rep.range);
  rep.from = f; rep.to = t;
  const chips = el('div', { class: 'rep-chips' }, ...[['today', 'Today'], ['week', 'This week'], ['month', 'This month'], ['lastmonth', 'Last month'], ['lastquarter', 'Last quarter'],
    ['year', 'This year'], ['lastyear', 'Last year'], ['custom', 'Pick dates']].map(([k, label]) =>
    el('button', { class: 'rep-chip' + (rep.range === k ? ' on' : ''), onclick: () => { rep.range = k; drawReports(); } }, label)));
  const custom = rep.range === 'custom' ? (() => {
    const a = el('input', { type: 'date', value: f }), b = el('input', { type: 'date', value: t });
    return el('div', { class: 'rep-custom' }, el('label', { class: 'mini-label' }, 'From', a), el('label', { class: 'mini-label' }, 'To', b),
      el('button', { class: 'secondary', onclick: () => { rep.from = a.value; rep.to = b.value; drawReports(); } }, 'Show'));
  })() : null;
  const tabs = el('div', { class: 'rep-tabs' }, ...[['summary', 'Summary'], ['days', 'By day'], ['payments', 'Payments'], ['export', 'Download']].map(([k, label]) =>
    el('button', { class: rep.tab === k ? 'on' : '', onclick: () => { rep.tab = k; drawReportBody(); } }, label)));
  const body = el('div', { id: 'rep-body' }, el('p', { class: 'muted' }, 'Adding up…'));
  const acctBar = isAcct() ? el('div', { class: 'acct-bar' }, el('span', {}, 'Look only. Pick the dates, then Download for the Accountant pack.'), ACCOUNTING ? el('a', { class: 'link', href: '../' }, '‹ Back to my pets')
    : BOOKS ? el('div', { class: 'acct-links' }, el('a', { class: 'link', href: '../' }, '‹ My pets'), el('button', { class: 'link', onclick: async () => { await db.auth.signOut({ scope: 'local' }); location.replace('../accounting/'); } }, 'Sign out'))
    : el('button', { class: 'link', onclick: async () => { await db.auth.signOut(); location.reload(); } }, 'Sign out')) : null;
  const early = booksNote(f) ? el('p', { class: 'acct-early' }, booksNote(f)) : null;
  fill(box, acctBar, isAcct() ? accountantCard() : null, chips, custom, el('p', { class: 'muted rep-range' }, rangeLabel(f, t)), early, tabs, body);
  const [{ data, error }, lpRes, sbRes] = await Promise.all([db.rpc('staff_money_report', { p_from: f, p_to: t }),
    db.rpc('staff_late_pickup_summary', { p_from: f, p_to: t }), db.rpc('staff_sent_by_summary', { p_from: f, p_to: t })]);
  if (rep.from !== f || rep.to !== t) return;                    // a newer range was picked meanwhile
  if (error) { fill(body, el('p', { class: 'error' }, 'Could not load the report: ' + (error.hint || error.message))); return; }
  rep.data = data;
  rep.data.late_pickup = lpRes.error ? null : lpRes.data;        // late pickup fees on their own line (Dec 19)
  rep.data.sent_by = sbRes.error ? null : sbRes.data;            // new clients by who sent them (Jan 1)
  drawReportBody();
}
function repCard(title, rows, foot, cls) {
  return el('section', { class: 'rep-card' + (cls ? ' ' + cls : '') }, el('h3', {}, title),
    ...rows.filter(Boolean).map(([label, value, extra]) => el('div', { class: 'd-row' + (extra === 'total' ? ' total' : ''), onclick: typeof extra === 'function' ? extra : null },
      el('span', {}, label), el('strong', {}, value))),
    foot ? el('p', { class: 'line' }, foot) : null);
}
function drawReportBody() {
  const body = $('rep-body'), d = rep.data;
  if (!body || !d) return;
  for (const b of document.querySelectorAll('.rep-tabs button')) b.classList.toggle('on', b.textContent === { summary: 'Summary', days: 'By day', payments: 'Payments', export: 'Download' }[rep.tab]);
  const s = d.sales, mi = d.money_in, n = (x) => Number(x || 0);
  if (rep.tab === 'summary') {
    const hstOnSales = n(s.hst) - n(s.hst_in_fees);
    const methods = Object.entries(mi.by_method || {}).sort((a, b) => n(b[1].total) - n(a[1].total));
    const shareNote = d.by_groomer.length ? 'Services before HST. Tips: ' + d.by_groomer.map((g) => g.name + ' ' + money(g.tips)).join(' · ') + '. A helper is credited for the minutes they helped (🤝).' : null;
    const kinds = Object.entries(d.by_kind || {}).filter(([, v]) => n(v) !== 0).sort((a, b) => n(b[1]) - n(a[1]));
    const checks = d.checks || {};
    const gcs = d.gift_cards || {}, gcBusy = n(gcs.sold) || n(gcs.used) || n(gcs.owed_now) || n(gcs.refunded_to_cards);
    fill(body, 
      el('section', { class: 'rep-hero' }, el('span', {}, 'Money in'), el('strong', {}, money(mi.total)),
        el('span', {}, s.visits + ' visits · ' + (n(s.product_sales) ? s.product_sales + ' product sales · ' : '') + mi.count + ' payments')),
      n(mi.count) === 0 ? el('p', { class: 'line' }, 'Nothing recorded for these dates. Visits only count here once they are cashed out in this system.') : null,
      repCard('Sales', [['Services (before HST)', money(s.services)], ['Products (before HST)', money(s.products)],
        ['HST on services and products', money(hstOnSales)], ['Fees collected (HST included)', money(s.fees)], ['Tips', money(s.tips)],
        gcBusy ? ['Sales total', money(n(s.services) + n(s.products) + hstOnSales + n(s.fees) + n(s.tips)), 'total'] : ['Money in', money(mi.total), 'total']],
        [n(s.not_split) ? s.not_split + ' payment(s) have no HST/tip split yet.' : null,
         gcBusy ? 'Visits and products paid with a gift card count here as sales (with their HST) on the day the card is used.' : null].filter(Boolean).join(' ') || null),
      gcBusy ? repCard('🎁 Gift cards', [['Gift cards sold · ' + n(gcs.sold_count), money(gcs.sold)], ['Paid with gift cards', money(gcs.used)],
        n(gcs.refunded_to_cards) ? ['Refunds put back on cards', money(gcs.refunded_to_cards)] : null,
        ['Owed on cards now (all dates) · ' + n(gcs.open_now) + ' cards', money(gcs.owed_now), 'total']],
        'Selling a card is money in but not a sale, so no HST then. HST is charged when a card is used. What is left on cards is owed to clients until they use it. Money in = sales − paid with gift cards + gift cards sold.') : null,
      d.refunds && n(d.refunds.count) ? repCard('Refunds', [['Refunds given · ' + d.refunds.count, '−' + money(n(d.refunds.total) + n(d.refunds.to_gift_cards))],
        n(d.refunds.to_gift_cards) ? ['of which put back on gift cards', '−' + money(d.refunds.to_gift_cards)] : null,
        ['of which HST', '−' + money(d.refunds.hst)], ['of which tips', '−' + money(d.refunds.tips)],
        ['Money in after refunds', money(mi.after_refunds), 'total']], 'Refunds count on the day they were given. Earlier days don\'t change.') : null,
      repCard('How clients paid', methods.map(([m, v]) => [(METHOD_WORD[m] || m) + ' · ' + v.count, money(v.total)])),
      repCard('By groomer', d.by_groomer.map((g) => [g.name + ' · ' + g.visits + ' visits', money(g.services)]), shareNote),
      kinds.length ? repCard('By service type', kinds.map(([k, v]) => [KIND_WORD[k] || k, money(v)]), 'Before HST. Visits imported from DaySmart have no menu link, so they show as "DaySmart or other".') : null,
      repCard('HST', [['On services and products (13%)', money(hstOnSales)], ['Inside fees (13/113)', money(s.hst_in_fees)], ['HST collected', money(s.hst), 'total']],
        'Your accountant decides what is remitted.'),
      repCard('Fees and free visits', [['Fees charged', money(d.fees.charged)], ['Fees waived · ' + d.fees.waived_count, money(d.fees.waived)],
        d.late_pickup && (n(d.late_pickup.count) || n(d.late_pickup.waived_count))
          ? ['of which late pickup · ' + n(d.late_pickup.count) + (n(d.late_pickup.waived_count) ? ' (' + d.late_pickup.waived_count + ' waived)' : ''), money(d.late_pickup.charged)] : null,
        ['Still owing now (all dates)', money(d.fees.owing_now)]]),
      repCard('🤝 Goodwill given', [['Goodwill visits · ' + d.goodwill.count, money(d.goodwill.full_value) + ' full value'],
        ['Clients paid (before HST)', money(d.goodwill.charged)], ['Value given', money(d.goodwill.given), 'total'],
        ['Time given', Math.round(n(d.goodwill.minutes) / 6) / 10 + ' h'],
        ...(d.goodwill.by_reason || []).map((x) => [(GOODWILL_WORD[x.reason] || x.reason) + ' · ' + x.count, money(x.given)]),
        ...(d.goodwill.by_groomer || []).map((x) => [x.name + ' · ' + x.count + ' visits', money(x.given)])],
        'Value given = full price minus what the client paid, before HST. Counted by visit date. What counts for tax is your accountant\'s call.'),
      d.sent_by && n(d.sent_by.new_clients) ? repCard('New clients: who sent them', [...d.sent_by.list.map((x) => [x.who, String(x.count)]),
        n(d.sent_by.not_said) ? ['Not said', String(d.sent_by.not_said)] : null, ['New clients', String(d.sent_by.new_clients), 'total']],
        'Clients who signed up in these dates. A vet clinic\'s QR code fills this in by itself.') : null,
      repCard('Needs a look', [
        ['Past visits not cashed out', String(checks.not_cashed_out)],
        ['Paid less than the bill', String((checks.underpaid || []).length)],
        ['e-Transfers to check (all dates)', String(checks.etransfers_to_check)]], null, 'rep-warn'),
      ...(checks.not_cashed_out_list || []).slice(0, 20).map((x) => el('button', { class: 'c-visit', onclick: isAcct() ? null : () => openDetail(x.appointment_id) },
        el('span', { class: 'c-visit-when' }, shortDayFmt.format(new Date(x.starts_at))), el('span', { class: 'c-visit-what' }, 'Not cashed out' + (x.source === 'daysmart' ? ' (DaySmart)' : '')), el('span', { class: 'c-visit-end' }, '›'))),
      ...(checks.underpaid || []).map((x) => el('button', { class: 'c-visit', onclick: isAcct() ? null : () => openDetail(x.appointment_id) },
        el('span', { class: 'c-visit-when' }, 'Short'), el('span', { class: 'c-visit-what' }, 'Paid ' + money(x.paid) + ', bill ' + money(x.bill)), el('span', { class: 'c-visit-end' }, '›'))));
  } else if (rep.tab === 'days') {
    const long = (new Date(rep.to) - new Date(rep.from)) / 86400000 > 62;
    fill(body, long
      ? repCard('Month by month', d.by_month.map((m) => [m.month + ' · services ' + money(m.services) + ' · HST ' + money(m.hst), money(m.received)]), 'Money in per month (payments taken at a visit).')
      : repCard('Day by day', d.by_day.map((x) => [shortDayFmt.format(new Date(x.day + 'T12:00:00Z')) + ' · ' + x.count + ' payments', money(x.received)]),
        d.by_day.length ? 'Tap Payments to see each one.' : 'Nothing recorded for these dates.'));
  } else if (rep.tab === 'payments') {
    fill(body, el('p', { class: 'line' }, d.payments.length + ' payments, newest first.' + (isAcct() ? '' : ' Tap one to open the visit.')),
      ...d.payments.map((p) => el('div', { class: 'rep-pay-wrap' }, el('button', { class: 'rep-pay' + (p.what === 'refund' ? ' refund' : ''), onclick: p.appointment_id && !isAcct() ? () => openDetail(p.appointment_id) : null },
        el('span', { class: 'rep-pay-top' }, el('strong', {}, (p.client || p.client_ref || 'Client') + (p.pets ? ' (' + p.pets + ')' : '') + (p.groomer ? ' · ' + p.groomer : '')), el('strong', {}, smoney(p.amount))),
        el('span', { class: 'rep-pay-sub' }, [new Date(p.at).toLocaleString('en-CA', { timeZone: TZ, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }),
          (METHOD_WORD[p.method] || p.method) + (p.method === 'gift_card' && p.gift_card ? ' ' + p.gift_card : ''), p.what === 'visit' ? null : payWhat(p),
          n(p.services) ? 'services ' + smoney(p.services) : null, n(p.products) ? 'products ' + smoney(p.products) : null,
          n(p.fees) && p.what === 'visit' ? 'fees ' + money(p.fees) : null, 'HST ' + smoney(p.hst), n(p.tip) ? 'tip ' + smoney(p.tip) : null,
          n(p.refunded) ? 'refunded ' + money(p.refunded) : null].filter(Boolean).join(' · '))), refundAction(p))));
  } else {
    const namesSeg = isAcct() ? null : el('div', { class: 'seg' }, ...[[true, 'Client and pet names'], [false, 'Reference numbers only']].map(([v, t]) =>
      el('button', { class: v === rep.names ? 'on' : '', onclick: () => { rep.names = v; drawReportBody(); } }, t)));
    fill(body, el('p', { class: 'line' }, 'Each file covers ' + rangeLabel(rep.from, rep.to) + '. CSV files open in Excel, Google Sheets or QuickBooks.'),
      el('section', { class: 'rep-card' }, el('h3', {}, '📦 Accountant pack'),
        el('p', { class: 'line' }, 'One file with everything for these dates: summary, every payment, month by month, refunds, gift cards still owed, '
          + 'what clients still owed at the end, goodwill visits, and a read-me that explains each one. Pick Last month, Last quarter or Last year above.'),
        namesSeg ? el('p', { class: 'mini-label' }, 'Clients show as') : null, namesSeg,
        el('p', { class: 'line' }, 'Never in the pack: phone numbers, emails, addresses or notes.'),
        el('button', { class: 'primary', onclick: repPack }, 'Download the Accountant pack (.zip)')),
      el('button', { class: 'rep-dl', onclick: () => repDownload('summary') }, el('strong', {}, 'Summary for the accountant'), el('small', {}, 'Sales, HST, tips, payment types, by groomer, fees (CSV)')),
      el('button', { class: 'rep-dl', onclick: () => repDownload('payments') }, el('strong', {}, 'Every payment'), el('small', {}, 'Date, client, groomer, services, products, fees, HST, tip, type (CSV)')),
      el('button', { class: 'rep-dl', onclick: () => repDownload('months') }, el('strong', {}, 'Month by month'), el('small', {}, 'One line per month, for year-end (CSV)')),
      el('button', { class: 'rep-dl', onclick: repPrint }, el('strong', {}, 'Print or save as PDF'), el('small', {}, 'The summary, ready to file')));
  }
}
// CSV: quote every cell; a cell that starts with = + - @ gets a leading ' so a spreadsheet never runs it as a formula.
// What a payment was for, in words (list and CSV).
const smoney = (x) => (Number(x) < 0 ? '−' + money(-Number(x)) : money(x));   // refunds show as −$17.95
const payWhat = (p) => p.what === 'visit' ? 'Visit' : p.what === 'product_sale' ? 'Product sale (no visit)'
  : p.what === 'gift_card_sale' ? 'Gift card sold' + (p.gift_card ? ' ' + p.gift_card : '')
  : p.what === 'refund' ? 'Refund' + (p.reason ? ': ' + p.reason : '') : (FEE_WORD[p.what.slice(4)] || 'Fee') + ' paid on its own';
// ---------- ↩️ Refunds (SH-19 part 2, Dec 18): Shauntra and Ellice both. The money goes back on the TD terminal,
// in cash or by e-Transfer; this records it. Never more than was paid; a reason is required. Same-day undo for mistakes.
function refundAction(p) {
  if (isAcct()) return null;
  const isToday = isoDay(new Date(p.at)) === isoDay(new Date());
  if (p.what === 'refund') return isToday && p.refund_id ? el('button', { class: 'link rep-pay-act', onclick: async (e) => {
    if (!await ask('Undo this refund? Only today\'s refunds can be undone.')) return;
    e.target.disabled = true;
    const r = await db.rpc('staff_undo_refund', { p_refund: p.refund_id });
    if (r.error) { toast('Could not undo: ' + (r.error.hint || r.error.message)); e.target.disabled = false; return; }
    toast('Refund undone.'); drawReports(); } }, 'Undo refund (mistake)') : null;
  if (!p.payment_id || Number(p.amount) - Number(p.refunded || 0) < 0.005) return null;
  return el('button', { class: 'link rep-pay-act', onclick: () => openRefund(p) }, '↩️ Refund');
}
function openRefund(p) {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const left = Math.round((Number(p.amount) - Number(p.refunded || 0)) * 100) / 100;
  const amount = el('input', { type: 'number', step: '0.01', min: '0.01', max: left.toFixed(2), value: left.toFixed(2) });
  const reason = el('input', { placeholder: 'Why? (e.g. product leaked)', maxlength: '300' });
  // Paid with a gift card: the refund goes back onto that card (no money changes hands).
  const toCard = p.method === 'gift_card';
  let method = toCard ? 'gift_card' : PAY_METHODS.some(([v]) => v === p.method) ? p.method : 'debit';
  const seg = toCard ? el('p', { class: 'line' }, '🎁 Back onto gift card ' + (p.gift_card || '') + '.') : el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
    el('button', { 'data-v': v, class: v === method ? 'on' : '', onclick: (e) => { method = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
  const msg = el('p', { class: 'error' });
  const go = el('button', { class: 'primary', onclick: async () => {
    msg.textContent = '';
    const amt = Number(amount.value);
    if (!(amt > 0)) { msg.textContent = 'Type how much went back.'; return; }
    if (amt > left + 0.004) { msg.textContent = 'Only ' + money(left) + ' of this payment is left to refund.'; return; }
    if (!reason.value.trim()) { msg.textContent = 'Say why, in a few words.'; return; }
    go.disabled = true;
    const { error } = await db.rpc('staff_refund', { p_payment: p.payment_id, p_amount: amt, p_method: method, p_reason: reason.value.trim() });
    if (error) { msg.textContent = 'Not recorded: ' + (error.hint || error.message); go.disabled = false; return; }
    toast(toCard ? 'Refund put back on the gift card.' : 'Refund recorded.'); closeDetail(); drawReports();
  } }, 'Record refund');
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, '↩️ Refund'), closeBtn()),
    el('section', { class: 'd-box' },
      el('div', { class: 'd-row' }, el('span', {}, (p.client || 'Client') + ' · ' + payWhat(p)), el('strong', {}, money(p.amount))),
      el('p', { class: 'line' }, new Date(p.at).toLocaleString('en-CA', { timeZone: TZ, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })
        + ' · ' + (METHOD_WORD[p.method] || p.method) + (Number(p.refunded) ? ' · already refunded ' + money(p.refunded) : ''))),
    el('section', { class: 'd-box' },
      el('p', { class: 'line' }, toCard ? 'This was paid with a gift card, so the refund goes back onto the card. HST and tip come back in the same share as the payment.'
        : p.what === 'gift_card_sale' ? 'Selling a gift card: only what is still on the card can be given back. Give the money back first, then record it here.'
        : 'Give the money back first (TD terminal, cash or e-Transfer), then record it here. HST and tip come back in the same share as the payment.'),
      el('label', { class: 'mini-label' }, 'Amount back (up to ' + money(left) + ')', amount),
      el('p', { class: 'mini-label' }, 'How it went back'), seg,
      el('label', { class: 'mini-label' }, 'Reason', reason)),
    msg, go));
}
const csvCell = (v) => { let x = v == null ? '' : String(v); if (/^[=+\-@\t\r]/.test(x) && isNaN(Number(x))) x = "'" + x; return '"' + x.replace(/"/g, '""') + '"'; };
const csvAmt = (v) => Number(v || 0).toFixed(2);
function repSummaryRows() {
  const d = rep.data, s = d.sales, n = (x) => Number(x || 0);
  return [['Crzy4k9s & Cats 2 money summary', rep.from + ' to ' + rep.to], [],
    ['Sales', 'Amount'], ['Services (before HST)', csvAmt(s.services)], ['Products (before HST)', csvAmt(s.products)],
    ['HST on services and products', csvAmt(n(s.hst) - n(s.hst_in_fees))], ['Fees collected (HST included)', csvAmt(s.fees)],
    ['HST inside fees', csvAmt(s.hst_in_fees)], ['HST collected (total)', csvAmt(s.hst)], ['Tips', csvAmt(s.tips)],
    ['Money in', csvAmt(d.money_in.total)], ['Refunds given', csvAmt(d.refunds?.total)], ['HST in refunds', csvAmt(d.refunds?.hst)],
    ['Tips in refunds', csvAmt(d.refunds?.tips)], ['Refunds put back on gift cards (not money out)', csvAmt(d.refunds?.to_gift_cards)],
    ['Gift cards sold (money in, not sales, no HST)', csvAmt(d.gift_cards?.sold)], ['Gift cards sold (count)', d.gift_cards?.sold_count || 0],
    ['Paid with gift cards (in sales above, not new money)', csvAmt(d.gift_cards?.used)], ['Owed on gift cards now (all dates)', csvAmt(d.gift_cards?.owed_now)],
    ['Money in after refunds', csvAmt(d.money_in.after_refunds ?? d.money_in.total)], ['Visits', s.visits], ['Product sales (no visit)', s.product_sales || 0], ['Payments', d.money_in.count], [],
    ['Payment type', 'Amount', 'Count'], ...Object.entries(d.money_in.by_method || {}).map(([m, v]) => [METHOD_WORD[m] || m, csvAmt(v.total), v.count]), [],
    ['Groomer', 'Services before HST', 'Tips', 'Visits'], ...d.by_groomer.map((g) => [g.name, csvAmt(g.services), csvAmt(g.tips), g.visits]), [],
    ['Service type', 'Before HST'], ...Object.entries(d.by_kind || {}).map(([k, v]) => [KIND_WORD[k] || k, csvAmt(v)]), [],
    ['Fees', 'Amount'], ['Fees charged', csvAmt(d.fees.charged)], ['Late pickup fees charged', csvAmt(d.late_pickup ? d.late_pickup.charged : 0)], ['Fees waived', csvAmt(d.fees.waived)], ['Still owing now (all dates)', csvAmt(d.fees.owing_now)],
    ['Goodwill visits (count)', d.goodwill.count], ['Goodwill visits (full value)', csvAmt(d.goodwill.full_value)],
    ['Goodwill: clients paid (before HST)', csvAmt(d.goodwill.charged)], ['Goodwill: value given', csvAmt(d.goodwill.given)],
    ['Goodwill: time given (minutes)', d.goodwill.minutes], [],
    ['Goodwill by reason', 'Visits', 'Full value', 'Paid', 'Value given', 'Minutes'],
    ...(d.goodwill.by_reason || []).map((x) => [GOODWILL_WORD[x.reason] || x.reason, x.count, csvAmt(x.full_value), csvAmt(x.charged), csvAmt(x.given), x.minutes]), [],
    ['Goodwill by groomer', 'Visits', 'Value given', 'Minutes'],
    ...(d.goodwill.by_groomer || []).map((x) => [x.name, x.count, csvAmt(x.given), x.minutes]), [],
    ['Goodwill by month', 'Visits', 'Full value', 'Paid', 'Value given'],
    ...(d.goodwill.by_month || []).map((x) => [x.month, x.count, csvAmt(x.full_value), csvAmt(x.charged), csvAmt(x.given)])];
}
// names: true = client names (staff downloads, or when switched on); false = references only (C-xxxxxx).
function repPaymentRows(names) {
  return [['Date', 'Time', 'Visit date', 'Client ref', ...(names ? ['Client', 'Pets'] : []), 'Groomer', 'What', 'Payment type', 'Services', 'Products', 'Fees (HST incl.)', 'HST', 'Tip', 'Tip typed', 'Amount paid', 'Gift card'],
    ...rep.data.payments.map((p) => { const at = new Date(p.at); return [isoDay(at), at.toLocaleTimeString('en-CA', { timeZone: TZ, hour: '2-digit', minute: '2-digit' }),
      p.visit_at ? isoDay(new Date(p.visit_at)) : '', p.client_ref || '', ...(names ? [p.client || '', p.pets || ''] : []), p.groomer || '', payWhat(p),
      METHOD_WORD[p.method] || p.method, csvAmt(p.services), csvAmt(p.products), csvAmt(p.fees), csvAmt(p.hst), csvAmt(p.tip), p.tip_typed ? 'yes' : 'no', csvAmt(p.amount), p.gift_card || '']; })];
}
const toCsv = (rows) => '\ufeff' + rows.map((r) => r.map(csvCell).join(',')).join('\r\n');
function repDownload(which) {
  const d = rep.data; if (!d) return;
  let rows;
  if (which === 'summary') rows = repSummaryRows();
  else if (which === 'payments') rows = repPaymentRows(!isAcct() || !d.names_hidden);
  else rows = repMonthRows();
  saveBlob(new Blob([toCsv(rows)], { type: 'text/csv;charset=utf-8' }), 'crzy4k9s-' + which + '-' + rep.from + '-to-' + rep.to + '.csv');
}
function saveBlob(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = el('a', { href: url, download: name });
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 5000);
}
function repMonthRows() {
  return [['Month', 'Services', 'Products', 'Fees (HST incl.)', 'HST', 'Tips', 'Money in (payments)', 'Refunds given', 'Gift cards sold', 'Paid with gift cards'],
    ...rep.data.by_month.map((m) => [m.month, csvAmt(m.services), csvAmt(m.products), csvAmt(m.fees), csvAmt(m.hst), csvAmt(m.tips), csvAmt(m.received), csvAmt(m.refunds), csvAmt(m.gift_cards_sold), csvAmt(m.paid_with_gift_cards)])];
}
// 📦 Accountant pack (SH-30): every file for the dates picked, in one .zip, with a read-me.
function repPack() {
  const d = rep.data; if (!d) return;
  const names = isAcct() ? !d.names_hidden : rep.names;
  const pe = d.period_end || {};
  // Gift card codes work like cash, so the pack shows only their last 4 characters.
  const pays = repPaymentRows(names).map((r) => r.map((c) => typeof c === 'string' ? c.replace(/CZ-[A-Z0-9]{2}([A-Z0-9]{4})/g, '…$1') : c));
  const refundRows = [pays[0], ...pays.slice(1).filter((_, i) => d.payments[i].what === 'refund')];
  const files = [
    ['README.txt', packReadme(names)],
    ['1-summary.csv', toCsv(repSummaryRows())],
    ['2-every-payment.csv', toCsv(pays)],
    ['3-month-by-month.csv', toCsv(repMonthRows())],
    ['4-refunds.csv', toCsv(refundRows)],
    ['5-gift-cards-owed-' + rep.to + '.csv', toCsv([['Card (last 4)', 'Sold on', 'Card amount', 'Still on the card at ' + rep.to],
      ...(pe.gift_cards || []).map((g) => [g.card, g.sold_on, csvAmt(g.amount), csvAmt(g.balance)])])],
    ['6-clients-owed-us-' + rep.to + '.csv', toCsv([['Client ref', ...(names ? ['Client'] : []), 'What', 'Amount (HST included)', 'Owed since'],
      ...(pe.owing || []).map((o) => [o.client_ref, ...(names ? [o.client || ''] : []), o.kind === 'other' ? 'Unpaid part of a visit, or other' : FEE_WORD[o.kind] || o.kind, csvAmt(o.amount), o.since])])],
    ['7-goodwill-visits.csv', toCsv([['Visit date', 'Client ref', ...(names ? ['Client', 'Pets'] : []), 'Reason', 'Full value (before HST)', 'Client paid (before HST)', 'Value given', 'Minutes'],
      ...((d.goodwill && d.goodwill.visits) || []).map((g) => [g.day, g.client_ref || '', ...(names ? [g.client || '', g.pets || ''] : []), GOODWILL_WORD[g.reason] || g.reason, csvAmt(g.full_value), csvAmt(g.charged), csvAmt(g.given), g.minutes])])]];
  saveBlob(zipFiles(files), 'crzy4k9s-accountant-pack-' + rep.from + '-to-' + rep.to + '.zip');
}
function packReadme(names) {
  return ['Crzy4k9s & Cats 2: accountant pack',
    'Dates: ' + rep.from + ' to ' + rep.to + ' (Toronto time). Made ' + isoDay(new Date()) + '.', '',
    ...(booksNote(rep.from) ? ['PLEASE READ: ' + booksNote(rep.from), ''] : []),
    'How the numbers work',
    '- Money counts on the day it was paid, not the visit day. Refunds count on the day given.',
    '- HST: 13% on services and products. Fees (cancellation, no-show, late) are collected with HST inside them: HST = amount x 13/113.',
    '- A visit paid only in part: its full HST is recorded on the cash-out day; when the rest is paid later, no HST is counted again.',
    '- Tips: typed at cash out, or worked out as paid minus the bill. Shown apart from sales.',
    '- Gift cards: selling one is money in, not a sale, no HST. The visit or product paid with it is the sale (with HST) on the day it is used.',
    '- Goodwill: visits given free or reduced. Full value is the regular price; value given = full value minus what the client paid, before HST. Counted by visit date.',
    '- ' + (names ? 'Clients are shown by name, with their pets and a reference number (C- and 6 characters).' : 'Clients are shown by reference only (C- and 6 characters). The salon can look any reference up.'),
    '- Never in this pack: phone numbers, emails, addresses or notes.', '',
    'Files',
    '1-summary.csv: totals for the dates: sales, HST, tips, refunds, gift cards, payment types, by groomer, fees, goodwill.',
    '2-every-payment.csv: one line per payment or refund (refunds are negative).',
    '3-month-by-month.csv: one line per month.',
    '4-refunds.csv: refunds only.',
    '5-gift-cards-owed: gift cards with money still on them at the end of the last day (money owed to clients).',
    '6-clients-owed-us: fees and unpaid parts of visits still owed to the salon at the end of the last day.',
    '7-goodwill-visits.csv: each goodwill visit.', '',
    'Card payments are recorded by type (Debit, Visa, Mastercard) but are not yet matched to TD batch reports.',
    'Expenses, product purchases and bank records are not in this system.'].join('\r\n');
}
// A .zip with no compression (the files are small), so no library is needed.
const crcTable = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
const crc32 = (b) => { let c = 0xffffffff; for (let i = 0; i < b.length; i++) c = crcTable[(c ^ b[i]) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
function zipFiles(files) {
  const enc = new TextEncoder(), parts = [], central = [];
  const now = new Date();
  const dosTime = (now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1);
  const dosDate = ((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate();
  let offset = 0;
  for (const [name, text] of files) {
    const nameB = enc.encode(name), data = enc.encode(text), crc = crc32(data);
    const head = new DataView(new ArrayBuffer(30));
    [[0, 0x04034b50, 4], [4, 20, 2], [6, 0x0800, 2], [8, 0, 2], [10, dosTime, 2], [12, dosDate, 2], [14, crc, 4], [18, data.length, 4], [22, data.length, 4], [26, nameB.length, 2], [28, 0, 2]]
      .forEach(([o, v, n]) => n === 4 ? head.setUint32(o, v, true) : head.setUint16(o, v, true));
    const cd = new DataView(new ArrayBuffer(46));
    [[0, 0x02014b50, 4], [4, 20, 2], [6, 20, 2], [8, 0x0800, 2], [10, 0, 2], [12, dosTime, 2], [14, dosDate, 2], [16, crc, 4], [20, data.length, 4], [24, data.length, 4],
     [28, nameB.length, 2], [30, 0, 2], [32, 0, 2], [34, 0, 2], [36, 0, 2], [38, 0, 4], [42, offset, 4]]
      .forEach(([o, v, n]) => n === 4 ? cd.setUint32(o, v, true) : cd.setUint16(o, v, true));
    parts.push(head, nameB, data); central.push(cd, nameB);
    offset += 30 + nameB.length + data.length;
  }
  const cdSize = central.reduce((n, x) => n + x.byteLength, 0);
  const end = new DataView(new ArrayBuffer(22));
  [[0, 0x06054b50, 4], [4, 0, 2], [6, 0, 2], [8, files.length, 2], [10, files.length, 2], [12, cdSize, 4], [16, offset, 4], [20, 0, 2]]
    .forEach(([o, v, n]) => n === 4 ? end.setUint32(o, v, true) : end.setUint16(o, v, true));
  return new Blob([...parts, ...central, end], { type: 'application/zip' });
}
function repPrint() {
  if (!rep.data) return;
  const esc = (x) => String(x == null ? '' : x).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const rows = repSummaryRows().map((r) => r.length ? '<tr>' + r.map((c) => '<td>' + esc(c) + '</td>').join('') + '</tr>' : '<tr><td colspan="4">&nbsp;</td></tr>').join('');
  const w = window.open('', '_blank');
  if (!w) { toast('Allow pop-ups to print.'); return; }
  w.document.title = 'Money summary ' + rep.from + ' to ' + rep.to;
  w.document.body.innerHTML = '<style>body{font-family:system-ui,sans-serif;padding:24px}table{border-collapse:collapse}td{padding:4px 14px 4px 0;font-size:14px}td:nth-child(n+2){text-align:right}</style><table>' + rows + '</table>';
  w.print();
}
// ---------- 🎁 Gift cards (SH-19 part 3, Dec 18): sell, look up, print ----------
// Any amount, no expiry, no fees, not cashable (Ellice, Dec 18). No HST when sold: HST is charged when the card is used.
// The code is made by the database; the balance is always worked out from what was used, never typed.
async function openGiftCards(focusCode) {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const msg = el('p', { class: 'error' });
  // Sell
  const amount = el('input', { type: 'number', step: '0.01', min: '1', max: '5000', placeholder: '50.00' });
  const forName = el('input', { placeholder: 'For (name on the card, optional)', maxlength: '80' });
  const buyer = el('input', { placeholder: 'Bought by (optional)', maxlength: '80' });
  const note = el('input', { placeholder: 'Note (optional)', maxlength: '300' });
  let method = 'debit';
  const seg = el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
    el('button', { 'data-v': v, class: v === method ? 'on' : '', onclick: (e) => { method = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
  const go = el('button', { class: 'primary', onclick: async () => {
    msg.textContent = '';
    const amt = Math.round(Number(amount.value || 0) * 100) / 100;
    if (!(amt >= 1 && amt <= 5000)) { msg.textContent = 'Type an amount between $1 and $5,000.'; return; }
    if (!await ask('Record a ' + money(amt) + ' gift card paid by ' + (METHOD_WORD[method] || method) + '?\n\nTake the payment on the TD terminal first.')) return;
    go.disabled = true;
    const { data, error } = await db.rpc('staff_sell_gift_card', { p_amount: amt, p_client: null, p_buyer: buyer.value.trim() || null,
      p_for: forName.value.trim() || null, p_payments: [{ amount: amt, method }], p_note: note.value.trim() || null });
    go.disabled = false;
    if (error) { msg.textContent = 'Not recorded: ' + (error.hint || error.message); return; }
    toast('Gift card ' + data.code + ' recorded.');
    openGiftCards(data.code);
  } }, 'Record gift card');
  // Look up
  const q = el('input', { type: 'search', placeholder: 'Find a card: code or name' });
  const list = el('div');
  let timer = null;
  q.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(load, 250); });
  async function load() {
    const raw = q.value.trim(), core = gcCore(raw);
    const { data, error } = await db.rpc('staff_gift_cards', { p_q: raw ? (/^(cz)?[-\s]?[a-z0-9]{6}$/i.test(raw) ? core : raw) : null });
    if (error) { list.replaceChildren(el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message))); return; }
    const cards = data || [];
    const owed = cards.reduce((t, g) => t + Number(g.balance), 0);
    list.replaceChildren(
      el('p', { class: 'line' }, raw ? cards.length + ' found.' : cards.length + (cards.length === 1 ? ' card · ' : ' cards · ') + money(owed) + ' still on cards (owed to clients until used).'),
      ...cards.map((g) => el('div', { class: 'd-box' + (focusCode === g.code ? ' gc-new' : '') },
        el('div', { class: 'd-row total' }, el('span', {}, '🎁 ' + g.code), el('strong', {}, money(g.balance) + ' left')),
        el('p', { class: 'line' }, [money(g.amount) + ' card', 'sold ' + shortDayFmt.format(new Date(g.sold_at)), g.sold_by ? 'by ' + g.sold_by : null,
          g.buyer ? 'bought by ' + g.buyer : null, g.for ? 'for ' + g.for : null].filter(Boolean).join(' · ')),
        g.note ? el('p', { class: 'line' }, g.note) : null,
        ...(g.uses || []).map((u) => el('p', { class: 'line' }, shortDayFmt.format(new Date(u.at)) + ' · ' + u.what + ' · −' + money(u.amount)
          + (Number(u.refunded) ? ' · ' + money(u.refunded) + ' put back' : ''))),
        el('div', { class: 'gc-actions' }, el('button', { class: 'secondary', onclick: () => printGiftCard(g) }, '🖨️ Print card'),
          el('button', { class: 'secondary', onclick: () => shareGiftCard(g) }, '📱 Digital card')))));
  }
  const online = el('section', { class: 'd-box' }, el('h3', {}, 'Asked for online'), el('p', { class: 'line' }, 'Loading…'));
  giftCardRequests(online);
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, '🎁 Gift cards'), closeBtn()),
    online,
    el('section', { class: 'd-box' }, el('h3', {}, 'Sell a gift card'),
      el('p', { class: 'line' }, 'Any amount. No HST now: HST is charged when the card is used. No expiry and no fees.'),
      el('label', { class: 'mini-label' }, 'Amount', amount), forName, buyer,
      el('p', { class: 'mini-label' }, 'How they paid'), seg, note, msg, go),
    el('section', { class: 'd-box' }, el('h3', {}, 'Look up a card'), q, list)));
  if (focusCode) q.value = focusCode;
  load();
}
// 🤝 Care Within Reach (SH-18 step 2, Dec 19): the goodwill program's waiting list, Care Day spots, ongoing pets
// and offers. The rules (worst need first, spots a month, misses, offers) live in the database; this screen shows
// them and lets staff decide. Every limit is a warning staff can pass.
const CARE_NEED = [['urgent', 'Urgent'], ['overdue', 'Overdue'], ['maintenance', 'Maintenance']];
const CARE_NEED_WORD = Object.fromEntries(CARE_NEED);
const CARE_KIND = [['reset', 'Care Day Visit'], ['maintenance', 'Nails, eyes and ears'], ['full', 'Full groom']];
const CARE_KIND_WORD = Object.fromEntries(CARE_KIND);
const careName = (c) => [c.first_name, c.last_name].filter(Boolean).join(' ');
const CARE_LIMITS = ['care_spots_full', 'care_fulls_used', 'care_ongoing_full', 'care_cat_groomer'];
const careDayFmt = new Intl.DateTimeFormat('en-CA', { timeZone: 'UTC', weekday: 'long', month: 'long', day: 'numeric' });
// Runs a program action; when a limit is reached it asks, and "Yes" goes ahead anyway.
async function careTry(fn, args) {
  let { data, error } = await db.rpc(fn, args);
  if (error && CARE_LIMITS.includes(error.message)) {
    if (!await ask((error.hint || 'That is over the limit.') + '\n\nGo ahead anyway?')) return { cancelled: true };
    ({ data, error } = await db.rpc(fn, { ...args, p_override: true }));
  }
  return { data, error };
}
const CARE_TICKS = { matting: 'matted or tangled coat', nails: 'long nails', bath: 'needs a bath', skin: 'skin trouble', eyes: 'fur over the eyes', senior: 'senior or hard to handle at home', other: 'something else' };
// The visit type a YES books by itself: the services that fit this pet.
function careServicePick(services, species, value) {
  const sel = el('select', {}, el('option', { value: '' }, 'Basic care visit, for the whole offered time'),
    ...services.filter((v) => v.category !== 'retail' && (v.species === 'any' || !species || v.species === species))
      .map((v) => el('option', { value: v.id }, v.name + ' · ' + v.planned_minutes + ' min')));
  if (value) sel.value = value;
  return sel;
}
async function loadCareCount() {
  if (!me || isAcct()) return;
  const badge = $('care-count');
  if (!badge) return;
  const { data, error } = await db.rpc('staff_care_board');
  const n = error ? 0 : (data.offers || []).filter((o) => o.status === 'accepted' && !o.booked).length + (data.applied || []).length
    + [...(data.waiting || []), ...(data.ongoing || [])].filter((m) => m.review_due).length;
  badge.hidden = !n; badge.textContent = n || '';
  needs.care = n; drawNeeds();
}
function carePicks(settings, m) {
  const p = (settings && settings.picks) || {};
  const big = m.species !== 'cat' && Number(m.weight_lbs || 0) > 30;
  return (big ? p.large : p.small) || [0, 25, 50];
}
async function openCare() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const head = el('div', { class: 'c-title' }, el('h2', {}, '🤝 Care Within Reach'), closeBtn());
  const [{ data: d, error }, services] = await Promise.all([db.rpc('staff_care_board'), ensureServices()]);
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, head, el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
  d.services = services;
  const s = d.settings || {};
  const cap = Number(s.spots_per_groomer || 2), ongoingCap = Number(s.ongoing_cap || 6);
  const dayWord = (iso) => careDayFmt.format(new Date(iso + 'T12:00:00Z'));
  const again = () => { loadCareCount(); openCare(); };
  const memberLine = (m) => [m.client, 'pays ' + money(m.pick), m.groomer || null, m.status === 'waiting' && m.service ? m.service : null, m.referred_by ? 'referred by ' + m.referred_by : null,
    m.photos ? m.photos + (m.photos === 1 ? ' photo' : ' photos') : 'no photos yet', m.monthly_ask && m.status !== 'ongoing' ? 'asked for Monthly Care Within Reach' : null, m.status === 'applied' && m.paid_visits ? '⚠ ' + m.paid_visits + ' regular visits this year' : null, m.consent_at ? 'form signed' : 'form not signed',
    m.misses ? m.misses + (m.misses === 1 ? ' miss' : ' misses') : null,
    m.next_visit ? 'booked ' + visitWhen.format(new Date(m.next_visit.starts_at)) : null,
    m.review_due ? 'yearly review due' : null].filter(Boolean).join(' · ');
  const memberTile = (m, i) => el('button', { class: 'tile care-tile', onclick: () => openCareMember(m, d, again) },
    el('span', { class: 'tile-main' }, (i != null ? (i + 1) + '. ' : '') + petIcon(m.species) + ' ' + m.pet,
      m.status === 'waiting' || m.status === 'applied' ? el('span', { class: 'care-need ' + m.need }, CARE_NEED_WORD[m.need] || m.need) : null),
    el('span', { class: 'tile-sub' }, memberLine(m)));
  const yes = (d.offers || []).filter((o) => o.status === 'accepted' && !o.booked), booked = (d.offers || []).filter((o) => o.status === 'accepted' && o.booked), out = (d.offers || []).filter((o) => o.status === 'offered');
  let offersOn = s.auto_offer === true;
  const offerSeg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === offersOn ? 'on' : '', onclick: async () => {
    if (v === offersOn) return;
    if (v && !await ask('Switch on automatic offers?\n\nWhen a program visit is cancelled late, the next pet on the list is texted the spot straight away. YES books the visit by itself. No answer in '
      + (s.offer_reply_hours || 3) + ' hours passes it to the next pet.')) return;
    const { error: err } = await db.from('app_settings').update({ value: { ...s, auto_offer: v } }).eq('key', 'care_program');
    if (err) { toast('Not changed: ' + err.message); return; }
    again();
  } }, t)));
  let releaseOn = s.confirm_release === true;
  const releaseSeg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === releaseOn ? 'on' : '', onclick: async () => {
    if (v === releaseOn) return;
    if (v && !await ask('Switch on the confirm rule?\n\n' + (s.nudge_hours || 48) + ' hours before a program visit, the family is texted to reply C. If it isn\'t confirmed ' + (s.confirm_hours || 24) + ' hours before, the visit is cancelled, it counts as a missed visit, and the family is texted why. Visits booked less than ' + (s.confirm_hours || 24) + ' hours ahead, or taken from an offer, count as confirmed.')) return;
    const { error: err } = await db.from('app_settings').update({ value: { ...s, confirm_release: v } }).eq('key', 'care_program');
    if (err) { toast('Not changed: ' + err.message); return; }
    again();
  } }, t)));
  const appsNow = ['on', 'paused'].includes(s.applications) ? s.applications : 'off';
  const appsSeg = el('div', { class: 'seg' }, ...[['off', 'Off'], ['on', 'On'], ['paused', 'Full right now']].map(([v, t]) => el('button', { class: v === appsNow ? 'on' : '', onclick: async () => {
    if (v === appsNow) return;
    if (v === 'on' && !await ask('Open applications on the client site?\n\nClients will see a Care Within Reach page where they can apply for a pet, choose what they pay and sign the program form. Each application waits here for you.')) return;
    const { error: err } = await db.from('app_settings').update({ value: { ...s, applications: v } }).eq('key', 'care_program');
    if (err) { toast('Not changed: ' + err.message); return; }
    again();
  } }, t)));
  const applied = d.applied || [];
  box.replaceChildren(el('div', { class: 'detail-card' }, head,
    applied.length ? el('section', { class: 'd-box' }, el('h3', {}, 'Applications to review · ' + applied.length),
      el('p', { class: 'line' }, 'Sent from the client site. The urgency shown is a first guess from what they ticked. Look at the photos, set it yourself, then put them on the list or decline kindly.'),
      ...applied.map((m) => memberTile(m))) : null,
    el('section', { class: 'd-box' }, el('h3', {}, 'Care Day'),
      el('p', { class: 'line' }, 'Next: ' + dayWord(d.care_days[0]) + ' · then ' + dayWord(d.care_days[1]) + '. Care Day Visits and full grooms use a spot. Nails, eyes and ears visits do not.'),
      ...(d.spots || []).map((g) => el('div', { class: 'd-row' },
        el('strong', {}, g.name),
        el('span', {}, g.this + ' of ' + cap + ' spots · next month ' + g.next + ' of ' + cap + ' · monthly ' + g.ongoing + ' of ' + ongoingCap)))),
    yes.length || out.length || booked.length ? el('section', { class: 'd-box' }, el('h3', {}, 'Offered spots'),
      ...booked.map((o) => el('div', { class: 'care-offer' },
        el('p', {}, el('strong', {}, '✓ ' + o.pet + ' said YES and is booked'), ' · ' + visitWhen.format(new Date(o.slot_start)) + ' · ' + o.client),
        el('div', { class: 'gc-actions' }, el('button', { class: 'secondary', onclick: async () => { await db.rpc('staff_care_offer_close', { p_offer: o.id }); again(); } }, 'Seen')))),
      ...yes.map((o) => el('div', { class: 'care-offer' },
        el('p', {}, el('strong', {}, '✓ ' + o.pet + ' said YES'), ' · ' + visitWhen.format(new Date(o.slot_start)) + ' · ' + o.client),
        el('p', { class: 'line' }, 'Book the visit for that time, then mark it as a Care Within Reach visit in Edit visit.'),
        el('div', { class: 'gc-actions' }, el('button', { class: 'primary', onclick: () => { closeDetail(); openClient(o.client_id); } }, 'Open ' + o.client),
          el('button', { class: 'secondary', onclick: async () => { await db.rpc('staff_care_offer_close', { p_offer: o.id }); again(); } }, 'Done')))),
      ...out.map((o) => el('p', { class: 'line' }, 'Waiting for ' + o.client + ' (' + o.pet + ') · ' + visitWhen.format(new Date(o.slot_start))
        + ' · answer by ' + timeFmt.format(new Date(o.reply_by))))) : null,
    el('section', { class: 'd-box' }, el('h3', {}, 'Waiting list · ' + d.waiting.length),
      el('p', { class: 'line' }, 'Worst need first, then the order they joined. A missed visit sends a pet to the bottom.'),
      ...(d.waiting.length ? d.waiting.map((m, i) => memberTile(m, i)) : [el('p', { class: 'muted' }, 'Nobody is waiting.')]),
      el('button', { class: 'primary', onclick: () => openCareAdd(d, again) }, '+ Add a pet to the list')),
    el('section', { class: 'd-box' }, el('h3', {}, 'Monthly Care Within Reach · ' + d.ongoing.length),
      el('p', { class: 'line' }, 'Nails, eyes and ears every 4 weeks for ' + money(s.maintenance_fee || 10) + ' plus HST. A full groom only when you say the coat needs one.'),
      ...(d.ongoing.length ? d.ongoing.map((m) => memberTile(m)) : [el('p', { class: 'muted' }, 'No monthly pets yet.')])),
    d.served.length ? el('section', { class: 'd-box' }, el('h3', {}, 'Care Day Visit done · ' + d.served.length),
      el('p', { class: 'line' }, 'Move a pet to Monthly Care Within Reach, back to the list, or end it here.'),
      ...d.served.map((m) => memberTile(m))) : null,
    d.closed.length ? el('details', { class: 'd-box' }, el('summary', {}, 'Ended or declined · ' + d.closed.length),
      ...d.closed.map((m) => el('button', { class: 'tile care-tile', onclick: () => openCareMember(m, d, again) },
        el('span', { class: 'tile-main' }, petIcon(m.species) + ' ' + m.pet),
        el('span', { class: 'tile-sub' }, [m.client, m.ended_reason, m.ended_at ? shortDate.format(new Date(m.ended_at)) : null].filter(Boolean).join(' · '))))) : null,
    el('section', { class: 'd-box' }, el('h3', {}, 'Automatic offers'),
      el('p', { class: 'line' }, 'When a program visit is cancelled with under 48 hours\' notice, text the spot to the next pet on the list. Off until the wording is approved.'),
      offerSeg,
      offersOn ? el('button', { class: 'secondary', onclick: () => openCareOfferTime(d, again) }, 'Offer an open time to the list') : null),
    el('section', { class: 'd-box' }, el('h3', {}, 'Confirm before the visit'),
      el('p', { class: 'line' }, 'A reminder to reply C goes ' + (s.nudge_hours || 48) + ' hours before. Program visits not confirmed (reply C, or marked confirmed by phone) by ' + (s.confirm_hours || 24) + ' hours before are cancelled, count as a missed visit, and the spot goes to the next pet. The family is texted first and after. This sends texts, so it stays off until the whole system is live.'),
      releaseSeg),
    el('section', { class: 'd-box' }, el('h3', {}, 'Applications on the client site'),
      el('p', { class: 'line' }, 'Off hides the page. "Full right now" shows a kind note and takes no new applications. Off until the page wording is approved.'),
      appsSeg)));
}
// Offer any open time to the next pet on the list (a gap in the day, not only a cancelled program visit).
function openCareOfferTime(d, after) {
  const msg = el('p', { class: 'error' });
  let close = () => {};
  const groomer = segPick((d.spots || []).map((g) => [g.staff_id, g.name]), (d.spots[0] || {}).staff_id);
  const when = el('input', { type: 'datetime-local', step: 900 });
  const mins = el('input', { type: 'number', min: '15', max: '480', step: '15', value: '60' });
  const who = segPick([['', 'Any pet'], ['dog', 'Dogs only'], ['cat', 'Cats only']], '');
  const go = el('button', { class: 'primary', onclick: async () => {
    msg.textContent = '';
    if (!when.value || !groomer.value) { msg.textContent = 'Pick the groomer, the day and the time.'; return; }
    go.disabled = true;
    const { data, error, cancelled } = await careTry('staff_care_offer_time', { p_staff: groomer.value, p_start: new Date(when.value).toISOString(),
      p_minutes: Number(mins.value || 0), p_species: who.value || null });
    go.disabled = false;
    if (cancelled) return;
    if (error) { msg.textContent = 'Not offered: ' + (error.hint || error.message); return; }
    close(); toast(data && data.offered ? 'Offered to ' + data.to + '.' : 'Nobody on the list can be texted this time.'); after();
  } }, 'Text the offer');
  close = sheet('Offer an open time',
    el('p', { class: 'line' }, 'The first pet on the list is texted this time. YES books it. NO, or no answer in ' + ((d.settings || {}).offer_reply_hours || 3) + ' hours, passes it to the next pet. It uses one of that month\'s spots.'),
    el('p', { class: 'mini-label' }, 'Groomer'), groomer.node,
    el('label', { class: 'mini-label' }, 'Day and time', when),
    el('label', { class: 'mini-label' }, 'Minutes free', mins),
    el('p', { class: 'mini-label' }, 'Who can take it'), who.node, msg, go);
}
// Add a pet: find the client, pick the pet, how urgent, what they chose to pay.
function openCareAdd(d, after) {
  const msg = el('p', { class: 'error' });
  const q = el('input', { type: 'search', placeholder: 'Client or pet name, or phone', autocomplete: 'off' });
  const hits = el('div', { class: 'pick-list' });
  const rest = el('div');
  let pet = null, timer = null, close = () => {};
  const need = segPick(CARE_NEED, 'overdue');
  const pick = el('input', { type: 'number', step: '1', min: '0', max: '500', value: '0' });
  const quick = el('div', { class: 'seg' });
  const groomers = (d.spots || []).map((g) => [g.staff_id, g.name]);
  const groomer = segPick(groomers, null);
  const ref = el('input', { placeholder: 'Referred by (clinic, rescue; optional)', maxlength: '120' });
  const note = el('textarea', { rows: '2', placeholder: 'Staff-only note (optional)', maxlength: '600' });
  const svcSlot = el('div'); let svc = null;
  const choose = (p, c) => {
    pet = p;
    svc = careServicePick(d.services || [], p.species, null); svcSlot.replaceChildren(svc);
    hits.replaceChildren(el('p', {}, el('strong', {}, petIcon(p.species) + ' ' + p.name), ' · ' + careName(c)));
    quick.replaceChildren(...carePicks(d.settings, p).map((v) => el('button', { type: 'button', onclick: () => { pick.value = v; } }, money(v))));
    const g = groomers.find(([, n]) => n === (p.species === 'cat' ? 'Shauntra' : 'Ellice'));
    if (g) groomer.value = g[0];
    rest.hidden = false;
  };
  const find = async () => {
    const text = q.value.trim().replace(/[%,()]/g, '');
    if (text.length < 2) { hits.replaceChildren(); return; }
    const digits = text.replace(/\D/g, '');
    const [c, p] = await Promise.all([
      db.from('clients').select('id, first_name, last_name, pets ( id, name, species, status, weight_lbs )').limit(8)
        .or(digits.length >= 3 ? `phone.ilike.%${digits.slice(-4)}%` : `first_name.ilike.%${text}%,last_name.ilike.%${text}%`),
      digits.length >= 3 ? Promise.resolve({ data: [] })
        : db.from('pets').select('id, name, species, status, weight_lbs, clients!inner ( id, first_name, last_name )').ilike('name', `%${text}%`).limit(8)]);
    const rows = new Map();
    for (const cl of c.data || []) for (const pt of cl.pets || []) if (pt.status === 'active') rows.set(pt.id, [pt, cl]);
    for (const pt of p.data || []) if (pt.status === 'active' && pt.clients) rows.set(pt.id, [pt, pt.clients]);
    hits.replaceChildren(...(rows.size ? [...rows.values()].map(([pt, cl]) => el('button', { type: 'button', class: 'pick-row', onclick: () => choose(pt, cl) },
      el('span', { class: 'pick-name' }, petIcon(pt.species) + ' ' + pt.name), el('span', { class: 'pick-sub' }, careName(cl))))
      : [el('p', { class: 'muted' }, 'Nobody matches "' + text + '". New people are added as a client first.')]));
  };
  q.addEventListener('input', () => { pet = null; rest.hidden = true; clearTimeout(timer); timer = setTimeout(find, 250); });
  const save = el('button', { class: 'primary', onclick: async () => {
    msg.textContent = '';
    if (!pet) { msg.textContent = 'Pick the pet first.'; return; }
    save.disabled = true;
    const { error } = await db.rpc('staff_care_save', { p: { pet: pet.id, need: need.value, pick: Number(pick.value || 0),
      staff: groomer.value || null, service: (svc && svc.value) || null, referred_by: ref.value.trim() || null, note: note.value.trim() || null } });
    save.disabled = false;
    if (error) { msg.textContent = 'Not added: ' + (error.hint || error.message); return; }
    close(); toast(pet.name + ' is on the list.'); after();
  } }, 'Add to the list');
  rest.hidden = true;
  rest.append(el('p', { class: 'mini-label' }, 'How urgent is the pet\'s need? (from their photos)'), need.node,
    el('label', { class: 'mini-label' }, 'What they chose to pay, before HST', pick), quick,
    el('p', { class: 'mini-label' }, 'Groomer'), groomer.node,
    el('p', { class: 'mini-label' }, 'Visit type to book when they say YES to an offered spot'), svcSlot, ref, note, msg, save);
  close = sheet('Add a pet to the list', el('div', { class: 'pick' }, q, hits), rest);
  q.focus();
}
// One pet in the program: details, the signed form, and what happens next.
function openCareMember(m, d, after) {
  const msg = el('p', { class: 'error' });
  let close = () => {};
  const closed = m.status === 'ended' || m.status === 'declined';
  const applied = m.status === 'applied';
  const svc = careServicePick(d.services || [], m.species, m.service_id);
  const act = async (action, text, okWord) => {
    msg.textContent = '';
    const { error, cancelled } = await careTry('staff_care_action', { p_member: m.id, p_action: action, p_text: text || null });
    if (cancelled) return;
    if (error) { msg.textContent = 'Not saved: ' + (error.hint || error.message); return; }
    close(); toast(okWord || 'Saved.'); after();
  };
  const need = segPick(CARE_NEED, m.need);
  const pick = el('input', { type: 'number', step: '1', min: '0', max: '500', value: String(Number(m.pick || 0)) });
  const quick = el('div', { class: 'seg' }, ...carePicks(d.settings, m).map((v) => el('button', { type: 'button', onclick: () => { pick.value = v; } }, money(v))));
  const groomer = segPick((d.spots || []).map((g) => [g.staff_id, g.name]), m.staff_id);
  const ref = el('input', { placeholder: 'Referred by (optional)', maxlength: '120', value: m.referred_by || '' });
  const note = el('textarea', { rows: '2', placeholder: 'Staff-only note (optional)', maxlength: '600' }); note.value = m.note || '';
  const signer = el('input', { placeholder: 'Name of the person who signed', maxlength: '120' });
  const why = el('input', { placeholder: 'Reason (staff only, the client never sees it)', maxlength: '300' });
  const btn = (label, fn, cls) => el('button', { class: cls || 'secondary', onclick: fn }, label);
  close = sheet(petIcon(m.species) + ' ' + m.pet,
    el('p', { class: 'sheet-when' }, [m.client, { applied: 'Applied on the client site', waiting: 'On the waiting list', served: 'Care Day Visit done', ongoing: 'Monthly Care Within Reach', ended: 'Ended', declined: 'Declined' }[m.status],
      m.misses ? m.misses + (m.misses === 1 ? ' miss' : ' misses') : null, 'yearly review ' + shortDate.format(new Date(m.review_on + 'T12:00:00'))].filter(Boolean).join(' · ')),
    closed && m.ended_reason ? el('p', { class: 'line' }, m.ended_reason) : null,
    el('button', { class: 'secondary', onclick: () => { close(); closeDetail(); openClient(m.client_id); } }, 'Open ' + m.client + ' (photos, visits, booking)'),
    applied ? el('div', { class: 'care-offer' },
      el('p', {}, el('strong', {}, 'What they told us')),
      el('p', { class: 'line' }, (m.needs || []).length ? (m.needs || []).map((k) => CARE_TICKS[k] || k).join(', ') : 'Nothing ticked.'),
      m.client_note ? el('p', { class: 'line' }, '"' + m.client_note + '"') : null,
      el('p', { class: 'line' }, m.monthly_ask ? 'Asked to be considered for Monthly Care Within Reach.' : 'Did not ask for Monthly Care Within Reach.'),
      m.paid_visits ? el('p', { class: 'line' }, el('strong', {}, '⚠ ' + m.paid_visits + (m.paid_visits === 1 ? ' regular visit' : ' regular visits') + ' in the last 12 months.'), ' The program is for pets who are not on a paid schedule.') : null,
      el('p', { class: 'line' }, m.photos ? m.photos + (m.photos === 1 ? ' photo' : ' photos') + ' on the pet\'s page.' : 'No photos yet. Ask for them before deciding.')) : null,
    el('p', { class: 'mini-label' }, 'Need'), need.node,
    el('label', { class: 'mini-label' }, 'What they chose to pay, before HST', pick), quick,
    el('p', { class: 'mini-label' }, 'Groomer'), groomer.node,
    el('p', { class: 'mini-label' }, 'Visit type to book when they say YES to an offered spot'), svc, ref, note,
    btn('Save details', async () => {
      msg.textContent = '';
      const { error } = await db.rpc('staff_care_save', { p: { id: m.id, need: need.value, pick: Number(pick.value || 0), staff: groomer.value || null,
        service: svc.value || null, referred_by: ref.value.trim() || null, note: note.value.trim() || null } });
      if (error) { msg.textContent = 'Not saved: ' + (error.hint || error.message); return; }
      close(); toast('Saved.'); after();
    }, 'primary'),
    el('p', { class: 'mini-label' }, 'Program form'),
    m.consent_at ? el('p', { class: 'line' }, '✓ Signed by ' + (m.consent_name || '') + ' on ' + shortDate.format(new Date(m.consent_at)))
      : el('p', { class: 'line' }, 'Not signed yet. Record it here once they have signed the Care Within Reach form.'),
    m.consent_at ? btn('Take the signature off', () => act('consent_off', null, 'Signature removed.'))
      : el('div', {}, signer, btn('Record the signed form', () => act('consent', signer.value, 'Form recorded.'))),
    el('p', { class: 'mini-label' }, 'What next'),
    el('div', { class: 'care-actions' },
      m.status !== 'ongoing' && !applied ? btn('Move to Monthly Care Within Reach', () => act('ongoing', null, m.pet + ' is in Monthly Care Within Reach.')) : null,
      m.status === 'ongoing' ? btn('📅 Book the year', () => { close(); openCareYear(m, d, after); }) : null,
      m.status !== 'waiting' ? btn(applied ? 'Put on the waiting list' : closed ? 'Put back on the waiting list' : 'Back to the waiting list', () => act('waiting', null, m.pet + ' is on the list.')) : null,
      m.status === 'waiting' ? btn('Move to the bottom of the list', () => act('bottom', null, 'Moved to the bottom.')) : null,
      m.misses ? btn('Forgive one miss', () => {
        if (!why.value.trim()) { msg.textContent = 'Type what happened in the box below first (an emergency or something out of their control). It stays on file.'; why.focus(); return; }
        act('forgive', why.value.trim(), 'One miss forgiven.');
      }) : null,
      m.review_due ? btn('Yearly review done', () => act('reviewed', null, 'Review recorded.')) : null),
    closed ? (m.misses ? why : null) : el('div', {}, why,
      el('div', { class: 'care-actions' },
        m.status === 'waiting' || applied ? btn('Decline kindly', () => act('decline', why.value, 'Declined.')) : null,
        btn('End the program for ' + m.pet, async () => { if (await ask('End Care Within Reach for ' + m.pet + '?\n\nTheir regular paid visits are not affected. You can put them back any time.')) act('end', why.value, 'Ended.'); }))),
    msg);
}
// 📅 Book the year (Dec 19): a Monthly pet's visits every 4 weeks to the end of February, shown first, then booked.
// Each one is a monthly program visit ($10 at Cash out). No booking texts; the usual reminders still go.
function openCareYear(m, d, after) {
  const msg = el('p', { class: 'error' });
  let close = () => {};
  const groomers = (d.spots || []).map((g) => [g.staff_id, g.name]);
  const shauntra = groomers.find((g) => g[1] === 'Shauntra');
  const groomer = segPick(groomers, m.staff_id || (m.species === 'cat' && shauntra ? shauntra[0] : (groomers[0] || [])[0]));
  const fits = (d.services || []).filter((v) => v.category !== 'retail' && (v.species === 'any' || v.species === m.species));
  const svc = el('select', {}, ...fits.map((v) => el('option', { value: v.id }, v.name + ' · ' + v.planned_minutes + ' min')));
  const touch = fits.find((v) => /^Touch-Up Visit/.test(v.name));
  if (touch) svc.value = touch.id;
  const when = el('input', { type: 'datetime-local', step: 900 });
  const list = el('div');
  let override = false;
  const args = () => ({ p_member: m.id, p_staff: groomer.value, p_service: svc.value, p_first: new Date(when.value).toISOString(), p_override: override });
  const run = async (fn) => {
    let { data, error } = await db.rpc(fn, args());
    if (error && (CARE_LIMITS.includes(error.message) || error.message === 'care_year_booked')) {
      if (!await ask((error.hint || 'That is over the limit.') + '\n\nGo ahead anyway?')) return { cancelled: true };
      override = true;
      ({ data, error } = await db.rpc(fn, args()));
    }
    return { data, error };
  };
  const book = el('button', { class: 'primary', hidden: true, onclick: async () => {
    msg.textContent = ''; book.disabled = true;
    const { data, error, cancelled } = await run('staff_care_year_book');
    book.disabled = false;
    if (cancelled) return;
    if (error) { msg.textContent = 'Not booked: ' + (error.hint || error.message); return; }
    close();
    toast(data.booked + ' monthly visits booked for ' + m.pet + '.' + (data.skipped.length === 1 ? ' 1 had no free time near it: book that one by hand.' : data.skipped.length ? ' ' + data.skipped.length + ' had no free time near them: book those by hand.' : ''));
    after();
  } }, 'Book these visits');
  const show = el('button', { class: 'secondary', onclick: async () => {
    msg.textContent = ''; book.hidden = true; list.replaceChildren();
    if (!when.value || !groomer.value || !svc.value) { msg.textContent = 'Pick the groomer, the visit, and the first day and time.'; return; }
    const { data, error, cancelled } = await run('staff_care_year_preview');
    if (cancelled) return;
    if (error) { msg.textContent = 'Not shown: ' + (error.hint || error.message); return; }
    const rows = data.visits || [];
    const ok = rows.filter((v) => v.start).length;
    list.replaceChildren(el('p', { class: 'line' }, ok + ' visits, every 4 weeks, to the end of February.'),
      ...rows.map((v) => el('p', { class: 'line' }, v.start
        ? '✓ ' + dateFmt.format(new Date(v.start)) + ', ' + timeFmt.format(new Date(v.start)) + (v.how === 'same' ? '' : ' (moved: that time was taken)')
        : '✗ ' + dateFmt.format(new Date(v.want)) + ': no free time near it. Book this one by hand.')));
    book.hidden = !ok;
  } }, 'Show the visits');
  close = sheet('📅 Book the year for ' + m.pet,
    el('p', { class: 'line' }, 'A visit every 4 weeks to the end of February, each marked as a Monthly Care Within Reach visit ($10 at Cash out). No booking texts go out; the usual reminders do.'),
    el('p', { class: 'mini-label' }, 'Groomer'), groomer.node,
    el('label', { class: 'mini-label' }, 'Visit', svc),
    el('label', { class: 'mini-label' }, 'First visit: day and time', when),
    show, list, msg, book);
}
// In Edit visit: mark this booked visit as a program visit (or take that off). Shown only for clients with a pet in the program.
function careVisitRow(a, after) {
  const row = el('div', { class: 'care-row' });
  db.rpc('staff_care_for', { p_client: a.client_id, p_appointment: a.id }).then(({ data }) => {
    if (!data) return;
    const members = data.members || [];
    if (data.visit) {
      row.append(el('p', { class: 'line' }, '🤝 Care Within Reach: ' + (CARE_KIND_WORD[data.visit.kind] || data.visit.kind) + ' for ' + data.visit.pet
          + ' · Cash out will open at ' + money(data.visit.price) + ' plus HST' + (data.visit.consent ? '' : ' · program form not signed yet')));
      const conf = el('div', { class: 'gc-actions' });
      row.append(conf);
      db.from('care_visits').select('confirmed_at').eq('appointment_id', a.id).maybeSingle().then(({ data: cv }) => {
        const on = !!(cv && cv.confirmed_at);
        conf.replaceChildren(el('span', { class: 'line' }, on ? '✓ Confirmed ' + shortDate.format(new Date(cv.confirmed_at)) : 'Not confirmed yet'),
          el('button', { class: 'secondary', onclick: async () => {
            const { error } = await db.rpc('staff_care_confirm', { p_appointment: a.id, p_on: !on });
            if (error) { toast('Not changed: ' + (error.hint || error.message)); return; }
            after(on ? 'Confirmation taken off.' : 'Marked as confirmed.');
          } }, on ? 'Not confirmed' : 'Confirmed by phone'));
      });
      row.append(
        el('button', { class: 'secondary', onclick: async () => {
          const { error } = await db.rpc('staff_care_untag', { p_appointment: a.id });
          if (error) { toast('Not changed: ' + (error.hint || error.message)); return; }
          after('No longer a Care Within Reach visit.');
        } }, 'Not a program visit'));
      return;
    }
    if (!members.length) return;
    row.append(el('button', { class: 'secondary', onclick: () => {
      const msg = el('p', { class: 'error' });
      const who = segPick(members.map((m) => [m.id, m.pet]), members[0].id);
      const kind = segPick(CARE_KIND, members[0].status === 'ongoing' ? 'maintenance' : 'reset');
      let close = () => {};
      close = sheet('Care Within Reach visit',
        members.length > 1 ? el('p', { class: 'mini-label' }, 'Which pet') : null, members.length > 1 ? who.node : null,
        el('p', { class: 'mini-label' }, 'Kind of visit'), kind.node,
        el('p', { class: 'line' }, 'Care Day Visits and full grooms use one of the month\'s spots. The visit keeps its full price; Cash out opens with Goodwill ticked and their price in.'),
        msg,
        el('button', { class: 'primary', onclick: async () => {
          const { error, cancelled } = await careTry('staff_care_tag', { p_appointment: a.id, p_member: who.value, p_kind: kind.value });
          if (cancelled) return;
          if (error) { msg.textContent = 'Not saved: ' + (error.hint || error.message); return; }
          close(); after('Marked as a Care Within Reach visit.');
        } }, 'Save'));
    } }, '🤝 Make this a Care Within Reach visit'));
  });
  return row;
}
// ➕ Add-ons clients choose (SH-27 step 2, Dec 18). "Add now" items go straight onto the visit (they show as lines
// on it). "Ask first" items wait here: Yes puts the line on the visit at the menu price; "Not this visit" changes
// nothing. Neither changes the visit's length: lengthen or move it the usual way if it needs it.
async function loadAddOnAsks() {
  if (!me) return;
  const { data, error } = await db.rpc('staff_add_on_asks');
  needs.addOns = error ? 0 : (data.asks || []).length;
  const badge = $('addon-count');
  if (badge) { badge.hidden = !needs.addOns; badge.textContent = needs.addOns || ''; }
  drawNeeds();
}
async function openAddOnAsks() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const { data, error } = await db.rpc('staff_add_on_asks');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('div', { class: 'c-title' }, el('h2', {}, 'Add-ons clients choose'), closeBtn()),
    el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
  let on = data.on === true;
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    if (v === on) return;
    if (v && !await ask('Let clients add to their own visits?\n\nAn ADD TO THIS VISIT button will show on every upcoming visit on the client site, straight away.')) return;
    const { error: err } = await db.from('app_settings').upsert({ key: 'client_add_ons', value: v });
    if (err) { toast('Not changed: ' + err.message); return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    toast(v ? 'Clients can now add to their visits.' : 'Add-ons are hidden from the client site.');
  } }, t)));
  const asks = (data.asks || []).map((r) => {
    const msg = el('p', { class: 'error' });
    const answer = async (yes, note) => {
      const res = await db.rpc('staff_add_on_answer', { p_row: r.id, p_yes: yes, p_note: note || null });
      if (res.error) { msg.textContent = 'Not saved: ' + (res.error.hint || res.error.message); return; }
      toast(yes ? r.service + ' added to the visit.' : 'Answered: not this visit.');
      loadAddOnAsks(); openAddOnAsks();
    };
    return el('div', { class: 'd-box' },
      el('div', { class: 'd-row total' }, el('span', {}, r.service), el('strong', {}, money(r.price))),
      el('p', { class: 'line' }, [r.pet, r.client, shortDayFmt.format(new Date(r.starts_at)) + ' ' + timeFmt.format(new Date(r.starts_at)),
        (r.groomers || []).join(' + ') || null, r.minutes ? 'usually about ' + r.minutes + ' min' : null].filter(Boolean).join(' · ')),
      msg,
      el('button', { class: 'primary', onclick: async () => { if (await ask('Add ' + r.service + ' (' + money(r.price) + ' plus HST) to this visit?\n\nThe visit keeps its length: lengthen or move it yourself if it needs it.')) answer(true); } }, 'Yes, add it'),
      el('button', { class: 'secondary', onclick: () => {
        const why = prompt('Not this visit. The client sees this reason (optional, keep it short):', '');
        if (why !== null) answer(false, why);
      } }, 'Not this visit'));
  });
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, 'Add-ons clients choose'), closeBtn()),
    el('section', { class: 'd-box' }, el('p', { class: 'mini-label' }, 'Clients adding to their own booked visits'), seg,
      el('p', { class: 'line' }, 'Off = clients see nothing. Add now: Spa Upgrade, Triple Oil Application, Breath Spray, Nail Grinding, balm application, accessory, photos. Ask first: anything that takes time or labour.')),
    el('section', { class: 'd-box' }, el('h3', {}, 'Waiting for your answer'),
      asks.length ? null : el('p', { class: 'line' }, 'Nothing waiting.'), ...asks)));
}
// Take-home orders for pickup (SH-27 step 3, Dec 18). An order is an ask: no money is recorded here. Get it ready,
// then at pickup ring it up with Sell a product and mark it picked up. To do counts the ones still to get ready.
async function loadProductOrders() {
  if (!me) return;
  const { data, error } = await db.rpc('staff_product_orders');
  needs.orders = error ? 0 : (data.orders || []).filter((o) => o.status === 'asked').length;
  const badge = $('order-count');
  if (badge) { badge.hidden = !needs.orders; badge.textContent = needs.orders || ''; }
  drawNeeds();
}
// Pay it forward: the Community Care Fund (SH-27, Dec 19). A "Pay It Forward" line on a visit, any amount; it is paid
// at Cash out like any line (HST included). The numbers are worked out by the system from finished visits.
async function openCareFund() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const { data, error } = await db.rpc('staff_care_fund');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('div', { class: 'c-title' }, el('h2', {}, 'Pay it forward fund'), closeBtn()),
    el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
  let on = data.on === true;
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    if (v === on) return;
    if (v && !confirm('Show Pay it forward on the client site?\n\nEveryone will see the public page with these numbers, and clients can add an amount to a booked visit, straight away.')) return;
    const { error: err } = await db.from('app_settings').upsert({ key: 'pay_it_forward', value: v });
    if (err) { toast('Not changed: ' + err.message); return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    toast(v ? 'Pay it forward is now on the client site.' : 'Pay it forward is hidden from the client site.');
  } }, t)));
  const row = (label, value) => el('div', { class: 'd-row' }, el('span', {}, label), el('strong', {}, value));
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, 'Pay it forward fund'), closeBtn()),
    el('section', { class: 'd-box' }, el('p', { class: 'mini-label' }, 'Clients helping to cover Care Within Reach grooms'), seg,
      el('p', { class: 'line' }, 'Off = clients see nothing. To add one in person: add the "Pay It Forward" line to their visit and type the amount.')),
    el('section', { class: 'd-box' }, el('h3', {}, String(data.year)),
      row('Care given (full value minus what families paid)', money(data.given)),
      Number(data.given_estimate) > 0 ? row('Includes our estimate of earlier care', money(data.given_estimate)) : null,
      el('button', { class: 'link', onclick: async () => {
        const typed = prompt('Estimate of care given in ' + data.year + ' before it was recorded here (dollars, 0 to remove).\n\nIt is added to the recorded care given, the client page says it includes an estimate, and it stops counting on January 1.', String(Number(data.given_estimate) || 0));
        if (typed === null) return;
        const amount = Number(String(typed).replace(/[$,\s]/g, ''));
        if (!Number.isFinite(amount) || amount < 0) { toast('Not changed: type a dollar amount, like 1020.'); return; }
        const { error: err } = await db.from('app_settings').upsert({ key: 'care_given_estimate', value: { year: data.year, amount: Math.round(amount * 100) / 100 } });
        if (err) { toast('Not changed: ' + err.message); return; }
        toast('Estimate saved.'); openCareFund();
      } }, 'Change the estimate of earlier care'),
      row('Covered by clients (' + data.gifts + (data.gifts === 1 ? ' gift)' : ' gifts)'), money(data.covered)),
      row('Promised on visits still to come', money(data.coming)),
      row('Pets waiting for a place', String(data.waiting)),
      el('p', { class: 'line' }, 'These are the same numbers the public page shows. They count finished visits only.'))));
}
// ---------- Words from our clients (Jan 1, 2027) ----------
// Everything goes up at 9 the next morning unless it is held. Two different people have to agree before a "fake", "spam"
// or unfixed wrong fact is hidden; the database enforces that, and keeps every version and who did what.
// ---------- From your accountant (Jan 1, 2027): what she needs or can't find. Answering shows it to her in accounting mode; nothing is texted. ----------
async function loadAccountantCount() {
  if (!me || isAcct() || me.role === 'reviewer') return;
  const { data, error } = await db.rpc('staff_accountant_notes');
  needs.acct = error ? 0 : Number(data.open) || 0;
  drawNeeds();
}
async function openAccountantNotes() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const draw = (data, error) => {
    const top = el('div', { class: 'c-title' }, el('h2', {}, 'From your accountant'), closeBtn());
    if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, top, el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
    needs.acct = Number(data.open) || 0; drawNeeds();
    box.replaceChildren(el('div', { class: 'detail-card acct-box' }, top,
      el('p', { class: 'line' }, 'She sees your answer the next time she opens Accounting. Nothing is texted or emailed.'),
      data.notes.length ? null : el('p', { class: 'line' }, 'Nothing yet.'),
      ...data.notes.map((n) => {
        const msg = el('p', { class: 'error' });
        const text = el('textarea', { rows: '2', maxlength: '2000', 'aria-label': 'Your answer', placeholder: 'Your answer (she will see this)' });
        const act = async (reply, done) => {
          const r = await db.rpc('staff_answer_accountant', { p_id: n.id, p_reply: reply, p_done: done });
          if (r.error) { msg.textContent = 'Not saved: ' + (r.error.hint || r.error.message); return; }
          draw(r.data);
        };
        return el('section', { class: 'd-box' }, el('p', { class: 'mini-label' }, ACCT_KIND[n.kind] + ' · ' + shortDate.format(new Date(n.at)) + (n.done ? ' · Done' + (n.done_by ? ' by ' + n.done_by : '') : '')),
          el('p', {}, n.body), n.reply ? el('p', { class: 'acct-reply' }, el('strong', {}, n.reply_by + ': '), n.reply, n.seen ? el('small', {}, ' (seen)') : null) : null,
          n.done ? el('button', { class: 'link', onclick: () => act(null, false) }, 'Put it back')
            : el('div', { class: 'acct-answer' }, text, el('div', { class: 'acct-answer-btns' },
              el('button', { class: 'd-btn', onclick: () => { if (!text.value.trim()) { msg.textContent = 'Type your answer first.'; return; } act(text.value, null); } }, n.reply ? 'Change answer' : 'Send answer'),
              el('button', { class: 'd-btn', onclick: () => act(text.value.trim() || null, true) }, 'Mark done')), msg));
      })));
  };
  const { data, error } = await db.rpc('staff_accountant_notes');
  draw(data, error);
}
async function loadWordsCount() {
  if (!me || isAcct() || me.role === 'reviewer') return;
  const { data, error } = await db.rpc('staff_words');
  needs.words = error ? 0 : Number(data.count) || 0;
  const badge = $('words-count');
  badge.hidden = !needs.words; badge.textContent = needs.words || '';
  drawNeeds();
}
const WORDS_WHY = { untrue: 'Says something untrue', threats: 'Threats, slurs or abuse', private: 'Someone\'s private details', spam: 'Spam or advertising', fake: 'Clearly fake' };
async function openWords() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const { data, error } = await db.rpc('staff_words');
  const top = () => el('div', { class: 'c-title' }, el('h2', {}, 'Words from our clients'), closeBtn());
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, top(), el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
  let on = data.on === true;
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    if (v === on) return;
    if (v && !await ask('Show Words from our clients on the client site?\n\nEveryone will see the page, and clients will be asked about their visit on their Home page, straight away. No texts are sent.')) return;
    const { error: err } = await db.from('app_settings').upsert({ key: 'client_words', value: v });
    if (err) { toast('Not changed: ' + err.message); return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    toast(v ? 'The page is on.' : 'The whole page is hidden. Nothing is deleted.');
  } }, t)));
  const link = el('input', { type: 'url', placeholder: 'https://g.page/r/…/review', value: data.google || '', 'aria-label': 'Google review link' });
  const list = data.words || [], now = list.filter((w) => w.need), rest = list.filter((w) => !w.need);
  box.replaceChildren(el('div', { class: 'detail-card' }, top(),
    el('section', { class: 'd-box' }, el('p', { class: 'mini-label' }, 'The whole page, for everyone'), seg,
      el('p', { class: 'line' }, 'Good or bad, everything goes up at 9 the next morning. That gives you time to call first.')),
    el('section', { class: 'd-box' }, el('h3', {}, 'Needs a look (' + now.length + ')'), now.length ? null : el('p', { class: 'line' }, 'All caught up.')),
    ...now.map(wordsItem),
    el('section', { class: 'd-box' }, el('h3', {}, 'Everything else (' + rest.length + ')'), rest.length ? null : el('p', { class: 'line' }, 'Nothing yet.')),
    ...rest.map(wordsItem),
    el('section', { class: 'd-box' }, el('h3', {}, 'Google review link'),
      el('p', { class: 'line' }, 'Paste the review link from your Google Business Profile. Until then, the button opens our Google Maps listing.'), link,
      el('button', { class: 'secondary', onclick: async () => {
        const v = link.value.trim();
        if (v && !/^https:\/\/([a-z0-9-]+\.)*(google\.com|google\.ca|g\.page|goo\.gl)\//i.test(v)) { toast('That doesn\'t look like a Google link.'); return; }
        const { error: err } = await db.from('app_settings').upsert({ key: 'google_review_link', value: v });
        toast(err ? 'Not saved: ' + err.message : 'Saved.');
      } }, 'Save link')),
    (data.blocked || []).length ? el('section', { class: 'd-box' }, el('h3', {}, 'Can\'t write (' + data.blocked.length + ')'),
      ...data.blocked.map((b) => el('div', { class: 'd-row' }, el('span', {}, b.name + ' · ' + shortDate.format(new Date(b.at)) + (b.by ? ' · ' + b.by : '')),
        el('button', { class: 'link', onclick: async () => { const r = await db.rpc('staff_words_act', { p_id: b.id, p_act: 'allow_person' }); if (r.error) toast(r.error.hint || r.error.message); else openWords(); } }, 'Let them write again')))) : null));
}
function wordsItem(w) {
  const msg = el('p', { class: 'error' }), area = el('div'), first = w.client.split(' ')[0];
  const act = async (a, text, reason) => {
    msg.textContent = '';
    const { data, error } = await db.rpc('staff_words_act', { p_id: w.id, p_act: a, p_text: text || null, p_reason: reason || null });
    if (error) { msg.textContent = error.hint || error.message; return; }
    toast(data.done === 'need_second' ? 'Saved. It stays as it is until a second person agrees.' : 'Done.');
    await openWords(); loadWordsCount();
  };
  const btn = (label, go, cls = 'd-btn') => el('button', { class: cls, onclick: go }, label);
  const status = w.withdrawn_at ? 'They took it down' : w.state === 'hidden' ? 'Hidden: ' + (WORDS_WHY[w.reason] || '') : w.state === 'asked' ? 'Hidden while we ask, until ' + shortDate.format(new Date(w.respond_by + 'T12:00:00'))
    : w.state === 'held' ? (w.asked_at ? 'They changed it. Read it, then decide' : 'Held: read this one first') : w.up ? 'On the page' : 'Goes up ' + shortDate.format(new Date(w.goes_up_at)) + ' at 9 AM';
  const write = (label, hint, value, send, done) => {
    const t = el('textarea', { rows: '3', maxlength: '600', 'aria-label': label }); t.value = value || '';
    area.replaceChildren(el('div', { class: 'confirm' }, el('p', { class: 'line' }, el('b', {}, label)), el('p', { class: 'muted' }, hint), t,
      btn(send, () => done(t.value.trim()), 'primary'), btn('Never mind', () => area.replaceChildren(), 'link')));
    t.focus();
  };
  const askFix = () => write('What does our record show?', first + ' reads this. It is hidden while they have 7 days to change or explain it. An opinion can\'t be untrue.', '', 'Hide it and ask them', (t) => act('ask_fix', t));
  const flag = () => area.replaceChildren(el('div', { class: 'confirm' }, el('p', { class: 'line' }, el('b', {}, 'What\'s wrong with it?')),
    el('p', { class: 'muted' }, 'Being unhappy with us isn\'t a reason. Threats and private details come down right away. Spam and fakes need you both.'),
    ...Object.entries(WORDS_WHY).map(([k, t]) => btn(t, async () => { if (k === 'untrue') askFix(); else if (await ask(t + '?\n\n' + (k === 'threats' || k === 'private' ? 'It comes down right away.' : 'It stays up until a second person agrees.') + ' ' + first + ' sees why in the app.')) act('hide', null, k); })),
    btn('Never mind', () => area.replaceChildren(), 'link')));
  const live = !w.withdrawn_at && w.state !== 'hidden', answer = w.need === 'answer';
  const text = [['Went well', w.well], ['Could be better', w.better], ['Comment', w.body]].filter(([, t]) => t);
  return el('section', { class: 'd-box words-item' },
    el('div', { class: 'd-row total' }, el('button', { class: 'link', onclick: () => openClient(w.client_id, 'details') }, w.client), el('strong', {}, status)),
    el('p', { class: 'muted' }, [w.parent_id ? 'Comment under: ' + cut(w.under, 60) : (w.pets || []).join(', ') + ' · visit ' + shortDate.format(new Date(w.visit_day + 'T12:00:00')), w.name_line ? 'shows as ' + w.name_line : 'shows as A client', w.blocked ? 'can\'t write any more' : ''].filter(Boolean).join(' · ')),
    ...text.map(([l, t]) => el('p', { class: 'line words-text' }, el('b', {}, l + ': '), t)),
    w.record_says ? el('p', { class: 'line words-text' }, el('b', {}, 'Our record: '), w.record_says) : null,
    w.client_says ? el('p', { class: 'line words-text' }, el('b', {}, first + ' says: '), w.client_says) : null,
    w.reply ? el('p', { class: 'line words-text' }, el('b', {}, w.reply_name + ' replied: '), w.reply) : null,
    w.votes === 1 && live ? el('p', { class: 'line' }, el('b', {}, w.my_vote ? 'You asked to hide this (' + WORDS_WHY[w.reason] + '). Waiting for a second person.' : 'Someone asked to hide this: ' + WORDS_WHY[w.reason] + '. Do you agree?')) : null,
    msg,
    el('div', { class: 'words-btns' },
      w.votes === 1 && live && !w.my_vote ? btn('Agree, hide it', () => act('hide', null, w.reason)) : null,
      live && w.votes === 0 && answer ? btn('Keep it hidden', () => act('hide', null, 'untrue')) : null,
      !w.withdrawn_at && (w.state !== 'ok' || w.votes) ? btn(w.state === 'ok' ? 'Leave it up' : 'Let it show', () => act('show')) : null,
      w.need === 'new' ? btn('Got it', () => act('seen')) : null,
      w.phone ? el('a', { class: 'd-btn', href: 'tel:' + w.phone }, 'Call first') : null,
      live ? btn(w.reply ? 'Change reply' : 'Reply', () => write('Your public reply', 'Everyone can read this. Leave out health, payment and visit details.', w.reply, 'Post reply', (t) => act('reply', t))) : null,
      live && !w.asked_at && !w.votes ? btn('Something\'s wrong', flag) : null,
      !w.blocked ? btn('Stop them writing', async () => { if (await ask('Stop ' + w.client + ' from writing here?\n\nWhat they already wrote stays. They can still book and text as usual.')) act('stop_person'); }) : null),
    area,
    el('details', { class: 'c-more-list' }, el('summary', {}, 'Record (' + w.history.length + ')'),
      ...w.history.map((h) => el('p', { class: 'line words-text' }, el('b', {}, h.by + ' ' + h.action), ' · ' + shortDate.format(new Date(h.at)) + ' ' + timeFmt.format(new Date(h.at)) + (h.detail ? '\n' + (WORDS_WHY[h.detail] || h.detail) : '') + (h.words ? '\n' + h.words : '')))));
}
async function openProductOrders() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const { data, error } = await db.rpc('staff_product_orders');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('div', { class: 'c-title' }, el('h2', {}, 'Product orders'), closeBtn()),
    el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message)))); return; }
  let on = data.on === true;
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    if (v === on) return;
    if (v && !await ask('Let clients order take-home products for pickup?\n\nAn ORDER FOR PICKUP button will show on every signed-in client\'s Home page, straight away.')) return;
    const { error: err } = await db.from('app_settings').upsert({ key: 'product_orders', value: v });
    if (err) { toast('Not changed: ' + err.message); return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    toast(v ? 'Clients can now order for pickup.' : 'The shop is hidden from the client site.');
  } }, t)));
  const orders = (data.orders || []).map((o) => {
    const msg = el('p', { class: 'error' });
    const set = async (status, note) => {
      const res = await db.rpc('staff_product_order_set', { p_order: o.id, p_status: status, p_note: note || null });
      if (res.error) { msg.textContent = 'Not saved: ' + (res.error.hint || res.error.message); return; }
      toast(status === 'ready' ? 'Marked ready. It shows on their page.' : status === 'picked_up' ? 'Marked picked up.' : 'Order cancelled.');
      loadProductOrders(); openProductOrders();
    };
    const total = Math.round(Number(o.subtotal) * 113) / 100;
    return el('div', { class: 'd-box' },
      el('div', { class: 'd-row total' }, el('span', {}, o.client || 'Client'), el('strong', {}, o.status === 'ready' ? 'Ready' : 'To get ready')),
      ...o.items.map((i) => el('div', { class: 'd-row' }, el('span', {}, i.qty + ' × ' + i.name.replace(' (take home)', '')), el('span', {}, money(i.price * i.qty)))),
      el('p', { class: 'line' }, [money(total) + ' with HST', o.pay === 'etransfer' ? 'wants to e-Transfer' : 'pays at pickup', o.phone || null,
        'asked ' + shortDayFmt.format(new Date(o.asked_at))].filter(Boolean).join(' · ')),
      msg,
      o.status === 'asked' ? el('button', { class: 'primary', onclick: () => set('ready') }, 'Ready for pickup')
        : el('button', { class: 'primary', onclick: async () => { if (await ask('Mark this order picked up?\n\nThis records no money. Ring it up with Sell a product first.')) set('picked_up'); } }, 'Picked up'),
      el('button', { class: 'secondary', onclick: async () => { if (await ask('Cancel this order? The client sees it as cancelled.')) set('cancelled'); } }, 'Cancel order'));
  });
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, 'Product orders'), closeBtn()),
    el('section', { class: 'd-box' }, el('p', { class: 'mini-label' }, 'Clients ordering take-home products for pickup'), seg,
      el('p', { class: 'line' }, 'Off = clients see nothing. No money is taken online: ring the order up with Sell a product when they pick up.')),
    el('section', { class: 'd-box' }, el('h3', {}, 'Open orders'),
      orders.length ? null : el('p', { class: 'line' }, 'No open orders.'), ...orders)));
}
// 🎁 Gift cards asked for on the client site (SH-27 step 1, Dec 18). A request is not a card: nothing is owed
// until the money is in and staff tap Confirm, which makes the real card (same as "Record gift card" above).
// The On/Off switch is here too: Off (the default) hides gift cards from the client site completely.
async function giftCardRequests(box) {
  const { data, error } = await db.rpc('staff_gift_card_requests');
  if (error) { box.replaceChildren(el('h3', {}, 'Asked for online'), el('p', { class: 'error' }, 'Could not load: ' + (error.hint || error.message))); return; }
  let on = data.on === true;
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    if (v === on) return;
    if (v && !await ask('Turn on buying gift cards online?\n\nA GIFT CARDS button will show on the client site for everyone, straight away.')) return;
    const { error: err } = await db.from('app_settings').upsert({ key: 'gift_cards_online', value: v });
    if (err) { toast('Not changed: ' + err.message); return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
    toast(v ? 'Gift cards are now on the client site.' : 'Gift cards are hidden from the client site.');
  } }, t)));
  const link = (r) => location.origin + '/?g=' + r.token + '#screen-giftcard';
  const phone = (p) => '(' + p.slice(0, 3) + ') ' + p.slice(3, 6) + '-' + p.slice(6);
  const copyLink = (r) => el('button', { class: 'secondary', onclick: async (e) => {
    const btn = e.currentTarget; try { await navigator.clipboard.writeText(link(r)); btn.textContent = 'Link copied'; } catch (x) { prompt('Copy this link:', link(r)); }
  } }, 'Copy their private link');
  const waiting = (data.waiting || []).map((r) => {
    let method = r.pay === 'etransfer' ? 'etransfer' : 'debit', et = null;
    const msg = el('p', { class: 'error' });
    const mseg = el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
      el('button', { class: v === method ? 'on' : '', onclick: (e) => { method = v; if (v !== 'etransfer') { et = null; for (const c of ets.querySelectorAll('input')) c.checked = false; }
        for (const b of mseg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
    const ets = el('div', {}, ...(r.etransfers || []).map((x) => {
      const c = el('input', { type: 'checkbox' });
      c.addEventListener('change', () => { for (const o of ets.querySelectorAll('input')) if (o !== c) o.checked = false; et = c.checked ? x.id : null;
        if (c.checked) { method = 'etransfer'; for (const b of mseg.querySelectorAll('button')) b.classList.toggle('on', b.textContent === 'e-Transfer'); } });
      return el('label', { class: 'check' }, c, ' e-Transfer of ' + money(r.amount) + ' from ' + x.sender + ', ' + shortDayFmt.format(new Date(x.received_at)) + ' (to check)');
    }));
    const yes = el('button', { class: 'primary', onclick: async () => {
      msg.textContent = '';
      if (!await ask('Has the ' + money(r.amount) + ' come in by ' + (METHOD_WORD[method] || method) + '?\n\nThis makes the gift card. ' + r.from + ' will see its code on their private link.')) return;
      yes.disabled = true;
      const res = await db.rpc('staff_gift_card_request_confirm', { p_request: r.id, p_method: method, p_etransfer: et });
      yes.disabled = false;
      if (res.error) { msg.textContent = 'Not confirmed: ' + (res.error.hint || res.error.message); return; }
      toast('Gift card ' + res.data.code + ' made.');
      openGiftCards(res.data.code);
    } }, 'Paid: make the card');
    const no = el('button', { class: 'secondary', onclick: async () => {
      const why = prompt('Cancel this request? No card is made.\n\nReason (optional):', '');
      if (why === null) return;
      const res = await db.rpc('staff_gift_card_request_cancel', { p_request: r.id, p_reason: why });
      if (res.error) { msg.textContent = 'Not cancelled: ' + (res.error.hint || res.error.message); return; }
      giftCardRequests(box);
    } }, 'Cancel request');
    return el('div', { class: 'd-box' },
      el('div', { class: 'd-row total' }, el('span', {}, r.ref + ' · ' + money(r.amount)), el('strong', {}, r.pay === 'etransfer' ? 'e-Transfer' : 'Pays at the salon')),
      el('p', { class: 'line' }, ['from ' + r.from, r.for ? 'for ' + r.for : null, phone(r.phone), r.delivery === 'physical' ? 'wants a PHYSICAL card' : 'printable card',
        'asked ' + shortDayFmt.format(new Date(r.asked_at))].filter(Boolean).join(' · ')),
      r.note ? el('p', { class: 'line' }, 'Note for the card: ' + r.note) : null,
      (r.etransfers || []).length ? el('p', { class: 'mini-label' }, 'Could be this e-Transfer (tick it if so)') : null, ets,
      el('p', { class: 'mini-label' }, 'How they paid'), mseg, msg, yes, no, copyLink(r));
  });
  const done = (data.done || []).map((r) => el('p', { class: 'line' },
    [r.ref, money(r.amount), r.status === 'paid' ? 'card ' + r.code : 'cancelled' + (r.decided_note ? ' (' + r.decided_note + ')' : ''), 'from ' + r.from,
     r.delivery === 'physical' && r.status === 'paid' ? 'PHYSICAL card to hand over' : null,
     r.decided_at ? shortDayFmt.format(new Date(r.decided_at)) : null, r.by ? 'by ' + r.by : null].filter(Boolean).join(' · ')));
  box.replaceChildren(el('h3', {}, 'Asked for online'),
    el('p', { class: 'mini-label' }, 'Buying gift cards on the client site'), seg,
    el('p', { class: 'line' }, 'Off = clients see nothing about gift cards. A request is not a card: confirm only once the money is in.'),
    waiting.length ? el('p', { class: 'line' }, waiting.length + (waiting.length === 1 ? ' request waiting for payment.' : ' requests waiting for payment.')) : el('p', { class: 'line' }, 'No requests waiting.'),
    ...waiting,
    done.length ? el('p', { class: 'mini-label' }, 'Lately') : null, ...done);
}
// The branded card (Ellice, Dec 18: "crzy4k9s branded, both digital and printed"). One drawing for both:
// 3.5 × 2 in at 300 dpi, so the printed card and the picture you text or email look exactly the same.
let gcLogo = null;
async function giftCardImage(g) {
  const W = 1050, H = 600, cv = document.createElement('canvas');
  cv.width = W; cv.height = H;
  const x = cv.getContext('2d');
  const F = '"Fredoka", "Segoe UI", Roboto, Arial, sans-serif';
  try {
    for (const w of [600, 700]) {
      const f = new FontFace('Fredoka', 'url(../fonts/fredoka-latin-' + w + '-normal.woff2)', { weight: String(w) });
      document.fonts.add(await f.load());
    }
  } catch (e) { /* falls back to the system font */ }
  if (!gcLogo) gcLogo = await new Promise((ok) => { const i = new Image(); i.onload = () => ok(i); i.onerror = () => ok(null); i.src = '../images/logo-web.webp'; });
  const rr = (l, t, w, h, r) => { x.beginPath(); x.roundRect(l, t, w, h, r); };
  // Card: white, black border, red band on the left with paw prints.
  x.fillStyle = '#fff'; x.fillRect(0, 0, W, H);
  rr(10, 10, W - 20, H - 20, 44); x.fillStyle = '#fff'; x.fill(); x.lineWidth = 10; x.strokeStyle = '#000'; x.stroke();
  x.save(); rr(15, 15, W - 30, H - 30, 40); x.clip();
  x.fillStyle = '#d60613'; x.fillRect(0, 0, 54, H);
  x.restore();
  const paw = (cx, cy, s) => { x.fillStyle = '#fff';
    for (const [dx, dy, rx, ry] of [[-.33, -.15, .13, .18], [0, -.3, .13, .18], [.33, -.15, .13, .18]]) { x.beginPath(); x.ellipse(cx + dx * s, cy + dy * s, rx * s, ry * s, 0, 0, 7); x.fill(); }
    x.beginPath(); x.ellipse(cx, cy + .2 * s, .3 * s, .24 * s, 0, 0, 7); x.fill(); };
  for (const y of [110, 300, 490]) paw(34, y, 34);
  // Logo (top left) and amount (top right)
  if (gcLogo) { const lh = 150, lw = lh * gcLogo.width / gcLogo.height; x.drawImage(gcLogo, 84, 40, Math.min(lw, 470), Math.min(lw, 470) * gcLogo.height / gcLogo.width); }
  x.fillStyle = '#000'; x.textAlign = 'right'; x.textBaseline = 'alphabetic';
  x.font = '700 104px ' + F; x.fillText('$' + Number(g.amount).toFixed(2).replace(/\.00$/, ''), W - 60, 140);
  x.font = '700 26px ' + F; x.fillStyle = '#d60613'; x.fillText('G I F T   C A R D', W - 62, 182);
  // Red rule
  x.fillStyle = '#d60613'; rr(84, 214, W - 144, 8, 4); x.fill();
  // For / from
  x.textAlign = 'left'; x.fillStyle = '#000';
  let y = 280;
  const fit = (t, max) => { while (x.measureText(t).width > max && t.length > 4) t = t.slice(0, -2) + '…'; return t; };
  x.font = '600 38px ' + F;
  if (g.for) { x.fillText(fit('For ' + g.for, 520), 84, y); y += 50; }
  if (g.buyer) { x.font = '600 30px ' + F; x.fillStyle = '#444'; x.fillText(fit('From ' + g.buyer, 520), 84, y); }
  // Code box (right)
  x.setLineDash([14, 10]); x.lineWidth = 5; x.strokeStyle = '#000'; rr(640, 246, W - 700, 126, 22); x.stroke(); x.setLineDash([]);
  x.textAlign = 'center'; x.fillStyle = '#000'; x.font = '700 20px ' + F; x.fillText('C A R D   C O D E', 640 + (W - 700) / 2, 284);
  x.font = '700 50px ' + F; x.fillText(g.code, 640 + (W - 700) / 2, 346);
  // Small print (wording approved by Ellice, Dec 18)
  x.textAlign = 'left'; x.fillStyle = '#333'; x.font = '600 25px ' + F;
  x.fillText('Gift card for grooming and products. No expiry. Not exchangeable for cash.', 84, 470);
  x.fillStyle = '#000'; x.font = '700 25px ' + F;
  x.fillText('45 Grist Mill Rd, Unit 11, Holland Landing, ON  ·  Call or text (905) 960-2142', 84, 518);
  return cv;
}
async function giftCardBlob(g) { const cv = await giftCardImage(g); return new Promise((ok) => cv.toBlob(ok, 'image/png')); }
// Digital: share the picture (phone: Messages, email…) or save it.
async function shareGiftCard(g) {
  const blob = await giftCardBlob(g);
  const name = 'Crzy4k9s-gift-card-' + g.code + '.png';
  const file = new File([blob], name, { type: 'image/png' });
  if (navigator.canShare && navigator.canShare({ files: [file] })) {
    try { await navigator.share({ files: [file], title: 'Crzy4k9s & Cats 2 gift card' }); return; } catch (e) { if (e.name === 'AbortError') return; }
  }
  const url = URL.createObjectURL(blob), a = el('a', { href: url, download: name });
  document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(url), 5000);
  toast('Saved the picture. Attach it to a text or email.');
}
// Printed: the same picture at its real size (3.5 × 2 in). Print on card stock and cut.
async function printGiftCard(g) {
  const w = window.open('', '_blank');
  if (!w) { toast('Allow pop-ups to print.'); return; }
  const url = (await giftCardImage(g)).toDataURL('image/png');
  w.document.title = 'Gift card ' + g.code;
  w.document.body.innerHTML = '<style>@page{margin:0.5in}body{margin:0}img{width:3.5in;height:2in;display:block}</style><img alt="Gift card">';
  const img = w.document.querySelector('img');
  img.onload = () => w.print();
  img.src = url;
}
// ---------- 🛍️ Sell a product with no grooming visit (SH-19 part 1, Dec 18) ----------
// Walk-ins need no client (an optional name is kept). Paid in full; HST 13%; a tip goes to whoever rings it up.
// The database (staff_sell) checks everything again and splits products / HST / tip for Reports.
async function openSell(client) {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const products = (await ensureServices()).filter((x) => x.category === 'retail');
  let who = client;                          // { id, name } or null = walk-in
  const qty = new Map(products.map((x) => [x.id, 0]));
  const priceOf = new Map(products.map((x) => [x.id, Number(x.base_price)]));
  const reasonOf = new Map();
  let method = 'debit';
  const msg = el('p', { class: 'error' });
  const short = (x) => x.name.replace(/ \(take home\)$/, '');
  const subtotal = () => Math.round(products.reduce((t, x) => t + qty.get(x.id) * priceOf.get(x.id), 0) * 100) / 100;
  const tax = () => Math.round(subtotal() * HST * 100) / 100;
  const bill = () => Math.round((subtotal() + tax()) * 100) / 100;

  // Who's buying
  const whoBox = el('section', { class: 'd-box' });
  const search = el('input', { type: 'search', placeholder: 'Find a client: name or phone' });
  const found = el('div', { class: 'sell-found' });
  const walkName = el('input', { placeholder: 'Name (optional)' });
  let timer = null;
  search.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(findBuyer, 250); });
  async function findBuyer() {
    const q = search.value.trim().replace(/[%,()]/g, '');
    if (q.length < 2) { found.replaceChildren(); return; }
    const digits = q.replace(/\D/g, '');
    const { data } = await db.from('clients').select('id, first_name, last_name, phone').limit(6)
      .or(digits.length >= 3 ? `phone.ilike.%${digits.slice(-4)}%` : `first_name.ilike.%${q}%,last_name.ilike.%${q}%`);
    found.replaceChildren(...(data || []).map((c) => el('button', { class: 'chip', onclick: () => {
      who = { id: c.id, name: [c.first_name, c.last_name].filter(Boolean).join(' ') }; drawWho(); } },
      [c.first_name, c.last_name].filter(Boolean).join(' '))),
      ...(data && data.length ? [] : [el('p', { class: 'line' }, 'Nobody matches. Use Walk-in instead.')]));
  }
  function drawWho() {
    whoBox.replaceChildren(el('h3', {}, 'Who'),
      who ? el('div', { class: 'd-row' }, el('span', {}, '👤 ' + who.name),
              el('button', { class: 'link', onclick: () => { who = null; drawWho(); } }, 'Change'))
          : el('div', {}, search, found, el('p', { class: 'mini-label' }, 'Or a walk-in (no client record needed)'), walkName));
  }
  drawWho();

  // What
  const totals = el('div');
  const drawTotals = () => totals.replaceChildren(
    el('div', { class: 'd-row' }, el('span', {}, 'Products'), el('strong', {}, money(subtotal()))),
    el('div', { class: 'd-row' }, el('span', {}, 'HST 13%'), el('strong', {}, money(tax()))),
    el('div', { class: 'd-row total' }, el('span', {}, 'Total'), el('strong', {}, money(bill()))));
  const tip = el('input', { type: 'number', step: '0.01', min: '0', placeholder: '0.00' });
  const amount = el('input', { type: 'number', step: '0.01', min: '0', value: '0.00' });
  const gc = giftCardPart(bill, () => refresh());
  const refresh = () => { drawTotals(); amount.value = Math.max(0, bill() - gc.used() + Number(tip.value || 0)).toFixed(2); };
  tip.addEventListener('input', refresh);
  const rows = products.map((x) => {
    const n = el('strong', { class: 'sell-qty' }, '0');
    const priceIn = el('input', { type: 'number', step: '0.01', min: '0', value: Number(x.base_price).toFixed(2), class: 'sell-price' });
    const why = el('input', { placeholder: 'Why a different price? (e.g. open bottle)', hidden: true });
    const step = (d) => { qty.set(x.id, Math.max(0, Math.min(20, qty.get(x.id) + d))); n.textContent = String(qty.get(x.id)); refresh(); };
    priceIn.addEventListener('input', () => {
      priceOf.set(x.id, Math.max(0, Number(priceIn.value || 0)));
      why.hidden = Math.abs(priceOf.get(x.id) - Number(x.base_price)) < 0.005; refresh(); });
    why.addEventListener('input', () => reasonOf.set(x.id, why.value));
    return el('div', { class: 'sell-row' },
      el('div', { class: 'sell-line' }, el('span', { class: 'sell-name' }, short(x)), priceIn,
        el('button', { class: 'chip', 'aria-label': 'One less', onclick: () => step(-1) }, '−'), n,
        el('button', { class: 'chip', 'aria-label': 'One more', onclick: () => step(1) }, '+')), why);
  });
  const seg = el('div', { class: 'seg' }, ...PAY_METHODS.map(([v, t]) =>
    el('button', { 'data-v': v, class: v === method ? 'on' : '', onclick: (e) => { method = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
  const note = el('input', { placeholder: 'Note (optional)' });
  const go = el('button', { class: 'primary', onclick: record }, 'Record sale');
  refresh();
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, '🛍️ Sell a product'), closeBtn()),
    el('p', { class: 'muted' }, 'For take-home products bought without a grooming visit. Selling during a visit? Use Cash out on the visit instead.'),
    whoBox,
    el('section', { class: 'd-box' }, el('h3', {}, 'What'),
      products.length ? el('div', {}, ...rows) : el('p', { class: 'line' }, 'No take-home products are on the menu.'), totals),
    el('section', { class: 'd-box' }, el('h3', {}, 'Payment'),
      el('p', { class: 'line' }, 'Take the payment on the TD terminal first, then record it here.'),
      gc.node,
      el('label', { class: 'mini-label' }, 'Tip (optional)', tip),
      el('label', { class: 'mini-label' }, 'Amount paid, tip included (not counting the gift card)', amount),
      el('p', { class: 'mini-label' }, 'How'), seg, note),
    msg, go));

  async function record() {
    msg.textContent = '';
    const items = products.filter((x) => qty.get(x.id) > 0).map((x) => {
      const it = { service_id: x.id, qty: qty.get(x.id) };
      if (Math.abs(priceOf.get(x.id) - Number(x.base_price)) >= 0.005) { it.price = priceOf.get(x.id); it.reason = (reasonOf.get(x.id) || '').trim(); }
      return it;
    });
    if (!items.length) { msg.textContent = 'Tap + on at least one product.'; return; }
    if (items.some((i) => 'price' in i && !i.reason)) { msg.textContent = 'Say why the price is different from the menu.'; return; }
    const gcProblem = gc.problem();
    if (gcProblem) { msg.textContent = gcProblem; return; }
    if (Number(amount.value) + gc.used() < bill() - 0.004) { msg.textContent = 'A product sale is paid in full: the total is ' + money(bill()) + '.'; return; }
    const pay = { amount: Number(amount.value), method, note: note.value || null };
    if (tip.value !== '') pay.tip = Number(tip.value);
    // A tip bigger than what was paid over the total asks first; staff can always say yes (Ellice, Dec 18).
    if (pay.tip > 0 && pay.tip > pay.amount + gc.used() - bill() + 0.004) {
      if (!await ask('The tip (' + money(pay.tip) + ') is more than what was paid over the total (' + money(bill()) + ').\n\nOK = save the tip as typed. Cancel = fix the amount paid.')) return;
      pay.tip_ok = true;
    }
    const pays = [gc.payment(), pay.amount > 0 || !gc.used() ? pay : null].filter(Boolean);
    go.disabled = true;
    const { data: saleId, error } = await db.rpc('staff_sell', { p_client: who?.id || null, p_walk_in: who ? null : walkName.value || null,
      p_items: items, p_payments: pays, p_note: null });
    if (error) { msg.textContent = 'Not recorded: ' + (error.hint || error.message); go.disabled = false; return; }
    const what = items.map((i) => i.qty + ' × ' + short(products.find((x) => x.id === i.service_id))).join(', ');
    box.replaceChildren(el('div', { class: 'detail-card' },
      el('div', { class: 'c-title' }, el('h2', {}, '✅ Sale recorded'), closeBtn()),
      el('p', {}, what + ' · ' + pays.map((x) => money(x.amount) + ' ' + (x.method === 'gift_card' ? 'gift card ' + x.gift_card : METHOD_WORD[x.method] || x.method)).join(' + ')),
      el('p', { class: 'line' }, (who ? who.name : (walkName.value.trim() || 'Walk-in')) + '. It shows in Reports under Products and Payments.'),
      el('button', { class: 'secondary', onclick: () => openSell(null) }, 'Sell something else'),
      el('button', { class: 'link', onclick: async (e) => {
        if (!await ask('Undo this sale? Only today\'s sales can be undone.')) return;
        e.target.disabled = true;
        const r = await db.rpc('staff_undo_sale', { p_sale: saleId });
        if (r.error) { toast('Could not undo: ' + (r.error.hint || r.error.message)); e.target.disabled = false; return; }
        toast('Sale undone.'); closeDetail(); } }, 'Undo this sale (mistake)')));
    toast('Sale recorded.');
  }
}
// ---------- moving through dates (Dec 18) ----------
// Swipe the calendar left/right (Day and List: a day; Week: a week; Month: a month), the ‹ › arrows,
// ← / → and T on a computer keyboard, or a sideways two-finger swipe on a laptop touchpad.
// Never while something sits on top of the calendar (a visit pop-up, a page, a sheet, booking, personal time).
function navLabels() {
  const unit = view === 'month' ? 'month' : view === 'week' ? 'week' : 'day';
  $('prev').setAttribute('aria-label', 'Previous ' + unit);
  $('next').setAttribute('aria-label', 'Next ' + unit);
  const t = todayInToronto();
  const onToday = view === 'month' ? day.slice(0, 7) === t.slice(0, 7) : view === 'week' ? mondayOf(day) === mondayOf(t) : day === t;
  $('go-today').hidden = onToday;
  document.body.classList.toggle('off-today', !onToday);
}
function calCovered() {
  return document.body.classList.contains('detail-open') || document.body.classList.contains('page-open')
    || !!document.querySelector('.sheet-back') || !$('urgent-overlay').hidden
    || !$('booking').hidden || !$('personal').hidden || $('day').hidden;
}
// A quick slide so you can see the calendar moved (dir 1 = later, -1 = earlier, 0 = back to today).
function slideCal(dir) {
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  for (const id of ['timeline', 'list', 'week', 'month', 'empty', 'closed-day']) {
    const box = $(id);
    box.classList.remove('slide-next', 'slide-prev', 'slide-fade');
    void box.offsetWidth;   // restart the animation
    box.classList.add(dir > 0 ? 'slide-next' : dir < 0 ? 'slide-prev' : 'slide-fade');
  }
}
{
  let sx = 0, sy = 0, st = 0, track = false;
  const area = $('day');
  // Anywhere on the calendar page (including the empty space under a short week) except the controls and tabs.
  const NOT_HERE = '.staff-tabs, #fab, .cal-seg, #booking, #personal, input, select, textarea';
  const inZone = (t) => !!(t.closest && !t.closest(NOT_HERE));
  area.addEventListener('touchstart', (e) => {
    track = e.touches.length === 1 && inZone(e.target);
    if (!track) return;
    const t = e.touches[0]; sx = t.clientX; sy = t.clientY; st = Date.now();
  }, { passive: true });
  area.addEventListener('touchmove', (e) => {
    if (!track) return;
    if (e.touches.length > 1) { track = false; return; }   // pinch-zoom is not a swipe
    // Clearly sideways: keep it ours, so the browser doesn't turn it into "go back a page".
    // Up/down moves are never stopped, so scrolling and pull-to-refresh work as before.
    const t = e.touches[0], dx = t.clientX - sx, dy = t.clientY - sy;
    if (!dragging && e.cancelable && Math.abs(dx) > 12 && Math.abs(dx) > 1.8 * Math.abs(dy)) e.preventDefault();
  }, { passive: false });
  area.addEventListener('touchend', (e) => {
    if (!track) return;
    track = false;
    if (calCovered()) return;
    if (dragging || Date.now() - dragEnded < 600) return;   // dragging a visit to move it is not a swipe
    const t = e.changedTouches[0], dx = t.clientX - sx, dy = t.clientY - sy;
    // Clearly sideways: at least 60 px, and far more sideways than up/down (so scrolling and pull-to-refresh stay as they are).
    if (Date.now() - st < 800 && Math.abs(dx) >= 60 && Math.abs(dx) > 1.8 * Math.abs(dy)) $(dx < 0 ? 'next' : 'prev').click();
  }, { passive: true });
  area.addEventListener('touchcancel', () => { track = false; }, { passive: true });

  // Laptop touchpad: one sideways two-finger swipe = one step (the rest of that swipe's glide is ignored).
  let acc = 0, quietTimer = 0, spent = false;
  area.addEventListener('wheel', (e) => {
    if (e.ctrlKey || Math.abs(e.deltaX) <= Math.abs(e.deltaY) || calCovered() || !inZone(e.target)) return;
    clearTimeout(quietTimer);
    quietTimer = setTimeout(() => { acc = 0; spent = false; }, 250);
    if (spent) return;
    acc += e.deltaX;
    if (Math.abs(acc) >= 90) { spent = true; $(acc > 0 ? 'next' : 'prev').click(); }
  }, { passive: true });
}
// Computer keyboard: ← previous, → next, T today (not while typing or with something open).
document.addEventListener('keydown', (e) => {
  if (e.altKey || e.ctrlKey || e.metaKey || calCovered()) return;
  if (e.target.closest && e.target.closest('input, select, textarea, [contenteditable]')) return;
  if (e.key === 'ArrowLeft') { e.preventDefault(); $('prev').click(); }
  else if (e.key === 'ArrowRight') { e.preventDefault(); $('next').click(); }
  else if ((e.key === 't' || e.key === 'T') && !$('go-today').hidden) $('go-today').click();
});
$('view-timeline').addEventListener('click', () => { view = 'timeline'; remember('view', view); remember('dayView', view); load(); });
$('view-month').addEventListener('click', () => { view = 'month'; remember('view', view); load(); });
$('view-week').addEventListener('click', () => { view = 'week'; remember('view', view); load(); });

// ---------- month ----------
// Names on every day, like DaySmart (Ellice's pick, Jan 1): one small block per visit, personal appointment or time off.
// Tap a day for the full list with times. Days of the weeks just before and after the month show faded.
let monthShown = '';
async function drawMonth() {
  const token = loadToken;
  const first = day.slice(0, 8) + '01';
  const next = addMonths(first, 1);
  const start = addDays(first, -new Date(first + 'T12:00:00Z').getUTCDay());                 // the Sunday on or before the 1st
  const last = addDays(next, -1);
  const end = addDays(last, 7 - new Date(last + 'T12:00:00Z').getUTCDay());                  // the day after the last Saturday
  const from = torontoMidnight(start).toISOString(), to = torontoMidnight(end).toISOString();
  const box = $('month');
  const key = first + (showMine ? 'mine' : 'all');
  if (monthShown !== key) box.replaceChildren(el('p', { class: 'muted' }, 'Loading the month...'));
  const [ap, off] = await Promise.all([
    db.from('appointments').select(`id, client_id, starts_at, ends_at, status, notes, clients ( first_name, last_name ),
        appointment_items ( description, pet_id, services ( category ), pets ( name, species, birth_date ) ), appointment_staff ( staff_id, staff ( display_name ) )`)
      .gte('starts_at', from).lt('starts_at', to).in('status', ['booked', 'done']).order('starts_at'),
    db.from('time_off').select('staff_id, starts_at, ends_at, reason, staff ( display_name )').lt('starts_at', to).gt('ends_at', from).order('starts_at'),
  ]);
  if (token !== loadToken) return;   // swiped on to another month while this one loaded
  if (ap.error) { monthShown = ''; box.replaceChildren(el('p', { class: 'error' }, 'Could not load the month: ' + ap.error.message)); return; }
  await markNews(ap.data, from);
  if (token !== loadToken) return;
  const byDay = {};   // date -> [{ at, kind, text, who, a | t }]
  const put = (d, x) => (byDay[d] ??= []).push(x);
  const people = Object.keys(workDays || {}).filter((n) => !showMine || n === me.display_name);
  const offAll = {};  // date -> name -> why they are off all day
  for (const t of off.data || []) {
    if (showMine && t.staff_id !== me.id) continue;
    const name = t.staff?.display_name || 'Groomer';
    const why = (t.reason || '').replace(/\s*\(from DaySmart\)/i, '').replace(/^(holiday|closed):\s*/i, '').trim();
    for (let d = dayOf(t.starts_at); d <= dayOf(new Date(new Date(t.ends_at) - 1)) && d < end; d = addDays(d, 1)) {
      if (d < start) continue;
      if (minutesBetween(t.starts_at, t.ends_at) >= 480) (offAll[d] ??= {})[name] ??= /^(not working|time block|closed)?$/i.test(why) ? 'Off' : why;
      else put(d, { at: t.starts_at, kind: blockKind(t), text: why || KINDS[blockKind(t)].label, who: [name], t });
    }
  }
  for (const a of ap.data) {
    if (showMine && !a.appointment_staff.some((s) => s.staff_id === me.id)) continue;
    const personal = personalClientIds.has(a.client_id);
    put(dayOf(a.starts_at), { at: a.starts_at, kind: kindOf(a), a, personal, text: personal ? personalTitle(a) : clientName(a) || 'Visit',
      who: a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean) });
  }
  const whoClass = (who) => (showMine || !who.length ? '' : who.length > 1 ? ' both' : who[0] === 'Shauntra' ? ' s' : ' e');
  const today = todayInToronto();
  const cells = [];
  for (let d = start; d < end; d = addDays(d, 1)) {
    const wd = new Date(d + 'T12:00:00Z').getUTCDay();
    const list = (byDay[d] || []).sort((x, y) => new Date(x.at) - new Date(y.at));
    const offHere = { ...(offAll[d] || {}) };
    for (const n of people) if (!workDays[n].has(wd) && !list.some((x) => x.who.includes(n))) offHere[n] ??= 'Off';
    const offNames = Object.keys(offHere).sort().reverse();   // Shauntra, then Ellice
    const allOff = people.length > 0 && people.every((n) => offHere[n]);
    const same = allOff && new Set(offNames.map((n) => offHere[n])).size === 1;
    const offs = same ? [{ text: offHere[offNames[0]], who: [] }]
      : offNames.map((n) => ({ text: (showMine || offHere[n] !== 'Off' ? '' : n[0] + ' ') + (offHere[n] === 'Off' && !showMine ? 'off' : offHere[n]), who: [n] }));
    cells.push(el('button', {
      class: 'mv-cell' + (d.slice(0, 7) !== first.slice(0, 7) ? ' out' : '') + (d === today ? ' today' : '') + (allOff ? ' shut' : ''), 'data-day': d,
      onclick: () => openMonthDay(d, list, offNames.map((n) => ({ name: n, why: offHere[n] }))),
    },
      el('span', { class: 'mv-n' }, String(Number(d.slice(8)))),
      ...offs.map((o) => el('span', { class: 'mv-ev k-block' + whoClass(o.who) }, o.text)),
      ...list.map((x) => el('span', { class: 'mv-ev k-' + x.kind + whoClass(x.who) },
        x.a && newsOf(x.a) ? el('b', { class: 'mv-new', title: newsWord(newsOf(x.a)) }, '★') : null, (x.a?.status === 'done' ? '✓ ' : '') + x.text))));
  }
  monthShown = key;
  const keyBit = (k, t) => el('span', {}, el('i', { class: 'k-' + k }), t);
  box.replaceChildren(
    el('div', { class: 'mv-head' }, ...['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((w) => el('span', {}, w))),
    el('div', { class: 'mv-grid' }, ...cells),
    el('div', { class: 'mv-key' }, keyBit('dog', 'Dog'), keyBit('feline', 'Cat'), keyBit('nails', 'Nails'), keyBit('strip', 'Hand strip'), keyBit('shedding', 'Shedding'),
      keyBit('personal', 'Personal'), keyBit('closed', 'Finished'), keyBit('block', 'Off or blocked'), el('span', {}, el('b', { class: 'mv-new' }, '★'), 'First visit or new pet')));
}
// One row for a visit or personal appointment: when, who, what. Used by the month's day list, the staff cards and search.
function agendaRow(x, { date = false, tags = true, sub = null } = {}, go) {
  const { a, t } = x;
  const news = a && newsOf(a);
  const pets = a ? [...new Set(a.appointment_items.map((i) => i.pets?.name).filter(Boolean))].join(', ') : '';
  const line = sub || (x.personal || t ? (x.kind === 'block' ? 'Time block' : a ? personalLine(a) : 'Personal') : [pets, [...new Set(a.appointment_items.map((i) => i.description))].join(' + ')].filter(Boolean).join(' · '));
  return el(a ? 'button' : 'div', { class: 'ag-row k-' + x.kind, ...(a ? { onclick: () => go(a.id) } : {}) },
    el('span', { class: 'ag-when' }, date ? el('span', {}, shortDayFmt.format(new Date(x.at))) : null, el('span', {}, timeFmt.format(new Date(x.at)))),
    el('span', { class: 'ag-what' }, el('strong', {}, x.text), el('small', {}, line), x.more ? el('small', { class: 'ag-more' }, x.more) : null, news ? newsLine(news, 'chip-size') : null),
    tags ? el('span', { class: 'who-tags' }, ...x.who.map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n))) : x.add ? el('span', { class: 'who-tag add-who' }, 'Add who') : null);
}
function openMonthDay(d, list, offs) {
  let close = () => {};
  close = sheet(dateFmt.format(torontoMidnight(d).getTime() + 12 * 3600000),
    ...offs.map((o) => el('p', { class: 'line' }, o.name + ': ' + (o.why === 'Off' ? 'off' : 'off, ' + o.why))),
    ...(list.length ? list.map((x) => agendaRow(x, {}, (id) => { close(); openSheet(id); })) : [el('p', { class: 'muted' }, 'Nothing booked.')]),
    el('button', { class: 'primary', onclick: () => { close(); day = d; view = saved('dayView', 'timeline'); remember('view', view); load(); } }, 'Open this day'));
}
function hourOf(iso) {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hour12: false }).formatToParts(new Date(iso));
  const h = Number(parts.find((p) => p.type === 'hour').value), m = Number(parts.find((p) => p.type === 'minute').value);
  return h + m / 60;
}
// Nail trims sit in Ellice's own column (Dec 11: the separate "Nail T" lane was only a DaySmart work-around).
// Every block says who and what: pet, client and service. New people get the yellow line on top;
// half-hour blocks only fit two lines, so they get a small tag beside the pet's name instead.
function blockLines(a, h, pets) {
  const at = timeFmt.format(new Date(a.starts_at)).replace(/\s?[ap]\.m\./i, '');
  const first = (words, tag) => el('span', { class: 'tl-1' }, el('strong', {}, at + ' ' + words), tag || null);
  if (personalClientIds.has(a.client_id)) return [first(personalTitle(a)), el('span', {}, personalLine(a))];
  const news = newsOf(a), who = clientName(a), what = a.appointment_items.map((i) => i.description).join(' + ');
  if (h < 40) return [first(pets, news ? el('span', { class: 'news-tag' }, news.client ? '1ST' : 'NEW') : null), el('span', { class: 'tl-two' }, who + ' · ' + what)];
  if (news && h < 50) return [newsLine(news), first(pets), el('span', { class: 'tl-two' }, who + ' · ' + what)];
  return [news ? newsLine(news) : null, first(pets), el('span', { class: 'tl-who' }, who), el('span', {}, what)];
}
function drawTimeline(rows) {
  const box = $('timeline');
  const people = [];
  // Everyone: both groomers always get a column (Shauntra first), even on a quiet day. Mine: just me.
  if (!showMine) for (const m of teamList) if (!people.includes(m.display_name)) people.push(m.display_name);
  for (const a of rows) for (const s of a.appointment_staff) {
    const name = s.staff?.display_name || 'Groomer';
    if (!people.includes(name)) people.push(name);
  }
  for (const t of personalToday) {
    const name = t.staff?.display_name || 'Groomer';
    if (!people.includes(name)) people.push(name);
  }
  if (!people.length) people.push(me.display_name);
  const laneOf = (a, name) => name;
  const order = (n) => (n === 'Shauntra' ? 0 : n === 'Ellice' ? 1 : 3);
  people.sort((x, y) => order(x) - order(y) || x.localeCompare(y));
  const height = (VIEW_END - VIEW_START) * PX_PER_HOUR;
  const yOf = (h) => (h - VIEW_START) * PX_PER_HOUR;
  const grid = 'grid-template-columns: 52px repeat(' + people.length + ', minmax(0, 1fr))';
  const hours = el('div', { class: 'tl-hours', style: 'height:' + height + 'px' });
  for (let h = VIEW_START; h <= VIEW_END; h++) {
    hours.append(el('span', { class: h < OPEN_HOUR || h > CLOSE_HOUR ? 'off' : '', style: 'top:' + yOf(h) + 'px' }, (h % 12 || 12) + (h < 12 ? ' AM' : ' PM')));
  }
  const dragBlocks = [];
  const cols = people.map((name) => {
    const col = el('div', { class: 'tl-col', 'data-name': name, style: 'height:' + height + 'px' });
    // Shaded = outside available hours (still usable when we choose to book there).
    if (OPEN_HOUR > VIEW_START) col.append(el('div', { class: 'tl-closed', style: 'top:0;height:' + yOf(OPEN_HOUR) + 'px' }));
    if (VIEW_END > CLOSE_HOUR) col.append(el('div', { class: 'tl-closed', style: 'top:' + yOf(CLOSE_HOUR) + 'px;height:' + (height - yOf(CLOSE_HOUR)) + 'px' }));
    for (let h = VIEW_START; h < VIEW_END; h++) col.append(el('div', { class: 'tl-line', style: 'top:' + yOf(h) + 'px' }));
    // Visits that overlap sit side by side (like DaySmart), not on top of each other.
    const here = rows.filter((a) => a.appointment_staff.some((s) => laneOf(a, s.staff?.display_name || 'Groomer') === name));
    const side = new Map(); const ends = [];
    for (const a of here) {
      let i = ends.findIndex((e) => e <= new Date(a.starts_at));
      if (i < 0) { i = ends.length; ends.push(0); }
      ends[i] = new Date(a.ends_at); side.set(a.id, i);
    }
    const across = (a) => Math.max(1, ...here.filter((b) => new Date(b.starts_at) < new Date(a.ends_at) && new Date(b.ends_at) > new Date(a.starts_at)).map((b) => side.get(b.id) + 1));
    for (const a of rows) {
      const mine = a.appointment_staff.find((s) => laneOf(a, s.staff?.display_name || 'Groomer') === name);
      if (!mine) continue;
      const top = Math.max(0, yOf(hourOf(a.starts_at)));
      const h = Math.max(22, (hourOf(a.ends_at) - hourOf(a.starts_at)) * PX_PER_HOUR - 2);
      const state = mine.actual_end ? ' done' : mine.actual_start ? ' running' : '';
      const pets = [...new Set(a.appointment_items.map((i) => petLabel(i.pets)))].filter(Boolean).join(', ');
      const blockEl = el('button', {
        class: 'tl-block k-' + kindOf(a) + (h < 40 ? ' short' : h < 60 ? ' snug' : '') + state + (a.id === justBooked ? ' new' : ''), 'data-appt': a.id,
        style: 'top:' + top + 'px;height:' + h + 'px' + (across(a) > 1
          ? ';left:calc(' + (100 * side.get(a.id) / across(a)) + '% + 2px);right:auto;width:calc(' + (100 / across(a)) + '% - 4px)' : ''),
        onclick: () => { if (Date.now() - dragEnded > 500) openSheet(a.id); },
      }, ...blockLines(a, h, pets));
      col.append(blockEl); dragBlocks.push([blockEl, a]);
    }
    for (const t of personalToday.filter((x) => (x.staff?.display_name || 'Groomer') === name)) {
      const top = Math.max(0, yOf(hourOf(t.starts_at)));
      const h = Math.max(22, (hourOf(t.ends_at) - hourOf(t.starts_at)) * PX_PER_HOUR - 2);
      col.append(el('div', { class: 'tl-block personal k-' + blockKind(t), style: 'top:' + top + 'px;height:' + h + 'px' },
        el('strong', {}, timeFmt.format(new Date(t.starts_at)) + ' ' + KINDS[blockKind(t)].label), el('span', {}, t.reason || '')));
    }
    return col;
  });
  // The "now" line across every column (today only); the grid scrolls to it when the day first opens.
  const nowH = hourOf(new Date().toISOString());
  const showNow = day === todayInToronto() && nowH >= VIEW_START && nowH <= VIEW_END;
  const nowTop = yOf(nowH);
  const body = el('div', { class: 'tl-body', style: grid }, hours, ...cols,
    showNow ? el('div', { class: 'tl-now', style: 'top:' + nowTop + 'px', 'aria-label': 'Now' }, el('span', {}, timeFmt.format(new Date()).replace(/\s?[ap]\.m\./i, ''))) : null);
  const scroller = el('div', { class: 'tl-scroll' }, body);
  for (const [b, a] of dragBlocks) makeDraggable(b, a, scroller);
  const keepTop = box.querySelector('.tl-scroll')?.scrollTop;
  box.replaceChildren(
    el('div', { class: 'tl-head', style: grid }, el('span'), ...people.map((n) => el('span', { class: n === 'Shauntra' ? 'shauntra' : n === 'Ellice' ? 'ellice' : '' }, n))),
    scroller);
  // First time this day is drawn: jump to now (today), else to the first visit, else to opening (9 AM);
  // the 1-minute refresh keeps your place. Scroll up for the early hours.
  if (gridScrolledFor !== day) {
    gridScrolledFor = day;
    const firstTop = rows.length ? Math.min(yOf(OPEN_HOUR), ...rows.map((a) => yOf(hourOf(a.starts_at)))) : yOf(OPEN_HOUR);
    scroller.scrollTop = Math.max(0, (showNow ? nowTop : firstTop) - PX_PER_HOUR * 0.5);
  } else if (keepTop != null) scroller.scrollTop = keepTop;
}
let gridScrolledFor = null;

// ---------- week (Dec 17): one slim row per day, Monday to Sunday; tap a day to open it ----------
async function drawWeekView() {
  const mon = mondayOf(day);
  const end = addDays(mon, 7);
  const md = (d) => shortDayFmt.format(torontoMidnight(d).getTime() + 12 * 3600000).replace(/^\w+,\s*/, '');
  // Phones: "Dec 14 – 20" so the date still fits beside Today and the arrows.
  $('date-label').textContent = narrow.matches ? md(mon) + ' – ' + (mon.slice(5, 7) === addDays(mon, 6).slice(5, 7) ? addDays(mon, 6).slice(8).replace(/^0/, '') : md(addDays(mon, 6)))
    : 'Week of ' + md(mon);
  const box = $('week');
  box.replaceChildren(el('p', { class: 'muted' }, 'Loading the week...'));
  const from = torontoMidnight(mon).toISOString(), to = torontoMidnight(end).toISOString();
  const { data, error } = await db.from('appointments').select('client_id, starts_at, ends_at, status, arrived_at, appointment_items ( pet_id ), appointment_staff ( staff_id, staff ( display_name ) )')
    .gte('starts_at', from).lt('starts_at', to).in('status', ['booked', 'done']).order('starts_at');
  if (end !== addDays(mondayOf(day), 7)) return;   // swiped on to another week while this one loaded
  if (error) { box.replaceChildren(el('p', { class: 'error' }, 'Could not load the week: ' + error.message)); return; }
  const rows = notPersonal(data || []);
  const dayKey = (iso) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(iso));
  const names = (showMine ? [me.display_name] : teamList.map((m) => m.display_name)).slice().sort((x, y) => (x === 'Shauntra' ? -1 : y === 'Shauntra' ? 1 : x.localeCompare(y)));
  const today = todayInToronto();
  const days = [];
  for (let d = mon; d < end; d = addDays(d, 1)) {
    const here = rows.filter((a) => dayKey(a.starts_at) === d);
    const per = names.map((n) => {
      const mine = here.filter((a) => a.appointment_staff.some((s) => (s.staff?.display_name || '') === n));
      const off = workDays && workDays[n] && !workDays[n].has(new Date(d + 'T12:00:00Z').getUTCDay()) && !mine.length;
      return el('span', { class: 'wk-who ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') },
        el('b', {}, showMine ? '' : n),
        off ? ' off' : mine.length ? ' ' + mine.length + (mine.length === 1 ? ' visit' : ' visits') + ' · from ' + timeFmt.format(new Date(mine[0].starts_at)) : ' free');
    });
    const flag = d >= today ? el('span', { class: 'wk-rabies', hidden: true }) : null;
    if (flag) weekRabies(here.filter((a) => a.status === 'booked' && !a.arrived_at && (!showMine || a.appointment_staff.some((s) => s.staff_id === me.id))), d, flag);
    days.push(el('button', { class: 'wk-day' + (d === today ? ' today' : '') + (d < today ? ' past' : ''),
      onclick: () => { day = d; view = saved('dayView', 'timeline'); remember('view', view); load(); } },
      el('span', { class: 'wk-date' }, shortDayFmt.format(torontoMidnight(d).getTime() + 12 * 3600000)),
      el('span', { class: 'wk-people' }, ...per, flag)));
  }
  box.replaceChildren(...days, el('p', { class: 'line' }, 'Tap a day to open it.'));
}

// Week (Dec 18, SH-8): "💉 N to verify" on a day with visits whose rabies isn't confirmed for that day.
async function weekRabies(visits, d, flag) {
  const ids = visits.flatMap((a) => (a.appointment_items || []).map((i) => i.pet_id)).filter(Boolean);
  if (!ids.length) return;
  const m = await rabiesStates(ids, d);
  const n = visits.filter((a) => (a.appointment_items || []).some((i) => m[i.pet_id] && !RABIES_OK.includes(m[i.pet_id].state))).length;
  if (n) { flag.textContent = '💉 ' + n + (n === 1 ? ' visit' : ' visits') + ': rabies to confirm'; flag.hidden = false; }
}

// ---------- personal time ----------
let personalWho = null;
$('new-personal').addEventListener('click', async () => {
  $('personal').hidden = false; $('personal-msg').textContent = '';
  $('personal-day').textContent = $('date-label').textContent;
  const { data } = await db.from('staff').select('id, display_name').eq('active', true).order('display_name');
  personalWho = me.id;
  $('personal-who').replaceChildren(...(data || []).map((s) => el('button', { 'data-v': s.id, class: s.id === me.id ? 'on' : '' }, s.display_name)));
  await loadWhoSee();
  $('personal-see').replaceChildren(...activeProviders().map((p) => el('button', { type: 'button', onclick: () => { $('personal-reason').value = p.name; $('personal-reason').focus(); } }, p.name)));
});
segment('personal-who', (v) => { personalWho = v; });
$('close-personal').addEventListener('click', () => { $('personal').hidden = true; });
$('personal-save').addEventListener('click', async () => {
  const from = $('personal-from').value, to = $('personal-to').value;
  if (!from || !to || to <= from) { $('personal-msg').textContent = 'The end time has to be after the start time.'; return; }
  const at = (hhmm) => new Date(torontoMidnight(day).getTime() + (Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3, 5))) * 60000).toISOString();
  // Fable round 3 (Dec 20): personal time over booked visits never goes in quietly. Staff see who is booked first;
  // those visits stay booked until someone moves or cancels them (each move or cancel texts the client as usual).
  const { data: clash } = await db.from('appointments')
    .select('starts_at, clients ( first_name, last_name ), appointment_items ( pets ( name ) ), appointment_staff!inner ( staff_id )')
    .eq('appointment_staff.staff_id', personalWho).in('status', ['booked', 'requested'])
    .lt('starts_at', at(to)).gt('ends_at', at(from)).order('starts_at');
  if (clash && clash.length) {
    const t = (d) => new Date(d).toLocaleTimeString('en-CA', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });
    const who = clash.map((v) => t(v.starts_at) + ' ' + [v.clients?.first_name, v.clients?.last_name].filter(Boolean).join(' ')
      + ' (' + [...new Set((v.appointment_items || []).map((i) => i.pets?.name).filter(Boolean))].join(' & ') + ')').join(' · ');
    if (!await ask('This time covers ' + clash.length + ' booked visit' + (clash.length === 1 ? '' : 's') + '\n\n' + who
      + '. Those clients have not been told. Save the personal time anyway? The visits stay booked until you move or cancel them (that texts the client).')) return;
  }
  const { error } = await db.from('time_off').insert({ staff_id: personalWho, starts_at: at(from), ends_at: at(to), reason: $('personal-reason').value.trim() || null });
  if (error) { $('personal-msg').textContent = error.message; return; }
  $('personal').hidden = true; $('personal-reason').value = '';
  load();
});

// ---------- answering client requests ----------
const CALL_NOTE = /^(Missed call: |Voicemail: |📞 |🚨 Priority request )/;   // automatic notes that get a Call back button
const KIND_LABEL = { appointment: 'Appointment request', cancel: 'Cancelled online', intake: 'New client', callback: 'Call back', lost_link: 'Lost link', feedback: 'Feedback', other: 'Other' };
async function countRequests() {
  const { count } = await db.from('requests').select('id', { count: 'exact', head: true }).eq('done', false);
  // Client requests are Ellice's (she does the booking). They show in More › Notifications.
  needs.requests = isLead() ? count || 0 : 0;
  drawNeeds();
}
function openRequests() {
  openPage('more'); showMore('notifs');
  $('requests').hidden = false; loadRequests(); $('requests').scrollIntoView({ behavior: 'smooth' });
}
$('close-requests').addEventListener('click', () => { $('requests').hidden = true; });

// ⚙ Settings (Ellice only, Dec 11): the shop-wide switches that used to hide inside Requests.
async function showSettings() {
  const box = $('lead-settings');
  // Shauntra sees and can change these too (Ellice, Dec 18: never lock Shauntra out). The look-only reviewer does not.
  if (!me || me.role === 'reviewer') { box.replaceChildren(); return; }
  box.replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  const [modeBox, satBox, closedBox, yearBox, rabiesBox, acctBox, hstBox] = await Promise.all([bookingModeControl(), openSaturdaysControl(), closedDaysControl(), yearDraftControl(), rabiesStopControl(), accountantControl(), hstControl()]);
  box.replaceChildren(
    el('section', { class: 'd-box' }, modeBox),
    el('section', { class: 'd-box' }, satBox),
    el('section', { class: 'd-box' }, closedBox),
    el('section', { class: 'd-box' }, yearBox),
    el('section', { class: 'd-box' }, rabiesBox),
    el('section', { class: 'd-box' }, acctBox),
    el('section', { class: 'd-box' }, hstBox),
    el('p', { class: 'line' }, 'Texting on/off and test mode are at the top of Texts.'));
}
// Accountant login (SH-30): type her email (she signs in with an emailed code, no password), remove it, names on/off.
async function accountantControl() {
  const wrap = el('div', {});
  const draw = (st, msg) => {
    const names = st?.names !== false;
    const seg = el('div', { class: 'seg' }, ...[[true, 'Client and pet names'], [false, 'Reference numbers only']].map(([v, t]) => el('button', { class: v === names ? 'on' : '', onclick: async () => {
      const { error } = await db.from('app_settings').upsert({ key: 'accountant_sees_names', value: v });
      if (error) { toast(error.message); return; }
      draw({ ...st, names: v });
    } }, t)));
    const email = el('input', { type: 'email', placeholder: 'Her accounting email', autocomplete: 'off' });
    const pets = el('input', { type: 'email', placeholder: 'Email on her client file', autocomplete: 'off' });
    const setClient = async (v) => {
      const r = await db.rpc('staff_set_accountant_client', { p_email: v });
      draw(r.data || st, r.error ? 'Not saved: ' + (r.error.hint || r.error.message) : null);
    };
    const link = location.host;
    const note = el('p', { class: 'line' + (msg ? ' error' : '') }, msg || (st?.email
      ? 'Linked. She signs in at ' + link + '/accounting/ with this email. It opens Reports only, and she can\'t change anything there. Never shown to her: other clients\' phone numbers, emails, addresses or notes.'
      : st?.waiting
        ? 'Waiting for her first sign-in. Send her: "Sign in at ' + link + '/accounting/ with this email. We\'ll email you a code, no password."'
        : 'Type the email she wants to use for accounting and tap Save. It can be different from the one on her client file.'));
    const who = st?.email || st?.waiting;
    wrap.replaceChildren(el('p', { class: 'mini-label' }, 'Accountant login (look only)'),
      who
        ? el('div', { class: 'd-row' }, el('span', {}, who + (st?.email ? ' · linked' : ' · waiting')), el('button', { class: 'link', onclick: async () => {
            if (!await ask('Remove the accountant login? She won\'t be able to open Reports until you link it again.')) return;
            const r = await db.rpc('staff_remove_accountant');
            draw(r.data || st, r.error ? 'Not removed: ' + (r.error.hint || r.error.message) : null);
          } }, 'Remove'))
        : el('div', { class: 'acct-link' }, email, el('button', { class: 'secondary', onclick: async () => {
            if (!email.value.trim()) return;
            const r = await db.rpc('staff_set_accountant', { p_email: email.value.trim() });
            draw(r.data || st, r.error ? 'Not saved: ' + (r.error.hint || r.error.message) : null);
          } }, 'Save')),
      note,
      el('p', { class: 'mini-label' }, 'Is she a client too?'),
      st?.client
        ? el('div', { class: 'd-row' }, el('span', {}, st.client + ' sees the Accounting icon on her own Home'), el('button', { class: 'link', onclick: () => setClient('') }, 'Remove'))
        : el('div', { class: 'acct-link' }, pets, el('button', { class: 'secondary', onclick: () => { if (pets.value.trim()) setClient(pets.value.trim()); } }, 'Show her the icon')),
      el('p', { class: 'mini-label' }, 'On her reports, clients show as'), seg);
  };
  const { data, error } = await db.rpc('staff_accountant');
  draw(data, error ? 'Could not read the accountant login: ' + error.message : null);
  return wrap;
}
// Online booking setting: approve each one, instant for pets seen in the last 12 weeks, or instant for all.
async function bookingModeControl() {
  const { data } = await db.from('app_settings').select('value').eq('key', 'client_booking').maybeSingle();
  let mode = data?.value || 'approve';
  const opts = [['approve', 'I approve each one'], ['instant_on_plan', 'Instant for pets on schedule'], ['instant', 'Instant for everyone']];
  const seg = el('div', { class: 'seg' }, ...opts.map(([v, t]) => el('button', { class: v === mode ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    const { error } = await db.from('app_settings').upsert({ key: 'client_booking', value: v });
    if (error) { $('status').textContent = error.message; return; }
    mode = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
  } }, t)));
  return el('div', { class: 'booking-mode' }, el('p', { class: 'mini-label' }, 'Online booking by clients'), seg,
    el('p', { class: 'line' }, 'On schedule = the pet had a completed visit in the last 12 weeks. Clients only ever see times that pass every booking rule.'));
}

// Rabies booking stop (SH-8): off until Ellice turns it on.
async function rabiesStopControl() {
  const { data } = await db.from('app_settings').select('value').eq('key', 'rabies_booking_stop').maybeSingle();
  let on = String(data?.value) === 'true';
  const seg = el('div', { class: 'seg' }, ...[[false, 'Off'], [true, 'On']].map(([v, t]) => el('button', { class: v === on ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    const { error } = await db.from('app_settings').upsert({ key: 'rabies_booking_stop', value: v });
    if (error) { $('status').textContent = error.message; return; }
    on = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
  } }, t)));
  // Grace visits after a verified record runs out (her rule, Dec 18): 0 to 6.
  const g = await db.from('app_settings').select('value').eq('key', 'rabies_grace_visits').maybeSingle();
  let grace = Number(g.data?.value ?? 2);
  const graceSeg = el('div', { class: 'seg' }, ...[1, 2, 3].map((v) => el('button', { class: v === grace ? 'on' : '', onclick: async (e) => {
    const btn = e.currentTarget;
    const { error } = await db.from('app_settings').upsert({ key: 'rabies_grace_visits', value: v });
    if (error) { $('status').textContent = error.message; return; }
    grace = v; for (const b of graceSeg.querySelectorAll('button')) b.classList.toggle('on', b === btn);
  } }, String(v))));
  return el('div', {}, el('p', { class: 'mini-label' }, 'Rabies booking stop'), seg,
    el('p', { class: 'mini-label' }, 'Gentle reminder for this many visits after a rabies record runs out (it never stops a visit)'), graceSeg,
    el('p', { class: 'line' }, 'On = staff can\'t book a pet with no rabies info (or not vaccinated) without typing a reason. Already-booked visits are never cancelled.'));
}

// The "declined" text, filled in for one online request (same wording the client's Home card uses).
let declinedWording = null;
async function declinePreview(r) {
  if (!declinedWording) {
    const { data } = await db.from('app_settings').select('value').eq('key', 'text_templates').maybeSingle();
    declinedWording = data?.value?.declined || '';
  }
  const { data: a } = await db.from('appointments').select('starts_at, appointment_items ( pets ( name ) )').eq('id', r.appointment_id).maybeSingle();
  const pets = [...new Set((a?.appointment_items || []).map((i) => i.pets?.name).filter(Boolean))].join(' & ') || 'your pet';
  const at = a ? new Date(a.starts_at) : null;
  const day = at ? at.toLocaleDateString('en-CA', { weekday: 'long', month: 'long', day: 'numeric', timeZone: 'America/Toronto' }) : 'that day';
  const time = at ? at.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', timeZone: 'America/Toronto' }).toLowerCase() : 'that time';
  const first = (r.clients?.first_name || '').replace(/^TEST\s+/, '') || 'there';
  return (note) => {
    const m = (note || '').trim();
    return declinedWording.replaceAll('{first}', first).replaceAll('{pets}', pets).replaceAll('{day}', day).replaceAll('{time}', time)
      .replaceAll('{message}', m ? m + ' ' : '').replaceAll('{link}', '[their link]');
  };
}

async function loadRequests() {
  const { data, error } = await db.from('requests')
    .select('id, kind, status, details, message_to_client, created_at, appointment_id, clients ( id, first_name, last_name, phone, link_code )')
    .eq('done', false).order('created_at');
  if (error) { $('request-list').replaceChildren(el('p', { class: 'error' }, error.message)); return; }
  if (!data.length) { $('request-list').replaceChildren(el('p', { class: 'muted' }, 'Nothing waiting. 🎉')); return; }
  $('request-list').replaceChildren(...data.map(requestCard));
}

// Next year's schedule (Dec 20): build a DRAFT of March to February, strictest clients first, then read the
// report (problems + days with gaps). Nothing is booked or texted from here.
const DRAFT_TIER = { vip: 'VIP', set_dates: 'Set dates', firm: 'Firm', profile: 'Has a profile', flexible: 'Flexible' };
const DRAFT_HOW = { same: '', time: 'other time', day: 'other day', holiday: 'closed: moved', already: 'already booked', none: 'NO TIME FOUND' };
async function yearDraftControl() {
  const box = el('details', { class: 'card mode-box' });
  const body = el('div');
  const msg = el('p', { class: 'error' });
  const t12 = (iso) => new Date(iso).toLocaleTimeString('en-CA', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });
  const dayName = (iso) => new Date(iso).toLocaleDateString('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric' });
  async function latest() {
    const { data } = await db.from('schedule_drafts').select('id, status, year_start, year_end, created_at')
      .in('status', ['building', 'ready', 'publishing', 'published']).order('created_at', { ascending: false }).limit(1);
    return data && data[0];
  }
  async function build() {
    if (!await ask('Build a new draft for next year? Any older draft is set aside. Nothing is booked and no one is texted.')) return;
    const y = new Date().getFullYear() + (new Date().getMonth() >= 2 ? 1 : 0);
    const { data, error } = await db.rpc('staff_year_draft_start', { p_year_start: y + '-03-01' });
    if (error) { msg.textContent = error.message; return; }
    await run(data.draft);
  }
  async function run(id) {
    const bar = el('progress', { max: 100, value: 0 });
    const label = el('p', { class: 'muted' }, 'Planning... keep this screen open.');
    body.replaceChildren(label, bar);
    for (;;) {
      const { data, error } = await db.rpc('staff_year_draft_step', { p_draft: id });
      if (error) { msg.textContent = error.message + ' (press Keep building to carry on)'; draw(); return; }
      bar.value = Math.round(100 * (data.total - data.left) / Math.max(1, data.total));
      label.textContent = 'Planned ' + (data.total - data.left) + ' of ' + data.total + ' households... keep this screen open.';
      if (data.left === 0) break;
    }
    draw();
  }
  async function showReport(id) {
    const { data: r, error } = await db.rpc('staff_year_draft_report', { p_draft: id });
    if (error) { msg.textContent = error.message; return; }
    const tiers = Object.entries(r.byTier || {}).map(([k, n]) => (DRAFT_TIER[k] || k) + ' ' + n).join(' · ');
    const parts = [
      el('p', {}, el('strong', {}, r.households + ' households, ' + r.visits + ' visits planned'), ' (' + tiers + ')'),
      ...(r.perGroomer || []).map((g) => el('p', { class: 'line' }, el('strong', {}, g.staff + ': '),
        g.days + ' working days, ' + g.hours + ' h booked, ' + g.idleHours + ' h idle between visits, ' + g.gapDays + ' days with gaps')),
      el('p', { class: 'muted' }, r.moved + ' visits moved to another day to fit (closed days, or to fill a day). ' + (r.already ? r.already + ' already booked.' : ''))];
    const probs = r.problems || [];
    parts.push(el('h4', {}, '⚑ Needs you (' + probs.length + ')'));
    parts.push(...(probs.length ? probs.map((p) => el('div', { class: 'line-item small' },
      el('span', {}, p.client + ' · wanted ' + dayName(p.wanted + 'T12:00:00') + ' · ' + (DRAFT_TIER[p.tier] || p.tier)), el('span', { class: 'muted' }, p.note)))
      : [el('p', { class: 'muted' }, 'Every visit found a time. 🎉')]));
    const gd = r.gapDays || [];
    parts.push(el('h4', {}, '⏳ Days with gaps (' + gd.length + ')'));
    parts.push(el('p', { class: 'muted' }, 'Any gap over 30 minutes, or 2 or more gaps in a day.'));
    parts.push(...(gd.length ? gd.slice(0, 60).map((g) => el('div', { class: 'line-item small' },
      el('span', {}, g.staff + ' · ' + dayName(g.day + 'T12:00:00') + ' · ' + g.idle + ' min idle'),
      el('span', { class: 'muted' }, (g.gaps || []).map((x) => x.from + '–' + x.to + ' (' + x.minutes + ' min)' + (x.try ? '. ' + x.try : '')).join('; '))))
      : [el('p', { class: 'muted' }, 'No days with gaps. 🎉')]));
    if (gd.length > 60) parts.push(el('p', { class: 'muted' }, '...and ' + (gd.length - 60) + ' more.'));
    const list = el('details', {}, el('summary', {}, '📋 Every household'));
    list.addEventListener('toggle', async () => {
      if (!list.open || list.dataset.loaded) return;
      list.dataset.loaded = '1';
      const [{ data: units }, { data: visits }] = await Promise.all([
        db.from('schedule_draft_units').select('id, rank, tier, weeks, firm, pets, clients ( first_name, last_name ), staff ( display_name )').eq('draft_id', id).order('rank'),
        db.from('schedule_draft_visits').select('unit_id, wanted, starts_at, how, note').eq('draft_id', id).order('wanted')]);
      const byUnit = {};
      (visits || []).forEach((v) => { (byUnit[v.unit_id] = byUnit[v.unit_id] || []).push(v); });
      list.append(...(units || []).map((u) => el('details', { class: 'draft-unit' },
        el('summary', {}, u.rank + '. ' + [u.clients?.first_name, u.clients?.last_name].filter(Boolean).join(' ') + ' · '
          + (u.pets || []).map((p) => p.name).join(' & ') + ' · every ' + u.weeks + ' wk · ' + (DRAFT_TIER[u.tier] || u.tier)
          + (u.firm ? ' · firm' : '') + ' · ' + (u.staff?.display_name || '')),
        ...(byUnit[u.id] || []).map((v) => el('div', { class: 'line small' + (v.how === 'none' ? ' error' : '') },
          v.starts_at ? dayName(v.starts_at) + ' ' + t12(v.starts_at) : 'wanted ' + dayName(v.wanted + 'T12:00:00'),
          DRAFT_HOW[v.how] ? '  ·  ' + DRAFT_HOW[v.how] : '', v.note ? '  ·  ' + v.note : '')))));
    });
    parts.push(list);
    return parts;
  }
  async function publish(id) {
    const { data: r } = await db.rpc('staff_year_draft_report', { p_draft: id });
    if (!await ask('Publish this schedule? This books ' + (r ? r.visits : 'every planned') + ' visits for real and sends each household ONE text with a link to confirm (test mode still applies). Visits that can\'t be booked go on the Needs you list.')) return;
    await publishRun(id);
  }
  async function publishRun(id) {
    const label = el('p', { class: 'muted' }, 'Booking and texting... keep this screen open.');
    body.replaceChildren(label);
    for (;;) {
      const { data, error } = await db.rpc('staff_year_publish_step', { p_draft: id });
      if (error) { msg.textContent = error.message + ' (press Keep publishing to carry on)'; draw(); return; }
      label.textContent = data.done + ' households done, ' + data.booked + ' visits booked... keep this screen open.';
      if (data.left === 0) break;
    }
    await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
    draw();
  }
  async function confirmations(id) {
    const { data, error } = await db.rpc('staff_year_clients', { p_draft: id });
    if (error) return [el('p', { class: 'error' }, error.message)];
    const rows = data || [];
    const done = rows.filter((x) => x.confirmed), released = rows.filter((x) => x.released);
    const waiting = rows.filter((x) => !x.confirmed && !x.released);
    const late = waiting.filter((x) => x.days >= 7);
    const row = (x) => el('div', { class: 'line-item small' },
      el('span', {}, x.name + ' · ' + x.visits + ' visits · ' + x.days + ' day(s) · ' + (x.phone || 'no phone') + (x.reminded ? ' · reminded' : '')),
      el('span', {},
        el('button', { class: 'link', onclick: async () => {
          const { error: e } = await db.rpc('staff_year_confirm_for', { p_draft: id, p_client: x.client });
          msg.textContent = e ? e.message : ''; draw();
        } }, 'Confirmed by phone'), ' ',
        !x.notice ? el('button', { class: 'link', onclick: async () => {
          if (!await ask('Send ' + x.name + ' the final notice? They get a text asking them to confirm within 3 days, or their times will be released.')) return;
          const { data: d, error: e } = await db.rpc('staff_year_notice', { p_draft: id, p_client: x.client });
          if (!e) await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
          msg.textContent = e ? e.message : 'Final notice sent: they have until ' + dayName(d + 'T12:00:00') + '.'; draw();
        } }, 'Final notice')
        : !x.canRelease ? el('span', { class: 'muted' }, 'Notice sent · can release after ' + dayName(x.releaseAfter + 'T12:00:00'))
        : el('button', { class: 'link', onclick: async () => {
          if (!await ask('Release ' + x.name + '\'s times? Their ' + x.visits + ' visits from this schedule are cancelled with no fee, and they get one text saying so.')) return;
          const { error: e } = await db.rpc('staff_year_release', { p_draft: id, p_client: x.client });
          if (!e) await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
          msg.textContent = e ? e.message : ''; draw();
        } }, 'Release these times')));
    return [el('h4', {}, '✅ Confirmations'),
      el('p', {}, done.length + ' confirmed · ' + waiting.length + ' waiting · ' + released.length + ' released'),
      el('h4', {}, '☎ Not confirmed yet (7+ days): ' + late.length),
      ...(late.length ? late.map(row) : [el('p', { class: 'muted' }, 'Nobody to call yet.')]),
      ...(waiting.length > late.length ? [el('details', {}, el('summary', {}, 'Still inside the first 7 days (' + (waiting.length - late.length) + ')'),
        ...waiting.filter((x) => x.days < 7).map(row))] : [])];
  }
  function prefsTexts() {
    const out = el('p', { class: 'muted' });
    const btn = (kind, label) => el('button', { class: 'd-btn', onclick: async () => {
      const { data, error } = await db.rpc('staff_prefs_texts', { p_kind: kind, p_send: false });
      if (error) { out.textContent = error.message; return; }
      if (!data.count) { out.textContent = 'Nobody to text for that right now.'; return; }
      if (!await ask('Text ' + data.count + ' client(s)?\n\n' + data.names.slice(0, 40).join(', ') + (data.count > 40 ? '...' : ''))) return;
      const { data: d2, error: e2 } = await db.rpc('staff_prefs_texts', { p_kind: kind, p_send: true });
      if (e2) { out.textContent = e2.message; return; }
      await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
      out.textContent = d2.count + ' text(s) queued.';
    } }, label);
    return el('details', {}, el('summary', {}, '✉ Ask clients for their days and times'),
      el('p', { class: 'muted' }, 'Sends the approved texts. Each button shows who first. Deadlines: VIPs Sunday, January 24; everyone Sunday, January 31. Anyone who doesn\'t answer is planned from their past visits.'),
      el('div', { class: 'sat-add' }, btn('vip', 'Text VIPs: first pick'), btn('reminder', 'Text anyone who hasn\'t answered')), out);
  }
  async function draw() {
    const d = await latest();
    const buildBtn = el('button', { class: 'd-btn', onclick: build }, d ? 'Build a new draft' : 'Build a draft');
    if (!d) { body.replaceChildren(prefsTexts(), el('p', { class: 'muted' }, 'No draft yet.'), buildBtn); return; }
    if (d.status === 'publishing') {
      body.replaceChildren(el('p', {}, 'Publishing was started but not finished.'),
        el('button', { class: 'd-btn', onclick: () => publishRun(d.id) }, 'Keep publishing'));
      return;
    }
    if (d.status === 'published') {
      body.replaceChildren(el('p', {}, el('strong', {}, 'Published ' + dayName(d.created_at) + '.'), ' Visits are booked and each household was texted.'),
        ...(await confirmations(d.id)), ...(await showReport(d.id) || []));
      return;
    }
    if (d.status === 'building') {
      body.replaceChildren(el('p', {}, 'A draft was started but not finished.'),
        el('button', { class: 'd-btn', onclick: () => run(d.id) }, 'Keep building'), buildBtn);
      return;
    }
    const discard = el('button', { class: 'link', onclick: async () => {
      if (!await ask('Set this draft aside?')) return;
      await db.rpc('staff_year_draft_discard', { p_draft: d.id }); draw();
    } }, 'Set this draft aside');
    const pub = el('button', { class: 'd-btn', onclick: () => publish(d.id) }, 'Publish this schedule');
    body.replaceChildren(prefsTexts(), el('p', { class: 'muted' }, 'Draft from ' + dayName(d.created_at) + ' for '
      + dayName(d.year_start + 'T12:00:00') + ' to ' + dayName(d.year_end + 'T12:00:00') + '. Nothing is booked yet.'),
      ...(await showReport(d.id) || []), el('div', { class: 'sat-add' }, pub, buildBtn, discard));
  }
  await draw();
  box.append(el('summary', {}, '📅 Next year\'s schedule (draft)'),
    el('p', { class: 'muted' }, 'Plans March to February for every regular household: VIPs first, then set dates, firm days and times, then everyone else. It follows every booking rule, skips closed days, and keeps days tight with no gaps where it can. Fill in Scheduling profiles first for your strict clients. Nothing is booked or texted from here.'),
    body, msg);
  return box;
}

// Closed days (Dec 20): planned closures. Each one blocks every groomer all day; the year builder skips them.
async function closedDaysControl() {
  const box = el('details', { class: 'card mode-box' });
  const msg = el('p', { class: 'error' });
  const list = el('div');
  const draw = async () => {
    const today = new Date().toISOString().slice(0, 10);
    const { data, error } = await db.from('closed_days').select('day, reason').gte('day', today).order('day');
    if (error) { msg.textContent = error.message; return; }
    list.replaceChildren(...((data || []).length ? data.map((d) => el('div', { class: 'line-item small' },
      el('span', {}, shortDate.format(new Date(d.day + 'T12:00:00')) + '  ·  ' + d.reason),
      el('button', { class: 'link', onclick: async () => {
        const { error: e } = await db.rpc('staff_closed_day_remove', { p_day: d.day });
        msg.textContent = e ? e.message : ''; draw();
      } }, 'Remove')))
      : [el('p', { class: 'muted' }, 'No closed days coming up.')]));
  };
  const date = el('input', { type: 'date' });
  const why = el('input', { placeholder: 'Reason (e.g. Civic Holiday)' });
  const add = el('button', { class: 'd-btn', onclick: async () => {
    if (!date.value) { msg.textContent = 'Pick the date.'; return; }
    const { error } = await db.rpc('staff_closed_day_add', { p_day: date.value, p_reason: why.value });
    msg.textContent = error ? error.message : '';
    if (!error) { date.value = ''; why.value = ''; }
    draw();
  } }, 'Add closed day');
  await draw();
  box.append(el('summary', {}, '🚫 Closed days'),
    el('p', { class: 'muted' }, 'Holidays and days off for the whole salon. Nobody can book these days online, and next year\'s schedule skips them. Weather or emergency today? Use "Closed today" on the calendar instead (it texts the clients).'),
    list, el('div', { class: 'sat-add' }, date, why, add), msg);
  return box;
}

// Open Saturdays (Ellice's nail days): the only Saturdays clients can book, and only inside these times.
async function openSaturdaysControl() {
  const { data } = await db.from('app_settings').select('value').eq('key', 'open_saturdays').maybeSingle();
  let days = Array.isArray(data?.value) ? data.value : [];
  const box = el('details', { class: 'card mode-box' });
  const msg = el('p', { class: 'error' });
  const list = el('div');
  const save = async () => {
    days.sort((a, b) => a.date.localeCompare(b.date));
    const { error } = await db.from('app_settings').upsert({ key: 'open_saturdays', value: days });
    msg.textContent = error ? error.message : '';
    draw();
  };
  const draw = () => {
    const today = new Date().toISOString().slice(0, 10);
    const upcoming = days.filter((d) => d.date >= today);
    list.replaceChildren(...(upcoming.length ? upcoming.map((d) => el('div', { class: 'line-item small' },
      el('span', {}, shortDate.format(new Date(d.date + 'T12:00:00')) + '  ·  ' + d.from + '–' + d.to),
      el('button', { class: 'link', onclick: () => { days = days.filter((x) => x !== d); save(); } }, 'Remove')))
      : [el('p', { class: 'muted' }, 'No extra Saturdays added.')]));
  };
  const date = el('input', { type: 'date' });
  const from = el('input', { type: 'time', value: '09:00' });
  const to = el('input', { type: 'time', value: '13:00' });
  const add = el('button', { class: 'd-btn', onclick: () => {
    if (!date.value) { msg.textContent = 'Pick the date.'; return; }
    if (new Date(date.value + 'T12:00:00').getDay() !== 6) { msg.textContent = 'That date is not a Saturday.'; return; }
    if (!(from.value < to.value)) { msg.textContent = 'The start time has to be before the end time.'; return; }
    days = days.filter((x) => x.date !== date.value).concat([{ date: date.value, from: from.value, to: to.value }]);
    save();
  } }, 'Open this Saturday');
  draw();
  box.append(el('summary', {}, '🗓 Open Saturdays (nail days)'),
    el('p', { class: 'muted' }, 'Saturdays with your nail trims already booked open automatically (10:00–4:00). Add any extra Saturday here. Saturdays are nails, monthlys, puppy/kitten and consults only.'),
    list, el('div', { class: 'sat-add' }, date, from, to, add), msg);
  return box;
}

function requestCard(r) {
  const d = r.details || {};
  const who = r.clients ? [r.clients.first_name, r.clients.last_name].filter(Boolean).join(' ') : (d.name || '');
  const hours = Math.round((Date.now() - new Date(r.created_at)) / 3600000);
  const waited = hours < 1 ? 'just now' : hours < 48 ? hours + ' hr ago' : Math.round(hours / 24) + ' days ago';
  const line = (label, v) => (v ? el('div', { class: 'line' }, el('strong', {}, label + ': '), String(v)) : null);
  const card = el('article', { class: 'card req req-' + r.kind },
    el('div', { class: 'req-top' }, el('span', { class: 'req-kind' }, requestKind(r)), el('span', { class: 'muted' }, waited)),
    el('div', { class: 'pet' }, who || 'No name given'),
    line('Phone', r.clients?.phone || d.phone),
    line(d.lateTwice ? 'Visits' : 'Appointment', d.summary), line('Notice', d.notice),
    line('Sent by', d.referredBy), line('Pet', d.pet), line('Service', d.service), line('Online', d.booked),
    d.estimate != null ? line('Estimate', money(d.estimate)) : null,
    line('Works', d.bookingWorks), line('Does not work', d.bookingNot),
    line('Call back', d.callbackTime), line('⚑ Look at', d.flags), line('Their answers', d.answers), line('Does not want', d.dontWant), line('Earlier time', d.earlier), line('Notes', d.notes), line('Match', d.match),
    line('Emergency notes', d.emergencyNotes),
    ...(Array.isArray(d.pets) ? d.pets.map((p) => line((p.type === 'CAT' ? '🐱 ' : '🐶 ') + (p.name || 'Pet'),
      [p.breed, p.age, p.weight, p.coat, p.service, p.concerns && 'Concerns: ' + p.concerns, p.dontWant && 'Does not want: ' + p.dontWant].filter(Boolean).join(' · '))) : []),
    ...(Array.isArray(d.addedNotes) ? d.addedNotes.map((n) => line('Added note', n)) : []),
    r.clients?.link_code ? line('Personal link code', r.clients.link_code) : null);

  const msg = el('input', { placeholder: 'Message the client will see (optional)' });
  const err = el('p', { class: 'error' });
  const panel = el('div');
  async function answer(status) {
    const { error } = await db.from('requests').update({
      status, message_to_client: msg.value.trim() || null, done: true, handled_at: new Date().toISOString(), handled_by: me.id,
    }).eq('id', r.id);
    if (error) { err.textContent = error.message; return; }
    loadRequests(); load();
  }
  // Price check (paste-in 108): a move or cancel would raise a monthly price. Nothing changes without the client's OK.
  if (d.priceCheck && r.status === 'pending') {
    const draft = el('textarea', { rows: 6, class: 'price-draft' }); draft.value = d.draft || '';
    const sent = el('p', { class: 'muted' });
    const check = async (choice) => {
      const { error } = await db.rpc('price_check_answer', { p_request: r.id, p_choice: choice });
      if (error) { err.textContent = error.message; return; }
      loadRequests(); countRequests(); load();
    };
    card.append(el('label', { class: 'mini-label' }, 'Text to the client (edit if you like)', draft),
      el('div', { class: 'actions' },
        r.clients ? el('button', { class: 'big', onclick: async (ev) => {
          const b = ev.currentTarget; if (b.disabled) return;
          b.disabled = true; err.textContent = '';   // a double tap sends once
          const { error } = await db.rpc('staff_send_text', { p_client: r.clients.id, p_body: draft.value });
          b.disabled = false;
          if (error) { err.textContent = error.message; return; }
          await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
          sent.textContent = 'Sent. When they answer: tap below, or move the visit (back on schedule clears this by itself).';
        } }, 'Send this text') : '',
        el('button', { class: 'big finish', onclick: () => check('accept') }, 'Client OK\'d ' + money(d.pending)),
        el('button', { class: 'big deny', onclick: () => check('keep') }, 'Keep ' + money(d.current))),
      el('p', { class: 'muted small' }, '"Keep" if we moved it, or it\'s your call: the price stays and won\'t change by itself again.'),
      sent);
  }
  // A cancelled time opened (paste-in 110): who could move up. Offer = the earlier-time text, sent by staff.
  if (d.timeOpened && r.status === 'pending') {
    const list = el('div', { class: 'stack' });
    (d.candidates || []).forEach((c) => {
      const status = el('span', { class: 'muted small' });
      const offer = el('button', { class: 'big', onclick: async () => {
        offer.disabled = true; err.textContent = '';
        const { error } = await db.rpc('staff_offer_earlier', { p_appt: c.appt, p_start: d.timeOpened, p_send: true });
        if (error) { err.textContent = error.message; offer.disabled = false; return; }
        await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
        status.textContent = ' Offered. They reply YES to take it.';
      } }, 'Offer');
      list.append(el('div', { class: 'line' }, el('strong', {}, (c.pets || 'Pet') + ' · ' + (c.client || '')), ' booked ' + c.when,
        c.wants ? el('span', { class: 'muted small' }, ' (asked for earlier)') : '', ' ', offer, status));
    });
    card.append(list);
  }
  if ((r.kind === 'appointment' || r.kind === 'cancel') && r.status === 'pending') {
    const buttons = el('div', { class: 'actions' });
    let declineBox = null;
    if (r.kind === 'appointment' && r.appointment_id) {
      // Booked online: approving re-checks the time and books it; declining frees it.
      const online = async (yes) => {
        const { error } = await db.rpc('answer_client_booking', { p_request: r.id, p_approve: yes, p_message: msg.value.trim() || null });
        if (error) { err.textContent = error.message; return; }
        loadRequests(); load();
      };
      buttons.append(
        el('button', { class: 'big finish', onclick: () => online(true) }, 'Approve & book'),
        el('button', { class: 'big deny', onclick: () => online(false) }, 'Decline'));
      // What the client gets if you decline: the same words as their Home card (one wording, paste-in 97).
      const preview = el('p', { class: 'decline-preview' });
      declineBox = el('div', { class: 'decline-box' }, el('span', { class: 'mini-label' }, 'If you decline, they get this text (and the same words on their Home page):'), preview);
      declinePreview(r).then((fill) => {
        const draw = () => { preview.textContent = fill(msg.value); };
        msg.addEventListener('input', draw); draw();
      });
    } else if (r.kind === 'appointment') {
      buttons.append(
        el('button', { class: 'big finish', onclick: () => answer('approved') }, 'Approve'),
        el('button', { class: 'big deny', onclick: () => answer('denied') }, 'Deny'));
      if (r.clients) buttons.append(el('button', { class: 'link', onclick: () => {
        $('requests').hidden = true; closePages(); $('new-appt').click(); setTimeout(() => chooseClient(r.clients), 300);
      } }, 'Open booking for this client'));
    } else {
      buttons.append(
        el('button', { class: 'big finish', onclick: async () => {
          if (!r.appointment_id) { answer('approved'); return; }
          const pv = await db.rpc('cancellation_preview', { p_appointment: r.appointment_id });
          if (pv.error) { err.textContent = pv.error.message; return; }
          const p = pv.data[0];
          panel.replaceChildren(el('div', { class: 'confirm' },
            el('p', {}, p.hours_notice + ' hours notice, counted from when they asked. ' + (Number(p.fee_amount) > 0
              ? 'Fee: ' + money(p.fee_amount) + ' (' + p.fee_percent + '%), added to the client\'s next visit.' : 'No fee.')),
            el('button', { class: 'secondary', onclick: async () => {
              const c = await db.rpc('cancel_appointment', { p_appointment: r.appointment_id, p_confirmed_fee: p.fee_amount, p_reason: 'Client cancel request' });
              if (c.error) { err.textContent = c.error.message; return; }
              answer('approved');
            } }, 'Cancel the appointment and approve'),
            el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind')));
        } }, 'Approve'),
        el('button', { class: 'big deny', onclick: () => answer('denied') }, 'Deny'));
    }
    card.append(el('label', { class: 'mini-label' }, 'Message to client', msg), buttons, declineBox || '', panel);
  }
  card.append(el('div', { class: 'small-actions' }, el('button', { class: 'link', onclick: async () => {
    const { error } = await db.from('requests').update({ done: true, handled_at: new Date().toISOString(), handled_by: me.id }).eq('id', r.id);
    if (error) { err.textContent = error.message; return; }
    loadRequests(); countRequests();
    undoToast('Cleared: ' + (who || requestKind(r)), () => putBackRequest(r.id));
  } }, 'Done, remove from list')), err);
  return card;
}

// ---------- Undo and "Done lately" (Jan 1, 2027: a call request was cleared by accident) ----------
// Putting something back only un-ticks it. No text goes out, and nothing booked, approved or cancelled changes.
const DONE_DAYS = 30, NOTE_DAYS = 7;   // notes only show on Notifications for 7 days, so older ones are look-only here
function requestKind(r) {
  const d = r.details || {};
  return d.lateTwice ? '🕒 Late twice' : d.movedThrice ? '🔁 Moved 3 times' : d.priceCheck ? '💲 Price check' : d.timeOpened ? '⏰ A time opened' : (KIND_LABEL[r.kind] || r.kind);
}
async function putBackRequest(id) {
  const { error } = await db.from('requests').update({ done: false }).eq('id', id);
  if (!error) { countRequests(); if (!$('requests').hidden) loadRequests(); }
  return error;
}
async function putBackNote(id) {
  const { error } = await db.from('staff_notes').update({ done: false, done_at: null, done_by: null }).eq('id', id);
  if (!error) loadMessages();
  return error;
}
// "Got it" on a note, with a few seconds to take it back.
async function clearNote(m) {
  const { error } = await db.rpc('ack_staff_message', { p_id: m.id });
  if (error) { toast('Not cleared: ' + error.message); return; }
  loadMessages();
  undoToast('Cleared: ' + cut(m.body, 40), () => putBackNote(m.id));
}
// One at a time: a new one replaces the last. Stays up 10 seconds.
let undoBar = null;
function undoToast(text, putBack) {
  undoBar?.remove();
  const bar = undoBar = el('div', { class: 'toast undo-toast', role: 'status' }, el('span', {}, text),
    el('button', { onclick: async (e) => {
      const b = e.currentTarget; b.disabled = true;
      const error = await putBack();
      bar.remove();
      toast(error ? 'Not put back: ' + error.message : 'Back on the list.');
    } }, 'Undo'));
  document.body.append(bar);
  setTimeout(() => bar.remove(), 10000);
}
// Everything someone tapped Done or Got it on in the last 30 days, newest first.
async function openDoneLately() {
  undoBar?.remove();
  const list = el('div', { class: 'notif-box' }, el('p', { class: 'muted' }, 'Loading...'));
  sheet('Done lately', el('p', { class: 'line' }, 'Cleared in the last ' + DONE_DAYS + ' days. Put back returns it to Notifications. It doesn\'t text anyone or change a visit.'), list);
  const since = new Date(Date.now() - DONE_DAYS * 86400000).toISOString();
  const [rq, nt] = await Promise.all([
    db.from('requests').select('id, kind, status, details, created_at, handled_at, clients ( first_name, last_name, phone ), by:staff!requests_handled_by_fkey ( display_name )')
      .eq('done', true).not('handled_by', 'is', null).gte('handled_at', since).order('handled_at', { ascending: false }).limit(100),
    db.from('staff_notes').select('id, body, created_at, done_at, to_id, author_id, author:staff!staff_notes_author_id_fkey ( display_name ), by:staff!staff_notes_done_by_fkey ( display_name )')
      .eq('done', true).not('done_by', 'is', null).gte('done_at', since).order('done_at', { ascending: false }).limit(100)]);
  const error = rq.error || nt.error;
  if (error) { list.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
  const row = (x) => {
    const back = x.putBack ? el('button', { class: 'notif-go', onclick: async () => {
      back.disabled = true;
      const e = await x.putBack();
      if (e) { back.disabled = false; toast('Not put back: ' + e.message); return; }
      back.replaceWith(el('span', { class: 'muted small' }, 'Back on the list'));
    } }, 'Put back') : null;
    return el('div', { class: 'notif done-row' },
      el('div', { class: 'notif-text' }, el('strong', {}, x.title), x.sub ? el('span', {}, x.sub) : null,
        el('span', { class: 'done-by' }, 'Came in ' + whenFmt.format(new Date(x.made)) + ' · cleared ' + whenFmt.format(new Date(x.at)) + (x.by ? ' by ' + x.by : ''))),
      el('div', { class: 'notif-btns' },
        x.tel ? el('button', { class: 'notif-go', onclick: () => { location.href = 'tel:' + x.tel; } }, 'Call') : null, back));
  };
  const rows = [
    ...(rq.data || []).map((r) => {
      const d = r.details || {};
      const who = r.clients ? [r.clients.first_name, r.clients.last_name].filter(Boolean).join(' ') : (d.name || '');
      const phone = r.clients?.phone || d.phone || '';
      return { made: r.created_at, at: r.handled_at, by: r.by?.display_name, title: requestKind(r) + (who ? ': ' + who : ''),
        sub: [d.pet, d.service, d.summary, d.callbackTime && 'Call back: ' + d.callbackTime, d.answers, d.notes, phone].filter(Boolean).join(' · '),
        tel: r.kind === 'callback' ? phone.replace(/[^\d+]/g, '') : '', putBack: () => putBackRequest(r.id) };
    }),
    ...(nt.data || []).filter((m) => m.author_id !== me.id && (!m.to_id || m.to_id === me.id)).map((m) => ({
      made: m.created_at, at: m.done_at, by: m.by?.display_name, title: m.author ? 'Note from ' + m.author.display_name : 'Automatic note', sub: m.body,
      tel: !m.author_id && CALL_NOTE.test(m.body || '') ? (m.body.match(/\+1\d{10}/) || [])[0] : '',
      putBack: new Date(m.created_at) > new Date(Date.now() - NOTE_DAYS * 86400000) ? () => putBackNote(m.id) : null }))]
    .sort((a, b) => new Date(b.at) - new Date(a.at));
  list.replaceChildren(...(rows.length ? rows.map(row) : [el('p', { class: 'muted' }, 'Nothing cleared in the last ' + DONE_DAYS + ' days.')]));
}
$('open-done-lately').addEventListener('click', () => openDoneLately());

// Keep the "min so far" counters fresh.
setInterval(() => { if (me && !$('day').hidden && $('booking').hidden) load(); }, 60000);

start();

// ---------- Skin and Coat School, inside the staff page (no new tab) ----------
$('open-learn').addEventListener('click', () => {
  if (!$('learn-frame').src) $('learn-frame').src = '../?embed=1#screen-feed';
  $('learn').hidden = false; document.body.classList.add('detail-open'); tabsOver('learn');
});
$('close-learn').addEventListener('click', () => closeFullScreens());

// ---------- Texts with clients (sent through Quo; replies land here) ----------
// Reply here or in the Quo app: texts typed in Quo are saved here too (and pause the helper for 3 hours). Automatic texts go out on their own;
// you can also type one, or tap "Ready for pickup" on an appointment.
const TEXT_KIND = { approved: 'Booking approved', declined: 'Booking declined', moved: 'Moved', cancelled: 'Cancelled',
  reminder_3day: '3-day reminder', reminder_1hr: '1-hour reminder', ready: 'Ready for pickup', pickup_reminder: 'Pickup reminder', typed: '',
  request_received: 'Request received', plan_saved: 'Annual schedule booked', visit_notes: 'Visit summary', assessment_ready: 'Assessment ready', earlier: 'Earlier time offered', earlier_taken: 'Earlier time already taken',
  no_show: 'Missed appointment', closed: 'Closed today', due_visit: 'Due for a visit', after_hours: 'Auto-reply: closed',
  busy: 'Auto-reply: with pets', confirmed: 'Auto-reply: confirmed', change: 'Auto-reply: change or cancel', new_number: 'Auto-reply: new number', missed_call: 'Auto-reply: missed call',
  quo_app: 'Sent from the Quo app', passed: 'Auto-reply: passed along', unclear: 'Auto-reply: not clear', quo_auto: 'Quo auto-text (missed call / voicemail)' };
const TEXT_STATUS = { queued: 'waiting', sending: 'sending', sent: '✓ sent', delivered: '✓✓ delivered',
  failed: 'not sent', received: '' };
const whenFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
let textThread = null; // { client_id, phone, name }

// ---------- Needs attention: anything that could quietly go wrong (checked every minute) ----------
async function checkHealth() {
  if (!me) return;
  const box = $('health-banner');
  // Only something that's actually broken, and only for Ellice (Dec 17). It's also listed in More › Notifications.
  if (!isLead()) { box.hidden = true; needs.health = []; return; }
  const { data, error } = await db.rpc('staff_system_health');
  // Red bar = emergencies only (Dec 18): texting down, texts not sending, the timer stopped, or the check itself failing.
  // Everyday reminders (client requests or texts waiting more than a day) live in Notifications and on the TEXT tab instead.
  const items = error ? [{ text: 'The staff screen couldn\'t check the system (' + error.message + '). If this stays, tell Claude.' }]
    : (data || []).filter((i) => i.go !== 'requests' && !/for you to read/.test(i.text || ''));
  needs.health = items; drawNeeds();
  box.hidden = !items.length;
  if (!items.length) { box.replaceChildren(); return; }
  // One slim red line; tap it for the details.
  const open = box.classList.contains('open');
  box.replaceChildren(
    el('button', { class: 'health-line', onclick: () => { box.classList.toggle('open'); checkHealth(); } },
      el('strong', {}, '⚠ Needs attention'), el('span', { class: 'health-first' }, items.length > 1 ? items.length + ' things' : items[0].text), el('span', { 'aria-hidden': 'true' }, open ? '▴' : '▾')),
    ...(open ? items.map((i) => el('div', { class: 'health-item' }, i.text,
      i.go === 'texts' ? el('button', { class: 'link', onclick: () => openTexts() }, 'Open Texts')
        : i.go === 'requests' ? el('button', { class: 'link', onclick: () => openRequests() }, 'Open Requests') : null)) : []));
}
async function countTexts() {
  if (isAcct()) return;
  if (!me) return;
  checkHealth();
  const { data } = await db.rpc('staff_text_threads');
  const unread = (data || []).reduce((t, r) => t + r.unread, 0);
  const failed = (data || []).reduce((t, r) => t + r.failed, 0);
  $('text-count').hidden = !(unread || failed);
  $('text-count').textContent = unread || (failed ? '!' : '');
  needs.texts = (data || []).filter((r) => r.unread).sort((x, y) => new Date(y.last_at) - new Date(x.last_at));
  needs.textUnread = unread; needs.textFailed = failed;
  drawNeeds();
  return data || [];
}
async function drawTextSwitch() {
  const { data: st } = await db.rpc('staff_texting_state');
  const on = Boolean(st?.enabled);
  const rows = [el('div', { class: 'texts-switch-row ' + (on ? 'on' : 'off') },
    el('span', {}, el('i', { class: 'texts-dot' + (on ? ' on' : '') }), on ? 'Texting is ON: ' + (st.reminders ? 'reminders and updates go' : 'updates go') + ' out automatically.' : 'Texting is PAUSED: nothing is sent.'),
    el('button', { class: on ? 'secondary' : 'primary', onclick: async () => {
      if (on && !await ask('Pause ALL texts? Reminders and updates stop until you switch it back on.')) return;
      const { error } = await db.rpc('staff_set_texting', { p_on: !on });
      if (error) tell(error.message);
      drawTextSwitch();
    } }, on ? 'Pause all texts' : 'Switch texting on'))];
  if (st?.testOnly) rows.push(el('div', { class: 'texts-switch-row test' },
    el('span', {}, el('b', { class: 'texts-chip' }, 'TEST MODE'), ' Only ' + ((st.testNumbers || []).join(', ') || 'test numbers') + ' get texts. Real clients get nothing yet.'),
    el('button', { class: 'secondary', onclick: async () => {
      if (!await ask(st.reminders ? 'Go live? Every client with text reminders on will start getting reminders and updates.'
        : 'Go live? Every client with texts on will start getting booking and visit updates. Our appointment reminders stay off.')) return;
      const { error } = await db.rpc('staff_texting_go_live');
      if (error) tell(error.message);
      else await sendHeadsUp();
      drawTextSwitch();
    } }, 'Go live')));
  // Our reminders have their own switch (Dec 29): off while DaySmart still sends them, so nobody gets two.
  if (st) rows.push(el('div', { class: 'texts-switch-row ' + (st.reminders ? 'on' : 'off') },
    el('span', {}, el('b', { class: 'texts-chip' }, 'REMINDERS'), st.reminders
      ? ' Our 3-day and 1-hour reminders are ON.'
      : ' Our 3-day and 1-hour reminders are OFF: DaySmart sends them for now.'),
    el('button', { class: 'secondary', onclick: async () => {
      if (!await ask(st.reminders ? 'Turn our reminders off? Clients then only get reminders from DaySmart, if those are on.'
        : 'Turn our reminders on? First turn OFF the reminders in DaySmart, or clients get two.')) return;
      const { error } = await db.rpc('staff_set_reminders', { p_on: !st.reminders });
      if (error) tell(error.message);
      drawTextSwitch();
    } }, st.reminders ? 'Turn our reminders off' : 'Turn our reminders on')));
  // The one-time heads-up text (Dec 21): shown until everyone who should get it has it.
  if (on && isLead()) {
    const { data: hu } = await db.rpc('staff_heads_up', { p_send: false });
    if (hu?.count) rows.push(el('div', { class: 'texts-switch-row test' },
      el('span', {}, el('b', { class: 'texts-chip' }, 'HEADS-UP'), hu.test_only
        ? ' Try the heads-up text on the test phone (' + hu.count + ' number' + (hu.count === 1 ? '' : 's') + ').'
        : ' ' + hu.count + ' client' + (hu.count === 1 ? ' hasn\'t' : 's haven\'t') + ' had the heads-up text yet.'),
      el('button', { class: 'secondary', onclick: async () => { await sendHeadsUp(); drawTextSwitch(); } }, 'Send heads-up text')));
  }
  $('texts-switch').replaceChildren(...rows);
}
// Asks first, then queues the heads-up text once per number (test numbers only while in test mode).
async function sendHeadsUp() {
  const { data: hu, error } = await db.rpc('staff_heads_up', { p_send: false });
  if (error) return tell(error.message);
  if (!hu?.count) return;
  const who = hu.test_only ? 'the test phone' : hu.count + ' client' + (hu.count === 1 ? '' : 's');
  if (!await ask('Send the heads-up text to ' + who + ' now? Each number gets it once.')) return;
  const { error: e2 } = await db.rpc('staff_heads_up', { p_send: true });
  if (e2) tell(e2.message);
}
// Texts and Learn are full screens, but the tabs stay at the bottom so you can jump straight to Day, Month, Clients or More.
function tabsOver(which) {
  document.body.classList.toggle('tabs-over', !!which);
  setTabOn(which === 'texts' ? 'texts' : which === 'learn' ? 'more' : openPageName());
}
function closeFullScreens() {
  $('texts').hidden = true; $('learn').hidden = true;
  document.body.classList.remove('detail-open'); tabsOver(null);
  if (!$('more-page').hidden) $('open-more').classList.add('on');
}
async function openTexts(client = null) {
  closePages(); $('learn').hidden = true;
  $('texts').hidden = false; document.body.classList.add('detail-open'); tabsOver('texts');
  drawTextSwitch();
  if (client) return openTextThread(client);
  $('texts-thread').hidden = true; $('texts-list').hidden = false; $('texts-new').hidden = false; $('texts-title').textContent = 'Texts';
  $('texts-list').replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  const rows = await countTexts();
  if (!rows.length) { $('texts-list').replaceChildren(el('p', { class: 'muted' }, 'No texts yet.')); return; }
  // Calm Texts (Ellice OK'd Dec 18): Unread first, then Earlier; initials in a round tag (red = unread).
  const initials = (r) => (r.name ? r.name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0]).join('').toUpperCase() : '#');
  const textRow = (r) => el('button', { class: 'text-row' + (r.unread ? ' unread' : ''),
      onclick: () => openTextThread({ client_id: r.client_id, phone: r.phone, name: r.name }) },
    el('span', { class: 'text-av', 'aria-hidden': 'true' }, initials(r)),
    el('span', { class: 'text-mid' },
      el('strong', {}, r.name || r.phone, r.unread ? el('span', { class: 'badge' }, String(r.unread)) : null),
      el('span', { class: 'text-row-body' }, (r.last_dir === 'incoming' ? '' : 'You: ') + (r.last_body || 'Photo')),
      r.failed ? el('span', { class: 'text-failed' }, r.failed + ' not sent · tap to fix') : null),
    el('span', { class: 'text-when' }, whenFmt.format(new Date(r.last_at))));
  const unreadRows = rows.filter((r) => r.unread), readRows = rows.filter((r) => !r.unread);
  const head = (t, n) => el('h3', { class: 'notif-group' }, t, n ? el('small', {}, String(n)) : null);
  const { data: missed } = await db.rpc('staff_helper_missed');
  $('texts-list').replaceChildren(
    ...(missed?.length ? [el('div', { class: 'notif-box' }, el('button', { class: 'text-row', onclick: () => openMissed(missed) },
      el('span', { class: 'text-mid' }, el('strong', {}, 'Pawdrey didn\'t get ' + (missed.length === 1 ? '1 text' : missed.length + ' texts')),
        el('span', { class: 'text-row-body' }, 'Tap to see them and add an answer'))))] : []),
    ...(unreadRows.length ? [head('Unread', unreadRows.length), el('div', { class: 'notif-box' }, ...unreadRows.map(textRow))] : []),
    ...(readRows.length ? [head(unreadRows.length ? 'Earlier' : 'All texts'), el('div', { class: 'notif-box' }, ...readRows.map(textRow))] : []));
}
// Texts the helper couldn't answer (Dec 29). A saved answer is a suggestion: nothing is sent, and it isn't used until it's added.
function openMissed(rows) {
  let close;
  const card = (r) => {
    const box = el('textarea', { rows: 2, maxlength: 600, placeholder: 'What should Pawdrey say next time?', 'aria-label': 'What should Pawdrey say next time?' });
    const msg = el('p', { class: 'error' });
    const done = async (answer) => {
      msg.textContent = '';
      const { error } = await db.rpc('staff_helper_missed_done', { p_id: r.id, p_answer: answer });
      if (error) { msg.textContent = error.message; return; }
      item.remove();
      if (!list.children.length) { close(); openTexts(); }
    };
    const item = el('div', { class: 'd-box missed-item' },
      el('p', { class: 'line' }, el('strong', {}, r.name), ' · ' + whenFmt.format(new Date(r.at))),
      el('p', { class: 'line' }, '"' + r.body + '"'), box,
      el('div', { class: 'missed-btns' },
        el('button', { class: 'primary', onclick: () => { if (!box.value.trim()) { msg.textContent = 'Type what Pawdrey should say first.'; return; } done(box.value); } }, 'Save answer'),
        el('button', { class: 'link', onclick: () => done(null) }, 'Skip'),
        el('button', { class: 'link', onclick: () => { close(); openTextThread({ client_id: r.client_id, phone: r.phone, name: r.name }); } }, 'Open conversation')), msg);
    return item;
  };
  const list = el('div', {}, ...rows.map(card));
  close = sheet('Pawdrey didn\'t get these', el('p', { class: 'muted' }, 'Saving an answer texts nobody. It\'s kept so Pawdrey can be taught to use it. To reply to the client, open the conversation.'), list);
}
async function openTextThread(t) {
  textThread = t;
  $('texts-list').hidden = true; $('texts-new').hidden = true; $('texts-thread').hidden = false;
  $('texts-title').textContent = t.name || t.phone;
  $('texts-thread').replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  const { data, error } = await db.rpc('staff_text_thread', { p_client: t.client_id, p_phone: t.client_id ? null : t.phone });
  if (error) { $('texts-thread').replaceChildren(el('p', { class: 'error' }, error.message)); return; }
  countTexts();
  const box = el('textarea', { rows: 3, placeholder: 'Type a text to ' + (t.name || t.phone) + '...', maxlength: 600 });
  const msg = el('p', { class: 'error' });
  let sending = false;   // a double tap sends once
  const send = async () => {
    if (sending) return;
    sending = true; msg.textContent = '';
    const { error: e } = await db.rpc('staff_send_text', { p_client: t.client_id, p_body: box.value });
    sending = false;
    if (e) { msg.textContent = e.message; return; }
    await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
    openTextThread(t);
  };
  const isAuto = (m) => Boolean(TEXT_KIND[m.template] || (m.template || '').startsWith('helper_'));
  const dayFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric' });
  const mWhen = (m) => new Date(m.sent_at || m.send_after || m.created_at);
  const bubbles = [];
  let lastDay = '';
  for (const m of (data || []).slice().reverse()) {
    const d = dayFmt.format(mWhen(m));
    if (d !== lastDay) { bubbles.push(el('div', { class: 'bubble-day' }, d === dayFmt.format(new Date()) ? 'Today' : d)); lastDay = d; }
    bubbles.push(oneBubble(m));
  }
  function oneBubble(m) { return el('div', { class: 'bubble ' + (m.direction === 'incoming' ? 'in' : 'out') + (isAuto(m) ? ' auto' : '') + (m.status === 'failed' ? ' failed' : '') },
    isAuto(m) ? el('div', { class: 'bubble-kind' }, 'Automatic · ' + (TEXT_KIND[m.template] || 'helper')) : null,
    m.body ? el('div', { class: 'bubble-text' }, m.body) : null,
    ...(Array.isArray(m.media) ? m.media : []).map((f) => /^image\//.test(f.type || '') || /\.(jpe?g|png|gif|webp|heic)(\?|$)/i.test(f.url)
      ? el('a', { href: f.url, target: '_blank', rel: 'noopener' }, el('img', { class: 'bubble-img', src: f.url, alt: 'Photo from client', loading: 'lazy' }))
      : el('a', { href: f.url, target: '_blank', rel: 'noopener', class: 'link' }, '📎 Open file')),
    el('div', { class: 'bubble-meta' }, whenFmt.format(new Date(m.sent_at || m.send_after || m.created_at)),
      m.direction === 'outgoing' ? ' · ' + (m.status === 'skipped' ? 'not sent: ' + (m.error || '') : (TEXT_STATUS[m.status] || m.status)) : ''),
    m.status === 'failed' ? el('div', { class: 'bubble-fix' },
      el('span', {}, m.error || ''),
      el('button', { class: 'link', onclick: async () => { await db.rpc('staff_retry_text', { p_id: m.id }); await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {}); openTextThread(t); } }, 'Try again'),
      el('button', { class: 'link', onclick: () => navigator.clipboard?.writeText(m.body) }, 'Copy the words')) : null); }
  const back = el('button', { class: 'link', onclick: () => openTexts() }, '‹ All texts');
  const tel = (t.phone || '').replace(/\D/g, '');
  $('texts-thread').replaceChildren(back,
    t.client_id && prefersCall.has(t.client_id) ? el('div', { class: 'call-first' }, callBadge(t.client_id),
      tel ? el('a', { class: 'd-btn', href: 'tel:' + tel }, '📞 Call') : null) : null,
    el('div', { class: 'bubbles' }, ...(bubbles.length ? bubbles : [el('p', { class: 'muted' }, 'No texts with this client yet.')])),
    t.client_id ? el('div', { class: 'text-compose' }, box, el('button', { class: 'primary', onclick: send }, 'Send text'), msg)
      : el('p', { class: 'muted' }, 'This number isn\'t a client on file. Reply from your phone, or add them as a client first.'));
  const list = $('texts-thread').querySelector('.bubbles'); list.scrollTop = list.scrollHeight;
}
$('open-texts').addEventListener('click', () => openTexts());
$('close-texts').addEventListener('click', closeFullScreens);
// Any other tab closes Texts / Learn first, then does its usual job.
for (const id of ['tab-today', 'open-clients', 'open-more'])
  $(id).addEventListener('click', () => { if (document.body.classList.contains('tabs-over')) closeFullScreens(); }, true);
setInterval(() => { if (me && !document.hidden) { countTexts(); countFamily(); } }, 60000);

// Called from an appointment: "Ready for pickup", or open that client's texts.
// Every button text: show the exact words first, then send.
async function sendTemplate(a, template, detail = null) {
  const { data: words, error: e1 } = await db.rpc('staff_preview_text', { p_client: a.client_id, p_template: template, p_appt: a.id, p_message: detail });
  if (e1) { tell(e1.message); return false; }
  if (!await ask('Send this text?\n\n' + words)) return false;
  const { error } = await db.rpc('staff_send_template', { p_client: a.client_id, p_template: template, p_appt: a.id, p_message: detail });
  if (error) { tell(error.message); return false; }
  await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
  return true;
}
async function textReady(a) { if (await sendTemplate(a, 'ready')) tell('Sent: ready for pickup.'); }
// A simple pop-up sheet (instead of browser pop-ups): title, content, a close button.
// Fees a client owes: mark one paid (e-Transfer, debit, credit or cash; nothing else) or waive it with a reason.
async function openFees(clientId, name, after) {
  const { data, error } = await db.from('balances').select('id, kind, amount, reason, created_at').eq('client_id', clientId).eq('status', 'open').order('created_at');
  if (error) { toast('Could not load fees: ' + error.message); return; }
  let close;
  const done = () => { close(); if (after) after(); };
  const rows = (data || []).map((f) => {
    const msg = el('p', { class: 'line' });
    const act = async (fn, args) => {
      const r = await db.rpc(fn, args);
      if (r.error) { msg.textContent = 'Could not save: ' + (r.error.hint || r.error.message); return; }
      toast('Saved'); done();
    };
    const paidBtns = el('div', { class: 'seg' }, ...PAY_METHODS
      .map(([v, t]) => el('button', { onclick: () => act('staff_fee_paid', { p_balance: f.id, p_method: v }) }, t)));
    const why = el('input', { placeholder: 'Reason to waive (required)' });
    return el('div', { class: 'd-box fee-box' },
      el('div', { class: 'd-row total' }, el('span', {}, (FEE_WORD[f.kind] || 'Fee') + ' · ' + shortDayFmt.format(new Date(f.created_at))), el('strong', {}, money(f.amount))),
      f.reason ? el('p', { class: 'line' }, f.reason) : null,
      el('p', { class: 'mini-label' }, 'Paid on its own? Tap how:'), paidBtns,
      el('div', { class: 'fee-waive' }, why, el('button', { class: 'secondary', onclick: () => act('staff_fee_waive', { p_balance: f.id, p_reason: why.value }) }, 'Waive')),
      msg);
  });
  close = sheet('💲 ' + (name || 'Client') + ' owes',
    rows.length ? el('div', {}, el('p', { class: 'line' }, 'Paying at their next visit? Leave it: it shows on that bill at cash out.'), ...rows)
      : el('p', {}, 'Nothing owing.'));
}
function sheet(title, ...kids) {
  const back = el('div', { class: 'sheet-back', onclick: (e) => { if (e.target === back) back.remove(); } });
  const close = () => back.remove();
  back.append(el('div', { class: 'sheet' },
    el('div', { class: 'sheet-head' }, el('h3', {}, calmTitle(title)), el('button', { class: 'sheet-x', 'aria-label': 'Close', onclick: close }, '✕')),
    ...kids));
  kitForm(back.querySelector('.sheet'));
  document.body.append(back);
  return close;
}
// ---------- App-style kit (SH-29 stage A, Ellice OK'd Dec 18): look only, every screen keeps its steps ----------
// Drop-downs become a tap row that opens a searchable picker (long lists) or a row of buttons (4 or fewer short
// choices). The real <select> stays underneath as the source of truth, so every screen works exactly as before.
// Text links used as buttons become outlined chips. Pickers built with searchPick / segPick are left as they are.
const KIT_SKIP = '.pick, .seg-pick';
const SELECT_VALUE = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value');
const SELECT_INDEX = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'selectedIndex');
function kitLabel(sel) {
  if (sel.getAttribute('aria-label')) return sel.getAttribute('aria-label');
  const lab = sel.closest('label');
  const own = lab ? [...lab.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent).join(' ').trim() : '';
  if (own) return own;
  // A small heading just above the list ("2. For", "Groomer") names the picker.
  let prev = sel.previousElementSibling;
  while (prev && prev.classList.contains('kit-hidden')) prev = prev.previousElementSibling;
  const near = prev && /^(P|H3|H4|LABEL|SPAN|STRONG)$/.test(prev.tagName) ? prev.textContent.replace(/^\d+\.\s*/, '').trim() : '';
  return near && near.length <= 40 ? near : 'Pick one';
}
function kitSelect(sel) {
  sel.dataset.kit = '1';
  if (sel.multiple || sel.size > 1) return;
  const wrap = el('div', { class: 'kit-select' });
  sel.after(wrap);
  sel.classList.add('kit-hidden');
  const pickChange = (v) => {
    if (sel.value === v) return;
    SELECT_VALUE.set.call(sel, v);
    sel.dispatchEvent(new Event('input', { bubbles: true }));
    sel.dispatchEvent(new Event('change', { bubbles: true }));
    draw();
  };
  function draw() {
    const opts = [...sel.options];
    const cur = sel.options[sel.selectedIndex];
    const short = opts.length > 1 && opts.length <= 4 && opts.every((o) => o.value !== '' && o.text.length <= 22);
    if (short) {
      wrap.replaceChildren(el('div', { class: 'kit-seg seg-pick', role: 'group', 'aria-label': kitLabel(sel) }, ...opts.map((o) => {
        const b = el('button', { type: 'button', class: o === cur ? 'on' : '', onclick: () => pickChange(o.value) }, o.text);
        b.disabled = o.disabled || sel.disabled;
        return b;
      })));
    } else {
      const b = el('button', { type: 'button', class: 'kit-pick' + (cur && cur.value === '' ? ' empty' : ''), onclick: () => kitPicker(sel, pickChange) },
        el('span', {}, cur ? cur.text : 'Pick one'), el('span', { class: 'kit-chev', 'aria-hidden': 'true' }, '›'));
      b.disabled = sel.disabled || !opts.length;
      wrap.replaceChildren(b);
    }
  }
  // Keep the look in step when a screen sets the value, swaps the options or disables the list.
  Object.defineProperty(sel, 'value', { configurable: true, get() { return SELECT_VALUE.get.call(this); }, set(v) { SELECT_VALUE.set.call(this, v); draw(); } });
  Object.defineProperty(sel, 'selectedIndex', { configurable: true, get() { return SELECT_INDEX.get.call(this); }, set(v) { SELECT_INDEX.set.call(this, v); draw(); } });
  new MutationObserver(draw).observe(sel, { childList: true, subtree: true, attributes: true, attributeFilter: ['disabled', 'hidden'] });
  sel.addEventListener('change', draw);
  draw();
}
function kitPicker(sel, pick) {
  const opts = [...sel.options].filter((o) => !(o.value === '' && o.disabled));
  const list = el('div', { class: 'kit-list' });
  const find = opts.length > 7 ? el('input', { type: 'search', class: 'kit-search', placeholder: 'Type to search', autocomplete: 'off' }) : null;
  let close;
  const show = () => {
    const q = (find?.value || '').trim().toLowerCase();
    const rows = [];
    let lastGroup = null;
    for (const o of opts.filter((x) => !q || x.text.toLowerCase().includes(q))) {
      const g = o.parentElement?.tagName === 'OPTGROUP' ? o.parentElement.label : null;   // keep the list's groups (e.g. Full grooms, Nails)
      if (g && g !== lastGroup) rows.push(el('div', { class: 'kit-group' }, g));
      lastGroup = g;
      rows.push(row(o));
    }
    function row(o) {
      const r = el('button', { type: 'button', class: 'kit-opt' + (o.value === sel.value ? ' on' : ''), onclick: () => { close(); pick(o.value); } },
        el('span', {}, o.text), o.value === sel.value ? el('span', { class: 'kit-check', 'aria-hidden': 'true' }, '✓') : null);
      r.disabled = o.disabled;
      return r;
    }
    list.replaceChildren(...(rows.length ? rows : [el('p', { class: 'muted kit-none' }, 'Nothing matches.')]));
  };
  if (find) find.addEventListener('input', show);
  show();
  close = sheet(kitLabel(sel), find, list);
  if (find && !matchMedia('(pointer: coarse)').matches) find.focus();
}
function kitUpgrade(root) {
  for (const s of root.querySelectorAll('select:not([data-kit])')) if (!s.closest(KIT_SKIP)) kitSelect(s);
  for (const b of root.querySelectorAll('button.link:not([data-kit])')) {
    if (b.closest(KIT_SKIP)) continue;
    b.dataset.kit = '1';
    const t = b.textContent.trim();
    if (/[›‹]/.test(t)) b.classList.add('kit-nav');           // "go somewhere" links stay links, just quieter
    else b.classList.add('kit-chip', ...(/^(✕ ?)?(remove|undo|delete)/i.test(t) ? ['kit-danger'] : []));
  }
}
let kitQueued = false;
new MutationObserver(() => {
  if (kitQueued) return;
  kitQueued = true;
  requestAnimationFrame(() => { kitQueued = false; kitUpgrade(document.body); });
}).observe(document.body, { childList: true, subtree: true });
kitUpgrade(document.body);
// App-style forms (SH-29 stage C, Ellice OK'd Dec 18): look only. Fields that sit one after another are grouped
// into one white card, and the sheet's main button (with its error line) stays pinned at the bottom while you scroll.
function kitForm(box) {
  let run = [];
  const flush = () => { if (run.length) { const card = el('div', { class: 'kit-fields' }); run[0].before(card); card.append(...run); } run = []; };
  for (const n of [...box.children]) {
    if (n.matches('label.mini-label') && n.querySelector('input:not([type=checkbox]):not([type=radio]), textarea, select')) run.push(n);
    else flush();
  }
  flush();
  const kids = [...box.children];
  const main = kids.filter((n) => n.matches('button.primary')).pop();
  if (!main) return;
  const after = kids.slice(kids.indexOf(main) + 1);
  if (!after.every((n) => n.matches('p.error, p.line:empty'))) return;   // only when the button really is the last thing
  const foot = el('div', { class: 'kit-foot' });
  main.before(foot);
  foot.append(...after, main);
}
// ---------- In-app "Are you sure?" and notice cards (SH-29 stage B, Ellice OK'd Dec 18) ----------
// Same words and the same yes/no as the browser pop-ups they replace, in the app's own look.
function askCard(text, buttons) {
  return new Promise((resolve) => {
    const [head, ...rest] = String(text).split('\n\n');
    const back = el('div', { class: 'sheet-back ask-back' });
    let done = false;
    const finish = (v) => { if (done) return; done = true; back.remove(); document.removeEventListener('keydown', onKey, true); resolve(v); };
    const onKey = (e) => { if (e.key === 'Escape') { e.stopPropagation(); finish(false); } };
    back.addEventListener('click', (e) => { if (e.target === back) finish(false); });
    document.addEventListener('keydown', onKey, true);
    back.append(el('div', { class: 'sheet ask-card', role: 'alertdialog', 'aria-modal': 'true' },
      el('h3', { class: 'ask-title' }, calmTitle(head)),
      rest.length ? el('p', { class: 'ask-body' }, rest.join('\n\n')) : null,
      el('div', { class: 'ask-btns' }, ...buttons.map(([label, value, cls]) => el('button', { class: cls, onclick: () => finish(value) }, label)))));
    document.body.append(back);
    back.querySelector('.ask-btns button')?.focus();
  });
}
// Replaces confirm(): resolves true for yes, false for no / tap outside / Esc.
function ask(text) {
  const okCancel = /\bOK = /.test(text);   // texts that explain "OK = … Cancel = …" keep those two words
  return askCard(text, [[okCancel ? 'OK' : 'Yes', true, 'primary'], [okCancel ? 'Cancel' : 'No, go back', false, 'secondary']]);
}
// Replaces alert(): a card with one OK button.
function tell(text) { return askCard(text, [['OK', true, 'primary']]); }
// Offer an earlier time: pick a real open time, see the exact text, send. Their YES moves them automatically.
async function textEarlier(a) {
  const item = a.appointment_items[0];
  const staffId = a.appointment_staff[0]?.staff_id;
  const ymd = (d) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(d));
  const today = ymd(new Date());
  const apptDay = ymd(a.starts_at);
  const dayIn = el('input', { type: 'date', value: today, min: today, max: apptDay });
  const times = el('div', { class: 'time-grid' });
  const preview = el('div');
  const msg = el('p', { class: 'error' });
  let close;
  const show = async () => {
    times.replaceChildren(el('p', { class: 'muted' }, 'Looking…')); preview.replaceChildren(); msg.textContent = '';
    const { data, error } = await db.rpc('available_starts', { p_pet: item.pet_id, p_service: item.service_id, p_day: dayIn.value, p_staff: staffId });
    const list = (data || []).filter((t) => new Date(t) < new Date(a.starts_at) && new Date(t) > new Date(Date.now() + 30 * 60000));
    if (error || !list.length) { times.replaceChildren(el('p', { class: 'muted' }, 'No earlier open times that day.')); return; }
    times.replaceChildren(...list.map((t) => el('button', { class: 'time-btn', onclick: async () => {
      times.querySelectorAll('.time-btn').forEach((b) => b.classList.remove('on'));
      const btn = [...times.children].find((b) => b.textContent === timeFmt.format(new Date(t))); btn?.classList.add('on');
      const p = await db.rpc('staff_offer_earlier', { p_appt: a.id, p_start: t, p_send: false });
      if (p.error) { msg.textContent = p.error.message; return; }
      preview.replaceChildren(el('div', { class: 'text-preview' }, p.data),
        el('button', { class: 'big-ok', onclick: async () => {
          const r = await db.rpc('staff_offer_earlier', { p_appt: a.id, p_start: t, p_send: true });
          if (r.error) { msg.textContent = r.error.message; return; }
          await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
          close(); toast('Sent. If they reply YES, they\'re moved automatically.');
        } }, 'Send this text'));
    } }, timeFmt.format(new Date(t)))));
  };
  dayIn.addEventListener('change', show);
  close = sheet('⏰ Offer an earlier time',
    el('p', { class: 'muted' }, 'Now booked: ' + dateFmt.format(new Date(a.starts_at)) + ' at ' + timeFmt.format(new Date(a.starts_at))),
    el('label', { class: 'mini-label' }, 'Day', dayIn), times, preview, msg);
  show();
}
// A short message that fades away (instead of alert()).
function toast(text) {
  const t = el('div', { class: 'toast' }, text);
  document.body.append(t);
  setTimeout(() => t.remove(), 3500);
}
// Offer texts (paste-in 95): "Due for a visit" is an offer, so it needs the client's yes
// (or a visit in the last 2 years and not asked yet). Greyed out with the reason otherwise.
async function offersFor(clientId) {
  const { data, error } = await db.rpc('staff_offers', { p_client: clientId });
  return error ? { ok: false, state: 'error' } : data;
}
function offersWhy(o) {
  return o.state === 'stopped' ? 'Offers off: they replied STOP'
    : o.state === 'error' ? 'Couldn\'t check offers. Try again.' : 'Offers off: they haven\'t said yes';
}
function dueVisitOpt(btn, clientId) {
  if (!btn) return null;
  btn.disabled = true;
  offersFor(clientId).then((o) => {
    if (o.ok) btn.disabled = false;
    else btn.append(el('small', { class: 'opt-why' }, offersWhy(o)));
  });
  return btn;
}
const offersDate = (d) => new Date(d.length === 10 ? d + 'T12:00:00' : d).toLocaleDateString('en-CA', { month: 'short', day: 'numeric', year: 'numeric' });
function offersLine(o) {
  return o.state === 'yes' ? 'Yes (they ticked it ' + offersDate(o.at) + ')'
    : o.state === 'implied' ? 'Yes until ' + offersDate(o.until) + ' (recent visit, not asked yet)'
    : o.state === 'no' ? 'No (since ' + offersDate(o.at) + ')'
    : o.state === 'stopped' ? 'Off (they replied STOP)'
    : o.state === 'error' ? 'Couldn\'t check' : 'No (not asked, no visit in 2 years)';
}
// Client page, Details: "Online booking" — block / unblock with a private reason (paste-in 102).
// Blocking only stops ONLINE booking (page, schedule, texts). Visits already booked stay; staff can still book.
function missedLine(m) {
  if (!m || !Number(m.total)) return 'None in the last 12 months';
  return m.total + ' in the last 12 months (' + [m.no_shows ? m.no_shows + ' no-show' + (m.no_shows > 1 ? 's' : '') : '',
    m.late ? m.late + ' late cancel' + (m.late > 1 ? 's' : '') + ' / move' + (m.late > 1 ? 's' : '') : ''].filter(Boolean).join(', ') + ')';
}
// 🗓 Scheduling profile (Dec 19): how this household can come in, so next year's schedule can be built strictest
// clients first. Staff only. "Suggested from past visits" fills the form; nothing is saved until Save.
const SP_DAYS = [['mon', 'Mon'], ['tue', 'Tue'], ['wed', 'Wed'], ['thu', 'Thu'], ['fri', 'Fri'], ['sat', 'Sat']];
const SP_TIMES = [['morning', 'Morning (9–12)'], ['midday', 'Midday (12–3)'], ['afternoon', 'Afternoon (3–5)'], ['evening', 'Evening (5 PM or later)']];
const SP_DAY_WORD = Object.fromEntries(SP_DAYS.map(([k]) => [k, { mon: 'Monday', tue: 'Tuesday', wed: 'Wednesday', thu: 'Thursday', fri: 'Friday', sat: 'Saturday', sun: 'Sunday' }[k]]));
function spTime(hhmm) {
  if (!hhmm) return '';
  const [h, m] = hhmm.split(':').map(Number);
  return (h % 12 || 12) + ':' + String(m).padStart(2, '0') + (h < 12 ? ' AM' : ' PM');
}
function scheduleProfileSection(c) {
  const box = el('div', {}, el('p', { class: 'muted' }, 'Loading...'));
  const sec = el('section', { class: 'd-box sp-box' }, el('h3', {}, '🗓 Scheduling profile'), box);
  (async () => {
    const [{ data: prof, error }, { data: pref }, sug] = await Promise.all([
      db.from('schedule_profiles').select('*').eq('client_id', c.id).maybeSingle(),
      db.from('client_preferences').select('days, how_often, notes, earliest_time, firm, spacing, holiday').eq('client_id', c.id).maybeSingle(),
      db.rpc('staff_schedule_suggest', { p_client: c.id })]);
    if (error) { box.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    const f = {
      days: new Set(prof?.days || []), times: new Set(prof?.times || []), usual: (prof?.usual_time || '').slice(0, 5),
      earliest: (prof?.earliest_time || '').slice(0, 5),
      firm: !!prof?.firm, often: prof?.how_often || '', spacing: prof?.spacing || '', holiday: prof?.holiday || '',
      dates: [...(prof?.set_dates || [])], notes: prof?.notes || '' };
    const chipSet = (opts, set) => el('div', { class: 'chips' }, ...opts.map(([k, label]) => {
      const b = el('button', { class: 'chip' + (set.has(k) ? ' on' : ''), type: 'button', 'aria-pressed': String(set.has(k)) }, label);
      b.addEventListener('click', () => { set.has(k) ? set.delete(k) : set.add(k); draw(); });
      return b;
    }));
    const pickOne = (opts, key) => el('div', { class: 'chips' }, ...opts.map(([k, label]) => {
      const b = el('button', { class: 'chip' + (String(f[key]) === String(k) ? ' on' : ''), type: 'button' }, label);
      b.addEventListener('click', () => { f[key] = String(f[key]) === String(k) ? '' : k; draw(); });
      return b;
    }));
    const msg = el('p', { class: 'status' });
    const draw = () => {
      const s = sug?.data;
      // What past visits say, in one line staff can accept.
      const sugBox = s && s.visits > 0 ? el('div', { class: 'sp-suggest' },
        el('div', { class: 'mini-label' }, 'Suggested from ' + s.visits + ' past visit' + (s.visits === 1 ? '' : 's') + ' (last 18 months)'),
        el('p', { class: 'line' }, 'Usually ' + (SP_DAY_WORD[s.topDay] || s.topDay) + (s.usualTime ? ' at ' + spTime(s.usualTime) : '')
          + ' (' + Math.round(s.dayShare * 100) + '% on that day)' + (s.howOften ? ', about every ' + s.howOften + ' weeks' : '')
          + (s.saturdays ? ', ' + s.saturdays + ' on Saturdays' : '') + (s.groomer ? ', mostly with ' + s.groomer : '') + '.'
          + (s.looksFirm ? ' Looks firm: same day and time nearly every visit.' : '')),
        (s.pets || []).length > 1 ? el('p', { class: 'muted' }, s.pets.map((p) => p.name + ': ' + (p.weeks ? 'every ' + p.weeks + ' wk' : 'no rhythm yet') + ', ' + p.visits + ' visits').join(' · ')) : null,
        el('button', { class: 'chip', type: 'button', onclick: () => {
          f.days = new Set(s.days || []); f.times = new Set(s.times || []); f.usual = s.usualTime || ''; if (s.earliestTime) f.earliest = s.earliestTime;
          if (s.howOften) f.often = s.howOften; if (s.looksFirm) f.firm = true;
          msg.textContent = 'Filled in from past visits. Check it, then Save.'; draw();
        } }, 'Use this'))
        : el('p', { class: 'muted' }, 'No visits in the last 18 months to suggest from.');
      const theirs = pref ? el('p', { class: 'muted' }, 'Their own answers at sign-up: '
        + ((pref.days || []).map((d) => (SP_DAY_WORD[d.day] || d.day) + (d.when?.length ? ' ' + d.when.map((w) => ({ after2: 'after 2' })[w] || w).join('/') : '')).join(', ') || 'any day')
        + (pref.how_often ? ' · ' + (pref.how_often === 'help' ? 'help me choose' : 'every ' + pref.how_often + ' weeks') : '')
        + (pref.earliest_time ? ' · not before ' + spTime(pref.earliest_time.slice(0, 5)) : '')
        + (pref.firm === true ? ' · only these times' : pref.firm === false ? ' · flexible' : '')
        + (pref.spacing ? ' · ' + (pref.spacing === 'exact' ? 'keep spacing exact' : 'a week either way is fine') : '')
        + (pref.holiday ? ' · if closed: ' + ({ same_week: 'another day that week', next_week: 'same day and time the week after', either: 'either' })[pref.holiday] : '')
        + (pref.notes ? ' · "' + pref.notes + '"' : '')) : null;
      const usual = el('input', { type: 'time', step: 900, value: f.usual });
      usual.addEventListener('change', () => { f.usual = usual.value; });
      const earliest = el('input', { type: 'time', step: 900, value: f.earliest });
      earliest.addEventListener('change', () => { f.earliest = earliest.value; draw(); });
      // Her rule (Dec 19): full grooms start by 3 PM (4 PM for a good, reliable client); later is nails and small services.
      const late = f.times.has('evening') || (f.earliest && f.earliest >= '15:00');
      const lateNote = late ? el('p', { class: 'muted' }, 'Late day: full grooms start by 3 PM (4 PM for a good, reliable client). Evenings are nails and small services only.') : null;
      const datesBox = el('div', { class: 'sp-dates' }, ...f.dates.map((d, i) => el('span', { class: 'badge-chip' },
        shortDate.format(new Date(d + 'T12:00:00Z')), ' ',
        el('button', { class: 'link', type: 'button', 'aria-label': 'Remove date', onclick: () => { f.dates.splice(i, 1); draw(); } }, '✕'))));
      const addDate = el('input', { type: 'date' });
      addDate.addEventListener('change', () => { if (addDate.value && !f.dates.includes(addDate.value)) { f.dates.push(addDate.value); f.dates.sort(); } draw(); });
      const notes = el('textarea', { rows: 2, maxlength: 1000, placeholder: 'e.g. every other Friday only, needs the same time' }, f.notes);
      notes.addEventListener('input', () => { f.notes = notes.value; });
      const save = el('button', { class: 'd-btn', type: 'button' }, prof ? 'Save changes' : 'Save profile');
      save.addEventListener('click', async () => {
        save.disabled = true; msg.textContent = 'Saving...';
        const row = { client_id: c.id, days: [...f.days], times: [...f.times], usual_time: f.usual || null, earliest_time: f.earliest || null, firm: f.firm,
          how_often: f.often ? Number(f.often) : null, spacing: f.spacing || null, holiday: f.holiday || null,
          set_dates: f.dates, notes: f.notes.trim() || null };
        const { error: e } = await db.from('schedule_profiles').upsert(row, { onConflict: 'client_id' });
        save.disabled = false;
        msg.textContent = e ? e.message : '✓ Saved.';
      });
      box.replaceChildren(...[sugBox, theirs,
        el('div', { class: 'mini-label' }, 'Days that work'), chipSet(SP_DAYS, f.days),
        el('div', { class: 'mini-label' }, 'Times that work'), chipSet(SP_TIMES, f.times),
        el('label', { class: 'mini-label' }, 'Can\'t arrive before (optional)'), earliest, lateNote,
        el('label', { class: 'mini-label' }, 'Usual start time (optional)'), usual,
        el('div', { class: 'mini-label' }, 'How firm is that?'),
        el('div', { class: 'chips' },
          el('button', { class: 'chip' + (f.firm ? ' on' : ''), type: 'button', onclick: () => { f.firm = true; draw(); } }, 'Only these days and times'),
          el('button', { class: 'chip' + (!f.firm ? ' on' : ''), type: 'button', onclick: () => { f.firm = false; draw(); } }, 'Best, but flexible')),
        el('div', { class: 'mini-label' }, 'How often'), pickOne([2, 3, 4, 5, 6].map((w) => [w, w + ' wk']), 'often'),
        el('div', { class: 'mini-label' }, 'Spacing'), pickOne([['exact', 'Keep it exact'], ['week_either', 'A week either way is OK']], 'spacing'),
        el('div', { class: 'mini-label' }, 'If we\'re closed on their day'),
        pickOne([['same_week', 'Another day that week'], ['next_week', 'Same day and time, week after'], ['either', 'Either is fine']], 'holiday'),
        el('div', { class: 'mini-label' }, 'Set dates (if they need specific dates)'), datesBox, addDate,
        el('div', { class: 'mini-label' }, 'Notes'), notes,
        el('div', { class: 'rc-buttons' }, save), msg,
        prof?.updated_at ? el('p', { class: 'muted' }, 'Last saved ' + shortDate.format(new Date(prof.updated_at))) : null].filter(Boolean));
    };
    draw();
  })();
  return sec;
}

function blockSection(c, name, after) {
  const fact = (label, value, cls = '') => el('div', { class: 'fact ' + cls }, el('span', {}, label), el('strong', {}, value || '—'));
  const box = el('section', { class: 'd-box' }, el('h3', {}, 'Online booking'), el('p', { class: 'muted' }, 'Checking…'));
  db.rpc('staff_block_status', { p_client: c.id }).then(({ data, error }) => {
    if (error) { box.replaceChildren(el('h3', {}, 'Online booking'), el('p', { class: 'error' }, error.message)); return; }
    const msg = el('p', { class: 'error' });
    const last = (data.history || []).find((h) => h.action === 'block');
    const facts = el('div', { class: 'facts' },
      fact('Status', data.blocked_at ? 'Blocked since ' + shortDate.format(new Date(data.blocked_at)) : 'Can book online'),
      data.blocked_at && last ? fact('Private reason', last.reason + (last.by ? ' (' + last.by + ')' : ''), 'wide') : null,
      fact('Missed visits', missedLine(data.missed), 'wide'));
    const record = (data.history || []).length ? el('details', { class: 'c-more-list' }, el('summary', {}, 'Block record (' + data.history.length + ')'),
      ...data.history.map((h) => el('div', { class: 'line-item small' },
        el('span', {}, el('b', {}, h.action === 'block' ? 'Blocked' : 'Unblocked'), ' · ' + h.reason),
        el('span', { class: 'muted' }, shortDate.format(new Date(h.at)) + (h.by ? ' · ' + h.by : ''))))) : null;
    const why = el('textarea', { rows: '2', placeholder: data.blocked_at ? 'Why unblock? (optional, private)' : 'Private reason (only staff see this)' });
    const form = el('div', { class: 'confirm', hidden: true }, why,
      el('p', { class: 'muted' }, data.blocked_at
        ? 'They can book online again right away.'
        : (c.first_name || 'They') + ' will see "please text or call us" when they try to book online. No reason is shown. Visits already booked stay until you review them.'),
      el('button', { class: data.blocked_at ? 'secondary' : 'danger', onclick: async () => {
        msg.textContent = '';
        const r = data.blocked_at
          ? await db.rpc('staff_unblock_client', { p_client: c.id, p_reason: why.value || null })
          : await db.rpc('staff_block_client', { p_client: c.id, p_reason: why.value });
        if (r.error) { msg.textContent = r.error.hint || r.error.message; return; }
        if (!data.blocked_at && r.data?.upcoming) tell(name + ' is blocked. ' + r.data.upcoming + (r.data.upcoming === 1 ? ' visit is' : ' visits are') + ' still booked: look at them on the Visits tab.');
        after();
      } }, data.blocked_at ? 'Unblock' : 'Block online booking'),
      el('button', { class: 'link', onclick: () => { form.hidden = true; open.hidden = false; } }, 'Never mind'), msg);
    const open = el('button', { class: 'd-btn', onclick: () => { form.hidden = false; open.hidden = true; why.focus(); } },
      data.blocked_at ? '✓ Unblock…' : '⛔ Block online booking…');
    box.replaceChildren(el('h3', {}, 'Online booking'), facts, record, open, form);
  });
  return box;
}

// More > Blocked clients: who's blocked (and why), plus "To review": 3+ missed visits in 12 months.
// The system never blocks anyone by itself.
// Photo yes list (Dec 20, Ellice: "keep list of who says yes"): families who said we may share photos of their pet.
async function showPhotoList() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading…'), closeBtn()));
  const { data, error } = await db.rpc('staff_photo_ok_list');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, error.message), closeBtn())); return; }
  const list = data || [];
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, '📷 Photo yes list'), closeBtn()),
    el('p', { class: 'muted' }, 'Families who said yes to sharing photos of their pet on our website and social media. They can untick it any time on their page, so check here before posting.'),
    el('section', { class: 'd-box' }, el('h3', {}, 'Said yes (' + list.length + ')'),
      ...(list.length ? list.map((x) => el('button', { class: 'c-visit', onclick: () => openClient(x.id, 'details') },
        el('span', { class: 'c-visit-when' }, x.name), el('span', { class: 'c-visit-what' }, x.pets || ''),
        el('span', { class: 'c-visit-end' }, x.since ? shortDate.format(new Date(x.since)) : ''))) : [el('p', { class: 'line' }, 'Nobody yet.')]))));
}
async function showBlocked() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading…'), closeBtn()));
  const { data, error } = await db.rpc('staff_blocked_list');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, error.message), closeBtn())); return; }
  const row = (x, sub, right) => el('button', { class: 'c-visit', onclick: () => openClient(x.id, 'details') },
    el('span', { class: 'c-visit-when' }, x.name), el('span', { class: 'c-visit-what' }, sub), el('span', { class: 'c-visit-end' }, right || ''));
  const blocked = data.blocked || [], review = data.review || [];
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, '⛔ Blocked clients'), closeBtn()),
    el('p', { class: 'muted' }, 'Blocked clients can\'t book online: they\'re asked to text or call. Tap a name to unblock or see the record.'),
    el('section', { class: 'd-box' }, el('h3', {}, 'Blocked (' + blocked.length + ')'),
      ...(blocked.length ? blocked.map((x) => row(x, 'Since ' + shortDate.format(new Date(x.since)) + ' · ' + (x.reason || ''),
        x.upcoming ? x.upcoming + ' booked' : '')) : [el('p', { class: 'line' }, 'Nobody is blocked.')])),
    el('section', { class: 'd-box' }, el('h3', {}, 'To review (' + review.length + ')'),
      el('p', { class: 'muted' }, '3 or more missed visits in the last 12 months (no-shows, cancels or moves with under 48 hours\' notice). Only a suggestion.'),
      ...(review.length ? review.map((x) => row(x, missedLine(x.missed))) : [el('p', { class: 'line' }, 'Nobody right now.')]))));
}

// Still needed (Dec 20): who still owes us what. Same checks as the client's own "Ready when you are" card.
// Booked clients first, soonest visit first. Tap a name to fill it in on their page, or ask them at drop-off.
const NEED_WORD = { phone: 'phone', email: 'email', address: 'address', emergency_contact: 'emergency contact',
  breed: 'breed', weight: 'weight', age: 'age', vet: 'vet clinic', rabies: 'rabies record' };
// Counts for Notifications › Still needed from clients (Ellice only, booked clients only, at most every 5 minutes).
let stillAt = 0;
async function loadStillCounts() {
  if (!me || isAcct() || !isLead() || Date.now() - stillAt < 300000) return;
  stillAt = Date.now();
  const { data, error } = await db.rpc('staff_still_needed');
  if (error) { stillAt = 0; return; }
  const booked = (data || []).filter((c) => c.next_visit && !personalClientIds.has(c.id));
  needs.still = {
    signup: booked.filter((c) => !c.signed_up).length,
    policies: booked.filter((c) => c.policies_needed).length,
    contact: booked.filter((c) => (c.client_missing || []).includes('emergency_contact') || (c.pets || []).some((p) => (p.missing || []).includes('vet'))).length,
  };
  drawNeeds();
}
async function showStillNeeded() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading…'), closeBtn()));
  const { data, error } = await db.rpc('staff_still_needed');
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, error.message), closeBtn())); return; }
  const people = (data || []).filter((c) => !personalClientIds.has(c.id));
  const booked = people.filter((c) => c.next_visit), others = people.filter((c) => !c.next_visit);
  const chips = (c) => {
    const out = [];
    if (!c.signed_up) out.push('not signed up');
    if (c.unknown) { out.push('open their page to check'); return out; }
    if (c.policies_needed) out.push('policies');
    for (const m of c.client_missing || []) out.push(NEED_WORD[m] || m);
    for (const p of c.pets || []) out.push(p.name + ': ' + (p.missing || []).map((m) => NEED_WORD[m] || m).join(', '));
    return out;
  };
  const row = (c) => el('button', { class: 'c-visit', onclick: () => openClient(c.id, 'details') },
    el('span', { class: 'c-visit-when' }, c.name || '(no name)'),
    el('span', { class: 'c-visit-what' }, chips(c).join(' · ')),
    el('span', { class: 'c-visit-end' }, c.next_visit ? shortDate.format(new Date(c.next_visit)) : ''));
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, 'Still needed'), closeBtn()),
    el('p', { class: 'muted' }, 'Clients fill these in themselves when they sign in. You can also fill them in on their page, or ask at drop-off. The list gets shorter as people sign up.'),
    el('section', { class: 'd-box' }, el('h3', {}, 'With a visit booked (' + booked.length + ')'),
      ...(booked.length ? booked.map(row) : [el('p', { class: 'line' }, 'Everyone with a visit booked is all set.')])),
    el('section', { class: 'd-box' }, el('h3', {}, 'Other active clients (' + others.length + ')'),
      ...(others.length ? others.map(row) : [el('p', { class: 'line' }, 'Nobody right now.')]))));
}

// Lesson interest (Dec 21): what they said yes to at the end of Skin School posts. Hidden when nothing.
const LESSON_FORMAT = { virtual: 'virtual', in_person: 'in person', guides: 'videos or guides' };
const lessonLine = (r) => r.topic + (r.formats?.length ? ' (' + r.formats.map((f) => LESSON_FORMAT[f] || f).join(', ') + ')' : '');
function lessonsFact(clientId) {
  const value = el('strong', {}, '');
  const box = el('div', { class: 'fact wide', hidden: true }, el('span', {}, '🎓 Interested in lessons'), value);
  db.from('lesson_interest').select('topic, formats').eq('client_id', clientId).order('created_at').then(({ data }) => {
    if (!data?.length) return;
    value.textContent = data.map(lessonLine).join(' · ');
    box.hidden = false;
  });
  return box;
}
// MORE > Lesson interest: every "Count me in", counted by topic. Visitor contact details only show with their consent.
async function showLessonInterest() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading…'), closeBtn()));
  const { data, error } = await db.from('lesson_interest')
    .select('topic, formats, species, client_id, first_name, contact, consent, created_at, clients ( first_name, last_name )')
    .order('created_at', { ascending: false }).limit(1000);
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, error.message), closeBtn())); return; }
  const rows = data || [];
  const topics = [...new Set(rows.map((r) => r.topic))].sort((a, b) => rows.filter((r) => r.topic === b).length - rows.filter((r) => r.topic === a).length);
  const count = (list, f) => list.filter((r) => (r.formats || []).includes(f)).length;
  const who = (r) => r.client_id ? el('button', { class: 'c-visit', onclick: () => openClient(r.client_id, 'details') },
      el('span', { class: 'c-visit-when' }, r.clients ? (r.clients.first_name + ' ' + (r.clients.last_name || '')).trim() : 'Client'),
      el('span', { class: 'c-visit-what' }, 'Client · ' + lessonLine(r)),
      el('span', { class: 'c-visit-end' }, shortDate.format(new Date(r.created_at))))
    : el('div', { class: 'line' }, (r.consent && r.contact ? (r.first_name || 'Visitor') + ' · ' + r.contact : 'Visitor (no contact details)')
      + ((r.species || []).length ? ' · ' + r.species.join(', ') : '') + (r.formats?.length ? ' · ' + r.formats.map((f) => LESSON_FORMAT[f] || f).join(', ') : '')
      + ' · ' + shortDate.format(new Date(r.created_at)));
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'c-title' }, el('h2', {}, 'Lesson interest'), closeBtn()),
    el('p', { class: 'muted' }, 'From the "Want us to show you how?" box at the end of some Skin School posts. Nothing is booked or paid. Only contact visitors who ticked the consent box, and every message needs a way to unsubscribe.'),
    ...(rows.length ? topics.map((t) => {
      const list = rows.filter((r) => r.topic === t);
      return el('section', { class: 'd-box' }, el('h3', {}, t + ' (' + list.length + ')'),
        el('p', { class: 'muted' }, 'Virtual ' + count(list, 'virtual') + ' · In person ' + count(list, 'in_person') + ' · Videos or guides ' + count(list, 'guides')),
        ...list.map(who));
    }) : [el('p', { class: 'line' }, 'Nobody yet.')])));
}

// Client page, Details: where they stand + "Turn offers off" (staff can never turn them on: only the client can say yes).
function offersFact(clientId) {
  const value = el('strong', {}, '…');
  const box = el('div', { class: 'fact wide' }, el('span', {}, 'Offer texts ("due for a visit")'), value);
  const draw = (o) => {
    value.textContent = offersLine(o);
    box.querySelector('.offers-off')?.remove();
    if (o.ok || o.state === 'implied') box.append(el('button', { class: 'd-btn offers-off', onclick: async () => {
      if (!await ask('Turn offer texts off for this client? Booking texts keep going. Only they can turn offers back on, from their page.')) return;
      const { data, error } = await db.rpc('staff_offers_off', { p_client: clientId });
      if (error) { tell(error.message); return; }
      draw(data);
    } }, 'Turn offers off'));
  };
  offersFor(clientId).then(draw);
  return box;
}
async function textDueVisit(a) { if (await sendTemplate(a, 'due_visit')) tell('Sent.'); }

// New text: find any client by name or phone, then open their conversation.
let textSearchTimer = null;
$('texts-search').addEventListener('input', () => {
  clearTimeout(textSearchTimer);
  const q = $('texts-search').value.trim();
  if (q.length < 2) { $('texts-found').replaceChildren(); return; }
  textSearchTimer = setTimeout(async () => {
    const digits = q.replace(/\D/g, '');
    let query = db.from('clients').select('id, first_name, last_name, phone, text_consent').eq('status', 'active').limit(8);
    if (digits.length >= 3) query = query.ilike('phone', '%' + digits.slice(-4) + '%');
    else {
      const [a, b] = q.split(/\s+/);
      query = b ? query.ilike('first_name', a + '%').ilike('last_name', b + '%')
                : query.or(`first_name.ilike.${a}%,last_name.ilike.${a}%`);
    }
    const { data } = await query.order('first_name');
    if ($('texts-search').value.trim() !== q) return;
    $('texts-found').replaceChildren(...(data || []).length ? data.map((c) => el('button', { class: 'text-row', onclick: () => {
        $('texts-search').value = ''; $('texts-found').replaceChildren();
        openTextThread({ client_id: c.id, phone: c.phone, name: [c.first_name, c.last_name].filter(Boolean).join(' ') });
      } },
      el('div', { class: 'text-row-top' }, el('strong', {}, [c.first_name, c.last_name].filter(Boolean).join(' ')), el('span', { class: 'muted' }, c.phone || 'no phone')),
      prefersCall.has(c.id) ? el('div', { class: 'text-row-body' }, '📞 Prefers a phone call') : null,
      c.text_consent ? null : el('div', { class: 'text-row-body' }, 'Text reminders are off for this client (you can still text them)')))
      : [el('p', { class: 'muted' }, 'No client found.')]);
  }, 250);
});

// Closed today (weather, emergency, a groomer off sick). Ellice, Dec 20: pets already with us must never be cancelled.
// Staff pick whole salon or one groomer, see the day's visits, and only the ticked ones are cancelled (no fee, "closed" text).
// Visits that already started, checked in or are ready can't be ticked; the database refuses them too.
async function closeThisDay() {
  if (!staffList.length) staffList = (await db.from('staff').select('id, display_name').eq('active', true).order('display_name')).data || [];
  const who = segPick([['', 'Whole salon'], ...staffList.map((s) => [s.id, s.display_name + ' only'])], '');
  const reason = el('input', { type: 'text', maxlength: '80', placeholder: 'e.g. snowstorm' });
  const list = el('div', { class: 'close-list' });
  const msg = el('p', { class: 'error' });
  const dayLabel = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'long', month: 'long', day: 'numeric' })
    .format(new Date(day + 'T12:00:00'));
  let rows = [];
  let shownFor = null;
  const draw = async () => {
    shownFor = who.value;
    list.replaceChildren(el('p', { class: 'muted' }, 'Looking…'));
    const { data, error } = await db.rpc('staff_close_day_preview', { p_day: day, p_staff: who.value || null });
    if (error) { list.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    rows = (data || []).map((v) => {
      const box = el('input', { type: 'checkbox' });
      box.checked = !!v.suggested; box.disabled = !v.can_close;
      const why = v.in_salon ? 'already here: never cancelled' : (v.started ? 'already started' : (v.shared ? 'shared with both groomers' : ''));
      return { v, box, node: el('label', { class: 'tick close-row' + (v.can_close ? '' : ' muted') }, box,
        el('span', {}, timeFmt.format(new Date(v.starts_at)) + ' · ' + (v.pets || 'Visit') + ' (' + v.client + ') · ' + (v.groomers || ''),
          why ? el('small', {}, ' · ' + why) : null)) };
    });
    list.replaceChildren(...(rows.length ? rows.map((r) => r.node) : [el('p', { class: 'muted' }, 'No booked visits that day. Closing just blocks the rest of the day.')]));
  };
  who.node.addEventListener('click', () => { if (who.value !== shownFor) draw(); });
  const close = sheet('Close ' + dayLabel,
    el('p', { class: 'line' }, 'Ticked visits are cancelled with no fee, never count against the family, and each family gets one "so sorry, we have to close today" text. The rest of the day is blocked so nobody books it online.'),
    el('p', { class: 'mini-label' }, 'Who is closing'), who.node,
    el('p', { class: 'mini-label' }, 'Short reason for the text'), reason,
    el('p', { class: 'mini-label' }, 'Visits that day (untick any to keep)'), list, msg,
    el('button', { class: 'primary', onclick: async () => {
      msg.textContent = '';
      if (!reason.value.trim()) { msg.textContent = 'Add a short reason for the text.'; return; }
      const ids = rows.filter((r) => r.box.checked && !r.box.disabled).map((r) => r.v.id);
      const kept = rows.filter((r) => !r.box.checked || r.box.disabled).length;
      if (!await ask('Cancel ' + ids.length + ' visit(s) and text those families (' + reason.value.trim() + ')?' + (kept ? '\n\n' + kept + ' visit(s) stay booked.' : ''))) return;
      const { data, error } = await db.rpc('staff_close_day', { p_day: day, p_reason: reason.value.trim(), p_staff: who.value || null, p_appointments: ids });
      if (error) { msg.textContent = error.message; return; }
      await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
      close();
      tell(data + ' visit(s) cancelled and texted. The rest of the day is blocked; remove that personal time on the calendar to open it again.');
      load();
    } }, 'Close and text'));
  draw();
}
$('close-day').addEventListener('click', closeThisDay);

// =====================================================================
// Staff HOME (screen 2, Dec 11): see the day at a glance.
// One "Needs you" row · a one-line day summary (+ heads up) · Next up card · tomorrow peek ·
// a small shared to-do list · the floating + (new appointment, personal time, message, to-do).
// Nothing here saves, moves or cancels anything by itself: every button opens the screens that already exist.
// =====================================================================
// What's waiting for me (Dec 17): counts feed the red badge on MORE; the list is More › Notifications.
// Ellice sees everything (Shauntra's too, so she can clear them for her); Shauntra sees only her own.
// Unread texts are the count on the TEXT tab. Nothing here saves anything by itself: each row opens the screen that does.
const needs = { texts: [], textUnread: 0, textFailed: 0, requests: 0, rabies: 0, rabiesMissing: 0, rabiesFour: 0, cash: null, notes: [], todos: [], health: [], care: 0, still: null };
const cut = (t, n) => { t = String(t || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n - 1) + '…' : t; };
const cashTotal = () => { const c = needs.cash; return c ? c.n + c.m + c.r + c.k : 0; };
function notifCount() {
  return (needs.health || []).length + (isLead() && needs.textFailed ? 1 : 0) + (needs.notes || []).length + (needs.requests || 0)
    + (needs.rabies ? 1 : 0) + (needs.rabiesMissing ? 1 : 0) + (needs.rabiesFour ? 1 : 0) + (cashTotal() ? 1 : 0) + (needs.addOns ? 1 : 0) + (needs.orders ? 1 : 0) + (needs.pickups ? 1 : 0) + (needs.care ? 1 : 0) + (needs.words ? 1 : 0) + (needs.acct ? 1 : 0) + (needs.todos || []).length;
}
function drawNeeds() {
  if (!me) return;
  const n = notifCount();
  for (const id of ['more-count', 'notif-count']) { $(id).hidden = !n; $(id).textContent = n || ''; }
  if (!$('notifs').hidden && !$('more-page').hidden) drawNotifs();
}
function drawNotifs() {
  // Calm Notifications (Ellice OK'd Dec 18; regrouped Dec 20): Right now, Clients asked, Money, Still needed from clients,
  // Notes, To-do. One line per item, red only for urgent things, empty groups hidden. Every button opens the same screen it did before.
  const box = $('notif-list');
  if (!box || !me) return;
  const groups = { now: [], asked: [], money: [], still: [], notes: [], todo: [] };
  const btn = (label, go) => el('button', { class: 'notif-go', onclick: go }, label);
  const item = (g, icon, tone, title, count, sub, ...buttons) => groups[g].push(el('div', { class: 'notif ' + tone },
    el('span', { class: 'notif-ic' }, ico(icon)),
    el('div', { class: 'notif-text' }, el('strong', {}, title, count ? el('span', { class: 'notif-n' }, String(count)) : null), sub ? el('span', {}, sub) : null),
    el('div', { class: 'notif-btns' }, ...buttons)));
  if (isLead()) {
    for (const h of needs.health || []) item('now', 'alert', 'urgent', 'Something is broken', 0, h.text,
      btn(h.go ? 'Open' : 'Details', () => (h.go === 'texts' ? openTexts() : h.go === 'requests' ? openRequests() : ($('health-banner').classList.add('open'), checkHealth(), window.scrollTo({ top: 0 })))));
    if (needs.textFailed) item('now', 'text', 'urgent', 'Texts not sent', needs.textFailed, 'Open Texts to try again.', btn('Open', () => openTexts()));
  }
  if (needs.rabiesMissing) item('now', 'alert', 'urgent', 'No rabies info', needs.rabiesMissing,
    'No rabies record at all' + (isLead() ? '' : ' on your visits') + ', next 2 weeks', btn('Open', () => openRabiesList()));
  if (needs.rabiesFour) item('still', 'here', 'red', 'Turning 4 months', needs.rabiesFour, 'Young pets, next 2 weeks: ask for rabies', btn('Open', () => openRabiesList()));
  if (needs.rabies) item('still', 'verify', 'red', 'Rabies to verify', needs.rabies, (isLead() ? 'Pets' : 'Pets on your visits') + ' in the next 2 weeks', btn('Open', () => openRabiesList()));
  if (needs.requests) item('asked', 'text', '', 'Client requests', needs.requests, 'Waiting for an answer', btn('Open', () => openRequests()));
  if (needs.addOns) item('asked', 'book', '', 'Add-on requests', needs.addOns, 'Clients asked to add something to a visit', btn('Open', () => openAddOnAsks()));
  if (needs.pickups) item('now', 'ready', '', 'Waiting for pickup', needs.pickups, 'Past their pickup time today', btn('Open', () => { closePages(); $('go-today').click(); }));
  if (needs.orders) item('asked', 'book', '', 'Product orders', needs.orders, 'Take-home orders to get ready', btn('Open', () => openProductOrders()));
  if (needs.care) item('asked', 'client', '', 'Care Within Reach', needs.care, 'Applications, accepted offers to book, reviews due', btn('Open', () => openCare()));
  if (needs.acct) item('asked', 'notes', '', 'From your accountant', needs.acct, 'Something she needs, or something missing', btn('Open', () => openAccountantNotes()));
  if (needs.words) item('asked', 'text', '', 'Words from our clients', needs.words, 'New, or waiting for you to decide', btn('Open', () => openWords()));
  const st = needs.still;
  if (st && st.signup) item('still', 'client', '', 'Not signed up yet', st.signup, 'Clients with a visit booked who haven\'t set up the site', btn('Open', () => showStillNeeded()));
  if (st && st.policies) item('still', 'client', '', 'Policies not accepted', st.policies, 'Booked clients: asked on their next sign-in', btn('Open', () => showStillNeeded()));
  if (st && st.contact) item('still', 'client', '', 'Missing vet or contact', st.contact, 'Vet clinic or emergency contact: fill in at drop-off', btn('Open', () => showStillNeeded()));
  const c = needs.cash;
  if (cashTotal()) {
    const parts = [c.n ? c.n + ' visit' + (c.n === 1 ? '' : 's') + ' to cash out' : '', c.m ? c.m + ' e-Transfer' + (c.m === 1 ? '' : 's') + ' to check' : '',
      c.r ? c.r + ' auto-match' + (c.r === 1 ? '' : 'es') + ' to review' : '', c.k ? c.k + ' e-Transfer' + (c.k === 1 ? '' : 's') + ' not received' : ''].filter(Boolean);
    item('money', 'cashout', '', 'Cash out', 0, parts.join(' · ') + ' (last 2 weeks)', btn('Open', () => showToClose()));
  }
  // The 6 pm "still not closed" reminders (automatic, no author) fold into one line; Got it clears them all.
  const nudges = (needs.notes || []).filter((m) => !m.author_id && /still not closed/.test(m.body || ''));
  if (nudges.length) item('money', 'cashout', '', 'Visits not closed', nudges.length,
    nudges.length === 1 ? '1 end-of-day reminder' : nudges.length + ' end-of-day reminders',
    btn('Open', () => showToClose()),
    btn('Got it', async (ev) => { ev.target.disabled = true; await Promise.all(nudges.map((m) => db.rpc('ack_staff_message', { p_id: m.id }))); loadMessages(); }));
  for (const m of (needs.notes || []).filter((x) => !nudges.includes(x))) {
    const from = m.author?.display_name;
    const body = calmTitle(m.body || '');
    // Automatic notes say what happened ("New client booked online") instead of "NOTE FROM STAFF".
    const cut2 = from ? -1 : body.indexOf(': ');
    const title = from ? (m.urgent ? 'Urgent from ' : 'From ') + from : cut2 > 0 && cut2 < 45 ? body.slice(0, cut2) : 'Automatic note';
    const sub = from ? m.body : cut2 > 0 && cut2 < 45 ? body.slice(cut2 + 2) : body;
    // Missed calls, voicemails and texted call requests get a Call back button that opens the phone's dialer.
    const callBack = !from && CALL_NOTE.test(m.body || '') ? (m.body.match(/\+1\d{10}/) || [])[0] : null;
    item('notes', from ? 'notes' : callBack ? 'text' : 'client', (m.urgent ? 'urgent ' : '') + (from === 'Shauntra' ? 'from-shauntra' : from ? 'from-ellice' : ''), title, 0, sub,
      callBack ? btn('Call back', () => { location.href = 'tel:' + callBack; }) : null,
      btn('Got it', () => clearNote(m)));
  }
  for (const t of needs.todos || []) item('todo', 'ready', '', t.title, 0, '', btn('Open', () => openTodos()));
  const group = (title, list) => (list.length ? [el('h3', { class: 'notif-group' }, title, el('small', {}, String(list.length))), el('div', { class: 'notif-box' }, ...list)] : []);
  const all = [...group('Right now', groups.now), ...group('Clients asked', groups.asked), ...group('Money', groups.money),
    ...group('Still needed from clients', groups.still), ...group('Notes', groups.notes), ...group('To-do', groups.todo)];
  box.replaceChildren(...(all.length ? all : [el('p', { class: 'need-none' }, 'All caught up.')]),
    el('div', { class: 'notif-tools' },
      el('button', { class: 'link', onclick: () => showToClose() }, isLead() ? 'Full cash out list (older too)' : 'Your cash out list'),
      el('button', { class: 'link', onclick: () => openDoneLately() }, 'Done lately'),
      el('button', { class: 'link', onclick: () => openRabiesList() }, 'Rabies list'),
      el('button', { class: 'link', onclick: () => openTodos() }, '+ Add a to-do')));
}

// 🎂 A pet's birthday within 3 days of the day showing (birth dates on file only).
function birthdayNear(p, d) {
  if (!p?.birth_date) return null;
  const md = p.birth_date.slice(5);
  for (let i = -3; i <= 3; i++) {
    const x = addDays(d, i);
    if (x.slice(5) === md) return i === 0 ? 'today' : new Intl.DateTimeFormat('en-CA', { weekday: 'short', timeZone: 'UTC' }).format(new Date(x + 'T12:00:00Z'));
  }
  return null;
}
const petLabel = (p) => (p ? petIcon(p.species) + ' ' + p.name + (birthdayNear(p, day) ? ' 🎂' : '') : '');

let homeToken = 0;
async function drawHome(rows) {
  const token = ++homeToken;
  const isToday = day === todayInToronto();
  loadTodos();
  loadAddOnAsks();
  loadWordsCount();
  loadAccountantCount();
  loadCareCount();
  loadProductOrders();
  loadStillCounts();
  // Late pickup (Dec 19): pets still here after their pickup time today.
  needs.pickups = isToday ? (rows || []).filter((a) => a.status === 'booked' && a.pickup_due_at && !a.picked_up_at
    && new Date(a.pickup_due_at) < new Date()).length : 0;
  drawNeeds();
  // Tomorrow peek, under the day (the day summary and Next up card were dropped, Ellice Dec 17): "Tomorrow: 5 visits · first 8:30 a.m. · 1 first visit".
  const peek = $('next-day-peek');
  const nd = addDays(day, 1);
  const { data: nx } = await db.from('appointments').select('id, client_id, starts_at, status, appointment_items ( description, pet_id, services ( category ) ), appointment_staff ( staff_id )')
    .gte('starts_at', torontoMidnight(nd).toISOString()).lt('starts_at', torontoMidnight(addDays(nd, 1)).toISOString())
    .eq('status', 'booked').order('starts_at');
  if (token !== homeToken) return;
  const nRows = notPersonal((nx || []).filter((a) => !showMine || a.appointment_staff.some((s) => s.staff_id === me.id)));
  await markNews(nRows, torontoMidnight(nd).toISOString());
  const nNew = new Set(nRows.filter((a) => newsOf(a)?.client).map((a) => a.client_id)).size;
  const nPet = nRows.filter((a) => newsOf(a) && !newsOf(a).client).length;
  if (token !== homeToken) return;
  const ndName = isToday ? 'Tomorrow' : new Intl.DateTimeFormat('en-CA', { weekday: 'short', month: 'short', day: 'numeric', timeZone: 'UTC' }).format(new Date(nd + 'T12:00:00Z'));
  peek.hidden = false;
  peek.replaceChildren(el('button', { class: 'peek-btn', onclick: () => $('next').click() },
    el('strong', {}, ndName + ': '),
    nRows.length ? [nRows.length + (nRows.length === 1 ? ' visit' : ' visits'), 'first ' + timeFmt.format(new Date(nRows[0].starts_at)),
      nNew ? nNew + (nNew === 1 ? ' first visit' : ' first visits') : '', nPet ? nPet + (nPet === 1 ? ' new pet' : ' new pets') : ''].filter(Boolean).join(' · ') : 'nothing booked',
    el('span', { class: 'chev', 'aria-hidden': 'true' }, ' ›')));
}

// ☑ To-do list: one-off reminders for things the system can't know. Uses the existing staff-only "tasks"
// table (one-off = no repeat). Ticking one off keeps it (inactive, with the date); nothing is deleted.
async function loadTodos() {
  if (!me) return;
  const { data, error } = await db.from('tasks').select('id, title, assigned_to, notes, created_at')
    .is('every_days', null).eq('active', true).order('created_at');
  needs.todos = error ? [] : (data || []).filter((t) => !t.assigned_to || t.assigned_to === me.id);
  drawNeeds();
}
let todosBack = null;
async function openTodos() {
  await loadTodos();
  todosBack?.remove();
  const msg = el('p', { class: 'error' });
  const input = el('input', { placeholder: 'e.g. Order Soos cream', maxlength: '200' });
  let forWho = 'both';
  const seg = el('div', { class: 'seg todo-who' }, ...[['both', 'Both of us'], ['me', 'Just me']].map(([v, t]) =>
    el('button', { class: v === forWho ? 'on' : '', onclick: (e) => { forWho = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
  const add = async () => {
    const title = input.value.trim();
    if (!title) { msg.textContent = 'Type the to-do first.'; return; }
    const { error } = await db.from('tasks').insert({ title, every_days: null, priority: 'medium', assigned_to: forWho === 'me' ? me.id : null, notes: 'Added by ' + me.display_name, active: true });
    if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
    openTodos();
  };
  input.addEventListener('keydown', (e) => { if (e.key === 'Enter') add(); });
  const rows = needs.todos.map((t) => el('div', { class: 'todo-row' },
    el('button', { class: 'todo-tick', 'aria-label': 'Done: ' + t.title, onclick: async () => {
      const { error } = await db.from('tasks').update({ active: false, last_done: todayInToronto() }).eq('id', t.id);
      if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
      toast('✓ Done: ' + cut(t.title, 40)); openTodos();
    } }, '○'),
    el('span', { class: 'todo-text' }, t.title,
      el('small', {}, [t.assigned_to ? 'just me' : 'both', (t.notes || '').replace(/^Added by /, 'from ')].filter(Boolean).join(' · ')))));
  sheet('☑ To-do list',
    rows.length ? el('div', { class: 'todo-list' }, ...rows) : el('p', { class: 'muted' }, 'Nothing on the list. 🎉'),
    el('div', { class: 'todo-add' }, input, seg, el('button', { class: 'primary', onclick: add }, '+ Add to-do')), msg,
    el('p', { class: 'line' }, 'Tap ○ when it\'s done. Only staff see this list.'));
  todosBack = document.body.lastElementChild;
  input.focus();
}

// ➕ The floating button: start something new, from anywhere on Home.
$('fab').addEventListener('click', () => {
  const other = teamList.find((m) => m.id !== me.id)?.display_name || 'the other groomer';
  let close = () => {};
  const go = (fn) => () => { close(); fn(); };
  const big = (emoji, label, fn) => el('button', { class: 'fab-choice', onclick: go(fn) }, el('span', { 'aria-hidden': 'true' }, emoji), label);
  close = sheet('Add',
    el('p', { class: 'line' }, 'For ' + $('date-label').textContent + ' (use the arrows to change the day).'),
    el('div', { class: 'fab-grid' },
      big('📅', 'New appointment', () => { $('new-appt').click(); $('booking').scrollIntoView({ behavior: 'smooth' }); }),
      big('🕒', 'Personal time', () => { $('new-personal').click(); setTimeout(() => $('personal').scrollIntoView({ behavior: 'smooth' }), 50); }),
      big('✉', 'Message ' + other, () => $('open-message').click()),
      big('☑', 'To-do', () => openTodos())));
});
