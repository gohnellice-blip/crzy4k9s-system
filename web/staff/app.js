// Crzy4k9s staff screens, part 1: sign in, the day's schedule, one-tap Start and Done.
// The publishable (anon) key below is meant to be public: what each person can see
// is enforced by the database's access rules, not by hiding this key.
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_KEY, TEST_MODE } from '../config.js';

if (SUPABASE_KEY.startsWith('PASTE')) {
  document.body.append(Object.assign(document.createElement('p'), { textContent: 'Setup step missing: the Supabase key has not been added yet.', className: 'error' }));
  throw new Error('Supabase key missing');
}
const db = createClient(SUPABASE_URL, SUPABASE_KEY);
const TZ = 'America/Toronto';
const $ = (id) => document.getElementById(id);

let me = null;          // { id, display_name }
let teamList = [];      // active staff [{ id, display_name }] (for 🤝 helped)
let day = todayInToronto();
// Remembered on this phone/computer between visits (falls back quietly if storage is blocked).
const saved = (k, d) => { try { return localStorage.getItem('c4k9.' + k) ?? d; } catch { return d; } };
const remember = (k, v) => { try { localStorage.setItem('c4k9.' + k, v); } catch { /* ignore */ } };
let showMine = saved('showMine', 'true') === 'true';
let personalToday = []; // personal time on the day showing
let personalClientIds = new Set(); // staff's own "personal" client records
let firstVisitClients = new Set(); // clients with no completed visit before this day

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
$('open-prices').addEventListener('click', () => showPriceChanges());
$('sign-out').addEventListener('click', async () => { await db.auth.signOut(); me = null; show('login'); });

async function enter() {
  const { data: { user } } = await db.auth.getUser();
  const { data: staff, error } = await db.from('staff').select('id, display_name, can_track_others').eq('id', user.id).maybeSingle();
  if (error || !staff) {
    await db.auth.signOut();
    $('login-error').textContent = error
      ? 'Signed in, but the staff list could not be read (' + error.message + '). Send Claude a screenshot of this.'
      : 'This login (' + user.email + ') is not set up as staff.';
    $('login-error').hidden = false; show('login'); return;
  }
  me = staff;
  teamList = (await db.from('staff').select('id, display_name').eq('active', true).order('display_name')).data || [];
  const ps = await db.from('staff').select('personal_client_id');
  personalClientIds = new Set((ps.data || []).map((r) => r.personal_client_id).filter(Boolean));
  drawKey();
  loadMessages();
  countTexts();
  await loadWorkDays();
  $('who').textContent = 'Signed in as ' + me.display_name;
  show('day');
  await load();
}

// ---------- the day ----------
$('prev').addEventListener('click', () => { day = view === 'month' ? addMonths(day, -1) : addDays(day, -1); $('booked-banner').hidden = true; load(); });
$('next').addEventListener('click', () => { day = view === 'month' ? addMonths(day, 1) : addDays(day, 1); $('booked-banner').hidden = true; load(); });
$('today').addEventListener('click', () => { day = todayInToronto(); load(); });
$('show-mine').addEventListener('click', () => { showMine = true; remember('showMine', true); load(); });
$('show-all').addEventListener('click', () => { showMine = false; remember('showMine', false); load(); });
// Testing only: hidden once test mode is off (config.js), and asks first.
$('test-tools').hidden = !TEST_MODE;
$('make-test').addEventListener('click', async () => {
  if (!confirm('Add pretend TEST appointments to ' + day + '? They show on the real calendar until removed.')) return;
  $('status').textContent = 'Adding test appointments...';
  const { data, error } = await db.rpc('create_test_day', { p_day: day });
  $('status').textContent = error ? 'Could not add test appointments: ' + error.message
    : data === 0 ? 'This day already has test appointments.' : 'Added ' + data + ' test appointments.';
  load();
});

