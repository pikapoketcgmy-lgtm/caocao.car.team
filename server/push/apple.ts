// Alerts to the iPhone app, sent straight through Apple (APNs). Browsers get theirs through web push, in index.ts.
// The key comes from the project's secrets APNS_KEY_P8, APNS_KEY_ID and APPLE_TEAM_ID; without them these alerts are skipped.
export const APP_ID = "com.caocaocarteam.app";
// How the app's address for alerts is kept in push_subs: as the web address the alert is posted to.
export const APPLE = /^https:\/\/api\.push\.apple\.com\/3\/device\/[0-9a-f]{64,200}$/;

export type AppleKey = { p8: string; keyId: string; teamId: string };
export type Alert = { title: string; body: string; ttl: number; tag: string; ring: boolean; urgent: boolean };

const b64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const utf8 = (s: string) => new TextEncoder().encode(s);

// Apple wants the same proof used for 20 to 60 minutes, not a new one each time.
let kept: { proof: string; at: number; keyId: string } | null = null;
export async function appleProof(k: AppleKey, now = Date.now()): Promise<string> {
  if (kept && kept.keyId === k.keyId && now - kept.at < 40 * 60000) return kept.proof;
  const der = Uint8Array.from(atob(k.p8.replace(/-----[^-]+-----/g, "").replace(/\\n|\s/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const head = b64url(utf8(JSON.stringify({ alg: "ES256", kid: k.keyId }))) + "." + b64url(utf8(JSON.stringify({ iss: k.teamId, iat: Math.floor(now / 1000) })));
  const signed = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8(head)));
  kept = { proof: head + "." + b64url(signed), at: now, keyId: k.keyId };
  return kept.proof;
}

export function appleRequest(proof: string, a: Alert, now = Date.now()): RequestInit {
  return {
    method: "POST",
    headers: {
      "authorization": "bearer " + proof,
      "apns-topic": APP_ID,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-expiration": String(Math.floor(now / 1000) + a.ttl),
      "apns-collapse-id": a.tag,
      "content-type": "application/json",
    },
    body: JSON.stringify({
      aps: { alert: { title: a.title, body: a.body }, sound: a.ring ? "ring.wav" : "default", "interruption-level": a.urgent ? "time-sensitive" : "active" },
      tag: a.tag,
    }),
  };
}

// "sent", "gone" (the app was removed, or the address is not this app's: forget it) or "failed"
export async function sendApple(endpoint: string, k: AppleKey, a: Alert, post: typeof fetch = fetch): Promise<"sent" | "gone" | "failed"> {
  if (!APPLE.test(endpoint)) return "failed";
  const res = await post(endpoint, appleRequest(await appleProof(k), a));
  if (res.status === 200) { await res.body?.cancel(); return "sent"; }
  const why = await res.json().then((d: any) => String(d?.reason ?? ""), () => "");
  if (res.status === 410 || why === "BadDeviceToken" || why === "DeviceTokenNotForTopic" || why === "Unregistered") return "gone";
  if (why === "ExpiredProviderToken") kept = null;
  console.error("Apple did not take the alert", res.status, why);
  return "failed";
}

// Is the key right? Posts to an address no phone has: if Apple complains only about the address, it accepted the key.
export async function checkApple(k: AppleKey, post: typeof fetch = fetch): Promise<{ ready: boolean; why: string }> {
  if (!k.p8 || !k.keyId || !k.teamId) return { ready: false, why: "NotSet:" + [k.p8 ? "" : "APNS_KEY_P8", k.keyId ? "" : "APNS_KEY_ID", k.teamId ? "" : "APPLE_TEAM_ID"].filter(Boolean).join(",") };
  let proof: string;
  try { proof = await appleProof(k); } catch (_e) { return { ready: false, why: "APNS_KEY_P8 is not a whole key file" }; }
  try {
    const res = await post("https://api.push.apple.com/3/device/" + "0".repeat(64), appleRequest(proof, { title: "", body: "", ttl: 0, tag: "check", ring: false, urgent: false }));
    const why = await res.json().then((d: any) => String(d?.reason ?? ""), () => "");
    return why === "BadDeviceToken" ? { ready: true, why: "" } : { ready: false, why: why || "status " + res.status };
  } catch (e) { return { ready: false, why: "no answer from Apple: " + String((e as Error)?.message ?? e).slice(0, 80) }; }
}
