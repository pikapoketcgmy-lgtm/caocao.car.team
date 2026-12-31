// The three short films Google asks for: why the app keeps working in the background. The real app and its real
// services on an emulator, with made-up people (demo.js) and a made-up database (ci/fake-db.js).
const fs = require("fs"), { execFileSync, spawn } = require("child_process");
const adb = (...a) => execFileSync("adb", a, { maxBuffer: 1 << 26 }).toString();
const sleep = ms => new Promise(r => setTimeout(r, ms)), PKG = "com.caocaocarteam.app";
const ctl = q => fetch("http://127.0.0.1:8099/ctl?" + q);
let ws, n = 0, wait = {};
async function attach() {
  adb("forward", "tcp:9222", "localabstract:webview_devtools_remote_" + adb("shell", "pidof", PKG).trim());
  const page = (await (await fetch("http://127.0.0.1:9222/json")).json()).find(p => p.type === "page");
  ws = new WebSocket(page.webSocketDebuggerUrl); wait = {}; await new Promise((ok, no) => { ws.onopen = ok; ws.onerror = no; });
  ws.onmessage = e => { const m = JSON.parse(e.data); if (wait[m.id]) { wait[m.id](m); delete wait[m.id]; } };
  await cdp("Page.enable"); await cdp("Page.addScriptToEvaluateOnNewDocument", { source: fs.readFileSync(__dirname + "/demo.js", "utf8") });
}
const cdp = (method, params = {}) => new Promise(ok => { const id = ++n; wait[id] = ok; ws.send(JSON.stringify({ id, method, params })); });
const js = async x => { const m = await Promise.race([cdp("Runtime.evaluate", { expression: x, returnByValue: true }), sleep(6000)]); return m && m.result && m.result.result ? m.result.result.value : undefined; };
const until = async (x, ms) => { for (const end = Date.now() + ms; Date.now() < end; await sleep(300)) if (await js(x) === true) return true; console.log("PROBLEM: never came:", x); return false; };
const ui = () => { adb("shell", "uiautomator", "dump", "/sdcard/ui.xml"); return adb("shell", "cat", "/sdcard/ui.xml"); };
function tapId(id) { const m = ui().match(new RegExp('resource-id="[^"]*' + id + '"[^>]*bounds="\\[(\\d+),(\\d+)\\]\\[(\\d+),(\\d+)\\]"')); if (!m) { console.log("PROBLEM: not on screen:", id); return; } adb("shell", "input", "tap", String((+m[1] + +m[3]) >> 1), String((+m[2] + +m[4]) >> 1)); }
let top = 0;
async function tap(sel) {
  await js(`document.querySelector('${sel}').scrollIntoView({block:'center'})`); await sleep(500);
  const at = await js(`(function(){var r=document.querySelector('${sel}').getBoundingClientRect();return JSON.stringify([(r.left+r.width/2)*devicePixelRatio,(r.top+r.height/2)*devicePixelRatio])})()`); if (!at) { console.log("PROBLEM: not on the page:", sel); return; } const p = JSON.parse(at);
  adb("shell", "input", "tap", String(Math.round(p[0])), String(Math.round(p[1] + top)));
}
let rec; const start = f => { rec = spawn("adb", ["shell", "screenrecord", "--bit-rate", "4000000", "--size", "720x1360", "/sdcard/" + f + ".mp4"]); rec.f = f; return sleep(1500); };
const stop = async () => { adb("shell", "pkill", "-INT", "screenrecord"); await sleep(2500); adb("pull", "/sdcard/" + rec.f + ".mp4", "films/" + rec.f + ".mp4"); console.log("film", rec.f); };
const scene = async s => { await js(`localStorage.setItem('demo.lang','en');localStorage.setItem('demo.scene','${s}');setTimeout(function(){location.reload()},50);'ok'`); await sleep(2500); };
const home = () => adb("shell", "input", "keyevent", "KEYCODE_HOME");
const back = () => adb("shell", "am", "start", "-n", PKG + "/io.github.pikapoketcgmy.caocaodriver.MainActivity");
(async () => {
  fs.mkdirSync("films", { recursive: true }); await attach();
  top = Number((adb("shell", "dumpsys", "window").match(/type=statusBars[^\n]*frame=\[0,0\]\[\d+,(\d+)\]/) || [0, 0])[1]) || 100;
  console.log("status bar", top);
  await start("1-driver-goes-online"); await scene("dfilm");
  await until("!!document.querySelector('[data-act=online]')", 15000);
  // the app's own words about location and Android's questions come when they come; Online is tapped with none of them in front
  const seen = {}; let tapped = 0;
  for (const end = Date.now() + 60000, quiet = Date.now() + 9000; Date.now() < end;) {
    const now = ui(), q = ["android:id/button1", "permission_allow_foreground_only_button", "permission_allow_button"].find(x => now.includes(x + '"'));
    if (q) { await sleep(seen[q] ? 500 : 4000); tapId(q); seen[q] = 1; console.log("answered", q); adb("emu", "geo", "fix", "101.6851", "3.1306"); await sleep(2000); }
    else if (await js("window.__film.online===true")) { if (seen.permission_allow_foreground_only_button) break; await sleep(500); }
    else if (tapped < 3 && (seen.permission_allow_foreground_only_button || Date.now() > quiet)) { tapped++; await tap("[data-act=online]"); console.log("tapped Online"); await sleep(3000); }
    else await sleep(700);
  }
  fs.writeFileSync("films/after-online.png", execFileSync("adb", ["exec-out", "screencap", "-p"], { maxBuffer: 1 << 26 }));
  console.log("in front:", (adb("shell", "dumpsys", "window").match(/mCurrentFocus[^\n]*/) || [""])[0], JSON.stringify(seen));
  await until("window.__film.online===true", 5000); await sleep(2500); console.log(await js("CaocaoNative.watchStatus()"));
  home(); await sleep(1500); adb("shell", "cmd", "statusbar", "expand-notifications"); await sleep(3000); adb("shell", "cmd", "statusbar", "collapse"); await sleep(1000);
  await ctl("offer=1"); await js("window.__film.offer=true"); await sleep(8500); await stop();
  await start("2-driver-takes-a-ride"); back(); await sleep(1500); await until("!!document.querySelector('[data-act=accept]')", 12000); await sleep(1500);
  await ctl("offer=0&status=accepted"); await tap("[data-act=accept]"); await sleep(5000); console.log(await js("CaocaoNative.status()"));
  home(); await sleep(1500); adb("shell", "cmd", "statusbar", "expand-notifications"); await sleep(4000); adb("shell", "cmd", "statusbar", "collapse"); await sleep(800); back(); await sleep(2500); await stop();
  await js("window.__film.ride=null;window.__film.online=false;CaocaoNative.stopRide();CaocaoNative.stopWatch();'ok'"); await ctl("status=requested");
  adb("emu", "geo", "fix", "101.6865", "3.1343"); await scene("pfilm"); await until("!!document.querySelector('[data-act=field][data-f=from]')", 30000);
  for (const q of ["[data-act=field][data-f=from]", "[data-act=choose][data-id=sentral]", "[data-act=field][data-f=to]", "[data-act=choose][data-id=klcc]"]) { await js(`document.querySelector('${q}').click()`); await sleep(1200); }
  await until("!!document.querySelector('[data-act=book]')", 15000); await js("document.querySelector('[data-act=pay][data-p=cash]').click()"); await sleep(3000);
  await start("3-passenger-books-a-ride"); await sleep(1500); await tap("[data-act=book]"); await sleep(3000);
  if (ui().includes('permission_allow_button"')) { await sleep(2000); tapId("permission_allow_button"); console.log("answered notifications"); await sleep(2500); } console.log(await js("CaocaoNative.watchStatus()"));
  home(); await sleep(1500); adb("shell", "cmd", "statusbar", "expand-notifications"); await sleep(3000); adb("shell", "cmd", "statusbar", "collapse"); await sleep(800);
  await ctl("status=accepted"); await sleep(8000); adb("shell", "cmd", "statusbar", "expand-notifications"); await sleep(3000); await stop();
  process.exit(0);
})().catch(e => { console.log("PROBLEM:", e); process.exit(1); });
