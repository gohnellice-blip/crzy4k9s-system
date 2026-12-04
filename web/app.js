// Crzy4k9s & Cats 2 - client site
// This file moves the client from screen to screen, remembers their answers
// while the page is open, works out the estimate, and sends requests to your
// Google Sheet. The lists (vets, breeds, days, times) live in lists.js.

// The new system (Supabase). Visitors can only use its two site doors:
// site_post (everything the site sends) and site_get (a personal link).
// The key is the public (publishable) one: the database decides what it may do.
const SUPABASE_URL = "https://eknmgqzhvutcqrbwzdnt.supabase.co";
const SUPABASE_KEY = "sb_publishable_InNHFo0qIJCBQwnaUNQrHQ_9WPNPmBz";

// Calls one of the two doors and gives back its answer.
/* ---------------- Client sign-in (email + 6-digit code) ---------------- */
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
  return await response.json();
}

// Shown by the browser if a client skips a "pick at least one" group.
const PICK_ONE_MESSAGE = "Please choose at least one.";

// Shown by the browser if a phone number isn't a real 10-digit number.
const PHONE_MESSAGE = "Please enter a valid 10-digit phone number.";

// A returning client's personal link ends in ?c=THEIRCODE.
const LINK_CODE = (new URLSearchParams(location.search).get("c") || "").trim().toUpperCase();
// Came from the Staff code box (not a client link): must turn out to be Staff 1 or Staff 2.
const STAFF_LOGIN = new URLSearchParams(location.search).get("staff") === "1";

// Returning client: their appointments (loaded once) and the one they want to cancel.
let returning = null;
let cancelling = null;
let refreshHomeLater = false; // after a request is sent, Home reloads to show it
let selectedPet = -1;          // which pet is showing (-1 = ALL PETS)
let openedWork = false;        // Staff 1 / Staff 2: WORK page shown once on opening

// Answers live here until the page is closed or refreshed.
const answers = {};

// New client's pets. Each pet's answers are saved here when they press NEXT on
// the estimate screen; client details are asked only once, after all pets.
const pets = [];
let petIndex = 0; // which pet the questions are about right now (0 = first pet)

// Change this whenever the policy wording on the last screen changes,
// so your sheet shows which version each client agreed to.
const POLICY_VERSION = "Policies v1 - 2026-11-29";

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
  return id;
}

// Go forward to a screen.
function goTo(id) {
  depth++;
  location.hash = route(id); // changing the # also makes the phone's back button work
}

// Show one screen and hide the rest.
function showScreen(id) {
  if (id === "screen-breed") document.getElementById("breed").dataset.combo = "breeds"; // cat or dog list chosen when opened
  if (id === "screen-estimate") showEstimate();
  if (id === "screen-pets") showPets();
  showPetTag(id);
  // "Have more than one pet?" only shows before the first pet is added.
  if (id === "screen-pet-type") document.getElementById("more-pets-hint").hidden = pets.length > 0;
  if (id === "screen-consent") fillSignName();
  if (id === "screen-cancel" && !cancelling) id = "screen-returning"; // nothing picked to cancel
  const APP_SCREENS = ["screen-returning", "screen-request", "screen-book", "screen-feed", "screen-work", "screen-alerts"];
  // Check-in comes first: missing details, then policies, before anything else on their link.
  if (returning && !returning.staff && checkinNeeded() && (APP_SCREENS.indexOf(id) !== -1 || id === "screen-cancel")) id = "screen-checkin";
  if (id === "screen-checkin" && !(returning && !returning.staff && checkinNeeded())) id = "screen-returning";
  if (id === "screen-checkin") showCheckin();
  if (id === "screen-book" && !returning) id = "screen-returning";
  if (id === "screen-book" && returning && returning.staff) id = "screen-work";
  if (id === "screen-book") showBooking();
  if ((id === "screen-request" || id === "screen-work" || id === "screen-alerts") && !returning) id = "screen-returning"; // clients only (posts are open to everyone)
  const isStaff = Boolean(returning && returning.staff);
  if (id === "screen-work" && !isStaff) id = "screen-returning";  // WORK is for Staff 1 / Staff 2 only
  if (id === "screen-request" && isStaff) id = "screen-work";     // staff don't use +
  if (id === "screen-alerts" && !(isStaff && returning.staff.alerts)) id = isStaff ? "screen-work" : "screen-returning"; // Staff 2 only
  if (id === "screen-work") showWork();
  if (id === "screen-alerts") showAlerts();
  if (id === "screen-staff-login" && !returning && rememberedStaff() && !STAFF_LOGIN) {
    location.href = location.pathname + "?c=" + encodeURIComponent(rememberedStaff()) + "&staff=1";
    return;
  }
  if (id === "screen-staff-login") {
    let failed = false;
    try { failed = sessionStorage.getItem("crzy4k9s-staff-error") === "1"; sessionStorage.removeItem("crzy4k9s-staff-error"); } catch (e) { /* fine */ }
    document.getElementById("staff-code-error").hidden = !failed;
  }
  if (id === "screen-request") prepareRequest();
  if (id === "screen-returning") loadReturning();
  if (id === "screen-cancel") showCancel();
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

  // Bottom buttons (Home, +, Learn): only for a returning client, on those 3 screens.
  const showTabs = Boolean(returning) && APP_SCREENS.indexOf(id) !== -1;
  document.getElementById("tabbar").hidden = !showTabs;
  document.body.classList.toggle("has-tabs", showTabs);
  document.body.classList.toggle("is-staff", isStaff); // swaps Home and + for WORK and PERSONAL
  document.body.classList.toggle("has-alerts", Boolean(isStaff && returning.staff.alerts)); // Staff 2: bell button
  updateAlertCount();
  document.querySelectorAll(".tab").forEach(function (tab) {
    tab.classList.toggle("active", tab.dataset.tab === id);
  });

  // Move focus to the screen's heading (helps screen readers).
  const heading = document.querySelector("#" + id + " h1, #" + id + " h2");
  if (heading) heading.focus();
}