async function load() {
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
  $('view-month').classList.toggle('on', view === 'month');
  $('tab-today').classList.toggle('on', view !== 'month');
  $('day-style').hidden = view === 'month';
  $('month').hidden = view !== 'month';
  document.querySelector('.key-box').hidden = view === 'month';
  if (view === 'month') {
    $('timeline').hidden = true; $('list').hidden = true; $('empty').hidden = true;
    $('day-summary').hidden = true; $('next-up').hidden = true; $('next-day-peek').hidden = true;
    $('date-label').textContent = monthFmt.format(torontoMidnight(day.slice(0, 8) + '01').getTime() + 12 * 3600000);
    await drawMonth();
    countRequests();
    return;
  }
  const from = torontoMidnight(day).toISOString();
  const to = torontoMidnight(addDays(day, 1)).toISOString();
  const { data, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes, arrived_at, ready_at, picked_up_at,
             clients ( first_name, last_name, phone ),
             appointment_items ( description, quoted_price, final_price, planned_minutes, pets ( name, species, birth_date, pet_care_notes ( kind ) ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) ),
             visit_help ( staff_id, started_at, ended_at )`)
    .gte('starts_at', from).lt('starts_at', to)
    .in('status', ['booked', 'done'])
    .order('starts_at');
  if (error) { $('status').textContent = 'Could not load the day: ' + error.message; return; }
  const off = await db.from('time_off').select('id, staff_id, starts_at, ends_at, reason, staff ( display_name )')
    .lt('starts_at', to).gt('ends_at', from).order('starts_at');
  const offAll = (off.data || []).filter((t) => !showMine || t.staff_id === me.id);
  // A whole day off (8+ hours) or a day someone never works (Sundays, Shauntra's Saturdays) shows as CLOSED, not as times.
  const fullDay = (t) => minutesBetween(t.starts_at, t.ends_at) >= 480
    || (new Date(t.starts_at) <= new Date(from) && new Date(t.ends_at) >= new Date(to));
  personalToday = offAll.filter((t) => !fullDay(t));
  closedToday = closedNames(day, offAll.filter(fullDay), data);
  const ids = [...new Set(data.map((a) => a.client_id))];
  firstVisitClients = new Set();
  if (ids.length) {
    const seen = await db.from('appointments').select('client_id').in('client_id', ids).eq('status', 'done').lt('starts_at', from);
    const had = new Set((seen.data || []).map((r) => r.client_id));
    firstVisitClients = new Set(ids.filter((id) => !had.has(id)));
  }
  const isMine = (a) => a.appointment_staff.some((s) => s.staff_id === me.id);
  const rows = showMine ? data.filter(isMine) : data;
  $('timeline').hidden = view !== 'timeline';
  $('list').hidden = view !== 'list';
  drawClosed();
  // "Mine" still shows the other groomer's visits as small rows (so 🤝 I helped is one tap away).
  if (view === 'timeline') { drawTimeline(rows); $('empty').hidden = rows.length + personalToday.length + closedToday.length > 0; }
  else render(rows, showMine ? data.filter((a) => !isMine(a)) : []);
  drawHome(rows);
  countRequests();
  countToClose();
}

// ---------- CLOSED days ----------
let closedToday = []; // [{ name, why }]
let workDays = null;  // name -> Set of weekdays (0 = Sunday) they normally work
async function loadWorkDays() {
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
      el('div', { class: 'pet' }, pets || 'No pet listed', el('span', { class: 'chev', 'aria-hidden': 'true' }, '›')),
      ...a.appointment_items.map((i) => el('div', { class: 'svc' }, i.description)),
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
    .select(`id, client_id, starts_at, ends_at, status, notes, arrived_at, ready_at, picked_up_at,
             clients ( id, first_name, last_name, phone ),
             appointment_items ( description, quoted_price, final_price, planned_minutes, pet_id, service_id, pets ( id, name, species, pet_care_notes ( kind ) ) ),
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
  const badges = [
    rw.data?.member ? el('span', { class: 'badge-chip vip' }, '⭐ VIP' + (rw.data.pass_ready ? ' · pass unused' : '')) : null,
    owing > 0 ? el('span', { class: 'badge-chip money' }, '💲 Owes ' + money(owing)) : null,
    firstVisitClients.has(a.client_id) ? el('span', { class: 'badge-chip new' }, '🆕 First visit') : null,
    noteCount ? el('span', { class: 'badge-chip notes' }, '📌 ' + noteCount + (noteCount === 1 ? ' note' : ' notes')) : null,
  ].filter(Boolean);
  const digits = (c.phone || '').replace(/\D/g, '');
  let close = () => {};
  const full = (which) => { close(); if (which) openPanelFor = { id: a.id, which }; openDetail(a.id); };
  const icon = (emoji, label, onclick, extra = {}) => el('button', { class: 'sheet-icon', onclick, ...extra }, el('span', { 'aria-hidden': 'true' }, emoji), label);
  const booked = a.status === 'booked';
  const contact = el('div', { class: 'sheet-contact', hidden: true },
    digits ? el('a', { class: 'd-btn', href: 'tel:' + digits }, '📞 Call ' + (c.phone || '')) : el('p', { class: 'muted' }, 'No phone number on file.'),
    digits ? el('button', { class: 'd-btn', onclick: () => { close(); openTexts({ client_id: a.client_id, phone: c.phone, name }); } }, '💬 Text') : null);
  const icons = el('div', { class: 'sheet-icons' },
    booked ? icon('↪', 'Move', () => full('move')) : null,
    booked ? icon('✖', 'Cancel', () => full('cancel')) : null,
    icon('📝', 'Notes', () => { close(); openNoteSheet({ client: { id: a.client_id, ...c }, pets, appt: a }, () => openSheet(a.id)); }),
    icon('📞', 'Contact', () => { contact.hidden = !contact.hidden; }),
    a.appointment_items.some((i) => i.pet_id) ? icon('🔁', 'Book again', () => { close(); bookAgain(a); }) : null);
  const steps = stepsBox(a, () => { close(); load(); openSheet(a.id); });
  close = sheet(pets.map((p) => petIcon(p.species) + ' ' + p.name).join('  ·  ') || 'Visit',
    el('p', { class: 'sheet-when' }, dateFmt.format(new Date(a.starts_at)) + ' · ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
    el('p', { class: 'sheet-who' }, el('button', { class: 'link', onclick: () => { close(); openClient(a.client_id); } }, name || 'Client'),
      ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
        .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n))),
    el('p', { class: 'line' }, a.appointment_items.map((i) => i.description).join(' + ')),
    badges.length ? el('div', { class: 'sheet-badges' }, ...badges) : null,
    steps, icons, contact,
    booked ? el('div', { class: 'small-actions sheet-more-actions' },
      el('button', { class: 'mini', onclick: () => full('noshow') }, 'No-show'),
      el('button', { class: 'mini', onclick: () => full('late') }, 'Late')) : null,
    el('button', { class: 'd-btn sheet-full', onclick: () => full() }, 'More about this visit ›'));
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
let findTimer = null;
let findArchived = false;   // "Show archived": off by default, so old clients don't crowd the list (Dec 11)
async function findClients() {
  const box = $('find-results');
  const q = $('find-client').value.trim().replace(/[%,()]/g, '');
  if (q.length < 2) { box.replaceChildren(); findArchived = false; return; }
  const digits = q.replace(/\D/g, '');
  let people = db.from('clients').select('id, first_name, last_name, phone, status, pets ( name, species, status )').limit(8)
    .or(digits.length >= 3 ? `phone.ilike.%${digits.slice(-4)}%` : `first_name.ilike.%${q}%,last_name.ilike.%${q}%`);
  if (!findArchived) people = people.eq('status', 'active');
  let byPet = digits.length >= 3 ? null
    : db.from('pets').select('name, species, status, clients!inner ( id, first_name, last_name, phone, status )').ilike('name', `%${q}%`).limit(8);
  if (byPet && !findArchived) byPet = byPet.eq('status', 'active').eq('clients.status', 'active');
  const [c, p] = await Promise.all([people, byPet || Promise.resolve({ data: [] })]);
  const seen = new Map();
  const petLine = (list) => list.filter((x) => findArchived || x.status === 'active').map((x) => petIcon(x.species) + ' ' + x.name).join('  ');
  for (const r of c.data || []) seen.set(r.id, { ...r, petNames: petLine(r.pets || []) });
  for (const r of p.data || []) if (r.clients && !seen.has(r.clients.id)) seen.set(r.clients.id, { ...r.clients, petNames: petIcon(r.species) + ' ' + r.name });
  // Last visit under each name (like DaySmart's "Last visited on …").
  const ids = [...seen.keys()];
  if (ids.length) {
    const { data: last } = await db.from('appointments').select('client_id, starts_at').in('client_id', ids).eq('status', 'done')
      .order('starts_at', { ascending: false }).limit(200);
    for (const v of last || []) { const r = seen.get(v.client_id); if (r && !r.lastVisit) r.lastVisit = v.starts_at; }
  }
  const more = el('button', { class: 'link find-archived', onclick: () => { findArchived = !findArchived; findClients(); } },
    findArchived ? 'Hide archived clients' : 'Show archived clients too');
  if (!seen.size) { box.replaceChildren(el('p', { class: 'line' }, (findArchived ? 'Nobody matches "' : 'No active client matches "') + q + '".'), more); return; }
  box.replaceChildren(...[...seen.values()].map((r) => el('button', { class: 'tile' + (r.status === 'active' ? '' : ' archived'), onclick: () => { closeFind(); openClient(r.id); } },
    el('span', { class: 'tile-main' }, [r.first_name, r.last_name].filter(Boolean).join(' ') + (r.status === 'active' ? '' : ' (archived)')),
    el('span', { class: 'tile-sub' }, [r.petNames, r.phone, r.lastVisit ? 'last visit ' + shortDate.format(new Date(r.lastVisit)) : 'no visits yet'].filter(Boolean).join(' · ')))), more);
}
$('find-client').addEventListener('input', () => { clearTimeout(findTimer); findTimer = setTimeout(findClients, 250); });

async function openClient(id) {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const nowIso = new Date().toISOString();
  const pick = 'id, starts_at, status, appointment_items ( description, final_price, quoted_price, pets ( name ) ), appointment_staff ( staff ( display_name ) )';
  const [cl, up, past, fees] = await Promise.all([
    db.from('clients').select('id, first_name, last_name, phone, email, address, staff_notes, text_consent, pets ( id, name, species, breed, weight_lbs, status, pet_care_notes ( kind, body, created_at ) )').eq('id', id).single(),
    db.from('appointments').select(pick).eq('client_id', id).eq('status', 'booked').gte('starts_at', nowIso).order('starts_at').limit(12),
    db.from('appointments').select(pick).eq('client_id', id).eq('status', 'done').order('starts_at', { ascending: false }).limit(10),
    db.from('balances').select('amount').eq('client_id', id).eq('status', 'open')]);
  if (cl.error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, cl.error.message), closeBtn())); return; }
  const c = cl.data;
  const name = [c.first_name, c.last_name].filter(Boolean).join(' ');
  const digits = (c.phone || '').replace(/\D/g, '');
  const pets = (c.pets || []).filter((p) => p.status === 'active');
  const owing = (fees.data || []).reduce((t, f) => t + Number(f.amount), 0);
  const section = (title, ...kids) => el('section', { class: 'd-box' }, el('h3', {}, title), ...kids);
  const card = el('div', { class: 'detail-card' },
    el('div', { class: 'd-top' }, el('div', { class: 'd-top-text' }, el('h2', {}, '👤 ' + name),
      el('div', { class: 'd-when' }, pets.map((p) => petIcon(p.species) + ' ' + p.name).join('  ·  '))), closeBtn()),
    el('div', { class: 'd-actions' },
      digits ? el('a', { class: 'd-btn', href: 'tel:' + digits }, '📞 Call') : null,
      digits ? el('button', { class: 'd-btn', onclick: () => openTexts({ client_id: c.id, phone: c.phone, name }) }, '💬 Text') : null,
      el('button', { class: 'd-btn', onclick: () => openNoteSheet({ client: c, pets }, () => openClient(id)) }, '📝 Add a note'),
      el('button', { class: 'd-btn', onclick: async () => {
        closeDetail(); view = 'list'; remember('view', view); await load();
        $('new-appt').click(); await chooseClient({ id: c.id, first_name: c.first_name, last_name: c.last_name, phone: c.phone });
        $('booking').scrollIntoView({ behavior: 'smooth' });
      } }, '+ Book')),
    owing > 0 ? el('div', { class: 'alert money' }, '💲 Owing ' + money(owing)) : null,
    section('📅 Coming up', ...visitRows(up.data, 'Nothing booked.')),
    ...pets.map((p) => section(petIcon(p.species) + ' ' + p.name,
      el('p', { class: 'line' }, [p.breed, p.weight_lbs ? p.weight_lbs + ' lb' : ''].filter(Boolean).join(' · ') || ' '),
      ...(p.pet_care_notes || []).sort((x, y) => (y.created_at || '').localeCompare(x.created_at || '')).map((n) => el('p', { class: 'care-note' }, '📌 ' + n.body)))),
    section('🔒 Client notes (private)', c.staff_notes ? el('p', { class: 'pre' }, c.staff_notes.replace(/^From DaySmart:\n/, '')) : el('p', { class: 'muted' }, 'No notes yet.')),
    section('Contact', el('div', { class: 'facts' },
      el('div', { class: 'fact' }, el('span', {}, 'Phone'), el('strong', {}, c.phone || '—')),
      el('div', { class: 'fact' }, el('span', {}, 'Text reminders'), el('strong', {}, c.text_consent ? 'Yes' : 'No')),
      el('div', { class: 'fact wide' }, el('span', {}, 'Email'), el('strong', {}, c.email || '—')),
      el('div', { class: 'fact wide' }, el('span', {}, 'Address'), el('strong', {}, c.address || '—')))),
    section('🕘 Past visits', ...visitRows(past.data, 'No past visits on file.')));
  box.replaceChildren(card);
  box.scrollTop = 0;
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
  if (error) { toast('Could not save: ' + error.message); return false; }
  return true;
}
async function readyNow(a) {
  if (!a.ready_at && canTrack(a) && !(await visitStep(a, 'ready'))) return;
  if ((a.clients?.phone || '').replace(/\D/g, '')) await sendTemplate(a, 'ready');
}
function lateText(a) {
  const m = minutesBetween(a.starts_at, a.arrived_at);
  return m >= 5 ? ' (' + m + ' min late)' : m <= -10 ? ' (' + -m + ' min early)' : '';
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
    if (d === today) box.append(el('button', { class: 'big here', onclick: async () => { if (await visitStep(a, 'here')) after(); } }, '🔔 Here'));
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
      el('span', { class: 'clock' }, '🔔 Here ' + t(a.arrived_at) + lateText(a) + ' · ' + minutesBetween(a.arrived_at, new Date()) + ' min so far'),
      el('button', { class: 'big finish', onclick: async () => { await readyNow(a); after(); } }, '🐾 Ready'),
      el('button', { class: 'link', onclick: async () => { if (confirm('Undo 🔔 Here?')) { if (await visitStep(a, 'undo_here')) after(); } } }, 'Undo'));
  } else {
    box.append(
      el('span', { class: 'clock' }, '🐾 Ready ' + t(a.ready_at)
        + (a.arrived_at ? ' · ' + minutesBetween(a.arrived_at, a.ready_at) + ' min (booked ' + booked + ')' : '')
        + (a.picked_up_at ? ' · 👋 picked up ' + t(a.picked_up_at) : '')),
      a.status === 'booked' ? el('button', { class: 'big cashout', onclick: () => { openCloseFor = a.id; openDetail(a.id); } }, '💳 Cash out') : null,
      el('button', { class: 'link', onclick: async () => { if (confirm('Undo 🐾 Ready?')) { if (await visitStep(a, 'undo_ready')) after(); } } }, 'Undo'));
  }
  return box;
}
// 🤝 Helped: on someone else's visit (Ellice doing nails for Shauntra's dog, Shauntra helping Ellice).
// One tap starts the helper clock, one tap stops it. Ellice can also record Shauntra's help.
function helpChips(a, after) {
  if (!['booked', 'done'].includes(a.status) || dayOf(a.starts_at) !== todayInToronto()) return null;
  const onVisit = new Set(a.appointment_staff.map((s) => s.staff_id));
  const help = a.visit_help || [];
  const chips = teamList.filter((m) => !onVisit.has(m.id) && (m.id === me.id || me.can_track_others)).map((m) => {
    const open = help.find((h) => h.staff_id === m.id && !h.ended_at);
    const mins = help.filter((h) => h.staff_id === m.id && h.ended_at).reduce((n, h) => n + minutesBetween(h.started_at, h.ended_at), 0);
    const who = m.id === me.id ? 'I' : m.display_name;
    const label = open ? '🤝 ' + (m.id === me.id ? 'Helping' : who + ' helping') + ' · ' + minutesBetween(open.started_at, new Date()) + ' min · tap when done'
      : '🤝 ' + who + ' helped' + (mins ? ' · ' + mins + ' min' : '');
    return el('button', { class: 'help-chip ' + (m.display_name === 'Shauntra' ? 'shauntra' : 'ellice') + (open ? ' on' : ''),
      onclick: async () => {
        const { error } = await db.rpc('staff_help', { p_appointment: a.id, p_on: !open, p_staff: m.id });
        if (error) toast('Could not save: ' + error.message); else after();
      } }, label);
  });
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

// ---------- Passed away / rehomed / moved: quiet removal (archived, nothing deleted, no texts) ----------
function retireBox(kind, id, label, what) {
  const box = el('span', { class: 'retire' });
  const ask = el('button', { class: 'mini', onclick: () => {
    box.replaceChildren(el('span', {}, label + ': ' + what + '. No texts or fees go to the client. Sure? '),
      el('button', { class: 'mini danger', onclick: async (ev) => {
        ev.target.disabled = true;
        const { data, error } = await db.rpc('staff_retire', { p_kind: kind, p_id: id });
        box.replaceChildren(el('span', {}, error ? 'Didn\'t save: ' + error.message
          : '✓ Done. ' + (data.removed ? data.removed + ' upcoming visit' + (data.removed > 1 ? 's' : '') + ' updated quietly.' : 'No upcoming visits to change.')));
      } }, 'Yes'),
      el('button', { class: 'mini', onclick: () => box.replaceChildren(ask) }, 'No'));
  } }, label + '…');
  box.append(ask);
  return box;
}

// ---------- VIP: what's due for each pet today ----------
function vipAlert(a, rw, pets) {
  const box = el('div', { class: 'alert reward' }, el('strong', {}, '⭐ ' + rw.name + ' (' + rw.kept + ' kept in a row)'));
  const here = new Set(pets.map((p) => p.id));
  for (const p of (rw.pets || []).filter((x) => here.has(x.id))) {
    const line = el('div', { class: 'vip-line' });
    const give = (kind, label) => el('button', { class: 'mini', onclick: async (ev) => {
      ev.target.disabled = true;
      const { error } = await db.rpc('staff_vip_given', { p_pet: p.id, p_kind: kind, p_appt: a.id });
      ev.target.textContent = error ? 'Didn\'t save' : '✓ ' + label;
    } }, label);
    if (p.gift_due) line.append(...[el('span', {}, p.name + ': yearly gift due (their choice) '),
      rw.bandanas ? give('gift_bandana', '🎀 Bandana given') : null, give('gift_balm', '🐾 Paw balm given')].filter(Boolean));
    if (p.report_due) line.append(el('span', {}, ' ' + p.name + ': yearly skin & coat report due '), give('coat_report', '📋 Report given'));
    // Birthday month: a birthday photo + birthday bandana at this visit (Ellice, Dec 6). Send the photo with the report card.
    if (p.birth_date && !p.birthday_done && Number(p.birth_date.slice(5, 7)) === new Date(a.starts_at).getMonth() + 1)
      line.append(el('span', {}, ' 🎂 ' + p.name + '\'s birthday month: birthday photo + birthday bandana '), give('birthday', '🎂 Done'));
    if (line.childNodes.length) box.append(line);
  }
  box.append(el('button', { class: 'mini', onclick: async (ev) => {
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
  const item = a.appointment_items.find((i) => i.service_id && i.pet_id) || a.appointment_items[0];
  let pet = pets.find((p) => p.id === item?.pet_id) || pets[0];
  const { data: svcs } = await db.from('services').select('id, name, species, category').eq('active', true)
    .in('category', ['groom', 'bath_tidy', 'nails', 'program']).order('sort_order');
  const petSel = el('select', {}, ...pets.map((p) => el('option', { value: p.id }, p.name)));
  const svcSel = el('select');
  const fillSvcs = () => {
    svcSel.replaceChildren(...(svcs || []).filter((x) => x.species === 'any' || x.species === pet.species)
      .map((x) => el('option', { value: x.id }, x.name)));
    if (item?.service_id && (svcs || []).some((x) => x.id === item.service_id)) svcSel.value = item.service_id;
  };
  petSel.value = pet.id; fillSvcs();
  petSel.addEventListener('change', () => { pet = pets.find((p) => p.id === petSel.value); fillSvcs(); });
  const isNails = () => ((svcs || []).find((x) => x.id === svcSel.value) || {}).category === 'nails';
  const weeks = el('select', {}, ...[4, 5, 6, 8].map((w) => el('option', { value: w }, 'Every ' + w + ' weeks')));
  weeks.value = isNails() ? '4' : '6';
  svcSel.addEventListener('change', () => { weeks.value = isNails() ? '4' : '6'; });
  const staffId = a.appointment_staff[0]?.staff_id || null;
  const list = el('div', { class: 'plan-list' });
  const msg = el('p', { class: 'error' });
  const preview = async () => {
    msg.textContent = ''; list.replaceChildren(el('p', { class: 'muted' }, 'Finding the times... (this checks every rule, give it a few seconds)'));
    const w = Number(weeks.value);
    const first = new Date(new Date(a.starts_at).getTime() + w * 7 * 86400000).toISOString();
    const { data, error } = await db.rpc('plan_year_preview', { p_pet: pet.id, p_service: svcSel.value, p_staff: staffId,
      p_first: first, p_weeks: w, p_count: Math.round(52 / w) });
    if (error) { list.replaceChildren(); msg.textContent = error.message; return; }
    list.replaceChildren(...data.map((v, i) => el('div', { class: 'plan-row' },
      el('span', { class: 'mini-label' }, 'Visit ' + (i + 1)),
      (() => { const inp = el('input', { type: 'datetime-local', class: 'plan-time' }); if (v.proposed) inp.value = localInput(v.proposed); return inp; })(),
      v.note ? el('small', { class: v.proposed ? 'muted' : 'error' }, v.note) : null,
      el('button', { class: 'link', type: 'button', onclick: (e) => e.target.closest('.plan-row').remove() }, 'Remove'))));
    list.append(el('div', { class: 'rc-buttons' },
      el('button', { class: 'big start', type: 'button', onclick: () => save(false) }, 'Send to client to approve'),
      el('button', { class: 'd-btn', type: 'button', onclick: () => save(true) }, 'Book them all now')));
  };
  const save = async (bookNow) => {
    const times = [...list.querySelectorAll('.plan-time')].map((i) => i.value).filter(Boolean).map((v) => new Date(v).toISOString());
    if (!times.length) { msg.textContent = 'Add at least one visit.'; return; }
    msg.textContent = '';
    const { data, error } = await db.rpc('plan_year_save', { p_pet: pet.id, p_service: svcSel.value, p_staff: staffId,
      p_weeks: Number(weeks.value), p_times: times, p_book_now: bookNow });
    if (error) { msg.textContent = error.message; return; }
    if (bookNow) {
      const missed = (data.visits || []).filter((v) => !v.booked).length;
      slot.replaceChildren(el('p', { class: 'ok' }, '✓ Booked ' + (times.length - missed) + ' visits.' + (missed ? ' ' + missed + ' had no open time nearby: book those by hand.' : '')));
      load();
    } else {
      slot.replaceChildren(el('p', { class: 'ok' }, '✓ Sent. ' + pet.name + "'s owner will see the list on their page to approve."));
    }
  };
  slot.replaceChildren(el('div', { class: 'rc-card' },
    el('div', { class: 'mini-label' }, 'Pet'), petSel, el('div', { class: 'mini-label' }, 'Service'), svcSel,
    el('div', { class: 'mini-label' }, 'How often'), weeks,
    el('p', { class: 'muted' }, 'Same groomer, weekday and time as this visit, for the next year. Every date is checked against the booking rules.'),
    el('button', { class: 'd-btn', type: 'button', onclick: preview }, 'Show the dates'), list, msg));
}

// ---------- report cards: quick taps, "All is well", home care, note, photo ----------
let rcOptions = null;
async function openReportCard(a, pet, slot) {
  if (slot.childElementCount) { slot.replaceChildren(); return; }  // tap again to close
  slot.replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  if (!rcOptions) {
    const { data } = await db.from('app_settings').select('value').eq('key', 'report_card_options').maybeSingle();
    rcOptions = data?.value || null;
  }
  const opts = rcOptions && rcOptions[pet.species === 'cat' ? 'cat' : 'dog'];
  if (!opts) { slot.replaceChildren(el('p', { class: 'error' }, 'Visit notes options are missing (run step 25).')); return; }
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
    const row = { pet_id: pet.id, appointment_id: a.id, kind: 'report_card', title: 'Visit notes',
      checks, body: note.value.trim() || ' ', recommendations: care.join('\n'), photo_paths: photos, author_id: me.id,
      status: send ? 'sent' : (existing?.status || 'draft'), sent_at: send ? new Date().toISOString() : null, updated_at: new Date().toISOString() };
    const res = existing?.id ? await db.from('client_reports').update(row).eq('id', existing.id)
                             : await db.from('client_reports').insert(row);
    if (res.error) { msg.textContent = res.error.message; return; }
    slot.replaceChildren(el('p', { class: 'ok' }, send ? '✓ Sent to the client.' : '✓ Draft saved.'));
  };
  slot.replaceChildren(el('div', { class: 'rc-card' },
    el('h4', {}, '📨 Report card for ' + pet.name + ' (goes to the client)' + (existing?.status === 'sent' ? ' (already sent: sending again updates it)' : '')),
    allWell, sectionsBox,
    el('div', { class: 'mini-label' }, 'Home care'), careBox,
    note, el('div', { class: 'mini-label' }, 'After photo (optional)'), file, photoNote, msg,
    el('div', { class: 'rc-buttons' },
      el('button', { class: 'd-btn', type: 'button', onclick: () => save(false) }, 'Save draft'),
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
    if (res.error) { alert(res.error.message); return; }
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
async function openDetail(id) {
  document.querySelectorAll('.sheet-back').forEach((b) => b.remove());   // the visit sheet hands over to the full page
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'muted' }, 'Loading...')));
  const { data: a, error } = await db.from('appointments')
    .select(`id, client_id, starts_at, ends_at, status, notes, source, cancel_reason,
             pickup_name, pickup_phone, away_before_min, away_after_min, arrived_at, ready_at, picked_up_at,
             visit_help ( staff_id, started_at, ended_at ),
             clients ( id, first_name, last_name, phone, email, address, alternate_contact, text_consent, staff_notes, text_alt_name, text_alt_phone, text_alt_on, text_alt_access ),
             appointment_items ( id, description, quoted_price, final_price, planned_minutes, pet_id, service_id,
               pets ( id, name, species, breed, weight_lbs, birth_date, age_note, coat_type, estimate_hold, needs_both_groomers,
                      pet_health ( vet_clinic, vet_notes, rabies_status, rabies_expires ),
                      pet_care_notes ( kind, body, created_at ) ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) )`)
    .eq('id', id).single();
  if (error) { box.replaceChildren(el('div', { class: 'detail-card' }, el('p', { class: 'error' }, 'Could not open it: ' + error.message), closeBtn())); return; }
  const c = a.clients || {};
  const pets = [...new Map(a.appointment_items.filter((i) => i.pets).map((i) => [i.pets.id, i.pets])).values()];
  const [hist, fees, ups] = await Promise.all([
    db.from('appointments').select('starts_at, status, appointment_items ( description, final_price, quoted_price, pet_id )')
      .eq('client_id', a.client_id).eq('status', 'done').lt('starts_at', a.starts_at).order('starts_at', { ascending: false }).limit(6),
    db.from('balances').select('kind, amount, reason, created_at').eq('client_id', a.client_id).eq('status', 'open'),
    // Notes and photos the client sent about these pets (this visit, or the last 4 months).
    pets.length ? db.from('pet_uploads').select('id, pet_id, appointment_id, kind, path, note, created_at')
      .in('pet_id', pets.map((p) => p.id)).gte('created_at', new Date(Date.now() - 120 * 86400000).toISOString())
      .order('created_at', { ascending: false }).limit(30) : Promise.resolve({ data: [] }),
  ]);
  const upList = ups.data || [];
  const paths = upList.filter((u) => u.path).map((u) => u.path);
  const signed = paths.length ? ((await db.storage.from('pet-uploads').createSignedUrls(paths, 3600)).data || []) : [];
  const urlFor = (path) => (signed.find((x) => x.path === path) || {}).signedUrl;
  const kind = kindOf(a);
  const digits = (c.phone || '').replace(/\D/g, '');
  const price = a.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0);
  const section = (title, ...kids) => el('section', { class: 'd-box' }, el('h3', {}, title), ...kids);
  const fact = (label, value, cls = '') => el('div', { class: 'fact ' + cls }, el('span', {}, label), el('strong', {}, value || '—'));
  const owing = (fees.data || []).reduce((t, f) => t + Number(f.amount), 0);
  const again = () => { openDetail(a.id); load(); };

  // 1. Header: who, when, what kind, who's grooming.
  const head = el('div', { class: 'd-top' },
    el('div', { class: 'd-top-text' },
      el('h2', {}, pets.map((p) => petIcon(p.species) + ' ' + p.name).join('  ·  ') || 'No pet listed'),
      el('div', { class: 'd-when' }, dateFmt.format(new Date(a.starts_at)) + '  ·  ' + timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
      el('div', { class: 'd-tags' }, kindTag(kind), ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
        .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
    closeBtn());

  // 2. Big buttons: the things you do most.
  const actions = el('div', { class: 'd-actions' },
    el('button', { class: 'd-btn', onclick: () => openNoteSheet({ client: { id: a.client_id, ...c }, pets, appt: a }, () => openDetail(a.id)) }, '📝 Add a note'),
    el('button', { class: 'd-btn', onclick: () => openClient(a.client_id) }, '👤 Client page'),
    a.appointment_items.some((i) => i.pet_id) && a.status !== 'requested'
      ? el('button', { class: 'd-btn', onclick: () => bookAgain(a) }, '🔁 Book again') : null,
    digits ? el('a', { class: 'd-btn', href: 'tel:' + digits }, '📞 Call') : null,
    digits ? el('button', { class: 'd-btn', onclick: () => openTexts({ client_id: a.client_id, phone: c.phone, name: [c.first_name, c.last_name].filter(Boolean).join(' ') }) }, '💬 Text') : null,
    digits && ['booked', 'done'].includes(a.status) && a.ready_at ? el('button', { class: 'd-btn', onclick: () => textReady(a) }, '🐾 Text "ready" again') : null,
    digits && a.status === 'booked' ? el('button', { class: 'd-btn', onclick: () => textEarlier(a) }, '⏰ Offer earlier time') : null,
    digits && a.status === 'done' ? el('button', { class: 'd-btn', onclick: () => textDueVisit(a) }, '📅 Due for a visit') : null);

  // 3. Alerts first, so nothing important is buried.
  const alerts = [];
  if (owing > 0) alerts.push(el('div', { class: 'alert money' }, '💲 Owing ' + money(owing) + ' — add to today\'s bill'));
  for (const p of pets) {
    const h = Array.isArray(p.pet_health) ? p.pet_health[0] : p.pet_health;
    if (h?.vet_notes) alerts.push(el('div', { class: 'alert health' }, '⚕ ' + p.name + ': ' + h.vet_notes));
  }
  if (a.notes) alerts.push(el('div', { class: 'alert note' }, '📝 ' + a.notes));
  // Rewards: members get their perks; others see how close they are.
  const extras = []; // VIP, gifts, rewards: at the bottom, so the basics come first
  const rw = (await db.rpc('staff_rewards', { p_client: a.client_id })).data;
  // ⭐ VIP right in the header, no scrolling (audit plan stage 8).
  if (rw?.member) head.querySelector('.d-tags')?.append(el('span', { class: 'badge-chip vip' }, '⭐ VIP' + (rw.pass_ready ? ' · pass unused' : '')));
  if (rw?.member) extras.push(vipAlert(a, rw, pets));
  else if (rw && rw.kept > 0) extras.push(el('div', { class: 'alert reward-progress' }, '⭐ ' + rw.name + ': ' + rw.kept + ' of ' + rw.needed + ' visits kept on time.'));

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

  // 5. Each pet: key facts in a grid, then notes grouped.
  const keptRes = pets.length ? await db.from('pet_kept_prices').select('pet_id, kind, price, source').in('pet_id', pets.map((p) => p.id)) : { data: [] };
  const keptAll = keptRes.data || [];
  const petBoxes = pets.map((p) => {
    const h = Array.isArray(p.pet_health) ? p.pet_health[0] : p.pet_health;
    const missing = [!p.weight_lbs && 'weight', !p.breed && 'breed', !(p.birth_date || p.age_note) && 'age', !h?.vet_clinic && 'vet'].filter(Boolean);
    const notes = p.pet_care_notes || [];
    const rcSlot = el('div', { class: 'rc-slot' });
    const rcBtn = ['booked', 'done'].includes(a.status)
      ? el('button', { class: 'd-btn rc-open', onclick: () => openReportCard(a, p, rcSlot) }, '📨 Report card for the client') : null;
    return section(petIcon(p.species) + ' ' + p.name,
      rcBtn, rcSlot,
      el('div', { class: 'facts' },
        fact('Breed', p.breed), fact('Weight', p.weight_lbs ? p.weight_lbs + ' lb' : '', p.weight_lbs ? '' : 'missing'),
        fact('Age', ageText(p)), fact('Vet', h?.vet_clinic, h?.vet_clinic ? '' : 'missing')),
      missing.length ? el('p', { class: 'd-missing' }, 'Ask the owner for: ' + missing.join(', ')) : null,
      keptPriceBox(p, keptAll.filter((k) => k.pet_id === p.id)),
      bothBox(p),
      shauntraBox(p),
      el('div', { class: 'retire-row' },
        retireBox('pet_passed', p.id, '🌈 Passed away', p.name + ' comes off every upcoming visit'),
        retireBox('pet_rehomed', p.id, 'Rehomed', p.name + ' comes off every upcoming visit')),
      notes.length ? el('div', { class: 'care-notes' }, ...notes.map((n) =>
        el('div', { class: 'care-note' }, el('span', {}, NOTE_NAMES[n.kind] || 'Note'), n.body.replace(/^(DaySmart checkboxes: |From DaySmart: )/, '')))) : null);
  });

  // 5b. What the client sent: notes, photos, rabies proof.
  const UP_NAMES = { note: '📝 Note', photo: '📷 Photo', vaccine_proof: '💉 Rabies proof', vet_call: '📞 Call their vet to confirm rabies' };
  const fromClient = upList.length ? section('From the client',
    ...upList.map((u) => {
      const pet = pets.find((p) => p.id === u.pet_id);
      const url = u.path ? urlFor(u.path) : null;
      const isPdf = (u.path || '').toLowerCase().endsWith('.pdf');
      return el('div', { class: 'upload-item' },
        el('div', { class: 'mini-label' }, UP_NAMES[u.kind] + (pet ? ' · ' + pet.name : '') + ' · ' + shortDate.format(new Date(u.created_at))
          + (u.appointment_id === a.id ? ' · for this visit' : '')),
        u.note ? el('p', {}, u.note) : null,
        url ? el('a', { href: url, target: '_blank', rel: 'noopener' }, isPdf ? 'Open the PDF' : el('img', { src: url, alt: 'Photo from the client', class: 'upload-thumb' })) : null);
    })) : null;

  // 6. Client: name and contact, notes tucked away.
  const client = section('Client',
    el('div', { class: 'd-name' }, [c.first_name, c.last_name].filter(Boolean).join(' ')),
    el('div', { class: 'facts' },
      fact('Phone', c.phone, c.phone ? '' : 'missing'), fact('Text reminders', c.text_consent ? 'Yes' : 'No'),
      fact('Email', c.email, c.email ? 'wide' : 'wide missing'), fact('Address', c.address, c.address ? 'wide' : 'wide missing'),
      c.alternate_contact ? fact('Other contact', c.alternate_contact, 'wide') : null,
      c.text_alt_phone ? fact('Also texts', c.text_alt_name + ', ' + c.text_alt_phone + (c.text_alt_on ? '' : ' (replied STOP)')
        + (c.text_alt_access === 'full' ? ' · FULL ACCESS: can confirm/cancel/accept fees' : ' · texts only'), 'wide') : null,
      a.pickup_phone ? fact('Picking up this visit', a.pickup_name + ', ' + a.pickup_phone + ' (gets the ready text)', 'wide') : null),
    c.staff_notes ? el('div', { class: 'd-notes' }, el('strong', {}, '🔒 Client notes (private)'), el('p', { class: 'pre' }, c.staff_notes.replace(/^From DaySmart:\n/, ''))) : null,
    retireBox('client_moved', c.id, 'Moved away', 'all of ' + (c.first_name || 'this client') + "'s upcoming visits will be cancelled and the household archived"));

  // 7. History, compact.
  const history = section('Last visits',
    ...((hist.data || []).length ? hist.data.map((h) => el('div', { class: 'line-item small' },
      el('span', {}, el('b', {}, shortDate.format(new Date(h.starts_at))), '  ' + h.appointment_items.map((i) => i.description).join(' + ')),
      el('strong', {}, money(h.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0)))))
      : [el('p', { class: 'muted' }, 'No earlier visits on file.')]));

  // 7b. Coming up: this client's next booked visits.
  const upNext = await db.from('appointments').select('id, starts_at, appointment_items ( description, pets ( name ) ), appointment_staff ( staff ( display_name ) )')
    .eq('client_id', a.client_id).eq('status', 'booked').gt('starts_at', a.starts_at).order('starts_at').limit(6);
  const comingUp = section('📅 Coming up', ...visitRows(upNext.data, 'Nothing booked after this visit.'));

  // 7c. Actual times: fill in or fix Start/Done afterwards (e.g. you were at the door, not the screen).
  const timesBox = ['booked', 'done'].includes(a.status) ? timesSection(a, section) : null;

  // 8. Changes: closed until you ask for them.
  // ✏️ Change this visit: Move / Cancel / No-show / Late in plain sight; edit + cash out one tap away.
  const changes = a.status === 'booked'
    ? el('section', { class: 'd-box d-change' }, el('h3', {}, '✏️ Change this visit'), manageControls(a),
        el('details', { class: 'd-edit', ...(openCloseFor === a.id ? { open: '' } : {}) },
          el('summary', {}, '💳 Cash out · + Add service · Length · Groomer · Note'), editControls(a, pets)))
    : null;

  // 7b. Plan the year (pre-booked schedule) from this visit.
  const planSlot = el('div', { class: 'rc-slot' });
  // Only offer "Plan the year" when nothing is booked after this visit (already pre-booked clients don't need it).
  let bookedAhead = null;
  if (['booked', 'done'].includes(a.status) && pets.length) {
    const later = await db.from('appointments').select('starts_at, appointment_items!inner(pet_id)')
      .in('appointment_items.pet_id', pets.map((p) => p.id)).eq('status', 'booked').gt('starts_at', a.starts_at)
      .order('starts_at', { ascending: false }).limit(1);
    bookedAhead = later.data?.[0]?.starts_at || null;
  }
  const planBox = ['booked', 'done'].includes(a.status) && pets.length
    ? section('🗓 Pre-booked schedule', bookedAhead
        ? el('p', { class: 'muted' }, 'Already booked ahead until ' + shortDate.format(new Date(bookedAhead)) + '. "Plan the year" shows on their last booked visit.')
        : el('button', { class: 'd-btn', onclick: () => openPlanYear(a, pets, planSlot) }, 'Plan the year'), planSlot) : null;

  const awayBox = kind === 'personal' && a.status === 'booked' ? await awaySection(a, section) : null;
  const changeLog = await visitHistory(a, section);

  // Order (Ellice, Dec 10): who/when/what → today's steps → contact + notes buttons → alerts → change it →
  // today's services → pets + notes → client → coming up + past → times → extras (plan, VIP) last.
  const card = el('div', { class: 'detail-card k-' + kind }, head, stepsBox(a, again), helpChips(a, again), actions,
    alerts.length ? el('div', { class: 'alerts' }, ...alerts) : null, awayBox, changes,
    services, ...petBoxes, fromClient, client, comingUp, history, timesBox, changeLog, planBox,
    extras.length ? section('⭐ Extras', ...extras) : null);
  box.replaceChildren(card);
  box.scrollTop = 0;
}
// ---------- 🔁 Book again (audit plan stage 6): same pet, service and groomer, on their usual gap ----------
// Opens the normal booking form already filled in, on the day their usual gap lands (or today if that's past),
// so every booking rule still applies. Change anything before picking a time.
async function bookAgain(a) {
  const item = a.appointment_items.find((i) => i.pet_id && i.service_id) || a.appointment_items.find((i) => i.pet_id);
  const { data: pref } = await db.from('client_preferences').select('how_often').eq('client_id', a.client_id).maybeSingle();
  const weeks = Number(pref?.how_often) || 6;
  const due = addDays(dayOf(a.starts_at), weeks * 7);
  const today = todayInToronto();
  closeDetail();
  day = due > today ? due : today; view = 'list'; remember('view', view); await load();
  $('new-appt').click();
  await chooseClient({ id: a.client_id, first_name: a.clients?.first_name, last_name: a.clients?.last_name, phone: a.clients?.phone });
  await loadPets(item.pet_id);
  // Visits copied from DaySmart have no service link yet: match the menu by name instead.
  const norm = (t) => (t || '').toLowerCase().replace(/\s+/g, ' ').trim();
  const svc = item.service_id || bk.services.find((x) => norm(x.name) === norm(item.description))?.id;
  if (svc && [...$('service').options].some((o) => o.value === svc)) { $('service').value = svc; await refreshBooking('service'); }
  const groomer = a.appointment_staff[0]?.staff_id;
  const seg = groomer && $('groomer-seg').querySelector('[data-v="' + groomer + '"]');
  if (seg && !$('groomer-row').hidden) seg.click();
  // A note above the times that the booking form doesn't overwrite.
  document.getElementById('again-hint')?.remove();
  $('times').before(el('p', { id: 'again-hint', class: 'again-hint' }, '🔁 Book again: this is ' + weeks + ' weeks after the last visit. Use the arrows for other days.'
    + (svc ? '' : ' Pick the service: last time was "' + (item.description || '').replace(/\s+/g, ' ') + '" (from DaySmart, not on the new menu).')));
  $('booking').scrollIntoView({ behavior: 'smooth' });
}
// ---------- 📜 History of this visit: moves, cancels, no-shows, fees (paste-in 92) ----------
// Written by the database the moment anything changes. "We asked for this" marks a move or cancel
// as the salon's idea, so it never counts against the client (VIP, reliability).
const changeWhen = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
const SOURCE_WORD = { staff: 'by staff', client: 'by the client', daysmart: 'DaySmart copy', system: 'automatic' };
const FEE_WORD = { cancellation_fee: 'Late-cancellation fee', no_show_fee: 'No-show fee', late_fee: 'Late fee', other: 'Fee' };
async function visitHistory(a, section) {
  const { data, error } = await db.from('visit_changes').select('id, kind, at, old_starts_at, new_starts_at, notice_hours, fee_kind, fee_amount, fee_status, reason, source, salon_asked')
    .eq('appointment_id', a.id).order('at');
  if (error || !data || !data.length) return null;
  const notice = (h) => h == null ? '' : h >= 48 ? Math.round(h / 24) + ' days notice' : Math.max(0, Math.round(h)) + ' h notice';
  const rows = data.map((c) => {
    let text;
    if (c.kind === 'moved') text = '↪ Moved ' + changeWhen.format(new Date(c.old_starts_at)) + ' → ' + changeWhen.format(new Date(c.new_starts_at));
    else if (c.kind === 'cancelled') text = '✖ Cancelled' + (c.reason ? ' (' + c.reason + ')' : '');
    else if (c.kind === 'no_show') text = '🚫 No-show';
    else if (c.kind === 'restored') text = '↩ Put back on the calendar';
    else text = '💲 ' + (FEE_WORD[c.fee_kind] || 'Fee') + ' ' + money(c.fee_amount) + (c.fee_status === 'waived' ? ' (waived)' : c.fee_status === 'paid' ? ' (paid)' : '')
      + (c.reason ? ' · ' + c.reason : '');
    const meta = [changeWhen.format(new Date(c.at)), ['moved', 'cancelled'].includes(c.kind) ? notice(c.notice_hours) : '', SOURCE_WORD[c.source] || ''].filter(Boolean).join(' · ');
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
    took.textContent = mins > 0 ? 'Door to ready: ' + mins + ' min (booked ' + booked + ').' : '';
  };
  for (const i of [here, ready]) i.addEventListener('input', showTook);
  showTook();
  const save = async () => {
    msg.textContent = '';
    if (ready.value && here.value && ready.value <= here.value) { msg.textContent = 'Ready has to be after Here.'; return; }
    if (gone.value && ready.value && gone.value < ready.value) { msg.textContent = 'Picked up can\'t be before Ready.'; return; }
    const at = (v) => (v ? atTime(a.starts_at, v) : null);
    const { error } = await db.rpc('staff_fix_visit_times', { p_appointment: a.id, p_arrived: at(here.value), p_ready: at(ready.value), p_picked_up: at(gone.value) });
    if (error) { msg.textContent = 'Could not save: ' + error.message; return; }
    openDetail(a.id); load();
  };
  const helped = (a.visit_help || []).filter((h) => h.ended_at).map((h) =>
    el('p', { class: 'muted' }, '🤝 ' + ((teamList.find((m) => m.id === h.staff_id) || {}).display_name || 'Helper') + ' helped ' + minutesBetween(h.started_at, h.ended_at) + ' min'));
  return section(missing ? '⏱ Times: not recorded yet' : '⏱ Times',
    el('div', { class: 'row3' },
      el('label', { class: 'mini-label' }, '🔔 Here', here),
      el('label', { class: 'mini-label' }, '🐾 Ready', ready),
      el('label', { class: 'mini-label' }, '👋 Picked up', gone)),
    took, ...helped,
    el('div', { class: 'rc-buttons' },
      el('button', { class: 'link', type: 'button', onclick: () => { here.value = hhmm(a.starts_at); ready.value = hhmm(a.ends_at); showTook(); } }, 'Fill in the booked times'),
      el('button', { class: 'secondary', type: 'button', onclick: save }, 'Save times')),
    msg);
}

// Colour key under the day, so the colours never have to be memorised.
function drawKey() {
  $('kind-key').replaceChildren(...Object.keys(KINDS).map((k) => kindTag(k)));
}
// ---------- editing a booked appointment ----------
// Every change goes through the database's own checks (schedule rules, who can do
// what). Prices: the system's price is the default; changing it by hand is a
// deliberate extra step with a reason, and every change is logged.
const PRICE_REASONS = ['Goodwill', 'Vet staff', 'Trade', 'Care case', 'Fixing a mistake', 'Other'];
const HST = 0.13;
async function ensureServices() {
  if (!bk.services.length) {
    const { data } = await db.from('services').select('id, name, species, category, base_price, planned_minutes, active, sort_order').eq('active', true).order('sort_order');
    bk.services = data || [];
  }
  return bk.services;
}
function editControls(a, pets) {
  const panel = el('div');
  const msg = el('p', { class: 'error' });
  const run = async (fn, args) => {
    msg.textContent = '';
    const { error } = await db.rpc(fn, args);
    if (error) { msg.textContent = error.message; return false; }
    panel.replaceChildren(); await openDetail(a.id); load(); return true;
  };
  const box = (...kids) => panel.replaceChildren(el('div', { class: 'confirm edit-box' }, ...kids, msg,
    el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind')));
  const price = (i) => Number(i.quoted_price || 0);
  const clientPets = async () => (await db.from('pets').select('id, name, species').eq('client_id', a.client_id).eq('status', 'active').order('name')).data || pets;

  const lineRows = a.appointment_items.map((i) => el('div', { class: 'edit-line' },
    el('div', { class: 'edit-line-name' }, (i.pets ? petIcon(i.pets.species) + ' ' + i.pets.name + ' · ' : '') + i.description + ' · ' + money(i.quoted_price)),
    el('div', { class: 'small-actions' },
      el('button', { class: 'link', onclick: () => changeService(i) }, 'Change service'),
      el('button', { class: 'link', onclick: () => changePrice(i) }, 'Change price'),
      el('button', { class: 'link', onclick: () => changePet(i) }, 'Change pet'),
      a.appointment_items.length > 1 ? el('button', { class: 'link', onclick: () => box(el('p', {}, 'Remove "' + i.description + '" from this appointment?'),
        el('button', { class: 'secondary', onclick: () => run('remove_item', { p_item: i.id }) }, 'Yes, remove it')) }, 'Remove') : null)));

  async function serviceFields(species) {
    const list = (await ensureServices()).filter((s) => s.species === 'any' || s.species === species);
    const sel = el('select', {}, ...list.map((s) => el('option', { value: s.id }, s.name + ' · ' + money(s.base_price))));
    const level = el('select', {}, ...['No handling level', 'Level 1 · +$25', 'Level 2 · +$50', 'Level 3 · +$75'].map((t, n) => el('option', { value: n }, t)));
    const timing = el('select', {}, el('option', { value: 0 }, 'On plan'), el('option', { value: 10 }, 'Catch-up (+22%)'), el('option', { value: 40 }, 'Reset (+55%)'));
    return { sel, level, timing, nodes: [el('label', { class: 'mini-label' }, 'Service', sel), el('label', { class: 'mini-label' }, 'Handling level', level),
      el('label', { class: 'mini-label' }, 'Timing', timing), el('p', { class: 'line' }, 'The system works out the price.')] };
  }
  async function changeService(i) {
    const f = await serviceFields(i.pets?.species || 'dog');
    if (i.service_id) f.sel.value = i.service_id;
    box(el('p', {}, el('strong', {}, 'Change service')), ...f.nodes,
      el('button', { class: 'secondary', onclick: () => run('change_item_service', { p_item: i.id, p_service: f.sel.value, p_needs_level: Number(f.level.value), p_days_late: Number(f.timing.value) }) }, 'Save service'));
  }
  async function addService() {
    const all = await clientPets();
    const petSel = el('select', {}, ...all.map((p) => el('option', { value: p.id }, petIcon(p.species) + ' ' + p.name)));
    const species = () => all.find((p) => p.id === petSel.value)?.species || 'dog';
    let f = await serviceFields(species());
    const slot = el('div', {}, ...f.nodes);
    petSel.addEventListener('change', async () => { f = await serviceFields(species()); slot.replaceChildren(...f.nodes); });
    box(el('p', {}, el('strong', {}, 'Add a service or add-on')), el('label', { class: 'mini-label' }, 'Pet', petSel), slot,
      el('p', { class: 'line' }, 'The appointment gets longer by the service\'s booked time.'),
      el('button', { class: 'secondary', onclick: () => run('add_item', { p_appointment: a.id, p_pet: petSel.value, p_service: f.sel.value, p_needs_level: Number(f.level.value), p_days_late: Number(f.timing.value) }) }, 'Add it'));
  }
  function changePrice(i) {
    const amount = el('input', { type: 'number', step: '0.01', min: '0', value: price(i).toFixed(2) });
    const reason = el('select', {}, el('option', { value: '' }, 'Pick a reason...'), ...PRICE_REASONS.map((r) => el('option', { value: r }, r)));
    const note = el('input', { placeholder: 'Note (needed for "Other")' });
    const summary = el('p', { class: 'price-was' });
    const show = () => { summary.textContent = 'Was ' + money(price(i)) + '  →  now ' + money(Number(amount.value || 0)); };
    amount.addEventListener('input', show); show();
    box(el('p', {}, el('strong', {}, 'Change the price'), ' (' + i.description + ')'),
      el('p', { class: 'line' }, 'The system price is ' + money(price(i)) + '. A change is saved with your name and reason and shows on the Price changes list. A higher price needs the client\'s OK: you\'ll be asked for it next.'),
      el('label', { class: 'mini-label' }, 'New price', amount), el('label', { class: 'mini-label' }, 'Reason', reason), note, summary,
      el('button', { class: 'secondary', onclick: () => {
        if (!reason.value) { msg.textContent = 'Pick a reason first.'; return; }
        run('change_price', { p_item: i.id, p_new_price: Number(amount.value), p_reason: reason.value, p_note: note.value || null });
      } }, 'Confirm new price'));
  }
  async function changePet(i) {
    const all = await clientPets();
    const sel = el('select', {}, ...all.map((p) => el('option', { value: p.id }, petIcon(p.species) + ' ' + p.name)));
    if (i.pet_id) sel.value = i.pet_id;
    box(el('p', {}, el('strong', {}, 'Which pet is "' + i.description + '" for?')), sel,
      el('button', { class: 'secondary', onclick: () => run('change_item_pet', { p_item: i.id, p_pet: sel.value }) }, 'Save pet'));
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
  function closeOut() {
    const sub = a.appointment_items.reduce((t, i) => t + price(i), 0);
    const tax = Math.round(sub * HST * 100) / 100;
    const total = Math.round((sub + tax) * 100) / 100;
    const amount = el('input', { type: 'number', step: '0.01', min: '0', value: total.toFixed(2) });
    let method = 'debit';
    const seg = el('div', { class: 'seg' }, ...[['debit', 'Debit'], ['credit', 'Credit'], ['cash', 'Cash'], ['etransfer', 'E-transfer'], ['other', 'Other']].map(([v, t]) =>
      el('button', { 'data-v': v, class: v === method ? 'on' : '', onclick: (e) => { method = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); } }, t)));
    const note = el('input', { placeholder: 'Note (optional, e.g. tip included)' });
    box(el('p', {}, el('strong', {}, '💳 Cash out')),
      el('div', { class: 'd-row' }, el('span', {}, 'Services'), el('strong', {}, money(sub))),
      el('div', { class: 'd-row' }, el('span', {}, 'HST 13%'), el('strong', {}, money(tax))),
      el('div', { class: 'd-row total' }, el('span', {}, 'Total'), el('strong', {}, money(total))),
      el('p', { class: 'line' }, 'Take the payment on the TD terminal first, then record it here. Tips: type the amount actually paid.'),
      el('p', { class: 'line' }, '💸 Paying by e-Transfer? Cash out as E-transfer now: the Interac email confirms it when it arrives (tips are fine), and you hear about it if it never comes.'),
      el('label', { class: 'mini-label' }, 'Amount paid', amount), el('p', { class: 'mini-label' }, 'How'), seg, note,
      el('button', { class: 'primary', onclick: () => run('close_with_payment', { p_appointment: a.id,
        p_payments: [{ amount: Number(amount.value), method, note: note.value || null }] }) }, 'Record payment & cash out'));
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
      el('button', { class: 'chip', onclick: addService }, '+ Add service'),
      el('button', { class: 'chip', onclick: changeLength }, 'Length'),
      el('button', { class: 'chip', onclick: changeGroomer }, 'Groomer'),
      el('button', { class: 'chip', onclick: changeNote }, 'Note'),
      el('button', { class: 'chip', onclick: bookNext }, 'Book next visit (6 wks)'),
      el('button', { class: 'chip close-chip', onclick: closeOut }, '💳 Cash out')),
    panel);
}

// ---------- To cash out: finished visits not cashed out yet, and e-Transfers to check ----------
const notPersonal = (rows) => rows.filter((a) => !personalClientIds.has(a.client_id));
// The bar on the day screen counts the last 2 weeks only, so the old DaySmart backlog doesn't look like
// something's wrong. Everything (old included) is still on "To cash out" when you tap it.
const RECENT_DAYS = 14;
async function countToClose() {
  const since = new Date(Date.now() - RECENT_DAYS * 86400000).toISOString();
  const [open, etr, auto, old] = await Promise.all([
    db.from('appointments').select('id, client_id').eq('status', 'booked').lt('ends_at', new Date().toISOString()).gte('starts_at', since).limit(2000),
    db.from('etransfers').select('id', { count: 'exact', head: true }).eq('status', 'check').gte('received_at', since),
    db.from('etransfers').select('id', { count: 'exact', head: true }).eq('status', 'matched').is('reviewed_at', null).gte('received_at', since),
    db.from('appointments').select('id', { count: 'exact', head: true }).eq('status', 'booked').lt('starts_at', since)]);
  const nr = await db.from('etransfers_not_received').select('payment_id', { count: 'exact', head: true });
  // Goes on the "Needs you" row (same rule as before: last 2 weeks only; the old backlog is under More › To cash out).
  needs.cash = { n: notPersonal(open.data || []).length, m: etr.count || 0, r: auto.count || 0, k: nr.count || 0 };
  drawNeeds();
}

async function showToClose() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const msg = el('p', { class: 'error' });
  const total = (a) => Math.round(a.appointment_items.reduce((t, i) => t + Number(i.final_price ?? i.quoted_price ?? 0), 0) * 1.13 * 100) / 100;
  const who = (a) => [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ');
  const pets = (a) => [...new Set(a.appointment_items.map((i) => i.pets?.name).filter(Boolean))].join(', ');
  const [open, etr, auto] = await Promise.all([
    db.from('appointments').select('id, client_id, starts_at, source, clients ( first_name, last_name ), appointment_items ( quoted_price, final_price, pets ( name ) )')
      .eq('status', 'booked').lt('ends_at', new Date().toISOString()).order('starts_at', { ascending: false }).limit(2000),
    db.from('etransfers').select('id, received_at, amount, sender, note').eq('status', 'check').order('received_at', { ascending: false }),
    db.from('etransfers').select('id, received_at, amount, sender, tip, appointments ( id, starts_at, clients ( first_name, last_name ), appointment_items ( quoted_price, final_price, pets ( name ) ) )')
      .eq('status', 'matched').is('reviewed_at', null).order('received_at', { ascending: false })]);
  const visits = notPersonal(open.data || []);
  const [nrRes, scoreRes] = await Promise.all([
    db.from('etransfers_not_received').select('payment_id, amount, taken_at, starts_at, first_name, last_name').order('starts_at'),
    db.rpc('staff_etransfer_scorecard')]);
  const again = async (fn, args) => {
    const { error } = await db.rpc(fn, args);
    if (error) { msg.textContent = error.message; return; }
    showToClose(); load();
  };
  // e-Transfers waiting: pick the visit it pays for (open visits up to 30 days before it).
  const etrBoxes = (etr.data || []).map((e) => {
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
  });
  // Automatic matches: a person checks each one ("Looks right" or "Undo").
  const autoRows = (auto.data || []).map((e) => {
    const a = e.appointments;
    return el('div', { class: 'd-sec' },
      el('div', { class: 'd-row' }, el('span', {}, shortDate.format(new Date(e.received_at)) + ' · ' + e.sender), el('strong', {}, money(e.amount))),
      a ? el('div', { class: 'line' }, '→ ' + who(a) + (pets(a) ? ' · ' + pets(a) : '') + ' · visit ' + shortDate.format(new Date(a.starts_at))
        + ' · ' + money(total(a)) + (Number(e.tip) > 0 ? ' + ' + money(e.tip) + ' tip' : '')) : null,
      el('div', { class: 'small-actions' },
        el('button', { class: 'secondary', onclick: () => again('staff_etransfer_ok', { p_id: e.id }) }, '✓ Looks right'),
        el('button', { class: 'link', onclick: () => confirm('Undo this match? The payment is removed and the visit goes back on To cash out.') && again('staff_etransfer_undo', { p_id: e.id }) }, 'Undo')));
  });
  const allOk = autoRows.length > 1 ? el('button', { class: 'link', onclick: async () => {
    if (!confirm('Mark all ' + autoRows.length + ' automatic matches as checked?')) return;
    for (const e of auto.data) { const { error } = await db.rpc('staff_etransfer_ok', { p_id: e.id }); if (error) { msg.textContent = error.message; break; } }
    showToClose(); load();
  } }, 'I checked them all: mark all as right') : null;
  // Cashed out as e-Transfer at pickup, but no Interac email after 7 days.
  const nrRows = (nrRes.data || []).map((p) => el('div', { class: 'd-sec' },
    el('div', { class: 'd-row' }, el('span', {}, 'Visit ' + shortDate.format(new Date(p.starts_at)) + ' · ' + [p.first_name, p.last_name].filter(Boolean).join(' ')), el('strong', {}, money(p.amount))),
    el('div', { class: 'small-actions' },
      el('button', { class: 'secondary', onclick: () => again('staff_etransfer_found', { p_payment: p.payment_id, p_note: null }) }, 'Found it / paid'),
      el('button', { class: 'link', onclick: () => confirm('Still owed? The payment is removed and ' + money(p.amount) + ' goes on their balance for the next visit.') && again('staff_etransfer_still_owed', { p_payment: p.payment_id }) }, 'Still owed'))));
  const sc = scoreRes.data || {};
  const score = el('p', { class: 'line' }, '📊 Last 30 days: ' + (sc.confirmed || 0) + ' e-Transfers confirmed your cash-out · '
    + (sc.auto_closed || 0) + ' cashed out visits by themselves · ' + (sc.mismatch || 0) + " didn't match · " + (sc.not_received || 0) + ' not received');
  const visitRows = visits.map((a) => el('div', { class: 'd-sec' },
    el('div', { class: 'd-row' }, el('span', {}, shortDate.format(new Date(a.starts_at)) + ' · ' + who(a) + (pets(a) ? ' · ' + pets(a) : '')), el('strong', {}, money(total(a)))),
    el('div', { class: 'small-actions' },
      el('button', { class: 'secondary', onclick: () => { openCloseFor = a.id; openDetail(a.id); } }, '💳 Cash out'),
      el('button', { class: 'link', onclick: () => confirm('Mark this visit as never happened? No fee and no text.') && again('staff_didnt_happen', { p_appointment: a.id }) }, "Didn't happen"))));
  const oldDs = visits.filter((a) => a.source === 'daysmart');
  const before = el('input', { type: 'date' });
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'd-head' }, el('h2', {}, 'To cash out'), closeBtn()), msg, score,
    nrRows.length ? el('h3', {}, '🔔 E-Transfers not received (' + nrRows.length + ')') : null,
    nrRows.length ? el('p', { class: 'line' }, 'Cashed out as e-Transfer at pickup, but no Interac email after 7 days.') : null, ...nrRows,
    el('h3', {}, '✅ Auto-matched e-Transfers: please check (' + autoRows.length + ')'),
    autoRows.length ? el('p', { class: 'line' }, 'These cashed out visits by themselves. Check each is the right client and visit. Undo puts everything back.') : el('p', { class: 'muted' }, 'Nothing waiting.'),
    ...autoRows, allOk,
    el('h3', {}, '💸 E-Transfers to check (' + etrBoxes.length + ')'),
    etrBoxes.length ? el('button', { class: 'link', onclick: async () => {
      const { data, error } = await db.rpc('staff_etransfer_retry');
      if (error) { msg.textContent = error.message; return; }
      msg.textContent = data + ' more matched (they are now in the list above to check).'; showToClose(); load();
    } }, '↻ Try matching these again') : null,
    etrBoxes.length ? null : el('p', { class: 'muted' }, 'None. E-Transfers that match a visit cash it out by themselves.'), ...etrBoxes,
    el('h3', {}, '🧾 Visits to cash out (' + visitRows.length + ')'),
    visitRows.length ? null : el('p', { class: 'muted' }, 'All caught up!'), ...visitRows,
    oldDs.length ? el('details', { class: 'd-box' }, el('summary', {}, 'Old DaySmart visits (' + oldDs.length + '): cash out in one go'),
      el('p', { class: 'line' }, 'For tickets DaySmart never closed, paid by card or cash before the new system. Matching e-Transfers cash out first by themselves. Everything still open before this date is cashed out as "paid, method not recorded":'),
      before, el('button', { class: 'secondary', onclick: async () => {
        if (!before.value) { msg.textContent = 'Pick a date.'; return; }
        if (!confirm('Cash out every old DaySmart visit before ' + before.value + ' as paid (method not recorded)?')) return;
        const { data, error } = await db.rpc('staff_close_backlog', { p_before: before.value });
        if (error) { msg.textContent = error.message; return; }
        msg.textContent = 'Cashed out ' + data + ' old visits.'; showToClose(); load();
      } }, 'Cash out old visits')) : null));
}

// ---------- Onboarding: who has done the welcome, details, policies and preferences ----------
$('open-onboarding').addEventListener('click', () => showOnboarding());
const PREF_DAY_NAMES = { mon: 'Mon', tue: 'Tue', wed: 'Wed', thu: 'Thu', fri: 'Fri', sat: 'Sat' };
const PREF_WHEN_NAMES = { morning: 'AM', midday: 'midday', after2: 'after 2' };
function prefsText(p) {
  if (!p) return '';
  const days = (p.days || []).map((d) => PREF_DAY_NAMES[d.day] + ' ' + (d.when || []).map((w) => PREF_WHEN_NAMES[w]).join('/')).join(', ');
  return [days, p.how_often === 'help' ? 'needs help choosing how often' : 'every ' + p.how_often + ' wks',
    p.same_groomer ? 'same groomer' : 'any groomer', p.earlier_ok ? 'open to earlier spots' : '',
    (p.alternate || []).length ? 'cat alternates nails/full' : '', p.notes ? '“' + p.notes + '”' : ''].filter(Boolean).join(' · ');
}
async function showOnboarding() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const [{ data, error }, site] = await Promise.all([db.rpc('staff_onboarding'),
    db.from('app_settings').select('value').eq('key', 'texting').maybeSingle()]);
  const base = (site.data?.value?.site || 'https://app.crzy4k9s.ca/').replace(/\/?$/, '/');
  const rows = data || [];
  let filter = 'todo';
  const list = el('div');
  const count = (k) => rows.filter((r) => r[k]).length;
  const done = (r) => r.welcomed && r.details_ok && r.policies_ok && r.prefs_ok;
  const tick = (ok, label) => el('span', { class: 'who-tag ' + (ok ? 'ellice' : 'shauntra') }, (ok ? '✓ ' : '✗ ') + label);
  const draw = () => list.replaceChildren(...rows.filter((r) => filter === 'all' || (filter === 'todo' ? !done(r) : done(r))).map((r) =>
    el('div', { class: 'd-sec' },
      el('div', { class: 'd-row' }, el('span', {}, r.name), el('small', {}, r.next_visit ? 'next ' + shortDate.format(new Date(r.next_visit)) : 'no visit booked')),
      el('div', { class: 'd-tags' }, tick(r.welcomed, 'welcome'), tick(r.details_ok, 'details'), tick(r.policies_ok, 'policies'), tick(r.prefs_ok, 'preferences')),
      r.prefs ? el('div', { class: 'line' }, prefsText(r.prefs)) : null,
      el('div', { class: 'small-actions' }, el('button', { class: 'link', onclick: async (e) => {
        const link = base + '?c=' + r.link_code;
        try { await navigator.clipboard.writeText(link); e.target.textContent = 'Copied ✓'; } catch { prompt('Copy this link:', link); }
      } }, 'Copy their link')))));
  const seg = el('div', { class: 'seg' }, ...[['todo', 'Not finished'], ['done', 'Finished'], ['all', 'Everyone']].map(([v, t]) =>
    el('button', { class: v === filter ? 'on' : '', onclick: (e) => { filter = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget); draw(); } }, t)));
  draw();
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'd-head' }, el('h2', {}, '👋 Onboarding'), closeBtn()),
    error ? el('p', { class: 'error' }, error.message) : null,
    el('p', { class: 'line' }, rows.length + ' active clients · ' + count('welcomed') + ' saw the welcome · ' + count('details_ok') + ' details complete · '
      + count('policies_ok') + ' signed policies · ' + count('prefs_ok') + ' gave preferences · ' + rows.filter(done).length + ' finished'),
    el('p', { class: 'line' }, 'Nothing is sent from here. When you are ready to invite clients, copy a link, or we switch on invite texts together.'),
    seg, list));
}

