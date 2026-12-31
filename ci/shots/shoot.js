// Takes the Google Play screenshots: the real app on an emulator, showing made-up people (demo.js).
const fs = require("fs"), { execFileSync } = require("child_process");
const adb = (...a) => execFileSync("adb", a, { maxBuffer: 1 << 26 });
const sleep = ms => new Promise(r => setTimeout(r, ms));
const SCENES = JSON.parse(fs.readFileSync(__dirname + "/steps.json"));
(async () => {
  const list = await (await fetch("http://127.0.0.1:9222/json")).json(), page = list.find(p => p.type === "page");
  const ws = new WebSocket(page.webSocketDebuggerUrl); await new Promise((ok, no) => { ws.onopen = ok; ws.onerror = no; });
  let n = 0; const wait = {}; ws.onmessage = e => { const m = JSON.parse(e.data); if (wait[m.id]) { wait[m.id](m); delete wait[m.id]; } };
  const cdp = (method, params = {}) => new Promise(ok => { const id = ++n; wait[id] = ok; ws.send(JSON.stringify({ id, method, params })); });
  const js = async x => { const m = await Promise.race([cdp("Runtime.evaluate", { expression: x, returnByValue: true }), sleep(8000)]); return m && m.result && m.result.result ? m.result.result.value : undefined; };
  const until = async (x, ms) => { for (const end = Date.now() + ms; Date.now() < end; await sleep(400)) if (await js(x) === true) return true; return false; };
  await cdp("Page.enable"); await cdp("Page.addScriptToEvaluateOnNewDocument", { source: fs.readFileSync(__dirname + "/demo.js", "utf8") });
  fs.mkdirSync("shots", { recursive: true }); let bad = 0;
  for (const lang of ["en", "zh"]) for (const [scene, how] of Object.entries(SCENES)) {
    if (lang === "zh" && scene !== "plan") continue;
    adb("emu", "geo", "fix", String(how.at[1]), String(how.at[0]));
    await js(`localStorage.setItem('demo.lang','${lang}');localStorage.setItem('demo.scene','${scene}');setTimeout(function(){location.reload()},50);'ok'`);
    await sleep(1500);
    let ok = await until(`window.__demo==='${scene}'&&document.documentElement.lang.slice(0,2)==='${lang}'&&!!document.querySelector('#sheet [data-act=logout],#sheet [data-act=chat],#sheet [data-act=accept]')`, 40000);
    await until("!!(window.google&&google.maps&&google.maps.Map)", 20000);
    for (let i = 0; i < 3; i++) { adb("emu", "geo", "fix", String(how.at[1] + i * 1e-6), String(how.at[0])); await sleep(900); }
    for (const step of how.do) {
      const said = await js(step.startsWith("js:") ? step.slice(3) : `(function(){var e=document.querySelector('${step}');if(!e)return 'missing';e.click();return 'ok'})()`);
      if (said !== "ok") { ok = false; console.log("PROBLEM", lang, scene, step.slice(0, 60), said); }
      await sleep(800);
    }
    await sleep(6000);
    fs.writeFileSync(`shots/${lang}-${scene}.png`, adb("exec-out", "screencap", "-p")); console.log(lang, scene, ok ? "ok" : "NOT RIGHT"); bad += !ok;
  }
  process.exit(bad ? 1 : 0);
})();
