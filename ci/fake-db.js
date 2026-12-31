// Plays the company's database for the automatic test, with one made-up ride, so the alerts can be tried from end to
// end without touching the real one. Port 8099 on the test machine; the emulator reaches it at 10.0.2.2.
//   /ctl?status=accepted&message=1&call=offer&offer=1   changes what the made-up ride looks like
//   /seen                                               how often each question was asked
const http = require("http");
const other = "00000000-0000-4000-8000-0000000000d1";
let s = { status: "requested", message: 0, call: [], offer: 0 }, seen = {}, last = {};
http.createServer((q, a) => {
  const u = new URL(q.url, "http://x"), p = u.pathname; let body = "";
  q.on("data", d => body += d).on("end", () => {
    const say = (x, code = 200) => { a.writeHead(code, { "Content-Type": "application/json" }); a.end(JSON.stringify(x)); };
    if (p === "/ctl") {
      const g = u.searchParams;
      if (g.has("status")) s.status = g.get("status");
      if (g.has("message")) s.message = Number(g.get("message"));
      if (g.has("offer")) s.offer = Number(g.get("offer"));
      if (g.has("call")) s.call.push({ id: s.call.length + 1, kind: g.get("call"), at: Date.now() });
      return say(s);
    }
    if (p === "/seen") return say({ seen, last });
    const what = p.replace("/rest/v1/", "");
    seen[what] = (seen[what] || 0) + 1; last[what] = body;
    if (what === "rides") return say([{ status: s.status }]);
    if (what === "messages") return say(s.message ? [{ id: s.message, sender_id: other }] : []);
    if (what === "rpc/call_poll") { const after = JSON.parse(body).p_after; return say(s.call.filter(c => c.id > after).map(c => ({ id: c.id, kind: c.kind, age: (Date.now() - c.at) / 1000 }))); }
    if (what === "rpc/driver_poll") return say({ offers: s.offer ? [{ id: "offer-" + s.offer, offer_expires: String(s.offer) }] : [] });
    if (what === "rpc/update_ride_location") return say(null);
    say({ message: "unknown" }, 404);
  });
}).listen(8099, () => console.log("made-up database on 8099"));