// ---------- price-change list (last 2 weeks) ----------
async function showPriceChanges() {
  const box = $('detail');
  box.hidden = false; document.body.classList.add('detail-open');
  const since = new Date(Date.now() - 14 * 86400000).toISOString();
  const { data, error } = await db.from('price_changes')
    .select('what, old_price, new_price, reason, note, changed_at, staff ( display_name ), appointments ( starts_at, clients ( first_name, last_name ) )')
    .gte('changed_at', since).order('changed_at', { ascending: false });
  box.replaceChildren(el('div', { class: 'detail-card' },
    el('div', { class: 'd-head' }, el('h2', {}, 'Price changes, last 2 weeks'), closeBtn()),
    error ? el('p', { class: 'error' }, error.message) : null,
    ...(data || []).map((c) => el('div', { class: 'd-sec' },
      el('div', { class: 'd-row' }, el('span', {}, shortDate.format(new Date(c.changed_at)) + ' · ' + (c.staff?.display_name || 'System')),
        el('strong', {}, money(c.old_price) + ' → ' + money(c.new_price))),
      el('div', { class: 'line' }, [c.appointments?.clients?.first_name, c.appointments?.clients?.last_name].filter(Boolean).join(' ') + ' · ' + c.what),
      el('div', { class: 'line' }, c.reason + (c.note ? ': ' + c.note : '')))),
    (data || []).length ? null : el('p', { class: 'muted' }, 'No price changes in the last 2 weeks.')));
}

