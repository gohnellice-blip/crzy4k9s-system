// Crzy4k9s & Cats 2 - client site
// This file moves the client from screen to screen, remembers their answers
// while the page is open, works out the estimate, and sends requests to your
// Google Sheet. The lists (vets, breeds, days, times) live in lists.js.

// The new system (Supabase). Visitors can only use its two site doors:
// site_post (everything the site sends) and site_get (a personal link).
// The key is the public (publishable) one: the database decides what it may do.
const SUPABASE_URL = "https://eknmgqzhvutcqrbwzdnt.supabase.co";
const SUPABASE_KEY = "sb_publishable_InNHFo0qIJCBQwnaUNQrHQ_9WPNPmBz";
// Google address lookup (Places API New). A browser key: it only works on our own
// sites (website restriction in Google Cloud) and has a daily cap, so it is safe here.
// Only for address lookup. Never use it for reviews: those can cost money.
const GOOGLE_MAPS_KEY = "AIzaSyBGYfqAlP444EVHa9RkGgC1Nr4mb-yo9NY";

// Launch note on the welcome screen (Dec 20): welcomes existing clients to the new site and asks
// "Do we have your email?". Set to false once everyone has signed up, and it disappears.
const LAUNCH_NOTE = true;  // Ellice OK, Dec 20 ("note on"); switch back to false once everyone is onboarded
document.querySelectorAll("[data-launch-note]").forEach(function (n) { n.hidden = !LAUNCH_NOTE; });

// Calls one of the two doors and gives back its answer.
/* ---------------- Client sign-in (email + code; Supabase sends 6 or 8 digits) ---------------- */
// The session is kept on this device so clients stay signed in.
const AUTH_KEY = "crzy4k9s-auth";
function savedAuth() { try { return JSON.parse(localStorage.getItem(AUTH_KEY) || "null"); } catch (e) { return null; } }
function saveAuth(a) {
  try {
    if (a) localStorage.setItem(AUTH_KEY, JSON.stringify({ access_token: a.access_token, refresh_token: a.refresh_token,
      expires_at: a.expires_at || Math.floor(Date.now() / 1000) + (a.expires_in || 3600) }));
    else localStorage.removeItem(AUTH_KEY);
  } catch (e) { /* private browsing: signed in for this visit only */ }
}
async function authFetch(path, body) {
  const r = await fetch(SUPABASE_URL + "/auth/v1/" + path, { method: "POST", headers: { "Content-Type": "application/json", apikey: SUPABASE_KEY }, body: JSON.stringify(body) });
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.msg || data.error_description || data.message || "error");
  return data;
}
async function accessToken() {
  let a = savedAuth();
  if (!a) return null;
  if (a.expires_at - 60 < Date.now() / 1000) {
    try { a = await authFetch("token?grant_type=refresh_token", { refresh_token: a.refresh_token }); saveAuth(a); }
    catch (e) { saveAuth(null); return null; }
  }
  return a.access_token;
}

async function callSystem(name, args, timeoutMs) {
  const token = await accessToken();
  const options = {
    method: "POST",
    headers: Object.assign({ "Content-Type": "application/json", apikey: SUPABASE_KEY }, token ? { Authorization: "Bearer " + token } : {}),
    body: JSON.stringify(args),
  };
  if (timeoutMs) options.signal = AbortSignal.timeout(timeoutMs);
  const response = await fetch(SUPABASE_URL + "/rest/v1/rpc/" + name, options);
  const answer = await response.json();
  // Two people picking the same time at the same moment: the database keeps one. Treat the other as "just taken".
  if (answer && answer.code === "23P01") return { ok: false, error: "taken" };
  return answer;
}

// Shown by the browser if a client skips a "pick at least one" group.
const PICK_ONE_MESSAGE = "Please choose at least one.";

// Shown by the browser if a phone number isn't a real 10-digit number.
const PHONE_MESSAGE = "Please enter a valid 10-digit phone number.";

// A returning client's personal link ends in ?c=THEIRCODE.
const LINK_CODE = (new URLSearchParams(location.search).get("c") || "").trim().toUpperCase();

// Returning client: their appointments (loaded once) and the one they want to cancel.
let returning = null;
let cancelling = null;
let refreshHomeLater = false; // after a request is sent, Home reloads to show it
let selectedPet = -1;          // which pet is showing (-1 = ALL PETS)

// Answers live here until the page is closed or refreshed.
const answers = {};

// New client's pets. Each pet's answers are saved here when they press NEXT on
// the estimate screen; client details are asked only once, after all pets.
const pets = [];
let petIndex = 0; // which pet the questions are about right now (0 = first pet)

// Shown when staff have blocked online booking for this client (paste-in 102). No reason, ever.
const BLOCKED_NOTE = "To book your next visit, please text or call us at (905) 960-2142. We'll be happy to help.";
// Change this whenever the policy wording on the last screen changes,
// so your sheet shows which version each client agreed to.
const POLICY_VERSION = "Policies v3.8 - 2026-12-21";

// How many screens deep the client is (so Back never leaves the site).
let depth = 0;

/* ---------------- Moving between screens ---------------- */

// Which screen the web address points to (the part after #).
function currentScreenId() {
  const id = location.hash.slice(1);
  return document.getElementById(id) ? id : "screen-welcome";
}

// Some screens are skipped depending on earlier answers.
function route(id) {
  // 5 months and under: no grooming history question.
  if (id === "screen-history" && answers.ageFree) return "screen-temperament";
  // Cats 8 to 13 (Dec 21): one tap, "11 or older?", because our senior pet policy starts at 11 for cats.
  if (id === "screen-wants" && currentScreenId() === "screen-age" && answers.petType === "CAT" && answers.age === "8 - 13 YEARS") return "screen-cat11";
  return id;
}

// Go forward to a screen.
function goTo(id) {
  id = skipIrrelevant(id);
  depth++;
  location.hash = route(id); // changing the # also makes the phone's back button work
}

// New-client form: don't ask what doesn't matter for what they want.
// Nails only: no weight, coat or grooming history. Monthlys: no coat or history.
function skipIrrelevant(id) {
  const w = answers.wants || "";
  if (w === "NAILS ONLY" && (id === "screen-weight" || id === "screen-coat" || id === "screen-dogcoat" || id === "screen-history")) return "screen-temperament";
  if (w === "MONTHLY MAINTENANCE" && (id === "screen-coat" || id === "screen-dogcoat" || id === "screen-history")) return "screen-temperament";
  return id;
}

// Every policy name, from the one grouped list in the new-client form (the only copy of the wording).
function allPolicies() {
  return Array.from(document.querySelectorAll("#policy-groups [data-policy]")).map((e) => e.dataset.policy);
}
// Arriving and pick-up (Ellice's rulings, Dec 18, RULES §4). One home: the booking confirmation and the Policies page.
// Not part of the signed policies, so no policy version change.
function arrivingLines(pet) {
  return [
    "Arriving: our door stays locked, even during business hours, so please ring the bell when you drop off and when you pick up.",
    "Pick-up: we'll text you as soon as " + (pet || "your pet") + " is ready to go home. Please plan to come within the hour after that text, so " + (pet || "your pet") + " isn't left waiting for you.",
    "What to bring: just treats, if you like. We have toys, blankets and beds here.",
    // Ellice, Dec 20 (her "YES"): staff never give medication.
    "Medication: we don't give medication. Please give any medication before your visit."
  ];
}
function arrivingBox(pet) {
  const box = bookEl("div", "arriving-box");
  arrivingLines(pet).forEach(function (t) { box.append(bookEl("p", "hint", t)); });
  return box;
}
function policyGroupsCopy(open) {
  const copy = document.getElementById("policy-groups").cloneNode(true);
  copy.removeAttribute("id");
  if (open) copy.querySelectorAll("details").forEach((d) => { d.open = true; });
  return copy;
}
// ---------------- Senior pets and Matted pets: only when they apply (Ellice approved the plan and wording, Dec 21) ----------------
// The wording lives once, in #policy-apply-tpl. Everyone else's signature covers only the [data-policy] items above it.
function applyBox(open) {
  const box = document.getElementById("policy-apply-tpl").content.firstElementChild.cloneNode(true);
  if (open) box.querySelectorAll("details").forEach((d) => { d.open = true; });
  return box;
}
function applyItem(policy) {
  const item = document.getElementById("policy-apply-tpl").content.querySelector('[data-policy-apply="' + policy + '"]');
  return item ? item.cloneNode(true) : null;
}
// "Read them anytime": scroll to the box on the same screen.
document.addEventListener("click", function (e) {
  const b = e.target.closest(".policy-apply-jump");
  if (!b) return;
  const screen = b.closest(".screen") || document;
  const box = screen.querySelector(".policy-apply");
  if (box) { box.scrollIntoView({ behavior: "smooth", block: "start" }); const d = box.querySelector("details"); if (d) d.open = true; }
});
// New-client form: which of the two apply to the pets they just told us about.
function newClientApplies() {
  const out = { senior: [], matted: [] };
  pets.filter(Boolean).forEach(function (p) {
    const cat = p.type === "CAT";
    const age = p.age || "";
    const senior = cat ? (age === "OVER 13 YEARS" || (/^8 - 13 YEARS/.test(age) && !/under 11/.test(age)))
                       : (age === "8 - 13 YEARS" || age === "OVER 13 YEARS");
    const grows = cat ? p.coat === "LONG HAIR" : (p.coat === "curly_dense" || p.coat === "full");
    const matted = grows && (p.history === "MORE THAN 12 WEEKS" || p.history === "NEVER");
    if (senior) out.senior.push(p.name || "your pet");
    if (matted) out.matted.push(p.name || "your pet");
  });
  return out;
}
const joinNames = (list) => list.length <= 1 ? (list[0] || "") : list.slice(0, -1).join(", ") + " and " + list[list.length - 1];
// When one applies, it moves up into the signed list (their one signature covers it); the box below keeps the rest.
function drawNewApplies() {
  const groups = document.getElementById("policy-groups");
  groups.querySelectorAll(".policy-group.applies").forEach((g) => g.remove());
  const slot = document.getElementById("apply-new");
  slot.replaceChildren();
  const a = newClientApplies();
  const box = applyBox(false);
  [["Senior pets", a.senior], ["Matted pets", a.matted]].forEach(function ([policy, names]) {
    if (!names.length) return;
    const g = bookEl("div", "policy-group applies");
    g.append(bookEl("h4", "policy-group-title", "For " + joinNames(names)));
    const item = applyItem(policy);
    item.removeAttribute("data-policy-apply");
    item.dataset.policy = policy;
    g.append(item);
    groups.append(g);
    const inBox = box.querySelector('[data-policy-apply="' + policy + '"]');
    if (inBox) inBox.remove();
  });
  if (box.querySelector("[data-policy-apply]")) slot.append(box);
}

// One quick OK for one pet, for families with an account: from site_pet_policies. Never blocks booking.
let petOks = null;            // [{ pet, name, species, policy, why }]
let petOksLater = false;      // "Not now" this visit to the page: don't pop up again at booking
async function loadPetOks() {
  if (!LINK_CODE || !returning) return;
  try {
    const r = await callSystem("site_pet_policies", { p_code: LINK_CODE }, 15000);
    if (r && r.ok) { petOks = r.needs || []; petOks.signName = r.name || ""; drawPetOks(); }
  } catch (e) { /* nothing shows; staff still see it */ }
}
function petOkWords(n) {
  return n.policy === "Senior pets"
    ? { title: "One quick OK for " + n.name, intro: n.name + " is now one of our seniors. Here's how we care for senior pets, and one thing we'd like you to know.",
        card: n.name + " is now one of our seniors. Here's how we care for senior pets, and one thing we'd like you to know.", go: "OK, CONTINUE" }
    : { title: "One quick OK before " + n.name + "'s visit", intro: "",
        card: n.name + "'s coat may need some extra care this time. Please take a moment to read how we handle mats.", go: "I AGREE" };
}
function drawPetOks() {
  const box = document.getElementById("dash-petok");
  if (!box) return;
  const list = petOks || [];
  box.hidden = !list.length;
  box.replaceChildren(...list.map(function (n) {
    const w = petOkWords(n);
    const card = bookEl("div", "dash-card petok-card");
    card.append(bookEl("p", "petok-card-title", w.title), bookEl("p", "petok-card-text", w.card));
    const b = bookEl("button", "pill petok-card-go", "READ AND OK"); b.type = "button";
    b.addEventListener("click", function () { openPetOk(n); });
    card.append(b);
    return card;
  }));
}
let petOkThen = null;   // what to do after the pop-up closes (booking carries on)
function openPetOk(n, then) {
  const pop = document.getElementById("petok-pop");
  const w = petOkWords(n);
  petOkThen = then || null;
  pop.dataset.pet = n.pet; pop.dataset.policy = n.policy;
  document.getElementById("petok-title").textContent = w.title;
  const intro = document.getElementById("petok-intro");
  intro.textContent = w.intro; intro.hidden = !w.intro;
  const item = applyItem(n.policy);
  if (item) item.querySelectorAll("details").forEach((d) => { d.open = true; });
  // Senior pets: the heading line only, then the full wording (as approved in the mock-up), so it isn't said twice.
  const sum = item && n.policy === "Senior pets" ? item.querySelector(".policy-sum") : null;
  if (sum) sum.lastChild.textContent = String(sum.lastChild.textContent).replace(/\)\..*$/s, ").");
  document.getElementById("petok-policy").replaceChildren(...(item ? [item] : []));
  const sign = document.getElementById("petok-sign"); sign.checked = false;
  const who = (petOks && petOks.signName) || (returning.needs && returning.needs.name) || "";
  const t = document.getElementById("petok-sign-text");
  t.replaceChildren("I, ", bookEl("b", null, who), ", have read the " + n.policy + " policy for " + n.name + " and agree.");
  document.getElementById("petok-go").textContent = w.go;
  document.getElementById("petok-error").hidden = true;
  if (pop.showModal) { if (!pop.open) pop.showModal(); } else pop.setAttribute("open", "");
  pop.scrollTop = 0;
}
function closePetOk() {
  const pop = document.getElementById("petok-pop");
  if (pop.open) { if (pop.close) pop.close(); else pop.removeAttribute("open"); }
  const then = petOkThen; petOkThen = null;
  if (then) then();
}
document.getElementById("petok-later").addEventListener("click", function () { petOksLater = true; closePetOk(); });
document.getElementById("petok-pop").addEventListener("cancel", function (e) { e.preventDefault(); petOksLater = true; closePetOk(); });
document.getElementById("petok-go").addEventListener("click", async function () {
  const pop = document.getElementById("petok-pop");
  const err = document.getElementById("petok-error");
  err.hidden = true;
  if (!document.getElementById("petok-sign").checked) { err.textContent = "Please tick the box to agree."; err.hidden = false; return; }
  const button = this; button.disabled = true;
  try {
    const r = await callSystem("site_agree_pet_policy", { p: { code: LINK_CODE, pet: pop.dataset.pet, policy: pop.dataset.policy, agree: true,
      signedAs: (petOks && petOks.signName) || "" } }, 20000);
    if (!r || !r.ok) throw new Error((r && r.error) || "not saved");
    const name = petOks && petOks.signName;
    petOks = r.needs || []; petOks.signName = name;
    drawPetOks();
    closePetOk();
  } catch (e) {
    err.textContent = "Sorry, that didn't save. Please try again, or call us at (905) 960-2142."; err.hidden = false;
  } finally { button.disabled = false; }
});
// Booking: show any OK still needed first, one at a time. "Not now" goes straight on.
function petOksBeforeBooking(go) {
  if (petOks === null && !petOksLater) { loadPetOks().then(function () { if (petOks !== null) petOksBeforeBooking(go); }); return; }
  const next = !petOksLater && petOks && petOks[0];
  if (!next) return go();
  openPetOk(next, function () { petOksBeforeBooking(go); });
}

// 7-day fix-up (Ellice approved the wording and the three places, Dec 20): Policies, every visit summary, Home for 7 days.
const FIXUP_LINE = "Something not quite right? Let us know within 7 days and we'll fix it, no charge.";
// Show one screen and hide the rest.
function showPolicies() {
  const list = document.getElementById("policies-list");
  if (list.children.length) return;
  // Dec 21 (simpler policies): the short version, each full wording one tap away, like the forms.
  list.append(policyGroupsCopy(false));
  list.append(applyBox(false));
  list.append(bookEl("h3", "policies-title", "Arriving and pick-up"), arrivingBox());
  list.append(bookEl("h3", "policies-title", "After your visit"), bookEl("p", "text-block", FIXUP_LINE));
  document.getElementById("policies-version").textContent = "Current version: " + POLICY_VERSION;
}
/* How we work, and why (Ellice approved the wording Dec 19). The wording lives once, in #how-body on its own page.
   Buttons marked data-how open the same wording in a pop-up, so a client booking, cancelling or signing keeps their place. */
function openHow() {
  const pop = document.getElementById("how-pop");
  const body = document.getElementById("how-pop-body");
  if (!body.children.length) body.append.apply(body, Array.from(document.getElementById("how-body").cloneNode(true).children));
  if (pop.showModal) { if (!pop.open) pop.showModal(); } else goTo("screen-how");   // very old browsers: open the page instead
  pop.scrollTop = 0;
}
document.addEventListener("click", function (e) {
  const t = e.target.closest ? e.target.closest("[data-how], #how-pop-close") : null;
  if (!t) return;
  if (t.id === "how-pop-close") document.getElementById("how-pop").close(); else openHow();
});
// New clients see it once, just before they agree to the policies. A read only: nothing to tick.
function howOnceForNewClients() {
  try {
    if (localStorage.getItem("crzy4k9s-how-seen")) return;
    localStorage.setItem("crzy4k9s-how-seen", "1");
  } catch (e) { return; }   // no storage: don't pop up every time
  openHow();
}
function showScreen(id) {
  if (id === "screen-policies") showPolicies();
  if (id === "screen-consent") howOnceForNewClients();
  if (id === "screen-services") showServices();
  if (id === "screen-breed") document.getElementById("breed").dataset.combo = "breeds"; // cat or dog list chosen when opened
  if (id === "screen-estimate") showEstimate();
  if (id === "screen-pets") showPets();
  if (id === "screen-giftcards" && !giftCards.on) id = "screen-welcome";   // switched off (or not checked yet)
  if (id === "screen-care" && !careProgram.on) id = "screen-welcome";   // switched off (or not checked yet)
  if (id === "screen-care") showCare();
  if (id === "screen-giftcards") showGiftCards();
  if (id === "screen-giftcard") showGiftCard();
  if (id === "screen-addons" && !(addOns.on && addOns.ticket && returning)) id = "screen-returning";
  if (id === "screen-addons") showAddOns();
  if (id === "screen-shop" && !(shop.on && returning)) id = "screen-returning";
  if (id === "screen-shop") showShop();
  if (id === "screen-fund" && !fund.on) id = "screen-welcome";   // switched off (or not checked yet)
  if (id === "screen-fund") showFund();
  if (id === "screen-words" && !words.on) id = "screen-welcome";   // switched off (or not checked yet)
  if (id === "screen-words") { words.edit = null; words.commentOn = null; showWords(); }
  showPetTag(id);
  // "Have more than one pet?" only shows before the first pet is added.
  if (id === "screen-pet-type") {
    document.getElementById("more-pets-hint").hidden = pets.length > 0;
    document.getElementById("new-welcome").hidden = pets.length > 0;
  }
  // Where they are in the new-client questions, so the menu can bring them back.
  if (NEW_CLIENT_SCREENS.indexOf(id) !== -1) newClientAt = id === "screen-pet-type" ? null : id;
  if (id === "screen-consent") { fillSignName(); fillOffersBox(document.getElementById("offers-new")); drawNewApplies(); }
  if (id === "screen-cat11") {
    const nm = (document.getElementById("pet-name-input").value || "").trim();
    document.querySelector("#screen-cat11 h2").textContent = "IS " + (nm ? nm.toUpperCase() : "YOUR CAT") + " 11 OR OLDER?";
  }
  if (id === "screen-cancel" && !cancelling) id = "screen-returning"; // nothing picked to cancel
  const APP_SCREENS = ["screen-returning", "screen-request", "screen-book", "screen-profile", "screen-visits", "screen-feed"];
  // Setup comes first: welcome, policies, details (rabies first), preferences, before anything else on their link.
  if (id === "screen-cancel-all" && !returning) id = "screen-returning";
  if (returning && checkinNeeded() && (APP_SCREENS.indexOf(id) !== -1 || id === "screen-cancel" || id === "screen-cancel-all")) id = "screen-checkin";
  if (id === "screen-checkin" && !(returning && checkinNeeded())) id = "screen-returning";
  if (id === "screen-checkin") showCheckin();
  if (id === "screen-book" && !returning) id = "screen-returning";
  if (id === "screen-book") showBooking();
  else clearHouse();   // leaving booking ends a household booking in progress
  if ((id === "screen-profile" || id === "screen-visits") && !returning) id = "screen-returning";
  if (id === "screen-profile") showProfile();
  if (id === "screen-visits") showVisits();
  if (id === "screen-request" && !returning) id = "screen-returning"; // clients only (posts are open to everyone)
  if (id === "screen-feed" && !(history.state && history.state.post)) closePost();
  if (id === "screen-request") prepareRequest();
  if (id === "screen-returning") loadReturning();
  if (id === "screen-cancel") showCancel();
  if (id === "screen-cancel-all") showCancelAll();
  if (id === "screen-vet") {
    // The vet note explanation only shows if VET NOTE was picked.
    document.getElementById("vet-note-text").hidden = answers.rabies !== "VET NOTE";
  }

  document.querySelectorAll(".screen").forEach(function (screen) {
    screen.hidden = screen.id !== id;
  });
  markChosenAnswers();
  window.scrollTo(0, 0);

  // Logo bar at the top of every screen (welcome screen included).
  document.getElementById("brand-bar").hidden = false;
  // The welcome screen has its own "Find us" card and staff link, so the shared footer would repeat it.
  document.getElementById("site-footer").hidden = id === "screen-welcome";

  // Bottom buttons (Home, +, Learn): only for a returning client, on those 3 screens.
  const showTabs = Boolean(returning) && APP_SCREENS.indexOf(id) !== -1;
  document.getElementById("tabbar").hidden = !showTabs;
  document.body.classList.toggle("has-tabs", showTabs);
  document.querySelectorAll(".tab").forEach(function (tab) {
    tab.classList.toggle("active", tab.dataset.tab === id);
  });

  // My account tabs (plan 15, Dec 14): Home · Menu · BOOK · Pets · Skin School + "My details" (signed-in clients only).
  const ACCT = ["screen-returning", "screen-book", "screen-profile", "screen-visits", "screen-policies", "screen-how", "screen-services", "screen-feed"];
  const inAcct = Boolean(returning) && ACCT.indexOf(id) !== -1;
  document.getElementById("acct-tabs").hidden = !inAcct;
  document.getElementById("acct-me").hidden = !inAcct;
  // Signed-in clients use the tabs at the top instead of the old bottom bar.
  if (inAcct) { document.getElementById("tabbar").hidden = true; document.body.classList.remove("has-tabs"); }
  const pol = document.querySelector("#profile-form .profile-policies");
  if (pol) pol.hidden = profilePart !== "me";
  const svcLink = document.querySelector("#profile-form .profile-services");
  if (svcLink) svcLink.hidden = profilePart !== "me";
  document.body.classList.toggle("acct-mode", inAcct);
  document.querySelectorAll("#acct-tabs button, #acct-me").forEach(function (b) {
    const at = id === "screen-visits" ? "screen-returning" : id;  // Visit history opens from Home (no Visits tab)
    const on = b.dataset.acct === at && (!b.dataset.part || b.dataset.part === profilePart);
    b.classList.toggle("on", on);
    b.setAttribute("aria-current", on ? "page" : "false");
  });

  updatePublicNav(id);

  // Move focus to the screen's heading (helps screen readers).
  const heading = Array.prototype.find.call(document.querySelectorAll("#" + id + " h1, #" + id + " h2"),
    function (h) { return !h.closest("[hidden]:not(.screen)"); });
  if (heading) heading.focus();
}

/* ---------------- Menu for visitors who aren't signed in (Dec 14) ---------------- */
// Signed-in clients and staff have their own tabs, so none of this shows for them.
const NEW_CLIENT_SCREENS = ["screen-pet-type", "screen-pet-name", "screen-rabies", "screen-rabies-no", "screen-vet", "screen-breed",
  "screen-age", "screen-cat11", "screen-puppy", "screen-wants", "screen-weight", "screen-dogcoat", "screen-coat", "screen-history", "screen-temperament",
  "screen-preferences", "screen-estimate", "screen-pets", "screen-details", "screen-booking", "screen-callback-prefs", "screen-consent"];
let newClientAt = null;     // last new-client question seen
let linkNotFound = false;   // their personal link didn't match anyone

function isVisitor() { return !returning && (!LINK_CODE || linkNotFound); }
function updatePublicNav(id) {
  const visitor = isVisitor();
  const tabs = document.getElementById("site-tabs");
  tabs.hidden = !visitor || id === "screen-welcome";
  tabs.querySelectorAll("button").forEach(function (b) {
    const on = b.dataset.site === id;
    b.classList.toggle("on", on);
    b.setAttribute("aria-current", on ? "page" : "false");
  });
  document.getElementById("public-doors").hidden =
    !visitor || ["screen-about", "screen-services", "screen-feed", "screen-policies", "screen-how", "screen-callback"].indexOf(id) === -1;
  document.getElementById("public-new").textContent = newClientAt ? "CONTINUE MY PET'S QUESTIONS" : "I'M NEW HERE";
}
document.getElementById("public-new").addEventListener("click", function () {
  goTo(newClientAt || "screen-pet-type");
});
document.getElementById("site-tabs").addEventListener("click", function (event) {
  const b = event.target.closest("button[data-site]");
  if (!b) return;
  const to = b.dataset.site;
  if (to === "screen-welcome") { depth = 0; location.hash = to; return; }
  if (to === "screen-feed" && currentScreenId() === to) { backToAllPosts(); return; }
  if (to !== currentScreenId()) goTo(to);
});
// The logo goes home: the welcome screen for visitors, their own Home once signed in.
document.getElementById("brand-home").addEventListener("click", function (event) {
  event.preventDefault();
  if (isVisitor()) { depth = 0; location.hash = "screen-welcome"; return; }
  const home = "screen-returning";
  if (home !== currentScreenId()) goTo(home);
});
// Back to the list of posts, staying in Skin and Coat School (the School tab tapped while reading).
// A post opened from another screen has no list behind it, so it just closes in place.
function backToAllPosts() {
  if (!reading()) return;
  if (history.state && history.state.post && !history.state.outside) { history.back(); return; }
  closePost();
  if (history.state && history.state.outside) history.replaceState(null, "", location.href);
}

// Highlight any answer the client already picked.
function markChosenAnswers() {
  document.querySelectorAll("[data-answer]").forEach(function (button) {
    const picked = answers[button.dataset.answer] === button.dataset.value;
    button.setAttribute("aria-pressed", picked ? "true" : "false");
  });
}

// Account tabs switch in place (Back still leaves the account).
function acctTab(event) {
  const b = event.target.closest("button[data-acct]");
  if (!b) return;
  if (b.dataset.part) profilePart = b.dataset.part;
  if (b.dataset.acct === "screen-book") { book.move = null; book.vip = null; book.touchUp = null; }
  if (b.dataset.acct === "screen-feed" && reading()) { backToAllPosts(); return; }
  if (location.hash === "#" + b.dataset.acct) showScreen(b.dataset.acct);  // My details ↔ Pets on the same screen
  else location.replace("#" + b.dataset.acct);
}
document.getElementById("acct-tabs").addEventListener("click", acctTab);
document.getElementById("acct-me").addEventListener("click", acctTab);

// One click handler for every button on the page.
document.addEventListener("click", function (event) {
  const button = event.target.closest("button");
  if (!button) return;

  // Remember the answer, if this button is an answer.
  // data-consult / data-warn / data-free / data-price feed the estimate.
  if (button.dataset.answer) {
    const key = button.dataset.answer;
    answers[key] = button.dataset.value;
    answers[key + "Consult"] = button.hasAttribute("data-consult");
    answers[key + "Warn"] = button.hasAttribute("data-warn");
    answers[key + "Free"] = button.hasAttribute("data-free");
    answers[key + "Program"] = button.hasAttribute("data-program");   // 6 - 8 months: puppy/kitten program
    // Cat or dog: switches the cat/dog track (see "Cat / dog tracks" in style.css).
    if (key === "petType") document.body.dataset.track = button.dataset.value.toLowerCase();
    // Pre-tick the matching service type on the "What I'm hoping for" screen.
    if (key === "wants") {
      const map = { "FULL SERVICE": "Full service", "MONTHLY MAINTENANCE": "Monthly maintenance", "NAILS ONLY": "A la carte" };
      document.querySelectorAll('#preferences-form input[name="service"]').forEach(function (box) {
        box.checked = box.value === map[button.dataset.value];
      });
    }
  }



  // Bottom buttons: switch between Home, + and Learn.
  if (button.dataset.tab) {
    goTo(button.dataset.tab);
    return;
  }

  // Back button: go back one screen, or to the welcome screen.
  if (button.hasAttribute("data-back")) {
    if (depth > 0) {
      depth--;
      history.back();
    } else {
      location.hash = "screen-welcome";
    }
    return;
  }

  // MOVE: booking opens on that appointment's times.
  if (button.dataset.move) {
    book.move = { ticket: button.dataset.move, loaded: null };
    goTo("screen-book");
    return;
  }

  // A "CANCEL VISIT" button remembers which appointment it belongs to.
  if (button.dataset.ticket) {
    cancelling = returning.appointments.filter(function (a) {
      return a.ticket === button.dataset.ticket;
    })[0];
  }

  // A link to a post by its exact title (About us): opens that post.
  if (button.dataset.post) {
    openPostByTitle(button.dataset.post);
    return;
  }

  // Go to the next screen, if this button leads somewhere.
  if (button.dataset.go) goTo(button.dataset.go);
  // "We don't have your email?": open the no-email help on the sign-in screen.
  if (button.hasAttribute("data-open-help")) {
    const help = document.querySelector(".signin-help");
    if (help) { help.open = true; setTimeout(function () { help.scrollIntoView({ block: "start" }); }, 50); }
  }
});

// When the # changes (our buttons or the phone's back button), show that screen.
if (/[?&]embed=1/.test(location.search)) document.body.classList.add("embed");
window.addEventListener("hashchange", function () {
  showScreen(currentScreenId());
});

/* ---------------- Lists and tick-box choices ---------------- */

// ---------- Searchable menus (vet clinic, breed) ----------
// Tapping the box opens the whole list; typing narrows it ("shih poo" finds "Shihpoo").
// Clients can always type something that isn't listed.
function comboItems(input) {
  if (input.dataset.combo === "vets") return VET_CLINICS;
  // Boxes made for one pet (check-in, add a pet) say which list with data-species.
  if (input.dataset.species) return input.dataset.species === "cat" ? CAT_BREEDS : DOG_BREEDS;
  return answers.petType === "CAT" ? CAT_BREEDS : DOG_BREEDS;
}
function squash(text) { return String(text).toLowerCase().replace(/[^a-z0-9]/g, ""); }

function setUpCombos() {
  // Safe to call again after adding new boxes: each box is only set up once.
  document.querySelectorAll("[data-combo]:not([data-combo-ready])").forEach(function (input) {
    input.dataset.comboReady = "1";
    const box = input.closest(".combo");
    const list = document.createElement("ul");
    list.className = "combo-list";
    list.setAttribute("role", "listbox");
    list.hidden = true;
    box.appendChild(list);
    input.setAttribute("role", "combobox");
    input.setAttribute("aria-expanded", "false");

    function render() {
      const typed = squash(input.value);
      const items = comboItems(input).filter(function (item) {
        return !typed || squash(item).indexOf(typed) !== -1;
      });
      list.innerHTML = "";
      items.forEach(function (item) {
        const li = document.createElement("li");
        li.setAttribute("role", "option");
        li.textContent = item;
        // mousedown (not click) so it fires before the box loses focus
        li.addEventListener("mousedown", function (e) {
          e.preventDefault();
          input.value = item;
          input.dispatchEvent(new Event("change", { bubbles: true })); // so remembered answers update
          close();
        });
        list.appendChild(li);
      });
      list.hidden = items.length === 0;
      input.setAttribute("aria-expanded", list.hidden ? "false" : "true");
    }
    function close() {
      list.hidden = true;
      input.setAttribute("aria-expanded", "false");
    }
    input.addEventListener("focus", render);
    input.addEventListener("input", render);
    input.addEventListener("blur", function () { setTimeout(close, 150); });
    input.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
  });
}

// Builds the day and time choices wherever the page has data-chips.
// data-type="radio" = pick exactly one (required). Otherwise = tick any.
// data-flexible adds a FLEXIBLE choice at the end.
function buildChips() {
  document.querySelectorAll("[data-chips]").forEach(function (box) {
    let items = box.dataset.chips === "days" ? DAYS : TIME_FRAMES;
    if (box.hasAttribute("data-flexible")) items = items.concat(["FLEXIBLE"]);
    const isRadio = box.dataset.type === "radio";
    items.forEach(function (item) {
      const label = document.createElement("label");
      label.className = "chip";
      const input = document.createElement("input");
      input.type = isRadio ? "radio" : "checkbox";
      input.required = isRadio;
      input.name = box.dataset.name;
      input.value = item;
      const text = document.createElement("span");
      text.textContent = item;
      label.appendChild(input);
      label.appendChild(text);
      box.appendChild(label);
    });
  });
}

// All ticked values for one group, as a list.
function ticked(form, name) {
  return Array.from(form.querySelectorAll('input[name="' + name + '"]:checked'))
    .map(function (input) { return input.value; });
}

// The one picked value for a radio group.
function picked(form, name) {
  const input = form.querySelector('input[name="' + name + '"]:checked');
  return input ? input.value : "";
}

// Groups marked data-required need at least one tick.
// This tells the browser to stop the form and show the message if not.
function checkRequiredGroups(form) {
  form.querySelectorAll(".chips[data-required]").forEach(function (box) {
    const first = box.querySelector("input");
    const ok = ticked(form, box.dataset.name).length > 0;
    first.setCustomValidity(ok ? "" : PICK_ONE_MESSAGE);
  });
}

// Something can't be both "works" and "does not work":
// ticking one side unticks the same choice on the other side.
document.addEventListener("change", function (event) {
  const input = event.target;
  const box = input.closest("[data-chips]");
  if (box && input.checked && box.dataset.opposite) {
    box.dataset.opposite.split(" ").forEach(function (name) {
      const other = input.form.querySelector(
        'input[name="' + name + '"][value="' + input.value + '"]'
      );
      if (other) other.checked = false;
    });
  }
  // FLEXIBLE can't be ticked together with specific days or times.
  if (box && input.checked && box.hasAttribute("data-flexible")) {
    box.querySelectorAll("input").forEach(function (other) {
      const oneIsFlexible = input.value === "FLEXIBLE" || other.value === "FLEXIBLE";
      if (other !== input && oneIsFlexible) other.checked = false;
    });
  }
  // "Other" service: show its text box only when ticked, and require it then.
  const otherId = input.id === "service-other" ? "service-other-text" : input.dataset.otherText;
  if (otherId) {
    const otherText = document.getElementById(otherId);
    otherText.hidden = !input.checked;
    otherText.required = input.checked;
  }
  if (input.form) syncDifferentDays(input.form);
  if (input.form) checkRequiredGroups(input.form);
});

// After a form is cleared, un-grey every day again.
document.addEventListener("reset", function (event) {
  setTimeout(function () { syncDifferentDays(event.target); }, 0);
});

// 1st and 2nd choice must be 2 different days (times can be the same):
// the day picked in one choice is greyed out in the other.
function syncDifferentDays(form) {
  form.querySelectorAll("[data-different]").forEach(function (box) {
    const otherPick = form.querySelector('input[name="' + box.dataset.different + '"]:checked');
    box.querySelectorAll("input").forEach(function (input) {
      const same = Boolean(otherPick) && input.value === otherPick.value;
      input.disabled = same;
      if (same) input.checked = false;
    });
  });
}

/* ---------------- Phone numbers ---------------- */

// A real North American number: 10 digits (a leading 1 is fine),
// and the area code and exchange can't start with 0 or 1.
function isValidPhone(text) {
  let digits = text.replace(/\D/g, "");
  if (digits.length === 11 && digits[0] === "1") digits = digits.slice(1);
  return /^[2-9]\d{2}[2-9]\d{6}$/.test(digits);
}

// Checks every box marked data-phone as the client types.
// The browser won't let the form continue until the number is valid.
document.addEventListener("input", function (event) {
  const input = event.target;
  if (!input.hasAttribute("data-phone")) return;
  const ok = input.value.trim() === "" || isValidPhone(input.value);
  input.setCustomValidity(ok ? "" : PHONE_MESSAGE);
});

/* ---------------- Question forms (vet, breed, preferences, details, booking, call-back) ---------------- */

// Each of these forms just goes to its next screen; the browser checks required boxes first.
["pet-name-form", "vet-form", "breed-form", "preferences-form", "details-form", "booking-form", "callback-prefs-form"]
  .forEach(function (id) {
    const form = document.getElementById(id);
    form.addEventListener("submit", function (event) {
      event.preventDefault();
      checkAddresses(form);
      const alt = form.querySelector("#d-alt"), mine = form.querySelector("#d-phone");
      if (alt && mine) alt.setCustomValidity(samePhone(alt.value, mine.value) ? SAME_PHONE_MESSAGE : "");
      if (!form.reportValidity()) return;
      goTo(form.dataset.next);
    });
  });

/* ---------------- Estimate and recommendation ---------------- */

// Reasons a consult is needed before full service (these go to your sheet, not the client).
const CONSULT_REASONS = {
  age: "over 13 yrs",
  weight: "over 60 lb",
  history: "groomed over 12 weeks ago or never",
  temperament: "very anxious or has snapped",
};

// Works out what to recommend from the answers.
function recommend() {
  if (answers.ageFree) return { kind: "free", reasons: [] };
  if (answers.ageProgram) return { kind: "program", reasons: answers.temperamentConsult ? [CONSULT_REASONS.temperament] : [] };
  const reasons = Object.keys(CONSULT_REASONS).filter(function (key) {
    return answers[key + "Consult"];
  }).map(function (key) { return CONSULT_REASONS[key]; });
  return { kind: reasons.length ? "consult" : "ok", reasons: reasons };
}

// ONE price list (paste-in 106): the live service menu, the same prices booking and staff use. Never typed into the page.
let priceList = null;
async function loadPriceList() {
  if (priceList) return priceList;
  try { const r = await callSystem("site_price_list", {}, 15000); if (Array.isArray(r)) priceList = r; } catch (e) { /* shown as "we'll confirm" */ }
  return priceList;
}
const money = (n) => "$" + (Number(n) % 1 === 0 ? String(Number(n)) : Number(n).toFixed(2));   // $25, $109.99
function menuItem(name) { return (priceList || []).find((s) => s.name === name) || null; }
// A dog's groom from the menu: its coat, and the smallest weight band that fits ("50 TO 60" = the over-50 price).
function dogGroom(coat, weightValue) {
  const lbs = Number(((weightValue || "").match(/\d+/) || [])[0]);
  if (!priceList || !coat || !lbs || /OVER/i.test(weightValue || "")) return null;
  return priceList.filter((s) => s.category === "groom" && s.species === "dog" && s.coat === coat
                              && (s.maxLbs == null || Number(s.maxLbs) >= lbs))
                  .sort((a, b) => (a.maxLbs == null) - (b.maxLbs == null) || Number(a.maxLbs) - Number(b.maxLbs))[0] || null;
}
// A cat's groom from the menu (107): coat and weight (UP TO 15 LBS / OVER 15 LBS; no weight = the starting price).
function catGroom(coatValue, weightValue) {
  const key = { "SHORT HAIR": "short_hair", "LONG HAIR": "long_hair", HAIRLESS: "hairless" }[coatValue];
  const big = /OVER/i.test(weightValue || "");
  return (priceList || []).filter((s) => s.category === "groom" && s.species === "cat" && s.coat === key
                                        && (big ? s.maxLbs == null : true))
                          .sort((a, b) => (a.maxLbs == null) - (b.maxLbs == null) || Number(a.maxLbs) - Number(b.maxLbs))[0] || null;
}
function programItem() { return menuItem("Puppies & Kittens 2, up to 8 months"); }
function fillMenuPrices() {
  document.querySelectorAll("[data-price-of]").forEach(function (el) {
    const item = menuItem(el.dataset.priceOf);
    el.textContent = item ? money(item.price) : "(ask us)";
  });
  // 107: the regular (à la carte) price of a monthly service, from the same menu.
  document.querySelectorAll("[data-alacarte-of]").forEach(function (el) {
    const item = menuItem(el.dataset.alacarteOf);
    el.textContent = item ? money(item.alacarte != null ? item.alacarte : item.price) : "(ask us)";
  });
}

/* ---------------- Services and prices (Dec 14): read from the live menu ---------------- */
let servicesPet = "dog";
// Dec 20: menu wording for the skin therapy and hydro ozone lines (her wording rules: no medical claims).
const THERAPY_ABOUT = {
  "Skin Therapy Bath": "A treatment bath for dry, itchy or irritated skin, in place of the regular bath: professional therapy products chosen for your dog's skin and left on to work, finished with triple oil, mineral mist and a soothing gel where the skin needs them.",
  "Skin Therapy Bath + Hydro Ozone": "Everything in the skin therapy bath, plus a warm hydro ozone soak (like a jacuzzi) for skin and stiff, sore joints.",
  "Hydro Ozone Soak": "A warm hydro ozone soak after the regular bath, for healthy skin and coats.",
  "Skin Therapy Visit (no haircut)": "For weeks when your dog comes in for skin therapy only, between their regular grooms: skin check, the skin therapy bath with a hydro ozone soak, mineral mist and gel where needed, dry, gentle comb and ears. No haircut.",
}
const SERVICE_ABOUT = {
  "Brushing / Combing": "Brushing and combing to lift loose undercoat and keep tangles from forming. No bath, no haircut.",
  "Feline Combing and Deshedding": "Thorough combing and deshedding to remove loose undercoat, which helps prevent matting and hairballs. No bath.",
  "Small Area Matting Removal": "One small area. Matting pulls on the skin and holds moisture against it, so if there's more than one small area, full service is the more appropriate choice.",
  "Feline Small Area Matting Removal": "One small area. Matting pulls on the skin and holds moisture against it, so if there's more than one small area, full service is the more appropriate choice.",
  "Ear Cleaning": "A gentle cleaning of the outer ear. Ears vary greatly, so the price does too: from a quick wipe up to $30, depending on ear condition. If we notice redness, odour or discharge, we'll let you know so you can check with your vet.",
  "Eye Cleaning": "A gentle clean around the eyes to remove discharge and debris, plus eye lubrication.",
  "Eye and Ear Care": "Eye cleaning and ear cleaning together.",
  "Eye Trim": "We trim only the hair directly in front of the eyes, so your pet can see comfortably. Not a face trim.",
  "Impawfect Paw Tidy": "We trim the long hair around and on top of the paws for a neater look. Without a bath, the hair still holds dirt and oil and doesn't sit as evenly, so the finish is tidy but not as polished as after a full service. That's the \"impawfect\". No nail trim.",
  "Sanitary Trim": "A hygiene trim of the hair around the rear and underside, to keep the area comfortable and easier to keep clean.",
  "Nail Grinding": "Dogs only. Our nail trims are often praised for not leaving rough edges, but if perfectly smooth is your goal, grinding finishes them off.",
  "Triple Oil Application": "Iv San Bernard triple oil, applied to the affected area(s) of the skin to help restore its balance.",
  "Spa Upgrade": "Premium shampoo and conditioner, leave-in extras, finishing sprays and other extra products chosen for your pet's coat and its individual needs, a nose and paw balm application, a matching scent and breath spray.",
  "Breath Spray": "A spritz of breath spray, by request.",
  "Nose and Paw Balm Application": "A balm applied to the nose and paw pads. Already part of Spa Upgrade.",
  "Fancy Accessory": "A bow, a bandana or something fancy to go home in.",
  "Extra Deshedding": "Further undercoat removal beyond what a full service includes, for heavy or seasonal coats. With a bath or groom only. Please ask first, so we can make sure your visit has room for it.",
};
// Skin and Coat School posts that explain a menu line (menu name -> [post title, button words]).
// The button sits right under the line it explains, on the menu, the add-on screen and the shop.
const SERVICE_POST = {
  "Triple Oil Application": ["Triple oil, a.k.a. \"Liquid gold\"", "About triple oil"],
  "Triple Oil, 1 oz (take home)": ["Triple oil, a.k.a. \"Liquid gold\"", "About triple oil"],
};
// A button that opens a Skin and Coat School post; null if the post doesn't exist yet (stays hidden).
function postLink(link) {
  if (!link || !postExists(link[0])) return null;
  const go = bookEl("button", "acct-link", link[1]);
  go.type = "button";
  go.addEventListener("click", function () { openPostByTitle(link[0]); });
  return go;
}
function serviceRow(name, price, about, link) {
  const row = bookEl("div", "svc-row");
  const head = bookEl("div", "svc-head");
  head.append(bookEl("span", "svc-name", name), bookEl("span", "svc-price", price));
  row.append(head);
  if (about) row.append(bookEl("p", "svc-about", about));
  // link is one [post title, button words], or a list of them.
  (link && Array.isArray(link[0]) ? link : [link]).forEach(function (l) {
    const go = postLink(l);
    if (go) row.append(go);
  });
  return row;
}
// intro is one paragraph, or a list of paragraphs. links: [paragraph number, post title, button words];
// each button sits right under the paragraph it explains.
function serviceSection(title, intro, rows, links) {
  if (!rows.length) return null;
  const box = bookEl("section", "svc-section");
  box.append(bookEl("h3", null, title));
  [].concat(intro || []).forEach(function (text, i) {
    box.append(bookEl("p", "svc-about", text));
    (links || []).filter(function (l) { return l[0] === i; }).forEach(function (l) {
      const go = postLink([l[1], l[2]]);
      if (go) box.append(go);
    });
  });
  rows.forEach(function (r) { box.append(r); });
  return box;
}
async function showServices() {
  const list = document.getElementById("services-list");
  document.querySelectorAll("#services-pets button").forEach(function (b) { b.setAttribute("aria-pressed", b.dataset.pet === servicesPet ? "true" : "false"); });
  document.getElementById("services-book").hidden = !returning;
  if (!priceList) list.replaceChildren(bookEl("p", "status", "Loading…"));
  await loadPriceList();
  if (!priceList) { list.replaceChildren(bookEl("p", "status", "We couldn't load prices just now. Please try again, or text us.")); return; }
  const kind = servicesPet, cat = kind === "cat";
  const mine = priceList.filter(function (s) { return s.species === kind || s.species === "any"; });
  const from = function (n) { return "starting at " + money(n); };
  const lowest = function (rows) { return Math.min.apply(null, rows.map(function (s) { return Number(s.price); })); };
  const coats = cat ? [["short_hair", "Short hair"], ["long_hair", "Long hair"], ["hairless", "Hairless"]]
                    : [["short", "Short & smooth coat"], ["shedding", "Thick, shedding coat"], ["full", "Coat that gets haircuts"], ["curly_dense", "Curly or wavy coat"]];
  const full = coats.map(function (c) {
    const rows = mine.filter(function (s) { return s.category === "groom" && s.coat === c[0]; });
    return rows.length ? serviceRow(c[1], from(lowest(rows))) : null;
  }).filter(Boolean);
  const bath = mine.filter(function (s) { return s.category === "bath_tidy"; });
  const monthlyName = function (n) {
    return /large cat/i.test(n) ? "Cats over 15 lb" : /^Feline/.test(n) ? "Cats up to 15 lb" : /over 40/i.test(n) ? "Dogs over 40 lb" : "Dogs up to 40 lb";
  };
  const monthly = mine.filter(function (s) { return s.family === "ebb"; }).map(function (s) {
    return serviceRow(monthlyName(s.name), from(s.alacarte != null ? s.alacarte : s.price), "On an annual schedule: " + from(s.price));
  });
  const nails = [];
  const single = mine.find(function (s) { return s.name === "Nail Trim, single"; });
  const four = mine.find(function (s) { return s.name === "Monthly Nail Trim Program"; });
  if (single) nails.push(serviceRow("Nail trim", from(single.price),
    "Shorter nails are more comfortable, and regular trims keep them that way." + (cat ? "" : " Includes a pad shave.")
    + (four ? " Monthly Nail Trim Program, every 4 weeks on an annual schedule: " + from(four.price) + "." : "")));
  const some = mine.find(function (s) { return s.family === "then_some"; });
  if (some) nails.push(serviceRow("Nail Trim +", from(some.alacarte != null ? some.alacarte : some.price),
    "Nails, eyes and ears. On an annual schedule: " + from(some.price) + "."));
  // SH-25 Touch-Up Visit: flat price, so no "starting at".
  const touch = mine.find(function (s) { return /^Touch-Up Visit/.test(s.name); });
  if (touch) nails.push(serviceRow("Touch-Up Visit", money(touch.price) + " plus HST",
    "Nail trim and eye and ear cleaning between grooms, at a reduced price" + (some ? " (normally " + from(some.alacarte != null ? some.alacarte : some.price) + ")" : "")
    + ", and complimentary for VIPs. For pets on a full-service annual schedule: one per grooming cycle. Extras such as " + (cat ? "combing and deshedding" : "brushing and combing") + " are charged at their regular price."));
  const rowOf = function (s) { return serviceRow(s.name.replace(/^Feline /, "").replace(" (take home)", ""), from(s.price), SERVICE_ABOUT[s.name], SERVICE_POST[s.name]); };
  const singles = mine.filter(function (s) { return s.category === "add_on" && !s.addOn && !s.section; }).map(rowOf);
  const addOns = mine.filter(function (s) { return s.addOn && !s.section; }).map(rowOf);
  // Dec 20: skin therapy and hydro ozone (dogs, staff-booked, three weight bands per line).
  const therapy = [];
  mine.filter(function (s) { return s.section === "therapy" && s.name !== "Take-Home Skin Kit"; }).forEach(function (s) {
    const line = s.name.replace(/, (up to|over) \d+ lb$/, "");
    let t = therapy.find(function (x) { return x.line === line; });
    if (!t) { t = { line: line, bands: [] }; therapy.push(t); }
    t.bands.push(s);
  });
  const therapyRows = therapy.map(function (t) {
    const bands = t.bands.map(function (s) { return (s.maxLbs ? "up to " + s.maxLbs + " lb " : "over 50 lb ") + money(s.price); }).join(" · ");
    const about = (THERAPY_ABOUT[t.line] || "") + " " + bands.charAt(0).toUpperCase() + bands.slice(1) + ".";
    return serviceRow(t.line, from(lowest(t.bands)), about.trim());
  });
  const kit = mine.find(function (s) { return s.section === "therapy" && s.name === "Take-Home Skin Kit"; });
  const oil = menuItem("Triple Oil, 1 oz (take home)"), spray = menuItem("Hydration Spray (take home)");
  if (kit) therapyRows.push(serviceRow("Take-home skin kit", money(kit.price) + " plus HST",
    "Triple oil (1 oz) and hydration spray to use at home between visits, at a bundle price with any skin therapy or hydro ozone"
    + (oil && spray ? " (both bought separately: " + money(Number(oil.price) + Number(spray.price)) + ")" : "") + ". See how to use each one below.",
    [["Triple oil, a.k.a. \"Liquid gold\"", "How to use triple oil"], ["Hydration spray", "How to use hydration spray"]]));
  const young = mine.filter(function (s) { return s.category === "program"; }).map(function (s) {
    return /5 months/.test(s.name)
      ? serviceRow("Up to 5 months", Number(s.price) ? from(s.price) : "Complimentary",
          "Once your " + (cat ? "kitten" : "puppy") + " has had their first set of vaccines (all we need is your vet clinic and that confirmation): a meet & greet, nail trim, eye and ear cleaning, whatever " + (cat ? "combing" : "brushing and combing") + " their coat needs, eye tidy, sanitary trim, and more. A gentle, positive first visit to build on.")
      : serviceRow("Up to 8 months", Number(s.price) ? from(s.price) : "Complimentary",
          "Monthly Everything but the bath, every 4 weeks: nail trim, eye and ear cleaning, " + (cat ? "thorough combing and deshedding" : "brushing and combing") + ", plus eye lubrication, eye trim, sanitary trim, paw tidy and small area matting removal when needed. Regular, positive visits while their coat and confidence grow.");
  });
  const consults = mine.filter(function (s) { return s.category === "consult"; }).map(function (s) {
    return Number(s.price) ? serviceRow("Skin and coat consultation", money(s.price), "About 45 minutes: skin and coat assessment, your goals, a written care plan and estimate.")
                           : serviceRow("Meet & greet", "Complimentary", "A quick hello, up to 15 minutes.");
  });
  const takeHome = mine.filter(function (s) { return s.category === "retail"; }).map(function (s) {
    const n = s.name.replace(" (take home)", "");
    return serviceRow(n, n === "Hydration Spray" ? from(s.price) : money(s.price), null, SERVICE_POST[s.name]);
  });
  list.replaceChildren.apply(list, [
    serviceSection(cat ? "The Whole Cat and Caboodle · Full service" : "The Whole K9 Yards · Full service", cat
      ? ["Everything in one visit. We assess your cat's skin and coat and hand select the right products for their needs. A warm, gentle dry, nail trim, thorough combing and deshedding to remove undercoat and dead hair (which helps prevent matting and hairballs), eye and ear cleaning, a finishing coat oil, a spritz (or scent free) and a bandana. We never trim the tertiary hairs on the legs and feet: like whiskers, they help with senses and balance. We don't express anal glands or brush teeth, as part of a visit or as an add-on.",
        "Full service grooming is pre-booked every 2, 3, 4, 5 or 6 weeks. Not for you? We also offer single services and monthly care."]
      : ["Everything in one visit. We assess your dog's skin and coat and hand select the right products for their needs. Then a thorough dry (with a happy hoodie and cotton-ball ear plugs to soften the noise), nail trim and pad shave, the coat work their coat type needs (a thorough deshed, a haircut, or a brush and tidy), eye and ear cleaning, a finishing coat oil, a spritz (scent free on request) and a bandana. We don't express anal glands or brush teeth, as part of a visit or as an add-on.",
        "Full service grooming is pre-booked every 2, 3, 4, 5 or 6 weeks. Not for you? We also offer single services and monthly care."], full,
      [[0, "To do no harm, [[I|we|I]] refuse to...", "Why we don't express anal glands or brush teeth"]]),
    serviceSection("Bath and tidy", "Everything in a full service except the body haircut.", bath.length ? [serviceRow("Dogs", from(lowest(bath)))] : []),
    serviceSection("Everything but the bath", "The essentials, with no bath and no haircut: nail trim, eye and ear cleaning, " + (cat ? "thorough combing and deshedding" : "brushing and combing") + ", plus eye lubrication, eye trim, sanitary trim, paw tidy and small area matting removal when needed."
      + (cat ? "" : " Sometimes a dry shampoo.") + " Regular visits put expert eyes on your pet's skin and coat between grooms, so changes get noticed early. Pets with higher skin or coat needs may need more than this, but it can support their routine.", monthly),
    serviceSection("Nails", null, nails),
    serviceSection("Single services", "Booked on their own. Sign in to book online, or text us.", singles),
    serviceSection("Add-ons", "Added to a visit. Just ask us.", addOns),
    serviceSection("Skin therapy and hydro ozone", "For dogs on a regular grooming schedule with us. Priced by weight. Ask us, and we'll add it to your dog's visit.", therapyRows,
      [[0, "Hydro ozone and skin therapy: helping skin restore itself", "How skin therapy and hydro ozone work"]]),
    serviceSection("Puppies & Kittens 2", "A gentle, happy introduction to grooming.", young,
      [[0, "Puppies & Kittens 2: why we start early", "Why we start early, and how to prepare"]]),
    serviceSection("Consultations", null, consults),
    serviceSection("Take home", null, takeHome),
  ].filter(Boolean));
}
document.getElementById("services-pets").addEventListener("click", function (event) {
  const b = event.target.closest("button[data-pet]");
  if (!b) return;
  servicesPet = b.dataset.pet;
  showServices();
});

// Shows only the parts of the estimate screen that apply.
async function showEstimate() {
  await loadPriceList();
  fillMenuPrices();
  const result = recommend();
  const isDog = answers.petType === "DOG";
  const services = ticked(document.getElementById("preferences-form"), "service");
  const wants = function (name) { return services.indexOf(name) !== -1; };

  function show(id, yes) { document.getElementById(id).hidden = !yes; }
  const youngster = result.kind === "free" || result.kind === "program";

  show("est-free", result.kind === "free");
  const program = programItem();
  document.getElementById("est-program").textContent = "Puppies & Kittens 2 (6 to 8 months): "
    + (program ? "starting at " + money(program.price) + " plus HST" : "just ask us for the current estimate") + ". A gentle, happy introduction to grooming.";
  show("est-program", result.kind === "program");
  show("est-fearful", answers.temperamentConsult);

  // Full service section: for "Full service" or "Other" (not for puppies and kittens).
  show("est-full", !youngster && (wants("Full service") || wants("Other")));
  show("est-consult", result.kind === "consult");
  const dog = isDog ? dogGroom(answers.coat, answers.weight) : null;
  document.getElementById("est-dog").textContent = dog
    ? "Starting at " + money(dog.price) + " plus HST (" + dog.name + ")"
    : (document.getElementById("pet-name-input").value.trim() || "Your dog") + "'s estimate depends on their coat and size. Text us and we'll build it with you.";
  show("est-dog", isDog && !answers.weightConsult);
  const cat = !isDog ? catGroom(answers.coat, answers.weight) : null;
  document.getElementById("est-cat").textContent = cat
    ? "Starting at " + money(cat.price) + " plus HST (" + cat.name + ")" : "Your cat's estimate depends on their coat and size. Text us and we'll build it with you.";
  show("est-cat", !isDog);
  show("est-warn", answers.historyWarn && !youngster);

  show("est-monthly", wants("Monthly maintenance"));
  document.querySelectorAll("#est-monthly [data-only]").forEach((li) => { li.hidden = li.dataset.only !== (isDog ? "dog" : "cat"); });
  show("est-alacarte", wants("A la carte"));
  // À la carte: the single services and add-ons on the menu for this pet (one price list).
  const kind = isDog ? "dog" : "cat";
  const alc = document.getElementById("est-alacarte-list"); alc.replaceChildren();
  // 107: the regular price for monthly services (à la carte), "starting at" for everything.
  (priceList || []).filter((s) => ((s.category === "add_on" && !s.addOn && !s.section) || s.name === "Nail Trim, single" || s.name === "Nail Trim + (nails, eyes, ears)")
                                  && (s.species === "any" || s.species === kind))
    .forEach(function (s) { const li = document.createElement("li"); li.textContent = s.name + ": starting at " + money(s.alacarte != null ? s.alacarte : s.price) + " plus HST"; alc.append(li); });
  if (!alc.children.length) { const li = document.createElement("li"); li.textContent = "Ask us for prices"; alc.append(li); }
  // Cats are priced by weight from the menu now (107), so no separate "large cats may cost more" note.
  // Must tick: price may be higher (whenever a higher-price note shows).
  setAck("ack-price", answers.historyWarn && !youngster);
  // Must switch on: anything other than "Relaxed and comfortable being handled".
  setAck("ack-temp", answers.temperament !== "Relaxed and comfortable being handled");

  // When a consult is REQUIRED, say so (instead of "a free consultation is available").
  const needsConsult = result.kind === "consult";
  document.getElementById("est-consult-note").textContent = needsConsult
    ? "We recommend starting with a complimentary meet & greet (up to 15 minutes), so we can give you a more accurate price."
    : "Book a complimentary meet & greet (up to 15 minutes) for a more accurate price estimate for your pet.";
  document.getElementById("ack-price-text").textContent = needsConsult
    ? "I understand my pet's price may be higher than this estimate, and that a complimentary meet & greet is available before booking."
    : "I understand my pet's price may be higher than this estimate, and that a complimentary meet & greet is available for a more accurate estimate before booking.";
}

// One line for your sheet describing the recommendation.
function recommendationText() {
  const result = recommend();
  let text;
  if (result.kind === "free") text = "COMPLIMENTARY PUPPIES & KITTENS 2";
  else if (result.kind === "program") text = "PUPPIES & KITTENS 2 (6-8 months)" + (programItem() ? " est. " + money(programItem().price) : "");
  else if (result.kind === "consult") text = "CONSULT BEFORE FULL SERVICE (" + result.reasons.join("; ") + ")";
  else text = "FULL SERVICE OK" + (answers.historyWarn ? " (8-12 weeks since groom: cost may vary)" : "");
  const dog = answers.petType === "DOG" ? dogGroom(answers.coat, answers.weight) : null;
  if (dog) text += " | Est. from " + money(dog.price) + " (" + dog.name + ")";
  if (answers.petType === "CAT") {
    const cat = catGroom(answers.coat, answers.weight);
    if (answers.coat) text += " | " + answers.coat + (cat ? " est. from " + money(cat.price) + " (" + cat.name + ")" : "");
  }
  return text;
}

/* ---------------- Sending to the Google Sheet ---------------- */

// Sends one request to the Google Sheet. Returns true if it worked.
// "text/plain" is on purpose: it lets the browser talk to Google directly.
async function sendToSheet(data) {
  try {
    const result = await callSystem("site_post", { p: data });
    return result.ok === true;
  } catch (error) {
    return false;
  }
}

// The same, but gives back the whole answer (the new client form needs the request number).
async function postToSheet(data) {
  try {
    return await callSystem("site_post", { p: data });
  } catch (error) {
    return { ok: false, error: "network" };
  }
}

// Shows one status message under a form and hides the others.
function showStatus(ids, idToShow) {
  ids.forEach(function (id) {
    document.getElementById(id).hidden = id !== idToShow;
  });
}

// Joins a list for the sheet, or "-" if empty.
function join(list) {
  return list.length ? list.join(", ") : "-";
}

// Feedback form (from the welcome screen). Name and phone are optional; the sheet
// needs something in both, so blanks are sent as "Not given".
const feedbackForm = document.getElementById("feedback-form");
feedbackForm.addEventListener("submit", async function (event) {
  event.preventDefault();
  const form = event.target;
  const sendButton = form.querySelector('button[type="submit"]');
  const statusIds = ["feedback-sending", "feedback-success", "feedback-error"];

  sendButton.disabled = true; // stops double-taps sending twice
  showStatus(statusIds, "feedback-sending");

  const worked = await sendToSheet({
    type: "feedback",
    name: document.getElementById("fb-name").value.trim() || "Not given",
    phone: document.getElementById("fb-phone").value.trim() || "Not given",
    notes: document.getElementById("fb-message").value,
    website: document.getElementById("fb-website").value, // spam trap
  });

  if (worked) {
    form.reset();
    showStatus(statusIds, "feedback-success");
  } else {
    showStatus(statusIds, "feedback-error");
  }
  sendButton.disabled = false;
});

// Request call form (from the welcome screen).
const callbackForm = document.getElementById("callback-form");
callbackForm.addEventListener("submit", async function (event) {
  event.preventDefault();
  const form = event.target;
  const sendButton = form.querySelector('button[type="submit"]');
  const statusIds = ["callback-sending", "callback-success", "callback-error"];

  sendButton.disabled = true; // stops double-taps sending twice
  showStatus(statusIds, "callback-sending");

  const worked = await sendToSheet({
    type: "callback",
    name: document.getElementById("cb-name").value,
    phone: document.getElementById("cb-phone").value,
    callbackTime: "Days: " + join(ticked(form, "cbDays")) +
      " | Times: " + join(ticked(form, "cbTimes")) +
      " | By: " + (picked(form, "cbMethod") || "-"),
    notes: document.getElementById("cb-notes").value,
    referredBy: document.getElementById("d-ref").value.trim(),
    website: document.getElementById("cb-website").value, // spam trap
  });

  if (worked) {
    form.reset();
    checkRequiredGroups(form);
    showStatus(statusIds, "callback-success");
    showExplore(form);
  } else {
    showStatus(statusIds, "callback-error");
  }
  sendButton.disabled = false;
});

/* ---------------- Estimate: acknowledgements ---------------- */

// Shows an acknowledgement and makes it required, or hides it (hidden ones are never required).
function setAck(id, needed) {
  const box = document.getElementById(id);
  document.getElementById(id + "-wrap").hidden = !needed;
  box.required = needed;
  if (!needed) box.checked = false;
}

// NEXT on the estimate: the browser checks the required ticks first, then the pet is saved.
document.getElementById("estimate-form").addEventListener("submit", function (event) {
  event.preventDefault();
  savePet();
  goTo("screen-pets");
});

/* ---------------- Who sent them (a vet clinic's QR code) ---------------- */

// A clinic's handout opens the site with ?from=HL. We keep that on this device for 60 days, and fill in the clinic
// on the new client form, where they see it and can change it. Codes are in lists.js.
const FROM_KEY = "crzy4k9s-from";
function sentBy() {
  try {
    const saved = JSON.parse(localStorage.getItem(FROM_KEY) || "null");
    return saved && Date.now() - saved.at < 60 * 86400000 && Object.hasOwn(CLINIC_CODES, saved.code) ? CLINIC_CODES[saved.code] : "";
  } catch (e) { return ""; }
}
const FROM_CODE = (new URLSearchParams(location.search).get("from") || "").trim().toUpperCase();
if (Object.hasOwn(CLINIC_CODES, FROM_CODE)) {
  try { localStorage.setItem(FROM_KEY, JSON.stringify({ code: FROM_CODE, at: Date.now() })); } catch (e) { /* private browsing: filled in below for this visit */ }
}
function sendingClinic() { return CLINIC_CODES[Object.hasOwn(CLINIC_CODES, FROM_CODE) ? FROM_CODE : ""] || sentBy(); }
function fillSentBy() {
  const clinic = sendingClinic();
  if (!clinic) return;
  ["d-ref", "vet-clinic"].forEach(function (id) { const box = document.getElementById(id); if (box && !box.value) box.value = clinic; });
}
fillSentBy();

/* ---------------- New client: pets ---------------- */

// Everything about the pet whose questions were just answered.
function currentPet() {
  const prefs = document.getElementById("preferences-form");
  const value = function (id) { return document.getElementById(id).value.trim(); };
  return {
    name: value("pet-name-input"),
    type: answers.petType,
    rabies: answers.rabies,
    vetClinic: value("vet-clinic"),
    breed: value("breed"),
    age: petAgeText(),
    weight: answers.weight || "",
    coat: answers.coat || "",
    history: answers.ageFree ? "(skipped, 5 months and under)" : answers.history,
    temperament: answers.temperament,
    service: ticked(prefs, "service").join(", ") +
      (value("service-other-text") ? " (Other: " + value("service-other-text") + ")" : ""),
    concerns: value("pref-concerns"),
    dontWant: value("pref-dont"),
    recommendation: recommendationText() + ackText(),
  };
}

// The age as saved on the pet. A cat in the 8 to 13 band carries its "11 or older?" answer, so the system knows
// whether our senior pet policy applies (private.pet_is_senior). Not sure counts as yes.
function petAgeText() {
  if (answers.petType === "CAT" && answers.age === "8 - 13 YEARS" && answers.cat11) {
    return answers.age + (answers.cat11 === "NO" ? " (under 11)" : " (11 or older)");
  }
  return answers.age;
}

// What the client acknowledged on the estimate screen (for your records).
function ackText() {
  const notes = [];
  if (document.getElementById("ack-price").checked) notes.push("price may be higher + free consult");
  if (document.getElementById("ack-temp").checked) notes.push("temperament may change service/time/price");
  return notes.length ? " | ACKNOWLEDGED: " + notes.join("; ") : "";
}

// Saves (or updates, if they went back and changed something) the current pet.
function savePet() {
  pets[petIndex] = currentPet();
}

// 🐶 for dogs, 🐱 for cats.
function petIcon(type) {
  return type === "CAT" ? "🐱" : "🐶";
}

// The screens that are about one pet (after its name is known).
const PET_SCREENS = ["screen-rabies", "screen-rabies-no", "screen-vet", "screen-breed", "screen-age", "screen-wants",
  "screen-puppy", "screen-weight", "screen-coat", "screen-history", "screen-temperament",
  "screen-preferences", "screen-estimate"];

// Shows "🐶 Rex" at the top of those screens.
function showPetTag(id) {
  const tag = document.getElementById("pet-tag");
  const name = document.getElementById("pet-name-input").value.trim();
  const show = PET_SCREENS.indexOf(id) !== -1 && Boolean(name) && Boolean(answers.petType);
  tag.hidden = !show;
  if (show) {
    tag.textContent = petIcon(answers.petType) + " " + name;
    tag.dataset.type = answers.petType.toLowerCase();
  }
}

// "Your pets" screen: one line per pet, with REMOVE.
function showPets() {
  const list = document.getElementById("pets-list");
  list.innerHTML = "";
  pets.forEach(function (pet, i) {
    const li = document.createElement("li");
    const text = document.createElement("span");
    text.className = "pet-line";
    const name = document.createElement("b");
    name.textContent = petIcon(pet.type) + " " + pet.name;
    const info = document.createElement("small");
    info.textContent = [pet.type, pet.breed].filter(Boolean).join(" · ");
    text.append(name, info);
    const remove = document.createElement("button");
    remove.type = "button";
    remove.className = "remove-pet";
    remove.textContent = "REMOVE";
    remove.addEventListener("click", function () {
      pets.splice(i, 1);
      petIndex = pets.length; // the next pet goes at the end
      showPets();
    });
    li.append(text, remove);
    list.appendChild(li);
  });
  // Needs at least one pet to go on.
  document.getElementById("pets-next").disabled = pets.length === 0;
}

// "Add another pet": clears the pet questions (keeps the vet clinic, since
// most families use the same one) and starts again at cat or dog.
document.getElementById("add-pet").addEventListener("click", function () {
  petIndex = pets.length;
  Object.keys(answers).forEach(function (key) { delete answers[key]; });
  delete document.body.dataset.track;
  ["pet-name-form", "breed-form", "preferences-form", "estimate-form"].forEach(function (id) {
    document.getElementById(id).reset();
  });
  const otherText = document.getElementById("service-other-text");
  otherText.hidden = true;
  otherText.required = false;
  document.querySelectorAll("form").forEach(checkRequiredGroups);
  goTo("screen-pet-type");
});

// Signature line: "I, Jane Smith, agree to the above." (name from Client information).
function fillSignName() {
  const first = document.getElementById("d-first").value.trim();
  const last = document.getElementById("d-last").value.trim();
  document.getElementById("sign-name").textContent = (first + " " + last).trim();
}

/* ---------------- New client: send everything once ---------------- */

// Last screen: client details once + every pet + the policies, in one send.
// Your sheet makes one row in "Requests" and one row per pet in "Intake Pets" (see Intake.gs).
const intakeForm = document.getElementById("intake-form");
intakeForm.addEventListener("submit", async function (event) {
  event.preventDefault();
  const sendButton = intakeForm.querySelector('button[type="submit"]');
  const statusIds = ["intake-sending", "intake-success", "intake-error"];
  const booking = document.getElementById("booking-form");
  const cbp = document.getElementById("callback-prefs-form");
  const value = function (id) { return document.getElementById(id).value.trim(); };
  const name = (value("d-first") + " " + value("d-last")).trim();

  sendButton.disabled = true;
  showStatus(statusIds, "intake-sending");

  const result = await postToSheet({
    type: "intake",
    name: name,
    phone: value("d-phone"),
    email: value("d-email"),
    address: value("d-address"),
    altContact: value("d-alt"),
    referredBy: value("d-ref"),
    callbackTime: "Best: " + join(ticked(cbp, "cbpDays")) + " / " + join(ticked(cbp, "cbpTimes")) +
      " | Does not work: " + join(ticked(cbp, "cbpDaysNot")) + " / " + join(ticked(cbp, "cbpTimesNot")) +
      " | By: " + picked(cbp, "cbpMethod"),
    bookingWorks: "1st: " + picked(booking, "bookDay1") + " " + picked(booking, "bookTime1") +
      " | 2nd: " + picked(booking, "bookDay2") + " " + picked(booking, "bookTime2"),
    bookingNot: join(ticked(booking, "bookDaysNot")) + " / " + join(ticked(booking, "bookTimesNot")),
    pets: pets,
    policies: document.getElementById("sign").checked ? allPolicies() : [],
    signedAs: document.getElementById("sign").checked ? name : "",
    policyVersion: POLICY_VERSION,
    emergencyNotes: value("emergency-notes"),
    privacyConsent: document.getElementById("consent").checked,
    website: value("in-website"), // spam trap
  });

  if (result.ok) {
    // Their answer to the offer-texts box (if it was shown), tied to this intake.
    const offers = offersAnswer(document.getElementById("offers-new"));
    if (offers !== null && result.intakeNo) {
      try { await callSystem("site_intake_offers", { p: { intakeNo: result.intakeNo, phone: value("d-phone"), on: offers } }, 15000); } catch (e) { /* booking texts still work; they can tick it later on their page */ }
    }
    // Close the form: show the thank-you, the note box and what to do next.
    intakeNo = result.intakeNo || "";
    try { localStorage.removeItem(FROM_KEY); } catch (e) { /* nothing saved */ }
    intakeForm.hidden = true;
    document.querySelectorAll("#screen-consent > h2, #screen-consent > .text-block, #intake-back")
      .forEach(function (el) { el.hidden = true; });
    document.getElementById("intake-done").hidden = false;
    showIntakeNext();
    window.scrollTo(0, 0);
  } else {
    showStatus(statusIds, "intake-error");
    sendButton.disabled = false;
  }
});

let intakeNo = ""; // the request number the Sheet gave back, so a forgotten note joins the same request

// "Forgot to mention something?": adds the note to the same request in the Sheet.
document.getElementById("intake-note-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const form = event.target;
  const box = document.getElementById("intake-note");
  const button = form.querySelector('button[type="submit"]');
  const ids = ["note-sending", "note-success", "note-failed"];
  button.disabled = true;
  showStatus(ids, "note-sending");
  const result = await postToSheet({
    type: "intake note",
    intakeNo: intakeNo,
    phone: document.getElementById("d-phone").value.trim(),
    note: box.value,
  });
  if (result.ok) {
    box.value = "";
    showStatus(ids, "note-success");
  } else {
    showStatus(ids, "note-failed");
  }
  button.disabled = false;
});

// After a call back or lost-link request: offer the posts.
function showExplore(form) {
  const box = form.parentElement.querySelector("[data-explore]");
  if (box) box.hidden = false;
}

// BACK TO HOME: straight to the welcome screen (no tapping back through every question).
document.addEventListener("click", function (event) {
  if (event.target.closest("[data-home]")) {
    depth = 0;
    location.hash = "screen-welcome";
  }
});

// Personal code box: accepts the code, or the whole texted link pasted in.
document.getElementById("code-login-form").addEventListener("submit", function (event) {
  event.preventDefault();
  let code = document.getElementById("client-code").value.trim();
  const fromLink = code.match(/[?&]c=([A-Za-z0-9]+)/);
  if (fromLink) code = fromLink[1];
  code = code.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  location.href = location.pathname + "?c=" + encodeURIComponent(code);
});

/* ---------------- Returning clients ---------------- */

// Asks your sheet for something (used for the client's appointments).
// Gives up after 20 seconds so the page never just sits there.
async function getFromSheet(params) {
  try {
    return await callSystem("site_get", { p_code: params.code }, 20000);
  } catch (error) {
    return { ok: false, error: "network" };
  }
}

// Shows one part of the returning-client screen and hides the others.
function showReturningPart(idToShow) {
  ["ret-loading", "ret-found", "ret-error", "ret-lost", "ret-welcome"].forEach(function (id) {
    document.getElementById(id).hidden = id !== idToShow;
  });
}

// "2026-12-01" → "Tuesday, December 1, 2026"
function niceDate(date) {
  const d = date.split("-").map(Number);
  return new Date(d[0], d[1] - 1, d[2]).toLocaleDateString("en-CA", {
    weekday: "long", month: "long", day: "numeric", year: "numeric",
  });
}

// Loads the client's appointments once, then shows them.
// ---------------- Check-in: missing details, then policies ----------------
function checkinNeeded() {
  const n = returning && returning.needs;
  return Boolean(n && n.ok && (n.welcome_needed || n.policies_needed || setupLeft(n)));
}
// Details or preferences still to do. If every pet is stopped for rabies, that becomes the "call us" stop.
function setupLeft(n) { return Boolean((n.client_missing || []).length || (n.pets || []).length || n.prefs_needed); }
function rabiesStop(n) { return Boolean(n.rabies_blocked) && setupLeft(n); }
// The 3 setup steps, shown across the top so clients know where they are.
const SETUP_STEPS = ["Our policies", "Your details", "When you come in"];
function drawSteps(current) {
  const bar = document.getElementById("checkin-steps");
  bar.hidden = current == null;
  if (current == null) return;
  bar.replaceChildren(...SETUP_STEPS.map(function (name, i) {
    const li = document.createElement("li");
    li.textContent = (i < current ? "✓ " : (i + 1) + ". ") + name;
    if (i < current) li.className = "done"; else if (i === current) { li.className = "now"; li.setAttribute("aria-current", "step"); }
    return li;
  }));
}
// Remembered answers: kept on this device until they're saved, so going back
// or a refresh never loses what was typed. Cleared once it's sent.
const DRAFT_KEY = "crzy4k9s-draft-" + LINK_CODE;
function readDrafts() { try { return JSON.parse(localStorage.getItem(DRAFT_KEY) || "{}") || {}; } catch (e) { return {}; } }
function loadDraft(part) { return readDrafts()[part] || null; }
function saveDraft(part, value) {
  try {
    const all = readDrafts();
    if (value == null) delete all[part]; else all[part] = value;
    localStorage.setItem(DRAFT_KEY, JSON.stringify(all));
  } catch (e) { /* private browsing: still works until the page closes */ }
}
// Saves every box inside `box` (by id) under one draft name, as the client types.
function rememberBoxes(box, part) {
  const save = function () {
    const values = {};
    box.querySelectorAll("input[id], textarea[id], select[id]").forEach(function (el) {
      if (el.type === "radio" || el.type === "checkbox") { if (el.checked) values[el.id] = "1"; }
      else if (el.value) values[el.id] = el.value;
    });
    saveDraft(part, values);
  };
  box.addEventListener("input", save);
  box.addEventListener("change", save);
}
function restoreBoxes(box, part) {
  const values = loadDraft(part) || {};
  box.querySelectorAll("input[id], textarea[id], select[id]").forEach(function (el) {
    if (!(el.id in values)) return;
    if (el.type === "radio" || el.type === "checkbox") el.checked = true;
    else el.value = values[el.id];
  });
}

const FIELD_INFO = {
  breed: { label: "Breed", combo: "breeds" },
  weight: { label: "Weight (lb)", type: "number", attrs: { min: "0.5", max: "250", step: "0.1", inputmode: "decimal" } },
  age: { label: "Birthday (or approximate age in years below)", type: "date" },
  vet: { label: "Veterinary clinic", combo: "vets" },
};
function field(labelText, input, hint) {
  const wrap = document.createElement("div");
  const label = document.createElement("label");
  label.textContent = labelText;
  label.htmlFor = input.id;
  // Searchable boxes sit inside a .combo wrapper (the list opens under them).
  if (input.dataset.combo) { const c = document.createElement("div"); c.className = "combo"; c.append(input); wrap.append(label, c); }
  else wrap.append(label, input);
  if (hint) { const h = document.createElement("p"); h.className = "hint"; h.textContent = hint; wrap.append(h); }
  return wrap;
}
function makeInput(id, type, attrs, required) {
  const input = document.createElement("input");
  input.id = id; input.type = type; if (required) input.required = true;
  Object.entries(attrs || {}).forEach(([k, v]) => input.setAttribute(k, v));
  return input;
}
// A searchable vet or breed box (pick from the list, or type your own).
function comboInput(id, list, species, required) {
  const input = makeInput(id, "text", { maxlength: list === "vets" ? "150" : "100", autocomplete: "off" }, required);
  input.dataset.combo = list;
  if (species) input.dataset.species = species;
  return input;
}
// Rabies vaccination: the same three answers as the new-client form.
// A pet answered "No" for rabies: hide (and stop requiring) the rest of its questions.
// If no pet can be booked, the client's own questions are hidden too.
function rabiesGates() {
  const n = returning.needs;
  const box = document.getElementById("checkin-fields");
  const gate = function (el, stopped) {
    if (!el) return;
    el.hidden = stopped;
    el.querySelectorAll("input, select, textarea").forEach(function (f) {
      if (stopped) { if (f.required) f.dataset.wasRequired = "1"; f.required = false; }
      else if (f.dataset.wasRequired) f.required = true;
    });
  };
  let anyBookable = (n.pet_names || []).some((p) => p.rabies !== "not_vaccinated" && !(n.pets || []).some((q) => q.id === p.id));
  (n.pets || []).forEach(function (pet) {
    const stopped = rabiesStopped(pet.id);
    gate(box.querySelector('.ci-pet-rest[data-pet="' + pet.id + '"]'), stopped);
    if (!stopped) anyBookable = true;
  });
  gate(document.getElementById("ci-you"), !anyBookable);
}
function rabiesStopped(petId) { return radioValue("ci-rabies-" + petId) === "no"; }
function rabiesChoice(name) {
  const wrap = document.createElement("div");
  wrap.className = "book-ticks rabies-choice";
  const p = document.createElement("p"); p.className = "book-label"; p.textContent = "Rabies vaccination up to date?";
  wrap.append(p);
  [["yes", "Yes"], ["no", "No"], ["vet_note", "No, my vet advised against it"]].forEach(function (r) {
    const label = document.createElement("label"); label.className = "tick";
    const input = document.createElement("input");
    input.type = "radio"; input.name = name; input.id = name + "-" + r[0]; input.value = r[0]; input.required = true;
    const span = document.createElement("span"); span.textContent = r[1];
    label.append(input, span); wrap.append(label);
  });
  const note = document.createElement("p"); note.className = "hint"; note.hidden = true;
  wrap.append(note);
  wrap.addEventListener("change", function () {
    const v = (wrap.querySelector("input:checked") || {}).value;
    note.hidden = !v || v === "yes";
    note.textContent = v === "no"
      ? RABIES_REQUIRED + " " + RABIES_NEXT
      : "We'll need to speak with your vet to confirm, or receive a note from them, that your pet shouldn't be vaccinated and is healthy and well enough to be safely groomed.";
  });
  return wrap;
}
function radioValue(name) { const el = document.querySelector("input[name='" + name + "']:checked"); return el ? el.value : ""; }
// A real address: street number + street, and a postal code.
const ADDRESS_MESSAGE = "Please enter your street number and street, and your town (e.g. 12 Main St, Holland Landing).";
// A street number then a street name; a unit first is fine ("5-11 Anchor Crt", "Unit 5, 11 Anchor Crt").
// A street that starts with a number is fine too ("100 8th Line"). Same rule as private.valid_address.
const STREET_RE = /(^|[ ,#-])[0-9]+[a-z]?[ ,]+([a-z]{2,}|[0-9]+(st|nd|rd|th)[ ,]+[a-z]{2,})/i;
function isValidAddress(text) {
  const a = String(text || "").trim();
  return STREET_RE.test(a) && addressMissing(a).length === 0 && a.length >= 12;
}
function addressInput(id) {
  const input = makeInput(id, "text", { maxlength: "300", autocomplete: "street-address", placeholder: "Start typing, then pick your address" }, true);
  input.setAttribute("data-address", "");
  return input;
}
// What's still missing from an address, in plain words (shown under the box as they type).
function addressMissing(text) {
  const a = String(text || "").trim();
  const miss = [];
  if (!STREET_RE.test(a)) miss.push("the street number and street");
  // A town: something after a comma ("45 Grist Mill Rd, Holland Landing"), or enough words ("12 Main St Holland Landing").
  if (!/,\s*[A-Za-z]{3,}/.test(a) && a.split(/[ ,]+/).filter(Boolean).length < 5) miss.push("your town");
  return miss;
}
function addressHint(input) {
  let hint = input.parentElement && input.parentElement.querySelector(".addr-hint");
  if (!hint) {
    hint = document.createElement("p"); hint.className = "addr-hint";
    const list = input.nextElementSibling && input.nextElementSibling.classList.contains("combo-list") ? input.nextElementSibling : input;
    list.insertAdjacentElement("afterend", hint);
  }
  const a = input.value.trim();
  const miss = a && !isValidAddress(a) ? addressMissing(a) : [];
  hint.textContent = miss.length ? "Please add " + miss.join(", ") + ". If it doesn't come up in the list, just type it in." : "";
  hint.hidden = !miss.length;
}
document.addEventListener("input", function (event) {
  const input = event.target;
  if (!input.hasAttribute || !input.hasAttribute("data-address")) return;
  input.setCustomValidity(input.value.trim() === "" || isValidAddress(input.value) ? "" : ADDRESS_MESSAGE);
  const hint = input.parentElement && input.parentElement.querySelector(".addr-hint");
  if (hint && !hint.hidden) addressHint(input);   // already showing: update it as they fix it
});
document.addEventListener("change", function (event) {
  const input = event.target;
  if (input.hasAttribute && input.hasAttribute("data-address")) addressHint(input);
});
function checkAddresses(form) {
  form.querySelectorAll("[data-address]").forEach(function (el) {
    el.setCustomValidity(el.value.trim() && !isValidAddress(el.value) ? ADDRESS_MESSAGE : "");
    addressHint(el);
  });
}
// ---------- Address suggestions as they type (Google Places) ----------
// Loads Google's script only when someone starts typing an address. Picking a
// suggestion fills in the full address with the postal code. If Google can't be
// reached, the box simply works as a normal text box.
let placesReady = null;
function loadPlaces() {
  if (placesReady) return placesReady;
  placesReady = new Promise(function (resolve, reject) {
    if (window.google && google.maps && google.maps.importLibrary) return resolve();
    window.__placesLoaded = resolve;
    const s = document.createElement("script");
    s.src = "https://maps.googleapis.com/maps/api/js?key=" + GOOGLE_MAPS_KEY + "&v=weekly&loading=async&callback=__placesLoaded";
    s.async = true; s.onerror = reject;
    document.head.append(s);
  }).then(() => google.maps.importLibrary("places"));
  placesReady.catch(() => { placesReady = null; });
  return placesReady;
}
// Build "45 Grist Mill Road, Holland Landing, ON L9N 1M7" from what they picked. Google sometimes only
// knows the street (not the house), so the house number comes from what they picked or typed, the town
// is the one they know (Holland Landing, not East Gwillimbury), and the postal code is added when known.
function addressFromPick(main, second, comps, typed) {
  const get = (type) => { const c = comps.find((x) => (x.types || []).indexOf(type) !== -1); return c ? (c.shortText || c.longText || "") : ""; };
  let street = main || "";
  if (!/^[0-9]/.test(street)) {
    const num = get("street_number") || ((typed || "").match(/^\s*([0-9]+[A-Za-z]?)\b/) || [])[1] || "";
    street = (num ? num + " " : "") + (street || get("route"));
  }
  const town = get("neighborhood") || get("locality") || (second || "").split(",")[0].trim();
  const prov = get("administrative_area_level_1") || "ON";
  const postal = get("postal_code");
  return [street, town, prov + (postal && postal.length >= 6 ? " " + postal : "")].filter(Boolean).join(", ");
}
function attachAddressLookup(input) {
  if (input.dataset.lookup) return;
  input.dataset.lookup = "1";
  input.setAttribute("autocomplete", "off");  // our suggestions instead of the browser's
  const list = document.createElement("ul");
  list.className = "combo-list"; list.hidden = true;
  input.insertAdjacentElement("afterend", list);
  let token = null, timer = null, lastQuery = "";
  const close = () => { list.hidden = true; list.replaceChildren(); };
  input.addEventListener("input", function (event) {
    if (!event.isTrusted) return;   // our own fill-in after a pick: don't search again
    clearTimeout(timer);
    const q = input.value.trim();
    if (q.length < 4 || isValidAddress(q)) { close(); return; }
    timer = setTimeout(async function () {
      try {
        const places = await loadPlaces();
        if (!token) token = new places.AutocompleteSessionToken();
        lastQuery = q;
        const { suggestions } = await places.AutocompleteSuggestion.fetchAutocompleteSuggestions({
          input: q, sessionToken: token, includedRegionCodes: ["ca"],
          locationBias: { lat: 44.10, lng: -79.49 }, // Holland Landing area first
        });
        if (input.value.trim() !== lastQuery) return;
        const items = (suggestions || []).map((x) => x.placePrediction).filter(Boolean).slice(0, 5);
        if (!items.length) { close(); return; }
        list.replaceChildren(...items.map(function (pred) {
          const li = document.createElement("li");
          const main = pred.mainText ? pred.mainText.toString() : "";
          const second = pred.secondaryText ? pred.secondaryText.toString().replace(/, Canada$/, "") : "";
          li.textContent = main && second ? main + ", " + second : pred.text.toString().replace(/, Canada$/, "");
          li.addEventListener("mousedown", async function (e) {
            e.preventDefault();
            input.value = li.textContent;
            try {
              const place = pred.toPlace();
              await place.fetchFields({ fields: ["addressComponents"] });
              input.value = addressFromPick(main, second, place.addressComponents || [], q);
            } catch (err) { /* keep what they picked */ }
            token = null;  // one lookup session per address
            close();
            input.dispatchEvent(new Event("input", { bubbles: true }));
            input.dispatchEvent(new Event("change", { bubbles: true }));
            if (!isValidAddress(input.value)) input.setCustomValidity(ADDRESS_MESSAGE);
          });
          return li;
        }));
        list.hidden = false;
      } catch (err) { close(); }
    }, 250);
  });
  input.addEventListener("blur", () => setTimeout(close, 150));
}
document.addEventListener("focusin", function (event) {
  const t = event.target;
  if (t && t.hasAttribute && t.hasAttribute("data-address")) attachAddressLookup(t);
});

function phoneInput(id, required) {
  const input = makeInput(id, "tel", { maxlength: "20", autocomplete: "tel", inputmode: "tel", placeholder: "e.g. 905-555-0123" }, required);
  input.setAttribute("data-phone", "");
  return input;
}

function showCheckin() {
  const n = returning.needs;
  // Order: welcome pop-up, policies, details (rabies first), booking preferences.
  // If every pet is unvaccinated for rabies, setup stops after the policies and offers a call.
  const needWelcome = Boolean(n.welcome_needed);
  const needPolicies = !needWelcome && Boolean(n.policies_needed);
  const stop = !needWelcome && !needPolicies && rabiesStop(n);
  const needDetails = !needWelcome && !needPolicies && !stop && ((n.client_missing || []).length || (n.pets || []).length);
  const needPrefs = !needWelcome && !needPolicies && !stop && !needDetails && n.prefs_needed;
  document.getElementById("checkin-welcome").hidden = !needWelcome;
  document.body.classList.toggle("modal-open", needWelcome);
  document.getElementById("checkin-policies").hidden = !needPolicies;
  document.getElementById("checkin-stop").hidden = !stop;
  document.getElementById("checkin-details").hidden = !needDetails;
  document.getElementById("checkin-prefs").hidden = !needPrefs;
  drawSteps(needWelcome || stop ? null : needPolicies ? 0 : needDetails ? 1 : 2);
  if (needWelcome) { const t = document.getElementById("welcome-title"); if (t) t.focus(); return; }
  if (stop) return;
  if (needPrefs) { showPrefs(); return; }
  if (needPolicies) { fillPolicies(n); return; }
  if (needDetails) {
    const box = document.getElementById("checkin-fields");
    document.getElementById("checkin-form").hidden = false;
    document.getElementById("checkin-review").hidden = true;
    box.replaceChildren();
    const missing = n.client_missing || [];
    const you = document.createElement("div"); you.id = "ci-you"; box.append(you);
    if (missing.length) {
      const h = document.createElement("h3"); h.className = "section-title"; h.textContent = "You"; you.append(h);
      if (missing.indexOf("phone") !== -1) {
        const ph = phoneInput("ci-phone", true);
        if (n.have && n.have.phone) ph.value = n.have.phone;
        you.append(field("Phone number", ph, n.have && n.have.phone ? "The number we have doesn't look complete. Please check it." : null));
      }
      if (missing.indexOf("email") !== -1) {
        const em = makeInput("ci-email", "email", { maxlength: "200", autocomplete: "email" }, true);
        if (n.have && n.have.email) em.value = n.have.email;
        you.append(field("Email", em));
      }
      if (missing.indexOf("address") !== -1) {
        const ad = addressInput("ci-address");
        if (n.have && n.have.address) ad.value = n.have.address;
        you.append(field("Home address", ad, "Street number and street, town, and postal code."));
        if (ad.value) addressHint(ad);
      }
      if (missing.indexOf("emergency_contact") !== -1) {
        you.append(field("Emergency contact's name", makeInput("ci-emergency-name", "text", { maxlength: "150", placeholder: "e.g. Sam Smith" }, true),
          "Someone we can reach if we can't reach you."));
        you.append(field("Emergency contact's phone", phoneInput("ci-emergency-phone", true)));
      }
    }
    n.pets.forEach(function (pet) {
      const h = document.createElement("h3"); h.className = "section-title";
      h.textContent = (pet.species === "cat" ? "🐱 " : "🐶 ") + pet.name; box.append(h);
      // Rabies first: no sense asking anything else if we can't book this pet.
      if (pet.missing.indexOf("rabies") !== -1) box.append(rabiesChoice("ci-rabies-" + pet.id));
      const rest = document.createElement("div"); rest.className = "ci-pet-rest"; rest.dataset.pet = pet.id; box.append(rest);
      pet.missing.forEach(function (what) {
        if (what === "rabies") return;
        const info = FIELD_INFO[what];
        const id = "ci-" + what + "-" + pet.id;
        const input = info.combo ? comboInput(id, info.combo, pet.species, true) : makeInput(id, info.type, info.attrs, what !== "age");
        if (what === "age") input.max = new Date().toISOString().slice(0, 10);
        rest.append(field(info.label, input, info.combo ? "Not listed? Just type it in." : null));
        if (what === "age") rest.append(field("Approximate age (years)", makeInput("ci-ageyears-" + pet.id, "number", { min: "0", max: "35", step: "0.5", inputmode: "decimal" }),
          "Fill in the birthday OR the approximate age."));
      });
    });
    box.append(box.querySelector("#ci-you")); // pets (rabies first) come before the client's own details
    restoreBoxes(box, "checkin");
    box.querySelectorAll(".rabies-choice").forEach((w) => w.dispatchEvent(new Event("change")));
    box.onchange = function (e) { if (e.target.name && e.target.name.indexOf("ci-rabies-") === 0) rabiesGates(); };
    rabiesGates();
    setUpCombos();
    const first = box.querySelector("input"); if (first) first.focus();
  }
}
function fillPolicies(n) {
  {
    // The same policy wording as the new-client form, so there's only one version to keep up to date.
    const list = document.getElementById("agree-list");
    if (!list.children.length) list.append(policyGroupsCopy(false));
    const slot = document.getElementById("apply-agree");
    if (!slot.children.length) slot.append(applyBox(false));
    document.getElementById("agree-name").textContent = n.name || "";
    fillOffersBox(document.getElementById("offers-agree"), true);
  }
}
rememberBoxes(document.getElementById("checkin-fields"), "checkin");

// ---------------- Onboarding: welcome tour and booking preferences ----------------
document.getElementById("welcome-go").addEventListener("click", async function () {
  const error = document.getElementById("welcome-error");
  error.hidden = true;
  try {
    const result = await callSystem("site_onboard", { p: { code: LINK_CODE, kind: "welcome" } }, 20000);
    if (!result.ok) throw new Error(result.error || "not saved");
    returning.needs = result;
    if (checkinNeeded()) showCheckin(); else afterCheckin();
    window.scrollTo(0, 0);
  } catch (e) { error.textContent = "Sorry, that didn't work. Please try again, or call us at (905) 960-2142."; error.hidden = false; }
});
const PREF_DAYS = [["mon", "Monday"], ["tue", "Tuesday"], ["wed", "Wednesday"], ["thu", "Thursday"], ["fri", "Friday"], ["sat", "Saturday"]];
const PREF_WHEN = [["morning", "MORNING (9–12)"], ["midday", "MIDDAY (12–3)"], ["afternoon", "AFTERNOON (3–5)"], ["evening", "EVENING (5 PM OR LATER)"]];
// Old answers saved as "after 2" show as Afternoon + Evening (Dec 20).
const prefWhenNow = (list) => (list || []).flatMap((w) => (w === "after2" ? ["afternoon", "evening"] : [w]));
const radioPick = (name, value) => document.querySelectorAll("input[name=" + name + "]").forEach((r) => { r.checked = value != null && r.value === String(value); });
const radioGet = (name) => (document.querySelector("input[name=" + name + "]:checked") || {}).value;
function prefChip(type, name, value, text, checked) {
  const label = bookEl("label", "chip"); const input = document.createElement("input");
  input.type = type; input.name = name; input.value = value; input.checked = Boolean(checked);
  label.append(input, bookEl("span", null, text)); return label;
}
// ANY DAY / ANY TIME / I'M FLEXIBLE are on/off switches. With ANY TIME on, the time chips hide and every
// time counts on every day they tick, including days ticked afterwards (Ellice, Dec 6).
const prefsQuick = { day: false, time: false };
function drawPrefsQuick() {
  document.querySelectorAll("#prefs-quick button[data-quick]").forEach(function (b) {
    const on = b.dataset.quick === "flex" ? prefsQuick.day && prefsQuick.time && document.getElementById("prefs-earlier").checked : prefsQuick[b.dataset.quick];
    b.setAttribute("aria-pressed", on ? "true" : "false");
  });
  document.getElementById("prefs-anytime-note").hidden = !prefsQuick.time;
  // Evening picked (or a late earliest time): say that evenings are nail trims and quick visits.
  const late = (document.getElementById("prefs-earliest").value || "") >= "15:00"
    || Array.from(document.querySelectorAll("#prefs-days input[value=evening]:checked")).some((x) => x.closest(".chip-row") && !x.closest(".chip-row").hidden);
  document.getElementById("prefs-evening-note").hidden = !late;
  document.querySelectorAll("#prefs-days .prefs-day").forEach(function (wrap) {
    const cb = wrap.querySelector("input[name=prefs-day]");
    wrap.querySelector(".chip-row").hidden = !cb.checked || prefsQuick.time;
  });
}
function showPrefs() {
  showYear();   // fills the preference deadline line (Dec 20)
  const n = returning.needs, p = n.prefs || {};
  const had = {}; (p.days || []).forEach((d) => { had[d.day] = prefWhenNow(d.when); });
  const box = document.getElementById("prefs-days");
  box.replaceChildren(...PREF_DAYS.map(([day, label]) => {
    const wrap = bookEl("div", "prefs-day");
    const tick = bookEl("label", "tick"); const cb = document.createElement("input");
    cb.type = "checkbox"; cb.name = "prefs-day"; cb.value = day; cb.checked = day in had;
    tick.append(cb, bookEl("span", null, label + (day === "sat" ? " (once a month: nail trims and short visits)" : "")));
    const times = bookEl("div", "chip-row");
    PREF_WHEN.forEach(([w, t]) => times.append(prefChip("checkbox", "prefs-when-" + day, w, t, (had[day] || []).indexOf(w) !== -1)));
    cb.addEventListener("change", function () {
      if (cb.value !== "sat" && !cb.checked) prefsQuick.day = false;
      drawPrefsQuick();
    });
    wrap.append(tick, times); return wrap;
  }));
  // Saved before as every weekday / every time? Show the switches on.
  const days = p.days || [];
  prefsQuick.day = ["mon", "tue", "wed", "thu", "fri"].every((d) => d in had);
  prefsQuick.time = days.length > 0 && days.every((d) => PREF_WHEN.every(([w]) => prefWhenNow(d.when).indexOf(w) !== -1));
  document.getElementById("prefs-earliest").value = (p.earliest_time || "").slice(0, 5);
  radioPick("prefs-firm", p.firm); radioPick("prefs-spacing", p.spacing); radioPick("prefs-holiday", p.holiday);
  document.querySelectorAll("input[name=prefs-often]").forEach((r) => { r.checked = r.value === p.how_often; });
  const cats = (n.pet_names || []).filter((pet) => pet.species === "cat");
  const alt = document.getElementById("prefs-alternate");
  alt.replaceChildren(...(cats.length ? [bookEl("h3", "section-title", "For your cat" + (cats.length > 1 ? "s" : ""))] : []),
    ...cats.map((cat) => {
      const tick = bookEl("label", "tick"); const cb = document.createElement("input");
      cb.type = "checkbox"; cb.name = "prefs-alt"; cb.value = cat.id; cb.checked = (p.alternate || []).indexOf(cat.id) !== -1;
      tick.append(cb, bookEl("span", null, cat.name + " alternates a nail visit and a full service groom")); return tick;
    }));
  if (p.earlier_ok) document.getElementById("prefs-earlier").checked = true;
  if (p.notes) document.getElementById("prefs-notes").value = p.notes;
  drawPrefsQuick();
}
// Quick picks: ANY DAY ticks Mon–Fri, ANY TIME means every time on every ticked day, I'M FLEXIBLE is both plus earlier spots.
// Each one turns off again with a second tap.
document.getElementById("prefs-quick").addEventListener("click", function (event) {
  const q = event.target.closest("button[data-quick]");
  if (!q) return;
  const k = q.dataset.quick;
  const turnOn = q.getAttribute("aria-pressed") !== "true";
  if (k === "day" || k === "flex") {
    prefsQuick.day = turnOn;
    document.querySelectorAll("#prefs-days input[name=prefs-day]").forEach(function (cb) { if (cb.value !== "sat") cb.checked = turnOn; });
  }
  if (k === "time" || k === "flex") prefsQuick.time = turnOn;
  if (k === "flex") document.getElementById("prefs-earlier").checked = turnOn;
  drawPrefsQuick();
});
document.getElementById("prefs-earlier").addEventListener("change", drawPrefsQuick);
document.getElementById("prefs-earliest").addEventListener("change", drawPrefsQuick);
document.getElementById("prefs-days").addEventListener("change", drawPrefsQuick);
document.getElementById("prefs-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const error = document.getElementById("prefs-error");
  error.hidden = true;
  const days = Array.from(document.querySelectorAll("input[name=prefs-day]:checked")).map((cb) => ({
    day: cb.value, when: prefsQuick.time ? PREF_WHEN.map(([w]) => w)
      : Array.from(document.querySelectorAll("input[name=prefs-when-" + cb.value + "]:checked")).map((w) => w.value) }));
  const often = (document.querySelector("input[name=prefs-often]:checked") || {}).value;
  if (!days.length) { error.textContent = "Please tick at least one day that works for you."; error.hidden = false; return; }
  if (days.some((d) => !d.when.length)) { error.textContent = "Please pick at least one time on each day you ticked, or tap ANY TIME."; error.hidden = false; return; }
  if (!often) { error.textContent = "Please choose how often (or Help me choose)."; error.hidden = false; return; }
  try {
    const result = await callSystem("site_onboard", { p: { code: LINK_CODE, kind: "prefs", days: days, howOften: often,
      sameGroomer: true, earlierOk: document.getElementById("prefs-earlier").checked,
      earliestTime: document.getElementById("prefs-earliest").value || "",
      firm: radioGet("prefs-firm") ?? null, spacing: radioGet("prefs-spacing") ?? null, holiday: radioGet("prefs-holiday") ?? null,
      alternate: Array.from(document.querySelectorAll("input[name=prefs-alt]:checked")).map((c) => c.value),
      notes: document.getElementById("prefs-notes").value.trim() } }, 20000);
    if (!result.ok) { error.textContent = "Please check your answers and try again."; error.hidden = false; return; }
    returning.needs = result;
    // Changed from a pet's Visits tab: stay on the pet profile.
    if (event.target.closest("#screen-profile")) { parkPrefsForm(); redrawPets(); return; }
    if (checkinNeeded()) showCheckin(); else afterCheckin();
    window.scrollTo(0, 0);
  } catch (e) { error.textContent = "Sorry, that didn't save. Please try again, or call us at (905) 960-2142."; error.hidden = false; }
});

// All set: go straight into booking (the home page is one tap away with Back).
function afterCheckin() {
  location.replace("#screen-returning");
  location.hash = "screen-book";
}
function checkinValue(id) { const el = document.getElementById(id); return el ? el.value.trim() : ""; }
function checkinData() {
  const n = returning.needs;
  return { code: LINK_CODE, kind: "profile", phone: checkinValue("ci-phone"), email: checkinValue("ci-email"), address: checkinValue("ci-address"),
    emergencyName: checkinValue("ci-emergency-name"), emergencyPhone: checkinValue("ci-emergency-phone"),
    pets: n.pets.map((pet) => rabiesStopped(pet.id) ? { id: pet.id, rabies: "no" } : ({ id: pet.id, breed: checkinValue("ci-breed-" + pet.id), weight: checkinValue("ci-weight-" + pet.id),
      birthDate: checkinValue("ci-ageyears-" + pet.id) ? "" : checkinValue("ci-age-" + pet.id), ageYears: checkinValue("ci-ageyears-" + pet.id), vet: checkinValue("ci-vet-" + pet.id),
      rabies: radioValue("ci-rabies-" + pet.id) })) };
}
// The emergency contact must be someone else, so their phone can't be the client's own.
const digitsOnly = (t) => String(t || "").replace(/\D/g, "").replace(/^1(?=\d{10}$)/, "");
function samePhone(a, b) { const x = digitsOnly(a), y = digitsOnly(b); return x.length >= 10 && x === y; }
const SAME_PHONE_MESSAGE = "Your emergency contact needs a different phone number from yours, so we can reach someone else if we can't reach you.";
// Step 1: check the boxes, then show "Does this look right?"
document.getElementById("checkin-form").addEventListener("submit", function (event) {
  event.preventDefault();
  const form = event.target;
  const n = returning.needs;
  const error = document.getElementById("checkin-error");
  error.hidden = true;
  form.querySelectorAll("[data-phone]").forEach((el) => el.setCustomValidity(el.value.trim() && !isValidPhone(el.value) ? PHONE_MESSAGE : ""));
  checkAddresses(form);
  if (!form.reportValidity()) return;
  const ep = document.getElementById("ci-emergency-phone");
  const myPhone = (document.getElementById("ci-phone") || {}).value || (n.have && n.have.phone) || "";
  if (ep && samePhone(ep.value, myPhone)) { error.textContent = SAME_PHONE_MESSAGE; error.hidden = false; ep.focus(); return; }
  const adr = document.getElementById("ci-address");
  if (adr && !isValidAddress(adr.value)) {
    error.textContent = "Please add " + addressMissing(adr.value).join(", ") + " to your address."; error.hidden = false; adr.focus(); return;
  }
  for (const pet of n.pets) {
    if (rabiesStopped(pet.id)) continue;
    if (pet.missing.indexOf("age") !== -1 && !checkinValue("ci-age-" + pet.id) && !checkinValue("ci-ageyears-" + pet.id)) {
      error.textContent = "Please add " + pet.name + "'s birthday or approximate age."; error.hidden = false; return;
    }
  }
  const d = checkinData();
  const list = document.getElementById("checkin-review-list");
  list.replaceChildren();
  const row = function (label, value) {
    if (!value) return;
    const dt = document.createElement("dt"); dt.textContent = label;
    const dd = document.createElement("dd"); dd.textContent = value;
    list.append(dt, dd);
  };
  row("Phone", d.phone); row("Email", d.email); row("Home address", d.address);
  row("Emergency contact", [d.emergencyName, d.emergencyPhone].filter(Boolean).join(", "));
  n.pets.forEach(function (pet, i) {
    const p = d.pets[i];
    const age = p.birthDate ? "born " + p.birthDate : p.ageYears ? "about " + p.ageYears + " years" : "";
    row((pet.species === "cat" ? "🐱 " : "🐶 ") + pet.name,
      [p.breed, p.weight && p.weight + " lb", age, p.vet && "Vet: " + p.vet,
       p.rabies && "Rabies: " + { yes: "up to date", vet_note: "vet advised against it (we'll confirm with your vet)", no: "not vaccinated" }[p.rabies]].filter(Boolean).join(" · "));
  });
  form.hidden = true;
  document.getElementById("checkin-review").hidden = false;
  document.getElementById("checkin-save-error").hidden = true;
  window.scrollTo(0, 0);
});
function editCheckin() {
  document.getElementById("checkin-review").hidden = true;
  document.getElementById("checkin-form").hidden = false;
}
document.getElementById("checkin-edit").addEventListener("click", editCheckin);
// Back: from "Does this look right?" to the form; from the form, home.
document.getElementById("checkin-back").addEventListener("click", function () {
  if (!document.getElementById("checkin-review").hidden) { editCheckin(); return; }
  location.hash = "screen-welcome";
});
// Step 2: save. The system checks everything again (phone numbers, email).
document.getElementById("checkin-save").addEventListener("click", async function () {
  const button = this;
  const error = document.getElementById("checkin-save-error");
  error.hidden = true;
  button.disabled = true;
  const messages = {
    phone: "That phone number doesn't look right. Tap EDIT to check it.",
    emergency_phone: "The emergency contact's phone doesn't look right. Tap EDIT to check it.",
    email: "That email doesn't look right. Tap EDIT to check it.",
    address: "We need your full address (street number and street, town, postal code). Tap EDIT to check it.",
  };
  try {
    const result = await callSystem("site_checkin", { p: checkinData() }, 20000);
    button.disabled = false;
    if (!result.ok) { error.textContent = messages[result.error] || "Sorry, that didn't save. Please try again."; error.hidden = false; return; }
    saveDraft("checkin", null);
    returning.needs = result;
    if (checkinNeeded()) showCheckin(); else afterCheckin();
    window.scrollTo(0, 0);
  } catch (e) {
    button.disabled = false;
    error.textContent = "Sorry, that didn't save (" + (e && e.message ? e.message : "no connection") + "). Please try again, or call us at (905) 960-2142.";
    error.hidden = false;
  }
});
document.getElementById("agree-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const error = document.getElementById("agree-error");
  error.hidden = true;
  const policies = document.getElementById("agree-sign").checked ? allPolicies() : [];
  try {
    const result = await callSystem("site_checkin", { p: { code: LINK_CODE, kind: "agree", policies: policies,
      signedAs: returning.needs.name, privacy: document.getElementById("agree-privacy").checked,
      emergencyNotes: document.getElementById("agree-notes").value.trim() } }, 20000);
    if (!result.ok) { error.textContent = "Please tick both boxes to agree."; error.hidden = false; return; }
    const offers = offersAnswer(document.getElementById("offers-agree"));
    if (offers !== null) {
      try { await callSystem("site_set_offers", { p: { code: LINK_CODE, on: offers, source: "checkin" } }, 15000); } catch (e) { /* they can tick it later on their page */ }
    }
    returning.needs = result;
    if (checkinNeeded()) showCheckin(); else afterCheckin();
    window.scrollTo(0, 0);
  } catch (e) { error.textContent = "Sorry, that didn't save. Please try again."; error.hidden = false; }
});

// ---------------- Booking: questions pick the service, then only times that pass every rule ----------------
// Clients never see the service menu. They answer a few questions; the system
// (site_recommend) picks the service, or suggests a free consultation / a call
// whenever there's any doubt.
const book = { options: null, pet: null, a: {}, trail: [], service: null, serviceName: "", from: null, move: null, vip: null, touchUp: null, touchUpInfo: null, pickPet: null, house: null };
const dayLabel = new Intl.DateTimeFormat("en-CA", { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });
const timeLabel = (hhmm) => { const [h, m] = hhmm.split(":").map(Number); return (h % 12 || 12) + ":" + String(m).padStart(2, "0") + (h < 12 ? " a.m." : " p.m."); };
const dollars = (n) => "$" + Number(n).toFixed(2);
function isoDay(offset) { const d = new Date(); d.setDate(d.getDate() + offset); return d.toLocaleDateString("en-CA", { timeZone: "America/Toronto" }); }
function addIsoDays(day, n) { const d = new Date(day + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); }
function bookEl(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }

const isPuppy = (pet) => pet && pet.months != null && pet.months <= 8;
// Booked on their own (112).
const SINGLE_WANTS = ["brush", "spot", "ears", "eyeclean", "eyeear", "eyetrim", "paw", "sanitary"];
const WANTS = {
  full: { label: "Full service", sub: "Bath, haircut or coat care: the works." },
  bath: { label: "Bath & tidy", sub: "A bath and a neaten-up between full service visits" },
  nails: { label: "Nails only", sub: null },
  nails_plus: { label: "Nails, eyes & ears", sub: null },
  ebb: { label: "Everything but the bath", sub: "Nails, brushing, sanitary trim, eye and ear care, and more" },
  brush: { label: "Brushing / Combing", sub: "A brush-out on its own. Not a groom: no bath, no haircut." },
  spot: { label: "Small Area Matting Removal", sub: "One small area only. More than that? Full service is the gentler choice." },
  ears: { label: "Ear cleaning", sub: null },
  eyeclean: { label: "Eye cleaning", sub: null },
  eyeear: { label: "Eye and ear care", sub: "Both together" },
  eyetrim: { label: "Eye trim", sub: "Only the hair in front of the eyes, not a face trim" },
  paw: { label: "Impawfect Paw Tidy", sub: "The long hair around and on top of the paws. No nails, no bath." },
  sanitary: { label: "Sanitary trim", sub: null },
  unsure: { label: "Not sure, help me choose", sub: null },
};
// "What kind of visit?" (109, Ellice Dec 12): 4 big buttons, then one short second screen.
const VISIT_TYPES = {
  full: { label: "Full service", sub: "Bath, haircut or coat care: the works." },
  monthly: { label: "Monthly maintenance", sub: "Between full service visits. No haircut." },
  nailsmenu: { label: "Nails only", sub: "Nail trims, with or without eyes and ears." },
  alacarte: { label: "Single services", sub: "Booked on their own. Not a groom: no bath, no haircut." },
};
const VISIT_OPTIONS = {
  monthly: { dog: ["bath", "ebb"], cat: ["ebb"] },
  nailsmenu: { dog: ["nails", "nails_plus"], cat: ["nails", "nails_plus"] },
  alacarte: { dog: SINGLE_WANTS, cat: SINGLE_WANTS },
};
const VISIT_TITLES = { monthly: "Which monthly visit for {pet}?", nailsmenu: "Which nail visit for {pet}?", alacarte: "Which single service for {pet}?" };
const HELPS = {
  coat: "Their coat is long, tangled or out of shape",
  fresh: "They need a freshen-up between grooms",
  nails: "Just the nails, eyes and ears",
  talk: "I'd rather talk to someone",
};
const COATS = {
  dog: {
    short: { label: "Short & smooth", sub: "e.g. Boxer, Doberman, smooth Dachshund" },
    shedding: { label: "Thick, and sheds a lot", sub: "e.g. Lab, Husky, Shepherd, Golden Retriever" },
    curly_dense: { label: "Curly or wavy, hardly sheds", sub: "e.g. Poodle, Doodle, Bichon" },
    full: { label: "Grows long and gets haircuts", sub: "e.g. Shih Tzu, Yorkie, Schnauzer" },
  },
  cat: {
    short_hair: { label: "Short hair", sub: null },
    long_hair: { label: "Long hair", sub: "e.g. Persian, Maine Coon, Ragdoll" },
    hairless: { label: "Hairless", sub: "e.g. Sphynx" },
  },
};
// One tick = one thing (paste-in 98). Old saved answers still read (OLD_* below).
const CONCERNS = {
  matting: "Tangles or matting",
  skin: "Itchy, red, flaky or sore skin",
  lump: "A new lump or bump",
  nervous: "Nervous or anxious",
  bite: "Has snapped at or bitten someone (a groomer, vet or person)",
  health: "A health change since the last visit",
  meds: "New medication, or needs medication during the visit",
  different: "Something different this time (a new style or a special request)",
};
const LAST_GROOM = { within8: "8 weeks or less", within12: "12 weeks or less", over12: "More than 12 weeks", never: "Never" };
const OLD_LAST_GROOM = { under2: "Under 2 months ago", "2to4": "2 to 4 months ago", over4: "Over 4 months ago", "8to10": "8 to 10 weeks ago", over10: "Over 10 weeks ago" };
// The honesty note on the "Anything new?" step (wording waiting for Ellice's OK).
const HONESTY_NOTE = "Please tell us everything, even if it seems small. It helps us plan the right time, care and products for {pet}. If we find something on the day that wasn't mentioned, like matting, skin trouble or nerves, we may need to change the plan or the estimate, or rebook, to keep {pet} safe and comfortable.";
// New-to-us pets booking a groom (paste-in 104; Ellice OK'd Dec 12 with a warmer middle line).
const NEW_PET_NOTE = "We haven't met {pet} yet, so the price shown is an estimate. It may be more depending on {pet}'s coat and condition on the day. We'll save you the last spot of the day, so {pet} can take all the time they need. Prefer to meet first? A complimentary meet & greet (up to 15 minutes) is always an option.";
const FLAG_TEXT = {
  matting: "Tangles or matting: we'll take a hands-on look first and plan the gentlest, safest way through it. Matting takes extra time and care, so the price will likely be higher than the estimate",
  skin: "The skin concern (we may suggest checking with your vet)",
  health: "The health change or new medication",
  nervous: "Nerves: we'll plan a gentle, go-slow visit",
  senior: "A senior-friendly plan",
  big: "Size (dogs over 60 lb)",
  lump: "The new lump (we may suggest checking with your vet)",
  bite: "Past snapping or biting: we'll plan a safe, go-slow visit",
  meds: "The medication",
  different: "Your special request",
  long_time: "The coat, since it's been a while",
};
const REASONS = {
  matting: "Matted dogs need a hands-on look first, so we can plan the gentlest, safest way through it.",
  skin: "We'd like to see the skin first, and we may suggest checking with your vet.",
  health: "A health change or new medication: we'd like to hear about it first.",
  nervous: "Nervous pets do best with a plan we make together.",
  senior: "Pets over 13 get a gentler, senior-friendly plan.",
  big: "Dogs over 60 lb are booked after a quick look.",
  matted_cat: "Matted cats need a hands-on look first, so we can plan the gentlest, safest way through it.",
  long_new: "We haven't met yet and it's been a while since the last groom, so we'd like to see the coat first.",
  lump: "We'd like to see the lump first, and we may suggest checking with your vet.",
  bite: "Pets who have snapped or bitten do best with a plan we make together.",
  meds: "Medication: we'd like to hear about it first.",
  different: "We'd like to talk through your request first.",
  long_time: "It's been a while since the last groom, so we'd like to see the coat first.",
  coat: "We'd like to see the coat first.",
  talk: "Happy to talk it through!",
};
// Best guess from the breed (the client can always pick another).
function guessCoat(pet) {
  const valid = COATS[pet.species] || {};
  if (valid[pet.coat]) return pet.coat;
  const b = (pet.breed || "").toLowerCase();
  if (pet.species === "cat") {
    if (/sphynx|hairless/.test(b) || /hairless/i.test(pet.coat || "")) return "hairless";
    if (/persian|maine|ragdoll|himalayan|norwegian|siberian|long/.test(b) || /long/.test(pet.coat || "")) return "long_hair";
    if (/short/.test(b) || /short/.test(pet.coat || "")) return "short_hair";
    return "";
  }
  if (/poo|oodle|bichon|doodle/.test(b)) return "curly_dense";
  if (/shih|york|maltese|schnau|lhasa|havanese|westie|west highland/.test(b)) return "full";
  if (/lab|husky|shepherd|golden|malamute|samoyed|pomeranian|corgi|akita|chow|bernese|collie|sheltie|newfoundland/.test(b)) return "shedding";
  if (/boxer|bulldog|dachshund|chihuahua|pit|vizsla|dalmatian|doberman|boston|pointer/.test(b)) return "short";
  return "";
}
// What the client actually picked, after "not sure".
function effectiveWant() {
  const a = book.a;
  if (a.want === "same") return "same";
  if (a.want !== "unsure") return a.want;
  return { coat: "full", fresh: "bath", nails: "nails_plus", talk: "talk" }[a.help] || "";
}
function answersText() {
  const a = book.a, pet = book.pet;
  const species = pet && pet.species === "cat" ? "cat" : "dog";
  return [
    a.want === "same" && "Wants: Same as last time (" + (pet && pet.lastService) + ")",
    a.want && a.want !== "same" && "Wants: " + (isPuppy(pet) && a.want === "full" ? "Puppies & Kittens 2" : species === "cat" && a.want === "brush" ? "Combing and deshedding" : WANTS[a.want].label),
    a.help && "Help: " + HELPS[a.help],
    a.coat && "Coat: " + ((COATS[species][a.coat] || {}).label || a.coat),
    a.concernsDone && "Anything new: " + ((a.concerns || []).map((c) => CONCERNS[c] || c).join(", ") || "Nothing new"),
    a.lastGroom && "Last groom: " + (LAST_GROOM[a.lastGroom] || OLD_LAST_GROOM[a.lastGroom] || a.lastGroom),
    a.dontWant && a.dontWant.trim() && "Doesn't want: " + a.dontWant.trim(),
  ].filter(Boolean).join(" · ");
}
function rememberBooking() { saveDraft("book", { pet: book.pet && book.pet.id, a: book.a, trail: book.trail }); }

// Unpaid missed-appointment fee (paste-in 103): a friendly card instead of the booking steps.
function showNoShowFee(o) {
  const step = document.getElementById("book-step");
  document.getElementById("book-times-area").hidden = true;
  const text = bookEl("a", "pill", "TEXT US"); text.href = "sms:+19059602142";
  step.replaceChildren(
    bookEl("p", "book-confirm-title", "One thing before booking"),
    bookEl("p", null, "There's a missed-appointment fee of " + dollars(o.amount) + " (including HST) on your account. Once it's paid, you can book online again right away."),
    bookEl("p", null, "You can pay by e-Transfer to " + (o.payEmail || "crzy4k9s@gmail.com") + ", or in person. Questions? We're happy to help."),
    text);
}

async function showBooking() {
  const err = document.getElementById("book-error");
  err.hidden = true;
  if (book.move) return showMove();
  if (!book.options) {
    document.getElementById("book-loading").hidden = false;
    document.getElementById("book-step").replaceChildren();
    document.getElementById("book-times-area").hidden = true;
    try { book.options = await callSystem("site_booking_options", { p_code: LINK_CODE }, 20000); } catch (e) { book.options = { ok: false }; }
    // SH-25: which pets can have a Touch-Up Visit now (best effort: no Touch-Up option if this fails).
    try { book.touchUpInfo = await callSystem("site_touch_up", { p_code: LINK_CODE }, 20000); } catch (e) { book.touchUpInfo = null; }
    document.getElementById("book-loading").hidden = true;
    // Pick up where they left off.
    const draft = loadDraft("book");
    if (book.options.ok && draft && draft.trail && draft.trail.length) {
      book.pet = book.options.pets.find((p) => p.id === draft.pet) || null;
      if (book.pet || draft.trail[draft.trail.length - 1] === "addpet") { book.a = draft.a || {}; book.trail = draft.trail; }
    }
  }
  const o = book.options;
  if (!o.ok) {
    if (o.error === "checkin") { location.replace("#screen-checkin"); return; }
    // Blocked by staff (paste-in 102): a polite note, never a reason.
    if (o.error === "blocked") { book.options = null; err.textContent = BLOCKED_NOTE; err.hidden = false; return; }
    // Unpaid missed-appointment fee (paste-in 103): pay first, then book. Staff "Mark paid" opens booking again.
    if (o.error === "noshow_fee") { book.options = null; return showNoShowFee(o); }
    err.textContent = "Sorry, booking isn't available right now. Please call us at (905) 960-2142.";
    err.hidden = false; return;
  }
  if (book.vip) return showVipVisit();
  // "Pick another time" on a declined request: start with that pet already chosen.
  if (book.pickPet) {
    const p = o.pets.find((x) => x.id === book.pickPet);
    book.pickPet = null;
    if (p) { book.pet = p; book.a = {}; book.trail = ["pet", p.rabies === "not_vaccinated" ? "rabies" : "want"]; rememberBooking(); }
  }
  if (!book.trail.length) book.trail = ["pet"];
  drawStep();
  petOksBeforeBooking(function () {});
}
// ---------- VIP complimentary Touch-Up Visit: nails, eyes & ears, straight to the times ----------
function showVipVisit() {
  const box = document.getElementById("book-step");
  const pet = book.options.pets.find((p) => p.id === book.vip.pet);
  if (!pet) { book.vip = null; location.hash = "screen-returning"; return; }
  book.pet = pet; book.service = book.vip.service; book.serviceName = "VIP complimentary Touch-Up Visit (nails, eyes, ears)"; book.flags = []; book.instant = null;
  box.replaceChildren(stepTitle(pet.name + "'s complimentary VIP visit"),
    bookEl("p", "text-block", "Nail trim and eye and ear cleaning, on us. Extras are at their regular price. It's our thank-you for keeping " + pet.name + "'s visits on schedule. Pick a time that suits you below."));
  showTimes();
}
// ---------- SH-25 Touch-Up Visit: nails, eyes and ears between grooms, straight to the times ----------
function touchUpReady(pet) {
  const t = book.touchUpInfo;
  if (!t || !t.ok || !t.service) return false;
  return (t.pets || []).some(function (p) { return p.id === pet.id && p.status === "ok"; });
}
function showTouchUpVisit() {
  const box = document.getElementById("book-step");
  const pet = book.options.pets.find((p) => p.id === book.touchUp.pet);
  if (!pet) { book.touchUp = null; drawStep(); return; }
  book.pet = pet; book.service = book.touchUp.service; book.serviceName = "Touch-Up Visit (nails, eyes, ears)"; book.flags = []; book.instant = null;
  box.replaceChildren(stepTitle(pet.name + "'s Touch-Up Visit"),
    bookEl("p", "text-block", "Nail trim and eye and ear cleaning between grooms, one per grooming cycle. Extras are at their regular price. Pick a time that suits you below."));
  showTimes();
}
// ---------- Move an appointment: same pet and service, new time ----------
async function showMove() {
  const box = document.getElementById("book-step");
  const err = document.getElementById("book-error");
  document.getElementById("book-times-area").hidden = true;
  document.getElementById("book-loading").hidden = true;
  if (!book.move.loaded) {
    box.replaceChildren(bookEl("p", "status", "Loading…"));
    let r;
    try { r = await callSystem("site_move_options", { p_code: LINK_CODE, p_appt: book.move.ticket }, 20000); } catch (e) { r = { ok: false }; }
    if (!book.move) return;
    if (!r.ok) {
      box.replaceChildren();
      err.textContent = "Sorry, that appointment can't be moved online. Please call us at (905) 960-2142.";
      err.hidden = false; return;
    }
    book.move.loaded = r;
  }
  const m = book.move.loaded;
  book.pet = m.pet; book.service = m.service.id; book.serviceName = m.service.name; book.instant = null;
  const several = (m.lines || []).length > 1;
  box.replaceChildren(stepTitle("Move " + m.pet.name + "'s " + (several ? "visit" : m.service.name)));
  if (several) {
    // More than one pet or service: the whole visit moves together (Dec 29).
    const list = bookEl("ul", "text-block");
    m.lines.forEach((l) => list.append(bookEl("li", null, l.pet + ": " + l.service)));
    box.append(list, bookEl("p", "text-block", "Everything on this visit moves together."));
  }
  box.append(bookEl("p", "text-block", "Currently: " + m.when + ". Pick a new time below. Your current time stays booked until the new one is confirmed."));
  if (m.sameTime) box.append(bookEl("p", "notice-box", m.sameTime + " also " + (m.sameTime.indexOf(" & ") === -1 ? "has" : "have") + " a visit at this time. That one stays where it is unless you move it too."));
  if (m.feePercent > 0) box.append(bookEl("p", "notice-box", moveFeeText(m)));
  else box.append(bookEl("p", "text-block", "There's no fee to move this visit."));
  showTimes();
}
// Short-notice move (110): the same rule as a cancel, with the exact amount.
function moveFeeText(m) {
  const hours = m.notice === "under24" ? "24" : "48";
  if (m.courtesy) return "This is less than " + hours + " hours' notice. As a one-time courtesy, the " + m.feePercent + "% short-notice fee (" + dollars(m.feeFull) + ") is waived this time. Another short-notice change in the next 12 months carries the full fee.";
  return m.pass
    ? "This is less than " + hours + " hours' notice. Your Life Happens Pass covers the " + m.feePercent + "% short-notice fee (" + dollars(m.feeFull) + "), so there's nothing to pay. Using it now means it isn't available again this year."
    : "This is less than " + hours + " hours' notice, so our cancellation policy's " + m.feePercent + "% short-notice fee applies: " + dollars(m.fee) + " (" + m.feePercent + "% of the visit, plus HST). It's added to your account.";
}
function goStep(step) { book.trail.push(step); rememberBooking(); drawStep(); window.scrollTo(0, 0); }
document.getElementById("book-back").addEventListener("click", function () {
  if (book.touchUp) { book.touchUp = null; document.getElementById("book-times-area").hidden = true; drawStep(); window.scrollTo(0, 0); return; }
  if (book.move || book.vip) { book.move = null; book.vip = null; location.hash = "screen-returning"; return; }
  if (book.trail.length > 1) { book.trail.pop(); rememberBooking(); drawStep(); window.scrollTo(0, 0); }
  else location.hash = "screen-returning";
});
// Big tappable answer buttons.
function choiceButtons(items, onPick, current) {
  const stack = bookEl("div", "button-stack book-choices");
  Object.keys(items).forEach(function (key) {
    const item = typeof items[key] === "string" ? { label: items[key] } : items[key];
    const b = bookEl("button", "pill choice book-choice");
    b.type = "button";
    b.append(bookEl("span", "book-choice-main", item.label));
    if (item.sub) b.append(bookEl("span", "book-choice-sub", item.sub));
    if (current === key) b.setAttribute("aria-pressed", "true");
    b.addEventListener("click", function () { onPick(key); });
    stack.append(b);
  });
  return stack;
}
function stepTitle(text) { const h = bookEl("h3", "book-q", text); h.tabIndex = -1; return h; }

function drawStep() {
  const step = book.trail[book.trail.length - 1];
  const box = document.getElementById("book-step");
  document.getElementById("book-times-area").hidden = true;
  document.getElementById("book-error").hidden = true;
  const pet = book.pet;
  const name = pet ? pet.name : "";
  box.replaceChildren();
  if (step === "housetimes" && !book.house) { book.trail = ["pet"]; return drawStep(); }
  if (book.house && step !== "pet" && step !== "housetimes" && pet) {
    const i = book.house.queue.indexOf(pet.id);
    box.append(bookEl("p", "book-label", "Household visit · pet " + (i + 1) + " of " + book.house.queue.length));
  }

  if (step === "pet") {
    // Household booking (Ellice, Dec 20): tick everyone who's coming, pick each one's visit, then one drop-off time.
    const all = book.options.pets;
    const many = all.length > 1;
    if (book.house) book.house.done = [];
    const picked = book.house ? book.house.queue.slice() : pet ? [pet.id] : [];
    box.append(stepTitle("Who's coming in?"));
    if (many) box.append(bookEl("p", "hint", "Tap everyone who's coming. Pets booked together share one drop-off time."));
    const pets = bookEl("div", "button-stack book-choices");
    const next = bookEl("button", "pill", "NEXT");
    next.type = "button";
    const nextHint = bookEl("p", "hint"); nextHint.hidden = true;
    const refresh = function () {
      next.disabled = !picked.length;
      nextHint.hidden = picked.length <= 3;
      nextHint.textContent = "We can book up to 3 pets together online. For more, please call or text us at (905) 960-2142.";
      if (picked.length > 3) next.disabled = true;
    };
    all.forEach(function (p) {
      const b = bookEl("button", "pill choice book-choice", (p.species === "cat" ? "🐱 " : "🐶 ") + p.name);
      b.type = "button";
      if (picked.indexOf(p.id) !== -1) b.setAttribute("aria-pressed", "true");
      b.addEventListener("click", function () {
        if (!many) {
          if (!book.pet || book.pet.id !== p.id) book.a = {};
          book.house = null; book.pet = p; goStep(p.rabies === "not_vaccinated" ? "rabies" : "want");
          return;
        }
        const i = picked.indexOf(p.id);
        if (i === -1) picked.push(p.id); else picked.splice(i, 1);
        b.setAttribute("aria-pressed", i === -1 ? "true" : "false");
        refresh();
      });
      pets.append(b);
    });
    const add = bookEl("button", "skip", "+ ADD A NEW PET");
    add.type = "button";
    add.addEventListener("click", function () { goStep("addpet"); });
    pets.append(add);
    box.append(pets);
    if (many) {
      next.addEventListener("click", function () {
        if (!picked.length || picked.length > 3) return;
        // Keep the order they appear in, so "pet 1 of 2" matches the list.
        const queue = all.map((p) => p.id).filter((id) => picked.indexOf(id) !== -1);
        if (queue.length === 1) {
          const p = all.find((x) => x.id === queue[0]);
          if (!book.pet || book.pet.id !== p.id) book.a = {};
          book.house = null; book.pet = p; goStep(p.rabies === "not_vaccinated" ? "rabies" : "want");
          return;
        }
        book.house = { queue: queue, done: [] };
        startHousePet();
      });
      refresh();
      box.append(next, nextHint);
    }
    return;
  }

  if (step === "addpet") { drawAddPet(box); return; }

  if (step === "rabies") { drawRabiesStop(box); return; }

  if (step === "want") {
    box.append(stepTitle(isPuppy(pet) ? "What would you like for " + name + "?" : "What kind of visit for " + name + "?"));
    let items;
    if (isPuppy(pet)) {
      box.append(bookEl("p", "text-block", (pet.species === "cat" ? "Kittens" : "Puppies") + " up to 8 months start with our "
        + "Puppies & Kittens 2: a gentle, happy introduction to grooming."));
      const ageNote = bookEl("p", "hint", "From the age on file, " + name + " is about " + Math.max(1, Math.round(pet.months)) + " month" + (Math.round(pet.months) === 1 ? "" : "s") + " old. Not right? ");
      const fix = bookEl("button", "acct-link", "Fix " + name + "'s age");
      fix.type = "button"; fix.addEventListener("click", function () { profilePart = "pets"; location.hash = "screen-profile"; });
      ageNote.append(fix); box.append(ageNote);
      items = { full: { label: "Puppies & Kittens 2", sub: null }, nails: WANTS.nails };
    } else {
      // 109: same as last time (pinned) · 4 kinds of visit · not sure.
      items = Object.assign({}, VISIT_TYPES, { unsure: WANTS.unsure });
      if (pet.lastService) items = Object.assign({ same: { label: "Same as last time", sub: "Last time: " + pet.lastService + " (re-checked for today's weight and price)" } }, items);
      if (touchUpReady(pet) && !book.house) items = Object.assign({ touchup: { label: "Touch-Up Visit", sub: "Nail trim and eye and ear cleaning between grooms" + (book.touchUpInfo.regular ? ", normally starting at " + dollars(book.touchUpInfo.regular) : "") + ": " + dollars(book.touchUpInfo.price) + " plus HST, one per grooming cycle." } }, items);
    }
    box.append(choiceButtons(items, function (key) {
      if (VISIT_OPTIONS[key]) {
        const opts = VISIT_OPTIONS[key][pet.species === "cat" ? "cat" : "dog"];
        if (opts.length === 1) { book.a = { want: opts[0], visit: key }; return goStep(needsCoat() ? "coat" : "concerns"); }
        book.a = { visit: key };
        return goStep("pick");
      }
      if (key === "touchup") { book.touchUp = { pet: pet.id, service: book.touchUpInfo.service, price: book.touchUpInfo.price }; return showTouchUpVisit(); }
      book.a = { want: key, visit: key === "full" ? "full" : undefined };
      if (key === "unsure") return goStep("help");
      if (key === "same") return goStep(needsCoat() ? "coat" : "concerns");
      goStep(needsCoat() ? "coat" : "concerns");
    }, book.a.visit || book.a.want));
    return;
  }

  if (step === "pick") {
    const kind = book.a.visit;
    box.append(stepTitle((VISIT_TITLES[kind] || "Which visit for {pet}?").replace("{pet}", name)));
    const items = {};
    ((VISIT_OPTIONS[kind] || {})[pet.species === "cat" ? "cat" : "dog"] || []).forEach(function (k) {
      items[k] = Object.assign({}, WANTS[k]);
      if (k === "brush" && pet.species === "cat") Object.assign(items[k], { label: "Combing and deshedding", sub: "Thorough combing and deshedding on its own. Not a groom: no bath, no haircut." });
      if (k === "ebb" && pet.species === "cat") items[k].sub = "Nails, thorough combing and deshedding, sanitary trim, eye and ear care, and more";
    });
    box.append(choiceButtons(items, function (key) {
      book.a = { visit: kind, want: key };
      goStep(needsCoat() ? "coat" : "concerns");
    }, book.a.want));
    return;
  }

  if (step === "help") {
    box.append(stepTitle("What's on your mind for " + name + "?"));
    box.append(choiceButtons(HELPS, function (key) {
      book.a.help = key; delete book.a.coat; delete book.a.concerns; delete book.a.concernsDone; delete book.a.lastGroom;
      if (key === "talk") return goStep("result");
      goStep(needsCoat() ? "coat" : "concerns");
    }, book.a.help));
    return;
  }

  if (step === "coat") {
    box.append(stepTitle("Which best describes " + name + "'s coat?"));
    const guess = book.a.coat || guessCoat(pet);
    if (guess && !book.a.coat) box.append(bookEl("p", "hint", "We've highlighted our best guess from the breed. Tap the one that fits."));
    box.append(choiceButtons(COATS[pet.species], function (key) { book.a.coat = key; goStep("concerns"); }, guess));
    return;
  }

  if (step === "concerns") {
    box.append(stepTitle("Anything new with " + name + " right now?"));
    box.append(bookEl("p", "hint", "Tick any that apply. Leave them all blank if nothing's new."));
    box.append(bookEl("p", "honesty-note", HONESTY_NOTE.replaceAll("{pet}", name)));
    const ticks = bookEl("div", "book-ticks");
    const chosen = (book.a.concerns || []).filter((k) => CONCERNS[k]);
    const alaCarte = SINGLE_WANTS.indexOf(effectiveWant()) !== -1 || (book.a.want === "same" && /brushing|combing|matting removal|cleaning|eye and ear|eye trim|paw tidy|sanitary/i.test(book.pet.lastService || ""));
    const nailsOnly = ["nails", "nails_plus"].indexOf(effectiveWant()) !== -1 || (book.a.want === "same" && /nail/i.test(book.pet.lastService || "") && !/extraordinaire|everything but the bath/i.test(book.pet.lastService || ""));
    Object.keys(CONCERNS).filter((k) => !(nailsOnly && k === "matting")).forEach(function (key) {
      const label = bookEl("label", "tick");
      const input = document.createElement("input");
      input.type = "checkbox"; input.value = key; input.checked = chosen.indexOf(key) !== -1;
      label.append(input, bookEl("span", null, key === "matting" && alaCarte ? "More than a small area is tangled or matted" : CONCERNS[key]));
      ticks.append(label);
    });
    box.append(ticks);
    const dwLabel = bookEl("label", "book-label", "Anything you DON'T want for " + name + "? (optional)");
    dwLabel.htmlFor = "book-dontwant";
    const dw = bookEl("textarea"); dw.id = "book-dontwant"; dw.rows = 2; dw.maxLength = 500;
    dw.placeholder = "e.g. no shave, no bandana, no scented products";
    dw.className = "book-textarea"; dw.value = book.a.dontWant || "";
    dw.addEventListener("input", function () { book.a.dontWant = dw.value; rememberBooking(); });
    box.append(dwLabel, dw);
    const next = bookEl("button", "pill", "NEXT");
    next.type = "button";
    next.addEventListener("click", function () {
      book.a.concerns = Array.from(ticks.querySelectorAll("input:checked")).map((i) => i.value);
      book.a.concernsDone = true;
      goStep(needsLastGroom() ? "last" : "result");
    });
    box.append(next);
    return;
  }

  if (step === "last") {
    box.append(stepTitle("When was " + name + "'s last professional groom?"));
    box.append(choiceButtons(LAST_GROOM, function (key) { book.a.lastGroom = key; goStep("result"); }, LAST_GROOM[book.a.lastGroom] ? book.a.lastGroom : null));
    return;
  }

  if (step === "result") { drawResult(box); return; }
  if (step === "times") { drawTimesStep(box); return; }
  if (step === "housetimes") {
    box.append(stepTitle("Pick one drop-off time"));
    box.append(bookEl("p", "hint", "Everyone comes in together at the time you pick."));
    const sum = bookEl("div", "book-pick"); sum.id = "book-house-sum";
    box.append(sum);
    showTimes();
    return;
  }
}
function needsCoat() {
  const w = effectiveWant();
  if (w === "same") return !!book.pet.sameNeedsCoat && !isPuppy(book.pet);   // last groom came from DaySmart, coat not on file yet
  return (w === "full" || w === "bath") && !isPuppy(book.pet);
}
function needsLastGroom() {
  const w = effectiveWant();
  return (w === "full" || w === "bath") && !isPuppy(book.pet) && book.pet.groomDays == null;
}

// ---------- Rabies vaccination required: the same wording everywhere (internal rule: rabies first) ----------
const RABIES_REQUIRED = "We're sorry, we can't offer grooming without a current rabies vaccination, or a note from your vet confirming your pet shouldn't be vaccinated and is healthy enough to be groomed.";
const RABIES_NEXT = "Once that's in place, call or text us and we'll get you booked.";
function rabiesRequiredBlock() {
  const wrap = bookEl("div", "rabies-required");
  const call = bookEl("a", "pill", "CALL (905) 960-2142"); call.href = "tel:+19059602142";
  const text = bookEl("a", "skip", "TEXT US"); text.href = "sms:+19059602142";
  const buttons = bookEl("div", "button-stack"); buttons.append(call, text);
  wrap.append(bookEl("h3", "section-title", "Rabies vaccination required"),
    bookEl("p", "text-block", RABIES_REQUIRED), bookEl("p", "text-block", RABIES_NEXT), buttons);
  return wrap;
}
function drawRabiesStop(box) {
  box.append(rabiesRequiredBlock());
}
async function drawResult(box) {
  box.append(bookEl("p", "status", "Finding the right fit for " + book.pet.name + "…"));
  const a = book.a;
  let r;
  try {
    r = await callSystem("site_recommend", { p: { code: LINK_CODE, pet: book.pet.id, want: a.want, help: a.help || "",
      coat: a.coat || "", concerns: a.concerns || [], lastGroom: a.lastGroom || "" } }, 20000);
  } catch (e) { r = { ok: false }; }
  if (book.trail[book.trail.length - 1] !== "result") return; // they tapped Back while waiting
  box.replaceChildren();
  if (!r.ok && r.error === "rabies") { drawRabiesStop(box); return; }
  if (!r.ok && r.error === "nosame") { book.a = {}; book.trail = ["pet", "want"]; rememberBooking(); drawStep(); return; }
  if (!r.ok) { box.append(bookEl("p", "status", "Sorry, something went wrong. Please try again, or call us at (905) 960-2142.")); return; }
  if (r.outcome === "book") {
    book.service = r.service.id; book.serviceName = r.service.name;
    book.instant = r.instant === undefined ? null : Boolean(r.instant);   // pet rules (paste-in 104)
    box.append(stepTitle("Here's what fits " + book.pet.name));
    const card = bookEl("div", "book-pick");
    card.append(bookEl("p", "book-confirm-title", r.service.name));
    book.flags = (r.flags || []).filter((f) => FLAG_TEXT[f]);
    if (book.flags.length) {
      const note = bookEl("div", "notice-box");
      note.append(bookEl("p", null, "Thanks for letting us know. We'll take a close look at:"));
      const ul = bookEl("ul", "book-reasons");
      book.flags.forEach((f) => ul.append(bookEl("li", null, FLAG_TEXT[f])));
      note.append(ul, bookEl("p", null, "You can still pick a time below. It's sent to us as a request, and we'll confirm it with you before it's booked. Or start with a complimentary meet & greet (up to 15 minutes) for a more accurate estimate."));
      const opts = bookEl("div", "button-stack");
      if (r.consult) {
        const c = bookEl("button", "skip", "BOOK A COMPLIMENTARY MEET & GREET INSTEAD"); c.type = "button";
        c.addEventListener("click", function () { book.service = r.consult.id; book.serviceName = r.consult.name; book.flags = []; book.instant = true; book.house = null; goStep("times"); });
        opts.append(c);
      }
      opts.append(callMeButton());
      note.append(opts);
      card.append(note);
    } else if (r.newToUs && r.rule === "end_of_day") {
      // New to us (paste-in 104): an estimate until we meet them, with a free meet & greet always on offer.
      const note = bookEl("div", "notice-box");
      note.append(bookEl("p", null, NEW_PET_NOTE.replaceAll("{pet}", book.pet.name)));
      if (r.consult) {
        const c = bookEl("button", "skip", "BOOK A COMPLIMENTARY MEET & GREET INSTEAD"); c.type = "button";
        c.addEventListener("click", function () { book.service = r.consult.id; book.serviceName = r.consult.name; book.flags = []; book.instant = true; book.house = null; goStep("times"); });
        note.append(c);
      }
      card.append(note);
    }
    // 109: friendly suggestions, never a block.
    const switchFull = function (label) {
      const b = bookEl("button", "skip", label); b.type = "button";
      b.addEventListener("click", function () {
        book.a = { want: "full", visit: "full", concerns: book.a.concerns, concernsDone: book.a.concernsDone, dontWant: book.a.dontWant };
        book.trail = ["pet", "want"]; goStep(needsCoat() ? "coat" : "concerns");
      });
      return b;
    };
    if (r.suggestFull) {
      const note = bookEl("div", "notice-box");
      note.append(bookEl("p", null, "When more than a small area is tangled or matted, a Full service is usually the gentlest, safest way to get " + book.pet.name + " comfortable again. You can still book this visit, or switch."),
        switchFull("SWITCH TO FULL SERVICE"), callMeButton());
      card.append(note);
    } else if (r.cheaperFull) {
      const note = bookEl("p", "hint", "Full service may suit " + book.pet.name + " better: starting at " + dollars(r.cheaperFull.price) + " plus HST (" + r.cheaperFull.name + "). ");
      note.append(switchFull("Switch to Full service"));
      card.append(note);
    }
    card.append(bookEl("p", "hint", "Estimates are shown with each time, before you book."));
    box.append(card);
    if (book.house) { box.append(houseNextButton()); return; }
    showTimes();
    return;
  }
  // Any doubt: a look first.
  box.append(stepTitle("Let's take a quick look first"));
  if (book.house) box.append(bookEl("p", "notice-box", "Because " + book.pet.name + " needs a look first, we can't book everyone together online. You can book " + book.pet.name + "'s look below on its own, or request a call and we'll plan the visit with you."));
  box.append(bookEl("p", "text-block", "So we can plan the safest, most comfortable visit for " + book.pet.name + ":"));
  const ul = bookEl("ul", "book-reasons");
  (r.reasons || []).forEach((k) => ul.append(bookEl("li", null, REASONS[k] || REASONS.talk)));
  box.append(ul);
  const stack = bookEl("div", "button-stack");
  // Two kinds of consultation: the client always chooses.
  const pick = function (svc, label, cls, hint) {
    const c = bookEl("button", cls, label); c.type = "button";
    c.addEventListener("click", function () { book.service = svc.id; book.serviceName = svc.name; book.flags = []; book.instant = true; book.house = null; goStep("times"); });
    return [c, bookEl("p", "hint", hint)];
  };
  const specialistFirst = (r.reasons || []).some(function (k) { return k === "matting" || k === "matted_cat" || k === "coat" || k === "long_time" || k === "long_new"; });
  const free = r.consult ? pick(r.consult, "BOOK A COMPLIMENTARY MEET & GREET", specialistFirst ? "skip" : "pill",
    "Up to 15 minutes, free: a quick hello, a look at " + book.pet.name + "'s coat, and your questions answered.") : [];
  const spec = r.specialist ? pick(r.specialist, "BOOK A SKIN AND COAT CONSULTATION", specialistFirst ? "pill" : "skip",
    "About " + r.specialist.minutes + " minutes, " + dollars(r.specialist.price) + " plus HST: we assess skin and coat, talk through your goals and what's realistic, and you leave with a written care plan and estimate. It's its own service, separate from the groom.") : [];
  (specialistFirst ? spec.concat(free) : free.concat(spec)).forEach(function (n) { stack.append(n); });
  stack.append(callMeButton());
  box.append(stack);
}
function drawTimesStep(box) {
  box.append(stepTitle(book.serviceName + " for " + book.pet.name));
  showTimes();
}
// Household booking: save this pet's choice, then the next pet or the shared times.
function houseNextButton() {
  const h = book.house;
  const idx = h.queue.indexOf(book.pet.id);
  h.done = h.done.slice(0, idx);
  const last = idx + 1 >= h.queue.length;
  const nextPet = last ? null : book.options.pets.find((p) => p.id === h.queue[idx + 1]);
  const b = bookEl("button", "pill", last ? "SEE TIMES FOR EVERYONE" : "NEXT: " + nextPet.name.toUpperCase());
  b.type = "button";
  b.addEventListener("click", function () {
    h.done = h.done.slice(0, idx);
    h.done.push({ pet: book.pet.id, name: book.pet.name, species: book.pet.species, service: book.service, serviceName: book.serviceName,
      flags: (book.flags || []).slice(), instant: book.instant != null ? book.instant : book.pet.seen,
      answers: answersText(), dontWant: (book.a.dontWant || "").trim(), lastGroom: book.a.lastGroom || "" });
    if (last) goStep("housetimes"); else startHousePet();
  });
  return b;
}
function startHousePet() {
  const h = book.house;
  book.pet = book.options.pets.find((p) => p.id === h.queue[h.done.length]);
  book.a = {}; book.flags = []; book.instant = null; book.service = null; book.serviceName = "";
  book.trail = ["pet", book.pet.rabies === "not_vaccinated" ? "rabies" : "want"];
  rememberBooking(); drawStep(); window.scrollTo(0, 0);
}
function houseActive() { return book.house && !book.move && book.trail[book.trail.length - 1] === "housetimes" ? book.house : null; }
// One tap: we call them, with everything they've answered so far.
function callMeButton() {
  const b = bookEl("button", "skip", "REQUEST A CALL INSTEAD");
  b.type = "button";
  b.addEventListener("click", async function () {
    b.disabled = true; b.textContent = "Sending…";
    let r;
    try { r = await callSystem("site_call_me", { p: { code: LINK_CODE, pet: book.pet ? book.pet.name : "", answers: answersText() } }, 20000); } catch (e) { r = { ok: false }; }
    if (!r.ok) { b.disabled = false; b.textContent = "REQUEST A CALL INSTEAD"; document.getElementById("book-error").textContent = "Sorry, that didn't send. Please call us at (905) 960-2142."; document.getElementById("book-error").hidden = false; return; }
    finishBooking([bookEl("p", "book-confirm-title", "✓ Call requested!"),
      bookEl("p", null, "We'll call you soon. Everything you told us came through, so there's no need to repeat it.")]);
  });
  return b;
}
function clearHouse() { try { book.house = null; } catch (e) { /* booking not set up yet */ } }
function finishBooking(parts) {
  saveDraft("book", null); saveDraft("addpet", null);
  refreshHomeLater = true;
  book.trail = ["pet"]; book.a = {}; book.options = null; book.vip = null; book.touchUp = null; book.house = null;
  const box = document.getElementById("book-step");
  const done = bookEl("div", "book-confirm");
  done.append(...parts.filter(Boolean));
  const home = bookEl("button", "pill", "BACK TO MY PAGE");
  home.type = "button";
  home.addEventListener("click", function () { location.hash = "screen-returning"; });
  done.append(home);
  box.replaceChildren(done);
  document.getElementById("book-times-area").hidden = true;
  window.scrollTo(0, 0);
}

// Last week the time finder may show: 2 months ahead, or a week past a next-year visit being moved (Dec 20).
function lastFrom() {
  const last = book.move && book.move.loaded && book.move.loaded.lastDay;
  return last && last > isoDay(60) ? addIsoDays(last, -6) : isoDay(54);
}
function showTimes() {
  document.getElementById("book-times-area").hidden = false;
  // Moving a visit from next year's schedule opens on that visit's own week (Dec 20).
  book.from = (book.move && book.move.loaded && book.move.loaded.windowFrom) || isoDay(0);
  loadTimes(true);
}
document.getElementById("book-prev").addEventListener("click", function () { if (book.from > isoDay(0)) { book.from = addIsoDays(book.from, -7); if (book.from < isoDay(0)) book.from = isoDay(0); loadTimes(); } });
document.getElementById("book-next").addEventListener("click", function () { if (book.from < lastFrom()) { book.from = addIsoDays(book.from, 7); loadTimes(true); } });

// skipAhead: a week with no times moves on to the next week with openings (Ellice, Dec 6), instead of
// showing an empty week. Earlier only goes back one week, as asked.
let timesRequest = 0;
async function loadTimes(skipAhead, startedFrom) {
  const ask = ++timesRequest;
  const firstWeek = startedFrom || book.from;
  const box = document.getElementById("book-days");
  document.getElementById("book-confirm").hidden = true;
  box.replaceChildren(bookEl("p", "status", "Finding open times…"));
  document.getElementById("book-prev").disabled = book.from <= isoDay(0);
  document.getElementById("book-range").textContent = dayLabel.format(new Date(book.from + "T12:00:00Z")) + " – " + dayLabel.format(new Date(addIsoDays(book.from, 6) + "T12:00:00Z"));
  let r;
  const q = { p_code: LINK_CODE, p_pet: book.pet.id, p_service: book.service, p_from: book.from, p_days: 7 };
  const house = houseActive();
  if (house) {
    try {
      r = await callSystem("site_household_times", { p: { code: LINK_CODE, pets: house.done.map((x) => ({ pet: x.pet, service: x.service })), from: book.from, days: 7 } }, 30000);
    } catch (e) { r = { ok: false }; }
    if (ask !== timesRequest) return;
    if (!r.ok && ["call", "service", "too_many", "rabies"].indexOf(r.error) !== -1) {
      box.replaceChildren(bookEl("p", "status", r.error === "rabies" ? RABIES_REQUIRED + " " + RABIES_NEXT
        : "We can't book these visits together online. Please book each pet on its own, or request a call and we'll plan it with you."), callMeButton());
      return;
    }
    if (r.ok) { house.info = r; drawHouseSummary(r); }
  } else try {
    // Flagged answers never get a late end-of-day spot (paste-in 88); before 88 runs, ask the usual way.
    r = await callSystem("site_available_flagged", Object.assign({ p_flagged: Boolean(book.flags && book.flags.length) },
      book.move && book.move.ticket ? { p_move: book.move.ticket } : {}, q), 30000);   // 110: moving = same groomer, move estimate
    if (r && r.ok === undefined && r.code) r = await callSystem("site_available", q, 30000);
  } catch (e) { r = { ok: false }; }
  if (house) r.best = [];
  if (ask !== timesRequest) return; // a newer search started (Earlier/Later/Back)
  if (!r.ok) { box.replaceChildren(bookEl("p", "status", "Sorry, we couldn't load times. Please try again.")); return; }
  const open = r.days.filter((d) => d.times.length);
  if (!open.length && skipAhead && book.from < lastFrom()) {
    book.from = addIsoDays(book.from, 7);
    return loadTimes(true, firstWeek);
  }
  if (!open.length) {
    box.replaceChildren(bookEl("p", "status", skipAhead
      ? "We don't have an open time for this in the next 2 months. Call or text us and we'll find a spot for you."
      : "No open times this week. Tap \"Later\" to see the next week."), callMeButton());
    return;
  }
  const skipped = book.from !== firstWeek
    ? [bookEl("p", "hint", "Next openings start " + dayLabel.format(new Date(open[0].date + "T12:00:00Z")) + ".")] : [];
  // Suggested times (Dec 10): the best few for the pet and our schedule, shown first. Not for moves (same groomer rules).
  let best = book.move ? [] : (r.best || []);
  const bestSet = new Set(best.map((b) => b.time));
  const timeButton = function (d, t, starred) {
    const b = bookEl("button", "book-time" + (starred ? " best" : ""), (starred ? "⭐ " : "") + timeLabel(t.slice(11)));
    b.type = "button";
    b.dataset.suggested = starred ? "1" : "";
    b.addEventListener("click", function () { pickBookTime(d, t, b); });
    return b;
  };
  const parts = [...skipped];
  if (best.length) {
    const pick = bookEl("div", "book-best");
    pick.append(bookEl("div", "book-day-name", "⭐ Suggested times"),
      bookEl("p", "hint", "Our top picks for " + book.pet.name + ". Any time below works too."));
    const row = bookEl("div", "book-times");
    best.forEach(function (b) {
      const d = open.find((x) => x.date === b.date);
      if (!d) return;
      const btn = timeButton(d, b.time, true);
      btn.textContent = "⭐ " + dayLabel.format(new Date(d.date + "T12:00:00Z")) + ", " + timeLabel(b.time.slice(11));
      row.append(btn);
    });
    pick.append(row);
    parts.push(pick, bookEl("p", "book-label", "All open times"));
  }
  parts.push(...open.map(function (d) {
    const day = bookEl("div", "book-day");
    day.append(bookEl("div", "book-day-name", dayLabel.format(new Date(d.date + "T12:00:00Z"))));
    const times = bookEl("div", "book-times");
    d.times.forEach(function (t) { times.append(timeButton(d, t, bestSet.has(t))); });
    day.append(times);
    return day;
  }));
  // Always a way forward: no time that works → we find one together.
  if (!book.move) {
    const help = bookEl("div", "book-help");
    help.append(bookEl("p", "hint", "Don't see a time that works? Tap \"Later\" for more weeks, or request a call and we'll find one with you."), callMeButton());
    parts.push(help);
  }
  box.replaceChildren(...parts);
}
function pickBookTime(day, t, button) {
  document.querySelectorAll(".book-time.on").forEach((b) => b.classList.remove("on"));
  button.classList.add("on");
  book.suggested = button.dataset.suggested === "1";
  if (book.move) return pickMoveTime(day, t);
  if (houseActive()) return pickHouseTime(day, t);
  // Instant or a request: the server's pet rules decide (paste-in 104); before 104 runs, only pets we've seen.
  const fees = book.options.fees || [];
  const instant = book.options.mode !== "approve" && (book.instant != null ? book.instant : book.pet.seen) && !(book.flags && book.flags.length) && fees.length < 2;
  const box = document.getElementById("book-confirm");
  const notes = bookEl("textarea"); notes.rows = 2; notes.maxLength = 500; notes.placeholder = "Anything else we should know? (optional)";
  const label = instant ? "BOOK IT" : "SEND BOOKING REQUEST";
  const go = bookEl("button", "pill", label);
  go.type = "button";
  const msg = bookEl("p", "status"); msg.hidden = true;
  let ack = null, ackLabel = null;
  if (book.flags && book.flags.length) {
    ackLabel = bookEl("label", "tick ack-tick"); ack = document.createElement("input"); ack.type = "checkbox";
    // Say "request" for a new style, "concerns" for everything else, both when both are ticked (Ellice, Dec 14).
    const asked = book.flags.indexOf("different") !== -1, worried = book.flags.some(function (f) { return f !== "different"; });
    const above = asked && worried ? "the concerns and request above may limit or change what can be safely done on the day"
      : asked ? "my request above may limit or change what can be done on the day"
      : "the concerns above may limit what can be safely done on the day";
    ackLabel.append(ack, bookEl("span", null, "I understand my pet's price may be higher than this estimate, and that " + above + ". A complimentary meet & greet is available first if I'd prefer."));
  }
  // Fees owing (paste-in 103): shown and ticked before booking. 2 or more = we look at it first.
  let feeBox = null, feeAck = null;
  if (fees.length) {
    const feeTotal = fees.reduce((t, f) => t + Number(f.amount), 0);
    feeBox = bookEl("div", "notice-box");
    feeBox.append(bookEl("p", null, fees.length === 1
      ? "You have a " + fees[0].what.toLowerCase() + " of " + dollars(fees[0].amount) + " (from " + fees[0].date + "). It will be added to this visit."
      : "You have " + fees.length + " fees owing, " + dollars(feeTotal) + " in total. They will be added to this visit, and we'll confirm your booking with you shortly."));
    const l = bookEl("label", "tick ack-tick"); feeAck = document.createElement("input"); feeAck.type = "checkbox";
    l.append(feeAck, bookEl("span", null, "I understand " + (fees.length === 1 ? "this fee is" : "these fees are") + " added to this visit."));
    feeBox.append(l);
  }
  // Catch-up / Reset pricing (110): shown and ticked before booking.
  let timingAck = null, timingLabel = null;
  if (!book.vip && day.timing && day.estimate != null) {
    timingLabel = bookEl("label", "tick ack-tick"); timingAck = document.createElement("input"); timingAck.type = "checkbox";
    timingLabel.append(timingAck, bookEl("span", null, "I understand " + book.pet.name + "'s estimate includes " + day.timing + " pricing, as it's been a while since the last visit."));
  }
  const earlier = bookEl("label", "tick");
  const earlierBox = document.createElement("input"); earlierBox.type = "checkbox";
  earlier.append(earlierBox, bookEl("span", null, "Let me know if an earlier time opens up"));
  box.replaceChildren(...[
    bookEl("p", "book-confirm-title", (book.pet.species === "cat" ? "🐱 " : "🐶 ") + book.pet.name + " · " + book.serviceName),
    bookEl("p", null, dayLabel.format(new Date(day.date + "T12:00:00Z")) + " at " + timeLabel(t.slice(11))),
    book.vip ? bookEl("p", null, "Free: a VIP thank-you 💜")
    : book.touchUp ? bookEl("p", null, "Touch-Up Visit: " + dollars(book.touchUp.price) + " plus HST.")
    : day.estimate == null
      ? bookEl("p", null, "Estimate: Shauntra or Ellice will confirm " + book.pet.name + "'s estimate with you before the visit.")
      : Number(day.estimate) === 0 ? bookEl("p", null, "This visit is free.")
      : bookEl("p", null, "Estimate: starting at " + dollars(day.estimate) + " plus HST" + (day.timing ? " (" + day.timing + " pricing, as it's been a while since the last visit)" : "") + ". Estimates are subject to change based on condition."),
    // 107: monthly services off a year plan show what the program price would be (never blocks booking).
    !book.vip && !(book.move && book.move.loaded && book.move.loaded.keepsPrice) && day.estimate != null && day.priceRule === "regular" && day.programPrice != null && Number(day.programPrice) < Number(day.estimate)
      ? bookEl("p", "hint", "On a routine annual schedule, this visit starts at " + dollars(day.programPrice) + " plus HST. Routine schedules are the best way to keep costs low and predictable.")
      : null,
    notes, timingLabel, ackLabel, feeBox, earlier, go, msg].filter(Boolean));   // empty parts left out (a null would show as text)
  box.hidden = false;
  box.scrollIntoView({ behavior: "smooth", block: "center" });
  go.addEventListener("click", async function () {
    if (ack && !ack.checked) { msg.textContent = "Please tick the box about pricing and limitations first."; msg.hidden = false; return; }
    if (feeAck && !feeAck.checked) { msg.textContent = "Please tick the box about the fee first."; msg.hidden = false; return; }
    if (timingAck && !timingAck.checked) { msg.textContent = "Please tick the box about the estimate first."; msg.hidden = false; return; }
    go.disabled = true; go.textContent = "Sending…";
    let r;
    const p = { code: LINK_CODE, pet: book.pet.id, service: book.service, start: t, notes: notes.value.trim(), answers: answersText(), dontWant: (book.a.dontWant || "").trim(), earlier: earlierBox.checked,
      flagged: Boolean(book.flags && book.flags.length), acknowledged: Boolean(ack && ack.checked), flagText: (book.flags || []).map((f) => FLAG_TEXT[f]).join("; "), vip: Boolean(book.vip), suggested: Boolean(book.suggested), feesOk: Boolean(feeAck && feeAck.checked), timingOk: Boolean(timingAck && timingAck.checked), lastGroom: book.a.lastGroom || "" };
    try {
      r = await callSystem("site_book_suggested", { p: p }, 30000);
      // Before paste-in 87 runs, that step doesn't exist yet: book the usual way.
      if (r && r.ok === undefined && r.code) r = await callSystem("site_book", { p: p }, 30000);
    } catch (e) { r = { ok: false }; }
    if (!r.ok) {
      msg.textContent = r.error === "taken" ? "Sorry, that time was just taken. Please pick another."
        : r.error === "rabies" ? RABIES_REQUIRED + " " + RABIES_NEXT
        : r.error === "blocked" ? BLOCKED_NOTE
        : r.error === "noshow_fee" ? "There's a missed-appointment fee to pay before booking. Please text or call us at (905) 960-2142."
        : r.error === "fees" ? "Your fees owing just changed. Please go back and pick the time again."
        : r.error === "vip" ? "This complimentary Touch-Up Visit has already been booked or used. The next one opens after the next groom."
        : r.error === "touch_up" ? (r.status === "used" ? "A Touch-Up Visit is already booked or done for this grooming cycle. The next one opens after the next groom."
            : "Touch-Up Visits are for pets on a full-service annual schedule. Please text us if you have questions: (905) 960-2142.")
        : r.error === "timing" ? "The estimate for this time includes " + (r.timing || "Catch-up") + " pricing (starting at " + dollars(r.estimate) + " plus HST). Please pick the time again to see it and tick the box."
        : "Sorry, that didn't go through. Please try again or call us.";
      msg.hidden = false; go.disabled = false; go.textContent = label;
      if (r.error === "taken") loadTimes();
      if (r.error === "fees") book.options = null;
      return;
    }
    finishBooking([
      bookEl("p", "book-confirm-title", r.status === "booked" ? "✓ You're booked!" : "✓ Request sent!"),
      bookEl("p", null, r.pet + " · " + r.service + ", " + r.when + "."),
      bookEl("p", null, r.status === "booked" ? "See you then! It's on your appointments now." : "We'll confirm it shortly. You'll see the answer under Notifications on your page."),
      bookEl("p", "hint", "Anything you'd like us to see first? Add a note or photo under My details & pets."),
      arrivingBox(r.pet)]);
  });
}

// Household booking: who's coming, each pet's visit and estimate (for the first day shown).
function drawHouseSummary(r) {
  const sum = document.getElementById("book-house-sum");
  if (!sum) return;
  const lines = (r.pets || []).map(function (x) {
    const d = book.house.done.find((y) => y.pet === x.pet) || {};
    return bookEl("p", null, (d.species === "cat" ? "🐱 " : "🐶 ") + x.name + " · " + x.service
      + (x.estimate == null ? " · estimate confirmed before the visit" : " · starting at " + dollars(x.estimate) + " plus HST")
      + (x.timing ? " (" + x.timing + " pricing)" : ""));
  });
  sum.replaceChildren(...[...lines,
    r.estimate != null ? bookEl("p", "book-confirm-title", "Together: starting at " + dollars(r.estimate) + " plus HST") : null,
    bookEl("p", "hint", "Estimates are subject to change based on condition.")].filter(Boolean));
}
function pickHouseTime(day, t) {
  const h = book.house;
  const info = h.info || { pets: [] };
  const names = h.done.map((x) => x.name);
  const together = names.length > 1 ? names.slice(0, -1).join(", ") + " and " + names[names.length - 1] : names[0];
  const fees = book.options.fees || [];
  const flagged = h.done.filter((x) => x.flags.length);
  const instant = book.options.mode !== "approve" && !flagged.length && fees.length < 2 && h.done.every((x) => x.instant);
  const box = document.getElementById("book-confirm");
  const notes = bookEl("textarea"); notes.rows = 2; notes.maxLength = 500; notes.placeholder = "Anything else we should know? (optional)";
  const label = instant ? "BOOK IT" : "SEND BOOKING REQUEST";
  const go = bookEl("button", "pill", label); go.type = "button";
  const msg = bookEl("p", "status"); msg.hidden = true;
  let ack = null, ackLabel = null;
  if (flagged.length) {
    ackLabel = bookEl("label", "tick ack-tick"); ack = document.createElement("input"); ack.type = "checkbox";
    ackLabel.append(ack, bookEl("span", null, "I understand prices may be higher than these estimates, and that what I told you about "
      + flagged.map((x) => x.name).join(" and ") + " may limit or change what can be safely done on the day. A complimentary meet & greet is available first if I'd prefer."));
  }
  let feeBox = null, feeAck = null;
  if (fees.length) {
    const feeTotal = fees.reduce((s, f) => s + Number(f.amount), 0);
    feeBox = bookEl("div", "notice-box");
    feeBox.append(bookEl("p", null, fees.length === 1
      ? "You have a " + fees[0].what.toLowerCase() + " of " + dollars(fees[0].amount) + " (from " + fees[0].date + "). It will be added to this visit."
      : "You have " + fees.length + " fees owing, " + dollars(feeTotal) + " in total. They will be added to this visit, and we'll confirm your booking with you shortly."));
    const l = bookEl("label", "tick ack-tick"); feeAck = document.createElement("input"); feeAck.type = "checkbox";
    l.append(feeAck, bookEl("span", null, "I understand " + (fees.length === 1 ? "this fee is" : "these fees are") + " added to this visit."));
    feeBox.append(l);
  }
  const late = info.pets.filter((x) => x.timing);
  let timingAck = null, timingLabel = null;
  if (late.length) {
    timingLabel = bookEl("label", "tick ack-tick"); timingAck = document.createElement("input"); timingAck.type = "checkbox";
    timingLabel.append(timingAck, bookEl("span", null, "I understand the estimate for " + late.map((x) => x.name + " includes " + x.timing).join(", and ")
      + " pricing, as it's been a while since the last visit."));
  }
  const earlier = bookEl("label", "tick");
  const earlierBox = document.createElement("input"); earlierBox.type = "checkbox";
  earlier.append(earlierBox, bookEl("span", null, "Let me know if an earlier time opens up"));
  const list = bookEl("div");
  info.pets.forEach(function (x) {
    const d = h.done.find((y) => y.pet === x.pet) || {};
    list.append(bookEl("p", null, (d.species === "cat" ? "🐱 " : "🐶 ") + x.name + " · " + x.service
      + (x.estimate == null ? ": we'll confirm the estimate with you before the visit." : ": starting at " + dollars(x.estimate) + " plus HST.")));
  });
  box.replaceChildren(...[
    bookEl("p", "book-confirm-title", together + ", together"),
    bookEl("p", null, "Drop-off: " + dayLabel.format(new Date(day.date + "T12:00:00Z")) + " at " + timeLabel(t.slice(11))),
    list,
    bookEl("p", "hint", "Estimates are subject to change based on condition."),
    notes, timingLabel, ackLabel, feeBox, earlier, go, msg].filter(Boolean));
  box.hidden = false;
  box.scrollIntoView({ behavior: "smooth", block: "center" });
  go.addEventListener("click", async function () {
    if (ack && !ack.checked) { msg.textContent = "Please tick the box about pricing and limitations first."; msg.hidden = false; return; }
    if (feeAck && !feeAck.checked) { msg.textContent = "Please tick the box about the fee first."; msg.hidden = false; return; }
    if (timingAck && !timingAck.checked) { msg.textContent = "Please tick the box about the estimate first."; msg.hidden = false; return; }
    go.disabled = true; go.textContent = "Sending…";
    const p = { code: LINK_CODE, start: t, notes: notes.value.trim(), earlier: earlierBox.checked,
      feesOk: Boolean(feeAck && feeAck.checked), timingOk: Boolean(timingAck && timingAck.checked),
      pets: h.done.map((x) => ({ pet: x.pet, service: x.service, flagged: x.flags.length > 0, answers: x.answers,
        flagText: x.flags.map((f) => FLAG_TEXT[f]).join("; "), lastGroom: x.lastGroom, dontWant: x.dontWant })) };
    let r;
    try { r = await callSystem("site_book_household", { p: p }, 30000); } catch (e) { r = { ok: false }; }
    if (!r.ok) {
      msg.textContent = r.error === "taken" ? "Sorry, that time was just taken. Please pick another."
        : r.error === "rabies" ? RABIES_REQUIRED + " " + RABIES_NEXT
        : r.error === "blocked" ? BLOCKED_NOTE
        : r.error === "noshow_fee" ? "There's a missed-appointment fee to pay before booking. Please text or call us at (905) 960-2142."
        : r.error === "fees" ? "Your fees owing just changed. Please go back and pick the time again."
        : r.error === "timing" ? "The estimate for " + (r.pet || "one of your pets") + " includes " + (r.timing || "Catch-up") + " pricing. Please pick the time again to see it and tick the box."
        : r.error === "call" || r.error === "service" || r.error === "too_many" ? "We can't book these visits together online. Please book each pet on its own, or call us at (905) 960-2142."
        : "Sorry, that didn't go through. Please try again or call us.";
      msg.hidden = false; go.disabled = false; go.textContent = label;
      if (r.error === "taken" || r.error === "timing") loadTimes();
      if (r.error === "fees") book.options = null;
      return;
    }
    finishBooking([
      bookEl("p", "book-confirm-title", r.status === "booked" ? "✓ You're booked!" : "✓ Request sent!"),
      bookEl("p", null, together + ", " + r.when + "."),
      bookEl("p", null, "Please bring everyone in together at that time."),
      bookEl("p", null, r.status === "booked" ? "See you then! It's on your appointments now." : "We'll confirm it shortly. You'll see the answer under Notifications on your page."),
      bookEl("p", "hint", "Anything you'd like us to see first? Add a note or photo under My details & pets."),
      arrivingBox("everyone")]);
  });
}

function pickMoveTime(day, t) {
  const m = book.move.loaded;
  const box = document.getElementById("book-confirm");
  const go = bookEl("button", "pill", "MOVE TO THIS TIME"); go.type = "button";
  const msg = bookEl("p", "status"); msg.hidden = true;
  const parts = [bookEl("p", "book-confirm-title", (new Set((m.lines || []).map((l) => l.species)).size > 1 ? "🐾 " : m.pet.species === "cat" ? "🐱 " : "🐶 ") + m.pet.name + " · " + m.service.name),
    bookEl("p", null, "New time: " + dayLabel.format(new Date(day.date + "T12:00:00Z")) + " at " + timeLabel(t.slice(11)))];
  let ack = null, priceAck = null;
  // 110: the estimate for the new day (a higher one is ticked first; a lower one applies by itself).
  const newPrice = day.estimate != null ? Number(day.estimate) : null;
  if (newPrice != null && m.price != null && newPrice !== Number(m.price)) {
    parts.push(bookEl("p", null, "Estimate for the new time: starting at " + dollars(newPrice) + " plus HST (was " + dollars(m.price) + ")"
      + (day.timing ? ", with " + day.timing + " pricing, as it will have been a while since the last visit" : "") + "."));
  }
  if (newPrice != null && m.price != null && newPrice > Number(m.price)) {
    const label = bookEl("label", "tick ack-tick"); priceAck = document.createElement("input"); priceAck.type = "checkbox";
    label.append(priceAck, bookEl("span", null, "I understand the estimate for the new time is " + dollars(newPrice) + " plus HST."));
    parts.push(label);
  }
  if (m.feePercent > 0) {
    const label = bookEl("label", "tick ack-tick"); ack = document.createElement("input"); ack.type = "checkbox";
    label.append(ack, bookEl("span", null, m.courtesy ? "I understand this is a one-time courtesy."
      : m.pass ? "I understand my Life Happens Pass is used for this move."
      : "I agree to the " + dollars(m.fee) + " short-notice fee being added to my account."));
    parts.push(label);   // the full notice is shown above the times
  }
  box.replaceChildren(...parts, go, msg);
  box.hidden = false;
  box.scrollIntoView({ behavior: "smooth", block: "center" });
  go.addEventListener("click", async function () {
    if ((ack && !ack.checked) || (priceAck && !priceAck.checked)) { msg.textContent = "Please tick the box" + (ack && priceAck ? "es" : "") + " first."; msg.hidden = false; return; }
    go.disabled = true; go.textContent = "Moving…";
    let r;
    try { r = await callSystem("site_move", { p: { code: LINK_CODE, ticket: m.ticket, start: t, acknowledged: Boolean(ack && ack.checked),
      fee: m.feePercent > 0 ? m.fee : 0, price: newPrice } }, 30000); } catch (e) { r = { ok: false }; }
    if (!r.ok) {
      msg.textContent = r.error === "taken" ? "Sorry, that time was just taken. Please pick another."
        : r.error === "fee" || r.error === "price" ? "The fee or estimate just changed. Please pick the time again to see it."
        : "Sorry, that didn't go through. Please try again or call us.";
      msg.hidden = false; go.disabled = false; go.textContent = "MOVE TO THIS TIME";
      if (r.error === "taken") loadTimes();
      if (r.error === "fee" || r.error === "price") { book.move.loaded = null; showMove(); }
      return;
    }
    book.move = null;
    finishBooking([bookEl("p", "book-confirm-title", "✓ Moved!"),
      bookEl("p", null, r.pet + " · " + r.service + ", now " + r.when + "."),
      bookEl("p", null, r.courtesy ? "As a one-time courtesy, the short-notice fee was waived this time."
        : r.pass ? "Your Life Happens Pass covered the short-notice fee."
        : r.fee > 0 ? "The " + dollars(r.fee) + " short-notice fee is on your account." : "Your page shows the new time.")]);
  });
}

// ---------- Add a new pet (same questions as the new-client form) ----------
function drawAddPet(box) {
  box.append(stepTitle("Add a new pet"));
  const form = document.createElement("form");
  form.className = "form book-addpet"; form.noValidate = true;
  const nm = makeInput("ap-name", "text", { maxlength: "60", autocomplete: "off" }, true);
  form.append(field("Pet's name", nm));
  // Dog or cat
  const kind = bookEl("div", "book-ticks");
  kind.append(bookEl("p", "book-label", "Dog or cat?"));
  ["dog", "cat"].forEach(function (sp) {
    const label = bookEl("label", "tick");
    const input = document.createElement("input");
    input.type = "radio"; input.name = "ap-species"; input.id = "ap-species-" + sp; input.value = sp; input.required = true;
    label.append(input, bookEl("span", null, sp === "dog" ? "🐶 Dog" : "🐱 Cat"));
    kind.append(label);
  });
  form.append(kind);
  const rab = bookEl("div", "book-ticks");
  rab.append(bookEl("p", "book-label", "Rabies vaccination up to date?"));
  [["yes", "Yes"], ["no", "No"], ["vet_note", "No, my vet advised against it"]].forEach(function (r) {
    const label = bookEl("label", "tick");
    const input = document.createElement("input");
    input.type = "radio"; input.name = "ap-rabies"; input.id = "ap-rabies-" + r[0]; input.value = r[0]; input.required = true;
    label.append(input, bookEl("span", null, r[1]));
    rab.append(label);
  });
  form.append(rab);
  const vetNote = bookEl("p", "text-block", "We'll need to speak with your vet to confirm, or receive a note from them, that your pet shouldn't be vaccinated and is healthy and well enough to be safely groomed.");
  vetNote.hidden = true;
  form.append(vetNote);
  // Everything after rabies sits in one box: hidden if the answer is "No".
  const apRest = bookEl("div", "ap-rest");
  const breed = comboInput("ap-breed", "breeds", "dog", true);
  apRest.append(field("Breed", breed, "Not listed? Just type it in."));
  const bd = makeInput("ap-birth", "date", {}, false); bd.max = new Date().toISOString().slice(0, 10);
  apRest.append(field("Birthday (or approximate age in years below)", bd));
  apRest.append(field("Approximate age (years)", makeInput("ap-years", "number", { min: "0", max: "35", step: "0.5", inputmode: "decimal" }), "Fill in the birthday OR the approximate age."));
  apRest.append(field("Weight (lb)", makeInput("ap-weight", "number", { min: "0.5", max: "250", step: "0.1", inputmode: "decimal" }, true)));
  apRest.append(field("Veterinary clinic", comboInput("ap-vet", "vets", null, true), "Not listed? Just type it in."));
  form.append(apRest);
  const save = bookEl("button", "pill", "ADD PET");
  save.type = "submit";
  const err = bookEl("p", "status"); err.hidden = true;
  form.append(save, err);
  box.append(form);

  restoreBoxes(form, "addpet");
  rememberBoxes(form, "addpet");
  const syncSpecies = function () {
    const cat = document.getElementById("ap-species-cat").checked;
    breed.dataset.species = cat ? "cat" : "dog";
    vetNote.hidden = !document.getElementById("ap-rabies-vet_note").checked;
    const no = document.getElementById("ap-rabies-no").checked;
    apRest.hidden = no;
    apRest.querySelectorAll("input").forEach(function (f) { if (no) { if (f.required) f.dataset.wasRequired = "1"; f.required = false; } else if (f.dataset.wasRequired) f.required = true; });
    let stop = form.querySelector(".rabies-required");
    if (no && !stop) { stop = rabiesRequiredBlock(); form.insertBefore(stop, apRest); }
    if (!no && stop) stop.remove();
    save.hidden = no;
  };
  form.addEventListener("change", syncSpecies);
  syncSpecies();
  setUpCombos();

  form.addEventListener("submit", async function (event) {
    event.preventDefault();
    err.hidden = true;
    if (!form.reportValidity()) return;
    const v = (id) => document.getElementById(id).value.trim();
    if (!v("ap-birth") && !v("ap-years")) { err.textContent = "Please add the birthday or approximate age."; err.hidden = false; return; }
    // Both filled in: the approximate age wins and the birthday is cleared.
    if (v("ap-birth") && v("ap-years")) document.getElementById("ap-birth").value = "";
    const rabies = (form.querySelector("input[name=ap-rabies]:checked") || {}).value;
    if (rabies === "no") {
      // Same answer as the new-client form.
      box.replaceChildren(rabiesRequiredBlock());
      return;
    }
    save.disabled = true; save.textContent = "Saving…";
    let r;
    try {
      r = await callSystem("site_add_pet", { p: { code: LINK_CODE, name: v("ap-name"), species: form.querySelector("input[name=ap-species]:checked").value,
        breed: v("ap-breed"), birthDate: v("ap-birth"), ageYears: v("ap-years"), weight: v("ap-weight"), vet: v("ap-vet"), rabies: rabies } }, 20000);
    } catch (e) { r = { ok: false }; }
    save.disabled = false; save.textContent = "ADD PET";
    if (!r.ok) {
      err.textContent = r.error === "missing" ? "Please fill in every box." : r.error === "toomany" ? "Please call us to add more pets." : "Sorry, that didn't save. Please try again.";
      err.hidden = false; return;
    }
    saveDraft("addpet", null);
    book.options.pets.push(r.pet);
    book.pet = r.pet; book.a = {};
    book.trail = ["pet", "want"];  // Back from here goes to the pet list, not the form again
    refreshHomeLater = true;
    rememberBooking(); drawStep(); window.scrollTo(0, 0);
  });
}

// ---------------- Me / My pets (change anything, any time) ----------------
let profile = null;
let profilePart = "me";  // which tab: "me" (their details) or "pets"
async function showProfile() {
  const form = document.getElementById("profile-form");
  const msg = document.getElementById("profile-msg");
  msg.hidden = true;
  document.getElementById("profile-loading").hidden = false;
  form.hidden = true;
  try { profile = await callSystem("site_profile", { p_code: LINK_CODE }, 20000); } catch (e) { profile = { ok: false }; }
  document.getElementById("profile-loading").hidden = true;
  if (!profile.ok) { msg.textContent = "Sorry, we couldn't load your details. Please try again."; msg.hidden = false; form.hidden = false; return; }
  parkPrefsForm();
  const box = document.getElementById("profile-fields");
  box.replaceChildren();
  const pluralPets = profile.pets.length === 1 ? "Your pet" : "Your pets";
  document.getElementById("profile-title").textContent = profilePart === "pets" ? pluralPets : "My details";
  // The tab always says "Pets" (one name per thing, Dec 14); the heading says "Your pet" / "Your pets".
  const meBox = document.createElement("div"); meBox.hidden = profilePart !== "me";
  const petsBox = document.createElement("div"); petsBox.hidden = profilePart !== "pets";
  // Only the open tab's boxes are on the page (so the other tab's boxes can't block saving).
  box.append(profilePart === "pets" ? petsBox : meBox);
  { const box = meBox;
  if (profile.card) box.append(familyCard());
  if (profile.callMe !== undefined) { const callCard = bookEl("div", "texts-card"); box.append(callCard); drawCallMeCard(callCard); }
  const ph = phoneInput("pf-phone", true); ph.value = profile.phone; box.append(field("Phone number", ph));
  const em = makeInput("pf-email", "email", { maxlength: "200", autocomplete: "email" }, true); em.value = profile.email;
  box.append(field("Email", em, "This is also the email you sign in with."));
  const ad = addressInput("pf-address"); ad.value = profile.address;
  box.append(field("Home address", ad));
  box.append(bookEl("p", "hint", "Emergency contact on file: " + (profile.emergency || "none")));
  box.append(field("New emergency contact's name (only to change it)", makeInput("pf-emergency-name", "text", { maxlength: "150" }, false)));
  box.append(field("New emergency contact's phone", phoneInput("pf-emergency-phone", false)));
  const textsCard = document.createElement("div"); textsCard.className = "texts-card";
  box.append(textsCard); drawTextsCard(textsCard);
  const callFirst = bookEl("div", "texts-card"); box.append(callFirst); drawPrefersCallCard(callFirst);
  const photoCard = document.createElement("div"); photoCard.className = "texts-card";
  box.append(photoCard); drawPhotoCard(photoCard);
  if (profile.pickupPeople) { const pickCard = bookEl("div", "texts-card"); box.append(pickCard); drawPickupPeopleCard(pickCard); }
  }
  { const box = petsBox;
  if (!profile.pets.length) box.append(bookEl("p", "text-block", "No pets on file yet. Add one when you book."));
  else drawPetProfile(box);
  }
  setUpCombos();
  syncProfileSave();
  form.hidden = false;
  loadUploads();
}

// ---------- Pet profile (Dec 20, Ellice's OK on the plan + mock-ups) ----------
// One pet at a time: switcher, profile card, then tabs. The Health tab holds the details form
// (breed, weight, birthday, vet, rabies) that the page's Save button sends, as before.
// Every pet gets the same look; the family picks the banner. No cat vs dog pattern (Ellice, Dec 19).
let profilePetId = null;
let profileTab = "about";
// Banners (round 3, Dec 20): 12 patterns, any of them for any pet (no cat vs dog look), in the family's colour.
const PET_BANNERS = [["spots", "Spots"], ["paws", "Paw prints"], ["beans", "Little beans"], ["bones", "Bones"], ["fish", "Fish"], ["yarn", "Yarn"],
  ["balls", "Tennis balls"], ["hearts", "Hearts"], ["stars", "Stars"], ["peekcat", "Peek-a-boo cat"], ["peekpup", "Peek-a-boo pup"], ["plain", "Plain"]];
// Every colour the database accepts; BANNER_OFFER is the set the screens offer.
const BANNER_COLOURS = { red: ["Red", "#d60613"], black: ["Black", "#111111"], purple: ["Purple", "#6b2fa0"], darkred: ["Dark red", "#a8040f"],
  plum: ["Plum", "#5b1f5e"], lavender: ["Lavender", "#8f72bf"], grey: ["Grey", "#6b6b70"], navy: ["Navy", "#1f3a68"], teal: ["Teal", "#0f766e"],
  green: ["Green", "#2f7d32"], orange: ["Orange", "#d9640a"], gold: ["Gold", "#b8860b"], brown: ["Brown", "#7a4a24"],
  pink: ["Pink", "#e0569b"], sky: ["Sky blue", "#3a8fd6"], mint: ["Mint", "#3aa88a"] };
// Ellice, Dec 20: any colour, even pink, but ONLY on the family's own pet and family cards (their personalized view), never on salon screens.
const BANNER_OFFER = ["red", "pink", "purple", "lavender", "plum", "navy", "sky", "teal", "mint", "green", "gold", "orange", "brown", "grey", "black"];
const BANNER_PAW = '<path d="M0 4c-6 0-11 5-11 9.5 0 3.5 3 5 6 4.5 2-.3 3.4-1 5-1s3 .7 5 1c3 .5 6-1 6-4.5C11 9 6 4 0 4z"/><ellipse cx="-9.5" cy="-2" rx="3.2" ry="4.2"/><ellipse cx="-3.6" cy="-7.5" rx="3.4" ry="4.6"/><ellipse cx="3.6" cy="-7.5" rx="3.4" ry="4.6"/><ellipse cx="9.5" cy="-2" rx="3.2" ry="4.2"/>';
const BANNER_BEAN = '<path d="M0 1c-6 0-9 4.5-9 8s3 5 9 5 9-1.5 9-5-3-8-9-8z"/><circle cx="-8" cy="-4" r="2.9"/><circle cx="-3" cy="-8.5" r="3"/><circle cx="3" cy="-8.5" r="3"/><circle cx="8" cy="-4" r="2.9"/>';
const BANNER_BONE = '<rect x="-9" y="-2.2" width="18" height="4.4"/><circle cx="-9" cy="-2.6" r="3"/><circle cx="-9" cy="2.6" r="3"/><circle cx="9" cy="-2.6" r="3"/><circle cx="9" cy="2.6" r="3"/>';
const BANNER_FISH = '<ellipse rx="9" ry="5"/><path d="M7 0l8-6v12z"/><circle cx="-4.5" cy="-1" r="1.4" fill="#fff"/>';
const BANNER_HEART = '<path d="M0 3C-6-3-10 2-6 6L0 11 6 6C10 2 6-3 0 3z"/>';
const BANNER_STAR = '<path d="M0-8 2.4-2.5 8.5-2.5 3.6 1.3 5.4 7.5 0 4-5.4 7.5-3.6 1.3-8.5-2.5-2.4-2.5z"/>';
const BANNER_BALL = '<circle r="8"/><path d="M-7-4c4 2 4 6 0 8M7-4c-4 2-4 6 0 8"/>';
function bannerTile(key, c) {
  const g = (a, b) => '<g fill="' + c + '"><g transform="' + a + '">' + b + '</g>';
  switch (key) {
    case "paws": return g("translate(16 17) rotate(70) scale(.7)", BANNER_PAW) + '<g transform="translate(44 38) rotate(110) scale(.7)">' + BANNER_PAW + "</g></g>";
    case "beans": return g("translate(16 18) rotate(-15) scale(.8)", BANNER_BEAN) + '<g transform="translate(44 40) rotate(20) scale(.8)">' + BANNER_BEAN + "</g></g>";
    case "bones": return g("translate(17 15) rotate(-25)", BANNER_BONE) + '<g transform="translate(44 39) rotate(20)">' + BANNER_BONE + "</g></g>";
    case "fish": return g("translate(16 15)", BANNER_FISH) + '<g transform="translate(44 40) scale(-1 1)">' + BANNER_FISH + "</g></g>";
    case "hearts": return g("translate(16 12)", BANNER_HEART) + '<g transform="translate(44 34) scale(.8)">' + BANNER_HEART + "</g></g>";
    case "stars": return g("translate(16 16)", BANNER_STAR) + '<g transform="translate(44 40) scale(.65)">' + BANNER_STAR + "</g></g>";
    case "balls": return '<g fill="none" stroke="' + c + '" stroke-width="2"><g transform="translate(16 16)">' + BANNER_BALL + '</g><g transform="translate(44 40)">' + BANNER_BALL + "</g></g>";
    case "yarn": return '<g transform="translate(20 22)"><circle r="10" fill="' + c + '"/><path d="M-8-4c5 2 11 2 16 0M-9 2c6 2 12 2 18 0M-4-9c-2 6-2 12 0 18" stroke="#fff" stroke-width="1.4" fill="none"/><path d="M9 6c6 6 14 2 18 10s10 10 16 6" stroke="' + c + '" stroke-width="1.6" fill="none"/></g>';
    case "peekcat": return '<path d="M12 54V38l3-12 8 7h14l8-7 3 12v16z" fill="' + c + '"/><circle cx="24" cy="42" r="3" fill="#fff"/><circle cx="36" cy="42" r="3" fill="#fff"/><circle cx="24" cy="42.5" r="1.4" fill="#111"/><circle cx="36" cy="42.5" r="1.4" fill="#111"/>';
    case "peekpup": return '<path d="M16 54V40a14 12 0 0 1 28 0v14z" fill="' + c + '"/><ellipse cx="15" cy="42" rx="4.5" ry="9" transform="rotate(15 15 42)" fill="' + c + '"/><ellipse cx="45" cy="42" rx="4.5" ry="9" transform="rotate(-15 45 42)" fill="' + c + '"/><circle cx="25" cy="43" r="3" fill="#fff"/><circle cx="35" cy="43" r="3" fill="#fff"/><circle cx="25" cy="43.5" r="1.4" fill="#111"/><circle cx="35" cy="43.5" r="1.4" fill="#111"/>';
    case "plain": return '<rect y="49" width="60" height="5" fill="' + c + '"/>';
    default: return '<g fill="' + c + '"><ellipse cx="10" cy="12" rx="6" ry="4.5"/><ellipse cx="38" cy="30" rx="4" ry="3"/><ellipse cx="52" cy="10" rx="5" ry="3.5"/><ellipse cx="22" cy="44" rx="3.5" ry="3"/><ellipse cx="50" cy="47" rx="2.5" ry="2.5"/></g>';
  }
}
let bannerSeq = 0;
function bannerColour(key) { return (BANNER_COLOURS[key] || BANNER_COLOURS.red)[1]; }
// The banner as an element (cls sets its size). width = how wide the picture is drawn, in tile units.
function bannerEl(key, colour, cls, width) {
  const id = "pb" + (++bannerSeq), w = width || 360;
  const box = bookEl("div", cls || "pp-banner");
  box.setAttribute("aria-hidden", "true");
  box.innerHTML = '<svg viewBox="0 0 ' + w + ' 54" preserveAspectRatio="xMidYMid slice" xmlns="http://www.w3.org/2000/svg"><defs><pattern id="' + id +
    '" width="60" height="54" patternUnits="userSpaceOnUse">' + bannerTile(PET_BANNERS.some((b) => b[0] === key) ? key : "spots", bannerColour(colour)) +
    '</pattern></defs><rect width="' + w + '" height="54" fill="#fff"/><rect width="' + w + '" height="54" fill="url(#' + id + ')"/></svg>';
  return box;
}
// Banner + colour pickers (pet Customize and the family card). draft: { banner, colour }.
function bannerPickers(draft, onChange) {
  const wrap = bookEl("div", "pp-look-pick");
  const grid = bookEl("div", "pp-banner-pick");
  const colours = bookEl("div", "pp-colour-pick");
  const draw = function () {
    grid.replaceChildren(...PET_BANNERS.map(function (bn) {
      const b = bookEl("button", "pp-banner-opt"); b.type = "button"; b.setAttribute("aria-pressed", draft.banner === bn[0] ? "true" : "false");
      b.append(bannerEl(bn[0], draft.colour, "pp-banner pp-banner-mini", 120), bookEl("span", null, bn[1]));
      b.addEventListener("click", function () { draft.banner = bn[0]; draw(); if (onChange) onChange(); });
      return b;
    }));
    const offer = BANNER_OFFER.concat(BANNER_OFFER.indexOf(draft.colour) > -1 || !BANNER_COLOURS[draft.colour] ? [] : [draft.colour]);
    colours.replaceChildren(...offer.map(function (k) {
      const b = bookEl("button", "pp-colour-opt"); b.type = "button"; b.setAttribute("aria-pressed", draft.colour === k ? "true" : "false");
      const dot = bookEl("span", "pp-colour-dot"); dot.style.background = BANNER_COLOURS[k][1];
      b.append(dot, bookEl("span", null, BANNER_COLOURS[k][0]));
      b.addEventListener("click", function () { draft.colour = k; draw(); if (onChange) onChange(); });
      return b;
    }));
  };
  draw();
  wrap.append(bookEl("p", "pp-label", "Banner"), bookEl("p", "hint", "Any banner fits any pet."), grid, bookEl("p", "pp-label", "Colour"), colours);
  return wrap;
}
// A little celebration on the card in the week of a birthday or gotcha day (shown only, never texted).
function petCelebration(pet) {
  const near = function (d) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(d || ""); if (!m) return false;
    const now = new Date(); now.setHours(0, 0, 0, 0);
    return [-1, 0, 1].some(function (dy) { const day = new Date(now.getFullYear() + dy, +m[2] - 1, +m[3]); return Math.abs(day - now) <= 3 * 86400000; });
  };
  if (near(pet.birthDate)) return "Happy birthday week, " + pet.name + "!";
  if (near(pet.gotchaDate)) return "Happy gotcha day week, " + pet.name + "!";
  return "";
}
function petAgeWords(dateText) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateText || ""); if (!m) return "";
  const born = new Date(+m[1], +m[2] - 1, +m[3]), now = new Date();
  let months = (now.getFullYear() - born.getFullYear()) * 12 + now.getMonth() - born.getMonth() - (now.getDate() < born.getDate() ? 1 : 0);
  if (months < 0) return "";
  if (months < 12) return months + (months === 1 ? " month" : " months");
  const y = Math.floor(months / 12); return y + (y === 1 ? " year" : " years");
}
function petDay(dateText) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateText || ""); if (!m) return "";
  return new Date(+m[1], +m[2] - 1, +m[3]).toLocaleDateString("en-CA", { month: "long", day: "numeric" });
}
function gentleWords(spots) {
  return (spots || []).map((k) => window.CrzyAssess.areaName(k)).join(", ");
}
// A pet's gentle marks as [{ x, y, area }] (saved as 'x|y|area').
// Each mark also carries what the family noticed there (round 3): side, why, since, note.
function gentleMarksOf(pet) {
  const notes = pet.gentleNotes || [];
  return (pet.gentleMarks || []).map(function (m, i) {
    const p = String(m).split("|"), n = notes[i] || {};
    return { x: +p[0], y: +p[1], area: p[2], side: n.side || "", why: (n.why || []).slice(), since: n.since || "", note: n.note || "" };
  });
}
// The outline with the marks, and a numbered list of where they are.
function gentleMap(pet, marks, cls) {
  const map = bookEl("div", cls || "pp-outline");
  map.innerHTML = window.CrzyAssess.petOutline(pet.species, marks, pet.name + "'s spots to be gentle with");
  return map;
}
function syncProfileSave() {
  const save = document.querySelector("#profile-form button[type=submit]");
  if (save) save.hidden = profilePart === "pets";   // a pet's Health tab has its own Save, right under the fields
}
function petPhotoFrame(pet, cls) {
  const frame = bookEl("span", cls);
  const ph = bookEl("span", "pp-photo-empty"); ph.append(speciesIcon(pet.species === "cat")); frame.append(ph);
  if (pet.photo) accessToken().then((t) => t && signedUrl(pet.photo, t)).then(function (url) {
    if (!url) return;
    const img = document.createElement("img"); img.alt = ""; img.src = url; img.className = "pp-photo-img";
    frame.replaceChildren(img);
  });
  return frame;
}
function drawPetProfile(box) {
  const pets = profile.pets;
  if (!pets.some((p) => p.id === profilePetId)) profilePetId = pets[0].id;
  const pet = pets.find((p) => p.id === profilePetId);
  if (pets.length > 1) {
    const sw = bookEl("div", "pp-switch"); sw.setAttribute("role", "group"); sw.setAttribute("aria-label", "Choose a pet");
    pets.forEach(function (p) {
      const b = bookEl("button", "pp-switch-pet"); b.type = "button";
      b.setAttribute("aria-pressed", p.id === pet.id ? "true" : "false");
      b.append(petPhotoFrame(p, "pp-switch-photo"), bookEl("span", null, p.name));
      b.addEventListener("click", function () { if (p.id !== profilePetId) { profilePetId = p.id; profileTab = "about"; redrawPets(); } });
      sw.append(b);
    });
    box.append(sw);
  }
  // Profile card
  const card = bookEl("section", "pp-card");
  card.style.setProperty("--pp-accent", bannerColour(pet.bannerColour));
  card.append(bannerEl(pet.banner || "spots", pet.bannerColour || "red"));
  const head = bookEl("div", "pp-head");
  const words = bookEl("div", "pp-words");
  if (returning && returning.vip) words.append(bookEl("span", "pp-vip", "VIP"));
  words.append(bookEl("h3", "pp-name", pet.name));
  if (pet.nickname) words.append(bookEl("p", "pp-nick", "aka " + pet.nickname));
  head.append(petPhotoFrame(pet, "pp-photo"), words);
  card.append(head);
  const party = petCelebration(pet);
  if (party) card.append(bookEl("p", "pp-party", party));
  if (pet.bio) card.append(bookEl("p", "pp-bio", "\u201c" + pet.bio + "\u201d"));
  const sub = [pet.breed, petAgeWords(pet.birthDate) || pet.ageNote, pet.weight ? pet.weight + " lb" : ""].filter(Boolean).join(" · ");
  if (sub) card.append(bookEl("p", "pp-sub", sub));
  if ((pet.traits || []).length) {
    // The first 4 picked show on the card; the rest are on the About tab.
    const chips = bookEl("div", "pp-chips");
    pet.traits.slice(0, 4).forEach((t) => chips.append(bookEl("span", "pp-chip", t)));
    if (pet.traits.length > 4) chips.append(bookEl("span", "pp-chip pp-chip-more", "+" + (pet.traits.length - 4) + " more"));
    card.append(chips);
  }
  const cust = bookEl("button", "pp-customize", "Customize " + pet.name + "'s profile"); cust.type = "button";
  cust.addEventListener("click", function () { profileTab = "customize"; redrawPets(); });
  card.append(cust);
  box.append(card);
  // Tabs
  const tabs = bookEl("div", "pp-tabs"); tabs.setAttribute("role", "tablist");
  [["about", "About"], ["visits", "Visits"], ["coat", "Skin and coat"], ["photos", "Photos"], ["health", "Health"]].forEach(function (t) {
    const b = bookEl("button", null, t[1]); b.type = "button"; b.setAttribute("role", "tab");
    b.setAttribute("aria-selected", profileTab === t[0] ? "true" : "false");
    b.addEventListener("click", function () { profileTab = t[0]; redrawPets(); });
    tabs.append(b);
  });
  box.append(tabs);
  const panel = bookEl("section", "pp-panel");
  box.append(panel);
  if (profileTab === "customize") drawPetCustomize(panel, pet);
  else if (profileTab === "visits") drawPetReports(panel, pet, "summaries");
  else if (profileTab === "coat") drawPetReports(panel, pet, "assessments");
  else if (profileTab === "photos") drawPetPhotos(panel, pet);
  else if (profileTab === "health") drawPetHealth(panel, pet);
  else drawPetAbout(panel, pet);
  box.append(uploadsBox(pet));
  box.append(petGoneBox(pet));
}
function redrawPets() {
  parkPrefsForm();
  const box = document.getElementById("profile-fields").firstElementChild;
  if (!box) return;
  box.replaceChildren();
  drawPetProfile(box);
  setUpCombos();
  syncProfileSave();
  loadUploads();
}
function ppTitle(text) { return bookEl("h3", "pp-title", text); }
function drawPetAbout(panel, pet) {
  panel.append(ppTitle("About " + pet.name));
  const row = (label, value) => { if (value) panel.append(bookEl("p", "pp-label", label), bookEl("p", "pp-value", value)); };
  if ((pet.traits || []).length > 4) row("Personality", pet.traits.join(", "));
  row("Favourite things", pet.likes);
  row("What helps them relax", pet.relax);
  if (pet.remember) {
    const rem = bookEl("div", "pp-remember");
    rem.append(bookEl("p", "pp-remember-title", "Please remember"), bookEl("p", null, pet.remember),
      bookEl("p", "hint", "Shauntra and Ellice see this at every visit."));
    panel.append(rem);
  }
  const marks = gentleMarksOf(pet);
  if (marks.length) {
    panel.append(bookEl("p", "pp-label", "Spots to be gentle with"), gentleMap(pet, marks, "pp-outline pp-outline-view"));
    const ol = bookEl("ol", "pp-mark-list");
    marks.forEach((m) => ol.append(bookEl("li", null, window.CrzyAssess.gentleLine(m.area, m))));
    panel.append(ol);
  } else row("Spots to be gentle with", gentleWords(pet.gentleSpots));
  row("Finishing touches", finishWords(pet));
  if (pet.cutPhoto || pet.cutNote) {
    panel.append(bookEl("p", "pp-label", "How we like the cut"));
    if (pet.cutPhoto) panel.append(cutPhotoEl(pet.cutPhoto));
    if (pet.cutNote) panel.append(bookEl("p", "pp-value", pet.cutNote));
  }
  row("Birthday", petDay(pet.birthDate));
  row("Gotcha day", petDay(pet.gotchaDate));
  if (!pet.likes && !pet.relax && !pet.remember && !(pet.gentleSpots || []).length) {
    panel.append(bookEl("p", "hint", "Tell us a little about " + pet.name + ": favourite things, what helps them relax, and anything we should always remember."));
    const go = bookEl("button", "skip", "Add " + pet.name + "'s details"); go.type = "button";
    go.addEventListener("click", function () { profileTab = "customize"; redrawPets(); });
    panel.append(go);
  }
}
function drawPetCustomize(panel, pet) {
  panel.append(ppTitle("Customize " + pet.name));
  const draft = { photo: pet.photo || "", banner: pet.banner || "spots", colour: pet.bannerColour || "red", traits: (pet.traits || []).slice(), marks: gentleMarksOf(pet) };
  // Look: photo, banner + colour, nickname, their own line
  panel.append(bookEl("p", "pp-label", "Profile photo"));
  const photoRow = bookEl("div", "pp-photo-pick");
  const photoStatus = bookEl("p", "status"); photoStatus.hidden = true; photoStatus.setAttribute("role", "status");
  const markPhoto = function () {
    photoRow.querySelectorAll(".pp-thumb").forEach((x) => x.setAttribute("aria-pressed", x.dataset.path === draft.photo ? "true" : "false"));
  };
  const addThumb = function (path, url, first) {
    const b = bookEl("button", "pp-thumb"); b.type = "button"; b.dataset.path = path; b.setAttribute("aria-label", "Use this photo");
    const img = document.createElement("img"); img.alt = ""; img.src = url; b.append(img);
    b.addEventListener("click", function () { draft.photo = draft.photo === path ? "" : path; markPhoto(); });
    const iconBtn = photoRow.querySelector(".pp-thumb-icon");
    if (first && iconBtn) iconBtn.after(b); else photoRow.append(b);
  };
  // The plain icon is always a choice (no photo).
  const iconBtn = bookEl("button", "pp-thumb pp-thumb-icon"); iconBtn.type = "button"; iconBtn.dataset.path = ""; iconBtn.setAttribute("aria-label", "No photo, use the plain icon");
  iconBtn.append(speciesIcon(pet.species === "cat"));
  iconBtn.addEventListener("click", function () { draft.photo = ""; markPhoto(); });
  photoRow.append(iconBtn);
  const upBtn = bookEl("label", "pp-upload");
  const upInput = document.createElement("input"); upInput.type = "file"; upInput.accept = "image/*"; upInput.className = "file-input"; upInput.setAttribute("data-file-input", "");
  upBtn.append(upInput, bookEl("span", null, "Upload a photo"));
  const upHint = bookEl("p", "hint", "Choose any photo of " + pet.name + " from your phone or computer. Only your family and our team can see it.");
  const signin = bookEl("p", "hint", "To upload a photo, sign in with your email."); signin.setAttribute("data-needs-signin", "");
  upInput.addEventListener("change", async function () {
    const file = upInput.files[0]; if (!file) return;
    photoStatus.hidden = true; upBtn.classList.add("is-busy"); upBtn.lastChild.textContent = "Uploading…";
    const got = await sendProfilePhoto(pet, file, photoStatus);
    upBtn.classList.remove("is-busy"); upBtn.lastChild.textContent = "Upload a photo"; upInput.value = "";
    if (!got) return;
    addThumb(got.path, got.url, true); draft.photo = got.path; markPhoto();
    photoStatus.textContent = "Added. Save " + pet.name + "'s profile to use it."; photoStatus.hidden = false;
  });
  panel.append(photoRow, upBtn, signin, photoStatus, upHint);
  petPhotoChoices(pet).then(function (list) {
    list.forEach((ph) => addThumb(ph.path, ph.url, false));
    markPhoto();
  });
  panel.append(bannerPickers(draft));
  const nick = makeInput("pp-nick", "text", { maxlength: "40" }, false); nick.value = pet.nickname || "";
  panel.append(field("Nickname (optional)", nick));
  const bio = makeInput("pp-bio", "text", { maxlength: "120" }, false); bio.value = pet.bio || "";
  bio.placeholder = "Hi, I'm " + pet.name + ". Belly rubs, please!";
  if (profile.traitGroups) panel.append(field("A line from " + pet.name + " (optional)", bio, "Shows on " + pet.name + "'s card, in their own words."));
  const gotcha = makeInput("pp-gotcha", "date", {}, false); gotcha.max = new Date().toISOString().slice(0, 10); gotcha.value = pet.gotchaDate || "";
  panel.append(field("Gotcha day (optional)", gotcha, "The day " + pet.name + " came home."));
  // Personality (round 3): grouped and folded, a search box, up to 8 (the first 4 show on the card).
  panel.append(traitPicker(pet, draft));
  // About
  const likes = makeInput("pp-likes", "text", { maxlength: "160" }, false); likes.value = pet.likes || "";
  panel.append(field("Favourite things", likes));
  const relax = makeInput("pp-relax", "text", { maxlength: "160" }, false); relax.value = pet.relax || "";
  panel.append(field("What helps " + pet.name + " relax", relax));
  const rem = document.createElement("textarea"); rem.id = "pp-remember"; rem.className = "book-textarea"; rem.rows = 3; rem.maxLength = 500; rem.value = pet.remember || "";
  panel.append(field("Please remember", rem, "Shauntra and Ellice see this at every visit. Health or medication questions are best for your vet."));
  // Finishing touches + how we like the cut (Dec 21). Saved by their own function; only shown once the database has them.
  const fin = { bandana: pet.bandana || "", scent: pet.scent || "", cutPhoto: pet.cutPhoto || "" };
  let cutNote = null;
  if (pet.bandana !== undefined) {
    panel.append(bookEl("p", "pp-label", "Finishing touches"),
      bookEl("p", "hint", "Every full visit ends with a bandana and a finishing spritz. Tell us if " + pet.name + " would rather skip either."));
    panel.append(choiceRow("Bandana", [["", "No preference"], ["yes", "Yes, please"], ["no", "No bandana"]], fin, "bandana"));
    panel.append(choiceRow("Finishing spritz", [["", "No preference"], ["regular", "Our usual spritz"], ["free", "Scent free"]], fin, "scent"));
    panel.append(bookEl("p", "pp-label", "How we like the cut (optional)"),
      bookEl("p", "hint", "Pick a photo of " + pet.name + " with a look you love, and add a note. Coat and skin health come first, so we may suggest something a little different."));
    const cutRow = bookEl("div", "pp-photo-pick");
    const markCut = () => cutRow.querySelectorAll(".pp-thumb").forEach((x) => x.setAttribute("aria-pressed", x.dataset.path === fin.cutPhoto ? "true" : "false"));
    const none = bookEl("button", "pp-thumb pp-thumb-icon pp-thumb-none", "No photo"); none.type = "button"; none.dataset.path = "";
    none.addEventListener("click", function () { fin.cutPhoto = ""; markCut(); });
    cutRow.append(none);
    panel.append(cutRow, bookEl("p", "hint", "Your photos of " + pet.name + " show here once you sign in with your email. Upload more under Profile photo above."));
    petPhotoChoices(pet).then(function (list) {
      list.forEach(function (ph) {
        const b = bookEl("button", "pp-thumb"); b.type = "button"; b.dataset.path = ph.path; b.setAttribute("aria-label", "Use this photo for the cut");
        const img = document.createElement("img"); img.alt = ""; img.src = ph.url; b.append(img);
        b.addEventListener("click", function () { fin.cutPhoto = fin.cutPhoto === ph.path ? "" : ph.path; markCut(); });
        cutRow.append(b);
      });
      markCut();
    });
    markCut();
    cutNote = makeInput("pp-cut-note", "text", { maxlength: "160" }, false); cutNote.value = pet.cutNote || "";
    cutNote.placeholder = "e.g. short body, fluffy ears, round face";
    panel.append(field("A note about the cut", cutNote));
  }
  // Gentle spots: the client taps anywhere on the outline (Ellice, Dec 20), then says what's going on there (round 3).
  panel.append(bookEl("p", "pp-label", "Spots to be gentle with"),
    bookEl("p", "hint", "Tap the picture where " + pet.name + " needs a gentle touch. We'll ask what's going on."));
  panel.append(gentleEditor(pet, draft));
  // Save (only what changed)
  const status = bookEl("p", "status"); status.hidden = true; status.setAttribute("role", "status");
  const save = bookEl("button", "pill", "SAVE " + pet.name.toUpperCase() + "'S PROFILE"); save.type = "button";
  const cancel = bookEl("button", "link-button", "Cancel"); cancel.type = "button";
  cancel.addEventListener("click", function () { profileTab = "about"; redrawPets(); });
  save.addEventListener("click", async function () {
    const same = (a, b) => a.length === b.length && a.every((x, i) => b[i] === x);
    const p = { code: LINK_CODE, pet: pet.id };
    if ((nick.value.trim()) !== (pet.nickname || "")) p.nickname = nick.value.trim();
    if (profile.traitGroups && bio.value.trim() !== (pet.bio || "")) p.bio = bio.value.trim();
    if (gotcha.value !== (pet.gotchaDate || "")) p.gotchaDate = gotcha.value;
    if (likes.value.trim() !== (pet.likes || "")) p.likes = likes.value.trim();
    if (relax.value.trim() !== (pet.relax || "")) p.relax = relax.value.trim();
    if (rem.value.trim() !== (pet.remember || "")) p.remember = rem.value.trim();
    if (!same(draft.traits, pet.traits || [])) p.traits = draft.traits;
    const packed = draft.marks.map((m) => m.x + "|" + m.y + "|" + m.area);
    const notes = draft.marks.map((m) => ({ side: m.side || "", why: m.why || [], since: m.since || "", note: (m.note || "").trim() }));
    const oldNotes = gentleMarksOf(pet).map((m) => ({ side: m.side, why: m.why, since: m.since, note: m.note }));
    if (packed.join(",") !== (pet.gentleMarks || []).join(",") || JSON.stringify(notes) !== JSON.stringify(oldNotes)) {
      p.gentleMarks = packed;
      if (profile.traitGroups) p.gentleNotes = notes;
    }
    if (draft.banner !== (pet.banner || "spots")) p.banner = draft.banner;
    if (profile.traitGroups && draft.colour !== (pet.bannerColour || "red")) p.bannerColour = draft.colour;
    if (draft.photo !== (pet.photo || "")) p.photo = draft.photo;
    const f = { code: LINK_CODE, pet: pet.id };
    if (pet.bandana !== undefined) {
      if (fin.bandana !== (pet.bandana || "")) f.bandana = fin.bandana;
      if (fin.scent !== (pet.scent || "")) f.scent = fin.scent;
      if (fin.cutPhoto !== (pet.cutPhoto || "")) f.cutPhoto = fin.cutPhoto;
      if (cutNote && cutNote.value.trim() !== (pet.cutNote || "")) f.cutNote = cutNote.value.trim();
    }
    if (Object.keys(p).length === 2 && Object.keys(f).length === 2) { profileTab = "about"; redrawPets(); return; }
    save.disabled = true; status.hidden = true;
    let r = { ok: true };
    if (Object.keys(p).length > 2) { try { r = await callSystem("site_save_pet_profile", { p: p }, 20000); } catch (e) { r = { ok: false }; } }
    if (r.ok && Object.keys(f).length > 2) { try { r = await callSystem("site_save_pet_finish", { p: f }, 20000); } catch (e) { r = { ok: false }; } }
    save.disabled = false;
    if (!r.ok) { status.textContent = r.message || "Sorry, that didn't save. Please try again."; status.hidden = false; return; }
    keepProfilePage(r);
    profileTab = "about"; redrawPets();
  });
  panel.append(status, save, cancel);
}
// Finishing touches in plain words ("No bandana · Scent free"), or "" when there's no preference.
function finishWords(pet) {
  return [pet.bandana === "yes" ? "Bandana, please" : pet.bandana === "no" ? "No bandana" : "",
    pet.scent === "free" ? "Scent free" : pet.scent === "regular" ? "Our usual spritz" : ""].filter(Boolean).join(" · ");
}
function cutPhotoEl(path) {
  const frame = bookEl("span", "pp-cut-photo");
  accessToken().then((t) => t && signedUrl(path, t)).then(function (url) {
    if (!url) { frame.remove(); return; }
    const img = document.createElement("img"); img.alt = "How we like the cut"; img.src = url; frame.append(img);
  });
  return frame;
}
// A row of choice buttons that sets draft[key] (one at a time).
function choiceRow(label, options, draft, key) {
  const wrap = bookEl("div", "pp-choice");
  const row = bookEl("div", "pp-chips"); row.setAttribute("role", "group"); row.setAttribute("aria-label", label);
  const draw = function () {
    row.replaceChildren(...options.map(function (o) {
      const b = bookEl("button", "pp-chip-btn", o[1]); b.type = "button"; b.setAttribute("aria-pressed", draft[key] === o[0] ? "true" : "false");
      b.addEventListener("click", function () { draft[key] = o[0]; draw(); });
      return b;
    }));
  };
  draw();
  wrap.append(bookEl("p", "pp-sublabel", label), row);
  return wrap;
}
// What we call you (Dec 21): the name the site greets them with. Texts keep the first name on file for now.
function drawCallMeCard(card) {
  const input = makeInput("pf-call-me", "text", { maxlength: "40" }, false); input.value = profile.callMe || "";
  input.placeholder = (profile.name || "").replace(/^TEST\s+/i, "").split(/\s+/)[0] || "";
  const status = bookEl("p", "status"); status.hidden = true; status.setAttribute("role", "status");
  const save = bookEl("button", "skip", "SAVE"); save.type = "button";
  save.addEventListener("click", async function () {
    save.disabled = true; status.hidden = true;
    let r; try { r = await callSystem("site_save_call_me", { p: { code: LINK_CODE, callMe: input.value.trim() } }, 15000); } catch (e) { r = { ok: false }; }
    save.disabled = false;
    status.textContent = r.ok ? "Saved." : "Sorry, that didn't save. Please try again."; status.hidden = false;
    if (r.ok) keepProfilePage(r);
  });
  card.replaceChildren(bookEl("h3", "section-title", "What should we call you?"),
    field("Your name, the way you like it (optional)", input, "We'll greet you with this here. Leave it blank to use the first name on file."), save, status);
}
// Saved pickup people (Dec 21): up to 4 regulars to choose from when someone else picks up.
function drawPickupPeopleCard(card) {
  const list = (profile.pickupPeople || []).map((x) => ({ name: x.name, phone: x.phone }));
  const status = bookEl("p", "status"); status.hidden = true; status.setAttribute("role", "status");
  const send = async function (next) {
    let r; try { r = await callSystem("site_save_pickup_people", { p: { code: LINK_CODE, people: next } }, 15000); } catch (e) { r = { ok: false }; }
    if (!r.ok) { status.textContent = r.message || "Sorry, that didn't save. Please try again."; status.hidden = false; return false; }
    keepProfilePage(r); drawPickupPeopleCard(card); return true;
  };
  const rows = list.map(function (x, i) {
    const row = bookEl("div", "pickup-person");
    const rm = bookEl("button", "link-button", "Remove"); rm.type = "button";
    rm.addEventListener("click", function () { send(list.filter((_, j) => j !== i)); });
    row.append(bookEl("span", null, x.name + " · " + x.phone), rm);
    return row;
  });
  const parts = [bookEl("h3", "section-title", "People who pick up"),
    bookEl("p", "hint", "Save up to 4 people who sometimes pick up. When one of them is coming, pick them on your visit and we'll text them when your pet is ready.")];
  parts.push(...rows);
  if (list.length < 4) {
    const name = makeInput("pp-pick-name", "text", { maxlength: "60", autocomplete: "off" }, false); name.placeholder = "Their name";
    const phone = phoneInput("pp-pick-phone", false); phone.placeholder = "Their mobile number";
    const add = bookEl("button", "skip", "ADD"); add.type = "button";
    add.addEventListener("click", function () { send(list.concat([{ name: name.value.trim(), phone: phone.value.trim() }])); });
    parts.push(name, phone, add);
  }
  parts.push(status);
  card.replaceChildren(...parts);
}
// Family card (round 3, Dec 20): the household's own card at the top of My details.
let familyEditing = false;
function familyDefaultName() {
  const names = (profile.pets || []).map((p) => p.name);
  if (!names.length) return "Our family";
  if (names.length === 1) return names[0] + "'s family";
  return "The " + names.slice(0, -1).join(", ") + " and " + names[names.length - 1] + " crew";
}
function familyPhotoFrame(path) {
  const frame = bookEl("span", "pp-photo fc-photo");
  const ph = bookEl("span", "pp-photo-empty"); ph.append(speciesIcon((profile.pets[0] || {}).species === "cat")); frame.append(ph);
  if (path) accessToken().then((t) => t && signedUrl(path, t)).then(function (url) {
    if (!url) return;
    const img = document.createElement("img"); img.alt = ""; img.src = url; img.className = "pp-photo-img";
    frame.replaceChildren(img);
  });
  return frame;
}
function familyCard() {
  const c = profile.card;
  const card = bookEl("section", "pp-card fc-card");
  card.style.setProperty("--pp-accent", bannerColour(c.colour));
  const draw = function () {
    card.replaceChildren();
    card.append(bannerEl(c.banner || "spots", c.colour || "red"));
    const head = bookEl("div", "pp-head");
    const words = bookEl("div", "pp-words");
    words.append(bookEl("h3", "pp-name fc-name", c.name || familyDefaultName()));
    head.append(familyPhotoFrame(c.photo), words);
    card.append(head);
    if ((profile.pets || []).length) {
      const row = bookEl("div", "pp-switch fc-pets");
      profile.pets.forEach(function (p) {
        const b = bookEl("button", "pp-switch-pet"); b.type = "button"; b.setAttribute("aria-label", "Open " + p.name + "'s profile");
        b.append(petPhotoFrame(p, "pp-switch-photo"), bookEl("span", null, p.name));
        b.addEventListener("click", function () { profilePetId = p.id; profileTab = "about"; profilePart = "pets"; showScreen("screen-profile"); });
        row.append(b);
      });
      card.append(row);
    }
    if (!familyEditing) {
      const cust = bookEl("button", "pp-customize", "Customize our family card"); cust.type = "button";
      cust.addEventListener("click", function () { familyEditing = true; draw(); });
      card.append(cust);
      return;
    }
    // Editing
    const draft = { banner: c.banner || "spots", colour: c.colour || "red", photo: c.photo || "" };
    const ed = bookEl("div", "fc-edit");
    const name = makeInput("fc-name", "text", { maxlength: "40" }, false); name.value = c.name || ""; name.placeholder = familyDefaultName();
    ed.append(field("Our card's name (optional)", name, "Leave it blank to use your pets' names."));
    ed.append(bannerPickers(draft));
    ed.append(bookEl("p", "pp-label", "Family photo (optional)"));
    const status = bookEl("p", "status"); status.hidden = true; status.setAttribute("role", "status");
    const upBtn = bookEl("label", "pp-upload");
    const upInput = document.createElement("input"); upInput.type = "file"; upInput.accept = "image/*"; upInput.className = "file-input"; upInput.setAttribute("data-file-input", "");
    upBtn.append(upInput, bookEl("span", null, draft.photo ? "Change the photo" : "Upload a photo"));
    const rmPhoto = bookEl("button", "link-button", "Remove the photo"); rmPhoto.type = "button"; rmPhoto.hidden = !draft.photo;
    rmPhoto.addEventListener("click", function () { draft.photo = ""; rmPhoto.hidden = true; status.textContent = "Photo removed. Save to keep this."; status.hidden = false; });
    upInput.addEventListener("change", async function () {
      const file = upInput.files[0]; if (!file) return;
      status.hidden = true; upBtn.classList.add("is-busy"); upBtn.lastChild.textContent = "Uploading\u2026";
      const got = await sendFamilyPhoto(file, status);
      upBtn.classList.remove("is-busy"); upBtn.lastChild.textContent = "Change the photo"; upInput.value = "";
      if (!got) return;
      draft.photo = got; rmPhoto.hidden = false;
      status.textContent = "Added. Save to use it."; status.hidden = false;
    });
    ed.append(upBtn, rmPhoto, bookEl("p", "hint", "Only your family and our team can see it. To upload, sign in with your email."), status);
    const save = bookEl("button", "pill", "SAVE OUR CARD"); save.type = "button";
    const cancel = bookEl("button", "link-button", "Cancel"); cancel.type = "button";
    cancel.addEventListener("click", function () { familyEditing = false; draw(); });
    save.addEventListener("click", async function () {
      const p = { code: LINK_CODE };
      if (name.value.trim() !== (c.name || "")) p.name = name.value.trim();
      if (draft.banner !== (c.banner || "spots")) p.banner = draft.banner;
      if (draft.colour !== (c.colour || "red")) p.colour = draft.colour;
      if (draft.photo !== (c.photo || "")) p.photo = draft.photo;
      if (Object.keys(p).length > 1) {
        save.disabled = true; status.hidden = true;
        let r;
        try { r = await callSystem("site_save_family_card", { p: p }, 20000); } catch (e) { r = { ok: false }; }
        save.disabled = false;
        if (!r.ok) { status.textContent = r.message || "Sorry, that didn't save. Please try again."; status.hidden = false; return; }
        keepProfilePage(r);
        Object.assign(c, profile.card);
      }
      familyEditing = false;
      card.style.setProperty("--pp-accent", bannerColour(c.colour));
      draw();
    });
    ed.append(save, cancel);
    card.append(ed);
  };
  draw();
  return card;
}
async function sendFamilyPhoto(file, status) {
  const fail = function (msg) { status.textContent = msg; status.hidden = false; return null; };
  const token = await accessToken();
  if (!uploadsInfo || !uploadsInfo.ok) { try { uploadsInfo = await callSystem("site_uploads", { p_code: LINK_CODE }, 20000); } catch (e) { uploadsInfo = { ok: false }; } }
  if (!token || !uploadsInfo.signedIn) return fail("Please sign in with your email to upload a photo.");
  if (!/^image\//.test(file.type)) return fail("Please choose a photo.");
  if (file.size > 25 * 1024 * 1024) return fail("That photo is too big. Please try a smaller one.");
  const blob = await shrinkImage(file);
  if (blob === file && !/^image\/(jpeg|png|webp)$/.test(file.type)) return fail("Sorry, we couldn't open that photo. Please try a JPG or PNG.");
  const path = uploadsInfo.clientId + "/family/family-" + Date.now() + "-" + Math.random().toString(36).slice(2, 8) + ".jpg";
  let r;
  try {
    r = await fetch(SUPABASE_URL + "/storage/v1/object/pet-uploads/" + path, { method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: "Bearer " + token, "Content-Type": blob.type || "image/jpeg", "x-upsert": "false" }, body: blob });
  } catch (e) { r = { ok: false }; }
  if (!r.ok) return fail("Sorry, that photo didn't upload. Please try again.");
  return path;
}
// What the save functions hand back is the whole page again.
function keepProfilePage(r) {
  profile.pets = r.pets; profile.traitChoices = r.traitChoices || profile.traitChoices;
  if (r.traitGroups) profile.traitGroups = r.traitGroups;
  if (r.traitSpecies) profile.traitSpecies = r.traitSpecies;
  if (r.card) profile.card = r.card;
  if (r.callMe !== undefined) profile.callMe = r.callMe;
  if (r.pickupPeople) profile.pickupPeople = r.pickupPeople;
  drawHomePets();   // Home shows the new look too
}
// Personality words: picked row on top, a search box, then folded groups (only one open at a time).
function traitPicker(pet, draft) {
  const max = profile.traitGroups ? 8 : 4;
  const speciesOk = (t) => !profile.traitSpecies || !profile.traitSpecies[t] || profile.traitSpecies[t] === pet.species;
  let groups = (profile.traitGroups || [{ key: "all", name: "Personality", hint: "", words: profile.traitChoices || [] }])
    .map((g) => ({ key: g.key, name: g.name, hint: g.hint, words: (g.words || []).filter(speciesOk) }));
  const known = groups.flatMap((g) => g.words);
  const extra = (pet.traits || []).filter((t) => known.indexOf(t) === -1);
  if (extra.length) groups = groups.concat([{ key: "older", name: "Picked before", hint: "Words that are no longer on the list", words: extra }]);
  let open = groups.length === 1 ? groups[0].key : "", q = "";
  const box = bookEl("div", "pp-traits");
  const pickedBox = bookEl("div", "pp-picked");
  const search = makeInput("pp-trait-search", "search", { maxlength: "40", autocomplete: "off" }, false);
  search.placeholder = "Try dryer, treats, shy";
  const list = bookEl("div", "pp-groups");
  const full = bookEl("p", "hint"); full.setAttribute("role", "status");
  const flip = function (t) {
    const i = draft.traits.indexOf(t);
    if (i > -1) draft.traits.splice(i, 1);
    else if (draft.traits.length < max) draft.traits.push(t);
    else { full.textContent = "That's " + max + ". Remove one to add another."; return; }
    full.textContent = ""; draw();
  };
  const draw = function () {
    pickedBox.replaceChildren(bookEl("p", "pp-picked-title", "Picked: " + draft.traits.length + " of " + max));
    const row = bookEl("div", "pp-chips");
    draft.traits.forEach(function (t, i) {
      const b = bookEl("button", "pp-chip-btn" + (i < 4 ? " on-card" : ""), t + " \u00d7"); b.type = "button"; b.setAttribute("aria-label", "Remove " + t);
      b.addEventListener("click", function () { flip(t); });
      row.append(b);
    });
    pickedBox.append(draft.traits.length ? row : bookEl("p", "hint", "Nothing picked yet."));
    const needle = q.trim().toLowerCase();
    list.replaceChildren(...groups.map(function (g) {
      const words = g.words.filter((t) => !needle || t.toLowerCase().indexOf(needle) > -1);
      if (needle && !words.length) return document.createTextNode("");
      const isOpen = needle ? true : open === g.key;
      const n = g.words.filter((t) => draft.traits.indexOf(t) > -1).length;
      const wrap = bookEl("div", "pp-group");
      const head = bookEl("button", "pp-group-head"); head.type = "button"; head.setAttribute("aria-expanded", isOpen ? "true" : "false");
      const names = bookEl("span", "pp-group-names");
      names.append(bookEl("span", "pp-group-name", g.name), bookEl("span", "pp-group-hint", needle ? words.length + (words.length === 1 ? " match" : " matches") : g.hint));
      head.append(names, bookEl("span", "pp-group-count", n ? n + " picked" : ""), bookEl("span", "pp-group-sign", isOpen ? "\u2013" : "+"));
      head.addEventListener("click", function () { open = open === g.key ? "" : g.key; q = ""; search.value = ""; draw(); });
      wrap.append(head);
      if (isOpen) {
        const chips = bookEl("div", "pp-chips pp-group-words");
        words.forEach(function (t) {
          const b = bookEl("button", "pp-chip-btn", t); b.type = "button"; b.setAttribute("aria-pressed", draft.traits.indexOf(t) > -1 ? "true" : "false");
          b.addEventListener("click", function () { flip(t); });
          chips.append(b);
        });
        wrap.append(chips);
      }
      return wrap;
    }));
  };
  search.addEventListener("input", function () { q = search.value; draw(); });
  box.append(bookEl("p", "pp-label", pet.name + "'s personality"),
    bookEl("p", "hint", max > 4 ? "Pick up to " + max + ". The first 4 (dark) show on " + pet.name + "'s card; Shauntra and Ellice see them all." : "Pick up to 4."),
    pickedBox, field("Find a word", search), list, full,
    bookEl("p", "hint", "Don't see it? Write it in \u201cPlease remember\u201d below."));
  draw();
  return box;
}
// Gentle spots: tap the outline; each mark opens a small card for which side, what's going on, since when and a note.
function gentleEditor(pet, draft) {
  const CA = window.CrzyAssess;
  const withDetails = !!profile.traitGroups;   // the database keeps details once round 3 is live
  let sel = draft.marks.length ? 0 : -1;
  const box = bookEl("div", "pp-gentle");
  const mapBox = bookEl("div", "pp-outline pp-outline-edit");
  const markRow = bookEl("div", "pp-chips pp-mark-pick");
  const markNote = bookEl("p", "hint"); markNote.setAttribute("role", "status");
  const card = bookEl("section", "pp-spot-card");
  const chipRow = function (label, items, isOn, onTap) {
    const wrap = bookEl("div", "pp-spot-row");
    wrap.append(bookEl("p", "pp-spot-q", label));
    const row = bookEl("div", "pp-chips");
    items.forEach(function (it) {
      const b = bookEl("button", "pp-chip-btn", it[1]); b.type = "button"; b.setAttribute("aria-pressed", isOn(it[0]) ? "true" : "false");
      b.addEventListener("click", function () { onTap(it[0]); drawCard(); drawList(); });
      row.append(b);
    });
    wrap.append(row);
    return wrap;
  };
  const drawMap = function () {
    mapBox.innerHTML = CA.petOutline(pet.species, draft.marks, "Tap where " + pet.name + " needs a gentle touch", sel);
  };
  const drawList = function () {
    markRow.replaceChildren(...draft.marks.map(function (m, i) {
      const b = bookEl("button", "pp-chip-btn pp-mark-btn", (i + 1) + ". " + CA.gentlePlace(m.area, m.side)); b.type = "button";
      b.setAttribute("aria-pressed", i === sel ? "true" : "false");
      b.addEventListener("click", function () { sel = i; drawAll(); });
      return b;
    }));
    markNote.textContent = draft.marks.length ? "" : "No marks yet.";
  };
  const drawCard = function () {
    card.replaceChildren(); card.hidden = sel < 0;
    if (sel < 0) return;
    const m = draft.marks[sel];
    const top = bookEl("div", "pp-spot-top");
    const rm = bookEl("button", "link-button", "Remove"); rm.type = "button"; rm.setAttribute("aria-label", "Remove mark " + (sel + 1));
    rm.addEventListener("click", function () { draft.marks.splice(sel, 1); sel = draft.marks.length ? Math.min(sel, draft.marks.length - 1) : -1; drawAll(); });
    top.append(bookEl("p", "pp-spot-title", (sel + 1) + ". " + CA.gentlePlace(m.area, m.side)), rm);
    card.append(top);
    if (!withDetails) return;
    if (CA.gentlePaired(m.area)) card.append(chipRow("Which side?", [["left", "Left side"], ["right", "Right side"], ["both", "Both sides"]],
      (k) => m.side === k, (k) => { m.side = m.side === k ? "" : k; }));
    card.append(chipRow("What's going on? (pick any)", CA.whyChoices(m.area).map((k) => [k, CA.whyWord(k, m.area)]),
      (k) => m.why.indexOf(k) > -1, (k) => { const i = m.why.indexOf(k); if (i > -1) m.why.splice(i, 1); else m.why.push(k); }));
    card.append(chipRow("Since when?", [["new", CA.sinceWord("new")], ["months", CA.sinceWord("months")], ["always", CA.sinceWord("always")]],
      (k) => m.since === k, (k) => { m.since = m.since === k ? "" : k; }));
    const note = makeInput("pp-spot-note", "text", { maxlength: "120" }, false); note.value = m.note || "";
    note.addEventListener("input", function () { m.note = note.value; });
    card.append(field("Anything else? (optional)", note));
    if (CA.gentleVetWorthy(m)) card.append(bookEl("p", "pp-spot-vet", "Thanks for telling us. For anything new or sore, please check with your vet first. We'll be extra gentle there and tell you what we notice."));
  };
  const drawAll = function () { drawMap(); drawList(); drawCard(); };
  mapBox.addEventListener("click", function (e) {
    const svg = mapBox.querySelector("svg"); if (!svg) return;
    const r = svg.getBoundingClientRect();
    const x = Math.round((e.clientX - r.left) / r.width * 400), y = Math.round((e.clientY - r.top) / r.height * 240);
    const near = draft.marks.findIndex((m) => Math.hypot(m.x - x, m.y - y) < 14);
    if (near > -1) { sel = near; drawAll(); return; }   // tapping a mark opens its card (Remove is on the card)
    // Only taps on the pet count (body, tail or far legs).
    const pt = svg.createSVGPoint ? svg.createSVGPoint() : null;
    let far = false;
    if (pt && svg.querySelector("path").isPointInFill) {
      pt.x = x; pt.y = y;
      const hit = (q) => Array.from(svg.querySelectorAll(q)).some((p) => p.isPointInFill(pt) || p.isPointInStroke(pt));
      far = hit("path.pp-body-far") && !hit("path.pp-body");
      if (!hit("path.pp-body, path.pp-body-tail, path.pp-body-far")) { markNote.textContent = "Tap on " + pet.name + " in the picture."; return; }
    }
    if (draft.marks.length >= 12) { markNote.textContent = "That's the most marks we can keep. Remove one to add another."; return; }
    const area = CA.areaAt(pet.species, x, y);
    // The grey legs are the far (right) side; the near legs and paws are the left side. The family can change it.
    const side = /legs$|paws$/.test(area) ? (far ? "right" : "left") : "";
    draft.marks.push({ x: Math.max(0, Math.min(400, x)), y: Math.max(0, Math.min(240, y)), area: area, side: side, why: [], since: "", note: "" });
    sel = draft.marks.length - 1;
    drawAll();
  });
  box.append(mapBox, markNote, markRow, card);
  drawAll();
  return box;
}
// The pet's own photos: ones the family sent, and ones from sent visit summaries (both need a proper sign-in to show).
let petReportsCache = null;
async function petReports() {
  if (!petReportsCache) {
    try { petReportsCache = await callSystem("site_reports", { p_code: LINK_CODE }, 20000); } catch (e) { petReportsCache = { ok: false }; }
  }
  return petReportsCache.ok ? petReportsCache.reports : [];
}
async function petPhotoChoices(pet) {
  const token = await accessToken();
  if (!token) return [];
  if (!uploadsInfo) { try { uploadsInfo = await callSystem("site_uploads", { p_code: LINK_CODE }, 20000); } catch (e) { uploadsInfo = { ok: false }; } }
  const mine = uploadsInfo && uploadsInfo.ok ? uploadsInfo.items.filter((u) => u.pet === pet.id && (u.kind === "photo" || u.kind === "profile_photo") && u.path && !/\.pdf$/i.test(u.path)).map((u) => u.path) : [];
  const fromUs = (await petReports()).filter((rc) => rc.pet === pet.name).flatMap((rc) => rc.photos || []);
  const paths = fromUs.concat(mine).filter((x, i, a) => a.indexOf(x) === i).slice(0, 24);
  const urls = await Promise.all(paths.map((path) => signedUrl(path, token)));
  return paths.map((path, i) => ({ path: path, url: urls[i] })).filter((x) => x.url);
}
function drawPetPhotos(panel, pet) {
  panel.append(ppTitle("Photos"));
  const grid = bookEl("div", "pp-photo-grid");
  const msg = bookEl("p", "hint", "Loading…");
  panel.append(grid, msg);
  petPhotoChoices(pet).then(function (list) {
    msg.textContent = list.length ? "After-groom photos from your visit summaries, and photos you've sent us. To change the profile photo, tap Customize." : (uploadsInfo && uploadsInfo.signedIn === false ? "Sign in with your email to see photos." : "No photos yet.");
    list.forEach(function (ph) { const img = document.createElement("img"); img.alt = pet.name; img.src = ph.url; img.className = "pp-grid-img"; grid.append(img); });
  });
}
// "When we like to come in" (Dec 20): the household's booking preferences, on every pet's Visits tab.
// Edit borrows the same form the check-in uses (#prefs-form), and puts it back afterwards.
function parkPrefsForm() {
  const f = document.getElementById("prefs-form"), home = document.getElementById("checkin-prefs");
  if (f && home && !home.contains(f)) home.querySelector(".text-block").after(f);
}
function prefsSummary(p) {
  const dayName = Object.fromEntries(PREF_DAYS.map(([d, l]) => [d, l.slice(0, 3)]));
  const whenName = { morning: "mornings", midday: "midday", afternoon: "afternoons", evening: "evenings" };
  const lines = [];
  const days = p.days || [];
  if (days.length) {
    const whens = [...new Set(days.flatMap((d) => prefWhenNow(d.when)))];
    lines.push(days.map((d) => dayName[d.day] || d.day).join(", ") + (whens.length && whens.length < 4 ? " · " + whens.map((w) => whenName[w] || w).join(", ") : " · any time"));
  }
  if (p.earliest_time) lines.push("Earliest arrival " + new Date("2000-01-01T" + p.earliest_time).toLocaleTimeString("en-CA", { hour: "numeric", minute: "2-digit" }));
  if (p.firm === true) lines.push("These are the only times that work");
  if (p.firm === false) lines.push("Best times, but flexible");
  if (p.how_often && p.how_often !== "help") lines.push("Every " + p.how_often + " weeks");
  if (p.spacing === "exact") lines.push("Keep the schedule exact");
  if (p.spacing === "week_either") lines.push("A week either way is fine");
  if (p.holiday) lines.push({ same_week: "Holiday closure: another day that same week", next_week: "Holiday closure: same day and time the week after", either: "Holiday closure: either is fine" }[p.holiday]);
  return lines;
}
async function drawWhenCard(panel) {
  const card = bookEl("div", "pp-when");
  card.append(bookEl("p", "pp-remember-title", "When we like to come in"), bookEl("p", "hint", "For your whole household. Changing this never moves a visit that's already booked."));
  panel.append(card);
  let n;
  try { n = await callSystem("site_needs", { p_code: LINK_CODE }, 20000); } catch (e) { n = null; }
  if (!n || n.ok === false) { card.append(bookEl("p", "hint", "Sorry, we couldn't load this. Please try again.")); return; }
  const lines = prefsSummary(n.prefs || {});
  const list = bookEl("ul", "pp-when-list");
  (lines.length ? lines : ["Not filled in yet"]).forEach((t) => list.append(bookEl("li", null, t)));
  const edit = bookEl("button", "skip", lines.length ? "Change" : "Fill it in"); edit.type = "button";
  edit.addEventListener("click", function () {
    returning.needs = n;
    showPrefs();
    const f = document.getElementById("prefs-form");
    const cancel = bookEl("button", "link-button pp-when-cancel", "Cancel"); cancel.type = "button";
    cancel.addEventListener("click", function () { parkPrefsForm(); redrawPets(); });
    list.remove(); edit.remove();
    card.append(f, cancel);
  });
  card.append(list, edit);
}
function drawPetReports(panel, pet, which) {
  panel.append(ppTitle(which === "assessments" ? "Skin and coat" : "Visits"));
  if (which === "assessments") panel.append(bookEl("p", "hint", "What we saw at the groom, not a diagnosis. Anything new or sore is one for your vet."));
  if (which === "summaries") drawWhenCard(panel);
  const list = bookEl("div");
  panel.append(list);
  showReportCards(list, { pet: pet.name, only: which }).then(function (shown) {
    if (!shown) list.append(bookEl("p", "hint", which === "assessments" ? "No skin and coat assessment yet." : "No visit summaries yet."));
    if (which === "summaries") {
      const all = bookEl("button", "skip", "All visits and balance"); all.type = "button";
      all.addEventListener("click", function () { location.hash = "screen-visits"; });
      panel.append(all);
    }
  });
}
function drawPetHealth(panel, pet) {
  panel.append(ppTitle("Health and details"));
  const box = panel;
  const br = comboInput("pf-breed-" + pet.id, "breeds", pet.species, true); br.value = pet.breed;
  box.append(field("Breed", br, "Not listed? Just type it in."));
  const w = makeInput("pf-weight-" + pet.id, "number", { min: "0.5", max: "250", step: "0.1", inputmode: "decimal" }, true); w.value = pet.weight == null ? "" : pet.weight;
  box.append(field("Weight (lb)", w));
  const bd = makeInput("pf-birth-" + pet.id, "date", {}, false); bd.max = new Date().toISOString().slice(0, 10); bd.value = pet.birthDate || "";
  box.append(field("Birthday", bd, pet.birthDate ? null : (pet.ageNote ? "On file: " + pet.ageNote + ". Add a birthday if you know it." : null)));
  const v = comboInput("pf-vet-" + pet.id, "vets", null, true); v.value = pet.vet;
  box.append(field("Veterinary clinic", v, "Not listed? Just type it in."));
  const rab = rabiesChoice("pf-rabies-" + pet.id);
  const map = { vaccinated: "yes", vet_note: "vet_note", not_vaccinated: "no" };
  if (map[pet.rabies]) rab.querySelector("#pf-rabies-" + pet.id + "-" + map[pet.rabies]).checked = true;
  box.append(rab);
  if (pet.rabies !== "vaccinated") box.append(rabiesProofBox(pet));
  { const hs = bookEl("button", "pill pp-health-save", "SAVE CHANGES"); hs.type = "submit"; box.append(hs); }   // submits the page form, like My details
}

// ---------- Notes, photos and rabies proof (photos need a proper sign-in) ----------
let uploadsInfo = null;
async function loadUploads() {
  try { uploadsInfo = await callSystem("site_uploads", { p_code: LINK_CODE }, 20000); } catch (e) { uploadsInfo = { ok: false }; }
  if (!uploadsInfo.ok) return;
  const token = await accessToken();
  const names = { note: "📝 Note", photo: "📷 Photo", vaccine_proof: "💉 Rabies proof", vet_call: "📞 Asked us to call your vet" };
  document.querySelectorAll("[data-uploads-for]").forEach(async function (list) {
    const items = uploadsInfo.items.filter((u) => u.pet === list.dataset.uploadsFor && u.kind !== "profile_photo").slice(0, 12);
    list.replaceChildren(...items.map(function (u) {
      const row = bookEl("div", "upload-row");
      row.append(bookEl("span", "hint", names[u.kind] + " · " + u.date), u.note ? bookEl("p", null, u.note) : "");
      if (u.path && token && !/\.pdf$/i.test(u.path)) {
        const img = document.createElement("img"); img.className = "upload-thumb"; img.alt = "Your photo";
        signedUrl(u.path, token).then((url) => { if (url) img.src = url; });
        row.append(img);
      }
      return row;
    }));
  });
  document.querySelectorAll("[data-needs-signin]").forEach((el) => (el.hidden = uploadsInfo.signedIn));
  document.querySelectorAll("[data-file-input]").forEach((el) => (el.disabled = !uploadsInfo.signedIn));
}
async function signedUrl(path, token) {
  try {
    const r = await fetch(SUPABASE_URL + "/storage/v1/object/sign/pet-uploads/" + path, { method: "POST",
      headers: { "Content-Type": "application/json", apikey: SUPABASE_KEY, Authorization: "Bearer " + token }, body: JSON.stringify({ expiresIn: 3600 }) });
    const d = await r.json();
    return d.signedURL ? SUPABASE_URL + "/storage/v1" + d.signedURL : null;
  } catch (e) { return null; }
}
// Photos are shrunk on the phone before sending (quicker, and plenty for us to see).
function shrinkImage(file) {
  return new Promise(function (resolve) {
    if (!/^image\//.test(file.type)) return resolve(file);
    const img = new Image();
    img.onload = function () {
      const scale = Math.min(1, 1600 / Math.max(img.width, img.height));
      const canvas = document.createElement("canvas");
      canvas.width = Math.round(img.width * scale); canvas.height = Math.round(img.height * scale);
      canvas.getContext("2d").drawImage(img, 0, 0, canvas.width, canvas.height);
      canvas.toBlob((b) => resolve(b || file), "image/jpeg", 0.85);
      URL.revokeObjectURL(img.src);
    };
    img.onerror = function () { resolve(file); };
    img.src = URL.createObjectURL(file);
  });
}
async function sendFiles(pet, files, kind, note, status) {
  const token = await accessToken();
  if (!token || !uploadsInfo || !uploadsInfo.signedIn) { status.textContent = "Please sign in with your email to send photos."; status.hidden = false; return false; }
  for (const file of Array.from(files).slice(0, 3)) {
    if (file.size > 25 * 1024 * 1024) { status.textContent = "That file is too big. Please try a smaller one."; status.hidden = false; return false; }
    const blob = await shrinkImage(file);
    const pdf = file.type === "application/pdf";
    const path = uploadsInfo.clientId + "/" + pet.id + "/" + Date.now() + "-" + Math.random().toString(36).slice(2, 8) + (pdf ? ".pdf" : ".jpg");
    const r = await fetch(SUPABASE_URL + "/storage/v1/object/pet-uploads/" + path, { method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: "Bearer " + token, "Content-Type": pdf ? "application/pdf" : "image/jpeg", "x-upsert": "false" }, body: blob });
    if (!r.ok) { status.textContent = "Sorry, that photo didn't send. Please try again."; status.hidden = false; return false; }
    const saved = await callSystem("site_add_upload", { p: { code: LINK_CODE, pet: pet.id, kind: kind, path: path, note: note } }, 20000).catch(() => ({ ok: false }));
    if (!saved.ok) { status.textContent = "Sorry, that didn't save. Please try again."; status.hidden = false; return false; }
    note = "";  // the note goes with the first photo only
  }
  return true;
}
// A photo just for the profile picture (Dec 20): private folder, not sent to a visit.
async function sendProfilePhoto(pet, file, status) {
  const fail = function (msg) { status.textContent = msg; status.hidden = false; return null; };
  const token = await accessToken();
  if (!uploadsInfo || !uploadsInfo.ok) { try { uploadsInfo = await callSystem("site_uploads", { p_code: LINK_CODE }, 20000); } catch (e) { uploadsInfo = { ok: false }; } }
  if (!token || !uploadsInfo.signedIn) return fail("Please sign in with your email to upload a photo.");
  if (!/^image\//.test(file.type)) return fail("Please choose a photo.");
  if (file.size > 25 * 1024 * 1024) return fail("That photo is too big. Please try a smaller one.");
  const blob = await shrinkImage(file);
  if (blob === file && !/^image\/(jpeg|png|webp)$/.test(file.type)) return fail("Sorry, we couldn't open that photo. Please try a JPG or PNG.");
  const path = uploadsInfo.clientId + "/" + pet.id + "/profile-" + Date.now() + "-" + Math.random().toString(36).slice(2, 8) + ".jpg";
  let r;
  try {
    r = await fetch(SUPABASE_URL + "/storage/v1/object/pet-uploads/" + path, { method: "POST",
      headers: { apikey: SUPABASE_KEY, Authorization: "Bearer " + token, "Content-Type": blob.type || "image/jpeg", "x-upsert": "false" }, body: blob });
  } catch (e) { r = { ok: false }; }
  if (!r.ok) return fail("Sorry, that photo didn't upload. Please try again.");
  const saved = await callSystem("site_add_upload", { p: { code: LINK_CODE, pet: pet.id, kind: "profile_photo", path: path } }, 20000).catch(() => ({ ok: false }));
  if (!saved.ok) return fail("Sorry, that didn't save. Please try again.");
  loadUploads();
  return { path: path, url: URL.createObjectURL(blob) };
}
function fileInput(accept) {
  const f = document.createElement("input"); f.type = "file"; f.accept = accept; f.multiple = accept.indexOf("pdf") === -1;
  f.setAttribute("data-file-input", ""); f.className = "file-input";
  return f;
}
function uploadsBox(pet) {
  const wrap = bookEl("div", "uploads-box");
  wrap.append(bookEl("p", "book-label", "Notes & photos for us"),
    bookEl("p", "hint", "Anything you'd like us to see before " + pet.name + "'s next visit, like a spot you're worried about. It's added to their next appointment."));
  const note = document.createElement("textarea"); note.rows = 2; note.maxLength = 1000; note.className = "book-textarea";
  note.placeholder = "Write a note (optional)";
  const files = fileInput("image/*");
  const signin = bookEl("p", "hint", "To add photos, sign in with your email."); signin.setAttribute("data-needs-signin", "");
  const send = bookEl("button", "skip", "SEND TO US"); send.type = "button";
  const status = bookEl("p", "status"); status.hidden = true;
  const list = bookEl("div", "upload-list"); list.dataset.uploadsFor = pet.id;
  send.addEventListener("click", async function () {
    status.hidden = true;
    const text = note.value.trim();
    if (!text && !files.files.length) { status.textContent = "Add a note or a photo first."; status.hidden = false; return; }
    send.disabled = true; send.textContent = "Sending…";
    let ok;
    if (files.files.length) ok = await sendFiles(pet, files.files, "photo", text, status);
    else {
      const r = await callSystem("site_add_upload", { p: { code: LINK_CODE, pet: pet.id, kind: "note", note: text } }, 20000).catch(() => ({ ok: false }));
      ok = r.ok; if (!ok) { status.textContent = "Sorry, that didn't send. Please try again."; status.hidden = false; }
    }
    send.disabled = false; send.textContent = "SEND TO US";
    if (ok) { note.value = ""; files.value = ""; status.textContent = "✓ Sent! Thank you."; status.hidden = false; loadUploads(); }
  });
  wrap.append(note, files, signin, send, status, list);
  return wrap;
}
function rabiesProofBox(pet) {
  const wrap = bookEl("div", "uploads-box");
  wrap.append(bookEl("p", "book-label", "Rabies proof for " + pet.name),
    bookEl("p", "hint", "Upload a photo or PDF of the vaccine certificate or a note from your vet, or we can call your vet to confirm. Whichever you prefer."));
  const files = fileInput("image/*,application/pdf");
  const signin = bookEl("p", "hint", "To upload, sign in with your email."); signin.setAttribute("data-needs-signin", "");
  const up = bookEl("button", "skip", "UPLOAD PROOF"); up.type = "button";
  const call = bookEl("button", "link-button", "Please call my vet to confirm instead"); call.type = "button";
  const status = bookEl("p", "status"); status.hidden = true;
  up.addEventListener("click", async function () {
    if (!files.files.length) { status.textContent = "Choose the photo or PDF first."; status.hidden = false; return; }
    up.disabled = true;
    const ok = await sendFiles(pet, [files.files[0]], "vaccine_proof", "", status);
    up.disabled = false;
    if (ok) { files.value = ""; status.textContent = "✓ Thank you! We'll check it."; status.hidden = false; loadUploads(); }
  });
  call.addEventListener("click", async function () {
    call.disabled = true;
    const r = await callSystem("site_add_upload", { p: { code: LINK_CODE, pet: pet.id, kind: "vet_call" } }, 20000).catch(() => ({ ok: false }));
    status.textContent = r.ok ? "✓ Got it. We'll call your vet to confirm." : "Sorry, that didn't send. Please try again.";
    status.hidden = false; if (!r.ok) call.disabled = false; else loadUploads();
  });
  wrap.append(files, signin, up, call, status);
  return wrap;
}
// "Has passed away" / "no longer with me", asked gently and confirmed first.
function petGoneBox(pet) {
  const wrap = bookEl("div", "pet-gone");
  const open = bookEl("button", "link-button", "Is " + pet.name + " no longer with you?");
  open.type = "button";
  const panel = bookEl("div", "pet-gone-panel"); panel.hidden = true;
  open.addEventListener("click", function () { panel.hidden = !panel.hidden; });
  const send = async function (reason) {
    panel.querySelectorAll("button").forEach((b) => (b.disabled = true));
    let r;
    try { r = await callSystem("site_pet_gone", { p: { code: LINK_CODE, pet: pet.id, reason: reason } }, 20000); } catch (e) { r = { ok: false }; }
    if (!r.ok) { panel.querySelectorAll("button").forEach((b) => (b.disabled = false)); return; }
    book.options = null; returning = null;  // their pages reload without this pet
    wrap.replaceChildren(bookEl("p", "text-block", reason === "passed_away"
      ? "We're so sorry for your loss. Thank you for letting us know, and for letting us be part of " + pet.name + "'s life."
      : "Thank you for letting us know. We've updated " + pet.name + "'s file."));
  };
  const passed = bookEl("button", "skip", pet.name + " has passed away"); passed.type = "button";
  passed.addEventListener("click", () => send("passed_away"));
  const rehomed = bookEl("button", "skip", pet.name + " now lives elsewhere"); rehomed.type = "button";
  rehomed.addEventListener("click", () => send("rehomed"));
  panel.append(bookEl("p", "hint", "We'll take " + pet.name + " off your page and look after any upcoming appointments for you."), passed, rehomed);
  wrap.append(open, panel);
  return wrap;
}
document.getElementById("profile-form").addEventListener("submit", async function (event) {
  if (event.target !== event.currentTarget) return;   // the borrowed booking preferences form saves itself
  event.preventDefault();
  const form = event.target;
  const msg = document.getElementById("profile-msg");
  msg.hidden = true;
  form.querySelectorAll("[data-phone]").forEach((el) => el.setCustomValidity(el.value.trim() && !isValidPhone(el.value) ? PHONE_MESSAGE : ""));
  checkAddresses(form);
  if (!form.reportValidity()) return;
  const v = (id) => { const el = document.getElementById(id); return el ? el.value.trim() : ""; };
  const changed = (now, was) => (now !== String(was == null ? "" : was) ? now : "");
  if (v("pf-emergency-name") && !v("pf-emergency-phone")) { msg.textContent = "Please add the new emergency contact's phone."; msg.hidden = false; return; }
  if (v("pf-emergency-phone") && samePhone(v("pf-emergency-phone"), v("pf-phone") || profile.phone)) { msg.textContent = SAME_PHONE_MESSAGE; msg.hidden = false; return; }
  const rabiesMap = { vaccinated: "yes", vet_note: "vet_note", not_vaccinated: "no" };
  const data = { code: LINK_CODE, phone: changed(v("pf-phone"), profile.phone), email: changed(v("pf-email"), profile.email),
    address: changed(v("pf-address"), profile.address), emergencyName: v("pf-emergency-name"), emergencyPhone: v("pf-emergency-phone"),
    pets: profile.pets.map((pet) => ({ id: pet.id, breed: changed(v("pf-breed-" + pet.id), pet.breed),
      weight: changed(v("pf-weight-" + pet.id), pet.weight), birthDate: changed(v("pf-birth-" + pet.id), pet.birthDate || ""),
      vet: changed(v("pf-vet-" + pet.id), pet.vet),
      rabies: changed(radioValue("pf-rabies-" + pet.id), rabiesMap[pet.rabies] || "") })) };
  const button = form.querySelector("button[type=submit]");
  button.disabled = true;
  let r;
  try { r = await callSystem("site_update_profile", { p: data }, 20000); } catch (e) { r = { ok: false }; }
  button.disabled = false;
  const errors = { phone: "That phone number doesn't look right.", emergency_phone: "The emergency contact's phone doesn't look right.", email: "That email doesn't look right.", address: ADDRESS_MESSAGE };
  // On a pet's Health tab the message goes right under its Save button (the page's own Save is hidden there).
  const nearSave = function (text) { const hs = document.querySelector(".pp-health-save"); if (hs) { const m = bookEl("p", "status", text); m.setAttribute("role", "status"); hs.after(m); } };
  if (!r.ok) { msg.textContent = errors[r.error] || "Sorry, that didn't save. Please try again."; msg.hidden = false; nearSave(msg.textContent); return; }
  book.options = null;  // booking uses the new weight, etc.
  await showProfile();
  msg.textContent = "✓ Saved. Thank you!"; msg.hidden = false; nearSave(msg.textContent);
});

// ---------------- Visits & balance (read only) ----------------
async function showVisits() {
  const list = document.getElementById("visits-list");
  const bal = document.getElementById("visits-balance");
  list.replaceChildren(); bal.hidden = true;
  document.getElementById("visits-loading").hidden = false;
  let r;
  try { r = await callSystem("site_history", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  document.getElementById("visits-loading").hidden = true;
  if (!r.ok) { list.append(bookEl("p", "status", "Sorry, we couldn't load your visits. Please try again.")); return; }
  if (Number(r.balance) > 0) {
    bal.replaceChildren(bookEl("p", "book-confirm-title", "Balance: " + dollars(r.balance)),
      ...r.balanceItems.map((b) => bookEl("p", null, b.what + " · " + dollars(b.amount) + (b.reason ? " (" + b.reason + ")" : ""))),
      bookEl("p", "hint", "This is added to your next visit. Questions? Just ask us."));
    bal.hidden = false;
  }
  await showReportCards(list);
  if (!r.visits.length) { list.append(bookEl("p", "text-block", "No past visits on file yet.")); return; }
  list.append(bookEl("h3", "section-title", "Past visits"));
  const fmt = new Intl.DateTimeFormat("en-CA", { weekday: "short", month: "short", day: "numeric", year: "numeric", timeZone: "UTC" });
  r.visits.forEach(function (v) {
    const card = bookEl("div", "visit-card");
    card.append(bookEl("p", "visit-date", fmt.format(new Date(v.date + "T12:00:00Z"))));
    (v.items || []).forEach((i) => card.append(bookEl("p", null, [i.pet, i.service].filter(Boolean).join(" · "))));
    if (v.paid != null) card.append(bookEl("p", "hint", "Paid " + dollars(v.paid)));
    if (v.paid != null && v.id && window.CrzyReceipt) {
      const rb = bookEl("button", "skip receipt-btn", "RECEIPT"); rb.type = "button";
      const rm = bookEl("p", "hint"); rm.setAttribute("role", "status");
      rb.addEventListener("click", async function () {
        rb.disabled = true; rm.textContent = "";
        const w = window.CrzyReceipt.open();
        let x; try { x = await callSystem("site_receipt", { p: { code: LINK_CODE, visit: v.id } }, 20000); } catch (e) { x = { ok: false }; }
        rb.disabled = false;
        if (!x.ok) { if (w) w.close(); rm.textContent = "Sorry, we couldn't load that receipt. Please try again."; return; }
        if (!window.CrzyReceipt.print(x.receipt, w)) rm.textContent = "Your browser blocked the print window. Please allow pop-ups for this site, then tap Receipt again.";
      });
      card.append(rb, rm);
    }
    list.append(card);
  });
}

// Visit summaries from the groomer (newest first). Every one stays visible (plan 15: no newest-10 limit).
const RC_LABELS = { coat: "Coat", skin: "Skin", ears: "Ears", eyes: "Eyes", nails: "Nails", sanitary: "Sanitary area", mood: "How they did" };
// opts (pet profile tabs): { pet: name, only: "assessments" | "summaries" }. Returns true when it showed something.
async function showReportCards(list, opts) {
  opts = opts || {};
  let r;
  try { r = await callSystem("site_reports", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  if (r.ok && opts.pet) r.reports = r.reports.filter((rc) => rc.pet === opts.pet);
  if (!r.ok || !r.reports.length) return false;
  const token = await accessToken();
  const fmt = new Intl.DateTimeFormat("en-CA", { weekday: "short", month: "short", day: "numeric", year: "numeric", timeZone: "UTC" });
  // Skin and coat assessments (SH-16) get their own heading and look, above the visit summaries.
  const CA = window.CrzyAssess;
  let assessments = CA ? r.reports.filter((rc) => CA.isAssessment(rc.checks)) : [];
  let summaries = r.reports.filter((rc) => assessments.indexOf(rc) === -1);
  if (opts.only === "assessments") summaries = [];
  if (opts.only === "summaries") assessments = [];
  if (!assessments.length && !summaries.length) return false;
  if (assessments.length) list.append(bookEl("h3", "section-title", assessments.length === 1 ? "Skin and coat assessment" : "Skin and coat assessments"));
  assessments.forEach(function (rc, i) {
    const card = document.createElement("details");
    card.className = "as-client";
    if (i === 0) card.open = true;
    const sum = document.createElement("summary");
    sum.append(speciesIcon(rc.species === "cat"), document.createTextNode(rc.pet + "'s assessment · " + fmt.format(new Date(rc.date + "T12:00:00Z"))));
    card.append(sum);
    const d = { pet: rc.pet, species: rc.species, date: fmt.format(new Date(rc.date + "T12:00:00Z")), by: rc.by, checks: rc.checks,
      note: rc.note, homeCare: rc.homeCare, photos: [] };
    const doc = bookEl("div", "as-doc");
    const draw = () => { doc.innerHTML = CA.html(d); };
    draw();
    card.append(doc);
    // Photos: signed links load after the card shows.
    if (token && (rc.photos || []).length) {
      Promise.all(rc.photos.map((path) => signedUrl(path, token))).then((urls) => { d.photos = urls.filter(Boolean); draw(); });
    }
    const row = bookEl("div", "as-actions");
    const pr = bookEl("button", "skip as-print", "Print or save as PDF"); pr.type = "button";
    const prMsg = bookEl("p", "as-print-msg"); prMsg.setAttribute("role", "status");
    pr.addEventListener("click", function () { prMsg.textContent = CA.print(d) ? "" : "Your browser blocked the print window. Please allow pop-ups for this site, then tap Print again."; });
    const learn = bookEl("button", "link-button", "Learn more in Skin and Coat School"); learn.type = "button";
    learn.addEventListener("click", function () { location.hash = "screen-feed"; });
    row.append(pr, learn);
    card.append(row, prMsg);
    list.append(card);
  });
  if (!summaries.length) return true;
  list.append(bookEl("h3", "section-title", "Visit summaries"));
  summaries.forEach(function (rc, i) {
    const card = document.createElement("details");
    card.className = "rc-client";
    if (i === 0) card.open = true;
    const sum = document.createElement("summary");
    sum.append(speciesIcon(rc.species === "cat"), document.createTextNode(rc.pet + "'s visit on " + fmt.format(new Date(rc.date + "T12:00:00Z"))));
    card.append(sum);
    const grid = bookEl("dl", "review-list");
    const keys = Object.keys(RC_LABELS).concat(Object.keys(rc.checks || {}).filter((k) => !(k in RC_LABELS)));
    keys.filter((k) => rc.checks && rc.checks[k]).forEach(function (k) {
      if (!(rc.checks[k] || []).length) return;
      grid.append(bookEl("dt", null, RC_LABELS[k] || k), bookEl("dd", null, rc.checks[k].join(", ")));
    });
    card.append(grid);
    if (rc.homeCare) {
      card.append(bookEl("p", "book-label", "At home"));
      const ul = bookEl("ul", "book-reasons");
      rc.homeCare.split("\n").filter(Boolean).forEach((t) => ul.append(bookEl("li", null, t)));
      card.append(ul);
    }
    if (rc.note && rc.note.trim()) card.append(bookEl("p", "text-block", "“" + rc.note.trim() + "”" + (rc.by ? " (" + rc.by + ")" : "")));
    (rc.photos || []).forEach(function (path) {
      if (!token) return;
      const img = document.createElement("img"); img.className = "upload-thumb"; img.alt = rc.pet + " after the groom";
      signedUrl(path, token).then((url) => { if (url) img.src = url; });
      card.append(img);
    });
    const learn = bookEl("button", "link-button", "Learn more in Skin and Coat School"); learn.type = "button";
    learn.addEventListener("click", function () { location.hash = "screen-feed"; });
    card.append(learn);
    card.append(bookEl("p", "hint fixup-line", FIXUP_LINE));
    list.append(card);
  });
  return true;
}

// ---------------- New client → first booking ----------------
// After the new-client form: sign in with the email they just gave, then the
// usual check-in (only what's still missing) and straight into booking.
let pendingSigninEmail = "";
function showIntakeNext() {
  const email = (document.getElementById("d-email") || {}).value || "";
  document.getElementById("intake-email-shown").textContent = email.trim();
}
document.getElementById("intake-book").addEventListener("click", function () {
  pendingSigninEmail = ((document.getElementById("d-email") || {}).value || "").trim().toLowerCase();
  location.hash = "screen-returning";
  setTimeout(function () {
    const box = document.getElementById("signin-email");
    if (!box || !pendingSigninEmail) return;
    box.value = pendingSigninEmail;
    pendingSigninEmail = "";
    document.getElementById("signin-email-form").requestSubmit();
  }, 300);
});

// ---------------- Sign-in screens ----------------
let signinEmail = "";
function signinStatus(text) { const p = document.getElementById("signin-status"); p.textContent = text || ""; p.hidden = !text; }
document.getElementById("signin-email-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  signinEmail = document.getElementById("signin-email").value.trim().toLowerCase();
  signinStatus("Sending your code…");
  try {
    await authFetch("otp", { email: signinEmail, create_user: true });
    document.getElementById("signin-sent-to").textContent = signinEmail;
    document.getElementById("signin-email-form").hidden = true;
    document.getElementById("signin-code-form").hidden = false;
    signinStatus("");
    resendCountdown(60);
    document.getElementById("signin-code").focus();
  } catch (e) {
    signinStatus(/rate|seconds/i.test(e.message) ? "Please wait a minute, then try again." : "Sorry, we couldn't send the code. Please try again, or call us at (905) 960-2142.");
  }
});
// A new code (the old one stops working). Supabase allows one a minute, so the button counts down.
let resendTimer = null;
function resendCountdown(seconds) {
  const b = document.getElementById("signin-resend");
  clearInterval(resendTimer);
  const tick = function () {
    if (seconds <= 0) { clearInterval(resendTimer); b.disabled = false; b.textContent = "SEND ME A NEW CODE"; return; }
    b.disabled = true; b.textContent = "New code available in " + seconds + "s"; seconds--;
  };
  tick(); resendTimer = setInterval(tick, 1000);
}
document.getElementById("signin-resend").addEventListener("click", async function () {
  signinStatus("Sending a new code…");
  try {
    await authFetch("otp", { email: signinEmail, create_user: true });
    document.getElementById("signin-code").value = "";
    signinStatus("New code sent! Use the newest email; older codes no longer work.");
    resendCountdown(60);
    document.getElementById("signin-code").focus();
  } catch (e) {
    signinStatus(/rate|seconds/i.test(e.message) ? "Please wait a minute, then tap again." : "Sorry, we couldn't send the code. Please try again, or call us at (905) 960-2142.");
  }
});
document.getElementById("signin-restart").addEventListener("click", function () {
  document.getElementById("signin-code-form").hidden = true;
  document.getElementById("signin-email-form").hidden = false;
  signinStatus("");
});
document.getElementById("signin-code-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  signinStatus("Checking…");
  let session;
  try {
    session = await authFetch("verify", { type: "email", email: signinEmail, token: document.getElementById("signin-code").value.replace(/\D/g, "") });
    saveAuth(session);
  } catch (e) { signinStatus("That code didn't work or has expired. Check it, or tap \"Send me a new code\"."); return; }
  const mine = await callSystem("claim_my_client", {}, 20000).catch(() => ({ ok: false }));
  if (mine.ok) {
    rememberClient(mine.code);
    location.replace(location.pathname + "?c=" + encodeURIComponent(mine.code) + "#screen-returning");
    return;
  }
  // The accounting email typed here by mistake: open Accounting, with its own saved sign-in.
  if (mine.error === "notfound") {
    const acct = await callSystem("accountant_home", {}, 15000).catch(() => null);
    if (acct && acct.accountant === true) {
      const a = savedAuth();
      saveAuth(null);
      try { localStorage.setItem("crzy4k9s-books", JSON.stringify(Object.assign({ token_type: "bearer", expires_in: 3600, user: session.user }, a))); } catch (e) { /* she signs in on that page instead */ }
      location.href = "accounting/";
      return;
    }
  }
  saveAuth(null);
  if (mine.error === "staff") { location.href = "/staff/"; return; }   // Shauntra and Ellice use the staff screens
  signinStatus(mine.error === "notfound"
    ? "We couldn't find that email on file. New to us? Tap \"Start here\" below. Already a client? Open \"No email on file\" below and we'll add it."
    : "Sorry, something went wrong. Please try again, or call us at (905) 960-2142.");
});

async function loadReturning() {
  if (!LINK_CODE) return showReturningPart("ret-lost");
  if (returning && !refreshHomeLater) return showReturningPart("ret-found");
  if (returning && refreshHomeLater) {
    // Quietly fetch again so their newest request shows under Notifications.
    refreshHomeLater = false;
    showReturningPart("ret-found");
    const fresh = await getFromSheet({ code: LINK_CODE });
    if (fresh.ok) { returning = fresh; showAppointments(); }
    return;
  }

  showReturningPart("ret-loading");
  const result = await getFromSheet({ code: LINK_CODE });
  if (result.ok) {
    returning = result;
    try { returning.needs = await callSystem("site_needs", { p_code: LINK_CODE }, 20000); } catch (e) { returning.needs = null; }
    showAppointments();
    showReturningPart("ret-found");
    rememberClient(LINK_CODE);
    document.getElementById("client-signout").hidden = false;
    showScreen(currentScreenId()); // now that we know who it is, show the bottom buttons
  } else if (result.error === "notfound" && await showWelcomeBack()) {
    // Inactive account: "Welcome back" (they choose; nothing changes until they do).
  } else if (result.error === "notfound") {
    forgetClient();
    linkNotFound = true;
    updatePublicNav(currentScreenId());
    showReturningPart("ret-lost");
  } else {
    showReturningPart("ret-error");
  }
}

// Builds the appointment cards: one card per day (2 pets on the same day share a card).
// Tapping a card opens it to show each appointment, with its own CANCEL VISIT button.
function showAppointments() {
  selectedPet = -1;   // Home shows every pet together
  drawDashboard();
  const list = document.getElementById("ret-list");
  list.innerHTML = "";

  // If the report says which pet each appointment is for, show only this pet's
  // (plus any without a pet). Otherwise everyone's appointments show together.
  const pets = returning.pets || [];
  const current = selectedPet >= 0 ? pets[selectedPet] : null; // null = all pets
  const visible = returning.appointments.filter(function (appt) {
    const names = (appt.pets && appt.pets.length ? appt.pets : (appt.pet ? [appt.pet] : []))
      .map(function (n) { return n.toLowerCase(); });
    return !current || !names.length || names.indexOf(current.name.toLowerCase()) !== -1;
  });

  document.getElementById("appts-title").textContent = visible.length;

  const byDay = {};
  visible.forEach(function (appt) {
    (byDay[appt.date] = byDay[appt.date] || []).push(appt);
  });

  Object.keys(byDay).sort().forEach(function (date) {
    const appts = byDay[date];
    const d = date.split("-").map(Number);
    const day = new Date(d[0], d[1] - 1, d[2]);

    const card = document.createElement("details");
    card.className = "day-card";
    const summary = document.createElement("summary");

    const badge = document.createElement("span");
    badge.className = "day-badge month-" + d[1]; // each month has its own colour
    const num = document.createElement("b");
    num.textContent = d[2];
    const month = document.createElement("small");
    month.textContent = day.toLocaleDateString("en-CA", { month: "short" }).replace(".", "");
    badge.append(num, month);

    const text = document.createElement("span");
    text.className = "day-text";
    const name = document.createElement("span");
    name.className = "day-name";
    name.textContent = day.toLocaleDateString("en-CA", { weekday: "long" });
    const times = document.createElement("span");
    times.className = "day-times";
    // Pet names first and bold, then the time: "Rex & Luna 1:00 PM"
    appts.forEach(function (a) {
      const line = document.createElement("span");
      line.className = "day-line";
      if (a.pet) {
        const who = document.createElement("b");
        who.textContent = a.pet + " ";
        line.appendChild(who);
      }
      line.append(a.time);
      times.appendChild(line);
    });
    text.append(name, times);

    const chevron = document.createElement("span");
    chevron.className = "chevron";
    chevron.setAttribute("aria-hidden", "true");
    summary.append(badge, text, chevron);
    card.appendChild(summary);

    const body = document.createElement("div");
    body.className = "day-body";
    appts.forEach(function (appt) {
      const item = document.createElement("div");
      item.className = "appt";
      const when = document.createElement("p");
      when.className = "appt-time";
      when.textContent = appt.time;
      item.appendChild(when);
      if (appt.pet) {
        const pet = document.createElement("p");
        pet.className = "appt-pet";
        pet.textContent = appt.pet;
        item.appendChild(pet);
      }
      const what = document.createElement("p");
      what.textContent = appt.service;
      const cancel = document.createElement("button");
      cancel.type = "button";
      cancel.className = "skip";
      cancel.textContent = "CANCEL VISIT";
      cancel.dataset.ticket = appt.ticket;
      cancel.dataset.go = "screen-cancel";
      const move = document.createElement("button");
      move.type = "button";
      move.className = "skip";
      move.textContent = "MOVE";
      move.dataset.move = appt.ticket;
      const add = document.createElement("button");
      add.type = "button"; add.className = "skip"; add.textContent = "ADD TO THIS VISIT";
      add.dataset.addons = appt.ticket; add.hidden = !addOns.on;
      item.append(what, add, move, cancel, pickupBox(appt));
      body.appendChild(item);
    });
    card.appendChild(body);

    const li = document.createElement("li");
    li.className = "day-item";
    li.appendChild(card);
    list.appendChild(li);
  });
  document.getElementById("dash-all").hidden = visible.length < 2;
  // Always there: with no visits booked they can still tell us about a change (a pet who has passed away, a move…).
  const caLink = document.getElementById("cancel-all-link");
  caLink.hidden = false;
  caLink.textContent = returning.appointments.length ? "Cancel all my visits" : "Tell us about a change";
  showNotifications();
  showPlans();
  showYear();
  showRewards();
  drawHomeTiles();
  drawAccounting();
}

// ---------------- Home dashboard ----------------
function drawDashboard() {
  const full = (returning.needs && returning.needs.name) || "";
  const first = full.replace(/^TEST\s+/i, "").split(/\s+/)[0];
  document.getElementById("dash-hello").textContent = first ? "Hi " + first + "!" : "Welcome back!";
  drawHomePets();
  if (petOks === null) loadPetOks(); else drawPetOks();
  document.getElementById("dash-vip-chip").hidden = !returning.vip;
  // Newest Learn post.
  const post = typeof POSTS !== "undefined" ? POSTS.filter((x) => !x.low).sort((a, b) => b.date.localeCompare(a.date))[0] : null;
  document.getElementById("dash-learn").hidden = !post;
  if (post) {
    document.getElementById("dash-learn-title").textContent = forSide(post.title, "all");   // {pets} becomes "pets"
    document.getElementById("dash-learn").onclick = function () {
      openPostByTitle(post.title);
    };
  }
}
// ---------------- Calmer Home (Dec 29) ----------------
// The next visit wears the look the family set up on the Pets page (banner, colour, photo). site_get has names only,
// so the Pets page's own copy (site_profile) is fetched once per change; until it arrives the plain look shows.
let homeProfileAskedFor = null;   // Home's pet list when we last fetched the profile page
function homePets() {
  if (profile && profile.ok) return profile.pets;
  return (returning.pets || []).map((p) => ({ id: p.id, name: p.name, breed: p.breed, species: /cat/i.test(p.type || p.species || "") ? "cat" : "dog" }));
}
const clockMin = (t) => { const m = /^(\d{1,2}):(\d{2})\s*([AP]M)$/i.exec(t || ""); return m ? ((+m[1] % 12) + (/p/i.test(m[3]) ? 12 : 0)) * 60 + +m[2] : 0; };
const apptPets = (a) => (a.pets && a.pets.length ? a.pets : (a.pet ? [a.pet] : [])).map((n) => n.toLowerCase());
const homeVisits = () => (returning.appointments || []).slice().sort((a, b) => a.date.localeCompare(b.date) || clockMin(a.time) - clockMin(b.time));
function homeDay(date, options) {
  const d = date.split("-").map(Number);
  return new Date(d[0], d[1] - 1, d[2]).toLocaleDateString("en-CA", options);
}
function openPetProfile(pet) {
  profilePetId = pet.id; profileTab = "about";
  const go = document.querySelector('[data-acct="screen-profile"][data-part="pets"]');
  if (go) go.click(); else goTo("screen-profile");
}
// A pet's photo in their own colour; tap it to open their profile.
function homePetPhoto(pet, cls) {
  const b = bookEl("button", "hm-photo-btn"); b.type = "button";
  b.setAttribute("aria-label", "Open " + pet.name + "'s profile");
  b.style.setProperty("--pp-accent", bannerColour(pet.bannerColour));
  b.append(petPhotoFrame(pet, "pp-photo " + cls));
  b.addEventListener("click", () => openPetProfile(pet));
  return b;
}
// The banner: one pet = theirs. Together = the family card's banner if they picked one, otherwise side by side.
function homeBanner(pets) {
  const c = profile && profile.ok ? profile.card : null;
  if (pets.length > 1 && c && c.banner) return bannerEl(c.banner, c.colour || "red", "hm-banner");
  const row = bookEl("div", "hm-banner hm-banner-split");
  (pets.length ? pets.slice(0, 3) : [{}]).forEach((p) => row.append(bannerEl(p.banner || "spots", p.bannerColour || "red", "hm-banner-part", 360 / Math.max(1, Math.min(3, pets.length)))));
  return row;
}
function drawHomePets() {
  if (!returning) return;
  const names = (list) => (list || []).map((p) => p.name).sort().join("|");
  const homeKey = names(returning.pets);
  const full = profile && profile.ok ? profile : null;
  if (full && full.callMe) document.getElementById("dash-hello").textContent = "Hi " + full.callMe + "!";
  drawNextVisit();
  // Pets who aren't in the next visit card: one slim row each, in their own look.
  const visits = homeVisits();
  const going = visits.filter((v) => v.date === visits[0].date).flatMap(apptPets);
  const rest = homePets().filter((p) => visits.length && going.indexOf(p.name.toLowerCase()) === -1);
  const box = document.getElementById("dash-pets");
  box.hidden = !rest.length;
  box.replaceChildren(...rest.map(function (pet) {
    const b = bookEl("button", "hm-pet"); b.type = "button";
    b.style.setProperty("--pp-accent", bannerColour(pet.bannerColour));
    const own = visits.find((v) => apptPets(v).indexOf(pet.name.toLowerCase()) > -1);
    const words = bookEl("span", "hm-pet-words");
    words.append(bookEl("b", null, pet.name), bookEl("small", null, own ? "Next visit " + homeDay(own.date, { weekday: "short", month: "short", day: "numeric" }) + ", " + own.time : "Nothing booked yet"));
    b.append(petPhotoFrame(pet, "pp-photo hm-photo-small"), words, bannerEl(pet.banner || "spots", pet.bannerColour || "red", "hm-pet-banner", 60));
    b.addEventListener("click", () => openPetProfile(pet));
    return b;
  }));
  // First time on Home: fetch the same page the Pets tab uses, then draw again with the family's choices.
  if ((!full || names(full.pets) !== homeKey) && homeProfileAskedFor !== homeKey && LINK_CODE && (returning.pets || []).length) {
    homeProfileAskedFor = homeKey;
    callSystem("site_profile", { p_code: LINK_CODE }, 20000).then(function (r) {
      if (r && r.ok) { profile = r; drawHomePets(); }
    }).catch(function () { /* the plain look stays */ });
  }
}

// Dog / cat line icons (no emojis): round ears for dogs, pointed ears for cats.
function speciesIcon(cat) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("aria-hidden", "true"); svg.setAttribute("class", "species-icon");
  const d = cat
    ? ["M5 4.5l3.2 4.2h7.6L19 4.5v9.5a7 7 0 0 1-14 0z", "M9.3 13h.01M14.7 13h.01", "M12 15.3l-1 1h2z", "M3.5 15.5h4M16.5 15.5h4"]
    : ["M7 8.5C4.5 7 3 9.5 3.5 12.5c.4 2.3 2 2.7 3 2.2", "M17 8.5c2.5-1.5 4 1 3.5 4-.4 2.3-2 2.7-3 2.2", "M7 8.5C8.2 6.5 10 6 12 6s3.8.5 5 2.5c1 1.8 1 6.5-1 9-1 1.3-2.4 2-4 2s-3-.7-4-2c-2-2.5-2-7.2-1-9z", "M10 12.5h.01M14 12.5h.01", "M11 16h2l-1 1.2z"];
  d.forEach(function (x) { const path = document.createElementNS(ns, "path"); path.setAttribute("d", x); svg.append(path); });
  return svg;
}

// Accounting button (Jan 1, 2027): only for the salon's accountant, who is a client too. Needs the email sign-in.
async function drawAccounting() {
  const b = document.getElementById("dash-accounting"), n = document.getElementById("dash-accounting-new");
  b.hidden = true;
  if (!savedAuth()) return;
  let r;
  try { r = await callSystem("accountant_home", {}, 15000); } catch (e) { return; }
  if (!r || (r.accountant !== true && r.door !== true)) return;
  // One email for both: straight in. A separate accounting email: her accounting page, with its own sign-in.
  b.href = r.accountant ? "staff/?accounting" : "accounting/";
  n.hidden = !(r.answers > 0); n.textContent = r.answers || "";
  b.setAttribute("aria-label", "Accounting" + (r.answers > 0 ? ", " + r.answers + (r.answers === 1 ? " new answer" : " new answers") : ""));
  b.hidden = false;
}

// Balance + Last visit rows (both open Visit history). Same numbers as the Visit history page (site_history).
async function drawHomeTiles() {
  const amt = document.getElementById("dash-balance-amount"), when = document.getElementById("dash-last-when");
  let r;
  try { r = await callSystem("site_history", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { amt.textContent = when.textContent = ""; return; }
  const owed = Number(r.balance) > 0;
  document.getElementById("dash-balance").classList.toggle("owed", owed);
  amt.textContent = owed ? dollars(r.balance) + ", added to your next visit" : "Nothing owing";
  const last = (r.visits || []).slice().sort((a, b) => b.date.localeCompare(a.date))[0];
  drawFixup(last);
  when.textContent = last ? "Last visit " + homeDay(last.date, { month: "short", day: "numeric" }) : "None yet";
}

// Home: the 7-day fix-up reminder, for 7 days after the last finished visit (dates in Toronto).
function drawFixup(last) {
  const box = document.getElementById("dash-fixup");
  if (!box) return;
  box.hidden = true; box.replaceChildren();
  if (!last) return;
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Toronto" }).format(new Date());   // YYYY-MM-DD
  const by = new Date(last.date + "T12:00:00Z"); by.setUTCDate(by.getUTCDate() + 7);
  const byDay = by.toISOString().slice(0, 10);
  if (today > byDay || today < last.date) return;
  const pets = Array.from(new Set((last.items || []).map((i) => i.pet).filter(Boolean)));
  const who = pets.length ? petWords(pets) + "'s" : "your pet's";
  const date = new Intl.DateTimeFormat("en-CA", { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" }).format(by);
  const a = bookEl("a", "skip", "TEXT US"); a.href = "sms:+19059602142";
  box.append(bookEl("p", "text-block", "Something not quite right with " + who + " groom? Let us know by " + date + " and we'll fix it, no charge."), a);
  box.hidden = false;
}

// "Ready when you are" (plan 15): only what the client can answer. One plain line each + one gentle button.
// Annual schedules to look over (showPlans) and a new time to pick after we couldn't fit a request (showNotifications).
const ready = { plans: [], picks: [] };
function drawReady() {
  const rows = document.getElementById("dash-ready-rows");
  const row = function (text, label, fn) {
    const r = bookEl("div", "ready-row");
    const b = bookEl("button", "ready-go", label + " ›"); b.type = "button"; b.addEventListener("click", fn);
    r.append(bookEl("p", "ready-text", text), b);
    return r;
  };
  const plansBox = document.getElementById("plans-box");
  const list = [];
  ready.plans.forEach(function (pet) {
    list.push(row(pet + "'s annual schedule is ready to look over.", plansBox.hidden ? "Have a look" : "Close", function () {
      plansBox.hidden = !plansBox.hidden; drawReady();
      if (!plansBox.hidden) plansBox.scrollIntoView({ behavior: "smooth", block: "start" });
    }));
  });
  ready.picks.forEach(function (note) {
    const pet = petWords(note.pet_names);
    list.push(row("We couldn't fit " + pet + " in at that time. Let's find another.", "Pick a time", function () {
      book.move = null; book.vip = null; book.touchUp = null;
      book.pickPet = (note.pet_ids || []).length === 1 ? note.pet_ids[0] : null;
      location.hash = "screen-book";
    }));
  });
  rows.replaceChildren(...list);
  document.getElementById("dash-ready-count").textContent = list.length;
  document.getElementById("dash-ready").hidden = list.length === 0;
}

// The next visit day: every pet coming that day on one card, in the family's own look, with one button that opens the choices.
let homeOptionsOpen = false;
function drawNextVisit() {
  const box = document.getElementById("dash-next");
  const visits = homeVisits();
  const today = visits.filter((v) => v.date === visits[0].date);
  const going = today.flatMap(apptPets);
  const pets = homePets().filter((p) => !visits.length || going.indexOf(p.name.toLowerCase()) > -1);
  const card = bookEl("section", "hm-next");
  card.style.setProperty("--pp-accent", bannerColour((pets[0] || {}).bannerColour));
  const photos = bookEl("div", "hm-photos");
  pets.slice(0, 4).forEach((p) => photos.append(homePetPhoto(p, "hm-photo")));
  const body = bookEl("div", "hm-next-body");
  card.append(homeBanner(pets), photos, body);
  const party = profile && profile.ok ? pets.map(petCelebration).filter(Boolean)[0] : "";
  if (!visits.length) {
    const go = bookEl("button", "pill", "BOOK AN APPOINTMENT"); go.type = "button"; go.dataset.go = "screen-book";
    body.append(bookEl("h3", "hm-date", "Nothing booked yet"), bookEl("p", "hm-line", "Let's find a time that works for you."), go);
    box.replaceChildren(card);
    return;
  }
  body.append(bookEl("p", "hm-kicker", "Next visit"), bookEl("h3", "hm-date", homeDay(visits[0].date, { weekday: "long", month: "long", day: "numeric" })));
  today.forEach(function (v) {
    const line = bookEl("p", "hm-line");
    line.append(bookEl("b", null, [v.pet, v.time].filter(Boolean).join(", ")), bookEl("span", null, v.service));
    body.append(line);
  });
  if (party) body.append(bookEl("p", "pp-party", party));
  const opts = bookEl("div", "hm-options"); opts.hidden = !homeOptionsOpen;
  today.forEach(function (v) {
    if (today.length > 1) opts.append(bookEl("p", "hm-options-for", [v.pet, v.time].filter(Boolean).join(", ")));
    const b = function (label, set) { const x = bookEl("button", "hm-option", label); x.type = "button"; set(x); return x; };
    const add = b("Add to this visit", (x) => { x.dataset.addons = v.ticket; x.hidden = !addOns.on; });
    opts.append(add, b("Move", (x) => { x.dataset.move = v.ticket; }), pickupBox(v),
      b("Cancel visit", (x) => { x.dataset.ticket = v.ticket; x.dataset.go = "screen-cancel"; }));
  });
  const toggle = bookEl("button", "hm-change"); toggle.type = "button";
  const label = function () { toggle.textContent = homeOptionsOpen ? "CLOSE" : today.length > 1 ? "CHANGE THESE VISITS" : "CHANGE THIS VISIT"; toggle.setAttribute("aria-expanded", String(homeOptionsOpen)); };
  toggle.addEventListener("click", function () { homeOptionsOpen = !homeOptionsOpen; opts.hidden = !homeOptionsOpen; label(); });
  label();
  body.append(toggle, opts);
  box.replaceChildren(card);
}

// ---------------- Someone else picking up (one visit) ----------------
function pickupBox(appt) {
  const box = document.createElement("div"); box.className = "pickup-box";
  const draw = function () {
    box.replaceChildren();
    const b = function (label, cls, fn) { const x = document.createElement("button"); x.type = "button"; x.className = cls; x.textContent = label; x.addEventListener("click", fn); return x; };
    if (appt.pickup) {
      box.append(bookEl("p", "hint", "🚗 " + appt.pickup.name + " is picking up. We'll text them at " + appt.pickup.phone + " when your pet is ready."),
        b("Remove", "skip", async function () {
          let r; try { r = await callSystem("site_pickup", { p: { code: LINK_CODE, ticket: appt.ticket, remove: true } }, 15000); } catch (e) { r = { ok: false }; }
          if (r.ok) { appt.pickup = null; draw(); }
        }));
      return;
    }
    box.append(b("Someone else picking up?", "skip", function () {
      const saved = (profile && profile.ok && profile.pickupPeople) || [];
      const name = document.createElement("input"); name.type = "text"; name.placeholder = "Their name"; name.maxLength = 60; name.autocomplete = "off";
      const phone = document.createElement("input"); phone.type = "tel"; phone.placeholder = "Their mobile number"; phone.autocomplete = "off";
      const err = bookEl("p", "status error"); err.hidden = true;
      const set = async function (nm, ph) {
        let r; try { r = await callSystem("site_pickup", { p: { code: LINK_CODE, ticket: appt.ticket, name: nm, phone: ph } }, 15000); } catch (e) { r = { ok: false }; }
        if (!r.ok) { err.textContent = r.error === "name" ? "Please add their name." : r.error === "phone" ? "Please check the mobile number (10 digits)." : "Sorry, that didn't save. Please try again."; err.hidden = false; return false; }
        appt.pickup = { name: nm.trim(), phone: ph.trim() }; return true;
      };
      // Saved pickup people (Dec 21): one tap.
      const picks = saved.map((x) => b(x.name, "skip pickup-saved", async function () { if (await set(x.name, x.phone)) draw(); }));
      // Typed in: can be kept for next time (up to 4), only once My details has loaded the list.
      let keep = null;
      if (profile && profile.ok && profile.pickupPeople && saved.length < 4) {
        keep = document.createElement("input"); keep.type = "checkbox";
      }
      const keepLab = keep ? bookEl("label", "check") : null;
      if (keepLab) keepLab.append(keep, document.createTextNode(" Save them for next time"));
      box.replaceChildren(bookEl("p", "hint", "We'll text them when your pet is ready for pickup."),
        ...(picks.length ? [bookEl("p", "pp-label", "Your saved people"), ...picks, bookEl("p", "pp-label", "Or someone new")] : []),
        name, phone, ...(keepLab ? [keepLab] : []),
        b("SAVE", "pill", async function () {
          if (!(await set(name.value, phone.value))) return;
          if (keep && keep.checked) {
            const list = saved.concat([{ name: name.value.trim(), phone: phone.value.trim() }]);
            try { const r = await callSystem("site_save_pickup_people", { p: { code: LINK_CODE, people: list } }, 15000); if (r.ok) keepProfilePage(r); } catch (e) { /* the visit is set either way */ }
          }
          draw();
        }), b("Never mind", "skip", draw), err);
      if (!picks.length) name.focus();
    }));
  };
  draw();
  return box;
}

// ---------------- Rewards: earned status for keeping visits on time ----------------
// A paw print (line icon), used by the VIP card.
function pawIcon(cls) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("aria-hidden", "true"); svg.setAttribute("class", cls);
  [["7.5", "8.5", "1.6", "2.2"], ["12", "6.5", "1.6", "2.2"], ["16.5", "8.5", "1.6", "2.2"], ["4.8", "13", "1.4", "1.9"], ["19.2", "13", "1.4", "1.9"]].forEach(function (e) {
    const el = document.createElementNS(ns, "ellipse");
    el.setAttribute("cx", e[0]); el.setAttribute("cy", e[1]); el.setAttribute("rx", e[2]); el.setAttribute("ry", e[3]); svg.append(el);
  });
  const pad = document.createElementNS(ns, "path");
  pad.setAttribute("d", "M12 12c-3 0-5.5 3.4-5.5 5.3 0 1.7 1.6 2 3 1.6 1-.3 1.6-.4 2.5-.4s1.5.1 2.5.4c1.4.4 3 .1 3-1.6C17.5 15.4 15 12 12 12z");
  svg.append(pad);
  return svg;
}

async function showRewards() {
  const box = document.getElementById("rewards-box"), fold = document.getElementById("rewards-fold");
  if (!LINK_CODE) { fold.hidden = true; return; }
  let r;
  try { r = await callSystem("site_rewards", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { fold.hidden = true; return; }
  // Plan 15 (Dec 14): members get the black "status" card with a red paw seal (stamps in once) + VIP chip and pet ribbons;
  // non-members get one slim row (paws + how it works). Red, black, white + a thin deep-violet lining only.
  const wasVip = returning.vip;
  returning.vip = Boolean(r.member);
  if (wasVip !== returning.vip) drawDashboard();   // VIP chip + ribbons on the pet cards
  const kept = Math.min(r.kept, r.needed);
  const paws = bookEl("div", "vip-paws");
  paws.setAttribute("role", "img");
  paws.setAttribute("aria-label", r.member && r.kept > r.needed ? r.kept + " on-time visits in a row" : kept + " of " + r.needed + " on-time visits");
  for (let i = 0; i < r.needed; i++) paws.append(pawIcon("vip-paw" + (i < kept ? " on" : "")));
  let card, body;
  if (r.member) {
    card = bookEl("div", "vip-card member");
    const seal = bookEl("div", "vip-seal"); seal.append(pawIcon("vip-seal-paw"));
    let seen = true;
    try { seen = localStorage.getItem("crzy4k9s-vip-stamped") === LINK_CODE; localStorage.setItem("crzy4k9s-vip-stamped", LINK_CODE); } catch (e) { /* fine */ }
    if (!seen) seal.classList.add("stamp-in");
    const top = bookEl("div", "vip-status");
    const words = bookEl("div", "vip-status-words");
    words.append(bookEl("p", "vip-kicker", "Very Important Pets"), bookEl("p", "vip-big", "You're a VIP"),
      bookEl("p", "vip-streak", r.kept + " on-time visits in a row"));
    top.append(words, seal);
    body = bookEl("div", "vip-body");
    card.append(top, body);
    body.append(paws, bookEl("p", "vip-lead", "Thank you for being such a wonderful part of our salon family."));
    // The complimentary nails, eyes & ears visit: one between grooms, for each pet (Ellice, Dec 14: "complimentary", not "free").
    if ((r.pets || []).some((p) => p.free_visit === "ok") && r.service) body.append(bookEl("p", "vip-perk-line", "Your complimentary Touch-Up Visit: nail trim and eye and ear cleaning, on us."));
    (r.pets || []).forEach(function (p) {
      if (p.free_visit === "ok" && r.service) {
        const b = bookEl("button", "pill rewards-free", "BOOK " + p.name.toUpperCase() + "'S COMPLIMENTARY TOUCH-UP VISIT");
        b.type = "button";
        b.addEventListener("click", function () { book.move = null; book.vip = { pet: p.id, service: r.service }; book.options = null; location.hash = "screen-book"; });
        body.append(b);
      } else if (p.free_visit === "used") {
        body.append(bookEl("p", "hint", p.name + "'s complimentary Touch-Up Visit is booked or used. The next one opens after " + p.name + "'s next groom."));
      }
    });
  } else {
    card = bookEl("div", "vip-card slim");
    body = bookEl("div", "vip-body");
    const row = bookEl("div", "vip-slim-row");
    row.append(bookEl("span", "vip-slim-name", "VIP"), paws);
    body.append(row, bookEl("p", "vip-lead", r.to_go + " more on-time " + (r.to_go === 1 ? "visit" : "visits") + " in a row and you're a VIP!"));
    card.append(body);
  }
  const more = document.createElement("details"); more.className = "vip-more";
  more.append(bookEl("summary", "about-more", r.member ? "Your VIP perks and how it works" : "What VIPs get and how it works"));
  const perks = bookEl("ul", "book-reasons");
  (r.perks || []).forEach((p) => perks.append(bookEl("li", null, p)));
  more.append(perks);
  const how = bookEl("div", "rewards-how");
  how.append(bookEl("p", "section-title", "How it works"));
  [
    "Keep each visit within a week of its planned date (every " + r.plan_weeks + " weeks for you).",
    "Moving a visit with 48 hours' notice is fine, as long as the new date is within a week of the planned one.",
    "A missed appointment, or a visit more than a week late, starts the count again. You can always earn it back the same way.",
    "Life Happens Pass: once a year, a VIP's late cancellation is forgiven automatically, or one missed appointment if you get back to us the same day. No fee, and your rebooked visit gets an extra week so your streak stays safe.",
    "Your complimentary nails, eyes & ears visit opens again after each groom.",
    "VIP status is our thank-you for helping us keep your pet's skin and coat on track."
  ].forEach((t) => how.append(bookEl("p", null, t)));
  more.append(how);
  body.append(more);
  const free = r.member && r.service && (r.pets || []).some((p) => p.free_visit === "ok");
  document.getElementById("rewards-value").textContent = free ? "Complimentary Touch-Up Visit ready" : r.member ? "You're a VIP" : kept + " of " + r.needed + " on-time visits";
  box.replaceChildren(card);
  fold.hidden = false;
}

// ---------------- Next year's visits (Dec 20): confirm the published year, and the preference deadline ----------------
// Wording approved by Ellice (Dec 19). site_year_status gives the deadline (VIPs get the earlier one) and the year.
// One visit on "Your visits for the year": day and time, pets, and the estimate (Dec 20).
function yearLine(v) {
  return v.when + (v.pets ? " · " + v.pets : "") + (v.estimate != null && Number(v.estimate) > 0 ? " · estimate " + dollars(v.estimate) + " + HST" : "");
}
async function showYear() {
  const box = document.getElementById("year-box"), dl = document.getElementById("prefs-deadline");
  if (!LINK_CODE) { box.hidden = true; return; }
  let r;
  try { r = await callSystem("site_year_status", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { box.hidden = true; return; }
  if (dl) {
    if (r.deadline) {
      const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(r.deadline);
      const d = new Date(+m[1], +m[2] - 1, +m[3]);
      const pets = petWords(((returning && returning.pets) || []).map((p) => p.name));
      dl.textContent = "Please tell us by " + d.toLocaleDateString("en-CA", { weekday: "long", month: "long", day: "numeric" })
        + ", so we can plan " + (pets === "your pet" ? "your pet's" : pets + "'s") + " year and save your spots.";
      dl.hidden = false;
    } else dl.hidden = true;
  }
  const y = r.year;
  if (!y || !y.visits.length) { box.hidden = true; return; }
  const list = bookEl("ul", "book-reasons");
  const shown = y.visits.slice(0, 6);
  shown.forEach((v) => list.append(bookEl("li", null, yearLine(v))));
  const more = bookEl("button", "skip", "SHOW ALL " + y.visits.length + " VISITS"); more.type = "button";
  more.hidden = y.visits.length <= shown.length;
  more.addEventListener("click", () => { list.replaceChildren(...y.visits.map((v) => bookEl("li", null, yearLine(v)))); more.hidden = true; });
  const parts = [bookEl("p", "book-confirm-title", "Your visits for the year"), list, more,
    bookEl("p", "hint", "Estimates are subject to change based on condition.")];
  if (y.confirmed) {
    parts.push(bookEl("p", "hint", "✓ Confirmed. Thank you! Need to move one? Tap it in your appointments."));
  } else {
    const msg = bookEl("p", "status"); msg.hidden = true;
    const yes = bookEl("button", "pill", "CONFIRM THESE DATES"); yes.type = "button";
    const move = bookEl("button", "skip", "MOVE A VISIT"); move.type = "button";
    yes.addEventListener("click", async () => {
      yes.disabled = true;
      let a;
      try { a = await callSystem("site_year_confirm", { p_code: LINK_CODE }, 20000); } catch (e) { a = { ok: false }; }
      if (!a.ok) { msg.textContent = "Sorry, that didn't go through. Please try again or call us."; msg.hidden = false; yes.disabled = false; return; }
      showYear();
    });
    move.addEventListener("click", () => {
      msg.textContent = "Tap the visit you'd like to move in your appointments, then pick a new time. Then come back and confirm the rest.";
      msg.hidden = false;
      const all = document.getElementById("dash-all"), t = all.hidden ? document.getElementById("dash-next") : all;
      all.open = true; t.scrollIntoView({ behavior: "smooth" });
    });
    parts.push(bookEl("p", "hint", "Please look them over and tap Confirm, or move any that don't work."), yes, move, msg);
  }
  box.replaceChildren(...parts);
  box.hidden = false;
}

// ---------------- Pre-booked schedule: approve the year ahead ----------------
async function showPlans() {
  const box = document.getElementById("plans-box");
  if (!LINK_CODE) { box.hidden = true; return; }
  let r;
  try { r = await callSystem("site_plans", { p_code: LINK_CODE }, 20000); } catch (e) { r = { ok: false }; }
  if (!r.ok || !r.plans.length) { box.hidden = true; ready.plans = []; drawReady(); return; }
  ready.plans = r.plans.map((pl) => pl.pet);
  box.replaceChildren(...r.plans.map(function (pl) {
    const card = bookEl("div", "book-confirm plan-card");
    card.append(bookEl("p", "book-confirm-title", "Your annual schedule for " + pl.pet),
      bookEl("p", null, pl.service + ", every " + pl.weeks + " weeks" + (pl.groomer ? " with " + pl.groomer : "") + (pl.estimate == null ? ". You'll see the estimate here before you approve."
        // 107: monthly services: the program price while visits stay on this schedule; the regular price if a visit moves later.
        : pl.regular != null ? ". Program price: starting at " + dollars(pl.estimate) + " plus HST per visit while visits stay on this schedule. If a visit moves later than the schedule, the regular price applies to that visit (starting at " + dollars(pl.regular) + " plus HST). Estimates are subject to change based on condition."
        : ". Estimate: starting at " + dollars(pl.estimate) + " plus HST per visit. Estimates are subject to change based on condition.")));
    const ul = bookEl("ul", "book-reasons");
    pl.visits.forEach((v) => ul.append(bookEl("li", null, v)));
    // No estimate yet (staff estimate hold): no Approve button until the estimate shows here, so the line above stays true.
    const held = pl.estimate == null;
    card.append(ul, bookEl("p", "hint", "Routine schedules are the best way to keep " + pl.pet + "'s coat and skin on track, and to keep costs low and predictable." + (held ? "" : " Approving books every visit above" + (pl.regular != null ? " and is your OK to this pricing" : "") + ". Our cancellation policy applies to each visit.")));
    const msg = bookEl("p", "status"); msg.hidden = true;
    const yes = bookEl("button", "pill", "APPROVE ALL"); yes.type = "button";
    const no = bookEl("button", "skip", "I NEED CHANGES"); no.type = "button";
    const note = bookEl("textarea", "book-textarea"); note.rows = 2; note.maxLength = 1000; note.hidden = true;
    note.placeholder = "Which dates don't work, or what would work better?";
    const sendNote = bookEl("button", "skip", "SEND"); sendNote.type = "button"; sendNote.hidden = true;
    const answer = async function (approve) {
      yes.disabled = no.disabled = sendNote.disabled = true;
      let a;
      try { a = await callSystem("site_plan_answer", { p: { code: LINK_CODE, plan: pl.id, approve: approve, note: note.value.trim() } }, 60000); } catch (e) { a = { ok: false }; }
      if (!a.ok) { msg.textContent = a.error === "blocked" ? BLOCKED_NOTE : "Sorry, that didn't go through. Please try again or call us."; msg.hidden = false; yes.disabled = no.disabled = sendNote.disabled = false; return; }
      card.replaceChildren(bookEl("p", "book-confirm-title", approve ? "✓ All booked!" : "✓ Thanks, we'll be in touch"),
        bookEl("p", null, approve
          ? a.booked + " visits are on your appointments now." + (a.moved ? " " + a.moved + " had to move to the closest open time." : "") + (a.missed ? " We'll call you about " + a.missed + " that need a different date." : "")
          : "We'll look at your note and adjust the dates with you."));
      if (approve) { refreshHomeLater = true; setTimeout(loadReturning, 1500); }
    };
    yes.addEventListener("click", () => answer(true));
    no.addEventListener("click", () => { note.hidden = false; sendNote.hidden = false; no.hidden = true; note.focus(); });
    sendNote.addEventListener("click", () => answer(false));
    yes.hidden = held;
    card.append(yes, no, note, sendNote, msg);
    return card;
  }));
  box.hidden = true;   // opens from its "Ready when you are" row
  drawReady();
}

// Request cards: one warm card per request (waiting, answered in the last 72 hours).
// The declined wording is the same as the "declined" text and the staff Decline preview (paste-in 97).
function petWords(names) {
  const n = (names || []).filter(Boolean);
  if (!n.length) return "your pet";
  return n.length === 1 ? n[0] : n.slice(0, -1).join(", ") + " and " + n[n.length - 1];
}
// "2026-12-08" + "1:00 PM" → "Tue, Dec 8 · 1:00 pm"
function shortWhen(date, time) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date || "");
  if (!m) return "";
  const d = new Date(+m[1], +m[2] - 1, +m[3]);
  const day = d.toLocaleDateString("en-CA", { weekday: "short", month: "short", day: "numeric" });
  return day + (time ? " · " + String(time).toLowerCase() : "");
}
function requestCard(note) {
  const pet = petWords(note.pet_names);
  const when = shortWhen(note.when_date, note.when_time);
  const card = bookEl("li", "req-card req-" + (note.state || "pending"));
  const title = (t) => bookEl("p", "req-title", t);
  const line = (t) => bookEl("p", "req-line", t);
  const fromUs = note.message ? bookEl("p", "req-note", "A note from us: " + note.message) : null;
  const buttons = (list) => { const b = bookEl("div", "req-buttons"); b.append(...list); return b; };
  const textUs = () => { const a = bookEl("a", "welcome-link-btn req-btn", "TEXT US"); a.href = "sms:+19059602142"; return a; };
  const callMe = () => { const b = bookEl("button", "welcome-link-btn req-btn", "REQUEST A CALL"); b.type = "button"; b.dataset.go = "screen-callback"; return b; };
  const parts = [];
  if (note.kind === "cancel") {
    const visit = pet === "your pet" ? "your visit" : pet + "'s visit";
    const on = when ? " on " + when : "";
    if (note.state === "approved") {
      parts.push(title("Cancellation confirmed"), line("Your cancellation for " + visit + on + " is confirmed."));
      if (note.vip_pass) parts.push(line("Your Life Happens Pass covers the late-cancellation fee this time."));
      else if (Number(note.fee) > 0) parts.push(line("A late-cancellation fee of " + dollars(note.fee) + " is added to your next visit."));
      if (fromUs) parts.push(fromUs);
    } else if (note.state === "denied") {
      parts.push(title("About your cancellation"),
        line("We couldn't confirm your cancellation for " + visit + on + " as sent."));
      if (fromUs) parts.push(fromUs);
      parts.push(line("Please text us or request a call and we'll sort it out together."), buttons([textUs(), callMe()]));
    } else {
      parts.push(title("Cancellation request received"),
        line("We've got your request to cancel " + visit + on + ". We'll confirm as soon as we can."));
    }
  } else if (note.state === "denied") {
    parts.push(title("We couldn't fit " + pet + " in"),
      line("We're sorry, we can't fit " + pet + " in " + (when ? "on " + when : "at the time you asked for") + "."));
    if (fromUs) parts.push(fromUs);
    parts.push(line("Please pick another date and time, or send us a message and we'll get back to you as soon as we can."));
    const again = bookEl("button", "pill req-btn req-again", "PICK ANOTHER TIME");
    again.type = "button";
    again.addEventListener("click", function () {
      book.move = null; book.vip = null; book.touchUp = null;
      book.pickPet = (note.pet_ids || []).length === 1 ? note.pet_ids[0] : null;
      location.hash = "screen-book";
    });
    parts.push(buttons([again, textUs(), callMe()]));
  } else if (note.state === "approved") {
    parts.push(title(pet + " is booked"), line(pet + " is booked" + (when ? " for " + when : "") + ". We can't wait to see you!"));
    if (fromUs) parts.push(fromUs);
  } else {
    parts.push(title("Request received"),
      line("We're reviewing your request for " + pet + (when ? " on " + when : "") + ". We'll answer as soon as we can."));
  }
  card.append(...parts);
  return card;
}
function showNotifications() {
  const all = returning.notifications || [];
  ready.picks = all.filter((n) => n.kind !== "cancel" && n.state === "denied");
  const notes = all.filter((n) => ready.picks.indexOf(n) === -1);
  drawReady();
  const list = document.getElementById("notes-list");
  list.replaceChildren(...notes.map(requestCard));
  document.getElementById("ret-notes").hidden = notes.length === 0;
}

// ---------------- Cancel all visits (SH-9) ----------------
// One reason, the visits and any fee (the normal rule, visit by visit), then done. Passed away / rehomed: that pet only.
// Moved away / not coming back / not happy: the account rests (inactive) until they choose to come back. No texts are sent.
let caPreview = null, caPets = [];
const CA_PET_REASONS = ["passed_away", "rehomed"];
function caReason() { const r = document.querySelector('input[name="ca-reason"]:checked'); return r ? r.value : ""; }
async function showCancelAll() {
  const form = document.getElementById("cancel-all-form");
  form.reset(); form.hidden = false;
  document.getElementById("ca-done").hidden = true;
  document.getElementById("ca-pet-box").hidden = true;
  document.getElementById("ca-notice").hidden = true;
  document.getElementById("ca-ack-row").hidden = true;
  const caHas = !!(returning.appointments || []).length;
  document.querySelector("#screen-cancel-all > h2").textContent = caHas ? "Cancel all your visits" : "Tell us about a change";
  document.querySelector("#cancel-all-form legend").textContent = caHas ? "Why are you cancelling?" : "What has changed?";
  document.getElementById("ca-visits").replaceChildren(bookEl("p", "text-block", caHas ? "Pick a reason above to see your visits." : "Pick one above."));
  form.querySelector('button[type="submit"]').disabled = true;
  form.querySelector('button[type="submit"]').textContent = caHas ? "CANCEL ALL MY VISITS" : "LET US KNOW";
  caPreview = null;
  // Their pets (with ids) for "Which pet?".
  let r; try { r = await callSystem("site_cancel_all_preview", { p: { code: LINK_CODE } }, 15000); } catch (e) { r = null; }
  caPets = r && r.ok ? r.pets || [] : [];
  document.getElementById("ca-pet").replaceChildren(...caPets.map(function (p) { const o = document.createElement("option"); o.value = p.id; o.textContent = p.name; return o; }));
}
async function caRefresh() {
  const why = caReason();
  const send = document.querySelector('#cancel-all-form button[type="submit"]');
  send.disabled = true; caPreview = null;
  const petBox = document.getElementById("ca-pet-box");
  petBox.hidden = CA_PET_REASONS.indexOf(why) === -1;
  document.getElementById("ca-detail-label").textContent = why === "not_happy"
    ? "We'd really like to know what we could do better, if you're willing to share (optional)" : "Tell us more (optional)";
  const list = document.getElementById("ca-visits");
  if (!why) return;
  list.replaceChildren(bookEl("p", "status", "Checking your visits…"));
  let r;
  try { r = await callSystem("site_cancel_all_preview", { p: { code: LINK_CODE, reason: why, pet: petBox.hidden ? null : document.getElementById("ca-pet").value } }, 15000); } catch (e) { r = null; }
  if (why !== caReason()) return;
  if (!r || !r.ok) { list.replaceChildren(bookEl("p", "status", "Sorry, we couldn't load your visits. Please try again, or call us at (905) 960-2142.")); return; }
  caPreview = r;
  const ul = bookEl("ul", "appt-list");
  r.visits.forEach(function (v) {
    ul.append(bookEl("li", null, v.when + (v.pets ? " · " + v.pets : "") + (v.shared ? " (the rest of this visit stays booked)" : "")
      + (Number(v.fee) > 0 ? " · late-cancellation fee " + dollars(v.fee) : "")));
  });
  // No visits booked: they can still tell us (a pet who has passed away, moving away…). Nothing is cancelled and there is no fee.
  list.replaceChildren(r.visits.length ? ul : bookEl("p", "text-block", "There are no upcoming visits to cancel. You can still let us know below."));
  send.textContent = r.visits.length ? "CANCEL ALL MY VISITS" : "LET US KNOW";
  const fee = Number(r.fees_total);
  const note = document.getElementById("ca-notice");
  note.hidden = !r.visits.length;
  note.textContent = why === "passed_away" ? "There's no fee."
    : fee > 0 ? "There's no fee for visits 48 hours or more away. A visit less than 48 hours away has a late-cancellation fee of " + dollars(fee)
      + " (HST included). It stays on file. We won't reach out asking for payment, but if you ever want to come back, it will need to be paid before booking again."
    : "There's no fee to cancel.";
  document.getElementById("ca-ack-text").textContent = fee > 0 ? "I understand the " + dollars(fee) + " fee stays on file."
    : r.visits.length ? "I'd like to cancel these visits." : "Yes, please let the team know.";
  // Nothing to agree to when there's no fee (Ellice, Dec 29).
  document.getElementById("ca-ack-row").hidden = !(fee > 0 && why !== "passed_away");
  send.disabled = false;
}
document.getElementById("ca-reasons").addEventListener("change", caRefresh);
document.getElementById("ca-pet").addEventListener("change", caRefresh);
document.getElementById("cancel-all-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  if (!caPreview) return;
  const status = document.getElementById("ca-status");
  if (!document.getElementById("ca-ack-row").hidden && !document.getElementById("ca-ack").checked) { status.hidden = false; status.textContent = "Please tick the box above first."; return; }
  const send = event.target.querySelector('button[type="submit"]');
  send.disabled = true; status.hidden = false; status.textContent = caPreview.visits.length ? "Cancelling…" : "Sending…";
  const why = caReason();
  const petId = CA_PET_REASONS.indexOf(why) !== -1 ? document.getElementById("ca-pet").value : null;
  let r;
  try {
    r = await callSystem("site_cancel_all", { p: { code: LINK_CODE, reason: why, pet: petId, detail: document.getElementById("ca-detail").value,
      acknowledged: true, fee: Number(caPreview.fees_total) } }, 20000);
  } catch (e) { r = null; }
  if (r && r.error === "fee_changed") { await caRefresh(); status.textContent = "Something changed since you opened the page: please check and confirm again."; return; }
  if (!r || !r.ok) { status.textContent = "Sorry, that didn't go through. Please try again, or call us at (905) 960-2142."; send.disabled = false; return; }
  status.hidden = true;
  event.target.hidden = true;
  const pet = r.pet || "";
  const names = pet || caPets.map(function (p) { return p.name; }).join(" & ") || "your pet";
  document.getElementById("ca-done-text").textContent = (
    why === "passed_away" ? "We're so sorry about " + pet + ". " + (Number(r.cancelled) > 0 ? pet + "'s upcoming visits are cancelled. " : "Thank you for letting us know. ") + "It was a privilege to care for " + pet + ", and we're thinking of you."
    : why === "taking_a_break" ? (Number(r.cancelled) > 0 ? "Your upcoming visits are cancelled. " : "Thank you for letting us know. ") + "Whenever you're ready, sign in and tap \"Yes, I want to book again\", or text us, and we'll find a time."
    : (Number(r.cancelled) > 0 ? (pet ? pet + "'s upcoming visits are cancelled. " : "Your upcoming visits are cancelled. ") : "Thank you for letting us know. ")
      + "We're sorry to see you go, and it's been a privilege caring for " + names + ". If you ever want to come back, our door is always open: just sign in and tap \"Yes, I want to book again\", or text us.")
      + (Number(r.fees_total) > 0 && why !== "passed_away" ? " The " + dollars(r.fees_total) + " late-cancellation fee stays on file. We won't reach out asking for payment, but it will need to be paid before booking again." : "");
  const home = document.getElementById("ca-home");
  home.textContent = r.inactive ? "SIGN OUT" : "BACK TO HOME";
  home.onclick = r.inactive ? function () { document.getElementById("client-signout").click(); } : function () { location.reload(); };
  document.querySelectorAll("#screen-cancel-all > .back").forEach(function (e) { e.hidden = true; });
  document.getElementById("ca-done").hidden = false;
});

// ---------------- Welcome back (inactive account) ----------------
// Signing in never reactivates anyone: they choose "Yes, I want to book again" (Ellice, Dec 17). Staff get a card.
async function showWelcomeBack() {
  let w; try { w = await callSystem("site_welcome", { p_code: LINK_CODE }, 15000); } catch (e) { w = null; }
  if (!w || !w.ok || !w.inactive) return false;
  document.getElementById("welcome-name").textContent = w.name ? ", " + String(w.name).replace(/^TEST\s+/i, "") : "";
  const box = document.getElementById("welcome-pets");
  box.replaceChildren(...(w.pets || []).map(function (p) {
    const l = bookEl("label", "chip"); const i = document.createElement("input");
    i.type = "checkbox"; i.value = p.id; i.checked = true; l.append(i, bookEl("span", null, p.name)); return l;
  }));
  document.getElementById("welcome-pets-box").hidden = !(w.pets || []).length;
  document.getElementById("welcome-status").hidden = true;
  showReturningPart("ret-welcome");
  return true;
}
document.getElementById("welcome-yes").addEventListener("click", async function () {
  const b = this; b.disabled = true;
  const status = document.getElementById("welcome-status");
  status.hidden = false; status.textContent = "Welcome back! Getting your account ready…";
  const pets = [...document.querySelectorAll("#welcome-pets input:checked")].map(function (i) { return i.value; });
  let r; try { r = await callSystem("site_welcome_back", { p: { code: LINK_CODE, yes: true, pets: pets } }, 20000); } catch (e) { r = null; }
  if (!r || !r.ok) { status.textContent = "Sorry, that didn't go through. Please try again, or call us at (905) 960-2142."; b.disabled = false; return; }
  location.replace(location.pathname + "?c=" + encodeURIComponent(LINK_CODE) + "#screen-returning");
  location.reload();
});
document.getElementById("welcome-no").addEventListener("click", function () { document.getElementById("client-signout").click(); });

// Cancel screen (paste-in 99): instant. The system works out the exact fee right now
// (same math as the staff Cancel, VIP pass automatic); the client accepts it and it's done.
let cancelFee = null, cancelPetIds = [];
async function showCancel() {
  document.getElementById("cancel-summary").textContent =
    niceDate(cancelling.date) + " · " + cancelling.time + " · " +
    (cancelling.pet ? cancelling.pet + " · " : "") + cancelling.service;
  const form = document.getElementById("cancel-form");
  form.reset(); form.hidden = false;
  document.getElementById("cancel-done").hidden = true;
  document.querySelectorAll("#cancel-summary, #cancel-notice, #screen-cancel > .back").forEach((e) => { e.hidden = false; });
  const send = form.querySelector('button[type="submit"]');
  send.hidden = false; send.disabled = true;
  showStatus(["cancel-sending", "cancel-error"], "");
  const note = document.getElementById("cancel-notice");
  const ackText = document.getElementById("cancel-ack-text");
  note.textContent = "Checking your notice…";
  ackText.textContent = "I understand the cancellation policy above.";
  cancelFee = null;
  // The policy and the tick show only when a fee or the VIP pass is involved (Ellice, Dec 29).
  const needsOk = function (on) {
    ["cancel-policy", "cancel-how", "cancel-ack-row"].forEach((id) => { document.getElementById(id).hidden = !on; });
    document.getElementById("cancel-ack").required = on;
  };
  needsOk(false);
  let r;
  try { r = await callSystem("site_cancel_preview", { p: { code: LINK_CODE, ticket: cancelling.ticket } }, 15000); } catch (e) { r = null; }
  if (!r || !r.ok) {
    note.textContent = r && r.error === "noappointment"
      ? "This visit can't be cancelled online any more. Please text or call us at (905) 960-2142."
      : "Sorry, we couldn't check your notice. Please try again, or call us at (905) 960-2142.";
    send.hidden = true;
    return;
  }
  cancelFee = Number(r.fee);
  if (r.courtesy) {
    note.textContent = "You're giving less than 48 hours' notice. As a one-time courtesy, the " + dollars(r.full_fee)
      + " late-cancellation fee is waived this time. Another short-notice change in the next 12 months carries the full fee.";
  } else if (r.pass) {
    needsOk(true);
    note.textContent = "You're giving less than 48 hours' notice. Your Life Happens Pass covers the " + dollars(r.full_fee) + " late-cancellation fee this time, so there's no fee.";
    ackText.textContent = "I understand, and I'd like to use my Life Happens Pass.";
  } else if (Number(r.earlier) > 0 && r.percent > 0 && cancelFee > 0) {
    // Fees on one visit never total more than the visit (Ellice, Dec 18): an earlier fee counts toward this one.
    note.textContent = "You're giving less than " + (r.percent >= 100 ? "24" : "48") + " hours' notice, so a late-cancellation fee applies. The "
      + dollars(r.earlier) + " fee from when this visit was changed counts toward it, so " + dollars(cancelFee)
      + " more is added to your next visit. Fees on one visit never total more than the visit itself.";
    ackText.textContent = "I accept the " + dollars(cancelFee) + " late-cancellation fee.";
    needsOk(true);
  } else if (Number(r.earlier) > 0 && r.percent > 0) {
    note.textContent = "You're giving less than " + (r.percent >= 100 ? "24" : "48") + " hours' notice. The "
      + dollars(r.earlier) + " fee from when this visit was changed already covers it, so there's no further fee.";
  } else if (cancelFee > 0) {
    note.textContent = "You're giving less than " + (r.percent >= 100 ? "24" : "48") + " hours' notice, so a late-cancellation fee of "
      + dollars(cancelFee) + " applies (" + r.percent + "% of the visit"
      + (r.before_hst != null ? ", " + dollars(r.before_hst) + " plus HST" : " plus HST") + "). It's added to your next visit.";
    ackText.textContent = "I accept the " + dollars(cancelFee) + " late-cancellation fee.";
    needsOk(true);
  } else {
    // One plain line: no colour block and no "FREE" (Ellice, Dec 29).
    note.textContent = "There's no fee to cancel this visit.";
  }
  send.disabled = false;
}

document.getElementById("cancel-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  if (cancelFee == null) return;
  const sendButton = event.target.querySelector('button[type="submit"]');
  sendButton.disabled = true;
  showStatus(["cancel-sending", "cancel-error"], "cancel-sending");
  let r;
  try {
    r = await callSystem("site_cancel", { p: { code: LINK_CODE, ticket: cancelling.ticket, fee: cancelFee,
      acknowledged: document.getElementById("cancel-ack-row").hidden || document.getElementById("cancel-ack").checked } }, 20000);
  } catch (e) { r = null; }
  if (r && r.error === "fee_changed") {
    // Time passed while the page was open: show the new fee and ask again.
    await showCancel();
    document.getElementById("cancel-notice").textContent += " (This changed since you opened the page: please check and confirm again.)";
    return;
  }
  if (!r || !r.ok) {
    showStatus(["cancel-sending", "cancel-error"], "cancel-error");
    sendButton.disabled = false;
    return;
  }
  showStatus(["cancel-sending", "cancel-error"], "");
  event.target.hidden = true;
  cancelPetIds = r.pet_ids || [];
  document.getElementById("cancel-done-text").textContent = (r.pets || "Your pet") + "'s visit on " + r.when + " is cancelled."
    + (Number(r.fee) > 0 ? " The " + dollars(r.fee) + " late-cancellation fee is added to your next visit." : "");
  document.querySelectorAll("#cancel-policy, #cancel-summary, #cancel-notice, #screen-cancel > .back").forEach((e) => { e.hidden = true; });
  document.getElementById("cancel-done").hidden = false;
  refreshHomeLater = true;
});
document.getElementById("cancel-rebook").addEventListener("click", function () {
  book.move = null; book.vip = null; book.touchUp = null;
  book.pickPet = cancelPetIds.length === 1 ? cancelPetIds[0] : null;
  location.hash = "screen-book";
});

// Lost link: pet's name + last 4 digits of phone. You check and text them their link.
document.getElementById("lost-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const form = event.target;
  const sendButton = form.querySelector('button[type="submit"]');
  const statusIds = ["lost-sending", "lost-success", "lost-error"];
  sendButton.disabled = true;
  showStatus(statusIds, "lost-sending");

  const worked = await sendToSheet({
    type: "lost link",
    name: document.getElementById("lost-pet").value,
    phone: document.getElementById("lost-phone").value,
    notes: "Lost link: pet's name + last 4 digits of phone. Check Clients tab and text their link.",
    website: document.getElementById("lost-website").value, // spam trap
  });

  if (worked) {
    form.reset();
    showStatus(statusIds, "lost-success");
    showExplore(form);
  } else {
    showStatus(statusIds, "lost-error");
  }
  sendButton.disabled = false;
});

// "+" tab: fills in the pet's name if we know it, and resets after a request was sent.
function prepareRequest() {
  const form = document.getElementById("request-form");
  if (form.dataset.sent === "yes") {
    form.reset();
    form.dataset.sent = "";
    form.querySelector('button[type="submit"]').hidden = false;
    document.getElementById("req-other-text").hidden = true;
    document.getElementById("req-other-text").required = false;
    showStatus(["request-sending", "request-success", "request-error"], "");
    checkRequiredGroups(form);
  }
  const pet = document.getElementById("req-pet");
  const chosen = selectedPet >= 0 ? (returning.pets || [])[selectedPet] : null;
  if (!pet.value) pet.value = chosen ? chosen.name : (returning.pet || "");
}

// Sends the appointment request. Your sheet looks the client up by their code.
document.getElementById("request-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const form = event.target;
  const sendButton = form.querySelector('button[type="submit"]');
  const statusIds = ["request-sending", "request-success", "request-error"];
  const value = function (id) { return document.getElementById(id).value.trim(); };
  sendButton.disabled = true;
  showStatus(statusIds, "request-sending");

  const worked = await sendToSheet({
    type: "appointment",
    code: LINK_CODE,
    pet: value("req-pet"),
    service: ticked(form, "reqService").join(", ") +
      (value("req-other-text") ? " (Other: " + value("req-other-text") + ")" : ""),
    bookingWorks: "1st: " + picked(form, "reqDay1") + " " + picked(form, "reqTime1") +
      " | 2nd: " + picked(form, "reqDay2") + " " + picked(form, "reqTime2"),
    bookingNot: join(ticked(form, "reqDaysNot")) + " / " + join(ticked(form, "reqTimesNot")),
    notes: value("req-notes"),
  });

  if (worked) {
    showStatus(statusIds, "request-success");
    sendButton.hidden = true; // already sent: stops a second copy
    form.dataset.sent = "yes";
    refreshHomeLater = true;
  } else {
    showStatus(statusIds, "request-error");
  }
  sendButton.disabled = false;
});

document.getElementById("client-signout").addEventListener("click", function () {
  forgetClient();
  saveAuth(null);
  location.href = location.pathname;
});
// The old staff page (a staff code, no sign-in) is gone. A phone that still remembers a staff code forgets it here,
// so the site opens like it does for anyone else. Staff sign in at /staff/.
try { localStorage.removeItem("crzy4k9s-staff-code"); localStorage.removeItem("crzy4k9s-work-done"); } catch (e) { /* fine */ }

// Returning clients are remembered on their own device too, so opening the site
// (or the home-screen icon) goes straight to their Home page without the code.
const CLIENT_KEY = "crzy4k9s-client-code";
function rememberClient(code) {
  try { localStorage.setItem(CLIENT_KEY, code); } catch (e) { /* private browsing: fine */ }
}
function rememberedClient() {
  try { return localStorage.getItem(CLIENT_KEY) || ""; } catch (e) { return ""; }
}
function forgetClient() {
  try { localStorage.removeItem(CLIENT_KEY); } catch (e) { /* fine */ }
}

/* ---------------- Feed (blog / education) ---------------- */

// Builds the feed from posts.js: pinned intro posts first, then newest first. Each post opens when tapped.
// Which side of Skin and Coat School is showing: "all", "dog" or "cat".
let feedKind = "all";

// One post's words for one side: {pet} -> dog / cat / pet, [[dog|cat|all]] -> that side's words.
function forSide(text, kind) {
  const word = { dog: ["dog", "dogs"], cat: ["cat", "cats"], all: ["pet", "pets"] }[kind];
  const cap = function (w) { return w.charAt(0).toUpperCase() + w.slice(1); };
  return String(text)
    .replace(/\[\[([^\]]*?)\]\]/g, function (m, inner) {
      const parts = inner.split("|");
      return parts[kind === "dog" ? 0 : kind === "cat" ? 1 : 2] || parts[parts.length - 1];
    })
    .replace(/\{pet\}/g, word[0]).replace(/\{pets\}/g, word[1])
    // Prices in posts come from the menu: {price:Service name} (one price list, paste-in 106).
    .replace(/\{price:([^}]+)\}/g, function (m, name) { const it = menuItem(name); return it ? money(it.price) : "(ask us)"; })
    .replace(/\{Pet\}/g, cap(word[0])).replace(/\{Pets\}/g, cap(word[1]));
}
function postIsFor(post, kind) {
  if (kind === "all") return true;
  return post.tags.indexOf(kind === "dog" ? "Dog Grooming" : "Cat Grooming") !== -1;
}
function blockShows(block, kind) {
  return !block.only || block.only.indexOf(kind) !== -1;
}
// The banner photo for this side, or null for the paw banner.
function bannerFor(post, kind) {
  if (kind === "cat" && post.imageCat) return post.imageCat;
  if (kind === "dog" && post.imageDog) return post.imageDog;
  if (!post.image) return kind === "all" ? (post.imageDog || post.imageCat || null) : null;
  const photoKind = post.imageKind || (postIsFor(post, "dog") ? "dog" : "cat");
  if (kind !== "all" && photoKind !== "any" && photoKind !== kind) return null;
  return { src: post.image, alt: post.imageAlt, position: post.imagePosition, full: post.imageFull, tall: post.imageTall };
}

function buildFeed() {
  // Posts show menu prices: load the price list once, then draw again with the real numbers.
  if (!priceList && !buildFeed.askedPrices) { buildFeed.askedPrices = true; loadPriceList().then(function (l) { if (l) { buildFeed(); filterFeed(); } }); }
  const feed = document.getElementById("feed-list");
  const kind = feedKind;
  feed.innerHTML = "";
  // Pinned intro posts stay on top in their own order (Ellice, Dec 19); then newest first; "low" posts last.
  POSTS.slice().sort(function (a, b) {
    return (a.pinned || 999) - (b.pinned || 999) || (a.low ? 1 : 0) - (b.low ? 1 : 0) || b.date.localeCompare(a.date);
  })
    .filter(function (post) { return postIsFor(post, kind); })
    .forEach(function (post) {
      const say = function (text) { return forSide(text, kind); };
      const blocks = post.body.filter(function (b) { return blockShows(b, kind) && !b.placeholder; });
      const shownTags = post.tags.filter(function (t) {
        return !(kind === "dog" && t === "Cat Grooming") && !(kind === "cat" && t === "Dog Grooming");
      });
      const item = document.createElement("details");
      item.className = "post";
      item.dataset.title = post.title; // the post's own name, for links between posts
      item.dataset.order = feed.children.length; // list position (pinned, then newest first), for when the search is cleared
      item.dataset.dog = post.tags.indexOf("Dog Grooming") !== -1 ? "1" : "";
      item.dataset.cat = post.tags.indexOf("Cat Grooming") !== -1 ? "1" : "";
      item.dataset.topics = (post.topics || []).join(" ");
      item.dataset.head = searchWords(say(post.title) + " " + (post.keywords || "")).join(" ");
      item.dataset.text = searchWords(say(post.title) + " " + shownTags.join(" ") + " " + (post.keywords || "") + " " +
        blocks.map(function (b) {
          // Gallery photos are found by their descriptions.
          if (b.gallery) return b.gallery.map(function (g) { return say(g.alt || ""); }).join(" ");
          return say(b.p || b.h || (b.list || []).join(" ") || "");
        }).join(" ")).join(" ");
      const summary = document.createElement("summary");

      // Photo if there is one; otherwise the spotted banner with the paw.
      const photo = bannerFor(post, kind);
      const banner = document.createElement("div");
      banner.className = "post-banner" + (photo ? " has-photo" : "") + (photo && photo.full ? " full" : "") +
        (photo && photo.tall ? " tall" : "");
      if (photo) {
        const img = document.createElement("img");
        img.src = photo.src;
        img.alt = photo.alt || "";
        // position: which part of the photo shows in the strip, e.g. "center 75%" = lower part
        if (photo.position) img.style.objectPosition = photo.position;
        // If a photo file is missing, show the paw banner instead of a broken picture and its text.
        img.addEventListener("error", function () {
          banner.className = "post-banner";
          img.src = "images/icon-192.png";
          img.alt = "";
          img.className = "post-paw";
          img.style.objectPosition = "";
        }, { once: true });
        banner.appendChild(img);
      } else {
        const paw = document.createElement("img");
        paw.src = "images/icon-192.png";
        paw.alt = "";
        paw.className = "post-paw";
        banner.appendChild(paw);
      }

      const meta = document.createElement("div");
      meta.className = "post-meta";
      const title = document.createElement("span");
      title.className = "post-title";
      title.textContent = say(post.title);
      const date = document.createElement("span");
      date.className = "post-date";
      date.textContent = niceDate(post.date);
      // Minutes to read (about 200 words a minute), shown in the short list rows.
      const words = blocks.map(function (b) { return b.p || b.h || (b.list || []).join(" ") || ""; }).join(" ")
        .split(/\s+/).filter(String).length;
      const mins = document.createElement("span");
      mins.className = "post-mins";
      mins.textContent = Math.max(1, Math.round(words / 200)) + " min read";
      meta.append(title, date, mins);
      if (shownTags.length) {
        const tags = document.createElement("span");
        tags.className = "post-tags";
        shownTags.forEach(function (t) {
          const tag = document.createElement("span");
          tag.className = "tag";
          tag.textContent = t;
          tags.appendChild(tag);
        });
        meta.appendChild(tags);
      }
      summary.append(banner, meta);
      item.appendChild(summary);
      summary.addEventListener("click", function (event) {
        event.preventDefault(); // no expanding in the list: the post opens as its own page
        if (!item.classList.contains("reading")) openPost(item, true);
      });

      const body = document.createElement("div");
      body.className = "post-body";
      blocks.forEach(function (block, n) {
        // A photo inside the post: { img: "images/...", alt: "..." }
        if (block.img) {
          const pic = document.createElement("img");
          pic.src = block.img;
          pic.alt = block.alt || "";
          pic.loading = "lazy";
          pic.className = "post-photo";
          // A missing photo inside a post is simply left out (and its caption with it).
          pic.addEventListener("error", function () {
            (pic.closest(".post-figure") || pic).remove();
          }, { once: true });
          if (!block.caption) { body.appendChild(pic); return; }
          // With a caption: the photo and a short line under it saying what to look at.
          const fig = document.createElement("figure");
          fig.className = "post-figure";
          const cap = document.createElement("figcaption");
          cap.textContent = say(block.caption);
          fig.append(pic, cap);
          body.appendChild(fig);
          return;
        }
        // A photo gallery: { gallery: [{ src: "images/...", alt: "...", only: ["dog"] }, ...] }
        // Tap a photo to see it bigger.
        if (block.gallery) {
          const grid = document.createElement("div");
          grid.className = "post-gallery";
          block.gallery.filter(function (g) { return blockShows(g, kind); }).forEach(function (g) {
            const btn = document.createElement("button");
            btn.type = "button";
            btn.className = "gallery-item";
            const pic = document.createElement("img");
            pic.src = g.src;
            pic.alt = say(g.alt || "");
            pic.loading = "lazy";
            pic.addEventListener("error", function () { btn.remove(); }, { once: true });
            btn.appendChild(pic);
            btn.addEventListener("click", function () { openPhoto(g.src, say(g.alt || "")); });
            grid.appendChild(btn);
          });
          body.appendChild(grid);
          return;
        }
        // A bullet list: { list: ["...", "..."] }
        if (block.list) {
          const ul = document.createElement("ul");
          ul.className = "post-list";
          block.list.forEach(function (line) {
            const li = document.createElement("li");
            li.textContent = say(line);
            ul.appendChild(li);
          });
          body.appendChild(ul);
          return;
        }
        const el = document.createElement(block.h ? "h3" : "p");
        if (n === 0 && block.p) el.className = "post-lead";
        const text = say(block.h || block.p);
        const linkText = block.linkText ? say(block.linkText) : "";
        const at = linkText ? text.lastIndexOf(linkText) : -1;
        if (at === -1) {
          el.textContent = text;
        } else {
          const link = document.createElement("a");
          link.textContent = linkText;
          if (block.linkPost) {
            // A link to another post: opens that post and scrolls to it.
            link.href = "#screen-feed";
            link.addEventListener("click", function (event) {
              event.preventDefault();
              const find = function () {
                return Array.prototype.find.call(document.querySelectorAll("#feed-list .post"),
                  function (d) { return d.dataset.title === block.linkPost; });
              };
              let target = find();
              if (target && target.hidden) { document.getElementById("feed-search").value = ""; filterFeed(); }
              if (!target) return;
              closePost();
              openPost(target, true);
            });
          } else {
            link.href = block.linkUrl;
            link.target = "_blank";
            link.rel = "noopener";
          }
          el.append(text.slice(0, at), link, text.slice(at + linkText.length));
        }
        body.appendChild(el);
      });
      if (post.lesson) body.appendChild(lessonBox(post.lesson));
      item.appendChild(body);
      feed.appendChild(item);
    });
}

/* ---------------- "Want us to show you how?" lesson interest (Ellice, Dec 21) ---------------- */
// Posts with lesson: "Topic" end with this box. Signed-in clients: pick a format, one tap, saved on their
// account (staff see it). Visitors: also first name, email or mobile and a consent tick (never pre-ticked).
// Wording is Ellice's (mock-up OK'd Dec 21); the database is site_lesson_interest.
const LESSON_CONSENT = "Yes, Crzy4k9s & Cats 2 may contact me about lessons. I can unsubscribe at any time.";
// A signed-in client never sees the name, contact or consent fields: their account already has them.
// Signed in = their personal code is in the link or remembered on this device (Home may not have loaded yet).
function lessonClientCode() {
  if (linkNotFound) return "";
  return LINK_CODE || rememberedClient();
}
function lessonSignedIn() { return !!lessonClientCode(); }
function lessonTick(text, value, group) {
  const label = document.createElement("label");
  label.className = "lesson-tick";
  const box = document.createElement("input");
  box.type = "checkbox"; box.value = value; box.dataset.group = group;
  label.append(box, " " + text);
  return label;
}
function lessonBox(topic) {
  const box = document.createElement("section");
  box.className = "lesson-box";
  const tag = document.createElement("span");
  tag.className = "lesson-tag";
  tag.textContent = "Lessons: " + topic;
  const h = document.createElement("h3");
  h.textContent = "Want us to show you how?";
  const p = document.createElement("p");
  p.textContent = "We've been exploring the idea of offering lessons: virtual lessons, in-person lessons at the salon, and online material you can use at home. If you'd be interested, let us know. No commitment.";
  const formats = document.createElement("fieldset");
  const fl = document.createElement("legend");
  fl.textContent = "What would suit you? (pick any)";
  formats.append(fl, lessonTick("Virtual lesson (live, from home)", "virtual", "formats"),
    lessonTick("In person at the salon", "in_person", "formats"), lessonTick("Videos or guides to use anytime", "guides", "formats"));
  // Visitors only: who they are, and the consent tick.
  const visitor = document.createElement("div");
  visitor.className = "lesson-visitor";
  const pets = document.createElement("fieldset");
  const pl = document.createElement("legend");
  pl.textContent = "For your";
  pets.append(pl, lessonTick("Dog", "dog", "species"), lessonTick("Cat", "cat", "species"));
  const field = function (text, auto) {
    const label = document.createElement("label");
    label.className = "lesson-field";
    const input = document.createElement("input");
    input.type = "text"; input.autocomplete = auto; input.maxLength = auto === "given-name" ? 40 : 120;
    label.append(text, input);
    return label;
  };
  const nameF = field("First name", "given-name"), contactF = field("Email or mobile number", "email");
  const consent = document.createElement("label");
  consent.className = "lesson-tick lesson-consent";
  const consentBox = document.createElement("input");
  consentBox.type = "checkbox";
  consent.append(consentBox, " " + LESSON_CONSENT);
  visitor.append(pets, nameF, contactF, consent);
  const status = document.createElement("p");
  status.className = "lesson-status";
  status.hidden = true;
  const go = document.createElement("button");
  go.type = "button";
  go.className = "lesson-go";
  go.textContent = "Count me in";
  go.addEventListener("click", async function () {
    const picked = function (group) {
      return Array.prototype.filter.call(box.querySelectorAll('input[data-group="' + group + '"]'), function (b) { return b.checked; })
        .map(function (b) { return b.value; });
    };
    const client = lessonSignedIn();
    const contact = contactF.querySelector("input").value.trim();
    status.hidden = true;
    if (!client && contact && !consentBox.checked) {
      status.textContent = "Please tick the box so we're allowed to contact you, or leave your contact details blank.";
      status.hidden = false;
      return;
    }
    const args = { topic: topic, formats: picked("formats") };
    if (client) args.code = lessonClientCode();
    else Object.assign(args, { species: picked("species"), firstName: nameF.querySelector("input").value.trim(),
      contact: contact, consent: consentBox.checked, consentText: LESSON_CONSENT });
    go.disabled = true;
    let r;
    try { r = await callSystem("site_lesson_interest", { p: args }, 15000); } catch (e) { r = { ok: false }; }
    go.disabled = false;
    if (!r || !r.ok) {
      status.textContent = "Sorry, that didn't go through. Please try again in a minute.";
      status.hidden = false;
      return;
    }
    const thanks = document.createElement("p");
    thanks.className = "lesson-thanks";
    thanks.textContent = "Thank you! We'll let you know if lessons go ahead.";
    box.replaceChildren(tag, h, thanks);
  });
  box.append(tag, h, p, formats, visitor, status, go);
  return box;
}
// Signed in or not can change after the list is built, so this runs each time a post opens.
function refreshLessonBoxes(item) {
  const client = lessonSignedIn();
  Array.prototype.forEach.call(item.querySelectorAll(".lesson-visitor"), function (v) { v.hidden = client; });
}

/* ---------------- Skin and Coat School front page (Dec 19) ---------------- */
// The page opens on a short front page: Start here (pinned posts), topic shelves, Most asked and the newest
// posts. Tapping a topic, ALL POSTS or searching shows the matching posts as short rows. Shelves, topic
// names live in posts.js (TOPICS); the "What's going on?" tiles live there too (WORRIES).
let feedTopic = null; // null = front page; "all" = every post; or a TOPICS key
const TOPIC_ICONS = {
  start: "M12 3l2.6 5.6 6 .7-4.5 4.1 1.2 6L12 16.5 6.7 19.4l1.2-6L3.4 9.3l6-.7z",
  science: "M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z",
  haircuts: "M6 6a2.5 2.5 0 1 0 0 .1M6 18a2.5 2.5 0 1 0 0 .1M8 7.5L20 18M8 16.5L20 6",
  matting: "M3 8h18M5 8v9M9 8v9M13 8v9M17 8v9M21 8v9",
  bathing: "M3 12h18v2a6 6 0 0 1-6 6H9a6 6 0 0 1-6-6zM6 12V6a2 2 0 0 1 4 0",
  nails: "M8 9a2 2 0 1 0 0-.1M16 9a2 2 0 1 0 0-.1M5 14a2 2 0 1 0 0-.1M19 14a2 2 0 1 0 0-.1M8 19c0-3 2-5 4-5s4 2 4 5c0 1.5-2 1-4 1s-4 .5-4-1z",
  itchy: "M12 7a4 4 0 0 1 4 4v4a4 4 0 0 1-8 0v-4a4 4 0 0 1 4-4zM12 7V4M8 12H4M16 12h4M8 16l-3 2M16 16l3 2",
  products: "M9 3h6M10 3v4l-3 3v10h10V10l-3-3V3M7 14h10",
  life: "M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z",
  visit: "M4 6h16v14H4zM4 10h16M8 3v5M16 3v5",
};
// Icons for the "What's going on?" tiles, one per tile (redrawn Dec 21: paw, tick, eye, scissors...).
const WORRY_ICONS = {
  itchy: "M9.34 13.86c-2.38 0.00 -4.26 2.62 -4.26 4.43 0.00 1.39 1.15 1.97 2.38 1.64 0.74 -0.16 1.23 -0.33 1.89 -0.33s1.15 0.16 1.89 0.33c1.23 0.33 2.38 -0.25 2.38 -1.64 0.00 -1.80 -1.89 -4.43 -4.26 -4.43zM5.21 12.38a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM8.08 8.78a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM12.51 8.78a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM15.38 12.38a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM17.5 3.5l-1.6 3.6M21 5l-2 4.2M22.5 9.5l-2 3",
  mats: "M2.5 17c2.5 0 4-1.5 5.5-3.5M9.5 11.5c1-1.5 3-2.5 4.5-1.5 1.6 1.1.9 3.6-1 4.2-2 .6-3.6-.9-3-2.8M13 14.2c1.6 1.2 2.4 3 4.5 3.3 1.6.2 2.8-.5 4-1.5M3 8c2.3-.5 4.2.2 6 1.6M14 10c1.8-2 4-3.4 7-3.4",
  shedding: "M5 21c2-5 1.5-10-1.5-15M10.5 21c1.5-6 1.2-11-1-17M15.5 21c.5-5 2-9 4.5-12M20 21c.2-1.8.8-3.3 1.8-4.5",
  pests: "M16 14.5c0 3-1.8 5.5-4 5.5s-4-2.5-4-5.5S9.8 9 12 9s4 2.5 4 5.5zM10.5 9V7.2h3V9M8.3 12L5 10M8 15H4.5M8.4 18L5.5 20M15.7 12L19 10M16 15h3.5M15.6 18l2.9 2",
  coat: "M12 3c3.2 4.2 5.6 7.4 5.6 10.6a5.6 5.6 0 0 1-11.2 0C6.4 10.4 8.8 7.2 12 3zM9.5 14.5a2.5 2.5 0 0 0 2.5 2.5",
  nails: "M12.00 14.50c-2.90 0.00 -5.20 3.20 -5.20 5.40 0.00 1.70 1.40 2.40 2.90 2.00 0.90 -0.20 1.50 -0.40 2.30 -0.40s1.40 0.20 2.30 0.40c1.50 0.40 2.90 -0.30 2.90 -2.00 0.00 -2.20 -2.30 -5.40 -5.20 -5.40zM6.75 12.70a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM10.25 8.30a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM15.65 8.30a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM19.15 12.70a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM5.2 8.9l-.9-1.6M8.9 4.4l-.4-1.8M15.1 4.4l.4-1.8M18.8 8.9l.9-1.6",
  haircut: "M8.5 6a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0zM8.5 18a2.5 2.5 0 1 1-5 0a2.5 2.5 0 1 1 5 0zM8 7.5L20 18M8 16.5L20 6",
  nervous: "M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0zM7.5 9.3L10 8.2M16.5 9.3L14 8.2M9.2 11.8h.01M14.8 11.8h.01M8.5 16.5c1-1 2-1 3.5 0s2.5 1 3.5 0",
  face: "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0z",
  young: "M9.34 13.86c-2.38 0.00 -4.26 2.62 -4.26 4.43 0.00 1.39 1.15 1.97 2.38 1.64 0.74 -0.16 1.23 -0.33 1.89 -0.33s1.15 0.16 1.89 0.33c1.23 0.33 2.38 -0.25 2.38 -1.64 0.00 -1.80 -1.89 -4.43 -4.26 -4.43zM5.21 12.38a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM8.08 8.78a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM12.51 8.78a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM15.38 12.38a0.95 0.95 0 1 1-1.90 0a0.95 0.95 0 1 1 1.90 0zM19.5 2l.8 2.2 2.2.8-2.2.8-.8 2.2-.8-2.2-2.2-.8 2.2-.8z",
  older: "M12 12.5s-4.2-2.6-4.2-5.4a2.2 2.2 0 0 1 4.2-1 2.2 2.2 0 0 1 4.2 1c0 2.8-4.2 5.4-4.2 5.4zM2.5 15.5H6l3 1.8h4.2a1.5 1.5 0 0 1 0 3H9M2.5 21H7l5 .3 8.2-3.8a1.5 1.5 0 0 0-1.3-2.7L14.5 17",
  skunk: "M7 21h10a3.5 3.5 0 0 0 .4-7 5 5 0 0 0-9.6-1.2A4.1 4.1 0 0 0 7 21zM8 8.5c-1-1.3 1-2.2 0-3.5s1-2.2 0-3.5M12.5 8.5c-1-1.3 1-2.2 0-3.5s1-2.2 0-3.5M17 8.5c-1-1.3 1-2.2 0-3.5s1-2.2 0-3.5",
  often: "M4 6h16v14H4zM4 10h16M8 3v5M16 3v5M9 15l2 2 4-4",
};
function topicsList() { return typeof TOPICS !== "undefined" ? TOPICS : []; }
function worriesList() { return typeof WORRIES !== "undefined" ? WORRIES : []; }
// feedTopic "w:itchy" = the helper page for that tile.
function currentWorry() {
  if (!feedTopic || feedTopic.indexOf("w:") !== 0) return null;
  const key = feedTopic.slice(2);
  return worriesList().find(function (w) { return w.key === key; }) || null;
}
function feedItem(title) {
  return Array.prototype.find.call(document.querySelectorAll("#feed-list .post"), function (d) { return d.dataset.title === title; });
}
// Opens a post from the front page (it may be hidden in the list behind the front page).
function openFromHub(title) {
  const item = feedItem(title);
  if (!item) return;
  item.hidden = false;
  openPost(item, true);
}
function topicIcon(key, worry) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("class", "topic-ico");
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", (worry ? WORRY_ICONS[key] : TOPIC_ICONS[key]) || TOPIC_ICONS.start);
  svg.appendChild(path);
  return svg;
}
// A short row: small photo (or the paw), title, minutes. Used for Newest.
function hubRow(post, kind) {
  const say = function (text) { return forSide(text, kind); };
  const row = document.createElement("button");
  row.type = "button";
  row.className = "hub-row";
  const photo = bannerFor(post, kind);
  const img = document.createElement("img");
  img.alt = "";
  img.src = photo ? photo.src : "images/icon-192.png";
  if (!photo) img.className = "is-paw";
  img.addEventListener("error", function () { img.src = "images/icon-192.png"; img.className = "is-paw"; }, { once: true });
  const words = document.createElement("span");
  const t = document.createElement("span");
  t.className = "hub-row-title";
  t.textContent = say(post.title);
  const m = document.createElement("span");
  m.className = "hub-row-meta";
  m.textContent = niceDate(post.date);
  words.append(t, m);
  row.append(img, words);
  row.addEventListener("click", function () { openFromHub(post.title); });
  return row;
}
function renderHub() {
  const kind = feedKind;
  const say = function (text) { return forSide(text, kind); };
  const forKind = POSTS.filter(function (p) { return postIsFor(p, kind); });

  const start = document.getElementById("hub-start");
  start.innerHTML = "";
  forKind.filter(function (p) { return p.pinned; }).sort(function (a, b) { return a.pinned - b.pinned; })
    .forEach(function (post) {
      const card = document.createElement("button");
      card.type = "button";
      card.className = "hub-card";
      const photo = bannerFor(post, kind);
      const img = document.createElement("img");
      img.alt = "";
      img.src = photo ? photo.src : "images/icon-192.png";
      if (!photo) img.className = "is-paw";
      if (photo && photo.position) img.style.objectPosition = photo.position;
      const t = document.createElement("span");
      t.textContent = say(post.title);
      card.append(img, t);
      card.addEventListener("click", function () { openFromHub(post.title); });
      start.appendChild(card);
    });

  document.getElementById("hub-worries-head").textContent = say("What's going on with your {pet}?");
  const tiles = document.getElementById("hub-worries");
  tiles.innerHTML = "";
  worriesList().forEach(function (w) {
    const has = w.posts.some(function (t) {
      const post = POSTS.find(function (p) { return p.title === t; });
      return post && postIsFor(post, kind);
    });
    if (!has) return;
    const tile = document.createElement("button");
    tile.type = "button";
    tile.className = "hub-worry";
    const name = document.createElement("b");
    name.textContent = say(w.name);
    const hint = document.createElement("small");
    hint.textContent = say(w.hint);
    tile.append(topicIcon(w.key, true), name, hint);
    tile.addEventListener("click", function () { showTopic("w:" + w.key, true); });
    tiles.appendChild(tile);
  });

  const fresh = document.getElementById("hub-new");
  fresh.innerHTML = "";
  forKind.filter(function (p) { return !p.pinned && !p.low && p.topics && p.topics.length; })
    .sort(function (a, b) { return b.date.localeCompare(a.date); })
    .slice(0, 3)
    .forEach(function (post) { fresh.appendChild(hubRow(post, kind)); });

  const gallery = POSTS.find(function (p) { return !p.topics && p.title === "Photo gallery"; });
  document.getElementById("hub-gallery").hidden = !gallery;
}
// Shows the front page, one topic ("all" = every post), or (with a search typed) the results.
function applyFeedView() {
  const screen = document.getElementById("screen-feed");
  const searching = document.getElementById("feed-search").value.trim() !== "";
  const hub = !searching && !feedTopic;
  screen.classList.toggle("hub", hub);
  const head = document.getElementById("feed-head");
  head.hidden = hub;
  const worry = searching ? null : currentWorry();
  const topic = worry || topicsList().find(function (t) { return t.key === feedTopic; });
  const say = function (text) { return forSide(text, feedKind); };
  // A tile page has no heading repeating the tile's name (Ellice, Dec 21: "i dont like that").
  const title = document.getElementById("feed-head-title");
  title.textContent = searching ? "Search results" : worry ? "" : topic ? say(topic.name) : "All posts";
  title.hidden = !title.textContent;
  // A tile page's overview is only ever Ellice's own approved words (WORRIES "overview"; Dec 21: "only use
  // language I've approved"). No overview yet = no line under the title.
  const about = searching || !topic ? "" : worry ? (worry.overview ? say(worry.overview) : "") : say(topic.about);
  document.getElementById("feed-head-about").textContent = about;
  document.getElementById("feed-head-about").hidden = !about;
  // A "What's going on?" helper page: the posts, then related tiles and Text us.
  // Back says where it goes (Ellice, Dec 21: "‹ What's going on?" was confusing).
  const came = history.state && history.state.topic === feedTopic ? history.state.from : null;
  setBack("feed-topics-back", placeName(came));
  document.getElementById("worry-after").hidden = !worry;
  if (worry) {
    const also = document.getElementById("worry-also");
    also.innerHTML = "";
    (worry.also || []).forEach(function (key) {
      const w = worriesList().find(function (x) { return x.key === key; });
      if (!w) return;
      const b = document.createElement("button");
      b.type = "button";
      b.className = "worry-chip";
      b.textContent = say(w.name);
      b.addEventListener("click", function () { showTopic("w:" + w.key, true); });
      also.appendChild(b);
    });
  }
}
function showTopic(key, addToHistory) {
  const from = feedTopic;
  feedTopic = key;
  document.getElementById("feed-search").value = "";
  if (addToHistory) history.pushState({ topic: key, from: from }, "", location.href);
  filterFeed();
  window.scrollTo(0, 0);
}
function showHub() {
  feedTopic = null;
  document.getElementById("feed-search").value = "";
  filterFeed();
}
document.getElementById("hub-all").addEventListener("click", function () { showTopic("all", true); });
document.getElementById("hub-gallery").addEventListener("click", function () { openFromHub("Photo gallery"); });
document.getElementById("feed-topics-back").addEventListener("click", function () {
  if (history.state && history.state.topic) { history.back(); return; }
  showHub();
  window.scrollTo(0, 0);
});

/* ---------------- Back buttons that say where they go ---------------- */
// "‹ Back to Itchy or scratching", "‹ Back to Skin School", "‹ Back to About us" (Ellice, Dec 21).
const SCREEN_NAMES = { "screen-welcome": "Home", "screen-returning": "Home", "screen-about": "About us",
  "screen-services": "Services", "screen-policies": "Policies", "screen-how": "How it works" };
function placeName(key) {
  const say = function (text) { return forSide(text, feedKind); };
  if (!key) return "Skin School";
  if (key === "all") return "All posts";
  const list = key.indexOf("w:") === 0 ? worriesList() : topicsList();
  const k = key.indexOf("w:") === 0 ? key.slice(2) : key;
  const found = list.find(function (x) { return x.key === k; });
  return found ? say(found.name) : "Skin School";
}
function setBack(id, name) {
  document.getElementById(id).textContent = name ? "‹ Back to " + name : "‹ Back";
}
function setPostBack(state) {
  if (state && state.outside) { setBack("post-back", state.fromName || ""); return; }
  if (state && state.post) { setBack("post-back", state.search ? "search results" : placeName(state.from)); return; }
  setBack("post-back", document.getElementById("feed-search").value.trim() ? "search results" : placeName(feedTopic));
}

/* ---------------- One post, full page ---------------- */
// Tap a post in the list: it fills the page. Back (the button or the phone's own) returns to the list
// at the same spot.
let listScroll = 0;
function reading() { return document.getElementById("screen-feed").classList.contains("reading"); }
function openPost(item, addToHistory) {
  const screen = document.getElementById("screen-feed");
  if (!reading()) listScroll = window.scrollY;
  Array.prototype.forEach.call(document.querySelectorAll("#feed-list .post.reading"), function (d) { d.classList.remove("reading"); d.open = false; });
  item.classList.add("reading");
  item.open = true;
  screen.classList.add("reading");
  if (addToHistory) history.pushState({ post: item.dataset.title, from: feedTopic,
    search: !!document.getElementById("feed-search").value.trim() }, "", location.href);
  setPostBack(history.state);
  refreshLessonBoxes(item);
  window.scrollTo(0, 0);
}
function closePost(stayPut) {
  const screen = document.getElementById("screen-feed");
  if (!screen || !reading()) return;
  Array.prototype.forEach.call(document.querySelectorAll("#feed-list .post.reading"), function (d) { d.classList.remove("reading"); d.open = false; });
  screen.classList.remove("reading");
  if (!stayPut) window.scrollTo(0, listScroll);
}
// The phone's back button (or ours) while reading: back to the list. Forward again: the post.
window.addEventListener("popstate", function (event) {
  if (currentScreenId() !== "screen-feed") { closePost(true); return; }   // left the School: next visit starts at the list
  const want = event.state && event.state.post;
  if (!want) {
    closePost();
    // Back to the topic it came from, or to the front page (a typed search stays as it is).
    const topic = (event.state && event.state.topic) || null;
    if (topic !== feedTopic) { feedTopic = topic; filterFeed(); window.scrollTo(0, 0); }
    return;
  }
  const item = Array.prototype.find.call(document.querySelectorAll("#feed-list .post"), function (d) { return d.dataset.title === want; });
  if (item) openPost(item, false);
});
// Back from a post goes back one step, for everyone (Ellice, Dec 20): to the topic, search or
// front page it was opened from, or to the screen it was linked from (welcome, About us, menu, Home).
// The phone's own back button does the same.
document.getElementById("post-back").addEventListener("click", function () {
  const s = history.state;
  if (s && s.post) {
    if (s.outside) depth = Math.max(0, depth - 1);   // leaving Skin and Coat School: undo goTo's step
    history.back();
    return;
  }
  closePost();
});

/* ---------------- Photo viewer (gallery) ---------------- */

// Shows one photo big, over the page. Tap anywhere, or press Escape, to close it.
function openPhoto(src, caption) {
  const viewer = document.createElement("div");
  viewer.className = "photo-viewer";
  viewer.setAttribute("role", "dialog");
  viewer.setAttribute("aria-label", caption || "Photo");
  const pic = document.createElement("img");
  pic.src = src;
  pic.alt = caption || "";
  const cap = document.createElement("p");
  cap.textContent = caption || "";
  const hint = document.createElement("p");
  hint.className = "photo-viewer-hint";
  hint.textContent = "Tap anywhere to close";
  viewer.append(pic, cap, hint);
  const close = function () {
    viewer.remove();
    document.removeEventListener("keydown", onKey);
  };
  const onKey = function (e) { if (e.key === "Escape") close(); };
  viewer.addEventListener("click", close);
  document.addEventListener("keydown", onKey);
  document.body.appendChild(viewer);
}

/* ---------------- Searching the posts ---------------- */

// Words that mean the same thing to a pet parent. Searching any word in a group finds all of them.
const SEARCH_GROUPS = [
  ["itch", "scratch", "lick", "chew", "irritat", "rash", "red", "inflam", "sore", "raw"],
  ["spray", "mist", "hydrat"],
  ["mat", "mats", "matt", "tangl", "knot", "dreadlock", "pelt", "demat", "clump", "felt"],
  ["shave", "shav", "haircut", "clip", "cut", "cuts", "trim", "lion"],
  ["shed", "undercoat", "deshed", "fur", "hair", "coat"],
  ["nail", "claw", "dremel", "paw", "feet", "foot", "click"],
  ["tick", "flea", "parasit", "bug", "bugs"],
  ["bath", "bathe", "shampoo", "wash", "clean"],
  ["teeth", "tooth", "dental", "breath", "brush"],
  ["ozone", "jacuzzi", "bubble"],
  ["oil", "oils", "sebum", "greas"],
  ["smell", "odour", "odor", "stink"],
  ["dandruff", "flak", "dry"],
  ["scared", "afraid", "fear", "anxious", "nervous", "worri", "stress"],
  ["puppy", "kitten", "young"],
  ["senior", "older", "elder", "age", "aging", "stiff"],
  ["price", "cost", "pay"],
  ["eye", "eyes"],
  ["ear", "ears"],
];
// Little words that would match every post.
const SEARCH_SKIP = ["the", "a", "an", "my", "our", "your", "pet", "pets", "and", "or", "to", "of", "for", "is", "are",
  "how", "what", "why", "do", "does", "i", "about", "with", "in", "on", "it", "can", "should", "they", "said",
  "something", "that", "this", "me", "help", "get", "too", "much", "very", "so"];

// "Itchy pets!" -> ["itch", "pet"]: lower case, no punctuation, simple word endings removed.
function searchWords(text) {
  return String(text).toLowerCase().replace(/[^a-z0-9\s]/g, " ").split(/\s+/).filter(String).map(stem);
}
function stem(word) {
  if (word.length > 5) word = word.replace(/(ings|ing|ies|ied|ed|es)$/, "");
  if (word.length > 4) word = word.replace(/(y|s)$/, "");
  return word;
}
// Each searched word becomes a list of word starts that count as a match.
function searchTerms(query) {
  const raw = String(query).toLowerCase().replace(/[^a-z0-9\s]/g, " ").split(/\s+/)
    .filter(function (w) { return w && SEARCH_SKIP.indexOf(w) === -1; });
  return searchWords(raw.join(" ")).filter(function (w) { return w && SEARCH_SKIP.indexOf(w) === -1; })
    .map(function (w) {
      const terms = [w];
      SEARCH_GROUPS.forEach(function (group) {
        if (w.length >= 3 && group.some(function (g) { return wordMatches(w, g) || (w.length >= 4 && g.indexOf(w) === 0); })) {
          group.forEach(function (g) { if (terms.indexOf(g) === -1) terms.push(g); });
        }
      });
      return terms;
    });
}
// A word counts if it's the same, or (for longer words) starts the same: "itch" finds "itching".
function wordMatches(word, term) {
  return word === term || (term.length >= 4 && word.indexOf(term) === 0);
}
function hits(words, terms) {
  return terms.some(function (t) {
    return words.some(function (w) { return wordMatches(w, t); });
  });
}

// Shows only the posts that match the search box and ALL / DOGS / CATS, best matches first.
function filterFeed() {
  const feed = document.getElementById("feed-list");
  const query = document.getElementById("feed-search").value;
  const kind = (document.querySelector('input[name="feed-kind"]:checked') || {}).value || "all";
  const terms = searchTerms(query);
  const worry = currentWorry();
  const posts = Array.prototype.slice.call(feed.children);
  const scored = posts.map(function (item) {
    const head = item.dataset.head.split(" ");
    const text = item.dataset.text.split(" ");
    let matched = 0, score = 0;
    terms.forEach(function (t) {
      if (hits(text, t)) { matched++; score += 1; }
      if (hits(head, t)) score += 3; // title matches count most
      if (hits(text, [t[0]])) score += 1; // the exact word typed counts more than a similar word
    });
    const topicOk = !feedTopic || feedTopic === "all" || terms.length > 0 ||
      (worry ? worry.posts.indexOf(item.dataset.title) !== -1 :
        (" " + item.dataset.topics + " ").indexOf(" " + feedTopic + " ") !== -1);
    const kindOk = (kind === "all" || item.dataset[kind] === "1") && topicOk;
    return { item: item, matched: matched, score: score, kindOk: kindOk };
  });
  // Posts matching every word if there are any; otherwise posts matching some of the words.
  const best = scored.reduce(function (m, x) { return x.kindOk ? Math.max(m, x.matched) : m; }, 0);
  const need = terms.length && scored.some(function (x) { return x.kindOk && x.matched === terms.length; }) ? terms.length : Math.min(1, best);
  let shown = 0;
  scored.forEach(function (x) {
    const show = x.kindOk && (!terms.length || x.matched >= need && need > 0);
    x.item.hidden = !show;
    if (show) shown++;
  });
  scored.sort(function (a, b) {
    if (terms.length) return b.score - a.score || a.item.dataset.order - b.item.dataset.order;
    // A helper page lists its posts in the order Ellice set in WORRIES.
    if (worry) return worry.posts.indexOf(a.item.dataset.title) - worry.posts.indexOf(b.item.dataset.title);
    return a.item.dataset.order - b.item.dataset.order;
  }).forEach(function (x) { feed.appendChild(x.item); });
  document.getElementById("feed-none").hidden = shown > 0;
  applyFeedView();
}
document.getElementById("feed-search").addEventListener("input", filterFeed);
document.querySelectorAll('input[name="feed-kind"]').forEach(function (r) {
  r.addEventListener("change", function () {
    feedKind = r.value; // DOGS / CATS: rebuild every post in that side's words and photos
    buildFeed();
    renderHub();
    filterFeed();
  });
});

/* ---------------- Opening a post from elsewhere (About us) ---------------- */
function postExists(title) {
  return typeof POSTS !== "undefined" && POSTS.some(function (p) { return p.title === title; });
}
// Shows ALL posts with an empty search first, so the post is in the list, then opens it.
function openPostByTitle(title) {
  if (!postExists(title)) return;
  const all = document.querySelector('input[name="feed-kind"][value="all"]');
  if (feedKind !== "all" && all) { all.checked = true; feedKind = "all"; buildFeed(); renderHub(); }
  feedTopic = null;
  document.getElementById("feed-search").value = "";
  filterFeed();
  const fromName = SCREEN_NAMES[currentScreenId()] || "";
  goTo("screen-feed");
  // Opened from another screen: the post takes the School's own history step (no list behind it),
  // so Back returns straight to the screen it was linked from.
  setTimeout(function () {
    const item = Array.prototype.find.call(document.querySelectorAll("#feed-list .post"), function (d) { return d.dataset.title === title; });
    if (!item) return;
    openPost(item, false);
    history.replaceState({ post: title, outside: true, fromName: fromName }, "", location.href);
    setPostBack(history.state);
  }, 60);
}
// Links to posts that don't exist yet stay hidden (e.g. the cat self-grooming post).
function hideMissingPostLinks() {
  document.querySelectorAll("button[data-post]").forEach(function (b) { b.hidden = !postExists(b.dataset.post); });
}
// About us photos: until the file is added, the frame shows spots + paw instead.
function watchAboutPhotos() {
  document.querySelectorAll(".about-photo img").forEach(function (img) {
    const missing = function () { img.closest(".about-photo").classList.add("no-photo"); };
    if (img.complete && img.naturalWidth === 0 && img.getAttribute("src")) missing();
    img.addEventListener("error", missing, { once: true });
  });
}

// About us tabs (Ellice, Dec 19): Meet us / How we started / What we learned / Our posts.
// One part shows at a time so every part is a tap away from the top. Arrow keys move between tabs.
function setUpAboutTabs() {
  const tabs = Array.prototype.slice.call(document.querySelectorAll(".about-tabs [role=tab]"));
  const pick = function (tab, focus) {
    tabs.forEach(function (t) {
      const on = t === tab;
      t.setAttribute("aria-selected", on ? "true" : "false");
      t.tabIndex = on ? 0 : -1;
      document.getElementById(t.getAttribute("aria-controls")).hidden = !on;
    });
    if (focus) tab.focus();
  };
  tabs.forEach(function (tab, i) {
    tab.addEventListener("click", function () { pick(tab, false); });
    tab.addEventListener("keydown", function (e) {
      const step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
      if (step) { e.preventDefault(); pick(tabs[(i + step + tabs.length) % tabs.length], true); }
    });
  });
}
// "Our posts" tab: the pinned intro posts from posts.js, in pinned order, so it never goes out of date.
function buildAboutPosts() {
  const list = document.getElementById("about-post-list");
  if (!list || typeof POSTS === "undefined") return;
  list.innerHTML = "";
  POSTS.filter(function (p) { return p.pinned; })
    .sort(function (a, b) { return a.pinned - b.pinned; })
    .forEach(function (p) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "welcome-link-btn about-post-btn";
      b.dataset.post = p.title;
      b.textContent = forSide(p.title, "all") + " \u203a";
      list.append(b);
    });
}

/* ---------------- Opening the site ---------------- */

// (The "COMING SOON" password lock was removed 2026-11-28 for the client trial.)
function unlockSite() {
  showScreen(currentScreenId());
}

/* ---------------- Start-up ---------------- */

setUpCombos();
buildFeed();
renderHub();
filterFeed();
setUpAboutTabs();
buildAboutPosts();
hideMissingPostLinks();
watchAboutPhotos();
buildChips();
document.querySelectorAll("form").forEach(checkRequiredGroups);

/* ---------------- Add to this visit (SH-27 step 2, Dec 18) ---------------- */
// Hidden until the "client_add_ons" setting is on (site_add_ons_on). Two kinds, decided in the database:
// "now" goes on the visit when the client confirms; "ask" waits for a staff yes. The visit's total is never shown here.
const addOns = { on: false, ticket: null };
async function checkAddOnsOn() {
  let on = false;
  try { on = (await callSystem("site_add_ons_on", {}, 15000)) === true; } catch (e) { on = false; }
  addOns.on = on;
  document.querySelectorAll("[data-addons]").forEach(function (b) { b.hidden = !on; });
}
document.addEventListener("click", function (event) {
  const b = event.target.closest ? event.target.closest("[data-addons]") : null;
  if (!b || !addOns.on) return;
  addOns.ticket = b.dataset.addons;
  goTo("screen-addons");
});
async function showAddOns() {
  const body = document.getElementById("addons-body"), when = document.getElementById("addons-when");
  const line = function (text, cls) { return bookEl("p", cls || null, text); };
  when.textContent = "";
  body.replaceChildren(line("One moment…", "status"));
  let r;
  try { r = await callSystem("site_add_ons", { p_code: LINK_CODE, p_ticket: addOns.ticket }, 20000); } catch (e) { r = null; }
  if (!r || !r.ok) {
    body.replaceChildren(line(r && r.error === "visit" ? "This visit can't be added to any more. Text or call us at (905) 960-2142 and we'll help."
      : "We couldn't load that just now. Please try again, or text or call us at (905) 960-2142."));
    return;
  }
  when.textContent = r.when;
  const send = async function (name, args, button) {
    button.disabled = true;
    let x;
    try { x = await callSystem(name, { p: Object.assign({ code: LINK_CODE, ticket: addOns.ticket }, args) }, 20000); } catch (e) { x = { ok: false }; }
    if (x && x.ok) { refreshHomeLater = true; showAddOns(); return; }
    button.disabled = false;
    const why = { estimate: "Please answer the new estimate we sent you first. It's on your Home page.", too_late: "It's too close to this visit to ask online. Text or call us at (905) 960-2142.",
      already: "That's already on this visit.", staff: "We added that one for you. To change it, text or call us at (905) 960-2142." };
    const note = bookEl("p", "status", why[x && x.error] || "Sorry, that didn't go through. Please try again, or text or call us at (905) 960-2142.");
    button.after(note);
  };
  const parts = [];
  if (r.waiting_ok) parts.push(line("We've sent you a new estimate for this visit. Please answer it on your Home page before adding anything."));
  const many = (r.pets || []).length > 1;
  (r.pets || []).forEach(function (pet) {
    const box = bookEl("div", "about-card gc-box ao-box");
    if (many) box.append(bookEl("h3", "gc-box-title", pet.name));
    if (!(pet.items || []).length) box.append(line("Nothing to add for this visit."));
    const drawRow = function (it) {
      const row = bookEl("div", "ao-row"), top = bookEl("div", "ao-top"), left = bookEl("div", "ao-left"), act = bookEl("div", "ao-act");
      const shown = it.name.replace(/^Feline /, "").replace(" (take home)", "");
      left.append(bookEl("span", "ao-name", shown), bookEl("span", "ao-price", "starting at " + money(it.price)));
      top.append(left, act);
      row.append(top);
      const under = function (text) { row.append(line(text, "ao-note")); };
      const small = function (text, fn) { const x = bookEl("button", "ao-link", text); x.type = "button"; x.addEventListener("click", function () { fn(x); }); return x; };
      if (it.state === "on") act.append(bookEl("span", "ao-state", "✓ On this visit"));
      else if (it.state === "added") {
        act.append(bookEl("span", "ao-state", "✓ Added"));
        if (it.mode === "now" && it.row) act.append(small("Remove", function (x) { send("site_add_on_remove", { row: it.row }, x); }));
      } else if (it.state === "asked") {
        act.append(bookEl("span", "ao-state", "Asked"), small("Cancel", function (x) { send("site_add_on_remove", { row: it.row }, x); }));
        under("We'll answer here on your page.");
      } else if (it.state === "declined") {
        act.append(bookEl("span", "ao-state ao-no", "Not this visit"));
        under(it.note || "Text or call us if you'd like to talk it through.");
      } else if (it.mode === "ask" && !r.can_ask) {
        under("Too close to this visit to ask online. Text or call us at (905) 960-2142.");
      } else {
        const go = bookEl("button", "welcome-link-btn ao-go", it.mode === "now" ? "ADD" : "ASK"); go.type = "button";
        go.addEventListener("click", function () {
          const sure = bookEl("div", "ao-sure");
          const yes = bookEl("button", "pill", it.mode === "now" ? "YES, ADD IT" : "YES, ASK"); yes.type = "button";
          const no = bookEl("button", "skip", "NOT NOW"); no.type = "button";
          sure.append(line(it.mode === "now"
            ? "Add " + shown + (many ? " for " + pet.name : "") + "? Starting at " + money(it.price) + " plus HST."
            : "Ask us to add " + shown + (many ? " for " + pet.name : "") + "? Nothing changes until we say yes."), yes, no);
          yes.addEventListener("click", function () { send("site_add_on", { pet: pet.id, service: it.service }, yes); });
          no.addEventListener("click", function () { sure.remove(); go.hidden = false; });
          go.hidden = true;
          top.after(sure);
        });
        act.append(go);
      }
      if (SERVICE_ABOUT[it.name]) {
        const more = bookEl("details", "ao-more");
        more.append(bookEl("summary", null, "What is it?"), line(SERVICE_ABOUT[it.name], "ao-note"));
        const go = postLink(SERVICE_POST[it.name]);
        if (go) more.append(go);
        row.append(more);
      }
      return row;
    };
    const now = (pet.items || []).filter(function (it) { return it.mode !== "ask"; });
    const ask = (pet.items || []).filter(function (it) { return it.mode === "ask"; });
    if (now.length) { box.append(bookEl("h4", "ao-group", "Add now")); now.forEach(function (it) { box.append(drawRow(it)); }); }
    if (ask.length) {
      box.append(bookEl("h4", "ao-group", "Ask us first"), line("These depend on your pet's coat. We'll say yes or no.", "ao-note"));
      ask.forEach(function (it) { box.append(drawRow(it)); });
    }
    parts.push(box);
  });
  if (!parts.length) parts.push(line("Nothing to add for this visit."));
  // The price note belongs to the add-ons, so it sits under them, above Pay it forward.
  parts.push(line("Plus HST. Estimates are subject to change based on condition.", "hint"));
  const pif = fund.on ? await payForwardBox(send) : null;
  if (pif) parts.push(pif);
  body.replaceChildren(...parts);
}
checkAddOnsOn();

/* ---------------- Pay it forward: the Community Care Fund (SH-27, Dec 19) ---------------- */
// Hidden until the "pay_it_forward" setting is on (site_care_fund answers on). A client adds an amount to a booked
// visit; it is a normal line, paid at Cash out. The public page shows totals only, worked out by the system.
const fund = { on: false, numbers: null };
const FUND_NOTE = "Crzy4k9s & Cats 2 is a business, not a registered charity. This is not a charitable donation and no tax receipt is given.";
async function checkFundOn() {
  let r = null;
  try { r = await callSystem("site_care_fund", {}, 15000); } catch (e) { r = null; }
  fund.on = Boolean(r && r.on === true);
  fund.numbers = fund.on ? r : null;
  document.querySelectorAll("[data-fund-door]").forEach(function (b) { b.hidden = !fund.on; });
  if (fund.on && location.hash === "#screen-fund") showScreen("screen-fund");
}
function fundBar(n) {
  const wrap = bookEl("div", "fund-bar-wrap"), bar = bookEl("div", "fund-bar"), fill = bookEl("i");
  const given = Number(n.given) || 0, covered = Number(n.covered) || 0;
  fill.style.width = (given > 0 ? Math.min(100, Math.round(covered / given * 100)) : 0) + "%";
  bar.append(fill);
  const nums = bookEl("div", "fund-nums"), a = bookEl("span"), b = bookEl("span");
  a.append(bookEl("b", null, money(covered)), document.createTextNode("covered by our community"));
  const estimated = Number(n.given_estimate) > 0;
  b.append(bookEl("b", null, (estimated ? "about " : "") + money(Math.round(given))), document.createTextNode("care given in " + n.year));
  nums.append(a, b);
  wrap.append(bar, nums);
  if (estimated) wrap.append(bookEl("p", "ao-note", "Care given includes our own estimate of the care we gave before we started recording it here, so the real number is likely higher."));
  return wrap;
}
async function showFund() {
  const body = document.getElementById("fund-body");
  const line = function (text, cls) { return bookEl("p", cls || null, text); };
  body.replaceChildren(line("One moment…", "status"));
  let n = null;
  try { n = await callSystem("site_care_fund", {}, 15000); } catch (e) { n = null; }
  if (!n || !n.on) { body.replaceChildren(line("We couldn't load that just now. Please try again, or text or call us at (905) 960-2142.")); return; }
  const card = bookEl("div", "about-card gc-box ao-box");
  card.append(bookEl("h4", "ao-group", "Care Within Reach"),
    line("Some families need a hand to keep their pet comfortable. Every month, we set aside time to help these pets."),
    fundBar(n));
  if (Number(n.waiting) > 0) card.append(line(n.waiting + (Number(n.waiting) === 1 ? " pet is" : " pets are") + " waiting for a place right now.", "ao-note"));
  const how = bookEl("div", "about-card gc-box ao-box");
  how.append(bookEl("h4", "ao-group", "How it works"));
  const list = bookEl("ul", "fund-list");
  ["Care Within Reach is for pets whose families can't fit regular grooming into their budget right now.",
   "Families apply or are referred. They pay a reduced amount and we cover the rest.",
   "We can only groom so many pets at once, so there is sometimes a wait for a place.",
   "Every pay it forward dollar goes toward these grooms and nothing else."].forEach(function (t) { list.append(bookEl("li", null, t)); });
  how.append(list);
  const give = bookEl("div", "about-card gc-box ao-box");
  give.append(bookEl("h4", "ao-group", "How to pay it forward"),
    line("Add any amount to a visit you have booked: open the visit on your Home page and choose Add to this visit. Or just tell us at the salon."));
  const share = bookEl("button", "skip", "SHARE THIS PAGE"); share.type = "button";
  share.addEventListener("click", async function () {
    const url = location.origin + location.pathname + "#screen-fund";
    try {
      if (navigator.share) await navigator.share({ title: "Pay it forward at Crzy4k9s & Cats 2", url: url });
      else { await navigator.clipboard.writeText(url); share.textContent = "LINK COPIED"; }
    } catch (e) { /* they closed the share sheet */ }
  });
  give.append(share);
  body.replaceChildren(card, how, give,
    line("This is new, and we're learning as we go. Please bear with us while we figure it out. Questions or ideas? Text or call us at (905) 960-2142.", "hint"),
    line(FUND_NOTE, "hint"));
}
// The box at the bottom of Add to this visit. `send` is that screen's own save-and-redraw helper.
async function payForwardBox(send) {
  let st = null;
  try { st = await callSystem("site_pay_forward_state", { p_code: LINK_CODE, p_ticket: addOns.ticket }, 15000); } catch (e) { st = null; }
  if (!st || !st.ok) return null;
  const line = function (text, cls) { return bookEl("p", cls || null, text); };
  const box = bookEl("div", "about-card gc-box ao-box");
  box.append(bookEl("h4", "ao-group", "Pay it forward"));
  const row = bookEl("div", "ao-row"), top = bookEl("div", "ao-top"), left = bookEl("div", "ao-left"), act = bookEl("div", "ao-act");
  left.append(bookEl("span", "ao-name", "Help cover a groom for a pet in need"));
  const about = bookEl("button", "ao-link", "How it works"); about.type = "button";
  about.addEventListener("click", function () { goTo("screen-fund"); });
  top.append(left, act); row.append(top); box.append(row);
  if (st.row) {
    act.append(bookEl("span", "ao-state", "✓ " + money(st.amount) + " added"));
    const rm = bookEl("button", "ao-link", "Remove"); rm.type = "button";
    rm.addEventListener("click", function () { send("site_add_on_remove", { row: st.row }, rm); });
    act.append(rm);
    row.append(line("Thank you.", "ao-note"), about);
    return box;
  }
  if (st.by_staff) { act.append(bookEl("span", "ao-state", "✓ On this visit")); row.append(about); return box; }
  const chips = bookEl("div", "chips fund-chips"), other = document.createElement("input");
  other.type = "number"; other.min = "1"; other.max = "500"; other.step = "1"; other.inputMode = "decimal"; other.placeholder = "Amount"; other.className = "fund-other"; other.hidden = true;
  other.setAttribute("aria-label", "Other amount in dollars");
  [["5", "$5"], ["10", "$10"], ["25", "$25"], ["other", "OTHER"]].forEach(function (o) {
    const lab = bookEl("label", "chip"), inp = document.createElement("input");
    inp.type = "radio"; inp.name = "pifAmount"; inp.value = o[0];
    inp.addEventListener("change", function () { other.hidden = o[0] !== "other"; go.hidden = false; if (o[0] === "other") other.focus(); });
    lab.append(inp, bookEl("span", null, o[1])); chips.append(lab);
  });
  const go = bookEl("button", "pill", "ADD TO THIS VISIT"); go.type = "button"; go.hidden = true;
  const msg = line("", "status");
  go.addEventListener("click", async function () {
    const pick = chips.querySelector("input:checked");
    const amount = pick ? (pick.value === "other" ? Number(other.value) : Number(pick.value)) : 0;
    if (!(amount >= 1 && amount <= 500)) { msg.textContent = "Please choose an amount from $1 to $500."; return; }
    go.disabled = true; msg.textContent = "";
    let x; try { x = await callSystem("site_pay_forward", { p: { code: LINK_CODE, ticket: addOns.ticket, amount: amount } }, 20000); } catch (e) { x = null; }
    if (x && x.ok) { refreshHomeLater = true; showAddOns(); return; }
    go.disabled = false;
    msg.textContent = x && x.error === "estimate" ? "Please answer the new estimate we sent you first. It's on your Home page."
      : "Sorry, that didn't go through. Please try again, or text or call us at (905) 960-2142.";
  });
  row.append(chips, other, go, msg, about, line("Plus HST. " + FUND_NOTE, "ao-note"));
  return box;
}
checkFundOn();

/* ---------------- Words from our clients (Jan 1, 2027) ---------------- */
// Hidden until the "client_words" setting is on. Good or bad, everything goes up the next morning, word for word.
// The word check, the one-per-visit rule and the waiting all live in the database, so nothing here can skip them.
const words = { on: false, page: null, edit: null, commentOn: null };
const WORDS_CALL = "text or call us at (905) 960-2142.";
const WORDS_ERROR = {
  insult: "Could you change one part? It looks like there's an insult in there. Tell us what happened, good or bad, and it goes up. Please leave out the name-calling.",
  private: "Is that a phone number or an email? Please take it out, so nobody's private details end up on the page.",
  stop: "We can't put that up. Please take out any threats or slurs. Good or bad, the rest is welcome.",
  empty: "Please write a few words first.",
  long: "That's a little too long for the page. Please shorten it.",
  honest: "Please tick the box to say this is your own honest experience.",
  again: "You've already written about your last visit. You can change it on this page.",
  gone: "That one isn't on the page any more.",
  busy: "That's a lot of changes for one day. Please try again tomorrow."
};
function wordsError(r) { return (r && WORDS_ERROR[r.error]) || "Sorry, that didn't go through. Please try again, or " + WORDS_CALL; }
function wordsDoors() { document.querySelectorAll("[data-words-door]").forEach(function (b) { b.hidden = !words.on; }); }
async function wordsCall(name, p) {
  try { return await callSystem(name, { p: Object.assign(LINK_CODE ? { code: LINK_CODE } : {}, p || {}) }, 20000); } catch (e) { return null; }
}
async function checkWordsOn() {
  const r = await wordsCall("site_words_ask");
  words.on = Boolean(r && r.on === true);
  wordsDoors();
  drawWordsAsk(words.on ? r : null);
  if (words.on && location.hash === "#screen-words") showScreen("screen-words");
}
// Home, after a visit: one gentle ask, for everyone, a few times a year at most (the database keeps count).
function drawWordsAsk(r) {
  const box = document.getElementById("dash-words");
  box.hidden = true; box.replaceChildren();
  if (!r || (!r.ask && !r.note)) return;
  const go = bookEl("button", "skip"); go.type = "button";
  go.addEventListener("click", function () { goTo("screen-words"); });
  if (r.note) {
    go.textContent = "HAVE A LOOK";
    box.append(bookEl("p", "dash-title", "About what you wrote"),
      bookEl("p", "text-block", r.note === "asked" ? "We have a question about one of the facts." : "We had to take something down. Here's why."), go);
  } else {
    go.textContent = "ADD YOUR WORDS";
    const no = bookEl("button", "ao-link", "Not now"); no.type = "button";
    no.addEventListener("click", function () { box.hidden = true; wordsCall("site_words_ask", { no: true }); });
    const row = bookEl("div", "words-row"); row.append(go, no);
    box.append(bookEl("p", "dash-title", "How did " + (r.ask.pets.length ? petWords(r.ask.pets) + "'s" : "your") + " visit go?"),
      bookEl("p", "text-block", "Tell us what went well and what could be better."), row);
  }
  box.hidden = false;
}
function wordsTick(text, on) {
  const lab = bookEl("label", "words-tick"), box = document.createElement("input");
  box.type = "checkbox"; box.checked = Boolean(on);
  lab.append(box, bookEl("span", null, text));
  return { el: lab, box: box };
}
function wordsArea(label, value, max) {
  const lab = bookEl("label", "words-field"), area = document.createElement("textarea");
  area.rows = 3; area.maxLength = max; area.value = value || "";
  lab.append(bookEl("span", null, label), area);
  return { el: lab, area: area };
}
// One form for a visit (mine = null for a new one) and one for a comment (parent = whose words it sits under).
function wordsForm(mine, parent) {
  const me = words.page.me, card = bookEl("form", "about-card gc-box words-form"), isComment = Boolean(parent);
  card.noValidate = true;
  const line = function (t) { return bookEl("p", "ao-note", t); };
  let a, b, honest, names;
  if (isComment) {
    a = wordsArea("Your comment", mine && mine.body, 600);
    names = wordsTick("Show my first name (" + me.first + "). Leave this empty and it says \"A client\". The salon always knows who wrote it.", mine && mine.names);
    card.append(a.el, names.el);
  } else {
    const pets = (mine ? mine.pets : me.visit.pets) || [];
    a = wordsArea("What went well?", mine && mine.well, 1500);
    b = wordsArea("What could be better?", mine && mine.better, 1500);
    honest = wordsTick("This is my own honest experience.", false);
    names = wordsTick("Show our first names (" + [me.first].concat(pets).join(" and ") + "). Leave this empty and it says \"A client\". The salon always knows who wrote it.", mine && mine.names);
    card.append(bookEl("h3", "gc-box-title", "How did " + (pets.length ? petWords(pets) + "'s" : "your") + " visit go?"), line("Fill in one or both."), a.el, b.el, honest.el, names.el);
  }
  const msg = bookEl("p", "words-msg"); msg.setAttribute("role", "alert");
  const go = bookEl("button", "pill", mine ? "SAVE MY CHANGE" : isComment ? "ADD MY COMMENT" : "ADD MY WORDS"), no = bookEl("button", "ao-link", "Never mind"); no.type = "button";
  no.addEventListener("click", function () { words.edit = null; words.commentOn = null; drawWords(); });
  card.append(line(mine ? "Your change goes up tomorrow morning, and the old words come down until then." : "It goes up tomorrow morning, so you have time to change it. Same wait for everyone."), msg, go);
  if (mine || isComment) card.append(no);
  card.addEventListener("submit", async function (e) {
    e.preventDefault(); go.disabled = true; msg.textContent = "";
    const r = await wordsCall("site_words_save", isComment ? { parent: parent, body: a.area.value, names: names.box.checked }
      : { id: mine ? mine.id : null, well: a.area.value, better: b.area.value, honest: honest.box.checked, names: names.box.checked });
    go.disabled = false;
    if (!r || !r.ok) { msg.textContent = wordsError(r); return; }
    words.edit = null; words.commentOn = null;
    document.getElementById("dash-words").hidden = true;
    await showWords(r.state === "held" ? "Thank you. We'll read this one first, then it goes up." : "Thank you. You can change it or take it down any time.");
  });
  return card;
}
function wordsReply(r) {
  const box = bookEl("div", "words-reply" + (r.by === "Ellice" ? " by-ellice" : ""));
  box.append(bookEl("b", null, r.by + " replied"), bookEl("p", null, r.text));
  return box;
}
function wordsText(w, into) {
  if (w.well) into.append(bookEl("p", "words-q", "What went well"), bookEl("p", "words-a", w.well));
  if (w.better) into.append(bookEl("p", "words-q", "What could be better"), bookEl("p", "words-a", w.better));
  if (w.body) into.append(bookEl("p", "words-a", w.body));
}
// My own words that aren't on the page yet (or were taken off), and the buttons to change or remove them.
function wordsMineButtons(m) {
  const row = bookEl("div", "words-row");
  const ed = bookEl("button", "ao-link", "Change"), rm = bookEl("button", "ao-link", "Take it down"); ed.type = rm.type = "button";
  ed.addEventListener("click", function () { words.edit = m.id; words.commentOn = null; drawWords(); });
  let sure = false;
  rm.addEventListener("click", async function () {
    if (!sure) { sure = true; rm.textContent = "Yes, take it down"; return; }
    rm.disabled = true;
    const r = await wordsCall("site_words_act", { id: m.id, act: "remove" });
    if (r && r.ok) showWords("It's down."); else { rm.disabled = false; rm.textContent = "Didn't work. Try again"; }
  });
  row.append(ed, rm);
  return row;
}
function wordsMineCard(m) {
  if (words.edit === m.id) return wordsForm(m, m.parent);
  const card = bookEl("div", "about-card gc-box"), line = function (t) { return bookEl("p", null, t); };
  card.append(bookEl("h3", "gc-box-title", m.parent ? "Your comment" : "Your words"));
  wordsText(m, card);
  if (m.state === "waiting") card.append(bookEl("p", "ao-note", "Goes up in the morning."), wordsMineButtons(m));
  else if (m.state === "held") card.append(bookEl("p", "ao-note", "We're reading this one before it goes up."), wordsMineButtons(m));
  else if (m.state === "hidden") {
    const why = { threats: "it has a threat or a slur in it", private: "it has someone's private details in it", spam: "it reads as advertising", fake: "we couldn't match it to a real visit", untrue: "one of the facts doesn't match our record" }[m.reason];
    card.append(line("We took this down because " + why + ". Being unhappy with us is never the reason. Think we got it wrong? Please " + WORDS_CALL));
  } else if (m.state === "asked") {
    const until = new Intl.DateTimeFormat("en-CA", { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" }).format(new Date(m.by + "T12:00:00Z"));
    card.append(line("We think one of the facts is different, so this is off the page for now. Our record shows:"), bookEl("p", "words-a words-record", m.record));
    if (m.said) card.append(line("You told us: " + m.said), bookEl("p", "ao-note", "Thank you. We'll look at it and get back to you."));
    else {
      const f = wordsArea("Or tell us what you remember", "", 600), msg = bookEl("p", "words-msg"), send = bookEl("button", "skip", "SEND"); send.type = "button";
      send.addEventListener("click", async function () {
        send.disabled = true;
        const r = await wordsCall("site_words_act", { id: m.id, act: "explain", text: f.area.value });
        if (r && r.ok) showWords(); else { send.disabled = false; msg.textContent = wordsError(r); }
      });
      card.append(line("Please change it, or tell us what you remember, by " + until + ". Your opinion is yours to keep."), wordsMineButtons(m), f.el, msg, send);
    }
  }
  return card;
}
function wordsCard(w) {
  const me = words.page.me, mineOf = function (id, parent) { return ((me && me.mine) || []).find(function (m) { return id ? m.id === id : m.parent === parent; }); };
  const own = w.mine && mineOf(w.id);
  if (own && words.edit === own.id) return wordsForm(own, null);
  const card = bookEl("article", "about-card gc-box words-card");
  const head = bookEl("p", "words-who"); head.append(bookEl("b", null, w.name || "A client"), bookEl("span", null, w.month + (w.edited ? " · changed" : "")));
  card.append(head);
  wordsText(w, card);
  if (own) card.append(wordsMineButtons(own));
  if (w.reply) card.append(wordsReply(w.reply));
  const myComment = mineOf(null, w.id);
  w.comments.forEach(function (k) {
    if (k.mine && myComment && words.edit === myComment.id) return;   // the form below replaces it
    const c = bookEl("div", "words-comment");
    const h = bookEl("p", "words-who"); h.append(bookEl("b", null, k.name || "A client"), bookEl("span", null, k.edited ? "changed" : ""));
    c.append(h, bookEl("p", "words-a", k.text));
    if (k.mine && myComment) c.append(wordsMineButtons(myComment));
    if (k.reply) c.append(wordsReply(k.reply));
    card.append(c);
  });
  if (myComment && words.edit === myComment.id) card.append(wordsForm(myComment, w.id));
  else if (words.commentOn === w.id) card.append(wordsForm(null, w.id));
  else if (me && me.can && !myComment) {
    const add = bookEl("button", "ao-link", "Add a comment"); add.type = "button";
    add.addEventListener("click", function () { words.commentOn = w.id; words.edit = null; drawWords(); });
    card.append(add);
  }
  return card;
}
// Our Google reviews: a plain link to our listing. Never load them here: Google can charge for that, and Ellice said no (Jan 1, 2027).
const GOOGLE_LISTING = "https://www.google.com/maps/search/?api=1&query=Crzy4k9s+%26+Cats+2&query_place_id=ChIJ4VtNEWDOKogRfZljbh1IBqQ";
function drawWords(note) {
  const body = document.getElementById("words-body"), pg = words.page, me = pg.me, parts = [];
  const line = function (t, cls) { return bookEl("p", cls || null, t); };
  parts.push(line("Every comment is from a client after a real visit, posted the way they wrote it."));
  if (note) { const n = line(note, "words-note"); n.setAttribute("role", "status"); parts.push(n); }
  if (me && me.visit) parts.push(wordsForm(null, null));
  else if (!me) {
    const b = bookEl("button", "skip", "SIGN IN TO ADD YOURS"); b.type = "button"; b.addEventListener("click", function () { goTo("screen-code-login"); }); parts.push(b);
  } else if (!me.can) parts.push(line("You can add yours here after a visit. To tell us something now, " + WORDS_CALL, "hint"));
  const shown = {};
  pg.words.forEach(function (w) { shown[w.id] = true; });
  // Anything of mine that isn't up where I can see it.
  ((me && me.mine) || []).filter(function (m) { return m.state !== "up"; }).forEach(function (m) { parts.push(wordsMineCard(m)); });
  if (!pg.words.length) parts.push(line("Nothing here yet. The first words go up soon."));
  pg.words.forEach(function (w) { parts.push(wordsCard(w)); });
  if (pg.more) {
    const more = bookEl("button", "skip", "SHOW MORE"); more.type = "button";
    more.addEventListener("click", async function () {
      more.disabled = true;
      const last = pg.words[pg.words.length - 1], r = await wordsCall("site_words", { before: last.at, beforeId: last.id });
      if (!r || !r.on) { more.disabled = false; return; }
      pg.words = pg.words.concat(r.words); pg.more = r.more; drawWords();
    });
    parts.push(more);
  }
  const g = bookEl("div", "about-card gc-box"), a = bookEl("a", "skip words-google", "REVIEW US ON GOOGLE");
  a.href = /^https:\/\//.test(pg.google || "") ? pg.google : "https://www.google.com/maps/search/?api=1&query=" + encodeURIComponent("Crzy4k9s & Cats 2 45 Grist Mill Rd Holland Landing ON");
  a.target = "_blank"; a.rel = "noopener";
  const see = bookEl("a", "ao-link words-see", "Read our Google reviews"); see.href = GOOGLE_LISTING; see.target = "_blank"; see.rel = "noopener";
  g.append(line("Want to share it on Google too? It helps other families find us."), a, see);
  const rules = bookEl("div", "about-card gc-box"), list = bookEl("ul", "fund-list");
  ["Tell us what happened with you and your pet. Good or critical, it goes up.", "Please leave out insults, other people's names and private details.",
   "If we think a fact is wrong, we'll tell you what our record shows and ask you to fix it."].forEach(function (t) { list.append(bookEl("li", null, t)); });
  rules.append(bookEl("h3", "gc-box-title", "Comment rules"), list);
  parts.push(g, rules, line("Rather talk to us? Call or text (905) 960-2142.", "hint"));
  body.replaceChildren(...parts);
}
async function showWords(note) {
  const body = document.getElementById("words-body");
  if (!words.page) body.replaceChildren(bookEl("p", "status", "One moment…"));
  const r = await wordsCall("site_words");
  if (!r || !r.on) { body.replaceChildren(bookEl("p", null, "We couldn't load that just now. Please try again, or " + WORDS_CALL)); return; }
  words.page = r;
  drawWords(typeof note === "string" ? note : "");
}
checkWordsOn();

/* ---------------- Take-home shop: order for pickup (SH-27 step 3, Dec 18) ---------------- */
// Hidden until the "product_orders" setting is on (site_shop_on). An order is an ask: no money is taken here.
// Staff get it ready and ring it up at pickup with the usual Sell a product step.
const shop = { on: false, qty: {} };
async function checkShopOn() {
  let on = false;
  try { on = (await callSystem("site_shop_on", {}, 15000)) === true; } catch (e) { on = false; }
  shop.on = on;
  document.querySelectorAll("[data-shop-door]").forEach(function (b) { b.hidden = !on; });
}
async function showShop() {
  const body = document.getElementById("shop-body");
  const line = function (text, cls) { return bookEl("p", cls || null, text); };
  const plain = function (name) { return name.replace(" (take home)", ""); };
  const withHst = function (n) { return money(Math.round(Number(n) * 113) / 100); };
  body.replaceChildren(line("One moment…", "status"));
  let r;
  try { r = await callSystem("site_shop", { p_code: LINK_CODE }, 20000); } catch (e) { r = null; }
  if (!r || !r.ok) { body.replaceChildren(line("We couldn't load that just now. Please try again, or text or call us at (905) 960-2142.")); return; }
  const parts = [];
  const open = (r.orders || []).filter(function (o) { return o.status === "asked" || o.status === "ready"; });
  open.forEach(function (o) {
    const box = bookEl("div", "about-card gc-box ao-box");
    box.append(bookEl("h4", "ao-group", o.status === "ready" ? "Ready for pickup" : "Your order"));
    box.append(line(o.items.map(function (i) { return i.qty + " × " + plain(i.name); }).join(", ")));
    box.append(line(withHst(o.subtotal) + " with HST. " + (o.status === "ready"
      ? (o.pay === "etransfer" ? "e-Transfer to crzy4k9s@gmail.com, or pay when you pick up." : "Pay when you pick up.")
      : "We're getting it ready. We'll show it here when it is."), "ao-note"));
    if (o.staff_note) box.append(line(o.staff_note, "ao-note"));
    if (o.status === "asked") {
      const x = bookEl("button", "ao-link", "Cancel this order"); x.type = "button";
      x.addEventListener("click", async function () {
        x.disabled = true;
        let c; try { c = await callSystem("site_shop_cancel", { p: { code: LINK_CODE, order: o.id } }, 20000); } catch (e) { c = null; }
        if (c && c.ok) { showShop(); return; }
        x.disabled = false; x.after(line("Sorry, that didn't go through. Text or call us at (905) 960-2142.", "ao-note"));
      });
      box.append(x);
    }
    parts.push(box);
  });
  const box = bookEl("div", "about-card gc-box ao-box");
  box.append(bookEl("h4", "ao-group", "Take-home products"));
  const total = line("", "shop-total"), go = bookEl("button", "pill", "ORDER FOR PICKUP"); go.type = "button";
  const refresh = function () {
    let sum = 0, n = 0;
    (r.items || []).forEach(function (it) { const q = shop.qty[it.service] || 0; sum += q * Number(it.price); n += q; });
    total.textContent = n ? money(sum) + " plus HST" : "";
    go.disabled = !n;
  };
  if (!(r.items || []).length) box.append(line("Nothing to order right now."));
  (r.items || []).forEach(function (it) {
    const row = bookEl("div", "ao-row"), top = bookEl("div", "ao-top"), left = bookEl("div", "ao-left"), step = bookEl("div", "shop-step");
    left.append(bookEl("span", "ao-name", plain(it.name)), bookEl("span", "ao-price", money(it.price)));
    const minus = bookEl("button", "shop-btn", "−"), count = bookEl("span", "shop-count", String(shop.qty[it.service] || 0)), plus = bookEl("button", "shop-btn", "+");
    minus.type = "button"; plus.type = "button";
    minus.setAttribute("aria-label", "One fewer " + plain(it.name)); plus.setAttribute("aria-label", "One more " + plain(it.name));
    const set = function (d) { const q = Math.max(0, Math.min(20, (shop.qty[it.service] || 0) + d)); shop.qty[it.service] = q; count.textContent = String(q); refresh(); };
    minus.addEventListener("click", function () { set(-1); }); plus.addEventListener("click", function () { set(1); });
    step.append(minus, count, plus);
    top.append(left, step); row.append(top);
    const go = postLink(SERVICE_POST[it.name]);
    if (SERVICE_ABOUT[it.name] || go) {
      const more = bookEl("details", "ao-more");
      more.append(bookEl("summary", null, "What is it?"));
      if (SERVICE_ABOUT[it.name]) more.append(line(SERVICE_ABOUT[it.name], "ao-note"));
      if (go) more.append(go);
      row.append(more);
    }
    box.append(row);
  });
  if ((r.items || []).length) {
    const pay = bookEl("div", "chips shop-pay");
    [["pickup", "PAY AT PICKUP"], ["etransfer", "E-TRANSFER"]].forEach(function (o, i) {
      const lab = bookEl("label", "chip"), inp = document.createElement("input");
      inp.type = "radio"; inp.name = "shopPay"; inp.value = o[0]; inp.checked = i === 0;
      lab.append(inp, bookEl("span", null, o[1])); pay.append(lab);
    });
    const msg = line("", "status");
    go.addEventListener("click", async function () {
      const items = (r.items || []).filter(function (it) { return shop.qty[it.service] > 0; }).map(function (it) { return { service: it.service, qty: shop.qty[it.service] }; });
      if (!items.length) return;
      go.disabled = true; msg.textContent = "";
      let x; try { x = await callSystem("site_shop_order", { p: { code: LINK_CODE, items: items, pay: pay.querySelector("input:checked").value } }, 20000); } catch (e) { x = null; }
      if (x && x.ok) { shop.qty = {}; showShop(); return; }
      go.disabled = false;
      msg.textContent = x && x.error === "too_many" ? "You already have three orders open. Text or call us at (905) 960-2142 to change one."
        : "Sorry, that didn't go through. Please try again, or text or call us at (905) 960-2142.";
    });
    box.append(total, pay, go, msg);
    refresh();
  }
  parts.push(box);
  parts.push(line("Looking for something else? Text or call us at (905) 960-2142 and we'll tell you what suits your pet's coat.", "hint"));
  body.replaceChildren(...parts);
}
checkShopOn();

/* ---------------- Gift cards online (SH-27 step 1, Dec 18) ---------------- */
// Everything here is hidden until the "gift_cards_online" setting is on (site_gift_cards_on).
// Asking makes a REQUEST. Staff confirm the payment; only then is there a card, shown on the private link (?g=...).
// A link already given out keeps working even if buying online is switched off again.
const GIFT_TOKEN = (new URLSearchParams(location.search).get("g") || "").trim().toLowerCase();
const GIFT_KEY = "crzy4k9s-gift-link";
const GIFT_EMAIL = "crzy4k9s@gmail.com";
const GIFT_COVERS = ["Nail Trim, single", "Haircut Coat, up to 20 lb", "Short Haired Feline Full Service", "Spa Upgrade"];
const giftCards = { on: false, token: GIFT_TOKEN };
function giftRemembered() { try { return localStorage.getItem(GIFT_KEY) || ""; } catch (e) { return ""; } }
function giftLink(token) { return location.origin + location.pathname + "?g=" + token + "#screen-giftcard"; }
function giftDollars(n) { return "$" + Number(n).toFixed(2); }

async function checkGiftCardsOn() {
  let on = false;
  try { on = (await callSystem("site_gift_cards_on", {}, 15000)) === true; } catch (e) { on = false; }
  giftCards.on = on;
  document.querySelectorAll("[data-gift-door]").forEach(function (b) { b.hidden = !on; });
  if (on && location.hash === "#screen-giftcards") showScreen("screen-giftcards");
}

function showGiftCards() {
  const mine = document.getElementById("gc-mine"), saved = giftCards.token || giftRemembered();
  mine.hidden = !saved;
  if (saved) mine.href = giftLink(saved);
  const box = document.getElementById("gc-covers");
  loadPriceList().then(function () {
    const rows = GIFT_COVERS.map(menuItem).filter(Boolean);
    if (!rows.length) { box.hidden = true; return; }
    box.replaceChildren(bookEl("p", "gc-covers-title", "What a gift card can go toward"));
    rows.forEach(function (s) {
      const r = bookEl("div", "gc-row");
      r.append(bookEl("span", null, s.name), bookEl("strong", null, "starting at " + money(s.price)));
      box.append(r);
    });
    box.append(bookEl("p", "hint", "Plus HST. Estimates are subject to change based on condition. A gift card is a dollar amount and works on any service or take-home item."));
    box.hidden = false;
  });
}

(function () {
  const form = document.getElementById("gc-form");
  if (!form) return;
  const other = document.getElementById("gc-other"), otherBox = document.getElementById("gc-other-box");
  const status = document.getElementById("gc-status");
  const say = function (text) { status.textContent = text || ""; status.hidden = !text; };
  form.addEventListener("change", function () {
    const amount = (form.querySelector("input[name=gcAmount]:checked") || {}).value;
    otherBox.hidden = amount !== "other"; other.required = amount === "other";
    const physical = (form.querySelector("input[name=gcDelivery]:checked") || {}).value === "physical";
    const salon = (form.querySelector("input[name=gcPay]:checked") || {}).value === "salon";
    document.getElementById("gc-delivery-hint").textContent = physical ? "Pick it up at the salon, ready to give." : "A private link to a card you can print or send on.";
    document.getElementById("gc-pay-hint").textContent = salon ? "Debit, Visa, Mastercard or cash at the salon." : "Your card is ready once we see the payment.";
  });
  form.addEventListener("submit", async function (event) {
    event.preventDefault();
    if (document.getElementById("gc-website").value) return;   // spam trap
    const picked = form.querySelector("input[name=gcAmount]:checked").value;
    const amount = Math.round(Number(picked === "other" ? other.value : picked) * 100) / 100;
    if (!(amount >= 1 && amount <= 5000)) { say("Please choose an amount between $1 and $5,000."); return; }
    const button = form.querySelector("button[type=submit]");
    button.disabled = true; say("Sending…");
    let r;
    try {
      r = await callSystem("site_gift_card_request", { p: { amount: amount, from: document.getElementById("gc-from").value,
        for: document.getElementById("gc-for").value, note: document.getElementById("gc-note").value,
        phone: document.getElementById("gc-phone").value, delivery: form.querySelector("input[name=gcDelivery]:checked").value,
        pay: form.querySelector("input[name=gcPay]:checked").value, code: LINK_CODE || "" } }, 20000);
    } catch (e) { r = { ok: false }; }
    button.disabled = false;
    if (!r || !r.ok) {
      const why = { off: "Gift cards aren't available online right now. Please text or call us at (905) 960-2142.",
        amount: "Please choose an amount between $1 and $5,000.", from: "Please tell us who the card is from.",
        phone: PHONE_MESSAGE, busy: "We couldn't take that just now. Please text or call us at (905) 960-2142." };
      say(why[r && r.why] || "Sorry, that didn't send. Please try again, or call us at (905) 960-2142.");
      return;
    }
    try { localStorage.setItem(GIFT_KEY, r.token); } catch (e) { /* the link on the next screen still works */ }
    form.reset(); otherBox.hidden = true; say("");
    location.assign(location.pathname + "?g=" + r.token + (LINK_CODE ? "&c=" + encodeURIComponent(LINK_CODE) : "") + "#screen-giftcard");
  });
})();

async function showGiftCard() {
  const body = document.getElementById("gcv-body"), title = document.getElementById("gcv-title");
  const token = giftCards.token || giftRemembered();
  const line = function (text, cls) { return bookEl("p", cls || null, text); };
  const row = function (label, value) { const r = bookEl("div", "gc-row"); r.append(bookEl("span", null, label), bookEl("strong", null, value)); return r; };
  const copyButton = function () {
    const b = bookEl("button", "welcome-link-btn", "COPY LINK"); b.type = "button";
    b.addEventListener("click", async function () {
      try { await navigator.clipboard.writeText(giftLink(token)); b.textContent = "COPIED"; } catch (e) { b.textContent = "PRESS AND HOLD THE ADDRESS BAR TO COPY"; }
    });
    return b;
  };
  title.textContent = "Your gift card";
  if (!/^[0-9a-f]{64}$/.test(token)) { body.replaceChildren(line("Open the link we gave you when you asked for your gift card. Can't find it? Text or call us at (905) 960-2142.")); return; }
  body.replaceChildren(line("One moment…", "status"));
  let g;
  try { g = await callSystem("site_gift_card", { p_token: token }, 20000); } catch (e) { g = null; }
  if (!g) { body.replaceChildren(line("We couldn't load that just now. Please try again in a moment.")); return; }
  if (!g.ok) { body.replaceChildren(line("We couldn't find that gift card. Check the link, or text or call us at (905) 960-2142.")); return; }

  if (g.status === "cancelled") {
    title.textContent = "Gift card request";
    body.replaceChildren(line("This request was cancelled, and no payment is needed. If that's a surprise, text or call us at (905) 960-2142."));
    return;
  }
  if (g.status === "waiting") {
    title.textContent = giftDollars(g.amount) + " gift card";
    const pay = bookEl("div", "about-card gc-box");
    if (g.pay === "etransfer") {
      pay.append(bookEl("h3", "gc-box-title", "Send your e-Transfer"), row("Amount", giftDollars(g.amount)), row("To", GIFT_EMAIL), row("Message", g.ref),
        line("Please put " + g.ref + " in the message so we can match your payment. There is no HST on a gift card.", "hint"));
    } else {
      pay.append(bookEl("h3", "gc-box-title", "Pay at the salon"), row("Amount", giftDollars(g.amount)), row("Your reference", g.ref),
        line("Debit, Visa, Mastercard or cash. Tell us your reference when you come in. There is no HST on a gift card.", "hint"),
        line("45 Grist Mill Rd, Unit 11 (Grist Mill Plaza), Holland Landing, ON. We're open by appointment, so please text or call (905) 960-2142 before you come.", "hint"));
    }
    const again = bookEl("button", "pill", "CHECK AGAIN"); again.type = "button"; again.addEventListener("click", showGiftCard);
    body.replaceChildren(pay,
      line("This page is your gift card's private link. Keep it: your card appears here once we've confirmed your payment. We check each payment ourselves, so it can take a little while."),
      again, copyButton());
    return;
  }

  // Paid: the card itself.
  title.textContent = "Your gift card is ready";
  const card = bookEl("div", "gc-card");
  const top = bookEl("div", "gc-card-top"), names = bookEl("div", "gc-card-biz");
  const logo = document.createElement("img"); logo.src = "images/logo-web.webp"; logo.alt = "Crzy4k9s & Cats 2 Dog & Cat Grooming"; logo.className = "gc-card-logo";
  names.append(logo, bookEl("span", null, "GIFT CARD"));
  top.append(names, bookEl("span", "gc-card-amount", money(g.amount)));
  const who = bookEl("div", "gc-card-who");
  if (g.for) who.append(line("For: " + g.for));
  who.append(line("From: " + g.from));
  if (g.note) who.append(line(g.note, "gc-card-note"));
  const code = bookEl("div", "gc-card-code");
  code.append(bookEl("span", null, "CARD CODE"), bookEl("strong", null, g.code));
  card.append(top, bookEl("div", "gc-card-rule"), who, code,
    line("Dog and cat grooming with Shauntra and Ellice. 45 Grist Mill Rd, Unit 11 (Grist Mill Plaza), Holland Landing, ON. Call or text (905) 960-2142.", "gc-card-small"),
    line("For any service or take-home item. No expiry date, no fees. Not exchangeable for cash.", "gc-card-small"));
  const print = bookEl("button", "pill", "PRINT"); print.type = "button";
  print.addEventListener("click", function () {
    document.body.classList.add("gc-print");
    window.print();
    setTimeout(function () { document.body.classList.remove("gc-print"); }, 500);
  });
  const know = bookEl("div", "about-card gc-box");
  know.append(bookEl("h3", "gc-box-title", "Good to know"),
    line("Use it on any service or take-home item. Give us the code when you pay."),
    line("It can be used over several visits until it's used up. HST is added to services and items when the card is used."),
    line("No expiry date and no fees. Not exchangeable for cash. If the card is lost, we can replace it when we can find its code."));
  const parts = [];
  if (Number(g.balance) !== Number(g.amount)) parts.push(line(giftDollars(g.balance) + " left on this card.", "status"));
  if (g.delivery === "physical") parts.push(line("Your physical card is waiting at the salon. Please text or call (905) 960-2142 before you come to pick it up."));
  body.replaceChildren(...parts, card, print, copyButton(), know);
}

// ---------- Care Within Reach: apply for a pet (SH-18 step 3, Dec 19) ----------
// Hidden until staff switch applications on (site_care answers on). An application waits for staff: nothing is booked here.
// The program form's text comes from the database, so the page and the signed version always match.
const careProgram = { on: false, info: null };
const CARE_TICKS = [["matting", "Matted or tangled coat"], ["nails", "Long nails"], ["bath", "Needs a bath"], ["skin", "Skin trouble"],
  ["eyes", "Fur over the eyes"], ["senior", "Senior, or hard to handle at home"], ["other", "Something else"]];
async function checkCareOn() {
  let r = null;
  try { r = await callSystem("site_care", { p_code: LINK_CODE || null }, 15000); } catch (e) { r = null; }
  careProgram.on = !!(r && r.on); careProgram.info = r;
  document.querySelectorAll("[data-care-door]").forEach(function (b) { b.hidden = !careProgram.on; });
  if (careProgram.on && location.hash === "#screen-care") showScreen("screen-care");
}
function careGo(label, screen, cls) {
  const b = bookEl("button", cls || "welcome-link-btn", label); b.type = "button";
  b.addEventListener("click", function () { showScreen(screen); });
  return b;
}
function careCheck(label, name, value) {
  const l = bookEl("label", "care-check"); const i = document.createElement("input");
  i.type = "checkbox"; i.name = name; if (value) i.value = value;
  l.append(i, bookEl("span", null, label));
  return l;
}
async function showCare() {
  const body = document.getElementById("care-body");
  body.replaceChildren(bookEl("p", "hint", "Loading…"));
  let d = null;
  try { d = await callSystem("site_care", { p_code: LINK_CODE || null }, 20000); } catch (e) { d = null; }
  if (!d || !d.on) { body.replaceChildren(bookEl("p", "text-block", "This page isn't open right now. Please text or call us at (905) 960-2142.")); return; }
  const form = d.form || {}, parts = [];
  parts.push(bookEl("p", "text-block", form.intro || ""));
  if (d.paused) {
    parts.push(bookEl("p", "text-block", "Our list is full right now, so we aren't taking new applications. Please check back, and thank you for understanding."));
    body.replaceChildren(...parts); return;
  }
  parts.push(bookEl("p", "text-block", "We never ask about your income and you never need to explain. We look at what your pet needs, and the pets who need care most are seen first."));
  if (!d.known) {
    parts.push(bookEl("p", "book-label", "Who can apply"),
      bookEl("p", "text-block", "Care Within Reach is for pets who aren't on a regular paid grooming schedule with us. New families and families we've seen before are both welcome."),
      bookEl("p", "book-label", "How to apply"),
      bookEl("p", "text-block", "We need your pet on file first, so we know who the application is for. Then come back to this page to apply."),
      careGo("I'VE BEEN HERE BEFORE: SIGN IN", "screen-returning", "pill"),
      careGo("I'M NEW: ADD MY PET FIRST", "screen-pet-type"));
    body.replaceChildren(...parts); return;
  }
  const open = (d.pets || []).filter(function (p) { return !p.status; }), taken = (d.pets || []).filter(function (p) { return p.status; });
  taken.forEach(function (p) {
    parts.push(bookEl("p", "text-block", p.status === "applied" ? "We have " + p.name + "'s application. We'll text you once we've looked at it."
      : p.name + " is already part of Care Within Reach."));
  });
  if (!open.length) {
    if (!taken.length) parts.push(bookEl("p", "text-block", "Add your pet to your page first, then come back here."));
    body.replaceChildren(...parts); return;
  }
  const f = document.createElement("form"); f.className = "form";
  const status = bookEl("p", "status"); status.hidden = true; status.setAttribute("role", "status");
  const say = function (t) { status.textContent = t || ""; status.hidden = !t; };

  const petSet = document.createElement("fieldset"); petSet.append(bookEl("legend", null, "Which pet?"));
  const petChips = bookEl("div", "chips");
  open.forEach(function (p, i) {
    const l = bookEl("label", "chip"), r = document.createElement("input");
    r.type = "radio"; r.name = "carePet"; r.value = p.id; r.required = true; r.checked = open.length === 1 && i === 0;
    l.append(r, bookEl("span", null, p.name.toUpperCase())); petChips.append(l);
  });
  petSet.append(petChips);

  const needSet = document.createElement("fieldset"); needSet.append(bookEl("legend", null, "What does your pet need help with?"));
  CARE_TICKS.forEach(function (t) { needSet.append(careCheck(t[1], "careNeed", t[0])); });
  const note = document.createElement("textarea"); note.rows = 3; note.maxLength = 1000; note.className = "book-textarea";
  note.placeholder = "Anything you'd like us to know about your pet (optional)";

  const photoBox = bookEl("div", "care-box");
  photoBox.append(bookEl("p", "book-label", "Photos of your pet"),
    bookEl("p", "hint", "Up to 3 photos: the coat up close, the paws and nails, and your whole pet. Photos show us what your pet needs. They are how we decide who is seen first."));
  if (!uploadsInfo) await loadUploads();
  const signedIn = !!(uploadsInfo && uploadsInfo.signedIn);
  let files = null;
  if (signedIn) { files = fileInput("image/*"); photoBox.append(files); }
  else photoBox.append(bookEl("p", "hint", "To add photos here, sign in with your email first. You can also send your application now and text photos to (905) 960-2142."),
    careGo("SIGN IN WITH MY EMAIL", "screen-code-login"));

  const paySet = document.createElement("fieldset"); paySet.append(bookEl("legend", null, "What you would pay for a visit, plus HST"));
  const payChips = bookEl("div", "chips");
  const drawPay = function () {
    const p = open.find(function (x) { return x.id === (f.querySelector("input[name=carePet]:checked") || {}).value; });
    const picks = (d.picks || {}), big = p && p.species !== "cat" && Number(p.weight_lbs || 0) > 30;
    payChips.replaceChildren(...((big ? picks.large : picks.small) || [0, 25, 50]).map(function (v) {
      const l = bookEl("label", "chip"), r = document.createElement("input");
      r.type = "radio"; r.name = "carePick"; r.value = v; r.required = true;
      l.append(r, bookEl("span", null, "$" + v)); return l;
    }));
  };
  paySet.append(payChips, bookEl("p", "hint", "Choose what fits your household. Every pet gets the same care whatever you choose, and you can change it later."));

  const refLabel = bookEl("label", null, "Referred by a vet clinic or rescue? (optional)"); refLabel.htmlFor = "care-ref";
  const ref = document.createElement("input"); ref.id = "care-ref"; ref.type = "text"; ref.maxLength = 120;
  ref.value = sendingClinic();   // from the clinic's QR code; they see it and can change it

  const formBox = bookEl("div", "care-box");
  formBox.append(bookEl("p", "book-label", "The program form"), bookEl("p", "hint", "Please read this before you sign."));
  (form.points || []).forEach(function (pt, i) {
    const row = bookEl("p", "care-point"); row.append(bookEl("strong", null, (i + 1) + ". " + pt[0] + ". "), document.createTextNode(pt[1]));
    formBox.append(row);
  });
  // Monthly Care Within Reach is its own section: explained separately, and only for people who opt in.
  const monthlyBox = bookEl("div", "care-box"), mo = form.monthly;
  if (mo) monthlyBox.append(bookEl("p", "book-label", mo.title), bookEl("p", "care-point", mo.text), careCheck(mo.tick, "careMonthly"));
  else monthlyBox.hidden = true;
  const honour = careCheck("Regular grooming is out of reach for my household right now.", "careHonour");
  const agree = careCheck("I have read and agree to the Care Within Reach form above.", "careAgree");
  const signLabel = bookEl("label", null, "Type your full name to sign"); signLabel.htmlFor = "care-sign";
  const sign = document.createElement("input"); sign.id = "care-sign"; sign.type = "text"; sign.maxLength = 120; sign.required = true; sign.autocomplete = "name";
  const trap = bookEl("div", "trap"); trap.setAttribute("aria-hidden", "true");
  const web = document.createElement("input"); web.type = "text"; web.tabIndex = -1; web.autocomplete = "off"; trap.append(web);
  const send = bookEl("button", "pill", "SEND MY APPLICATION"); send.type = "submit";
  f.append(petSet, needSet, note, photoBox, paySet, refLabel, ref, formBox, monthlyBox, honour, agree, signLabel, sign, trap, send, status,
    bookEl("p", "hint", "Sending this is an application, not a booking. Spots are limited each month and we'll text you once we've looked at it."));
  f.addEventListener("change", function (e) { if (e.target && e.target.name === "carePet") drawPay(); });
  drawPay();
  f.addEventListener("submit", async function (event) {
    event.preventDefault();
    if (web.value) return;   // spam trap
    const pet = open.find(function (x) { return x.id === (f.querySelector("input[name=carePet]:checked") || {}).value; });
    const pick = f.querySelector("input[name=carePick]:checked");
    if (!pet) { say("Please choose which pet this is for."); return; }
    if (!pick) { say("Please choose what you would pay for a visit."); return; }
    if (!f.querySelector("input[name=careHonour]").checked) { say("Please tick the line about regular grooming being out of reach. We don't ask for anything more than that."); return; }
    if (!f.querySelector("input[name=careAgree]").checked || !sign.value.trim()) { say("Please tick that you agree to the form, and type your name to sign."); return; }
    send.disabled = true; say("Sending…");
    let r;
    try {
      r = await callSystem("site_care_apply", { p: { code: LINK_CODE || "", pet: pet.id, pick: Number(pick.value),
        needs: Array.from(f.querySelectorAll("input[name=careNeed]:checked")).map(function (i) { return i.value; }),
        note: note.value, referred_by: ref.value, honour: true, agree: true, signed_as: sign.value,
        monthly: !!(f.querySelector("input[name=careMonthly]") || {}).checked } }, 20000);
    } catch (e) { r = { ok: false }; }
    if (!r || !r.ok) {
      send.disabled = false;
      const why = { off: "This page isn't open right now. Please text or call us at (905) 960-2142.",
        paused: "Our list is full right now, so we aren't taking new applications. Please check back.",
        notfound: "Please sign in first, so we know which pet this is for.",
        call: "Please text or call us at (905) 960-2142 about this.",
        pet: "Please choose which pet this is for.", pick: "Please choose what you would pay for a visit.",
        honour: "Please tick the line about regular grooming being out of reach.", sign: "Please tick that you agree to the form, and type your name to sign.",
        already: "We already have an application for " + pet.name + ".",
        busy: "We couldn't take that just now. Please text or call us at (905) 960-2142." };
      say(why[r && r.why] || "Sorry, that didn't send. Please try again, or call us at (905) 960-2142.");
      return;
    }
    let photosOk = true;
    if (files && files.files && files.files.length) { say("Sending your photos…"); photosOk = await sendFiles(pet, files.files, "photo", "Care Within Reach application", status); }
    body.replaceChildren(...[bookEl("p", "book-label", "Thank you. We have " + pet.name + "'s application."),
      bookEl("p", "text-block", "We'll look at it and text you. Spots are limited each month, and pets who need care most are seen first, so there may be a wait."),
      photosOk ? null : bookEl("p", "text-block", "Your photos didn't come through. Please text them to (905) 960-2142."),
      !files || !files.files.length ? bookEl("p", "text-block", "Please text 3 photos of " + pet.name + " to (905) 960-2142: the coat up close, the paws and nails, and your whole pet.") : null,
      careGo("BACK TO HOME", "screen-returning")].filter(Boolean));
  });
  body.replaceChildren(...parts, f);
}

checkGiftCardsOn();
checkCareOn();

// Answers are lost on refresh, so a refresh in the middle of the
// questions starts again at the welcome screen.
const START_SCREENS = ["screen-words", "screen-fund", "screen-how", "screen-care", "screen-giftcards", "screen-giftcard", "screen-policies", "screen-profile", "screen-visits", "screen-book", "screen-checkin", "screen-welcome", "screen-pet-type", "screen-callback", "screen-feedback", "screen-returning", "screen-feed", "screen-code-login"];
// A link from one of Pawdrey's texts (?post=mats) opens that Skin and Coat School post.
const TEXT_POSTS = {
  mats: "I found a mat. What now?", flakes: "Dandruff and flaky skin", often: "How often should my {pet} be groomed?",
  nails_often: "Long nails hurt", glands: "Why we don't express anal glands", teeth: "Why we don't brush teeth",
  sedate: "Can you sedate my {pet}?", nervous: "Worried about your {pet} at the groomer?", stay: "What happens at a visit, step by step",
  bring: "What happens at a visit, step by step", long: "What happens at a visit, step by step", puppy: "Puppies & Kittens 2: why we start early",
  catbath: "Do cats need baths?", shed: "How do you stop shedding? You don't want to!"
};
const TEXT_POST = TEXT_POSTS[new URLSearchParams(location.search).get("post") || ""];
if (TEXT_POST && !LINK_CODE && !location.hash && postExists(TEXT_POST)) {
  // Drop the ?post= part, so Home and a refresh work as usual afterwards.
  history.replaceState(null, "", location.pathname + "#screen-welcome");
  openPostByTitle(TEXT_POST);
} else if (!LINK_CODE && !location.hash && rememberedClient()) {
  // Opened plainly (or from the home-screen icon) on a device that remembers them.
  location.replace(location.pathname + "?c=" + encodeURIComponent(rememberedClient()) + "#screen-returning");
} else if (LINK_CODE && !location.hash) {
  // Opened from a personal link: go straight to their appointments.
  location.replace("#screen-returning");
} else if (START_SCREENS.indexOf(currentScreenId()) === -1) {
  location.replace("#screen-welcome");
}

// Show the right screen when the page first opens.
unlockSite();

/* ---------------- Offer texts (paste-in 95) ---------------- */
// Booking texts (confirmations, reminders, visit updates) go to everyone who books.
// Offer texts ("due for a visit", the occasional extra) need a real yes: an UNTICKED box, never pre-ticked,
// not needed to book. The words come from the system, so the record matches exactly what they saw.
let offersWording = null;
async function loadOffersWording() {
  if (offersWording) return offersWording;
  try { const r = await callSystem("site_offers_wording", {}, 10000); if (r && r.ok) offersWording = r; } catch (e) { /* box stays hidden */ }
  return offersWording;
}
function offersTick(w, checked) {
  const lab = bookEl("label", "tick offers-tick");
  const input = document.createElement("input"); input.type = "checkbox"; input.checked = Boolean(checked);
  lab.append(input, bookEl("span", null, w.label));
  return lab;
}
// skipIfAsked: existing clients who already answered (Me tab) aren't asked again at setup.
async function fillOffersBox(box, skipIfAsked) {
  if (!box || box.dataset.ready) return;
  const w = await loadOffersWording();
  if (!w) return;
  if (skipIfAsked && LINK_CODE) {
    let t; try { t = await callSystem("site_texts", { p_code: LINK_CODE }, 15000); } catch (e) { t = null; }
    if (!t || !t.ok || t.offers_asked || t.stopped) return;
  }
  box.replaceChildren(bookEl("h3", "offers-title", "Texts from us"), offersTick(w, false), bookEl("p", "hint", w.explain));
  box.dataset.ready = "1";
  box.hidden = false;
}
// true / false when the box was shown, null when it wasn't (nothing is recorded then).
function offersAnswer(box) {
  const input = box && box.dataset.ready ? box.querySelector(".offers-tick input") : null;
  return input ? input.checked : null;
}

/* ---------------- Text reminders (Me tab) ---------------- */
// On by default. Switching them off needs a tick: no reminders means the client keeps track,
// and the cancellation policy still applies.
// Photos (Ellice, Dec 20, "sure keep list of who says yes"): an optional yes, never ticked for them, untick any time.
async function drawPhotoCard(card) {
  let r; try { r = await callSystem("site_photo_ok", { p: { code: LINK_CODE } }, 15000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { card.replaceChildren(); return; }
  const lab = document.createElement("label"); lab.className = "check";
  const tick = document.createElement("input"); tick.type = "checkbox"; tick.checked = !!r.on;
  lab.append(tick, document.createTextNode(" You can share photos of my pet on your website and social media."));
  const err = bookEl("p", "status error", "Sorry, that didn't save. Please try again."); err.hidden = true;
  tick.addEventListener("change", async function () {
    tick.disabled = true; err.hidden = true;
    let s; try { s = await callSystem("site_photo_ok", { p: { code: LINK_CODE, on: tick.checked } }, 15000); } catch (e) { s = { ok: false }; }
    tick.disabled = false;
    if (!s.ok) { tick.checked = !tick.checked; err.hidden = false; }
  });
  card.replaceChildren(bookEl("h3", "section-title", "Photos"), lab, bookEl("p", "hint", "Optional. You can change this any time."), err);
}
// Prefers a phone call (Jan 1): optional, a reminder for staff. Automatic texts don't change.
async function drawPrefersCallCard(card) {
  let r; try { r = await callSystem("site_prefers_call", { p: { code: LINK_CODE } }, 15000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { card.remove(); return; }
  const lab = document.createElement("label"); lab.className = "check";
  const tick = document.createElement("input"); tick.type = "checkbox"; tick.checked = !!r.on;
  lab.append(tick, document.createTextNode(" I prefer a phone call when you need to reach me."));
  const err = bookEl("p", "status error", "Sorry, that didn't save. Please try again."); err.hidden = true;
  tick.addEventListener("change", async function () {
    tick.disabled = true; err.hidden = true;
    let s; try { s = await callSystem("site_prefers_call", { p: { code: LINK_CODE, on: tick.checked } }, 15000); } catch (e) { s = { ok: false }; }
    tick.disabled = false;
    if (!s.ok) { tick.checked = !tick.checked; err.hidden = false; }
  });
  card.replaceChildren(bookEl("h3", "section-title", "Phone calls"), lab,
    bookEl("p", "hint", "Optional. Appointment reminders and updates still come by text. You can change this any time."), err);
}
async function drawTextsCard(card) {
  card.replaceChildren(bookEl("p", "status", "Loading…"));
  let t;  // reassigned when the second number changes
  try { t = await callSystem("site_texts", { p_code: LINK_CODE }, 15000); } catch (e) { t = { ok: false }; }
  if (!t.ok) { card.replaceChildren(); return; }
  const h = document.createElement("h3"); h.className = "section-title"; h.textContent = "Text reminders";
  const status = bookEl("p", "texts-state " + (t.on ? "on" : "off"), t.on
    ? "On. We text " + (t.phone || "your phone") + " 3 days before and 1 hour before each visit, plus updates about your bookings."
    : "Off. You won't get reminders before your appointments. You're still responsible for your appointments and any cancellation or missed-appointment fees.");
  card.replaceChildren(h, status);
  // Extra texts (offers): only while booking texts are on. Shows what they chose, never ticked for them.
  if (t.on && t.offers_wording) {
    const box = bookEl("div", "offers-box");
    const tick = offersTick(t.offers_wording, t.offers);
    tick.querySelector("input").addEventListener("change", async function () {
      const input = this; input.disabled = true;
      let r; try { r = await callSystem("site_set_offers", { p: { code: LINK_CODE, on: input.checked, source: "texts_card" } }, 15000); } catch (e) { r = { ok: false }; }
      if (!r.ok) { input.checked = !input.checked; input.disabled = false; box.append(bookEl("p", "status error", "Sorry, that didn't save. Please try again.")); return; }
      drawTextsCard(card);
    });
    box.append(bookEl("h3", "section-title", "Extra texts"), tick, bookEl("p", "hint", t.offers_wording.explain));
    card.append(box);
  }
  const btn = function (label, cls, fn) { const b = document.createElement("button"); b.type = "button"; b.className = cls; b.textContent = label; b.addEventListener("click", fn); return b; };
  const save = async function (on, understood) {
    let r;
    try { r = await callSystem("site_set_texts", { p: { code: LINK_CODE, on: on, understood: Boolean(understood) } }, 15000); } catch (e) { r = { ok: false }; }
    if (!r.ok) { card.append(bookEl("p", "status error", "Sorry, that didn't save. Please try again.")); return; }
    drawTextsCard(card);
  };
  // Second number: also gets reminders and ready-for-pickup texts, and can act for the client.
  const altBox = document.createElement("div"); altBox.className = "texts-alt";
  const drawAlt = function () {
    altBox.replaceChildren(bookEl("h3", "section-title", "Second number for texts"));
    if (t.alt) {
      altBox.append(bookEl("p", null, t.alt.name + " (" + t.alt.phone + ") also gets reminders and ready-for-pickup texts" + (t.alt.on ? "." : ", but replied STOP, so they won't get texts until they reply START.")),
        bookEl("p", "hint", t.alt.access === "full"
          ? "Full access: " + t.alt.name + " can confirm, cancel and accept fees by text on your behalf."
          : "Texts only: " + t.alt.name + "'s replies come to us, and we'll check with you before changing anything."),
        btn("Remove " + t.alt.name, "acct-link", async function () {
          let r; try { r = await callSystem("site_set_alt", { p: { code: LINK_CODE, remove: true } }, 15000); } catch (e) { r = { ok: false }; }
          if (!r.ok) { altBox.append(bookEl("p", "status error", "Sorry, that didn't save. Please try again.")); return; }
          t = r; drawAlt();
        }));
      return;
    }
    altBox.append(bookEl("p", "hint", "Want a partner or family member to get reminders and ready-for-pickup texts too? Add them here."),
      btn("Add a second number", "acct-link", function () {
        const form = document.createElement("div"); form.className = "form";
        const nameL = bookEl("label", null, "Their name"); const name = document.createElement("input"); name.type = "text"; name.maxLength = 60; name.autocomplete = "off";
        const phoneL = bookEl("label", null, "Their mobile number"); const phone = document.createElement("input"); phone.type = "tel"; phone.autocomplete = "off";
        const accL = bookEl("p", "section-title", "What can they do?");
        const accBox = bookEl("div", "chip-row");
        const accOpt = function (v, text) { const l = bookEl("label", "chip"); const i = document.createElement("input"); i.type = "radio"; i.name = "alt-access"; i.value = v; l.append(i, bookEl("span", null, text)); return l; };
        accBox.append(accOpt("texts_only", "TEXTS ONLY"), accOpt("full", "FULL ACCESS"));
        const accHint = bookEl("p", "hint", "Texts only: they get reminders and ready-for-pickup texts, and their replies come to us. Full access: they can also confirm, cancel and accept fees by text on your behalf.");
        const lab = document.createElement("label"); lab.className = "check"; const tick = document.createElement("input"); tick.type = "checkbox";
        const agreeText = document.createTextNode(" They're happy to get our texts.");
        lab.append(tick, agreeText);
        accBox.addEventListener("change", function () {
          const v = (accBox.querySelector("input:checked") || {}).value;
          agreeText.textContent = v === "full"
            ? " They're happy to get our texts, and I understand they can confirm, cancel and accept fees for my appointments by text on my behalf, as if it were me."
            : " They're happy to get our texts.";
        });
        const err = bookEl("p", "status error"); err.hidden = true;
        const save = btn("Save", "pill", async function () {
          err.hidden = true;
          const access = (accBox.querySelector("input:checked") || {}).value;
          if (!access) { err.textContent = "Please choose texts only or full access."; err.hidden = false; return; }
          if (!tick.checked) { lab.classList.add("needs"); tick.focus(); return; }
          let r; try { r = await callSystem("site_set_alt", { p: { code: LINK_CODE, name: name.value, phone: phone.value, agree: true, access: access } }, 15000); } catch (e) { r = { ok: false }; }
          if (!r.ok) {
            err.textContent = r.error === "name" ? "Please add their name." : r.error === "phone" ? "Please check the mobile number (10 digits)."
              : r.error === "same" ? "That's already your main number." : "Sorry, that didn't save. Please try again.";
            err.hidden = false; return;
          }
          t = r; drawAlt();
        });
        form.append(nameL, name, phoneL, phone, accL, accBox, accHint, lab, save, btn("Never mind", "acct-link", drawAlt), err);
        altBox.replaceChildren(bookEl("h3", "section-title", "Second number for texts"), form);
        name.focus();
      }));
  };
  drawAlt();
  if (t.on) {
    card.append(btn("Turn off text reminders", "acct-link", function () {
      const box = document.createElement("div"); box.className = "texts-off-box";
      box.append(bookEl("p", "text-block", "Without text reminders, you won't be reminded before your appointments. You're responsible for keeping track of your booked appointments."));
      box.append(bookEl("p", "text-block", "Our cancellation policy still applies: less than 48 hours' notice is charged 50% of the appointment cost, less than 24 hours' notice 100%, and missed appointments (no-shows) 100%, plus HST."));
      const lab = document.createElement("label"); lab.className = "check";
      const tick = document.createElement("input"); tick.type = "checkbox";
      lab.append(tick, document.createTextNode(" I understand I won't get reminders, and that I'm responsible for my appointments and any cancellation or missed-appointment fees."));
      const off = btn("Turn off reminders", "pill", function () { if (!tick.checked) { tick.focus(); lab.classList.add("needs"); return; } save(false, true); });
      const keep = btn("Keep them on", "acct-link", function () { drawTextsCard(card); });
      box.append(lab, off, keep);
      card.replaceChildren(h, status, box);
    }));
  } else {
    if (t.stopped) card.append(bookEl("p", "hint", "You replied STOP to one of our texts. To get texts again, tap below and also text START to (905) 960-2142."));
    card.append(btn("Turn text reminders on", "pill", function () { save(true); }));
  }
  card.append(altBox);
}
