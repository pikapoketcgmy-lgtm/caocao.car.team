// Caocao Car Team: the one server with a fixed address, which the payment company (LinkPay) has on its list.
// It does one thing: pass requests from the company's own database on to LinkPay, unchanged, and hand the answer back.
// It holds no payment key and no customer data. Requests are let through only when they carry a fresh signature
// made with the database server's private key, which never leaves that server.
"use strict";
const http = require("http");
const crypto = require("crypto");

const UPSTREAM = process.env.UPSTREAM || "https://api.linkpay.one";
// The public half of the database server's key. That server makes its own key pair and hands out only this half
// (the deploy step fetches it); without it, nothing is let through.
let PUBLIC_KEY = null;
try { if (process.env.RELAY_PUBLIC_KEY) PUBLIC_KEY = crypto.createPublicKey(process.env.RELAY_PUBLIC_KEY); } catch (e) { console.error("the public key could not be read"); }
const PASS = ["content-type", "idempotency-key", "x-linkpay-key", "x-linkpay-timestamp", "x-linkpay-nonce", "x-linkpay-signature"];
const MAX_BODY = 64 * 1024, MAX_AGE = 90;
const seen = new Map();      // signatures used in the last few minutes: each one works once

function allowed(req, path, body) {
  const ts = String(req.headers["x-relay-time"] || ""), sig = String(req.headers["x-relay-signature"] || "");
  if (!PUBLIC_KEY) return false;
  if (!/^\d{10}$/.test(ts) || !/^[A-Za-z0-9+/=]{80,100}$/.test(sig)) return false;
  if (Math.abs(Date.now() / 1000 - Number(ts)) > MAX_AGE) return false;
  if (seen.has(sig)) return false;
  const text = [ts, req.method, path, crypto.createHash("sha256").update(body).digest("hex")].join("\n");
  let good = false;
  try { good = crypto.verify(null, Buffer.from(text), PUBLIC_KEY, Buffer.from(sig, "base64")); } catch (e) { good = false; }
  if (!good) return false;
  seen.set(sig, Date.now());
  for (const [k, at] of seen) if (Date.now() - at > MAX_AGE * 2000) seen.delete(k);
  return true;
}

function read(req) {
  return new Promise((done, no) => {
    const parts = []; let size = 0;
    req.on("data", c => { size += c.length; if (size > MAX_BODY) { no(new Error("too big")); req.destroy(); } else parts.push(c); });
    req.on("end", () => done(Buffer.concat(parts)));
    req.on("error", no);
  });
}

function send(res, code, body, type) { res.writeHead(code, { "content-type": type || "application/json", "cache-control": "no-store" }); res.end(body); }

const server = http.createServer(async (req, res) => {
  try {
    const u = new URL(req.url, "http://relay");
    const path = u.pathname + u.search;
    if (u.pathname === "/health") return send(res, 200, "ok", "text/plain");
    if (req.method !== "GET" && req.method !== "POST") return send(res, 405, '{"relay_error":"method"}');
    const body = await read(req);
    if (!allowed(req, path, body)) return send(res, 401, '{"relay_error":"not allowed"}');
    // which address the outside world sees this server coming from
    if (u.pathname === "/ip") { const r = await fetch("https://api.ipify.org", { signal: AbortSignal.timeout(10000) }); return send(res, 200, (await r.text()).trim(), "text/plain"); }
    if (!u.pathname.startsWith("/api/")) return send(res, 404, '{"relay_error":"path"}');
    const headers = {};
    for (const h of PASS) if (req.headers[h]) headers[h] = String(req.headers[h]);
    const r = await fetch(UPSTREAM + path, { method: req.method, headers, body: req.method === "POST" ? body : undefined, redirect: "manual", signal: AbortSignal.timeout(25000) });
    const text = await r.text();
    send(res, r.status, text, r.headers.get("content-type") || "application/json");
  } catch (e) {
    send(res, 502, JSON.stringify({ relay_error: String((e && e.message) || e) }));
  }
});
if (require.main === module) server.listen(Number(process.env.PORT || 8080), () => console.log("relay listening"));
module.exports = server;
