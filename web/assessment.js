// Skin and coat assessment (SH-16, Dec 18): the written plan the paid Skin and Coat Consultation promises.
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
    every: ['2 weeks', '3 weeks', '4 weeks', '5 weeks', '6 weeks'],
    products: ['Iv San Bernard shampoo', 'Iv San Bernard conditioner', 'Iv San Bernard leave-in', 'Soos Rescue Cream', 'Triple Oil', 'Hydration Spray', 'Mini Balm'],
    vet: ['Redness', 'Lump', 'Growth', 'Scabs', 'Hair loss', 'Odour', 'Ear concern', 'Eye discharge', 'Parasites'],
    next: ['Book the first groom', 'Set up an annual schedule', 'Come back for a re-check', 'Read Skin and Coat School'],
  };
  function options(species) { return Object.assign({}, SHARED, species === 'cat' ? CAT : DOG); }

  // Who signed it. "Certified" is used only for Ellice's ISB certificate (and pet CPR).
  function signature(by) {
    if (/^ellice/i.test(by || '')) return ['Ellice, Skin and Coat Specialist', 'Iv San Bernard Pet Skin Academy: Skin and Coat Science certification · Case Study Mentorship'];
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

  // ---------- pet profile outlines (Dec 20, Ellice: "more realistic", clients mark spots themselves) ----------
  // Side view facing right, viewBox 0 0 400 240, far legs grey behind. Marks are 'x|y|area' in viewBox units.
  const PROFILE_SHAPES = {"dog":{"far":"M240 166 C237.0 169.7 238.7 182.7 238 190 C237.3 197.3 236.7 205.3 236 210 C235.3 214.7 234.0 218.0 234 218 C234.0 218.0 234.0 221.0 234 221 C234.0 221.0 252.0 221.0 252 221 C252.0 221.0 250.0 218.2 250 214 C250.0 209.8 251.0 203.7 252 196 C253.0 188.3 258.0 173.0 256 168 C254.0 163.0 243.0 162.3 240 166 Z M178 158 C175.7 160.7 174.3 170.7 172 176 C169.7 181.3 166.0 185.7 164 190 C162.0 194.3 160.5 198.3 160 202 C159.5 205.7 160.3 209.2 161 212 C161.7 214.8 164.0 219.0 164 219 C164.0 219.0 164.0 221.0 164 221 C164.0 221.0 180.0 221.0 180 221 C180.0 221.0 176.7 215.5 176 212 C175.3 208.5 175.0 204.3 176 200 C177.0 195.7 180.3 192.7 182 186 C183.7 179.3 186.7 164.7 186 160 C185.3 155.3 180.3 155.3 178 158 Z","tail":"M130 110 C127.0 110.3 121.7 114.3 118 118 C114.3 121.7 110.7 126.7 108 132 C105.3 137.3 103.3 144.3 102 150 C100.7 155.7 100.7 162.3 100 166 C99.3 169.7 97.5 171.0 98 172 C98.5 173.0 101.7 174.0 103 172 C104.3 170.0 104.8 164.7 106 160 C107.2 155.3 108.0 149.0 110 144 C112.0 139.0 114.7 134.0 118 130 C121.3 126.0 127.0 122.3 130 120 C133.0 117.7 136.0 117.7 136 116 C136.0 114.3 133.0 109.7 130 110 Z","body":"M354 70 C354.0 71.7 353.7 74.5 352 76 C350.3 77.5 347.3 78.3 344 79 C340.7 79.7 336.3 79.2 332 80 C327.7 80.8 322.7 82.0 318 84 C313.3 86.0 308.7 88.7 304 92 C299.3 95.3 294.7 100.0 290 104 C285.3 108.0 279.3 112.3 276 116 C272.7 119.7 272.0 122.7 270 126 C268.0 129.3 265.7 131.7 264 136 C262.3 140.3 261.0 145.3 260 152 C259.0 158.7 258.3 168.0 258 176 C257.7 184.0 257.7 194.0 258 200 C258.3 206.0 258.3 208.8 260 212 C261.7 215.2 268.0 219.0 268 219 C268.0 219.0 268.0 223.0 268 223 C268.0 223.0 248.0 223.0 248 223 C248.0 223.0 245.7 217.8 245 214 C244.3 210.2 244.3 205.7 244 200 C243.7 194.3 243.7 186.0 243 180 C242.3 174.0 242.8 167.3 240 164 C237.2 160.7 231.7 161.7 226 160 C220.3 158.3 212.7 156.0 206 154 C199.3 152.0 191.3 149.0 186 148 C180.7 147.0 176.3 147.7 174 148 C171.7 148.3 173.0 148.0 172 150 C171.0 152.0 170.0 156.7 168 160 C166.0 163.3 163.0 166.7 160 170 C157.0 173.3 153.2 176.7 150 180 C146.8 183.3 143.2 186.7 141 190 C138.8 193.3 137.5 196.3 137 200 C136.5 203.7 136.8 208.8 138 212 C139.2 215.2 144.0 219.0 144 219 C144.0 219.0 144.0 223.0 144 223 C144.0 223.0 124.0 223.0 124 223 C124.0 223.0 124.8 217.5 125 214 C125.2 210.5 125.2 206.0 125 202 C124.8 198.0 123.5 194.0 124 190 C124.5 186.0 128.5 182.3 128 178 C127.5 173.7 123.3 169.3 121 164 C118.7 158.7 114.7 152.0 114 146 C113.3 140.0 114.7 133.3 117 128 C119.3 122.7 122.5 117.7 128 114 C133.5 110.3 141.7 107.7 150 106 C158.3 104.3 168.7 104.5 178 104 C187.3 103.5 197.0 103.7 206 103 C215.0 102.3 225.0 101.2 232 100 C239.0 98.8 243.7 98.0 248 96 C252.3 94.0 254.7 91.3 258 88 C261.3 84.7 264.7 80.0 268 76 C271.3 72.0 275.0 67.3 278 64 C281.0 60.7 283.0 58.2 286 56 C289.0 53.8 292.7 52.0 296 51 C299.3 50.0 303.0 49.8 306 50 C309.0 50.2 311.3 50.7 314 52 C316.7 53.3 319.0 56.3 322 58 C325.0 59.7 328.3 60.8 332 62 C335.7 63.2 340.7 64.3 344 65 C347.3 65.7 350.3 65.2 352 66 C353.7 66.8 354.0 68.3 354 70 Z","details":"<path d=\"M296 52 C293.7 52.7 290.0 56.3 288 60 C286.0 63.7 284.3 69.7 284 74 C283.7 78.3 284.7 83.3 286 86 C287.3 88.7 290.0 90.7 292 90 C294.0 89.3 296.3 86.0 298 82 C299.7 78.0 301.3 70.3 302 66 C302.7 61.7 303.0 58.3 302 56 C301.0 53.7 298.3 51.3 296 52 Z\" fill=\"#fff\" stroke=\"#111\" stroke-width=\"2\" stroke-linejoin=\"round\"/><circle cx=\"320\" cy=\"63\" r=\"2.6\" fill=\"#111\"/><path d=\"M349 66 C354 66 357 69 355 73 C351 73 348 70 349 66 Z\" fill=\"#111\"/><path d=\"M260 108 C252 126 250 142 254 160\" stroke=\"#111\" stroke-width=\"1.3\" fill=\"none\" opacity=\".45\"/><path d=\"M150 112 C164 124 168 142 160 160\" stroke=\"#111\" stroke-width=\"1.3\" fill=\"none\" opacity=\".45\"/>"},"cat":{"far":"M276 166 C273.0 170.0 273.0 182.7 272 190 C271.0 197.3 270.3 205.3 270 210 C269.7 214.7 270.0 218.0 270 218 C270.0 218.0 270.0 221.0 270 221 C270.0 221.0 286.0 221.0 286 221 C286.0 221.0 284.0 217.2 284 212 C284.0 206.8 285.0 197.7 286 190 C287.0 182.3 291.7 170.0 290 166 C288.3 162.0 279.0 162.0 276 166 Z M184 166 C181.3 168.7 180.0 177.0 178 182 C176.0 187.0 173.3 191.7 172 196 C170.7 200.3 170.0 204.7 170 208 C170.0 211.3 172.0 216.0 172 216 C172.0 216.0 172.0 221.0 172 221 C172.0 221.0 188.0 221.0 188 221 C188.0 221.0 186.3 215.5 186 212 C185.7 208.5 185.3 204.7 186 200 C186.7 195.3 188.7 189.7 190 184 C191.3 178.3 195.0 169.0 194 166 C193.0 163.0 186.7 163.3 184 166 Z","tail":"M144 116 C140.7 114.8 130.0 115.7 124 117 C118.0 118.3 112.5 120.5 108 124 C103.5 127.5 99.7 132.7 97 138 C94.3 143.3 92.7 150.0 92 156 C91.3 162.0 92.0 168.7 93 174 C94.0 179.3 96.2 184.7 98 188 C99.8 191.3 102.3 193.5 104 194 C105.7 194.5 108.0 193.7 108 191 C108.0 188.3 105.0 183.2 104 178 C103.0 172.8 101.7 165.7 102 160 C102.3 154.3 104.0 148.5 106 144 C108.0 139.5 110.3 136.0 114 133 C117.7 130.0 123.0 127.5 128 126 C133.0 124.5 141.3 125.7 144 124 C146.7 122.3 147.3 117.2 144 116 Z","body":"M357 112 C356.0 114.5 354.5 117.0 352 119 C349.5 121.0 345.7 122.7 342 124 C338.3 125.3 335.0 125.3 330 127 C325.0 128.7 316.7 131.5 312 134 C307.3 136.5 304.5 138.3 302 142 C299.5 145.7 298.3 151.0 297 156 C295.7 161.0 294.7 165.3 294 172 C293.3 178.7 293.0 189.3 293 196 C293.0 202.7 292.8 208.2 294 212 C295.2 215.8 300.0 219.0 300 219 C300.0 219.0 300.0 222.0 300 222 C300.0 222.0 282.0 222.0 282 222 C282.0 222.0 281.2 217.0 281 212 C280.8 207.0 281.2 198.7 281 192 C280.8 185.3 280.8 177.0 280 172 C279.2 167.0 280.0 163.2 276 162 C272.0 160.8 263.3 164.2 256 165 C248.7 165.8 240.0 166.7 232 167 C224.0 167.3 215.0 167.5 208 167 C201.0 166.5 195.0 164.8 190 164 C185.0 163.2 181.0 160.7 178 162 C175.0 163.3 174.0 168.3 172 172 C170.0 175.7 168.3 180.0 166 184 C163.7 188.0 159.8 192.3 158 196 C156.2 199.7 155.3 203.0 155 206 C154.7 209.0 155.2 211.8 156 214 C156.8 216.2 160.0 219.0 160 219 C160.0 219.0 160.0 222.0 160 222 C160.0 222.0 142.0 222.0 142 222 C142.0 222.0 141.3 215.7 141 212 C140.7 208.3 140.5 204.0 140 200 C139.5 196.0 139.3 192.0 138 188 C136.7 184.0 133.8 180.7 132 176 C130.2 171.3 127.8 165.7 127 160 C126.2 154.3 126.2 147.7 127 142 C127.8 136.3 129.5 130.3 132 126 C134.5 121.7 135.7 118.3 142 116 C148.3 113.7 159.3 112.3 170 112 C180.7 111.7 194.3 113.3 206 114 C217.7 114.7 230.0 116.2 240 116 C250.0 115.8 259.0 114.2 266 113 C273.0 111.8 277.0 110.2 282 109 C287.0 107.8 292.0 107.5 296 106 C300.0 104.5 303.7 102.3 306 100 C308.3 97.7 309.2 95.3 310 92 C310.8 88.7 310.3 84.3 311 80 C311.7 75.7 314.0 66.0 314 66 C314.0 66.0 322.0 77.0 326 79 C330.0 81.0 333.8 80.2 338 78 C342.2 75.8 351.0 66.0 351 66 C351.0 66.0 350.3 76.5 351 81 C351.7 85.5 353.8 89.2 355 93 C356.2 96.8 357.7 100.8 358 104 C358.3 107.2 358.0 109.5 357 112 Z","details":"<path d=\"M336 100 C340 96 345 96 348 100 C345 103 340 103 336 100 Z\" fill=\"#111\"/><path d=\"M352 111 C354 110 357 111 357 113 C355 115 353 114 352 111 Z\" fill=\"#111\"/><path d=\"M349 117 l28 -5 M349 119 l28 2 M348 121 l24 9\" stroke=\"#111\" stroke-width=\"1\" fill=\"none\" opacity=\".6\"/><path d=\"M320 81 L324 90 M341 80 L339 88\" stroke=\"#111\" stroke-width=\"1.2\" fill=\"none\" opacity=\".4\"/><path d=\"M290 116 C282 132 282 150 286 164\" stroke=\"#111\" stroke-width=\"1.3\" fill=\"none\" opacity=\".45\"/><path d=\"M150 120 C164 134 166 152 158 170\" stroke=\"#111\" stroke-width=\"1.3\" fill=\"none\" opacity=\".45\"/>"}};
  const GENTLE_ANCHORS = {"dog":[["ears",293,72],["ears",300,58],["face",332,68],["face",346,74],["neck",272,96],["neck",282,80],["chest",266,132],["back",200,110],["back",160,108],["back",240,104],["sides",210,132],["sides",170,128],["tummy",205,152],["tummy",235,158],["hips",136,124],["hips",128,108],["tail",106,150],["tail",120,122],["front_legs",251,184],["front_legs",262,150],["back_legs",136,182],["back_legs",160,162],["front_paws",255,216],["back_paws",134,216],["back_paws",172,216],["front_paws",244,216]],"cat":[["ears",316,72],["ears",346,72],["face",342,104],["face",326,100],["neck",302,114],["chest",298,146],["back",210,120],["back",170,116],["back",250,118],["sides",220,140],["sides",180,138],["tummy",220,160],["tummy",250,164],["hips",142,140],["hips",136,122],["tail",98,166],["tail",112,128],["front_legs",287,186],["front_legs",290,160],["back_legs",148,190],["back_legs",162,172],["front_paws",290,216],["front_paws",278,216],["back_paws",150,216],["back_paws",180,216]]};
  const GENTLE_NAMES = { ears: 'Ears', face: 'Face', neck: 'Neck', chest: 'Chest', back: 'Back', sides: 'Sides', tummy: 'Tummy', hips: 'Hips',
    tail: 'Tail', front_legs: 'Front legs', back_legs: 'Back legs', front_paws: 'Front paws', back_paws: 'Back paws' };
  // The body area nearest a tap.
  function areaAt(species, x, y) {
    let best = null, d = Infinity;
    GENTLE_ANCHORS[species === 'cat' ? 'cat' : 'dog'].forEach(function (a) { const dd = (a[1] - x) * (a[1] - x) + (a[2] - y) * (a[2] - y); if (dd < d) { d = dd; best = a[0]; } });
    return best;
  }
  function areaName(k) { return GENTLE_NAMES[k] || k; }
  // ---------- what the family noticed at each gentle mark (round 3, Dec 20). Observations only, never a diagnosis. ----------
  const GENTLE_ONE = { ears: 'Ear', face: 'Face', sides: 'Side', hips: 'Hip', front_legs: 'Front leg', back_legs: 'Back leg', front_paws: 'Front paw', back_paws: 'Back paw' };
  // Areas that come in a left and a right.
  function gentlePaired(area) { return Object.prototype.hasOwnProperty.call(GENTLE_ONE, area); }
  const WHY_WORDS = { no_touch: "Doesn't like it touched", sore: 'Sore or tender lately', lump: 'Lump or bump we know about', other: 'Something else',
    chewing: 'Chewing or licking it', pulls_away: 'Pulls it away', favouring: 'Favouring it', nails_hard: 'Nail trims are hard',
    scratching: 'Scratching or head shaking', ear_care: 'On ear care from the vet', stiff: 'Stiff getting up', old_injury: 'Old injury or surgery',
    eyes_water: 'Eyes water', itchy: 'Itchy or red skin', ticklish: 'Ticklish' };
  const WHY_BY_AREA = { front_paws: ['chewing', 'pulls_away', 'favouring', 'nails_hard'], back_paws: ['chewing', 'pulls_away', 'favouring', 'nails_hard'],
    front_legs: ['favouring', 'stiff', 'old_injury'], back_legs: ['favouring', 'stiff', 'old_injury'], hips: ['stiff', 'old_injury', 'chewing'],
    tail: ['chewing', 'old_injury'], ears: ['scratching', 'ear_care'], face: ['eyes_water', 'scratching'],
    neck: ['itchy'], chest: ['itchy'], back: ['itchy', 'chewing'], sides: ['itchy', 'ticklish'], tummy: ['itchy', 'ticklish'] };
  // The choices for an area: its own first, then the ones every area has.
  function whyChoices(area) { return (WHY_BY_AREA[area] || []).concat(['no_touch', 'sore', 'lump', 'other']); }
  function whyWord(key, area) {
    if (key === 'favouring') return /paws$/.test(area) ? 'Favouring this paw' : /legs$/.test(area) ? 'Favouring this leg' : 'Favouring it';
    return WHY_WORDS[key] || key;
  }
  const SINCE_WORDS = { 'new': 'New this month', months: 'A few months', always: 'Always been this way' };
  function sinceWord(k) { return SINCE_WORDS[k] || ''; }
  // "Back paw, left side" / "Ears, both sides" / "Tummy".
  function gentlePlace(area, side) {
    if (!gentlePaired(area) || !side) return areaName(area);
    return side === 'both' ? areaName(area) + ', both sides' : GENTLE_ONE[area] + ', ' + side + ' side';
  }
  // One line: "Back paw, left side: chewing or licking it · new this month · "since the snow"".
  function gentleLine(area, n) {
    n = n || {};
    const bits = [];
    const why = (n.why || []).map(function (k) { return whyWord(k, area).toLowerCase(); }).join(', ');
    if (sinceWord(n.since)) bits.push(sinceWord(n.since).toLowerCase());
    if (n.note) bits.push('"' + n.note + '"');
    return gentlePlace(area, n.side) + (why ? ': ' + why : '') + (bits.length ? ' · ' + bits.join(' · ') : '');
  }
  // Worth a gentle "check with your vet" line.
  function gentleVetWorthy(n) { return !!n && (n.since === 'new' || (n.why || []).some(function (k) { return ['sore', 'lump', 'favouring'].indexOf(k) > -1; })); }
  // marks: [{ x, y }] (or 'x|y|area' strings). Numbered dots in the brand red.
  // sel (optional): the number (from 0) of the mark being edited, drawn larger with a black ring.
  function petOutline(species, marks, label, sel) {
    const sh = PROFILE_SHAPES[species === 'cat' ? 'cat' : 'dog'];
    const dots = (marks || []).map(function (m, i) {
      if (typeof m === 'string') { const p = m.split('|'); m = { x: +p[0], y: +p[1] }; }
      return '<g class="pp-mark"><circle cx="' + m.x + '" cy="' + m.y + '" r="' + (i === sel ? 12 : 9) + '" fill="#d60613" stroke="' + (i === sel ? '#111' : '#fff') + '" stroke-width="' + (i === sel ? 3 : 2) + '"/>' +
        '<text x="' + m.x + '" y="' + (m.y + 4) + '" text-anchor="middle" font-size="11" font-weight="700" fill="#fff" font-family="system-ui, sans-serif">' + (i + 1) + '</text></g>';
    }).join('');
    return '<svg class="pp-outline-svg" viewBox="0 0 400 240" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="' + esc(label || ((species === 'cat' ? 'Cat' : 'Dog') + ' outline')) + '">' +
      '<path class="pp-body-far" d="' + sh.far + '" fill="#ececec" stroke="#111" stroke-width="1.8" stroke-linejoin="round"/>' +
      '<path class="pp-body-tail" d="' + sh.tail + '" fill="#fff" stroke="#111" stroke-width="2" stroke-linejoin="round"/>' +
      '<path class="pp-body" d="' + sh.body + '" fill="#fff" stroke="#111" stroke-width="2.2" stroke-linejoin="round"/>' + sh.details + dots + '</svg>';
  }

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

  window.CrzyAssess = { options: options, outlineSvg: outlineSvg, petOutline: petOutline, areaAt: areaAt, areaName: areaName, gentlePaired: gentlePaired, whyChoices: whyChoices, whyWord: whyWord, sinceWord: sinceWord, gentlePlace: gentlePlace, gentleLine: gentleLine, gentleVetWorthy: gentleVetWorthy, parseMarks: parseMarks, packMarks: packMarks, html: html, print: print,
    css: CSS, isAssessment: isAssessment, signature: signature, NOTHING: NOTHING, TITLE: 'Skin and coat assessment' };
})();
