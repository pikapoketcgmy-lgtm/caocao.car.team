// Checks apple.ts without Apple:  node --experimental-strip-types server/push/apple-test.ts
import { generateKeyPairSync, verify } from "node:crypto";
import { appleProof, appleRequest, sendApple } from "./apple.ts";
let n = 0;
const must = (ok: unknown, what: string) => { if (!ok) { console.error("FAIL: " + what); process.exit(1); } n++; console.log("ok  " + what); };
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
const p8 = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const key = { p8, keyId: "KEY1234567", teamId: "TEAM123456" };
const alert = { title: "新订单", body: "x", ttl: 20, tag: "ride", ring: true, urgent: true };
const address = "https://api.push.apple.com/3/device/" + "ab".repeat(32);

const now = 1_800_000_000_000, proof = await appleProof(key, now);
const [h, c, s] = proof.split(".");
const read = (x: string) => JSON.parse(Buffer.from(x, "base64url").toString());
must(read(h).alg === "ES256" && read(h).kid === key.keyId && read(c).iss === key.teamId && read(c).iat === now / 1000, "the proof names the key and the team");
must(verify("sha256", Buffer.from(h + "." + c), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url")), "and its signature is right");
must(await appleProof(key, now + 39 * 60000) === proof && await appleProof(key, now + 41 * 60000) !== proof, "it is used again for 40 minutes, then renewed");
must((await appleProof({ ...key, keyId: "KEY7654321", p8: p8.replace(/\n/g, "\\n") }, now)).split(".").length === 3, "a key pasted with \\n in place of line ends works too");
const r = appleRequest(proof, alert, now) as any, body = JSON.parse(r.body);
must(r.headers["apns-expiration"] === String(now / 1000 + 20) && r.headers["apns-topic"] === "com.caocaocarteam.app" && body.aps.sound === "ring.wav" && body.aps["interruption-level"] === "time-sensitive" && body.aps.alert.title === "新订单", "a new request rings, for 20 seconds");
const soft = JSON.parse((appleRequest(proof, { ...alert, ring: false, urgent: false }) as any).body);
must(soft.aps.sound === "default" && soft.aps["interruption-level"] === "active", "a message makes the ordinary sound");
const answer = (status: number, reason?: string) => (async () => new Response(reason ? JSON.stringify({ reason }) : null, { status })) as unknown as typeof fetch;
must(await sendApple(address, key, alert, answer(200)) === "sent", "accepted: sent");
must(await sendApple(address, key, alert, answer(410, "Unregistered")) === "gone" && await sendApple(address, key, alert, answer(400, "BadDeviceToken")) === "gone", "an address Apple no longer knows is forgotten");
must(await sendApple(address, key, alert, answer(403, "InvalidProviderToken")) === "failed" && await sendApple(address, key, alert, answer(500)) === "failed", "any other trouble keeps the address");
let asked = 0;
must(await sendApple("https://api.push.apple.com.example.com/3/device/" + "ab".repeat(32), key, alert, (async () => { asked++; return new Response(null, { status: 200 }); }) as any) === "failed" && asked === 0, "nothing is ever sent to another address");
console.log("ALL PASSED (" + n + " checks)");
