/**
 * Crzy4k9s: e-Transfers close visits by themselves.
 *
 * Plain English
 *   Runs inside the crzy4k9s@gmail.com Google account, every 15 minutes.
 *   READ-ONLY: it has Gmail read permission only (see appsscript.json), so it
 *   cannot send, delete, move, label or change any email.
 *   It looks only at Interac e-Transfer notification emails, reads the date,
 *   the amount and the sender's name, and sends those three things to the
 *   Crzy4k9s system. The system matches them to visits; Shauntra or Ellice
 *   check every automatic match on the staff screen.
 *   The same email sent twice is ignored by the system, so re-reading is safe.
 *
 * Setup (once): see README.md in this folder.
 */

var SUPABASE_URL = 'https://eknmgqzhvutcqrbwzdnt.supabase.co';
var FIRST_DAY = '2026/01/01';  // the first run also sends everything since this day (the backlog)

function setUp() {
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === 'sendETransfers') ScriptApp.deleteTrigger(t);
  });
  ScriptApp.newTrigger('sendETransfers').timeBased().everyMinutes(15).create();
  sendETransfers();
}

function sendETransfers() {
  var props = PropertiesService.getScriptProperties();
  var secret = props.getProperty('ETRANSFER_SECRET'), key = props.getProperty('SUPABASE_KEY');
  if (!secret || !key) throw new Error('Add ETRANSFER_SECRET and SUPABASE_KEY under Project Settings > Script properties first.');
  var since = props.getProperty('READ_SINCE') || FIRST_DAY;
  var startedRun = new Date();

  // 1. Find Interac notification emails (read-only search).
  var ids = [], pageToken;
  do {
    var page = Gmail.Users.Messages.list('me', { q: 'from:notify@payments.interac.ca after:' + since, maxResults: 500, pageToken: pageToken });
    (page.messages || []).forEach(function (m) { ids.push(m.id); });
    pageToken = page.nextPageToken;
  } while (pageToken);

  // 2. Read the subject (and preview) of each, 100 at a time, and send them to the system.
  for (var i = 0; i < ids.length; i += 100) {
    var items = [];
    ids.slice(i, i + 100).forEach(function (id) {
      var m = Gmail.Users.Messages.get('me', id, { format: 'metadata', metadataHeaders: ['Subject'] });
      var found = readETransfer(m);
      if (found) items.push(found);
    });
    if (!items.length) continue;
    var res = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/etransfers_incoming', {
      method: 'post', contentType: 'application/json', muteHttpExceptions: true,
      headers: { apikey: key, Authorization: 'Bearer ' + key },
      payload: JSON.stringify({ p_secret: secret, p_items: items })
    });
    if (res.getResponseCode() !== 200) throw new Error('Crzy4k9s system said: ' + res.getContentText());
    console.log(res.getContentText());
  }

  // 3. Next time, start 3 days back (overlap is harmless: duplicates are ignored).
  var next = new Date(startedRun.getTime() - 3 * 86400000);
  props.setProperty('READ_SINCE', Utilities.formatDate(next, 'America/Toronto', 'yyyy/MM/dd'));
}

// "Interac e-Transfer: You've received $200.79 from JANE Q PUBLIC and it has been automatically deposited."
// "INTERAC e-Transfer: JANE Q PUBLIC sent you money." (amount is in the email preview)
function readETransfer(m) {
  var subject = '';
  ((m.payload && m.payload.headers) || []).forEach(function (h) { if (h.name === 'Subject') subject = h.value; });
  var amount, sender;
  var a = subject.match(/received \$([\d,]+\.\d{2}) from (.+?) and it has been/i);
  if (a) { amount = a[1]; sender = a[2]; }
  else {
    var b = subject.match(/e-Transfer: (.+?) sent you money/i);
    if (!b) return null;   // reminders, cancellations, replies: skip
    sender = b[1];
    var c = (m.snippet || '').match(/\$([\d,]+\.\d{2})/);
    if (!c) return null;
    amount = c[1];
  }
  return { id: m.id, at: new Date(Number(m.internalDate)).toISOString(), amount: Number(amount.replace(/,/g, '')), sender: sender.trim() };
}