// Highlight any answer the client already picked.
function markChosenAnswers() {
  document.querySelectorAll("[data-answer]").forEach(function (button) {
    const picked = answers[button.dataset.answer] === button.dataset.value;
    button.setAttribute("aria-pressed", picked ? "true" : "false");
  });
}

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
    answers[key + "Price"] = button.dataset.price || "";
    // Cat or dog: switches the cat/dog track (see "Cat / dog tracks" in style.css).
    if (key === "petType") document.body.dataset.track = button.dataset.value.toLowerCase();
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

  // A "CANCEL REQUEST" button remembers which appointment it belongs to.
  if (button.dataset.ticket) {
    cancelling = returning.appointments.filter(function (a) {
      return a.ticket === button.dataset.ticket;
    })[0];
  }

  // Go to the next screen, if this button leads somewhere.
  if (button.dataset.go) goTo(button.dataset.go);
});

// When the # changes (our buttons or the phone's back button), show that screen.
window.addEventListener("hashchange", function () {
  showScreen(currentScreenId());
});

/* ---------------- Lists and tick-box choices ---------------- */

// ---------- Searchable menus (vet clinic, breed) ----------
// Tapping the box opens the whole list; typing narrows it ("shih poo" finds "Shihpoo").
// Clients can always type something that isn't listed.
function comboItems(input) {
  if (input.dataset.combo === "vets") return VET_CLINICS;
  return answers.petType === "CAT" ? CAT_BREEDS : DOG_BREEDS;
}
function squash(text) { return String(text).toLowerCase().replace(/[^a-z0-9]/g, ""); }

function setUpCombos() {
  document.querySelectorAll("[data-combo]").forEach(function (input) {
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
      goTo(form.dataset.next);
    });
  });

/* ---------------- Estimate and recommendation ---------------- */

// Reasons a consult is needed before full service (these go to your sheet, not the client).
const CONSULT_REASONS = {
  age: "over 13 yrs",
  weight: "over 50 lbs",
  history: "groomed over 4 months ago or never",
  temperament: "very anxious or has snapped",
};

// Works out what to recommend from the answers.
function recommend() {
  if (answers.ageFree) return { kind: "free", reasons: [] };
  const reasons = Object.keys(CONSULT_REASONS).filter(function (key) {
    return answers[key + "Consult"];
  }).map(function (key) { return CONSULT_REASONS[key]; });
  return { kind: reasons.length ? "consult" : "ok", reasons: reasons };
}

// Shows only the parts of the estimate screen that apply.
function showEstimate() {
  const result = recommend();
  const isDog = answers.petType === "DOG";
  const breed = document.getElementById("breed").value;
  const services = ticked(document.getElementById("preferences-form"), "service");
  const wants = function (name) { return services.indexOf(name) !== -1; };

  function show(id, yes) { document.getElementById(id).hidden = !yes; }

  show("est-free", result.kind === "free");
  show("est-fearful", answers.temperamentConsult);

  // Full service section: for "Full service" or "Other" (not for the free puppy/kitten visit).
  show("est-full", result.kind !== "free" && (wants("Full service") || wants("Other")));
  show("est-consult", result.kind === "consult");
  show("est-dog", isDog && answers.weightPrice !== "");
  show("est-cat", !isDog);
  show("est-warn", answers.historyWarn && result.kind !== "free");

  show("est-monthly", wants("Monthly maintenance"));
  show("est-alacarte", wants("A la carte"));
  // Coats that need extra time: poodles, doodles and -poos; Maine Coon, Sphynx, cats over 15 lbs.
  const extraCoat = isDog ? /poo|oodle/i.test(breed)
    : (/maine coon|sphynx/i.test(breed) || answers.weight === "OVER 15 LBS");
  show("est-coat", extraCoat);
  // Must tick: price may be higher (whenever a higher-price note shows).
  setAck("ack-price", extraCoat || (answers.historyWarn && result.kind !== "free"));
  // Must switch on: anything other than "Relaxed and comfortable being handled".
  setAck("ack-temp", answers.temperament !== "Relaxed and comfortable being handled");
  // Maine Coon / Sphynx, or any cat over 15 lbs: the large-cat pricing note.
  // Cats: only the price line for their coat length.
  show("est-cat-short", answers.coat !== "LONG HAIR");
  show("est-cat-long", answers.coat !== "SHORT HAIR");

  document.getElementById("est-price").textContent = answers.weightPrice || "";

  // When a consult is REQUIRED, say so (instead of "a free consultation is available").
  const needsConsult = result.kind === "consult";
  document.getElementById("est-consult-note").textContent = needsConsult
    ? "A FREE consultation is required before booking full service. We'll give you an accurate price then."
    : "Schedule a FREE consultation and receive a more accurate price estimate for your pet.";
  document.getElementById("ack-price-text").textContent = needsConsult
    ? "I understand a consultation is required before booking full service, and my pet's price may be higher than this estimate."
    : "I understand my pet's price may be higher than this estimate, and that a FREE consultation is available for a more accurate estimate before booking.";
}