// ---------- messages between Ellice and Shauntra ----------
// New messages sit at the top of the screen (urgent ones in red) until the
// person taps "Got it". The screen checks for new ones every 30 seconds and
// whenever the app is reopened.
const QUICK_MESSAGES = ['Your client is here', 'Running late', 'Client is running late', 'Can you call me?', 'Pick-up is ready', 'Need a hand when you have a sec'];
let staffList = [];
let seenMessageIds = new Set();
async function loadMessages() {
  if (!me) return;
  const since = new Date(Date.now() - 7 * 86400000).toISOString();
  const { data, error } = await db.from('staff_notes')
    .select('id, body, urgent, created_at, done, done_at, to_id, author_id, author:staff!staff_notes_author_id_fkey ( display_name ), done_by_staff:staff!staff_notes_done_by_fkey ( display_name )')
    .gte('created_at', since).order('created_at', { ascending: false }).limit(40);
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
      el('button', { class: 'urgent-ok', onclick: async () => { await db.rpc('ack_staff_message', { p_id: urgentOne.id }); loadMessages(); } }, 'Got it ✓'),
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
    el('button', { class: 'msg-ok', onclick: async () => { await db.rpc('ack_staff_message', { p_id: m.id }); loadMessages(); } }, 'Got it ✓')));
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
    el('button', { class: 'mini', onclick: () => showMove() }, 'Move'),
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

  // Move: pick a day, tap one of the times that work (same checks as the move itself).
  function showMove() {
    let moveDay = dayOf(a.starts_at);
    const anyway = el('input', { type: 'checkbox' });
    const dateIn = el('input', { type: 'date', value: moveDay });
    const times = el('div');
    const msg = el('p', { class: 'error' });
    const confirmBox = el('div');
    const fmtDay = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'long', month: 'short', day: 'numeric' });
    const label = el('strong', { class: 'move-day' });
    async function draw() {
      label.textContent = fmtDay.format(torontoMidnight(moveDay).getTime() + 12 * 3600000);
      dateIn.value = moveDay; confirmBox.replaceChildren(); msg.textContent = '';
      times.replaceChildren(el('p', { class: 'line' }, 'Finding times that work...'));
      const { data, error } = await db.rpc('staff_move_times', { p_appointment: a.id, p_day: moveDay, p_any: anyway.checked });
      if (error) { times.replaceChildren(); msg.textContent = error.message; return; }
      if (!data.length) { times.replaceChildren(el('p', { class: 'line' }, 'No times work on this day. Try the next day with ›.')); return; }
      const parts = [['Morning', 0, 12], ['Afternoon', 12, 17], ['Evening', 17, 24]];
      times.replaceChildren();
      for (const [name, from, to] of parts) {
        const inPart = data.filter((t) => { const h = Number(new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', hour12: false }).format(new Date(t))); return h >= from && h < to; });
        if (!inPart.length) continue;
        times.append(el('p', { class: 'mini-label' }, name), el('div', { class: 'times' }, ...inPart.map((t) => el('button', { onclick: (e) => {
          for (const x of times.querySelectorAll('button')) x.classList.toggle('on', x === e.currentTarget);
          confirmBox.replaceChildren(el('div', { class: 'confirm' },
            el('p', {}, 'Move to ' + label.textContent + ' at ' + timeFmt.format(new Date(t)) + '?'),
            el('button', { class: 'primary', onclick: async () => {
              const alone = await leftAlone(a.id);
              const { error: e2 } = await db.rpc(anyway.checked ? 'move_appointment_anyway' : 'move_appointment', { p_appointment: a.id, p_new_start: t });
              if (e2) msg.textContent = e2.message; else doneWithWarning(alone);
            } }, 'Move it')));
        } }, timeFmt.format(new Date(t))))));
      }
    }
    dateIn.addEventListener('change', () => { if (dateIn.value) { moveDay = dateIn.value; draw(); } });
    anyway.addEventListener('change', draw);
    panel.replaceChildren(el('div', { class: 'confirm move-box' },
      el('div', { class: 'nav move-nav' },
        el('button', { onclick: () => { moveDay = addDays(moveDay, -1); draw(); }, 'aria-label': 'Previous day' }, '‹'),
        label,
        el('button', { onclick: () => { moveDay = addDays(moveDay, 1); draw(); }, 'aria-label': 'Next day' }, '›')),
      el('label', { class: 'mini-label' }, 'Or pick a date ', dateIn),
      times, confirmBox,
      el('label', { class: 'check ignore-rules' }, anyway, ' Show times outside the rules (only for a move you have planned)'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
    draw();
  }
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
        p.pass_available ? 'Confirm cancel: VIP pass, no fee' : 'Confirm cancel' + (Number(p.fee_amount) > 0 ? ': ' + money(p.fee_amount) + ' fee' : '')),
      // "Charge the fee instead" (Ellice, Dec 11): keep the client's once-a-year pass for something bigger.
      p.pass_available ? el('button', { class: 'link', onclick: () => go(false) }, 'Charge the fee instead (' + money(p.full_fee) + ')') : null,
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Keep it'), msg));
  }
  // Late arrival policy: 10+ min late without letting us know -> $20. 20+ min late: $20 if we fit them in
  // (even if they let us know), or a 50% late cancellation if we can't.
  function showLate() {
    const msg = el('p', { class: 'error' });
    const run = async (fit) => {
      const { data, error } = await db.rpc('staff_late_arrival', { p_appointment: a.id, p_fit: fit });
      if (error) { msg.textContent = error.message; return; }
      if (!data.ok) { msg.textContent = data.error === 'already' ? 'A late fee is already on this visit.' : 'That didn\'t save.'; return; }
      closeDetail(); load();
    };
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', {}, 'Late arrival. No fee if they let us know before their time and arrived within 20 minutes.'),
      el('button', { class: 'secondary', onclick: () => run(true) }, 'We fit them in: $20 late fee'),
      el('button', { class: 'secondary', onclick: () => run(false) }, 'Over 20 min, couldn\'t fit: cancel, 50% fee'),
      el('p', { class: 'muted' }, 'Fees go on their next visit. An unused VIP "life happens" pass covers the 50% late cancellation.'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  async function showNoShow() {
    const msg = el('p', { class: 'error' });
    const passReady = (await db.rpc('staff_vip_pass_ready', { p_appointment: a.id })).data === true;
    const why = (await db.rpc('no_show_preview', { p_appointment: a.id })).data?.reason;   // paste-in 93
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', { class: 'fee-reason' }, why || 'No-show: the full estimate is recorded as a fee.'),
      el('p', { class: 'muted' }, 'The fee is added to the client\'s next visit.'),
      el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('mark_no_show', { p_appointment: a.id });
        if (r.error) { msg.textContent = r.error.message; return; }
        if (a.clients?.phone) await sendTemplate(a, 'no_show');
        closeDetail(); load();
      } }, 'Yes, no-show'),
      // VIPs: once a year, a no-show is forgiven if they got back to us the same day (Ellice, Dec 6). No text is sent.
      passReady ? el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('mark_no_show', { p_appointment: a.id, p_vip_pass: true });
        if (r.error) { msg.textContent = r.error.message; return; }
        closeDetail(); load();
      } }, '⭐ They got back to us today: use the VIP pass, no fee') : null,
      passReady ? el('p', { class: 'muted' }, 'VIP pass: once a year, one late cancellation OR one no-show where they get back to us the same day.') : null,
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  // Opened from the visit sheet's Move / Cancel / No-show / Late: open that panel straight away.
  if (openPanelFor && openPanelFor.id === a.id) {
    const w = openPanelFor.which; openPanelFor = null;
    setTimeout(() => { ({ move: showMove, cancel: showCancel, noshow: showNoShow, late: showLate })[w]?.(); box.scrollIntoView({ block: 'start' }); }, 0);
  }
  return box;
}

