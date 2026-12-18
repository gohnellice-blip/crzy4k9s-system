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
    if (/^ellice/i.test(by || '')) return ['Ellice, Skin and Coat Specialist', 'Iv San Bernard Pet Skin Academy: Introductory Science certificate'];
    if (/^shauntra/i.test(by || '')) return ['Shauntra, Cat Specialist'];
    return by ? [by] : [];
  }

  // ---------- pet outlines (side view, facing right; viewBox 0 0 400 240) ----------
  // Each shape is drawn twice: a black layer a little bigger, then a white layer, so the pieces join into one outline.
  const SHAPES = {
    dog: {
      parts: [
        ['t', 'M118 106 Q84 92 72 56', 14],
        ['e', 200, 118, 92, 42],
        ['p', 'M258 98 L298 54 L326 90 L284 140 Z'],
        ['c', 305, 68, 28],
        ['e', 338, 84, 26, 14],
        ['r', 124, 132, 24, 74, 10], ['r', 158, 136, 22, 70, 10], ['r', 242, 132, 24, 74, 10], ['r', 272, 134, 22, 72, 10],
        ['e', 138, 206, 17, 7], ['e', 170, 206, 15, 7], ['e', 256, 206, 17, 7], ['e', 285, 206, 15, 7],
      ],
      details: '<ellipse cx="290" cy="76" rx="11" ry="24" fill="#fff" stroke="#111" stroke-width="3"/>' +
        '<circle cx="314" cy="62" r="4" fill="#111"/><ellipse cx="362" cy="80" rx="6" ry="5" fill="#111"/>',
    },
    cat: {
      parts: [
        ['t', 'M124 126 Q62 128 68 72 Q72 42 96 44', 12],
        ['e', 200, 132, 80, 36],
        ['p', 'M248 114 L282 76 L308 100 L274 142 Z'],
        ['c', 296, 86, 26],
        ['p', 'M274 72 L278 38 L298 62 Z'], ['p', 'M298 62 L318 40 L318 76 Z'],
        ['r', 138, 146, 18, 62, 8], ['r', 166, 148, 16, 60, 8], ['r', 238, 146, 18, 62, 8], ['r', 264, 148, 16, 60, 8],
        ['e', 148, 208, 13, 6], ['e', 175, 208, 12, 6], ['e', 248, 208, 13, 6], ['e', 273, 208, 12, 6],
      ],
      details: '<ellipse cx="306" cy="82" rx="4" ry="5" fill="#111"/><path d="M318 94 l5 4 l-6 2 Z" fill="#111"/>' +
        '<path d="M322 100 l26 -6 M322 103 l27 2 M322 106 l24 9" stroke="#111" stroke-width="1.5" fill="none"/>',
    },
  };
  function layer(parts, under) {
    const fill = under ? '#111' : '#fff', grow = under ? 6 : 0;
    return parts.map(function (s) {
      if (s[0] === 't') return '<path d="' + s[1] + '" fill="none" stroke="' + fill + '" stroke-width="' + (s[2] + grow) + '" stroke-linecap="round"/>';
      const st = under ? ' stroke="#111" stroke-width="6" stroke-linejoin="round"' : '';
      if (s[0] === 'e') return '<ellipse cx="' + s[1] + '" cy="' + s[2] + '" rx="' + s[3] + '" ry="' + s[4] + '" fill="' + fill + '"' + st + '/>';
      if (s[0] === 'c') return '<circle cx="' + s[1] + '" cy="' + s[2] + '" r="' + s[3] + '" fill="' + fill + '"' + st + '/>';
      if (s[0] === 'r') return '<rect x="' + s[1] + '" y="' + s[2] + '" width="' + s[3] + '" height="' + s[4] + '" rx="' + s[5] + '" fill="' + fill + '"' + st + '/>';
      return '<path d="' + s[1] + '" fill="' + fill + '"' + st + '/>';
    }).join('');
  }
  // marks: [{ x, y, label }] in viewBox units. Numbered red dots.
  function outlineSvg(species, marks) {
    const sh = SHAPES[species === 'cat' ? 'cat' : 'dog'];
    const dots = (marks || []).map(function (m, i) {
      return '<g><circle cx="' + m.x + '" cy="' + m.y + '" r="11" fill="#d60613" stroke="#fff" stroke-width="2.5"/>' +
        '<text x="' + m.x + '" y="' + (m.y + 4.5) + '" text-anchor="middle" font-size="13" font-weight="700" fill="#fff" font-family="system-ui, sans-serif">' + (i + 1) + '</text></g>';
    }).join('');
    return '<svg class="as-outline" viewBox="0 0 400 240" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="' + (species === 'cat' ? 'Cat' : 'Dog') + ' outline, left side">' +
      layer(sh.parts, true) + layer(sh.parts, false) + sh.details + dots + '</svg>';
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