// One line for your sheet describing the recommendation.
function recommendationText() {
  const result = recommend();
  let text;
  if (result.kind === "free") text = "FREE PUPPY/KITTEN PROGRAM";
  else if (result.kind === "consult") text = "CONSULT BEFORE FULL SERVICE (" + result.reasons.join("; ") + ")";
  else text = "FULL SERVICE OK" + (answers.historyWarn ? " (2-4 months since groom: cost may vary)" : "");
  if (answers.weightPrice && answers.petType === "DOG") text += " | Est. from " + answers.weightPrice;
  if (answers.petType === "CAT") {
    if (answers.coat) text += " | " + answers.coat + (answers.coat === "LONG HAIR" ? " est. from $159.99" : " est. from $109.99");
    if (answers.weight === "OVER 15 LBS") text += " | LARGE CAT (over 15 lbs): increased cost";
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
    age: answers.age,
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
const PET_SCREENS = ["screen-rabies", "screen-rabies-no", "screen-vet", "screen-breed", "screen-age",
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
    callbackTime: "Best: " + join(ticked(cbp, "cbpDays")) + " / " + join(ticked(cbp, "cbpTimes")) +
      " | Does not work: " + join(ticked(cbp, "cbpDaysNot")) + " / " + join(ticked(cbp, "cbpTimesNot")) +
      " | By: " + picked(cbp, "cbpMethod"),
    bookingWorks: "1st: " + picked(booking, "bookDay1") + " " + picked(booking, "bookTime1") +
      " | 2nd: " + picked(booking, "bookDay2") + " " + picked(booking, "bookTime2"),
    bookingNot: join(ticked(booking, "bookDaysNot")) + " / " + join(ticked(booking, "bookTimesNot")),
    pets: pets,
    policies: ticked(intakeForm, "policy"),
    signedAs: document.getElementById("sign").checked ? name : "",
    policyVersion: POLICY_VERSION,
    emergencyNotes: value("emergency-notes"),
    privacyConsent: document.getElementById("consent").checked,
    website: value("in-website"), // spam trap
  });

  if (result.ok) {
    // Close the form: show the thank-you, the note box and what to do next.
    intakeNo = result.intakeNo || "";
    intakeForm.hidden = true;
    document.querySelectorAll("#screen-consent > h2, #screen-consent > .text-block, #intake-back")
      .forEach(function (el) { el.hidden = true; });
    document.getElementById("intake-done").hidden = false;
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
  ["ret-loading", "ret-found", "ret-error", "ret-lost"].forEach(function (id) {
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
  return Boolean(n && n.ok && ((n.client_missing || []).length || (n.pets || []).length || n.policies_needed));
}
const FIELD_INFO = {
  weight: { label: "Weight (lb)", type: "number", attrs: { min: "0.5", max: "250", step: "0.1", inputmode: "decimal" } },
  age: { label: "Birthday (or approximate age in years below)", type: "date" },
  vet: { label: "Veterinary clinic", type: "text", attrs: { maxlength: "150", placeholder: "e.g. Holland Landing Animal Hospital" } },
};
function field(labelText, input, hint) {
  const wrap = document.createElement("div");
  const label = document.createElement("label");
  label.textContent = labelText;
  label.htmlFor = input.id;
  wrap.append(label, input);
  if (hint) { const h = document.createElement("p"); h.className = "hint"; h.textContent = hint; wrap.append(h); }
  return wrap;
}
function makeInput(id, type, attrs, required) {
  const input = document.createElement("input");
  input.id = id; input.type = type; if (required) input.required = true;
  Object.entries(attrs || {}).forEach(([k, v]) => input.setAttribute(k, v));
  return input;
}
function showCheckin() {
  const n = returning.needs;
  const needDetails = (n.client_missing || []).length || (n.pets || []).length;
  document.getElementById("checkin-details").hidden = !needDetails;
  document.getElementById("checkin-policies").hidden = Boolean(needDetails) || !n.policies_needed;
  if (needDetails) {
    const box = document.getElementById("checkin-fields");
    box.replaceChildren();
    if ((n.client_missing || []).length) {
      const h = document.createElement("h3"); h.className = "section-title"; h.textContent = "You"; box.append(h);
      if (n.client_missing.indexOf("email") !== -1) box.append(field("Email", makeInput("ci-email", "email", { maxlength: "200", autocomplete: "email" }, true)));
      if (n.client_missing.indexOf("emergency_contact") !== -1) box.append(field("Emergency contact (name and phone)",
        makeInput("ci-emergency", "text", { maxlength: "200", placeholder: "e.g. Sam Smith 905-555-0123" }, true), "Someone we can reach if we can't reach you."));
    }
    n.pets.forEach(function (pet) {
      const h = document.createElement("h3"); h.className = "section-title";
      h.textContent = (pet.species === "cat" ? "🐱 " : "🐶 ") + pet.name; box.append(h);
      pet.missing.forEach(function (what) {
        const info = FIELD_INFO[what];
        const input = makeInput("ci-" + what + "-" + pet.id, info.type, info.attrs, what !== "age");
        if (what === "age") input.max = new Date().toISOString().slice(0, 10);
        box.append(field(info.label, input));
        if (what === "age") box.append(field("Approximate age (years)", makeInput("ci-ageyears-" + pet.id, "number", { min: "0", max: "35", step: "0.5", inputmode: "decimal" }),
          "Fill in the birthday OR the approximate age."));
      });
    });
    const first = box.querySelector("input"); if (first) first.focus();
  } else if (n.policies_needed) {
    // The same policy wording as the new-client form, so there's only one version to keep up to date.
    const list = document.getElementById("agree-list");
    if (!list.children.length) {
      document.querySelectorAll("#intake-form .tick.policy:not(.signature)").forEach(function (label) {
        const copy = label.cloneNode(true);
        copy.querySelector("input").checked = false;
        list.append(copy);
      });
    }
    document.getElementById("agree-name").textContent = n.name || "";
  }
}
document.getElementById("checkin-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const n = returning.needs;
  const error = document.getElementById("checkin-error");
  error.hidden = true;
  const value = (id) => { const el = document.getElementById(id); return el ? el.value.trim() : ""; };
  for (const pet of n.pets) {
    if (pet.missing.indexOf("age") !== -1 && !value("ci-age-" + pet.id) && !value("ci-ageyears-" + pet.id)) {
      error.textContent = "Please add " + pet.name + "'s birthday or approximate age."; error.hidden = false; return;
    }
  }
  const data = { code: LINK_CODE, kind: "profile", email: value("ci-email"), emergencyContact: value("ci-emergency"),
    pets: n.pets.map((pet) => ({ id: pet.id, weight: value("ci-weight-" + pet.id), birthDate: value("ci-age-" + pet.id),
      ageYears: value("ci-ageyears-" + pet.id), vet: value("ci-vet-" + pet.id) })) };
  try {
    const result = await callSystem("site_checkin", { p: data }, 20000);
    if (!result.ok) { error.textContent = result.error === "email" ? "That email doesn't look right. Please check it." : "Sorry, that didn't save. Please try again."; error.hidden = false; return; }
    returning.needs = result;
    if (checkinNeeded()) showCheckin(); else { location.replace("#screen-returning"); showScreen("screen-returning"); }
    window.scrollTo(0, 0);
  } catch (e) { error.textContent = "Sorry, that didn't save. Please try again."; error.hidden = false; }
});
document.getElementById("agree-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const error = document.getElementById("agree-error");
  error.hidden = true;
  const policies = Array.from(document.querySelectorAll("#agree-list input[name=policy]:checked")).map((c) => c.value);
  try {
    const result = await callSystem("site_checkin", { p: { code: LINK_CODE, kind: "agree", policies: policies,
      signedAs: returning.needs.name, privacy: document.getElementById("agree-privacy").checked,
      emergencyNotes: document.getElementById("agree-notes").value.trim() } }, 20000);
    if (!result.ok) { error.textContent = "Please tick every policy and sign at the bottom."; error.hidden = false; return; }
    returning.needs = result;
    location.replace("#screen-returning");
    showScreen("screen-returning");
    window.scrollTo(0, 0);
  } catch (e) { error.textContent = "Sorry, that didn't save. Please try again."; error.hidden = false; }
});

// ---------------- Booking: only times that pass every rule ----------------
const book = { options: null, pet: null, service: null, from: null, pick: null };
const dayLabel = new Intl.DateTimeFormat("en-CA", { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });
const timeLabel = (hhmm) => { const [h, m] = hhmm.split(":").map(Number); return (h % 12 || 12) + ":" + String(m).padStart(2, "0") + (h < 12 ? " a.m." : " p.m."); };
const dollars = (n) => "$" + Number(n).toFixed(2);
function isoDay(offset) { const d = new Date(); d.setDate(d.getDate() + offset); return d.toLocaleDateString("en-CA", { timeZone: "America/Toronto" }); }
function addIsoDays(day, n) { const d = new Date(day + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); }
function bookEl(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }

async function showBooking() {
  const err = document.getElementById("book-error");
  err.hidden = true;
  document.getElementById("book-confirm").hidden = true;
  if (!book.options) {
    document.getElementById("book-loading").hidden = false;
    document.getElementById("book-area").hidden = true;
    try { book.options = await callSystem("site_booking_options", { p_code: LINK_CODE }, 20000); } catch (e) { book.options = { ok: false }; }
    document.getElementById("book-loading").hidden = true;
  }
  const o = book.options;
  if (!o.ok || !o.pets.length) {
    if (o.error === "checkin") { location.replace("#screen-checkin"); return; }
    err.textContent = o.ok ? "There are no pets on your file yet. Please call us." : "Sorry, booking isn't available right now. Please call us at (905)-960-2142.";
    err.hidden = false; return;
  }
  document.getElementById("book-area").hidden = false;
  const pets = document.getElementById("book-pets");
  pets.replaceChildren(...o.pets.map(function (pet) {
    const b = bookEl("button", "book-chip", (pet.species === "cat" ? "🐱 " : "🐶 ") + pet.name);
    b.type = "button";
    b.addEventListener("click", function () { choosePet(pet); });
    return b;
  }));
  choosePet(book.pet ? o.pets.find((p) => p.id === book.pet.id) || o.pets[0] : o.pets[0]);
}
function choosePet(pet) {
  book.pet = pet;
  document.querySelectorAll("#book-pets .book-chip").forEach((b, i) => b.classList.toggle("on", book.options.pets[i].id === pet.id));
  const sel = document.getElementById("book-service");
  sel.replaceChildren(...pet.services.map(function (s) {
    const o = bookEl("option", null, s.name + (pet.suggested === s.id ? "  (last time)" : ""));
    o.value = s.id; return o;
  }));
  if (pet.suggested && pet.services.some((s) => s.id === pet.suggested)) sel.value = pet.suggested;
  book.service = sel.value;
  book.from = isoDay(1);
  loadTimes();
}
document.getElementById("book-service").addEventListener("change", function (e) { book.service = e.target.value; book.from = isoDay(1); loadTimes(); });
document.getElementById("book-prev").addEventListener("click", function () { if (book.from > isoDay(1)) { book.from = addIsoDays(book.from, -7); if (book.from < isoDay(1)) book.from = isoDay(1); loadTimes(); } });
document.getElementById("book-next").addEventListener("click", function () { if (book.from < isoDay(54)) { book.from = addIsoDays(book.from, 7); loadTimes(); } });

async function loadTimes() {
  const box = document.getElementById("book-days");
  document.getElementById("book-confirm").hidden = true;
  if (!book.service) { box.replaceChildren(bookEl("p", "status", "There are no online services for this pet. Please send us a request.")); return; }
  box.replaceChildren(bookEl("p", "status", "Finding open times…"));
  document.getElementById("book-prev").disabled = book.from <= isoDay(1);
  document.getElementById("book-range").textContent = dayLabel.format(new Date(book.from + "T12:00:00Z")) + " – " + dayLabel.format(new Date(addIsoDays(book.from, 6) + "T12:00:00Z"));
  let r;
  try { r = await callSystem("site_available", { p_code: LINK_CODE, p_pet: book.pet.id, p_service: book.service, p_from: book.from, p_days: 7 }, 30000); } catch (e) { r = { ok: false }; }
  if (!r.ok) { box.replaceChildren(bookEl("p", "status", "Sorry, we couldn't load times. Please try again.")); return; }
  const open = r.days.filter((d) => d.times.length);
  if (!open.length) { box.replaceChildren(bookEl("p", "status", "No open times this week. Tap \"Later\" to see the next week.")); return; }
  box.replaceChildren(...open.map(function (d) {
    const day = bookEl("div", "book-day");
    day.append(bookEl("div", "book-day-name", dayLabel.format(new Date(d.date + "T12:00:00Z"))));
    const times = bookEl("div", "book-times");
    d.times.forEach(function (t) {
      const b = bookEl("button", "book-time", timeLabel(t.slice(11)));
      b.type = "button";
      b.addEventListener("click", function () { pickBookTime(d, t, b); });
      times.append(b);
    });
    day.append(times);
    return day;
  }));
}
function pickBookTime(day, t, button) {
  document.querySelectorAll(".book-time.on").forEach((b) => b.classList.remove("on"));
  button.classList.add("on");
  const service = book.pet.services.find((s) => s.id === book.service);
  const instant = book.options.mode === "instant";
  const box = document.getElementById("book-confirm");
  const notes = bookEl("textarea"); notes.rows = 2; notes.maxLength = 500; notes.placeholder = "Anything we should know? (optional)";
  const go = bookEl("button", "pill", book.options.mode === "approve" ? "SEND BOOKING REQUEST" : "BOOK IT");
  go.type = "button";
  const msg = bookEl("p", "status"); msg.hidden = true;
  box.replaceChildren(
    bookEl("p", "book-confirm-title", (book.pet.species === "cat" ? "🐱 " : "🐶 ") + book.pet.name + " · " + service.name),
    bookEl("p", null, dayLabel.format(new Date(day.date + "T12:00:00Z")) + " at " + timeLabel(t.slice(11))),
    bookEl("p", null, "Estimate: " + dollars(day.estimate) + " plus HST" + (day.timing ? " (" + day.timing + " pricing, as it's been a while since the last visit)" : "")),
    notes, go, msg);
  box.hidden = false;
  box.scrollIntoView({ behavior: "smooth", block: "center" });
  go.addEventListener("click", async function () {
    go.disabled = true; go.textContent = "Sending…";
    let r;
    try { r = await callSystem("site_book", { p: { code: LINK_CODE, pet: book.pet.id, service: book.service, start: t, notes: notes.value.trim() } }, 30000); } catch (e) { r = { ok: false }; }
    if (!r.ok) {
      msg.textContent = r.error === "taken" ? "Sorry, that time was just taken. Please pick another." : "Sorry, that didn't go through. Please try again or call us.";
      msg.hidden = false; go.disabled = false; go.textContent = instant ? "BOOK IT" : "SEND BOOKING REQUEST";
      if (r.error === "taken") loadTimes();
      return;
    }
    refreshHomeLater = true;
    box.replaceChildren(
      bookEl("p", "book-confirm-title", r.status === "booked" ? "✓ You're booked!" : "✓ Request sent!"),
      bookEl("p", null, r.pet + " · " + r.service + ", " + r.when + "."),
      bookEl("p", null, r.status === "booked" ? "See you then! It's on your appointments now." : "We'll confirm it shortly. You'll see the answer under Notifications on your page."));
    document.getElementById("book-days").replaceChildren();
  });
}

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
    document.getElementById("signin-code").focus();
  } catch (e) {
    signinStatus(/rate|seconds/i.test(e.message) ? "Please wait a minute, then try again." : "Sorry, we couldn't send the code. Please try again, or call us at (905)-960-2142.");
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
  try {
    const session = await authFetch("verify", { type: "email", email: signinEmail, token: document.getElementById("signin-code").value.trim() });
    saveAuth(session);
  } catch (e) { signinStatus("That code didn't work or has expired. Check it, or use a different email to get a new one."); return; }
  const mine = await callSystem("claim_my_client", {}, 20000).catch(() => ({ ok: false }));
  if (mine.ok) {
    rememberClient(mine.code);
    location.replace(location.pathname + "?c=" + encodeURIComponent(mine.code) + "#screen-returning");
    return;
  }
  saveAuth(null);
  signinStatus(mine.error === "notfound"
    ? "We couldn't find that email on file. New to us? Tap \"Start here\" below. Already a client? Open \"No email on file\" below and we'll add it."
    : "Sorry, something went wrong. Please try again, or call us at (905)-960-2142.");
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
  if (STAFF_LOGIN && !(result.ok && result.staff)) {
    forgetStaff();
    // Typed into the Staff code box, but it isn't a staff code.
    try { sessionStorage.setItem("crzy4k9s-staff-error", "1"); } catch (e) { /* fine */ }
    location.replace(location.pathname + "#screen-staff-login");
    return;
  }
  if (result.ok) {
    returning = result;
    if (!result.staff) {
      try { returning.needs = await callSystem("site_needs", { p_code: LINK_CODE }, 20000); } catch (e) { returning.needs = null; }
    }
    showAppointments();
    showReturningPart("ret-found");
    if (result.staff) rememberStaff(LINK_CODE); else rememberClient(LINK_CODE);
    document.getElementById("client-signout").hidden = !!result.staff; // staff sign out from WORK
    if (result.staff && !openedWork) {
      // Staff 1 / Staff 2 open on their WORK page the first time.
      openedWork = true;
      if (location.hash !== "#screen-work") {
        location.replace("#screen-work"); // the screen change then shows WORK
        return;
      }
    }
    showScreen(currentScreenId()); // now that we know who it is, show the bottom buttons
  } else if (result.error === "notfound") {
    forgetClient();
    showReturningPart("ret-lost");
  } else {
    showReturningPart("ret-error");
  }
}

