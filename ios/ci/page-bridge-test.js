// Checks PageBridge.js, the piece the iPhone app puts into the web page, without an iPhone:
// the page is played by a small stand-in. Run with:  node ios/ci/page-bridge-test.js
const vm = require("vm"), fs = require("fs"), path = require("path");
const source = fs.readFileSync(path.join(__dirname, "..", "CaocaoDriver", "PageBridge.js"), "utf8");
let passed = 0;
function must(ok, what) { if (!ok) { console.error("FAIL: " + what); process.exit(1); } passed++; console.log("ok  " + what); }
const wait = ms => new Promise(r => setTimeout(r, ms));

// kind of GPS the web view has before the helper arrives: "webkit" (as on an iPhone), "plain", or "none"
function page(o) {
  o = o || {};
  const sent = [], asked = [];
  class Geolocation { getCurrentPosition() { throw new Error("the web view's own GPS was used"); } watchPosition() { throw new Error("the web view's own GPS was used"); } clearWatch() {} }
  class Navigator { }
  const own = new Geolocation();
  if ((o.gps || "webkit") === "webkit") Object.defineProperty(Navigator.prototype, "geolocation", { get() { return own; }, configurable: true, enumerable: true });
  const navigator = new Navigator();
  if (o.gps === "plain") Object.defineProperty(navigator, "geolocation", { value: { getCurrentPosition() { throw new Error("old"); } }, configurable: true });
  const win = {
    location: { protocol: o.protocol || "https:", hostname: o.host || "caocaocarteam.com" },
    navigator, setTimeout, clearTimeout, Date, Object, TypeError, Math, isFinite, String,
    prompt(q) { asked.push(q); return o.answer === undefined ? '{"running":true,"perm":true,"ride":"r1"}' : o.answer; }
  };
  if (!o.noApp) win.webkit = { messageHandlers: { caocao: { postMessage(m) { sent.push(JSON.parse(JSON.stringify(m))); } } } };
  if (o.already) win.CaocaoNative = o.already;
  win.window = win;
  vm.runInNewContext(source, win);
  return { win, sent, asked, native: win.CaocaoNative, geo: win.navigator.geolocation, push: win.__caocaoGeo, own };
}
const ops = p => p.sent.map(m => m.op + (m.on === undefined ? "" : ":" + m.on)).join(" ");

