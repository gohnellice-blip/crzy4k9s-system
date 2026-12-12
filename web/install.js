// "Add to home screen" button, shared by the client site and the staff screen (Dec 12).
// Any button with data-install becomes the install button.
// - Android / Chrome / Edge: one tap opens the phone's own install prompt.
// - iPhone / iPad (Safari): Apple doesn't allow a one-tap install, so we show the 2 steps.
// - Anything else: a short "use your browser menu" card.
// The button hides itself once the app is installed (opened from the home screen).
(function () {
  var deferred = null;
  var installed = window.matchMedia('(display-mode: standalone)').matches || window.navigator.standalone === true;

  function buttons() { return document.querySelectorAll('[data-install]'); }
  function hideAll() { buttons().forEach(function (b) { b.hidden = true; }); }

  window.addEventListener('beforeinstallprompt', function (e) { e.preventDefault(); deferred = e; });
  window.addEventListener('appinstalled', function () { installed = true; deferred = null; hideAll(); });

  var isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

  function card(title, steps) {
    var old = document.getElementById('install-card'); if (old) old.remove();
    var wrap = document.createElement('div');
    wrap.id = 'install-card';
    wrap.setAttribute('role', 'dialog'); wrap.setAttribute('aria-modal', 'true'); wrap.setAttribute('aria-label', title);
    wrap.style.cssText = 'position:fixed;inset:0;z-index:200;display:flex;align-items:flex-end;justify-content:center;background:rgba(0,0,0,.45);padding:16px';
    var box = document.createElement('div');
    box.style.cssText = 'width:100%;max-width:400px;background:#fff;color:#000;border:2px solid #000;border-radius:18px;box-shadow:0 4px 0 #000;padding:0 18px 16px;overflow:hidden;font-family:inherit';
    var html = '<div style="height:22px;margin:0 -18px 12px;border-bottom:3px solid #d60613;background:' +
      'radial-gradient(ellipse 13px 8px at 12% 40%,#000 92%,transparent 100%),radial-gradient(ellipse 8px 6px at 38% 60%,#000 92%,transparent 100%),' +
      'radial-gradient(ellipse 12px 8px at 64% 35%,#000 92%,transparent 100%),radial-gradient(ellipse 7px 6px at 88% 62%,#000 92%,transparent 100%),#fff"></div>' +
      '<p style="margin:0 0 10px;font-family:Fredoka,\'Segoe UI\',Roboto,Arial,sans-serif;font-weight:700;font-size:1.25rem;text-align:center">' + title + '</p><ol style="margin:0 0 14px;padding-left:1.3rem;line-height:1.5;font-size:1rem">';
    steps.forEach(function (s) { html += '<li style="margin-bottom:6px">' + s + '</li>'; });
    html += '</ol><button type="button" style="width:100%;min-height:46px;border:2px solid #000;border-radius:999px;background:#d60613;color:#fff;font-family:Fredoka,\'Segoe UI\',Roboto,Arial,sans-serif;font-weight:700;font-size:1.05rem;cursor:pointer">GOT IT</button>';
    box.innerHTML = html;
    wrap.appendChild(box);
    function close() { wrap.remove(); document.removeEventListener('keydown', onKey); }
    function onKey(e) { if (e.key === 'Escape') close(); }
    wrap.addEventListener('click', function (e) { if (e.target === wrap) close(); });
    box.querySelector('button').addEventListener('click', close);
    document.addEventListener('keydown', onKey);
    document.body.appendChild(wrap);
    box.querySelector('button').focus();
  }

  var shareIcon = '<svg viewBox="0 0 24 24" width="18" height="18" aria-label="Share" style="vertical-align:-3px;fill:none;stroke:#000;stroke-width:2"><path d="M12 3v12M7.5 7.5 12 3l4.5 4.5"/><path d="M6 11H5v10h14V11h-1"/></svg>';

  function onClick() {
    if (deferred) {
      deferred.prompt();
      deferred.userChoice.finally(function () { deferred = null; });
    } else if (isIOS) {
      card('Add us to your home screen', [
        'Open this page in <b>Safari</b>.',
        'Tap the <b>Share</b> button ' + shareIcon + ' (bottom or top of the screen).',
        'Scroll down and tap <b>Add to Home Screen</b>, then <b>Add</b>.'
      ]);
    } else {
      card('Add us to your home screen', [
        'Open your browser menu (<b>⋮</b> or <b>⋯</b>).',
        'Tap <b>Add to Home screen</b> or <b>Install app</b>.'
      ]);
    }
  }

  function setup() {
    buttons().forEach(function (b) {
      if (installed) { b.hidden = true; return; }
      b.hidden = false;
      b.addEventListener('click', onClick);
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', setup); else setup();
})();