// Builds the appointment cards: one card per day (2 pets on the same day share a card).
// Tapping a card opens it to show each appointment, with its own CANCEL REQUEST button.
function showAppointments() {
  showPetPortfolio();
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

  // Personal heading: "Rex's upcoming appointments" (plain heading if no pet is known).
  document.getElementById("appts-title").textContent = current
    ? current.name + "'s upcoming appointments" : "Upcoming appointments";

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
      cancel.textContent = "CANCEL REQUEST";
      cancel.dataset.ticket = appt.ticket;
      cancel.dataset.go = "screen-cancel";
      item.append(what, cancel);
      body.appendChild(item);
    });
    card.appendChild(body);

    const li = document.createElement("li");
    li.className = "day-item";
    li.appendChild(card);
    list.appendChild(li);
  });
  document.getElementById("ret-none").hidden = visible.length > 0;
  showNotifications();
}

// Pet portfolio: buttons to switch pets (2 or more), and the chosen pet's card.
function showPetPortfolio() {
  const pets = returning.pets || [];
  if (selectedPet >= pets.length) selectedPet = -1;
  if (pets.length === 1) selectedPet = 0; // one pet: always show their card
  const card = document.getElementById("pet-card");
  const switcher = document.getElementById("pet-switch");
  switcher.hidden = pets.length < 2;
  card.hidden = pets.length === 0 || selectedPet < 0;
  if (!pets.length) return;

  switcher.innerHTML = "";
  // ALL PETS first: every appointment for every pet, in date order.
  const all = document.createElement("button");
  all.type = "button";
  all.className = "pet-chip";
  all.textContent = "ALL PETS";
  all.setAttribute("aria-pressed", selectedPet < 0 ? "true" : "false");
  all.addEventListener("click", function () {
    selectedPet = -1;
    showAppointments();
  });
  switcher.appendChild(all);
  pets.forEach(function (pet, i) {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "pet-chip";
    b.textContent = pet.name;
    b.setAttribute("aria-pressed", i === selectedPet ? "true" : "false");
    b.addEventListener("click", function () {
      selectedPet = i;
      showAppointments();
    });
    switcher.appendChild(b);
  });

  if (selectedPet < 0) return;
  const pet = pets[selectedPet];
  document.getElementById("pet-name").textContent = pet.name;
  const tags = document.getElementById("pet-tags");
  tags.innerHTML = "";
  [[pet.breed, "tag"], [pet.type, "tag tag-dark"], [pet.gender, "tag tag-light"]].forEach(function (t) {
    if (!t[0]) return;
    const tag = document.createElement("span");
    tag.className = t[1];
    tag.textContent = t[0];
    tags.appendChild(tag);
  });
}

