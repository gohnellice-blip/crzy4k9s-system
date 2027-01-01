// Crzy4k9s & Cats 2: the texting helper (Supabase Edge Function "quo").
//
// Two jobs:
//   1. {"action":"send-due"}  -> sends the texts that are waiting (called every 5 minutes,
//                                and right after staff send one). Safe to call any time:
//                                it only ever sends what's due, once.
//   2. A POST from Quo (webhook) -> saves client replies, STOP/START, delivered/failed.
//
// Secrets (Supabase -> Edge Functions -> Secrets), never in GitHub:
//   QUO_API_KEY          the key from Quo -> Settings -> API
//   QUO_WEBHOOK_SECRET   the webhook's signing secret from Quo
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
//
// Deploy with "Verify JWT" OFF (Quo can't send a Supabase login). Webhooks are checked
// with Quo's signature instead; a call without one can only trigger "send-due".

import { createClient } from "jsr:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const QUO_API = "https://api.openphone.com/v1/messages";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

// ---------- 1. Send what's due ----------
// Quo takes up to 10 requests a second. When many texts go at once (the heads-up text), it answers 429
// ("slow down") and the text was NOT sent, so it's safe to wait a little and try the same one again.
async function postToQuo(key: string, body: string): Promise<Response> {
  for (let wait = 1000; ; wait *= 2) {
    const r = await fetch(QUO_API, {
      method: "POST",
      headers: { "Authorization": key, "Content-Type": "application/json" },
      body,
    });
    if (r.status !== 429 || wait > 8000) return r;
    await r.body?.cancel();
    await new Promise((done) => setTimeout(done, wait + Math.random() * 1000));
  }
}

async function sendDue() {
  const key = Deno.env.get("QUO_API_KEY");
  if (!key) return { sent: 0, failed: 0, note: "QUO_API_KEY is not set" };
  const { data: due, error } = await db.rpc("texts_take_due", { p_limit: 20 });
  if (error) throw new Error(error.message);
  let sent = 0, failed = 0;
  for (const t of due ?? []) {
    try {
      const r = await postToQuo(key, JSON.stringify({ content: t.body, from: t.sender, to: [t.phone] }));
      const out = await r.json().catch(() => ({}));
      if (r.ok) {
        await db.rpc("texts_mark", { p_id: t.id, p_ok: true, p_quo_id: out?.data?.id ?? null });
        sent++;
      } else {
        const plain: Record<number, string> = {
          401: "Quo didn't accept the key (check QUO_API_KEY)",
          402: "Quo is out of texting credit: top up in Quo billing",
          403: "Quo refused: check the plan is active and the number allows texting",
          429: "Quo asked us to slow down: try again in a minute",
        };
        const why = plain[r.status] || out?.message || out?.errors?.[0]?.message || `Quo said ${r.status}`;
        await db.rpc("texts_mark", { p_id: t.id, p_ok: false, p_error: why });
        failed++;
      }
    } catch (e) {
      await db.rpc("texts_mark", { p_id: t.id, p_ok: false, p_error: String(e) });
      failed++;
    }
  }
  return { sent, failed };
}

// ---------- 2. Webhook from Quo ----------
function b64ToBytes(s: string) {
  const bin = atob(s);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}
