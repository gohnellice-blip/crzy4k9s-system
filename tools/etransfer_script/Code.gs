/**
 * Crzy4k9s: e-Transfers close visits by themselves.
 *
 * Plain English
 *   Runs inside the crzy4k9s@gmail.com Google account, every 15 minutes.
 *   It looks ONLY at Interac e-Transfer notification emails, reads the date,
 *   the amount and the sender's name, and sends those three things to the
 *   Crzy4k9s system. The system closes the matching visit as paid.
 *   Each email it has sent gets the Gmail label "Crzy4k9s recorded" so it is
 *   never sent twice. Nothing else in the inbox is read or changed.
 *
 * Setup (once): see README.md in this folder.
 *   Project Settings > Script properties > add ETRANSFER_SECRET (from Supabase)
 *   and SUPABASE_KEY (the publishable key, as in web/config.js).
 *   Run setUp() once and allow access when Google asks.
 */

var SUPABASE_URL = 'https://eknmgqzhvutcqrbwzdnt.supabase.co';
var LABEL = 'Crzy4k9s recorded';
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
  var label = GmailApp.getUserLabelByName(LABEL) || GmailApp.createLabel(LABEL);
  var query = 'from:notify@payments.interac.ca after:' + FIRST_DAY + ' -label:"' + LABEL + '"';
  var started = Date.now();
  while (Date.now() - started < 4 * 60 * 1000) {          // stay well inside Google's 6-minute limit
    var threads = GmailApp.search(query, 0, 100);
    if (!threads.length) break;
    var items = [];
    threads.forEach(function (thread) {
      thread.getMessages().forEach(function (m) {
        var found = readETransfer(m);
        if (found) items.push(found);
      });
    });
    if (items.length) {
      var res = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/etransfers_incoming', {
        method: 'post', contentType: 'application/json', muteHttpExceptions: true,
        headers: { apikey: key, Authorization: 'Bearer ' + key },
        payload: JSON.stringify({ p_secret: secret, p_items: items })
      });
      if (res.getResponseCode() !== 200) throw new Error('Crzy4k9s system said: ' + res.getContentText());
      console.log(res.getContentText());
    }
    label.addToThreads(threads);   // only after the system has them
  }
}

// "Interac e-Transfer: You've received $200.79 from JANE Q PUBLIC and it has been automatically deposited."
// "INTERAC e-Transfer: JOHN SMITH sent you money." (amount is in the email body)
function readETransfer(m) {
  var subject = m.getSubject() || '';
  var amount, sender;
  var a = subject.match(/received \$([\d,]+\.\d{2}) from (.+?) and it has been/i);
  if (a) { amount = a[1]; sender = a[2]; }
  else {
    var b = subject.match(/e-Transfer: (.+?) sent you money/i);
    if (!b) return null;   // reminders, cancellations, our own auto-replies: skip
    sender = b[1];
    var body = m.getPlainBody() || '';
    var c = body.match(/\$([\d,]+\.\d{2})/);
    if (!c) return null;
    amount = c[1];
  }
  return { id: m.getId(), at: m.getDate().toISOString(), amount: Number(amount.replace(/,/g, '')), sender: sender.trim() };
}