// Notifications: their requests, newest first, with the Status and Message you set in your sheet.
function showNotifications() {
  const notes = returning.notifications || [];
  const list = document.getElementById("notes-list");
  list.innerHTML = "";
  notes.forEach(function (note) {
    const item = document.createElement("li");
    const head = document.createElement("p");
    head.className = "price";
    head.textContent = note.label + " · " + niceDate(note.date);
    const status = document.createElement("span");
    status.className = "badge badge-" + note.status.toLowerCase();
    status.textContent = note.status;
    const detail = document.createElement("p");
    // "2026-12-08 1:00 PM | Service" → "Tuesday, December 8, 2026 · 1:00 PM · Service"
    detail.textContent = note.detail
      .replace(/^(\d{4}-\d{2}-\d{2})/, function (d) { return niceDate(d); })
      .split(" | ").join(" · ");
    item.append(head, status, detail);
    if (note.message) {
      const message = document.createElement("p");
      message.className = "note-message";
      message.textContent = note.message;
      item.appendChild(message);
    }
    list.appendChild(item);
  });
  document.getElementById("ret-notes").hidden = notes.length === 0;
}

// Cancel screen: shows which appointment, and starts with the toggle off.
function showCancel() {
  document.getElementById("cancel-summary").textContent =
    niceDate(cancelling.date) + " · " + cancelling.time + " · " +
    (cancelling.pet ? cancelling.pet + " · " : "") + cancelling.service;
  const form = document.getElementById("cancel-form");
  form.reset();
  form.querySelector('button[type="submit"]').hidden = false;
  showStatus(["cancel-sending", "cancel-success", "cancel-error"], "");
}

