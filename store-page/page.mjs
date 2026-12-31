// The app's page in App Store Connect: "read" looks at it, "write" fills in the draft. Only "send" sends the version to review and only "release" releases it, each on the owner's yes. It
// never publishes the privacy answers and never touches agreements, prices, countries, contacts or passwords.
// This repository is public, so the log holds only step names and answer codes. What was read is written out sealed.
import crypto from "node:crypto"; import fs from "node:fs";
const MODE = process.argv[2], HERE = new URL(".", import.meta.url).pathname, BUNDLE = "com.caocaocarteam.app";
let p8 = process.env.ASC_KEY_P8 || ""; if (!p8.includes("BEGIN")) p8 = Buffer.from(p8, "base64").toString();
const b64u = (x) => Buffer.from(x).toString("base64url");
let made = 0, tok = "";
function token() {
  const now = Math.floor(Date.now() / 1000);
  if (now - made < 600) return tok;
  const body = b64u(JSON.stringify({ alg: "ES256", kid: process.env.ASC_KEY_ID.trim(), typ: "JWT" })) + "." + b64u(JSON.stringify({ iss: process.env.ASC_ISSUER_ID.trim(), iat: now, exp: now + 1100, aud: "appstoreconnect-v1" }));
  tok = body + "." + crypto.sign("sha256", Buffer.from(body), { key: p8, dsaEncoding: "ieee-p1363" }).toString("base64url"); made = now; return tok;
}
export const report = { at: new Date().toISOString(), mode: MODE, notes: [] };
async function api(method, path, body, okay = []) {
  for (let turn = 0; ; turn++) {
    const r = await fetch("https://api.appstoreconnect.apple.com" + path, { method, headers: { Authorization: "Bearer " + token(), ...(body ? { "Content-Type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined });
    if ((r.status === 429 || r.status >= 500) && turn < 3) { await new Promise((s) => setTimeout(s, 3000 * (turn + 1))); continue; }
    const text = await r.text(); let j = null; try { j = JSON.parse(text); } catch { }
    console.log(method, path.split("?")[0].replace(/[0-9a-f-]{30,}|\d{6,}/g, "…"), r.status);
    if (r.status >= 300 && !okay.includes(r.status)) report.notes.push({ method, path: path.split("?")[0], status: r.status, errors: (j?.errors || []).map((e) => ({ code: e.code, title: e.title, detail: e.detail, at: e.source?.pointer, more: e.meta?.associatedErrors })) });
    return { ok: r.status < 300, status: r.status, j };
  }
}
const get = async (p, okay) => (await api("GET", p, null, okay)).j?.data ?? null;
const sha = (s) => s ? crypto.createHash("sha256").update(s).digest("hex").slice(0, 16) : null;
async function look() {
  const app = (await get("/v1/apps?filter[bundleId]=" + BUNDLE))?.[0]; if (!app) throw new Error("app not found");
  const out = { app: { id: app.id, ...app.attributes }, infos: [], versions: [] };
  for (const i of await get(`/v1/apps/${app.id}/appInfos?limit=10`) || []) {
    const e = { id: i.id, ...i.attributes }; out.infos.push(e);
    e.texts = (await get(`/v1/appInfos/${i.id}/appInfoLocalizations?limit=50`) || []).map((x) => ({ id: x.id, ...x.attributes }));
    e.primary = (await get(`/v1/appInfos/${i.id}/primaryCategory`, [404]))?.id ?? null; e.secondary = (await get(`/v1/appInfos/${i.id}/secondaryCategory`, [404]))?.id ?? null;
    const a = await get(`/v1/appInfos/${i.id}/ageRatingDeclaration`, [404]); e.age = a && { id: a.id, ...a.attributes };
  }
  for (const v of await get(`/v1/apps/${app.id}/appStoreVersions?limit=10`) || []) {
    const e = { id: v.id, ...v.attributes, texts: [] }; out.versions.push(e);
    const b = await get(`/v1/appStoreVersions/${v.id}/build`, [404]); e.build = b && b.attributes.version;
    for (const l of await get(`/v1/appStoreVersions/${v.id}/appStoreVersionLocalizations?limit=50`) || []) {
      const t = { id: l.id, ...l.attributes, sets: [] }; e.texts.push(t);
      for (const s of await get(`/v1/appStoreVersionLocalizations/${l.id}/appScreenshotSets?limit=50`) || [])
        t.sets.push({ id: s.id, type: s.attributes.screenshotDisplayType, pictures: (await get(`/v1/appScreenshotSets/${s.id}/appScreenshots?limit=50`) || []).map((x) => ({ id: x.id, name: x.attributes.fileName, sum: x.attributes.sourceFileChecksum, state: x.attributes.assetDeliveryState?.state, errors: x.attributes.assetDeliveryState?.errors, w: x.attributes.imageAsset?.width, h: x.attributes.imageAsset?.height })) });
    }
    // contacts, sign-in and notes: only whether they are filled in, never what they say
    const d = await get(`/v1/appStoreVersions/${v.id}/appStoreReviewDetail`, [404]);
    const A = d?.attributes || {}, full = (x) => typeof x === "string" && x.trim() !== "", tidy = (x) => full(x) && x === x.trim() && !/^[(\uff08\[<"']|[)\uff09\]>"']$/.test(x) && !/type it here/i.test(x);
    const who = (x) => { x = String(x || "").trim().toLowerCase(); return x ? sha(x.includes("@") ? x : x.replace(/\D/g, "").slice(-8)) : null; };      // to compare with the account, not to read
    const N = A.notes || "", at = N.lastIndexOf("DRIVER TEST ACCOUNT"), tail = at < 0 ? "" : N.slice(at), line = (k) => tail.match(new RegExp("^\\s*" + k + "\\s*[:\uff1a][ \\t]*(.*)$", "im"))?.[1]?.replace(/\r$/, "") ?? null;
    const edge = (x) => x == null || x === "" ? "empty" : [x[0], x.at(-1)].map((c) => /[(\uff08)\uff09]/.test(c) ? "round bracket" : /[\[\]<>"'\u201c\u201d]/.test(c) ? "other mark" : /\s/.test(c) ? "space" : "fine");
    const dl = line("Login"), dp = line("Password");
    e.review = d && { id: d.id, contact: { first: full(A.contactFirstName), last: full(A.contactLastName), phone: /^\+\d[\d\s-]{7,}$/.test((A.contactPhone || "").trim()), phoneFilled: full(A.contactPhone), email: /^\S+@\S+\.\S+$/.test((A.contactEmail || "").trim()) }, needed: A.demoAccountRequired,
      passenger: { login: full(A.demoAccountName), loginTidy: tidy(A.demoAccountName), who: who(A.demoAccountName), password: full(A.demoAccountPassword), passwordTidy: tidy(A.demoAccountPassword), longEnough: (A.demoAccountPassword || "").length >= 8 },
      driver: { heading: at >= 0, loginEdges: edge(dl), passwordEdges: edge(dp), lines: tail.split("\n").filter((x) => x.trim()).length, login: full(dl), loginTidy: tidy(dl), who: who(dl), password: full(dp), passwordTidy: tidy(dp), longEnough: (dp || "").length >= 8 },
      stillToType: N.split("(type it here)").length - 1, notes: N.length, startSum: sha(at < 0 ? N : N.slice(0, at)),
      files: (await get(`/v1/appStoreReviewDetails/${d.id}/appStoreReviewAttachments?limit=10`, [404]) || []).map((x) => ({ name: x.attributes.fileName, size: x.attributes.fileSize, state: x.attributes.assetDeliveryState?.state, errors: x.attributes.assetDeliveryState?.errors })) };
  }
  const price = await api("GET", `/v1/apps/${app.id}/appPriceSchedule`, null, [404]); out.priceSet = price.ok && !!price.j?.data;
  if (out.priceSet) { const m = await api("GET", `/v1/appPriceSchedules/${price.j.data.id}/manualPrices?include=appPricePoint,territory&limit=20`, null, [404]); out.prices = (m.j?.included || []).map((x) => ({ type: x.type, id: x.type === "territories" ? x.id : undefined, price: x.attributes?.customerPrice })); }
  const av = await api("GET", `/v1/apps/${app.id}/appAvailabilityV2`, null, [404]); out.countriesSet = av.ok && !!av.j?.data;
  if (out.priceSet) out.base = (await get(`/v1/appPriceSchedules/${price.j.data.id}/baseTerritory`, [404]))?.id ?? null;
  if (out.countriesSet) { out.newOnes = av.j.data.attributes.availableInNewTerritories; const t = await get(`/v2/appAvailabilities/${av.j.data.id}/territoryAvailabilities?include=territory&limit=200`) || []; out.listed = t.length; out.open = t.filter((x) => x.attributes.available).map((x) => ({ where: x.relationships?.territory?.data?.id, says: x.attributes.contentStatuses, preorder: x.attributes.preOrderEnabled })); }
  out.builds = (await get(`/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=5`) || []).map((x) => ({ v: x.attributes.version, up: x.attributes.uploadedDate, state: x.attributes.processingState, expired: x.attributes.expired, enc: x.attributes.usesNonExemptEncryption }));
  // only to look: has anything been sent to review, and can the privacy answers be seen with this key
  out.sent = (await get(`/v1/reviewSubmissions?filter[app]=${app.id}&limit=10`, [400, 403, 404]) || []).map((x) => ({ state: x.attributes.state, when: x.attributes.submittedDate }));
  const pr = await api("GET", `/v1/apps/${app.id}/dataUsages?limit=200`, null, [400, 401, 403, 404]); out.privacy = { status: pr.status, count: pr.j?.data?.length ?? null };
  return out;
}
function seal(o) {
  const k = crypto.randomBytes(32), iv = crypto.randomBytes(12), c = crypto.createCipheriv("aes-256-gcm", k, iv), d = Buffer.concat([c.update(JSON.stringify(o)), c.final()]);
  const w = crypto.publicEncrypt({ key: fs.readFileSync(HERE + "reader.pem"), oaepHash: "sha256" }, k);
  fs.writeFileSync("sealed.txt", [w, iv, c.getAuthTag(), d].map((x) => x.toString("base64")).join("."));
}
let bad = 0;
try {
  report.before = await look();
  if (MODE === "sale") { const { sale } = await import("./sale.mjs"); await sale({ api, get, report }); report.after = await look(); }
  if (MODE === "build") { const { build } = await import("./build.mjs"); await build({ api, get, report }); report.after = await look(); }
  if (MODE === "send") { const { send } = await import("./send.mjs"); await send({ api, get, report }); await new Promise((s) => setTimeout(s, 5000)); report.after = await look(); }
  if (MODE === "release") { const { release } = await import("./release.mjs"); await release({ api, get, report }); await new Promise((s) => setTimeout(s, 8000)); report.after = await look(); }
  if (MODE === "write") { const { write } = await import("./write.mjs"); await write({ api, get, report, sha, HERE }); report.after = await look(); }
} catch (e) { bad = 1; report.notes.push({ stopped: String(e?.message || e).slice(0, 300) }); console.log("stopped early"); }
seal(report); console.log("refused steps:", report.notes.length); process.exit(bad);
