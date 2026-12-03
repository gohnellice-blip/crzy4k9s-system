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
let day = todayInToronto();
let showMine = true;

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
function addDays(dateStr, n) {
  const d = new Date(dateStr + 'T12:00:00Z');
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}
const timeFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, hour: 'numeric', minute: '2-digit' });
const dateFmt = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, weekday: 'long', month: 'short', day: 'numeric' });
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
}
$('login-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('login-error').hidden = true;
  const { error } = await db.auth.signInWithPassword({ email: $('email').value.trim(), password: $('password').value });
  if (error) { $('login-error').textContent = 'That email and password did not match. Try again.'; $('login-error').hidden = false; return; }
  await enter();
});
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
  $('who').textContent = 'Signed in as ' + me.display_name;
  show('day');
  await load();
}

// ---------- the day ----------
$('prev').addEventListener('click', () => { day = addDays(day, -1); load(); });
$('next').addEventListener('click', () => { day = addDays(day, 1); load(); });
$('today').addEventListener('click', () => { day = todayInToronto(); load(); });
$('show-mine').addEventListener('click', () => { showMine = true; load(); });
$('show-all').addEventListener('click', () => { showMine = false; load(); });
$('make-test').addEventListener('click', async () => {
  $('status').textContent = 'Adding test appointments...';
  const { data, error } = await db.rpc('create_test_day', { p_day: day });
  $('status').textContent = error ? 'Could not add test appointments: ' + error.message
    : data === 0 ? 'This day already has test appointments.' : 'Added ' + data + ' test appointments.';
  load();
});

async function load() {
  $('date-label').textContent = dateFmt.format(torontoMidnight(day).getTime() + 12 * 3600000);
  if (!$('booking').hidden) {
    $('booking-day').textContent = $('date-label').textContent;
    if (bk.client) refreshBooking('day');
  }
  $('show-mine').classList.toggle('on', showMine);
  $('show-all').classList.toggle('on', !showMine);
  const from = torontoMidnight(day).toISOString();
  const to = torontoMidnight(addDays(day, 1)).toISOString();
  const { data, error } = await db.from('appointments')
    .select(`id, starts_at, ends_at, status, notes,
             clients ( first_name, last_name ),
             appointment_items ( description, quoted_price, planned_minutes, pets ( name, species ) ),
             appointment_staff ( staff_id, actual_start, actual_end, staff ( display_name ) )`)
    .gte('starts_at', from).lt('starts_at', to)
    .in('status', ['booked', 'done'])
    .order('starts_at');
  if (error) { $('status').textContent = 'Could not load the day: ' + error.message; return; }
  const rows = showMine ? data.filter((a) => a.appointment_staff.some((s) => s.staff_id === me.id)) : data;
  render(rows);
}

function render(rows) {
  const list = $('list');
  list.replaceChildren();
  $('empty').hidden = rows.length > 0;
  for (const a of rows) {
    const running = a.appointment_staff.some((s) => s.actual_start && !s.actual_end);
    const finished = a.appointment_staff.length > 0 && a.appointment_staff.every((s) => s.actual_end);
    const planned = a.appointment_items.reduce((t, i) => t + (i.planned_minutes || 0), 0);
    const price = a.appointment_items.reduce((t, i) => t + Number(i.quoted_price || 0), 0);
    const pets = [...new Set(a.appointment_items.map((i) => i.pets ? i.pets.name + (i.pets.species === 'cat' ? ' (cat)' : ' (dog)') : ''))].filter(Boolean).join(', ');

    const card = el('article', { class: 'card' + (running ? ' running' : '') + (finished ? ' done' : '') },
      el('div', { class: 'time' }, timeFmt.format(new Date(a.starts_at)) + ' – ' + timeFmt.format(new Date(a.ends_at))),
      el('div', { class: 'pet' }, pets || 'No pet listed'),
      ...a.appointment_items.map((i) => el('div', { class: 'line' }, i.description + '  ' + money(i.quoted_price))),
      el('div', { class: 'line' }, 'Client: ' + [a.clients?.first_name, a.clients?.last_name].filter(Boolean).join(' ')),
      el('div', { class: 'line' }, 'With: ' + a.appointment_staff.map((s) => s.staff?.display_name).filter(Boolean).join(' and ')),
      el('div', { class: 'line' }, 'Booked time: ' + planned + ' min · Estimate: ' + money(price)),
    );

    // Buttons for each groomer on this appointment that I'm allowed to record times for:
    // always my own; everyone's if I can track others (Ellice).
    const controllable = a.appointment_staff.filter((s) => s.staff_id === me.id || me.can_track_others);
    for (const s of controllable) {
      const label = s.staff_id === me.id ? '' : ' for ' + (s.staff?.display_name || 'groomer');
      const actions = el('div', { class: 'actions' });
      if (!s.actual_start) {
        actions.append(el('button', { class: 'big start', onclick: () => tap(a.id, s.staff_id, 'start') }, 'Start' + label));
      } else if (!s.actual_end) {
        actions.append(
          el('span', { class: 'clock' }, (label ? s.staff?.display_name + ': ' : '') + 'started ' + timeFmt.format(new Date(s.actual_start)) + ' · ' + minutesBetween(s.actual_start, new Date()) + ' min so far'),
          el('button', { class: 'big finish', onclick: () => tap(a.id, s.staff_id, 'done') }, 'Done' + label),
          el('button', { class: 'link', onclick: () => tap(a.id, s.staff_id, 'undo') }, 'Undo start'));
      } else {
        actions.append(
          el('span', { class: 'clock' }, (label ? s.staff?.display_name + ': ' : '') + 'done · ' + minutesBetween(s.actual_start, s.actual_end) + ' min (booked ' + planned + ')'),
          el('button', { class: 'link', onclick: () => tap(a.id, s.staff_id, 'undo') }, 'Undo done'));
      }
      card.append(actions);
    }
    if (a.status === 'booked') card.append(manageControls(a));
    list.append(card);
  }
}