(async () => {
  // ----- only for the company's own website, and only inside the app -----
  must(!page({ host: "example.com" }).native, "another website gets no helper");
  must(!!page({ host: "www.caocaocarteam.com" }).native, "the company's website with www in front gets the helper too");
  must(!page({ host: "caocaocarteam.com.example.com" }).native && !page({ host: "mycaocaocarteam.com" }).native && !page({ host: "app.caocaocarteam.com" }).native, "names that only look like it get no helper");
  must(!page({ host: "pikapoketcgmy-lgtm.github.io" }).native, "the website's first address, which now only forwards, gets no helper");
  must(!page({ protocol: "http:" }).native, "an unprotected page gets no helper");
  must(!page({ noApp: true }).native, "an ordinary browser gets no helper");
  const kept = { mine: true };
  must(page({ already: kept }).native === kept, "a helper that is already there is left alone");

  // ----- the helper -----
  let p = page();
  const n = p.native;
  must(n && n.version() === 2 && n.platform() === "ios", "helper present: version 2, iPhone");
  must(["startRide", "stopRide", "status", "keepScreenOn"].every(k => typeof n[k] === "function"), "the same four jobs as the Android app");
  must(n.status() === '{"running":true,"perm":true,"ride":"r1"}' && p.asked.join() === "caocao-native:status", "status is asked of the app and its answer handed on");
  must(page({ answer: null }).native.status() === '{"running":false,"perm":false}', "no answer from the app reads as: not sharing");
  must(page({ answer: "" }).native.status() === '{"running":false,"perm":false}', "an empty answer too");
  n.startRide('{"ride":"r1","token":"t"}'); n.stopRide(); n.keepScreenOn(1); n.keepScreenOn(false);
  must(JSON.stringify(p.sent) === JSON.stringify([{ op: "startRide", json: '{"ride":"r1","token":"t"}' }, { op: "stopRide" }, { op: "keepScreenOn", on: true }, { op: "keepScreenOn", on: false }]), "requests reach the app: " + JSON.stringify(p.sent));

  // ----- alerts -----
  p = page({ answer: '{"state":"granted","token":"ab12"}' });
  must(p.native.pushState() === '{"state":"granted","token":"ab12"}' && p.asked.join() === "caocao-native:push", "the page can ask whether alerts are on");
  must(page({ answer: null }).native.pushState() === '{"state":"default","token":""}', "no answer reads as: not asked yet");
  p.native.pushAsk();
  must(JSON.stringify(p.sent) === JSON.stringify([{ op: "pushAsk" }]), "and have the iPhone ask the person");

  // ----- the page's own GPS is answered by the app -----
  must(p.geo === p.own && String(p.geo.getCurrentPosition).indexOf("the web view's own GPS") < 0, "the web view's own GPS is replaced in place");
  must(typeof page({ gps: "none" }).geo.watchPosition === "function", "a web view without GPS gets one");
  must(String(page({ gps: "plain" }).geo.getCurrentPosition).indexOf("old") < 0 && typeof page({ gps: "plain" }).geo.clearWatch === "function", "any other kind of GPS object is replaced whole");

  // a watch, as the website keeps for its map
  p = page();
  const got = [], errs = [];
  const id = p.geo.watchPosition(x => got.push(x), e => errs.push(e), { enableHighAccuracy: true, maximumAge: 1000, timeout: 30000 });
  must(typeof id === "number" && ops(p) === "geo:true", "watching tells the app to switch the GPS on: " + ops(p));
  p.push.fix(3.139, 101.6869, 8.5, 60, 4, 90, 12.5, 1700000000000);
  must(got.length === 1 && got[0].coords.latitude === 3.139 && got[0].coords.longitude === 101.6869 && got[0].coords.accuracy === 8.5 && got[0].coords.altitude === 60
    && got[0].coords.altitudeAccuracy === 4 && got[0].coords.heading === 90 && got[0].coords.speed === 12.5 && got[0].timestamp === 1700000000000, "a position reaches the page complete: " + JSON.stringify(got[0]));
  p.push.fix(3.14, 101.69, 6, null, null, null, null, 1700000001000);
  must(got.length === 2 && got[1].coords.altitude === null && got[1].coords.speed === null && ops(p) === "geo:true", "and the next one; unknown readings stay empty");
  p.geo.clearWatch(id);
  must(ops(p) === "geo:true geo:false", "ending the watch lets the app switch the GPS off: " + ops(p));
  p.push.fix(3.15, 101.7, 6, null, null, null, null, 1700000002000);
  must(got.length === 2, "nothing is delivered after the watch has ended");
  p.geo.clearWatch(id); p.geo.clearWatch(999);
  must(ops(p) === "geo:true geo:false", "ending it again does no harm: " + ops(p));

  // a single reading, as the website asks for when the GPS has gone quiet
  p = page();
  let one = null, oneErr = null;
  p.geo.getCurrentPosition(x => { one = x; }, e => { oneErr = e; }, { enableHighAccuracy: true, maximumAge: 0, timeout: 8000 });
  must(ops(p) === "geo:true" && one === null, "a single reading waits for the app");
  p.push.fix(3.2, 101.6, 5, null, null, null, null, 1);
  must(one && one.coords.latitude === 3.2 && oneErr === null && ops(p) === "geo:true geo:false", "and is answered once, then the GPS may rest: " + ops(p));
  one = null; p.push.fix(3.3, 101.6, 5, null, null, null, null, 2);
  must(one === null, "a single reading is not answered twice");
  // a fresh enough position is reused only when the page says it may be
  p.geo.getCurrentPosition(x => { one = x; }, null, { maximumAge: 60000 });
  await wait(5);
  must(one && one.coords.latitude === 3.3 && ops(p) === "geo:true geo:false", "a recent position is reused when the page allows it");
  one = null; p.geo.getCurrentPosition(x => { one = x; }, null, { maximumAge: 0, timeout: 5000 });
  await wait(5);
  must(one === null && ops(p) === "geo:true geo:false geo:true", "but never when the page wants a new one");

  // no position in time. As in a browser, the time only counts once the driver has allowed location:
  // while the iPhone's question is still on screen, the page is not told that the GPS is slow.
  p = page();
  let late = null, lateOk = null;
  const w = [], we = [];
  p.geo.getCurrentPosition(x => { lateOk = x; }, e => { late = e; }, { timeout: 30 });
  const wid = p.geo.watchPosition(x => w.push(x), e => we.push(e.code), { timeout: 30 });
  await wait(90);
  must(late === null && we.length === 0 && ops(p) === "geo:true geo:true", "nothing is reported late while the driver has not answered yet");
  p.push.allowed();
  await wait(10);
  must(late === null && we.length === 0, "allowing starts the wait, it does not end it");
  await wait(80);
  must(late && late.code === 3 && late.TIMEOUT === 3 && late.PERMISSION_DENIED === 1 && lateOk === null, "then a single reading gives up after the time the page set: " + (late && late.code));
  must(we.join() === "3" && w.length === 0, "and a watch reports the wait once: " + we.join());
  p.push.allowed();
  await wait(80);
  must(we.join() === "3", "being told again that location is allowed does not start the wait again");
  p.push.fix(3.2, 101.6, 5, null, null, null, null, 1);
  await wait(60);
  must(lateOk === null && w.length === 1 && we.join() === "3", "the watch still delivers when the position comes; the single reading stays given up");
  p.geo.clearWatch(wid);
  must(ops(p) === "geo:true geo:true geo:false", "and the GPS may rest: " + ops(p));
  // once location is allowed, a new request's wait counts from the start
  let quick = null;
  p.geo.getCurrentPosition(() => {}, e => { quick = e; }, { timeout: 30 });
  await wait(80);
  must(quick && quick.code === 3, "a later request waits only as long as the page set");
  // a watch that has had a position does not report a wait afterwards
  p = page();
  const w2 = [], we2 = [];
  p.geo.watchPosition(x => w2.push(x), e => we2.push(e.code), { timeout: 30 });
  p.push.fix(3.2, 101.6, 5, null, null, null, null, 1);
  await wait(80);
  must(w2.length === 1 && we2.length === 0, "a watch with a position is not told the GPS is slow");

  // the driver has not allowed location
  p = page();
  const r = [];
  const rid = p.geo.watchPosition(() => r.push("pos"), e => { r.push("watch " + e.code); p.geo.clearWatch(rid); }, { timeout: 30000 });
  p.geo.getCurrentPosition(() => r.push("pos"), e => r.push("once " + e.code), { timeout: 30000 });
  p.push.refuse();
  must(r.join() === "once 1,watch 1" && p.sent[p.sent.length - 1].on === false, "a refusal reaches everything that is waiting: " + r.join());
  p.push.fix(3.2, 101.6, 5, null, null, null, null, 1);
  must(r.length === 2, "and nothing more comes after it");
  // after a refusal the wait is on hold again until the app says location is allowed
  let held = null;
  p = page();
  p.push.allowed(); p.push.refuse();
  p.geo.getCurrentPosition(() => {}, e => { held = e; }, { timeout: 30 });
  await wait(80);
  must(held === null, "after a refusal, a new request waits for the app's word before its time counts");
  p.push.refuse();
  must(held && held.code === 1, "and is refused when the app says so again");

  // a mistake in one of the page's own functions must not stop the others
  p = page();
  const s = [];
  p.geo.watchPosition(() => { throw new Error("page mistake"); });
  p.geo.watchPosition(x => s.push(x));
  p.geo.getCurrentPosition(() => { throw new Error("page mistake"); });
  p.push.fix(3.2, 101.6, 5, null, null, null, null, 1);
  must(s.length === 1, "one failing listener does not stop the next");
  let threw = false; try { p.geo.watchPosition(); } catch (e) { threw = e instanceof TypeError; }
  must(threw, "asking without a function to call is refused, as in a browser");

  console.log("ALL PASSED (" + passed + " checks)");
})().catch(e => { console.error("FAIL", e); process.exit(1); });