// ---------- booking a new appointment ----------
// Four numbered steps: client, pet, service, time. Tapping a time shows a
// summary to confirm; after booking, a green "Booked" note stays at the top
// and the new appointment is highlighted in the day.
const bk = { client: null, pets: [], services: [], pet: null, level: 0, late: 0, staff: null, species: 'dog', pick: null, estimate: null };
const CATEGORY_NAMES = { groom: 'Full grooms', bath_tidy: 'Bath & tidy', specialist: 'Specialist', nails: 'Nails', add_on: 'Add-ons', program: 'Programs', consult: 'Consults' };
const TIMING_HELP = { 0: 'Up to 1 week late.', 10: '8 days to 4 weeks late (+22% of base).', 40: '5 or more weeks late (+55% of base).' };
const petIcon = (sp) => (sp === 'cat' ? '🐱' : '🐶');

// ---------- what KIND of appointment (the colours used in DaySmart) ----------
// Groomers keep their own colours on name tags and column headings
// (Ellice purple, Shauntra red); the card or block colour shows the kind.
const KINDS = {
  closed:   { label: 'Closed' },
  personal: { label: 'Personal' },
  block:    { label: 'Time block' },
  newclient:{ label: 'New client' },
  strip:    { label: 'Hand strip' },
  shedding: { label: 'Shedding' },
  feline:   { label: 'Feline' },
  nails:    { label: 'Nail trim' },
  dog:      { label: 'Full service dog' },
};
function kindOf(a) {
  if (a.status === 'done') return 'closed';
  if (personalClientIds.has(a.client_id)) return 'personal';
  if (firstVisitClients.has(a.client_id)) return 'newclient';
  const words = a.appointment_items.map((i) => (i.description || '').toLowerCase());
  const all = words.join(' ');
  if (/strip/.test(all)) return 'strip';
  if (/shed|undercoat/.test(all)) return 'shedding';
  if (a.appointment_items.some((i) => i.pets?.species === 'cat') || /feline|cat\b/.test(all)) return 'feline';
  if (words.length && words.every((w) => /nail/.test(w))) return 'nails';
  return 'dog';
}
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
segment('level-seg', (v) => { bk.level = Number(v); refreshBooking('level'); });
segment('timing-seg', (v) => { bk.late = Number(v); $('timing-help').textContent = TIMING_HELP[v]; refreshBooking('timing'); });
segment('groomer-seg', (v) => { bk.staff = v; refreshBooking('groomer'); });
segment('np-species-seg', (v) => { bk.species = v; });
$('ignore-rules').addEventListener('change', (e) => {
  if (e.target.checked && !confirm('Book outside the rules?\n\nThis skips the no-gaps rule, nail grouping, daily limits and CLOSED days. Only for a squeeze-in you have planned.')) e.target.checked = false;
  refreshBooking('rules');
});

