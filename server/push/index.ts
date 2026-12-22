// Caocao Car Team: push notifications to phones ("your driver has arrived"), also when the app is closed.
//   GET  /push/key                      -> {key}   the public key a browser needs to sign up for notifications
//   GET  /push/app                      -> forwards to the driver app's download page (a link the app opens in the phone's browser)
//   GET  /push/apple                    -> {ready, why}  whether Apple accepts the key for the iPhone app's alerts (asked at most every 10 minutes)
//   POST /push   {ride_id, event}       -> {sent}  (logged in) news about a ride, for the other person on it:
//                                                  offer, accepted, arrived, cancelled, chat, call
//   POST /push   {event:"test"}         -> {sent}  (logged in) a test notification to the caller's own phones
// The caller only says that something happened. Whether it really did, who should hear of it and at which
// addresses is decided by the database (push_targets), and the words are written here, so nobody can send
// anybody a message of their own making.
import { createClient } from "jsr:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";
import { APPLE, checkApple, sendApple } from "./apple.ts";

const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
// The iPhone app's alerts: a key from the company's Apple developer account.
const APPLE_KEY = { p8: Deno.env.get("APNS_KEY_P8") ?? "", keyId: Deno.env.get("APNS_KEY_ID") ?? "", teamId: Deno.env.get("APPLE_TEAM_ID") ?? "" };
const SITE = "https://caocaocarteam.com/";
const EVENTS = ["offer", "accepted", "arrived", "cancelled", "chat", "call", "test"];
const admin = createClient(SB_URL, SERVICE, { auth: { persistSession: false } });
// Only the company's own website may call this from a browser.
const SITES = ["https://caocaocarteam.com", "https://www.caocaocarteam.com"];
const cors: Record<string, string> = {
  "Access-Control-Allow-Origin": SITES[0],
  "Vary": "Origin",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });

// The key pair that proves to the phone makers' push services that a notification comes from this server.
// Made here once and kept in the database's server-only store.
let vapid: { publicKey: string; privateKey: string } | null = null;
async function keys() {
  if (vapid) return vapid;
  let stored = (await admin.rpc("server_secret_get", { p_name: "vapid" })).data as string | null;
  if (!stored) {
    const made = webpush.generateVAPIDKeys();
    stored = (await admin.rpc("server_secret_keep", { p_name: "vapid", p_value: JSON.stringify({ publicKey: made.publicKey, privateKey: made.privateKey }) })).data as string;
  }
  vapid = JSON.parse(stored!);
  return vapid!;
}

let checked: { at: number; said: Promise<{ ready: boolean; why: string }> } | null = null;

const short = (s: unknown, n = 60) => { const x = String(s ?? "").split(",")[0].trim(); return x.length > n ? x.slice(0, n - 1) + "…" : x; };

// The push services of the phone and browser makers: notifications are sent to these and nowhere else.
const PUSH_HOSTS = /^(fcm\.googleapis\.com|android\.googleapis\.com|updates\.push\.services\.mozilla\.com|[a-z0-9-]+\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com|[a-z0-9.-]+\.push\.samsungosp\.com)$/i;
function pushAddress(endpoint: unknown): boolean {
  try { const u = new URL(String(endpoint)); return u.protocol === "https:" && !u.port && PUSH_HOSTS.test(u.hostname); } catch (_e) { return false; }
}

// The words of each notification, in the language the receiving phone uses.
function words(event: string, t: any, zh: boolean): { title: string; body: string; ttl: number } {
  const toDriver = !!t.to_driver;
  switch (event) {
    case "offer": return zh ? { title: "新订单", body: "上车点：" + short(t.pickup) + " → " + short(t.dest) + "。请马上打开应用接单。", ttl: 20 }
                            : { title: "New ride request", body: short(t.pickup) + " → " + short(t.dest) + ". Open the app now to accept.", ttl: 20 };
    case "accepted": return zh ? { title: "司机已接单", body: "司机正在前来上车点。", ttl: 300 } : { title: "Your driver is on the way", body: "A driver accepted your ride and is heading to the pickup.", ttl: 300 };
    case "arrived": return zh ? { title: "司机已到达", body: "司机已在上车点等你，请尽快前往。", ttl: 600 } : { title: "Your driver has arrived", body: "Your driver is waiting at the pickup point. Please go there now.", ttl: 600 };
    case "cancelled":
      if (toDriver) return zh ? { title: "乘客取消了订单", body: "这趟行程已取消。", ttl: 600 } : { title: "The passenger cancelled", body: "This ride has been cancelled.", ttl: 600 };
      if (t.noshow) return zh ? { title: "行程已取消", body: "司机等候太久，行程已取消，并收取了取消费。", ttl: 600 } : { title: "Your ride was cancelled", body: "The driver waited too long and cancelled. The cancellation fee applies.", ttl: 600 };
      return zh ? { title: "司机取消了订单", body: "请打开应用重新叫车。", ttl: 600 } : { title: "The driver cancelled", body: "Please open the app and book again.", ttl: 600 };
    case "chat": return zh ? { title: toDriver ? "乘客发来消息" : "司机发来消息", body: "打开应用查看。", ttl: 600 } : { title: toDriver ? "Message from your passenger" : "Message from your driver", body: "Open the app to read it.", ttl: 600 };
    case "call": return zh ? { title: toDriver ? "乘客来电" : "司机来电", body: "打开应用接听。", ttl: 30 } : { title: toDriver ? "Your passenger is calling" : "Your driver is calling", body: "Open the app to answer.", ttl: 30 };
    default: return zh ? { title: "通知已开启", body: "曹操车队的通知可以送到这部手机。", ttl: 120 } : { title: "Notifications are on", body: "Caocao Car Team can reach this phone.", ttl: 120 };
  }
}