// Sends the cancel request (the toggle must be on, or the browser stops it).
document.getElementById("cancel-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const sendButton = event.target.querySelector('button[type="submit"]');
  const statusIds = ["cancel-sending", "cancel-success", "cancel-error"];
  sendButton.disabled = true;
  showStatus(statusIds, "cancel-sending");

  const worked = await sendToSheet({
    type: "cancel",
    code: LINK_CODE,
    ticket: cancelling.ticket,
    acknowledged: document.getElementById("cancel-ack").checked,
  });

  if (worked) {
    showStatus(statusIds, "cancel-success");
    sendButton.hidden = true; // already sent: stops a second copy
    refreshHomeLater = true;
  } else {
    showStatus(statusIds, "cancel-error");
  }
  sendButton.disabled = false;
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

/* ---------------- Staff: WORK page ---------------- */

// Fills the WORK page from what the sheet sent: today's schedule (pet, date, time),
// who else is working and from when to when, and (Staff 2) open requests.
let workDay = "";   // the day showing on WORK ("" = today)

// Appointments marked done on the WORK page (this device only), e.g. { "2026-12-01|9:00 AM|Riot|...": true }.
// Days before today are dropped so the list never grows.
const DONE_KEY = "crzy4k9s-work-done";
function doneWork() {
  try { return JSON.parse(localStorage.getItem(DONE_KEY) || "{}") || {}; } catch (e) { return {}; }
}
function saveDoneWork(all) {
  const today = returning && returning.staff && returning.staff.work && returning.staff.work.date;
  Object.keys(all).forEach(function (k) { if (today && k.slice(0, 10) < today) delete all[k]; });
  try { localStorage.setItem(DONE_KEY, JSON.stringify(all)); } catch (e) { /* storage blocked: still works until the page closes */ }
}

// "2026-12-01" + 1 → "2026-12-02"
function shiftDate(date, n) {
  const d = date.split("-").map(Number);
  const x = new Date(d[0], d[1] - 1, d[2] + n);
  return x.getFullYear() + "-" + String(x.getMonth() + 1).padStart(2, "0") + "-" + String(x.getDate()).padStart(2, "0");
}

// Fills the WORK page: notes, then one day's schedule (pet, time, service) and who else is working.
function showWork() {
  const work = returning && returning.staff && returning.staff.work;
  if (!work) return;
  showNotes();
  if (!workDay || workDay < work.date) workDay = work.date;
  if (workDay > work.last) workDay = work.last;
  calMonth = workDay.slice(0, 7);
  showMonth();
  const isToday = workDay === work.date;
  const day = (work.days && work.days[workDay]) || { schedule: [], snapshot: [] };

  document.getElementById("work-heading").textContent = isToday ? "Today's schedule" : "Schedule";
  document.getElementById("work-date").textContent = niceDate(workDay);
  document.getElementById("day-prev").disabled = isToday;
  document.getElementById("day-next").disabled = workDay >= work.last;
  document.getElementById("work-none").textContent = isToday ? "Nothing on your schedule today." : "Nothing on your schedule this day.";
  document.getElementById("snap-title").textContent = isToday ? "Also working today" : "Also working";
  document.getElementById("snap-none").textContent = isToday ? "No one else is booked today." : "No one else is booked this day.";

  const list = document.getElementById("work-list");
  list.innerHTML = "";
  day.schedule.forEach(function (appt) {
    const li = document.createElement("li");
    li.className = "work-item";
    // Tap to mark done (greyed out), tap again to undo. Saved on this device only.
    const doneKey = workDay + "|" + appt.time + "|" + (appt.pet || "") + "|" + appt.service;
    li.tabIndex = 0;
    li.setAttribute("role", "button");
    const paintDone = function () {
      const isDone = !!doneWork()[doneKey];
      li.classList.toggle("is-done", isDone);
      li.setAttribute("aria-pressed", isDone ? "true" : "false");
    };
    const flipDone = function () {
      const all = doneWork();
      if (all[doneKey]) delete all[doneKey]; else all[doneKey] = true;
      saveDoneWork(all);
      paintDone();
    };
    li.addEventListener("click", flipDone);
    li.addEventListener("keydown", function (e) {
      if (e.key === "Enter" || e.key === " ") { e.preventDefault(); flipDone(); }
    });
    const time = document.createElement("span");
    time.className = "work-time";
    time.textContent = appt.time;
    const what = document.createElement("span");
    what.className = "work-what";
    const pet = document.createElement("b");
    pet.textContent = appt.pet || "Pet not listed";
    const service = document.createElement("small");
    service.textContent = appt.personal ? "Personal · " + appt.service : appt.service;
    if (appt.personal) li.classList.add("is-personal");
    what.append(pet, service);
    li.append(time, what);
    paintDone();
    list.appendChild(li);
  });
  document.getElementById("work-none").hidden = day.schedule.length > 0;

  const snap = document.getElementById("snap-list");
  snap.innerHTML = "";
  day.snapshot.forEach(function (s) {
    const li = document.createElement("li");
    const who = document.createElement("b");
    who.textContent = s.who;
    // Working hours, or "not working" when they only have a personal appointment.
    li.append(who, s.from ? " " + s.from + " – " + s.to : " · not working");
    (s.personal || []).forEach(function (x) {
      li.append(" · Personal " + x.time + (x.pet ? " (" + x.pet + ")" : ""));
    });
    snap.appendChild(li);
  });
  document.getElementById("snap-none").hidden = day.snapshot.length > 0;
}

/* ---------------- Staff: month calendar ---------------- */

let calMonth = ""; // "2026-12" = the month showing

// Draws the month: a number on days with appointments, today and the chosen day marked.
// Tapping a day shows that day's schedule underneath.
function showMonth() {
  const work = returning && returning.staff && returning.staff.work;
  if (!work) return;
  if (!calMonth) calMonth = workDay.slice(0, 7);
  const y = Number(calMonth.slice(0, 4));
  const m = Number(calMonth.slice(5, 7));
  const first = new Date(y, m - 1, 1);
  document.getElementById("month-title").textContent =
    first.toLocaleDateString("en-CA", { month: "long", year: "numeric" });
  document.getElementById("month-prev").disabled = calMonth <= work.date.slice(0, 7);
  document.getElementById("month-next").disabled = calMonth >= work.last.slice(0, 7);

  const grid = document.getElementById("month-grid");
  grid.innerHTML = "";
  ["S", "M", "T", "W", "T", "F", "S"].forEach(function (d) {
    const h = document.createElement("span");
    h.className = "month-dow";
    h.textContent = d;
    grid.appendChild(h);
  });
  for (let i = 0; i < first.getDay(); i++) grid.appendChild(document.createElement("span"));
  const daysInMonth = new Date(y, m, 0).getDate();
  for (let d = 1; d <= daysInMonth; d++) {
    const date = calMonth + "-" + String(d).padStart(2, "0");
    const day = work.days && work.days[date];
    const count = day ? day.schedule.length : 0;
    const b = document.createElement("button");
    b.type = "button";
    b.className = "month-day" + (count ? " has-appts" : "") + (date === work.date ? " is-today" : "") +
      (date === workDay ? " is-chosen" : "");
    b.disabled = date < work.date || date > work.last;
    const num = document.createElement("span");
    num.textContent = d;
    b.appendChild(num);
    if (count) {
      const dot = document.createElement("small");
      dot.textContent = count;
      b.appendChild(dot);
      b.setAttribute("aria-label", d + ": " + count + " appointment" + (count === 1 ? "" : "s"));
    }
    b.addEventListener("click", function () {
      workDay = date;
      showWork();
      document.querySelector(".day-nav").scrollIntoView({ behavior: "smooth", block: "start" });
    });
    grid.appendChild(b);
  }
}

function moveMonth(n) {
  const y = Number(calMonth.slice(0, 4));
  const m = Number(calMonth.slice(5, 7)) - 1 + n;
  const d = new Date(y, m, 1);
  calMonth = d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0");
  showMonth();
}
document.getElementById("staff-signout").addEventListener("click", function () {
  forgetStaff();
  forgetClient();
  location.href = location.pathname;
});
document.getElementById("client-signout").addEventListener("click", function () {
  forgetClient();
  saveAuth(null);
  location.href = location.pathname;
});
document.getElementById("month-prev").addEventListener("click", function () { moveMonth(-1); });
document.getElementById("month-next").addEventListener("click", function () { moveMonth(1); });

document.getElementById("day-prev").addEventListener("click", function () { workDay = shiftDate(workDay, -1); showWork(); });
document.getElementById("day-next").addEventListener("click", function () { workDay = shiftDate(workDay, 1); showWork(); });

/* ---------------- Staff: NOTES ---------------- */

function showNotes() {
  const notes = (returning && returning.staff && returning.staff.notes) || [];
  const list = document.getElementById("staff-notes-list");
  list.innerHTML = "";
  notes.forEach(function (note) {
    const li = document.createElement("li");
    li.className = "note-item";
    const text = document.createElement("span");
    text.className = "note-text";
    const message = document.createElement("span");
    message.textContent = note.message;
    const meta = document.createElement("small");
    meta.textContent = note.from + " · " + note.when;
    text.append(message, meta);
    const button = document.createElement("button");
    button.type = "button";
    button.className = "done-button";
    button.textContent = "DONE";
    button.addEventListener("click", async function () {
      button.disabled = true;
      const result = await postToSheet({ type: "staff note done", code: LINK_CODE, row: note.row, key: note.key });
      if (result.notes) { returning.staff.notes = result.notes; showNotes(); }
      else button.disabled = false;
    });
    li.append(text, button);
    list.appendChild(li);
  });
  document.getElementById("staff-notes-none").hidden = notes.length > 0;
}

document.getElementById("note-form").addEventListener("submit", async function (event) {
  event.preventDefault();
  const box = document.getElementById("note-text");
  const button = event.target.querySelector('button[type="submit"]');
  const error = document.getElementById("note-error");
  if (!box.value.trim()) return;
  button.disabled = true;
  error.hidden = true;
  const result = await postToSheet({ type: "staff note", code: LINK_CODE, message: box.value });
  if (result.ok && result.notes) {
    returning.staff.notes = result.notes;
    box.value = "";
    showNotes();
  } else {
    error.hidden = false;
  }
  button.disabled = false;
});

/* ---------------- Staff 2: NOTIFICATIONS page ---------------- */

const ALERT_GROUPS = [
  ["urgent", "Nothing urgent. 🎉"],
  ["due", "All caught up!"],
  ["requests", "No open requests."],
  ["upcoming", "Nothing in the next 7 days."],
  ["later", "No other tasks."],
];

// The red number on the bell: Do now + Due today.
function updateAlertCount() {
  const badge = document.getElementById("alert-count");
  const alerts = returning && returning.staff && returning.staff.alerts;
  const count = alerts ? alerts.urgent.length + alerts.due.length : 0;
  badge.textContent = count > 99 ? "99+" : String(count);
  badge.hidden = count === 0;
}

function showAlerts() {
  const alerts = returning && returning.staff && returning.staff.alerts;
  if (!alerts) return;
  ALERT_GROUPS.forEach(function (group) {
    const list = document.getElementById("alerts-" + group[0]);
    list.innerHTML = "";
    const items = alerts[group[0]] || [];
    if (!items.length) {
      const empty = document.createElement("li");
      empty.className = "alert-empty";
      empty.textContent = group[1];
      list.appendChild(empty);
    }
    items.forEach(function (item) {
      const li = document.createElement("li");
      li.className = "alert-item";
      const text = document.createElement("span");
      text.className = "alert-text";
      const title = document.createElement("b");
      title.textContent = item.title;
      const detail = document.createElement("small");
      detail.textContent = item.detail;
      text.append(title, detail);
      li.appendChild(text);
      if (item.done) {
        const button = document.createElement("button");
        button.type = "button";
        button.className = "done-button";
        button.textContent = "DONE";
        button.addEventListener("click", function () { markDone(item.done, button); });
        li.appendChild(button);
      }
      list.appendChild(li);
    });
  });
  updateAlertCount();
}

// DONE: tells the sheet, then shows the fresh list it sends back.
async function markDone(done, button) {
  button.disabled = true;
  button.textContent = "…";
  document.getElementById("alerts-error").hidden = true;
  const result = await postToSheet({ type: "staff done", code: LINK_CODE, kind: done.kind, row: done.row, key: done.key });
  if (result.alerts) {
    returning.staff.alerts = result.alerts; // also refreshes if the sheet changed meanwhile
    showAlerts();
  }
  if (!result.ok) {
    document.getElementById("alerts-error").hidden = false;
    button.disabled = false;
    button.textContent = "DONE";
  }
}

// Like sendToSheet, but gives back the sheet's whole answer.
async function postToSheet(data) {
  try {
    return await callSystem("site_post", { p: data });
  } catch (error) {
    return { ok: false };
  }
}

/* ---------------- Staff code box ---------------- */

// Opens the staff member's page the same way a personal link does.
// Accepts the code on its own, or the whole personal link pasted in.
document.getElementById("staff-login-form").addEventListener("submit", function (event) {
  event.preventDefault();
  let code = document.getElementById("staff-code").value.trim();
  const fromLink = code.match(/[?&]c=([A-Za-z0-9]+)/);
  if (fromLink) code = fromLink[1];
  code = code.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  location.href = location.pathname + "?c=" + encodeURIComponent(code) + "&staff=1";
});

// Staff stay signed in on their own phone: the code is remembered on this device,
// so tapping "Staff" (or opening the site from the home-screen icon) goes straight to WORK.
const STAFF_KEY = "crzy4k9s-staff-code";
function rememberStaff(code) {
  try { localStorage.setItem(STAFF_KEY, code); } catch (e) { /* private browsing: fine */ }
}
function rememberedStaff() {
  try { return localStorage.getItem(STAFF_KEY) || ""; } catch (e) { return ""; }
}
function forgetStaff() {
  try { localStorage.removeItem(STAFF_KEY); } catch (e) { /* fine */ }
}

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

// Builds the feed from posts.js, newest first. Each post opens when tapped.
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
  const feed = document.getElementById("feed-list");
  const kind = feedKind;
  feed.innerHTML = "";
  POSTS.slice().sort(function (a, b) { return b.date.localeCompare(a.date); })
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
      item.dataset.order = feed.children.length; // newest-first position, for when the search is cleared
      item.dataset.dog = post.tags.indexOf("Dog Grooming") !== -1 ? "1" : "";
      item.dataset.cat = post.tags.indexOf("Cat Grooming") !== -1 ? "1" : "";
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
      meta.append(title, date);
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
              target.open = true;
              target.scrollIntoView({ behavior: "smooth", block: "start" });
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
      item.appendChild(body);
      feed.appendChild(item);
    });
}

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
  ["mat", "mats", "matt", "tangl", "knot", "dreadlock", "pelt", "demat"],
  ["shave", "shav", "haircut", "clip", "cut", "cuts", "trim", "lion"],
  ["shed", "undercoat", "deshed", "fur", "hair", "coat"],
  ["nail", "claw", "dremel", "paw", "feet", "foot"],
  ["tick", "flea", "parasit", "bug", "bugs"],
  ["bath", "bathe", "shampoo", "wash", "clean"],
  ["teeth", "tooth", "dental", "breath", "brush"],
  ["ozone", "jacuzzi", "bubble"],
  ["oil", "oils", "sebum", "greas"],
  ["smell", "odour", "odor", "stink"],
  ["dandruff", "flak", "dry"],
  ["scared", "afraid", "fear", "anxious", "nervous", "worri", "stress"],
  ["puppy", "kitten", "young"],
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
    const kindOk = kind === "all" || item.dataset[kind] === "1";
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
    return terms.length ? b.score - a.score || a.item.dataset.order - b.item.dataset.order
      : a.item.dataset.order - b.item.dataset.order;
  }).forEach(function (x) { feed.appendChild(x.item); });
  document.getElementById("feed-none").hidden = shown > 0;
}
document.getElementById("feed-search").addEventListener("input", filterFeed);
document.querySelectorAll('input[name="feed-kind"]').forEach(function (r) {
  r.addEventListener("change", function () {
    feedKind = r.value; // DOGS / CATS: rebuild every post in that side's words and photos
    buildFeed();
    filterFeed();
  });
});