async function tap(appointmentId, staffId, what) {
  const row = await db.from('appointment_staff').select('actual_start, actual_end')
    .eq('appointment_id', appointmentId).eq('staff_id', staffId).single();
  if (row.error) { $('status').textContent = 'Could not save: ' + row.error.message; return; }
  let change;
  const now = new Date().toISOString();
  if (what === 'start') change = { actual_start: now, actual_end: null };
  else if (what === 'done') change = { actual_end: now };
  else change = row.data.actual_end ? { actual_end: null } : { actual_start: null };
  const { error } = await db.from('appointment_staff').update(change)
    .eq('appointment_id', appointmentId).eq('staff_id', staffId);
  $('status').textContent = error ? 'Could not save: ' + error.message : '';
  load();
}


// ---------- move, cancel, no-show (inline, no pop-up dialogs) ----------
function manageControls(a) {
  const box = el('div');
  const row = el('div', { class: 'small-actions' },
    el('button', { class: 'link', onclick: () => showMove() }, 'Move'),
    el('button', { class: 'link', onclick: () => showCancel() }, 'Cancel'),
    el('button', { class: 'link', onclick: () => showNoShow() }, 'No-show'));
  const panel = el('div');
  box.append(row, panel);

  function showMove() {
    const input = el('input', { type: 'datetime-local', step: '900' });
    const msg = el('p', { class: 'error' });
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('label', {}, 'New date and start time ', input),
      el('button', { class: 'secondary', onclick: async () => {
        if (!input.value) { msg.textContent = 'Pick a date and time.'; return; }
        const { error } = await db.rpc('move_appointment', { p_appointment: a.id, p_new_start: new Date(input.value).toISOString() });
        if (error) msg.textContent = error.message; else load();
      } }, 'Move it'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  async function showCancel() {
    const { data, error } = await db.rpc('cancellation_preview', { p_appointment: a.id });
    if (error) { panel.replaceChildren(el('p', { class: 'error' }, error.message)); return; }
    const p = data[0];
    const reason = el('input', { placeholder: 'Reason (optional)' });
    const msg = el('p', { class: 'error' });
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', {}, p.hours_notice + ' hours notice. ' + (Number(p.fee_amount) > 0
        ? 'Fee: ' + money(p.fee_amount) + ' (' + p.fee_percent + '%), added to the client\'s next visit.'
        : 'No fee.')),
      reason,
      el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('cancel_appointment', { p_appointment: a.id, p_confirmed_fee: p.fee_amount, p_reason: reason.value || null });
        if (r.error) msg.textContent = r.error.message; else load();
      } }, 'Confirm cancel'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Keep it'), msg));
  }
  function showNoShow() {
    const msg = el('p', { class: 'error' });
    panel.replaceChildren(el('div', { class: 'confirm' },
      el('p', {}, 'Mark as a no-show? The full estimate is recorded as a fee on the client\'s account.'),
      el('button', { class: 'secondary', onclick: async () => {
        const r = await db.rpc('mark_no_show', { p_appointment: a.id });
        if (r.error) msg.textContent = r.error.message; else load();
      } }, 'Yes, no-show'),
      el('button', { class: 'link', onclick: () => panel.replaceChildren() }, 'Never mind'), msg));
  }
  return box;
}