Deno.serve(async (req: Request) => {
  const path = new URL(req.url).pathname.replace(/\/+$/, "");
  try {
    { const o = req.headers.get("Origin") ?? ""; cors["Access-Control-Allow-Origin"] = SITES.includes(o) ? o : SITES[0]; }
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    if (req.method === "GET" && path.endsWith("/key")) return json({ key: (await keys()).publicKey });
    if (req.method === "GET" && path.endsWith("/app")) return new Response(null, { status: 302, headers: { Location: SITE + "driver/", "Cache-Control": "no-store" } });
    if (req.method === "GET" && path.endsWith("/apple")) {
      if (!checked || Date.now() - checked.at > 600000) checked = { at: Date.now(), said: checkApple(APPLE_KEY) };
      return json(await checked.said);
    }
    if (req.method !== "POST") return json({ error: "NOT_FOUND" }, 404);

    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const who = token ? await admin.auth.getUser(token) : null;
    if (!who || who.error || !who.data.user) return json({ error: "LOGIN" }, 401);
    const input = await req.json().catch(() => ({}));
    const event = String(input.event ?? "");
    if (!EVENTS.includes(event)) return json({ error: "BAD_EVENT" }, 400);
    const rideId = event === "test" ? null : String(input.ride_id ?? "");
    if (rideId !== null && !/^[0-9a-f-]{36}$/i.test(rideId)) return json({ error: "BAD_RIDE" }, 400);

    const found = await admin.rpc("push_targets", { p_user: who.data.user.id, p_ride_id: rideId, p_event: event });
    if (found.error) { console.error("push_targets failed", found.error.message); return json({ error: "SERVER" }, 500); }
    const t = found.data as any;
    const subs: any[] = (t && Array.isArray(t.subs) ? t.subs : []).filter((s: any) => pushAddress(s?.endpoint));
    if (!subs.length) return json({ sent: 0 });

    const k = await keys();
    let sent = 0;
    await Promise.all(subs.map(async (s) => {
      const w = words(event, t, s.lang === "zh");
      const tag = event === "chat" ? "chat" : event === "test" ? "test" : "ride";
      const urgent = event === "offer" || event === "call" || event === "arrived";
      try {
        if (APPLE.test(s.endpoint)) {
          if (!APPLE_KEY.p8 || !APPLE_KEY.keyId || !APPLE_KEY.teamId) { console.error("push: the Apple key is not set, so the iPhone app gets no alerts"); return; }
          const got = await sendApple(s.endpoint, APPLE_KEY, { title: w.title, body: w.body, ttl: w.ttl, tag, ring: event === "offer" || event === "call", urgent });
          if (got === "sent") sent++;
          else if (got === "gone") await admin.rpc("push_gone", { p_endpoint: s.endpoint });
          return;
        }
        const payload = JSON.stringify({ title: w.title, body: w.body, tag, url: SITE, ring: urgent });
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload,
          { vapidDetails: { subject: "mailto:support@caocaocarteam.com", publicKey: k.publicKey, privateKey: k.privateKey }, TTL: w.ttl, urgency: "high" });
        sent++;
      } catch (e) {
        const code = (e as any)?.statusCode;
        // the phone no longer wants them (notifications switched off, browser data cleared): forget the address
        if (code === 404 || code === 410) await admin.rpc("push_gone", { p_endpoint: s.endpoint });
        else console.error("push not delivered", event, code ?? String((e as Error)?.message ?? e));
      }
    }));
    console.log("push", event, "to", subs.length, "sent", sent);
    return json({ sent });
  } catch (e) {
    console.error("push failed", String((e as Error)?.message ?? e));
    return json({ error: "SERVER" }, 500);
  }
});