/* ---------------- Opening the site ---------------- */

// (The "COMING SOON" password lock was removed 2026-11-28 for the client trial.)
function unlockSite() {
  showScreen(currentScreenId());
}

/* ---------------- Start-up ---------------- */

setUpCombos();
buildFeed();
buildChips();
document.querySelectorAll("form").forEach(checkRequiredGroups);

// Answers are lost on refresh, so a refresh in the middle of the
// questions starts again at the welcome screen.
const START_SCREENS = ["screen-book", "screen-checkin", "screen-welcome", "screen-pet-type", "screen-callback", "screen-feedback", "screen-returning", "screen-work", "screen-alerts", "screen-staff-login", "screen-feed", "screen-code-login"];
if (!LINK_CODE && !location.hash && (rememberedStaff() || rememberedClient())) {
  // Opened plainly (or from the home-screen icon) on a device that remembers them.
  location.replace(location.pathname + "?c=" + encodeURIComponent(rememberedStaff() || rememberedClient()) +
    (rememberedStaff() ? "&staff=1" : "") + "#screen-returning");
} else if (LINK_CODE && !location.hash) {
  // Opened from a personal link: go straight to their appointments.
  location.replace("#screen-returning");
} else if (START_SCREENS.indexOf(currentScreenId()) === -1) {
  location.replace("#screen-welcome");
}

// Show the right screen when the page first opens.
unlockSite();