$('new-appt').addEventListener('click', async () => {
  $('booking').hidden = false; $('new-appt').hidden = true; $('booked-banner').hidden = true;
  $('booking-day').textContent = $('date-label').textContent;
  if (!bk.services.length) {
    const { data } = await db.from('services').select('id, name, species, category, base_price, planned_minutes, active, sort_order').eq('active', true).order('sort_order');
    bk.services = data || [];
  }
  searchClients();
});
$('close-booking').addEventListener('click', resetBooking);
function resetBooking() {
  document.getElementById('again-hint')?.remove();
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
  const { data } = await db.from('pets').select('id, name, species, weight_lbs').eq('client_id', bk.client.id).eq('status', 'active').order('name');
  bk.pets = data || [];
  bk.pet = bk.pets.find((p) => p.id === selectId) || bk.pets[0] || null;
  drawPets();
  fillServices();
}
function drawPets() {
  if (!bk.pets.length) { $('pet-tiles').replaceChildren(el('p', { class: 'line' }, 'No pets yet. Tap "+ New pet".')); return; }
  $('pet-tiles').replaceChildren(...bk.pets.map((p) =>
    el('button', { class: 'tile' + (bk.pet && p.id === bk.pet.id ? ' on' : ''), onclick: () => { bk.pet = p; drawPets(); fillServices(); } },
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
    ...g.items.map((s) => el('option', { value: s.id }, s.name + ' · ' + money(s.base_price) + (s.planned_minutes ? ' · ' + s.planned_minutes + ' min' : ''))))));
  refreshBooking();
}
$('service').addEventListener('change', () => refreshBooking('service'));

async function refreshBooking(changed) {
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
  const est = await db.rpc('quote_price', { p_service: service, p_needs_level: bk.level, p_days_late: bk.late });
  bk.estimate = est.error ? null : est.data;
  $('estimate').textContent = est.error ? '–' : money(est.data);
  $('times').replaceChildren(el('p', { class: 'line' }, 'Finding open times...'));
  const { data: times, error } = await db.rpc($('ignore-rules').checked ? 'available_starts_any' : 'available_starts', { p_pet: pet.id, p_service: service, p_day: day, p_staff: bk.staff });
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
  $('confirm-box').replaceChildren(
    el('p', { class: 'confirm-title' }, 'Book this?'),
    el('p', {}, el('strong', {}, petIcon(pet.species) + ' ' + pet.name), ' · ' + s.name),
    el('p', {}, $('date-label').textContent + ', ' + timeFmt.format(new Date(t)) + (s?.planned_minutes ? ' – ' + timeFmt.format(end) : '') + groomer),
    el('p', {}, 'Estimate: ', el('strong', {}, money(bk.estimate))),
    el('button', { class: 'primary', onclick: (e) => book(t, e.target, msg) }, 'Book it'),
    el('button', { class: 'link', onclick: () => { bk.pick = null; $('confirm-box').hidden = true; for (const b of $('times').querySelectorAll('button')) b.classList.remove('on'); } }, 'Pick a different time'),
    msg);
  $('confirm-box').hidden = false;
  $('confirm-box').scrollIntoView({ behavior: 'smooth', block: 'center' });
}
let justBooked = null;
async function book(startIso, button, msg) {
  const pet = currentPet(); const s = currentService();
  button.disabled = true; button.textContent = 'Booking...';
  const { data: id, error } = await db.rpc($('ignore-rules').checked ? 'book_appointment_anyway' : 'book_appointment', {
    p_pet: pet.id, p_service: $('service').value, p_starts: startIso,
    p_needs_level: bk.level, p_days_late: bk.late,
    p_staff: bk.staff, p_notes: $('notes').value || null,
  });
  if (error) { msg.textContent = error.message; button.disabled = false; button.textContent = 'Book it'; return; }
  justBooked = id;
  const banner = $('booked-banner');
  banner.replaceChildren(
    el('strong', {}, '✓ Booked'),
    el('span', {}, ' ' + pet.name + ' · ' + s.name + ' · ' + $('date-label').textContent + ' at ' + timeFmt.format(new Date(startIso)) + ' · Estimate ' + money(bk.estimate)),
    el('button', { class: 'link', onclick: () => { banner.hidden = true; } }, 'OK'));
  banner.hidden = false;
  resetBooking();
  $('booked-banner').hidden = false;
  await load();
  window.scrollTo({ top: 0, behavior: 'smooth' });
}

// ---------- timeline view: the day at a glance, one column per groomer ----------
const OPEN_HOUR = 9, CLOSE_HOUR = 20, PX_PER_HOUR = 56;
// The day opens on the hour grid, one column per groomer, like DaySmart (audit plan stage 7, Dec 11).
// Once per device: switch to the grid; after that whatever they pick last is remembered.
if (saved('gridDefault', '') !== '1') { remember('view', 'timeline'); remember('dayView', 'timeline'); remember('gridDefault', '1'); }
let view = saved('view', 'timeline');
if (!['list', 'timeline', 'month'].includes(view)) view = 'timeline';
$('view-list').addEventListener('click', () => { view = 'list'; remember('view', view); remember('dayView', view); load(); });
$('tab-today').addEventListener('click', () => {
  if (view !== 'month') day = todayInToronto();
  view = saved('dayView', 'timeline'); remember('view', view); load();
});
// 🔍 Find a client: one search box that drops down under the header (🔍 at the top, or the Clients tab).
function openFind() {
  closeMore();
  $('find-panel').hidden = false;
  window.scrollTo({ top: 0, behavior: 'smooth' });
  $('find-client').focus();
}
function closeFind() { $('find-panel').hidden = true; $('find-client').value = ''; $('find-results').replaceChildren(); findArchived = false; }
$('open-find').addEventListener('click', () => ($('find-panel').hidden ? openFind() : closeFind()));
$('close-find').addEventListener('click', closeFind);
$('open-clients').addEventListener('click', openFind);
// ☰ More: everything that used to sit on Home (sign out, colour key, salon closed, list/hour) lives here now.
function closeMore() { $('more-menu').hidden = true; $('open-more').classList.remove('on'); document.body.classList.remove('more-open'); }
$('open-more').addEventListener('click', (e) => {
  e.stopPropagation();
  const m = $('more-menu'); m.hidden = !m.hidden;
  $('open-more').classList.toggle('on', !m.hidden); document.body.classList.toggle('more-open', !m.hidden);
});
document.addEventListener('click', (e) => { if (!$('more-menu').hidden && !e.target.closest('#more-menu, #open-more')) closeMore(); });
for (const id of ['open-requests', 'open-learn', 'open-prices', 'open-onboarding', 'open-todos', 'open-message-menu', 'open-cashout', 'close-day', 'view-list', 'view-timeline'])
  $(id).addEventListener('click', closeMore);
$('open-todos').addEventListener('click', () => openTodos());
$('open-message-menu').addEventListener('click', () => $('open-message').click());
$('open-cashout').addEventListener('click', () => showToClose());
// Swipe left/right on the day to change day (like flipping a page). The arrows still work.
{
  let sx = 0, sy = 0, st = 0;
  const area = $('day');
  area.addEventListener('touchstart', (e) => { const t = e.touches[0]; sx = t.clientX; sy = t.clientY; st = Date.now(); }, { passive: true });
  area.addEventListener('touchend', (e) => {
    if (view === 'month' || !$('booking').hidden || !e.target.closest('#timeline, #list, #next-up, #day-summary, #empty, #closed-day')) return;
    const t = e.changedTouches[0], dx = t.clientX - sx, dy = t.clientY - sy;
    if (Date.now() - st < 600 && Math.abs(dx) > 70 && Math.abs(dy) < 45) $(dx < 0 ? 'next' : 'prev').click();
  }, { passive: true });
}
$('view-timeline').addEventListener('click', () => { view = 'timeline'; remember('view', view); remember('dayView', view); load(); });
$('view-month').addEventListener('click', () => { view = 'month'; remember('view', view); load(); });

// ---------- month ----------
// One square per day: how many appointments and booked hours each groomer has,
// and whether anyone has personal time. Tap a day to open it.
async function drawMonth() {
  const first = day.slice(0, 8) + '01';
  const next = addMonths(first, 1);
  const from = torontoMidnight(first).toISOString();
  const to = torontoMidnight(next).toISOString();
  const box = $('month');
  box.replaceChildren(el('p', { class: 'muted' }, 'Loading the month...'));
  const [ap, off, caps] = await Promise.all([
    db.from('appointments').select('starts_at, ends_at, status, appointment_staff ( staff_id, staff ( display_name ) )')
      .gte('starts_at', from).lt('starts_at', to).in('status', ['booked', 'done']),
    db.from('time_off').select('staff_id, starts_at, ends_at, reason, staff ( display_name )').lt('starts_at', to).gt('ends_at', from),
    db.from('staff').select('display_name, max_daily_minutes').eq('active', true),
  ]);
  // A full day = the groomer's daily cap (Ellice 8 h, Shauntra 6 h) so the bars mean the same thing every day.
  const cap = Object.fromEntries((caps.data || []).map((r) => [r.display_name, r.max_daily_minutes || 480]));
  if (ap.error) { box.replaceChildren(el('p', { class: 'error' }, 'Could not load the month: ' + ap.error.message)); return; }
  const dayKey = (iso) => new Intl.DateTimeFormat('en-CA', { timeZone: TZ }).format(new Date(iso));
  const tally = {}; // date -> name -> { n, mins }
  for (const a of ap.data) {
    for (const s of a.appointment_staff) {
      if (showMine && s.staff_id !== me.id) continue;
      const name = s.staff?.display_name || 'Groomer';
      const t = ((tally[dayKey(a.starts_at)] ??= {})[name] ??= { n: 0, mins: 0 });
      t.n += 1; t.mins += minutesBetween(a.starts_at, a.ends_at);
    }
  }
  const offDays = {}; // date -> set of names with SOME personal time
  const closedDays = {}; // date -> set of names closed all day
  for (const t of off.data || []) {
    if (showMine && t.staff_id !== me.id) continue;
    const whole = minutesBetween(t.starts_at, t.ends_at) >= 480;
    for (let d = dayKey(t.starts_at); d <= dayKey(new Date(new Date(t.ends_at) - 1)) && d < next; d = addDays(d, 1)) {
      ((whole ? closedDays : offDays)[d] ??= new Set()).add(t.staff?.display_name || 'Groomer');
    }
  }
  for (let d = first; d < next; d = addDays(d, 1)) {
    const wd = new Date(d + 'T12:00:00Z').getUTCDay();
    for (const n of Object.keys(workDays || {})) {
      if (showMine && n !== me.display_name) continue;
      if (!workDays[n].has(wd) && !(tally[d] || {})[n]) (closedDays[d] ??= new Set()).add(n);
    }
  }
  const today = todayInToronto();
  const lead = new Date(first + 'T12:00:00Z').getUTCDay(); // 0 = Sunday
  const cells = [];
  for (let i = 0; i < lead; i++) cells.push(el('div', { class: 'm-cell empty' }));
  for (let d = first; d < next; d = addDays(d, 1)) {
    const people = tally[d] || {};
    const everyone = Object.keys(workDays || {}).filter((n) => !showMine || n === me.display_name).sort().reverse(); // Shauntra, then Ellice
    const allClosed = closedDays[d] && closedDays[d].size >= everyone.length;
    const bars = allClosed ? [] : everyone.filter((n) => !(closedDays[d] || new Set()).has(n) || people[n]).map((n) => {
      const t = people[n] || { n: 0, mins: 0 };
      const pct = Math.min(100, Math.round(t.mins * 100 / (cap[n] || 480)));
      const cls = n === 'Shauntra' ? 'shauntra' : 'ellice';
      return el('span', { class: 'm-bar ' + cls + (t.n ? '' : ' none') + (pct >= 90 ? ' full' : ''), title: n + ': ' + t.n + ' visits, ' + Math.round(t.mins / 6) / 10 + ' h booked' },
        el('span', { class: 'm-fill', style: 'width:' + pct + '%' }),
        el('span', { class: 'm-bar-label' }, (showMine ? '' : n[0] + ' ') + (t.n ? t.n : 'free')));
    });
    cells.push(el('button', {
      class: 'm-cell' + (d === today ? ' today' : '') + (d === day ? ' picked' : '') + (d < today ? ' past' : '') + (allClosed ? ' closed' : ''),
      onclick: () => { day = d; view = saved('dayView', 'timeline'); remember('view', view); load(); },
    },
      el('span', { class: 'm-num' }, String(Number(d.slice(8)))),
      allClosed ? el('span', { class: 'm-closed' }, 'CLOSED') : null,
      ...bars,
      ...[...(offDays[d] || [])].filter((n) => !(closedDays[d] || new Set()).has(n)).map((n) => el('span', { class: 'm-off ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') },
        (showMine ? '' : n[0] + ' ') + 'off part')),
    ));
  }
  box.replaceChildren(
    el('div', { class: 'm-head' }, ...['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((w) => el('span', {}, w))),
    el('div', { class: 'm-grid' }, ...cells),
    el('p', { class: 'line m-key' }, showMine
      ? 'The bar fills up as the day books up (full bar = a full day). The number = visits. Tap a day to open it.'
      : 'E = Ellice (purple), S = Shauntra (red). The bar fills up as the day books up (full bar = a full day). The number = visits. Tap a day to open it.'));
}
function hourOf(iso) {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hour12: false }).formatToParts(new Date(iso));
  const h = Number(parts.find((p) => p.type === 'hour').value), m = Number(parts.find((p) => p.type === 'minute').value);
  return h + m / 60;
}
// Nail trims get their own lane (Ellice's colour), like DaySmart's "Nail T" column.
const NAIL_LANE = 'Nails';
const nailsOnly = (a) => a.appointment_items.length > 0 && a.appointment_items.every((i) => /nail/i.test(i.description || ''));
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
  const laneOf = (a, name) => (name === 'Ellice' && nailsOnly(a) && a.appointment_staff.length === 1 ? NAIL_LANE : name);
  if (rows.some((a) => a.appointment_staff.some((s) => laneOf(a, s.staff?.display_name) === NAIL_LANE))) people.push(NAIL_LANE);
  const order = (n) => (n === 'Shauntra' ? 0 : n === 'Ellice' ? 1 : n === NAIL_LANE ? 2 : 3);
  people.sort((x, y) => order(x) - order(y) || x.localeCompare(y));
  const height = (CLOSE_HOUR - OPEN_HOUR) * PX_PER_HOUR;
  const grid = 'grid-template-columns: 52px repeat(' + people.length + ', minmax(0, 1fr))';
  const hours = el('div', { class: 'tl-hours', style: 'height:' + height + 'px' });
  for (let h = OPEN_HOUR; h <= CLOSE_HOUR; h++) {
    hours.append(el('span', { style: 'top:' + ((h - OPEN_HOUR) * PX_PER_HOUR) + 'px' }, (h % 12 || 12) + (h < 12 ? ' AM' : ' PM')));
  }
  const cols = people.map((name) => {
    const col = el('div', { class: 'tl-col', style: 'height:' + height + 'px' });
    for (let h = OPEN_HOUR; h < CLOSE_HOUR; h++) col.append(el('div', { class: 'tl-line', style: 'top:' + ((h - OPEN_HOUR) * PX_PER_HOUR) + 'px' }));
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
      const top = Math.max(0, (hourOf(a.starts_at) - OPEN_HOUR) * PX_PER_HOUR);
      const h = Math.max(22, (hourOf(a.ends_at) - hourOf(a.starts_at)) * PX_PER_HOUR - 2);
      const state = mine.actual_end ? ' done' : mine.actual_start ? ' running' : '';
      const pets = [...new Set(a.appointment_items.map((i) => petLabel(i.pets)))].filter(Boolean).join(', ');
      col.append(el('button', {
        class: 'tl-block k-' + kindOf(a) + state + (a.id === justBooked ? ' new' : ''),
        style: 'top:' + top + 'px;height:' + h + 'px' + (across(a) > 1
          ? ';left:calc(' + (100 * side.get(a.id) / across(a)) + '% + 2px);right:auto;width:calc(' + (100 / across(a)) + '% - 4px)' : ''),
        onclick: () => openSheet(a.id),
      }, el('strong', {}, timeFmt.format(new Date(a.starts_at)).replace(/\s?[ap]\.m\./i, '') + ' ' + pets),
         el('span', {}, a.appointment_items.map((i) => i.description).join(' + '))));
    }
    for (const t of personalToday.filter((x) => (x.staff?.display_name || 'Groomer') === name)) {
      const top = Math.max(0, (hourOf(t.starts_at) - OPEN_HOUR) * PX_PER_HOUR);
      const h = Math.max(22, (hourOf(t.ends_at) - hourOf(t.starts_at)) * PX_PER_HOUR - 2);
      col.append(el('div', { class: 'tl-block personal k-' + blockKind(t), style: 'top:' + top + 'px;height:' + h + 'px' },
        el('strong', {}, timeFmt.format(new Date(t.starts_at)) + ' ' + KINDS[blockKind(t)].label), el('span', {}, t.reason || '')));
    }
    return col;
  });
  // The "now" line across every column (today only); the grid scrolls to it when the day first opens.
  const nowH = hourOf(new Date().toISOString());
  const showNow = day === todayInToronto() && nowH >= OPEN_HOUR && nowH <= CLOSE_HOUR;
  const nowTop = (nowH - OPEN_HOUR) * PX_PER_HOUR;
  const body = el('div', { class: 'tl-body', style: grid }, hours, ...cols,
    showNow ? el('div', { class: 'tl-now', style: 'top:' + nowTop + 'px', 'aria-label': 'Now' }, el('span', {}, timeFmt.format(new Date()).replace(/\s?[ap]\.m\./i, ''))) : null);
  const scroller = el('div', { class: 'tl-scroll' }, body);
  const keepTop = box.querySelector('.tl-scroll')?.scrollTop;
  box.replaceChildren(
    el('div', { class: 'tl-head', style: grid }, el('span'), ...people.map((n) => el('span', { class: n === 'Shauntra' ? 'shauntra' : n === 'Ellice' || n === NAIL_LANE ? 'ellice' : '' }, n === NAIL_LANE ? '✂ Nails' : n))),
    scroller);
  // First time this day is drawn: jump to now (today) or to the first visit; the 1-minute refresh keeps your place.
  if (gridScrolledFor !== day) {
    gridScrolledFor = day;
    const firstTop = rows.length ? Math.min(...rows.map((a) => (hourOf(a.starts_at) - OPEN_HOUR) * PX_PER_HOUR)) : 0;
    scroller.scrollTop = Math.max(0, (showNow ? nowTop - PX_PER_HOUR * 0.75 : firstTop - 12));
  } else if (keepTop != null) scroller.scrollTop = keepTop;
}
let gridScrolledFor = null;


