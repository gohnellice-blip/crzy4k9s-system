// Receipts (Dec 20): one printable receipt for a paid visit. Shared by the client site (Visit history) and the staff
// screen (the visit page). The data comes from site_receipt / staff_receipt. The GST/HST number comes from Settings;
// until it is filled in, that line is simply left off.
(function () {
  const esc = function (s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; });
  };
  const money = function (n) { return '$' + Number(n || 0).toFixed(2); };
  const METHOD = { debit: 'Debit', visa: 'Visa', mastercard: 'Mastercard', cash: 'Cash', etransfer: 'e-Transfer', gift_card: 'Gift card', credit: 'Credit card', other: 'Other' };
  const day = function (d) {
    return new Intl.DateTimeFormat('en-CA', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' }).format(new Date(d + 'T12:00:00Z'));
  };
  function html(r) {
    const b = r.business || {};
    const row = function (label, val, cls) { return '<tr' + (cls ? ' class="' + cls + '"' : '') + '><td>' + esc(label) + '</td><td class="amt">' + esc(val) + '</td></tr>'; };
    let rows = (r.items || []).map(function (i) { return row([i.pet, i.what].filter(Boolean).join(' · '), money(i.price)); }).join('');
    if (Number(r.fees) > 0) rows += row('Fees (HST included)', money(r.fees));
    rows += row('HST 13%', money(r.hst));
    if (Number(r.tip) > 0) rows += row('Tip', money(r.tip));
    rows += row('Total paid', money(r.paid), 'total');
    const pays = (r.payments || []).map(function (p) { return esc(METHOD[p.method] || p.method) + ' ' + money(p.amount); }).join(' · ');
    return '<div class="rc-receipt">' +
      '<p class="rc-brand">' + esc(b.name || 'Crzy4k9s & Cats 2') + '</p>' +
      '<p class="rc-small">' + esc(b.address || '') + (b.phone ? ' · ' + esc(b.phone) : '') + '</p>' +
      (b.hst_number ? '<p class="rc-small">GST/HST number: ' + esc(b.hst_number) + '</p>' : '') +
      '<h3>Receipt</h3>' +
      '<p class="rc-small">' + esc(day(r.date)) + (r.client ? ' · ' + esc(r.client) : '') + '</p>' +
      '<table>' + rows + '</table>' +
      (pays ? '<p class="rc-small">Paid by: ' + pays + '</p>' : '') +
      (Number(r.refunded) > 0 ? '<p class="rc-small">Refunded: ' + money(r.refunded) + '</p>' : '') +
      '<p class="rc-small">Thank you!</p></div>';
  }
  const CSS = 'body{font-family:system-ui,-apple-system,"Segoe UI",Roboto,Arial,sans-serif;color:#111;margin:24px}' +
    '.rc-receipt{max-width:420px}.rc-brand{font-family:"Fredoka",system-ui,sans-serif;font-weight:700;font-size:20px;margin:0}' +
    '.rc-small{font-size:13px;color:#444;margin:2px 0}h3{margin:14px 0 4px}table{width:100%;border-collapse:collapse;margin:8px 0}' +
    'td{padding:4px 0;border-bottom:1px solid #eee;font-size:14px}.amt{text-align:right;white-space:nowrap}' +
    '.total td{font-weight:700;border-top:2px solid #111;border-bottom:0}@media print{body{margin:0}}';
  // Print or save as PDF. Returns false when the browser blocked the window.
  // Open the window first, during the tap (open()), then fill it once the receipt has loaded (print(r, w)):
  // browsers block a window opened after waiting on the network.
  function open() { return window.open('', '_blank'); }
  function print(r, w) {
    w = w || window.open('', '_blank');
    if (!w) return false;
    w.document.open();
    w.document.write('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Receipt ' + esc(r.date) + '</title><style>' + CSS +
      '</style></head><body>' + html(r) + '<script>window.onload=function(){setTimeout(function(){window.print()},300)}<\/script></body></html>');
    w.document.close();
    return true;
  }
  window.CrzyReceipt = { html: html, open: open, print: print };
})();