// ---------- booking a new appointment ----------
const bk = { client: null, pets: [], services: [] };
$('new-appt').addEventListener('click', async () => {
  $('booking').hidden = false; $('new-appt').hidden = true;
  $('booking-day').textContent = $('date-label').textContent;
  if (!bk.services.length) {
    const { data } = await db.from('services').select('id, name, species, category, base_price, active, sort_order').eq('active', true).order('sort_order');
    bk.services = data || [];
  }
  searchClients();
});
$('close-booking').addEventListener('click', resetBooking);
function resetBooking() {
  $('booking').hidden = true; $('new-appt').hidden = false;
  bk.client = null; $('pet-area').hidden = true; $('client-search').value = '';
  $('client-results').replaceChildren(); $('times').replaceChildren(); $('booking-msg').textContent = '';
}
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
    el('button', { class: 'result', onclick: () => chooseClient(c) }, [c.first_name, c.last_name].filter(Boolean).join(' ') + (c.phone ? ' · ' + c.phone : ''))));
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
  $('chosen-client').textContent = [c.first_name, c.last_name].filter(Boolean).join(' ');
  $('client-results').replaceChildren(); $('pet-area').hidden = false;
  await loadPets();
}
async function loadPets(selectId) {
  const { data } = await db.from('pets').select('id, name, species, weight_lbs').eq('client_id', bk.client.id).eq('status', 'active').order('name');
  bk.pets = data || [];
  $('pet').replaceChildren(...bk.pets.map((p) => el('option', { value: p.id }, p.name + ' (' + p.species + (p.weight_lbs ? ', ' + p.weight_lbs + ' lb' : '') + ')')));
  if (selectId) $('pet').value = selectId;
  fillServices();
}
$('new-pet-btn').addEventListener('click', () => { $('new-pet').hidden = false; });
$('np-save').addEventListener('click', async () => {
  const name = $('np-name').value.trim();
  if (!name) { $('booking-msg').textContent = 'Add the pet\'s name.'; return; }
  const { data, error } = await db.from('pets').insert({
    client_id: bk.client.id, name, species: $('np-species').value,
    weight_lbs: $('np-weight').value ? Number($('np-weight').value) : null,
  }).select('id').single();
  if (error) { $('booking-msg').textContent = error.message; return; }
  $('new-pet').hidden = true; loadPets(data.id);
});
function currentPet() { return bk.pets.find((p) => p.id === $('pet').value); }
function fillServices() {
  const pet = currentPet();
  const list = pet ? bk.services.filter((s) => (s.species === pet.species || s.species === 'any') && s.category !== 'retail') : [];
  $('service').replaceChildren(...list.map((s) => el('option', { value: s.id }, s.name + ' · ' + money(s.base_price))));
  refreshBooking();
}
$('pet').addEventListener('change', fillServices);
for (const id of ['service', 'level', 'timing', 'groomer']) $(id).addEventListener('change', () => refreshBooking(id));

async function refreshBooking(changed) {
  const pet = currentPet(); const service = $('service').value;
  $('times').replaceChildren(); $('booking-msg').textContent = '';
  if (!pet || !service) { $('estimate').textContent = '–'; return; }
  if (changed !== 'groomer') {
    const { data: who } = await db.from('service_staff').select('staff_id, role, staff ( display_name )')
      .eq('service_id', service).in('pet_species', [pet.species, 'any']);
    const leads = (who || []).filter((w) => w.role === 'lead');
    $('groomer-row').hidden = leads.length < 2;
    $('groomer').replaceChildren(...leads.map((w) => el('option', { value: w.staff_id }, w.staff?.display_name || 'Groomer')));
  }
  const level = Number($('level').value), late = Number($('timing').value);
  const est = await db.rpc('quote_price', { p_service: service, p_needs_level: level, p_days_late: late });
  $('estimate').textContent = est.error ? '–' : money(est.data);
  const staff = $('groomer-row').hidden ? null : $('groomer').value;
  const { data: times, error } = await db.rpc('available_starts', { p_pet: pet.id, p_service: service, p_day: day, p_staff: staff });
  if (error) { $('booking-msg').textContent = error.message; return; }
  if (!times.length) { $('booking-msg').textContent = 'No open times this day for this service. Try another day with the arrows above.'; return; }
  $('times').replaceChildren(...times.map((t) => el('button', { onclick: () => book(t) }, timeFmt.format(new Date(t)))));
}
async function book(startIso) {
  const pet = currentPet();
  const { error } = await db.rpc('book_appointment', {
    p_pet: pet.id, p_service: $('service').value, p_starts: startIso,
    p_needs_level: Number($('level').value), p_days_late: Number($('timing').value),
    p_staff: $('groomer-row').hidden ? null : $('groomer').value, p_notes: $('notes').value || null,
  });
  if (error) { $('booking-msg').textContent = error.message; return; }
  resetBooking(); load();
}

// Keep the "min so far" counters fresh.
setInterval(() => { if (me && !$('day').hidden && $('booking').hidden) load(); }, 60000);

start();
