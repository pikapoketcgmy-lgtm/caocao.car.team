// Runs one piece of JavaScript inside the app's web page (test builds only) and prints the result.
// Usage: node ci/page.js "<expression>"
const expr = process.argv[2];
(async () => {
  const list = await (await fetch("http://127.0.0.1:9222/json")).json();
  const page = list.find(p => p.type === "page" && /caocao/.test(p.url)) || list.find(p => p.type === "page");
  if (!page) { console.log("NO PAGE " + JSON.stringify(list)); process.exit(2); }
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error("cannot connect to the page")); });
  const answer = new Promise(res => { ws.onmessage = e => { const m = JSON.parse(e.data); if (m.id === 1) res(m); }; });
  ws.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression: expr, awaitPromise: true, returnByValue: true } }));
  const m = await answer;
  const r = m.result || {};
  if (m.error) console.log("ERROR " + JSON.stringify(m.error));
  else if (r.exceptionDetails) console.log("PAGE ERROR " + ((r.exceptionDetails.exception && r.exceptionDetails.exception.description) || r.exceptionDetails.text));
  else console.log(typeof r.result.value === "string" ? r.result.value : JSON.stringify(r.result.value));
  ws.close();
})().catch(e => { console.log("TEST TOOL ERROR " + e); process.exit(2); });