// ---------- personal time ----------
let personalWho = null;
$('new-personal').addEventListener('click', async () => {
  $('personal').hidden = false; $('personal-msg').textContent = '';
  $('personal-day').textContent = $('date-label').textContent;
  const { data } = await db.from('staff').select('id, display_name').eq('active', true).order('display_name');
  personalWho = me.id;
  $('personal-who').replaceChildren(...(data || []).map((s) => el('button', { 'data-v': s.id, class: s.id === me.id ? 'on' : '' }, s.display_name)));
});
segment('personal-who', (v) => { personalWho = v; });
$('close-personal').addEventListener('click', () => { $('personal').hidden = true; });
$('personal-save').addEventListener('click', async () => {
  const from = $('personal-from').value, to = $('personal-to').value;
  if (!from || !to || to <= from) { $('personal-msg').textContent = 'The end time has to be after the start time.'; return; }
  const at = (hhmm) => new Date(torontoMidnight(day).getTime() + (Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3, 5))) * 60000).toISOString();
  const { error } = await db.from('time_off').insert({ staff_id: personalWho, starts_at: at(from), ends_at: at(to), reason: $('personal-reason').value.trim() || null });
  if (error) { $('personal-msg').textContent = error.message; return; }
  $('personal').hidden = true; $('personal-reason').value = '';
  load();
});

// ---------- answering client requests ----------
const KIND_LABEL = { appointment: 'Appointment request', cancel: 'Cancel request', intake: 'New client', callback: 'Call back', lost_link: 'Lost link', feedback: 'Feedback', other: 'Other' };
async function countRequests() {
  const { count } = await db.from('requests').select('id', { count: 'exact', head: true }).eq('done', false);
  $('req-count').hidden = !count; $('req-count').textContent = count || '';
  // Requests go to Ellice (she does the booking): the chip shows for her; Shauntra still finds them under More.
  $('more-count').hidden = !count || me?.can_track_others; $('more-count').textContent = count || '';
  needs.requests = count || 0;
  drawNeeds();
}
$('open-requests').addEventListener('click', () => { const open = $('requests').hidden; $('requests').hidden = !open; $('open-requests').classList.toggle('on', open); if (open) { loadRequests(); $('requests').scrollIntoView({ behavior: 'smooth' }); } });
$('close-requests').addEventListener('click', () => { $('requests').hidden = true; $('open-requests').classList.remove('on'); });

// Online booking setting: approve each one, instant for pets seen in the last 8 weeks, or instant for all.
async function bookingModeControl() {
  const { data } = await db.from('app_settings').select('value').eq('key', 'client_booking').maybeSingle();
  let mode = data?.value || 'approve';
  const opts = [['approve', 'I approve each one'], ['instant_on_plan', 'Instant for on-plan pets'], ['instant', 'Instant for everyone']];
  const seg = el('div', { class: 'seg' }, ...opts.map(([v, t]) => el('button', { class: v === mode ? 'on' : '', onclick: async (e) => {
    const { error } = await db.from('app_settings').upsert({ key: 'client_booking', value: v });
    if (error) { $('status').textContent = error.message; return; }
    mode = v; for (const b of seg.querySelectorAll('button')) b.classList.toggle('on', b === e.currentTarget);
  } }, t)));
  return el('div', { class: 'booking-mode' }, el('p', { class: 'mini-label' }, 'Online booking by clients'), seg,
    el('p', { class: 'line' }, 'On-plan = the pet had a completed visit in the last 8 weeks. Clients only ever see times that pass every booking rule.'));
}

async function loadRequests() {
  const { data, error } = await db.from('requests')
    .select('id, kind, status, details, message_to_client, created_at, appointment_id, clients ( id, first_name, last_name, phone, link_code )')
    .eq('done', false).order('created_at');
  if (error) { $('request-list').replaceChildren(el('p', { class: 'error' }, error.message)); return; }
  const modeBox = await bookingModeControl();
  const satBox = await openSaturdaysControl();
  if (!data.length) { $('request-list').replaceChildren(modeBox, satBox, el('p', { class: 'muted' }, 'Nothing waiting. 🎉')); return; }
  $('request-list').replaceChildren(modeBox, satBox, ...data.map(requestCard));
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
    el('div', { class: 'req-top' }, el('span', { class: 'req-kind' }, KIND_LABEL[r.kind] || r.kind), el('span', { class: 'muted' }, waited)),
    el('div', { class: 'pet' }, who || 'No name given'),
    line('Phone', r.clients?.phone || d.phone),
    line('Appointment', d.summary), line('Notice', d.notice),
    line('Pet', d.pet), line('Service', d.service), line('Online', d.booked),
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
  if ((r.kind === 'appointment' || r.kind === 'cancel') && r.status === 'pending') {
    const buttons = el('div', { class: 'actions' });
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
    } else if (r.kind === 'appointment') {
      buttons.append(
        el('button', { class: 'big finish', onclick: () => answer('approved') }, 'Approve'),
        el('button', { class: 'big deny', onclick: () => answer('denied') }, 'Deny'));
      if (r.clients) buttons.append(el('button', { class: 'link', onclick: () => {
        $('requests').hidden = true; $('new-appt').click(); setTimeout(() => chooseClient(r.clients), 300);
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
    card.append(el('label', { class: 'mini-label' }, 'Message to client', msg), buttons, panel);
  }
  card.append(el('div', { class: 'small-actions' }, el('button', { class: 'link', onclick: async () => {
    const { error } = await db.from('requests').update({ done: true, handled_at: new Date().toISOString(), handled_by: me.id }).eq('id', r.id);
    if (error) err.textContent = error.message; else { loadRequests(); countRequests(); }
  } }, 'Done, remove from list')), err);
  return card;
}

// Keep the "min so far" counters fresh.
setInterval(() => { if (me && !$('day').hidden && $('booking').hidden) load(); }, 60000);

start();

// ---------- Skin and Coat School, inside the staff page (no new tab) ----------
$('open-learn').addEventListener('click', () => {
  if (!$('learn-frame').src) $('learn-frame').src = '../?embed=1#screen-feed';
  $('learn').hidden = false; document.body.classList.add('detail-open');
});
$('close-learn').addEventListener('click', () => { $('learn').hidden = true; document.body.classList.remove('detail-open'); });

// ---------- Texts with clients (sent through Quo; replies land here) ----------
// Reply here or in the Quo app: texts typed in Quo are saved here too (and pause the helper for 3 hours). Automatic texts go out on their own;
// you can also type one, or tap "Ready for pickup" on an appointment.
const TEXT_KIND = { approved: 'Booking approved', declined: 'Booking declined', moved: 'Moved', cancelled: 'Cancelled',
  reminder_3day: '3-day reminder', reminder_1hr: '1-hour reminder', ready: 'Ready for pickup', typed: '',
  request_received: 'Request received', plan_saved: 'Year plan booked', visit_notes: 'Visit notes', earlier: 'Earlier time offered', earlier_taken: 'Earlier time already taken',
  no_show: 'Missed appointment', closed: 'Closed today', due_visit: 'Due for a visit', after_hours: 'Auto-reply: closed',
  busy: 'Auto-reply: with pets', confirmed: 'Auto-reply: confirmed', change: 'Auto-reply: change or cancel', new_number: 'Auto-reply: new number',
  quo_app: 'Sent from the Quo app', passed: 'Auto-reply: passed along', unclear: 'Auto-reply: not clear', quo_auto: 'Quo auto-text (missed call / voicemail)' };
const TEXT_STATUS = { queued: '⏳ waiting', sending: '⏳ sending', sent: '✓ sent', delivered: '✓✓ delivered',
  failed: '⚠ not sent', received: '' };
const whenFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
let textThread = null; // { client_id, phone, name }

// ---------- Needs attention: anything that could quietly go wrong (checked every minute) ----------
async function checkHealth() {
  if (!me) return;
  const { data, error } = await db.rpc('staff_system_health');
  const box = $('health-banner');
  const items = error ? [{ text: 'The staff screen couldn\'t check the system (' + error.message + '). If this stays, tell Claude.' }] : (data || []);
  box.hidden = !items.length;
  if (!items.length) { box.replaceChildren(); return; }
  // One slim red line; tap it for the details (never hidden behind the "Needs you" row).
  const open = box.classList.contains('open');
  box.replaceChildren(
    el('button', { class: 'health-line', onclick: () => { box.classList.toggle('open'); checkHealth(); } },
      el('strong', {}, '⚠ Needs attention'), el('span', { class: 'health-first' }, items.length > 1 ? items.length + ' things' : items[0].text), el('span', { 'aria-hidden': 'true' }, open ? '▴' : '▾')),
    ...(open ? items.map((i) => el('div', { class: 'health-item' }, i.text,
      i.go === 'texts' ? el('button', { class: 'link', onclick: () => openTexts() }, 'Open Texts')
        : i.go === 'requests' ? el('button', { class: 'link', onclick: () => $('open-requests').click() }, 'Open Requests') : null)) : []));
}
async function countTexts() {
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
    el('span', {}, on ? '🟢 Texting is ON: reminders and updates go out automatically.' : '⏸ Texting is PAUSED: nothing is sent.'),
    el('button', { class: on ? 'secondary' : 'primary', onclick: async () => {
      if (on && !confirm('Pause ALL texts? Reminders and updates stop until you switch it back on.')) return;
      const { error } = await db.rpc('staff_set_texting', { p_on: !on });
      if (error) alert(error.message);
      drawTextSwitch();
    } }, on ? 'Pause all texts' : 'Switch texting on'))];
  if (st?.testOnly) rows.push(el('div', { class: 'texts-switch-row test' },
    el('span', {}, '🧪 TEST MODE: only ' + ((st.testNumbers || []).join(', ') || 'test numbers') + ' get texts. Real clients get nothing yet.'),
    el('button', { class: 'secondary', onclick: async () => {
      if (!confirm('Go live? Every client with text reminders on will start getting reminders and updates.')) return;
      const { error } = await db.rpc('staff_texting_go_live');
      if (error) alert(error.message);
      drawTextSwitch();
    } }, 'Go live')));
  $('texts-switch').replaceChildren(...rows);
}
async function openTexts(client = null) {
  $('texts').hidden = false; document.body.classList.add('detail-open');
  drawTextSwitch();
  if (client) return openTextThread(client);
  $('texts-thread').hidden = true; $('texts-list').hidden = false; $('texts-new').hidden = false; $('texts-title').textContent = 'Texts';
  $('texts-list').replaceChildren(el('p', { class: 'muted' }, 'Loading...'));
  const rows = await countTexts();
  if (!rows.length) { $('texts-list').replaceChildren(el('p', { class: 'muted' }, 'No texts yet.')); return; }
  $('texts-list').replaceChildren(...rows.map((r) => el('button', { class: 'text-row' + (r.unread ? ' unread' : ''),
      onclick: () => openTextThread({ client_id: r.client_id, phone: r.phone, name: r.name }) },
    el('div', { class: 'text-row-top' }, el('strong', {}, r.name || r.phone),
      el('span', { class: 'muted' }, whenFmt.format(new Date(r.last_at)))),
    el('div', { class: 'text-row-body' }, (r.last_dir === 'incoming' ? '' : 'You: ') + (r.last_body || '📷 Photo')),
    r.unread ? el('span', { class: 'badge' }, String(r.unread)) : null,
    r.failed ? el('span', { class: 'text-failed' }, '⚠ ' + r.failed + ' not sent') : null)));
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
  const send = async () => {
    msg.textContent = '';
    const { error: e } = await db.rpc('staff_send_text', { p_client: t.client_id, p_body: box.value });
    if (e) { msg.textContent = e.message; return; }
    await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
    openTextThread(t);
  };
  const bubbles = (data || []).slice().reverse().map((m) => el('div', { class: 'bubble ' + (m.direction === 'incoming' ? 'in' : 'out') + (m.status === 'failed' ? ' failed' : '') },
    (TEXT_KIND[m.template] || (m.template || '').startsWith('helper_')) ? el('div', { class: 'bubble-kind' }, TEXT_KIND[m.template] || '🤖 Automated helper') : null,
    m.body ? el('div', { class: 'bubble-text' }, m.body) : null,
    ...(Array.isArray(m.media) ? m.media : []).map((f) => /^image\//.test(f.type || '') || /\.(jpe?g|png|gif|webp|heic)(\?|$)/i.test(f.url)
      ? el('a', { href: f.url, target: '_blank', rel: 'noopener' }, el('img', { class: 'bubble-img', src: f.url, alt: 'Photo from client', loading: 'lazy' }))
      : el('a', { href: f.url, target: '_blank', rel: 'noopener', class: 'link' }, '📎 Open file')),
    el('div', { class: 'bubble-meta' }, whenFmt.format(new Date(m.sent_at || m.send_after || m.created_at)),
      m.direction === 'outgoing' ? ' · ' + (m.status === 'skipped' ? 'not sent: ' + (m.error || '') : (TEXT_STATUS[m.status] || m.status)) : ''),
    m.status === 'failed' ? el('div', { class: 'bubble-fix' },
      el('span', {}, m.error || ''),
      el('button', { class: 'link', onclick: async () => { await db.rpc('staff_retry_text', { p_id: m.id }); await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {}); openTextThread(t); } }, 'Try again'),
      el('button', { class: 'link', onclick: () => navigator.clipboard?.writeText(m.body) }, 'Copy the words')) : null));
  const back = el('button', { class: 'link', onclick: () => openTexts() }, '‹ All texts');
  $('texts-thread').replaceChildren(back,
    el('div', { class: 'bubbles' }, ...(bubbles.length ? bubbles : [el('p', { class: 'muted' }, 'No texts with this client yet.')])),
    t.client_id ? el('div', { class: 'text-compose' }, box, el('button', { class: 'primary', onclick: send }, 'Send text'), msg)
      : el('p', { class: 'muted' }, 'This number isn\'t a client on file. Reply from your phone, or add them as a client first.'));
  const list = $('texts-thread').querySelector('.bubbles'); list.scrollTop = list.scrollHeight;
}
$('open-texts').addEventListener('click', () => openTexts());
$('close-texts').addEventListener('click', () => { $('texts').hidden = true; document.body.classList.remove('detail-open'); });
setInterval(() => { if (me && !document.hidden) countTexts(); }, 60000);

// Called from an appointment: "Ready for pickup", or open that client's texts.
// Every button text: show the exact words first, then send.
async function sendTemplate(a, template, detail = null) {
  const { data: words, error: e1 } = await db.rpc('staff_preview_text', { p_client: a.client_id, p_template: template, p_appt: a.id, p_message: detail });
  if (e1) { alert(e1.message); return false; }
  if (!confirm('Send this text?\n\n' + words)) return false;
  const { error } = await db.rpc('staff_send_template', { p_client: a.client_id, p_template: template, p_appt: a.id, p_message: detail });
  if (error) { alert(error.message); return false; }
  await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
  return true;
}
async function textReady(a) { if (await sendTemplate(a, 'ready')) alert('Sent: ready for pickup.'); }
// A simple pop-up sheet (instead of browser pop-ups): title, content, a close button.
function sheet(title, ...kids) {
  const back = el('div', { class: 'sheet-back', onclick: (e) => { if (e.target === back) back.remove(); } });
  const close = () => back.remove();
  back.append(el('div', { class: 'sheet' },
    el('div', { class: 'sheet-head' }, el('h3', {}, title), el('button', { class: 'sheet-x', 'aria-label': 'Close', onclick: close }, '✕')),
    ...kids));
  document.body.append(back);
  return close;
}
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
async function textDueVisit(a) { if (await sendTemplate(a, 'due_visit')) alert('Sent.'); }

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
      c.text_consent ? null : el('div', { class: 'text-row-body' }, 'Text reminders are off for this client (you can still text them)')))
      : [el('p', { class: 'muted' }, 'No client found.')]);
  }, 250);
});

