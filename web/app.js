// Crzy4k9s staff screens, part 1: sign in, the day's schedule, one-tap Start and Done.
// The publishable (anon) key below is meant to be public: what each person can see
// is enforced by the database's access rules, not by hiding this key.
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from './config.js';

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

// Keep the "min so far" counters fresh.
setInterval(() => { if (me && !$('day').hidden) load(); }, 60000);

start();