async function hmacB64(keyBytes: Uint8Array, text: string) {
  const k = await crypto.subtle.importKey("raw", keyBytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(text)));
  return btoa(String.fromCharCode(...sig));
}
function sameText(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
// Accepts both of Quo's signature styles (new "webhook-signature" and older "openphone-signature").
async function signedByQuo(req: Request, raw: string) {
  const secret = Deno.env.get("QUO_WEBHOOK_SECRET");
  if (!secret) return false;
  const keyBytes = b64ToBytes(secret.replace(/^whsec_/, "").trim());
  const now = Date.now();
  const id = req.headers.get("webhook-id");
  const ts = req.headers.get("webhook-timestamp");
  const sigs = req.headers.get("webhook-signature");
  if (id && ts && sigs) {
    if (Math.abs(now - Number(ts) * 1000) > 5 * 60 * 1000) return false;
    const want = await hmacB64(keyBytes, `${id}.${ts}.${raw}`);
    return sigs.split(" ").some((s) => sameText(s.replace(/^v1,/, ""), want));
  }
  const legacy = req.headers.get("openphone-signature");
  if (legacy) {
    for (const part of legacy.split(",")) {
      const [, , t, sig] = part.trim().split(";");
      if (!t || !sig) continue;
      const ms = t.length > 11 ? Number(t) : Number(t) * 1000;
      if (Math.abs(now - ms) > 5 * 60 * 1000) continue;
      if (sameText(sig, await hmacB64(keyBytes, `${t}.${raw}`))) return true;
    }
  }
  return false;
}

async function handleEvent(ev: any) {
  const type: string = ev?.type ?? "";
  // New style: data.resource + data.context; older style: data.object.
  const res = ev?.data?.resource ?? ev?.data?.object ?? {};
  const ctx = ev?.data?.context ?? {};
  const id: string | null = res.id ?? null;
  if (type === "message.received") {
    const from = ctx.senderIdentifier ?? res.from ?? null;
    const text = res.text ?? res.body ?? "";
    await db.rpc("texts_incoming", { p_from: from, p_body: text, p_quo_id: id, p_at: res.createdAt ?? null });
    // Photos/files they sent: keep the links so they show on the staff Texts screen.
    const media = (Array.isArray(res.media) ? res.media : [])
      .map((m: any) => ({ url: m?.url ?? null, type: m?.type ?? m?.contentType ?? null }))
      .filter((m: any) => typeof m.url === "string" && m.url.startsWith("https://"));
    if (id && media.length) await db.rpc("texts_media", { p_quo_id: id, p_media: media });
  } else if (type === "message.delivered") {
    // Every text that goes out from the Quo number: ours get marked delivered; ones typed in the
    // Quo app (or Quo's own auto-texts) are saved in the client's thread (texts_outgoing).
    const to: string[] = ctx.recipientIdentifiers ?? (Array.isArray(res.to) ? res.to : res.to ? [res.to] : []);
    if (id && to.length === 1) {
      await db.rpc("texts_outgoing", { p_to: to[0], p_body: res.text ?? res.body ?? "", p_quo_id: id, p_at: res.createdAt ?? null });
    } else if (id) {
      await db.rpc("texts_status", { p_quo_id: id, p_status: "delivered" });
    }
  } else if (type === "message.failed" || type === "message.undelivered") {
    if (id) await db.rpc("texts_status", { p_quo_id: id, p_status: "failed", p_error: res.errorMessage ?? res.error ?? type });
  } else if (type === "call.missed" || type === "call.completed") {
    // A call nobody answered becomes a "Missed call" note for staff. Answered calls and our own calls are skipped.
    const missed = type === "call.missed"
      || (res.direction === "incoming" && ["unanswered", "abandoned", "missed", "no-answer"].includes(res.status));
    if (!id || !missed || (res.direction && res.direction !== "incoming")) return;
    await db.rpc("calls_incoming", { p_call_id: id, p_from: callerOf(res, ctx), p_kind: "missed", p_at: res.createdAt ?? null });
  } else if (type === "call.voicemail.completed") {
    // The voicemail of a missed call: the note gets Quo's transcript (when it has one).
    const callId = res.callId ?? res.call_id ?? null;
    if (!callId) return;
    await db.rpc("calls_incoming", {
      p_call_id: callId, p_from: res.from ?? callerOf(res, ctx), p_kind: "voicemail", p_at: res.createdAt ?? null,
      p_transcript: typeof res.transcript === "string" ? res.transcript : null,
      p_url: typeof res.recordingUrl === "string" && res.recordingUrl.startsWith("https://") ? res.recordingUrl : null,
      p_seconds: Number.isFinite(res.duration) ? Math.round(res.duration) : null,
    });
  }
}

// The client's number on a call event: the "external" participant, or the call's "from".
function callerOf(res: any, ctx: any): string | null {
  const ext = ctx?.participants?.external ?? res?.participants?.external;
  if (typeof ext === "string") return ext;
  if (Array.isArray(ext) && ext.length) return typeof ext[0] === "string" ? ext[0] : ext[0]?.phoneNumber ?? ext[0]?.identifier ?? null;
  if (ext && typeof ext === "object") return ext.phoneNumber ?? ext.identifier ?? null;
  return res?.from ?? null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: true, hello: "Crzy4k9s texting helper" });
  const raw = await req.text();
  try {
    const isQuo = req.headers.has("webhook-signature") || req.headers.has("openphone-signature");
    if (isQuo) {
      if (!(await signedByQuo(req, raw))) return json({ error: "bad signature" }, 401);
      await handleEvent(JSON.parse(raw));
      return json({ ok: true });
    }
    let body: any = {};
    try { body = JSON.parse(raw || "{}"); } catch { /* empty */ }
    if (body.action === "send-due") return json(await sendDue());
    return json({ error: "unknown request" }, 400);
  } catch (e) {
    console.error(e);
    return json({ error: String(e) }, 500);
  }
});