// Closed today (weather / emergency): cancels every booked visit that day with no fee and texts each client.
async function closeThisDay() {
  const reason = prompt('Mark the salon closed on ' + day + '? Every booked appointment that day is cancelled with NO fee and each client gets a text.\n\nShort reason for the text (e.g. "snowstorm"):');
  if (!reason || !reason.trim()) return;
  if (!confirm('Last check: cancel ALL booked appointments on ' + day + ' (' + reason.trim() + ') and text the clients?')) return;
  const { data, error } = await db.rpc('staff_close_day', { p_day: day, p_reason: reason.trim() });
  if (error) { alert(error.message); return; }
  await db.functions.invoke('quo', { body: { action: 'send-due' } }).catch(() => {});
  alert(data + ' appointment(s) cancelled and texted.');
  load();
}
$('close-day').addEventListener('click', closeThisDay);

// =====================================================================
// Staff HOME (screen 2, Dec 11): see the day at a glance.
// One "Needs you" row · a one-line day summary (+ heads up) · Next up card · tomorrow peek ·
// a small shared to-do list · the floating + (new appointment, personal time, message, to-do).
// Nothing here saves, moves or cancels anything by itself: every button opens the screens that already exist.
// =====================================================================
const needs = { texts: [], textUnread: 0, textFailed: 0, requests: 0, cash: null, notes: [], todos: [] };
const cut = (t, n) => { t = String(t || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n - 1) + '…' : t; };
function drawNeeds() {
  const box = $('needs');
  if (!box || !me) return;
  const chips = [];
  const chip = (cls, label, onclick, extra = {}) => chips.push(el('button', { class: 'need ' + cls, onclick, ...extra }, label));
  // Small chips: icon + number, with the word after it (the word hides on narrow phones to keep one row).
  const small = (cls, icon, n, word, onclick, extra = {}) => chips.push(el('button', { class: 'need ' + cls, onclick, 'aria-label': n + ' ' + word, title: n + ' ' + word, ...extra },
    icon + ' ' + n, el('span', { class: 'need-word' }, ' ' + word)));
  // 💬 Texts: who + the first words of the newest one (Ellice, Dec 11: "show name and preview").
  if (needs.textUnread) {
    const t = needs.texts[0];
    const preview = t ? (t.name || t.phone) + ': ' + (t.last_dir === 'incoming' ? '' : 'You: ') + (t.last_body || '📷 Photo') : 'new texts';
    chip('wide texts', '💬 ' + (needs.textUnread > 1 ? needs.textUnread + ' · ' : '') + cut(preview, 60),
      () => (needs.texts.length === 1 ? openTexts({ client_id: t.client_id, phone: t.phone, name: t.name }) : openTexts()),
      { title: 'Open Texts' });
  } else if (needs.textFailed) chip('alert', '⚠ ' + needs.textFailed + ' text' + (needs.textFailed === 1 ? '' : 's') + ' not sent', () => openTexts());
  // ✉ Notes from the other groomer: who + first words. Urgent ones still take over the whole screen.
  if (needs.notes?.length) {
    const m = needs.notes[0];
    chip('wide notes' + (m.author?.display_name === 'Shauntra' ? ' from-shauntra' : ' from-ellice'),
      '✉ ' + (needs.notes.length > 1 ? needs.notes.length + ' · ' : '') + cut((m.author?.display_name || 'Note') + ': ' + m.body, 60), openNotes);
  }
  // 📥 Requests go to Ellice (she does the booking). Shauntra finds them under More.
  if (needs.requests && me.can_track_others) small('', '📥', needs.requests, needs.requests === 1 ? 'request' : 'requests', () => $('open-requests').click());
  // 🧾 Cash out: last 2 weeks (same rule as the old bar). Older backlog: More › To cash out.
  const c = needs.cash;
  if (c && (c.n || c.m || c.r || c.k)) {
    const total = c.n + c.m + c.r + c.k;
    const full = [c.n ? c.n + ' visit' + (c.n === 1 ? '' : 's') + ' to cash out' : '', c.m ? c.m + ' e-Transfer' + (c.m === 1 ? '' : 's') + ' to check' : '',
      c.r ? c.r + ' auto-match' + (c.r === 1 ? '' : 'es') + ' to review' : '', c.k ? c.k + ' e-Transfer' + (c.k === 1 ? '' : 's') + ' not received' : ''].filter(Boolean).join(' · ');
    small('cash', '🧾', total, c.m || c.r || c.k ? 'to cash out / check' : 'to cash out', () => showToClose(), { id: 'to-close', title: full, 'aria-label': full });
  }
  // ☑ To-dos (things the system can't know, e.g. "order Soos cream").
  if (needs.todos?.length) small('todo', '☑', needs.todos.length, needs.todos.length === 1 ? 'to-do' : 'to-dos', () => openTodos());
  box.replaceChildren(...(chips.length ? chips : [el('span', { class: 'need-none' }, '✓ All caught up')]));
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
  const today = todayInToronto();
  const isToday = day === today;
  const visits = notPersonal(rows).filter((a) => ['booked', 'done'].includes(a.status));
  const ids = [...new Set(visits.map((a) => a.client_id))];
  const [bal] = await Promise.all([
    ids.length ? db.from('balances').select('client_id, amount').in('client_id', ids).eq('status', 'open') : Promise.resolve({ data: [] }),
    loadTodos()]);
  if (token !== homeToken) return;
  const owes = new Map();
  for (const b of bal.data || []) owes.set(b.client_id, (owes.get(b.client_id) || 0) + Number(b.amount));
  const owing = (a) => (owes.get(a.client_id) || 0) > 0;

  // 1. One line: "6 visits · first 9:00 a.m. · last pickup about 3:30 p.m." + a quiet heads-up line.
  const sum = $('day-summary');
  if (!visits.length) sum.hidden = true;
  else {
    const last = visits.reduce((x, a) => (new Date(a.ends_at) > new Date(x.ends_at) ? a : x));
    const left = isToday ? visits.filter((a) => a.status === 'booked' && !a.ready_at).length : 0;
    const bdays = [];
    for (const a of visits) for (const i of a.appointment_items) {
      const when = birthdayNear(i.pets, day);
      if (when && !bdays.some((b) => b.name === i.pets.name)) bdays.push({ name: i.pets.name, when });
    }
    const nOwe = new Set(visits.filter(owing).map((a) => a.client_id)).size;
    const nNew = new Set(visits.filter((a) => firstVisitClients.has(a.client_id)).map((a) => a.client_id)).size;
    const heads = [
      nOwe ? el('span', { class: 'badge-chip money' }, '💲 ' + nOwe + (nOwe === 1 ? ' client owes a fee' : ' clients owe a fee')) : null,
      nNew ? el('span', { class: 'badge-chip new' }, '🆕 ' + nNew + (nNew === 1 ? ' first visit' : ' first visits')) : null,
      ...bdays.map((b) => el('span', { class: 'badge-chip bday' }, '🎂 ' + b.name + "'s birthday " + (b.when === 'today' ? 'today' : b.when))),
    ].filter(Boolean);
    sum.hidden = false;
    sum.replaceChildren(
      el('p', { class: 'sum-line' }, [visits.length + (visits.length === 1 ? ' visit' : ' visits'), 'first ' + timeFmt.format(new Date(visits[0].starts_at)),
        'last pickup about ' + timeFmt.format(new Date(last.ends_at)), isToday && left < visits.length ? (left ? left + ' to go' : 'all done') : ''].filter(Boolean).join(' · ')),
      heads.length ? el('div', { class: 'sum-heads' }, ...heads) : null);
  }

  // 2. Next up (today only): the visit in progress, or the next one coming in. One tap = the visit sheet.
  const nu = $('next-up');
  nu.hidden = true;
  if (isToday && visits.length) {
    const now = new Date();
    const booked = visits.filter((a) => a.status === 'booked');
    const running = booked.filter((a) => a.arrived_at && !a.ready_at);
    const coming = booked.filter((a) => !a.arrived_at && !a.ready_at && new Date(a.ends_at) > now);
    const a = running[0] || coming[0];
    const after = a ? [...running, ...coming].find((b) => b.id !== a.id && new Date(b.starts_at) >= new Date(a.starts_at)) : null;
    if (!a) {
      const waiting = booked.filter((b) => b.ready_at && !b.picked_up_at).length;
      nu.className = 'next-up done-line'; nu.hidden = false;
      nu.replaceChildren(el('span', {}, "✓ That's everyone in for today" + (waiting ? ' · ' + waiting + ' ready for pickup' : '')));
    } else {
      const mins = minutesBetween(now, a.starts_at);
      const label = a.arrived_at ? '🔔 In now · ' + minutesBetween(a.arrived_at, now) + ' min so far'
        : mins > 0 ? 'Next up · in ' + (mins >= 60 ? Math.floor(mins / 60) + ' h ' + (mins % 60 ? (mins % 60) + ' min' : '') : mins + ' min')
          : 'Next up · was due ' + timeFmt.format(new Date(a.starts_at));
      const pets = [...new Map(a.appointment_items.filter((i) => i.pets).map((i) => [i.pets.name, i.pets])).values()];
      const noteCount = pets.reduce((t, p) => t + (p.pet_care_notes || []).length, 0) + (a.notes ? 1 : 0);
      const badges = el('div', { class: 'sheet-badges' },
        owing(a) ? el('span', { class: 'badge-chip money' }, '💲 Owes ' + money(owes.get(a.client_id))) : null,
        firstVisitClients.has(a.client_id) ? el('span', { class: 'badge-chip new' }, '🆕 First visit') : null,
        noteCount ? el('span', { class: 'badge-chip notes' }, '📌 ' + noteCount + (noteCount === 1 ? ' note' : ' notes')) : null);
      const steps = stepsBox(a, load);
      nu.className = 'next-up card k-' + kindOf(a) + (a.arrived_at ? ' running' : '');
      nu.hidden = false;
      nu.onclick = (e) => { if (!e.target.closest('button, a')) openSheet(a.id); };
      nu.replaceChildren(...[
        el('div', { class: 'nu-label' }, el('span', {}, label), el('span', { class: 'chev', 'aria-hidden': 'true' }, '›')),
        el('div', { class: 'card-top' },
          el('span', { class: 'time' }, timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
          el('span', { class: 'who-tags' }, ...a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean)
            .map((n) => el('span', { class: 'who-tag ' + (n === 'Shauntra' ? 'shauntra' : 'ellice') }, n)))),
        el('div', { class: 'pet' }, pets.map(petLabel).join('  ') || 'Visit'),
        el('div', { class: 'svc' }, a.appointment_items.map((i) => i.description).join(' + ') + ' · ' + [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ')),
        badges.childElementCount ? badges : null,
        steps,
        after ? el('div', { class: 'nu-then' }, 'Then ' + timeFmt.format(new Date(after.starts_at)) + ' · ' + after.appointment_items.filter((i) => i.pets).map((i) => petLabel(i.pets)).filter((v, i, l) => l.indexOf(v) === i).join(', ')) : null].filter(Boolean));
      // ⭐ VIP shows once it's checked (one quick look-up for this one client).
      db.rpc('staff_rewards', { p_client: a.client_id }).then(({ data }) => {
        if (token !== homeToken || !data?.member) return;
        badges.prepend(el('span', { class: 'badge-chip vip' }, '⭐ VIP' + (data.pass_ready ? ' · pass unused' : '')));
        if (!badges.isConnected) nu.insertBefore(badges, steps || nu.querySelector('.nu-then'));
      }).catch(() => {});
    }
  }

  // 3. Tomorrow peek, under the day: "Tomorrow: 5 visits · first 8:30 a.m. · 1 first visit".
  const peek = $('next-day-peek');
  const nd = addDays(day, 1);
  const { data: nx } = await db.from('appointments').select('client_id, starts_at, appointment_staff ( staff_id )')
    .gte('starts_at', torontoMidnight(nd).toISOString()).lt('starts_at', torontoMidnight(addDays(nd, 1)).toISOString())
    .eq('status', 'booked').order('starts_at');
  if (token !== homeToken) return;
  const nRows = notPersonal((nx || []).filter((a) => !showMine || a.appointment_staff.some((s) => s.staff_id === me.id)));
  let nNew = 0;
  const nIds = [...new Set(nRows.map((a) => a.client_id))];
  if (nIds.length) {
    const { data: seen } = await db.from('appointments').select('client_id').in('client_id', nIds).eq('status', 'done').lt('starts_at', torontoMidnight(nd).toISOString());
    const had = new Set((seen || []).map((r) => r.client_id));
    nNew = nIds.filter((id) => !had.has(id)).length;
  }
  if (token !== homeToken) return;
  const ndName = isToday ? 'Tomorrow' : new Intl.DateTimeFormat('en-CA', { weekday: 'short', month: 'short', day: 'numeric', timeZone: 'UTC' }).format(new Date(nd + 'T12:00:00Z'));
  peek.hidden = false;
  peek.replaceChildren(el('button', { class: 'peek-btn', onclick: () => $('next').click() },
    el('strong', {}, ndName + ': '),
    nRows.length ? [nRows.length + (nRows.length === 1 ? ' visit' : ' visits'), 'first ' + timeFmt.format(new Date(nRows[0].starts_at)),
      nNew ? nNew + (nNew === 1 ? ' first visit' : ' first visits') : ''].filter(Boolean).join(' · ') : 'nothing booked',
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
