// Skin and coat assessment (SH-16, Dec 18): the written plan the paid Specialist consultation promises.
// Shared by the staff screen (builder) and the client site (their copy + print or save as PDF).
// Saved as a visit summary (client_reports, kind 'report_card') with checks.form = ['assessment'],
// so no database change was needed. Every answer is a list of words in `checks`.
(function () {
  'use strict';

  // ---------- chip lists (dogs and cats each get their own) ----------
  const DOG = {
    coatType: ['Double coat', 'Single coat', 'Wire coat', 'Curly coat', 'Silky coat', 'Short coat', 'Combination coat'],
    skin: ['Dryness', 'Flaking', 'Oiliness', 'Redness', 'Odour', 'Bumps', 'Scabs', 'Hair loss patch', 'Lump noted', 'Fleas or flea dirt seen'],
    coat: ['Dense undercoat', 'Thin coat', 'Coat change underway', 'Shedding heavily', 'Dull', 'Breakage', 'Tangles', 'Matting', 'Static or dryness'],
    feet: ['Nails long', 'Quick is long', 'Dry pads', 'Redness between toes', 'Ears waxy', 'Ear odour', 'Tear staining', 'Eye discharge'],
    service: ['Full service', 'Bath & tidy', 'Everything but the bath', 'Brushing and combing', 'Monthly program', 'Puppies & Kittens 2', 'Nails'],
    home: ['Brush 2 to 3 times a week', 'Brush daily', 'Comb through to the skin', 'Line brush the areas we marked', 'Dry fully after baths or swims',
      'Keep ears dry after baths or swims', 'Nail trim every 4 weeks', 'Use only the products we recommended between visits'],
  };
  const CAT = {
    coatType: ['Short coat', 'Medium coat', 'Long coat', 'Dense undercoat', 'Hairless'],
    skin: ['Dryness', 'Flaking', 'Oiliness or greasy coat', 'Redness', 'Odour', 'Scabs', 'Hair loss patch', 'Lump noted', 'Fleas or flea dirt seen'],
    coat: ['Dense undercoat', 'Thin coat', 'Shedding heavily', 'Dull', 'Greasy along the back', 'Tangles', 'Matting', 'Static or dryness'],
    feet: ['Nails long', 'Nails curling toward pad', 'Dry pads', 'Ears waxy', 'Ear odour', 'Tear staining', 'Eye discharge'],
    service: ['Full service', 'Brushing and combing', 'Monthly program', 'Puppies & Kittens 2', 'Nails'],
    home: ['Comb 2 to 3 times a week', 'Comb daily', 'Comb through to the skin', 'Comb the areas we marked', 'Nail trim every 4 to 6 weeks',
      'Use only the products we recommended between visits'],
  };
  const SHARED = {
    areas: ['Head', 'Ears', 'Face', 'Neck', 'Chest', 'Back', 'Sides', 'Belly', 'Armpits', 'Legs', 'Paws', 'Tail', 'Rear'],
    bathing: ['Never', 'Monthly', 'Every 2 weeks', 'Weekly', 'More than weekly'],
    brushing: ['Rarely', 'Weekly', '2 to 3 times a week', 'Daily'],
    mood: ['Relaxed and curious', 'A little unsure, settled with time', 'Needed breaks', 'Loved the brushing', 'Prefers paws handled slowly',
      'Prefers face handled slowly', 'Unsure of the dryer'],
    every: ['4 weeks', '6 weeks', '8 weeks', '12 weeks'],
    products: ['Iv San Bernard shampoo', 'Iv San Bernard conditioner', 'Iv San Bernard leave-in', 'Soos Rescue Cream', 'Triple Oil', 'Hydration Spray', 'Mini Balm'],
    vet: ['Redness', 'Lump', 'Growth', 'Scabs', 'Hair loss', 'Odour', 'Ear concern', 'Eye discharge', 'Parasites'],
    next: ['Book the first groom', 'Set up an annual schedule', 'Come back for a re-check', 'Read Skin and Coat School'],
  };
  function options(species) { return Object.assign({}, SHARED, species === 'cat' ? CAT : DOG); }

  // Who signed it. "Certified" is used only for Ellice's ISB certificate (and pet CPR).
  function signature(by) {
    if (/^ellice/i.test(by || '')) return ['Ellice, Skin and Coat Specialist', 'Certified in Skin and Coat Science through Iv San Bernard\'s Pet Skin Academy · Case Study Mentorship completed'];
    if (/^shauntra/i.test(by || '')) return ['Shauntra, Cat Specialist'];
    return by ? [by] : [];
  }

  // ---------- pet outlines (side view, facing right; viewBox 0 0 400 240) ----------
  // One clean body line per pet, with the far legs in grey behind it (Ellice, Dec 18: redrawn, slimmer).
  const SHAPES = {
    dog: {   // standing, slim deep chest, tucked belly, long legs, tapered tail
      back: 'M244 146 Q246 180 246 206 Q246 213 256 213 L264 213 Q268 210 260 206 L256 146 Z' +
        'M190 140 Q198 170 194 206 Q194 213 204 213 L212 213 Q216 210 208 206 Q210 172 204 136 Z',
      body: 'M346 58 Q350 66 342 68 L320 72 Q306 76 300 88 Q292 104 286 120 Q280 136 270 146 Q268 176 268 204 Q270 211 280 211 ' +
        'Q284 214 276 215 L262 215 Q256 214 256 206 Q256 176 254 150 Q228 140 196 130 Q172 126 162 134 Q172 152 168 172 ' +
        'Q166 188 172 204 Q176 211 184 211 Q188 214 180 215 L164 215 Q157 214 156 206 Q152 190 146 180 Q128 164 118 144 ' +
        'Q108 124 120 110 Q92 100 62 72 Q58 68 62 66 Q92 90 124 98 Q190 88 250 96 Q268 86 278 66 Q284 48 296 40 ' +
        'Q310 36 318 44 Q330 52 346 58 Z',
      details: '<path d="M298 44 Q284 46 284 64 Q286 78 294 76 Q302 62 298 44 Z" fill="#fff" stroke="#111" stroke-width="3" stroke-linejoin="round"/>' +
        '<circle cx="312" cy="52" r="3" fill="#111"/><circle cx="345" cy="61" r="3" fill="#111"/>',
    },
    cat: {   // walking, tail up
      back: 'M254 148 Q258 180 260 206 Q260 213 270 213 L278 213 Q282 210 274 206 Q270 176 266 148 Z' +
        'M184 150 Q182 180 178 206 Q178 213 188 213 L196 213 Q200 210 192 206 Q194 178 196 150 Z',
      body: 'M330 88 Q332 94 324 96 Q312 100 302 102 Q294 108 288 118 Q296 160 318 202 Q324 208 330 210 Q332 214 324 214 L312 214 ' +
        'Q304 212 302 204 Q286 174 274 152 Q244 156 214 156 Q190 156 172 152 Q164 176 152 200 Q156 208 160 210 Q162 214 154 214 ' +
        'L140 214 Q134 212 136 204 Q142 178 130 156 Q120 134 122 116 Q106 80 110 44 Q112 24 122 22 Q130 24 126 42 Q122 76 132 106 ' +
        'Q190 96 252 104 Q266 98 276 82 L280 56 L294 70 Q300 68 306 68 L316 54 L318 74 Q328 80 330 88 Z',
      details: '<path d="M309 81 Q313 77 317 81 Q313 84 309 81 Z" fill="#111"/>' +
        '<path d="M326 92 l22 -5 M326 94 l23 2 M325 96 l20 8" stroke="#111" stroke-width="1.5" fill="none"/>',
    },
  };
  // marks: [{ x, y, label }] in viewBox units. Numbered red dots.
  function outlineSvg(species, marks) {
    const sh = SHAPES[species === 'cat' ? 'cat' : 'dog'];
    const dots = (marks || []).map(function (m, i) {
      return '<g><circle cx="' + m.x + '" cy="' + m.y + '" r="11" fill="#d60613" stroke="#fff" stroke-width="2.5"/>' +
        '<text x="' + m.x + '" y="' + (m.y + 4.5) + '" text-anchor="middle" font-size="13" font-weight="700" fill="#fff" font-family="system-ui, sans-serif">' + (i + 1) + '</text></g>';
    }).join('');
    return '<svg class="as-outline" viewBox="0 0 400 240" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="' + (species === 'cat' ? 'Cat' : 'Dog') + ' outline, left side">' +
      '<path d="' + sh.back + '" fill="#ececec" stroke="#111" stroke-width="3" stroke-linejoin="round"/>' +
      (sh.tail ? '<path d="' + sh.tail + '" fill="#fff" stroke="#111" stroke-width="3.5" stroke-linejoin="round"/>' : '') +
      '<path d="' + sh.body + '" fill="#fff" stroke="#111" stroke-width="3.5" stroke-linejoin="round"/>' + sh.details + dots + '</svg>';
  }
  function parseMarks(list) {
    return (list || []).map(function (s) {
      const p = String(s).split('|');
      return { x: Number(p[0]) || 0, y: Number(p[1]) || 0, label: p.slice(2).join('|') };
    });
  }
  function packMarks(marks) { return marks.map(function (m) { return Math.round(m.x) + '|' + Math.round(m.y) + '|' + (m.label || '').replace(/\n/g, ' '); }); }

  // ---------- the written assessment, as HTML (client card and print use the same) ----------
  const esc = function (x) { return String(x == null ? '' : x).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); };
  const NOTHING = 'Nothing noted';
  // d: { pet, species, date (text), by, checks, note, homeCare (newline text), photos: [urls] }
  function html(d) {
    const k = d.checks || {}, one = function (key) { return (k[key] || [])[0] || ''; }, list = function (key) { return k[key] || []; };
    const sec = function (title, inner, cls) { return inner ? '<section class="as-sec' + (cls ? ' ' + cls : '') + '"><h4>' + esc(title) + '</h4>' + inner + '</section>' : ''; };
    const line = function (label, val) { return val ? '<p class="as-line"><strong>' + esc(label) + ':</strong> ' + esc(val) + '</p>' : ''; };
    const seen = function (key) {
      const v = list(key), where = list(key + '_where');
      if (!v.length) return '';
      if (v.length === 1 && v[0] === NOTHING) return '<p class="as-line">' + NOTHING + '.</p>';
      return '<p class="as-line">' + esc(v.join(', ')) + '</p>' + (where.length ? line('Where', where.join(', ')) : '');
    };
    const marks = parseMarks(list('marks'));
    const about = list('about').filter(Boolean).join(' · ');
    const sig = signature(d.by);
    let out = '<header class="as-head"><p class="as-kicker">Skin and coat assessment</p><h3>' + esc(d.pet) + '</h3>' +
      '<p class="as-meta">' + esc([d.date].concat(sig.slice(0, 1)).filter(Boolean).join(' · ')) + '</p>' +
      (sig[1] ? '<p class="as-cert">' + esc(sig[1]) + '</p>' : '') + '</header>';
    out += sec('About ' + d.pet, (about ? '<p class="as-line">' + esc(about) + '</p>' : '') + line('Coat type', list('coat_type').join(', ')));
    out += sec('Your goals', one('goals') ? '<p class="as-line">' + esc(one('goals')) + '</p>' : '');
    out += sec('What you told us', line('Current products', one('products_now')) + line('Bathing at home', one('bathing')) +
      line('Brushing or combing at home', one('brushing')) + line('Conditions your vet has diagnosed', one('vet_dx')));
    out += sec('Skin: what we observed', seen('skin'));
    out += sec('Coat: what we observed', seen('coat'));
    out += sec('Nails, feet, ears and eyes', seen('feet'));
    if (marks.length) {
      out += sec('Where we marked', '<div class="as-map">' + outlineSvg(d.species, marks) + '</div><ol class="as-marks">' +
        marks.map(function (m) { return '<li>' + esc(m.label || 'Marked area') + '</li>'; }).join('') + '</ol>', 'as-map-sec');
    }
    const mood = list('mood');
    out += sec('How ' + d.pet + ' did today', (mood.length ? '<p class="as-line">' + esc(mood.join(', ')) + '</p>' : '') +
      (one('mood_note') ? '<p class="as-line as-warm">' + esc(one('mood_note')) + '</p>' : ''), 'as-warm-sec');
    const homeCare = (d.homeCare || '').split('\n').filter(Boolean);
    out += sec('Our recommendations',
      (one('service') ? line('Service', one('service') + (one('every') ? ', every ' + one('every') : '')) : '') +
      (homeCare.length ? '<p class="as-line"><strong>At home:</strong></p><ul>' + homeCare.map(function (t) { return '<li>' + esc(t) + '</li>'; }).join('') + '</ul>' : '') +
      line('Products we suggest', list('products').join(', ')));
    if (list('vet').length) {
      out += sec('Please check with your vet', '<p class="as-line">We noticed ' + esc(list('vet').join(', ').toLowerCase()) +
        (list('vet_where').length ? ' (' + esc(list('vet_where').join(', ').toLowerCase()) + ')' : '') +
        '. We are groomers, not vets, so we recommend having your vet take a look before ' + esc(d.pet) + '\'s next groom.</p>' +
        '<p class="as-line">If it seems urgent, call your vet or the nearest emergency vet.</p>', 'as-vet');
    }
    if (one('est_amount')) {
      out += sec('Your estimate', '<p class="as-line">' + esc((one('est_service') || one('service') || 'Grooming') + ' starting at $' + one('est_amount') + ', plus HST.') + '</p>' +
        '<p class="as-line as-small">Estimates are subject to change based on condition.</p>');
    }
    out += sec('Next steps', list('next').length ? '<ul>' + list('next').map(function (t) { return '<li>' + esc(t) + '</li>'; }).join('') + '</ul>' : '');
    if (d.note && d.note.trim()) out += '<p class="as-note">“' + esc(d.note.trim()) + '”' + (d.by ? ' (' + esc(d.by) + ')' : '') + '</p>';
    if ((d.photos || []).length) out += '<div class="as-photos">' + d.photos.map(function (u) { return '<img src="' + esc(u) + '" alt="' + esc(d.pet) + ' photo">'; }).join('') + '</div>';
    return out;
  }

  const CSS = '.as-doc{font-family:system-ui,"Segoe UI",Roboto,Arial,sans-serif;color:#111;max-width:680px;margin:0 auto}' +
    '.as-head{border-bottom:3px solid #6d28d9;padding-bottom:8px;margin-bottom:6px}.as-kicker{margin:0;font-size:12px;letter-spacing:.12em;text-transform:uppercase;color:#6d28d9;font-weight:700}' +
    '.as-head h3{margin:2px 0;font-family:"Fredoka",system-ui,sans-serif;font-size:26px;color:#d60613}.as-meta{margin:0;font-weight:600}.as-cert{margin:2px 0 0;font-size:13px;color:#444}' +
    '.as-sec{padding:8px 0;border-bottom:1px solid #e5e5e5;break-inside:avoid}.as-sec h4{margin:0 0 4px;font-family:"Fredoka",system-ui,sans-serif;font-size:16px}' +
    '.as-line{margin:2px 0}.as-small{font-size:13px;color:#444}.as-sec ul,.as-marks{margin:4px 0 0;padding-left:20px}.as-warm{font-style:italic}' +
    '.as-vet{border-left:4px solid #d60613;padding-left:10px}.as-map svg{width:100%;max-width:420px;height:auto}.as-note{margin:10px 0;font-style:italic}' +
    '.as-photos img{max-width:48%;margin:4px 4px 0 0;border-radius:8px}';

  // Print or save as PDF: a clean page with the logo text; the browser's print dialog offers "Save as PDF".
  function print(d) {
    const w = window.open('', '_blank');
    if (!w) return false;
    w.document.open();
    w.document.write('<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>' + esc(d.pet) + ' skin and coat assessment</title>' +
      '<style>body{margin:24px}' + CSS + '@media print{body{margin:0}}.as-brand{font-family:"Fredoka",system-ui,sans-serif;font-weight:700;margin:0 0 10px}</style></head><body>' +
      '<div class="as-doc"><p class="as-brand">Crzy4k9s &amp; Cats 2 · 45 Grist Mill Rd, Unit 11, Holland Landing, ON</p>' + html(d) + '</div>' +
      '<script>window.onload=function(){setTimeout(function(){window.print()},300)}<\/script></body></html>');
    w.document.close();
    return true;
  }

  const isAssessment = function (checks) { return !!(checks && (checks.form || []).indexOf('assessment') !== -1); };

  // The layout styles, once per page (the client site and staff screen both use them).
  if (typeof document !== 'undefined' && !document.getElementById('as-style')) {
    const st = document.createElement('style'); st.id = 'as-style'; st.textContent = CSS;
    (document.head || document.documentElement).appendChild(st);
  }

  window.CrzyAssess = { options: options, outlineSvg: outlineSvg, parseMarks: parseMarks, packMarks: packMarks, html: html, print: print,
    css: CSS, isAssessment: isAssessment, signature: signature, NOTHING: NOTHING, TITLE: 'Skin and coat assessment' };
})();
