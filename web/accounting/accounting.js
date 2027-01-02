// The accountant's own way in (Jan 1, 2027): sign in with an emailed code, then the look-only Reports open.
// Its sign-in is kept apart (crzy4k9s-books), so it never signs anyone out of the client site or the staff screens.
// Who gets in is decided by the database, not by this page.
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';

const db = createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { storageKey: 'crzy4k9s-books' } });
const $ = (id) => document.getElementById(id);
const say = (t) => { $('msg').textContent = t || ''; };
let email = '';

// true = it's her and Reports are opening; false = signed in, but not the accountant; null = couldn't check.
async function open() {
  const { data, error } = await db.rpc('accountant_home');
  if (error) return null;
  if (data?.accountant !== true) return false;
  location.replace('../staff/?books');
  return true;
}
$('email-form').addEventListener('submit', async (e) => {
  e.preventDefault(); say('');
  const btn = e.submitter || e.target.querySelector('button');
  email = $('email').value.trim().toLowerCase();
  btn.disabled = true;
  const { error } = await db.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
  btn.disabled = false;
  if (error) { say('We couldn\'t send the code. Wait a minute and try again.'); return; }
  $('email-form').hidden = true; $('code-form').hidden = false;
  $('code-sent').textContent = 'We sent a code to ' + email + '. It can take a minute, so check your junk folder too.';
  $('code').value = ''; $('code').focus();
});
$('code-form').addEventListener('submit', async (e) => {
  e.preventDefault(); say('');
  const { error } = await db.auth.verifyOtp({ email, token: $('code').value.replace(/\D/g, ''), type: 'email' });
  if (error) { say('That code didn\'t work. Use the newest email, or get a new code.'); return; }
  const ok = await open();
  if (ok === false) {
    await db.auth.signOut({ scope: 'local' });
    back(); say('That email isn\'t set up for accounting. Check that it\'s your accounting email, or text us at (905) 960-2142.');
  } else if (ok === null) say('You\'re signed in, but Accounting didn\'t load. Check your connection and open this page again.');
});
function back() { $('code-form').hidden = true; $('email-form').hidden = false; say(''); }
$('again').addEventListener('click', back);

const { data } = await db.auth.getSession();
if (!data.session || (await open()) !== true) $('books').hidden = false;
