// Turns the raw screenshots into the pictures for the Google Play page, and draws the banner. Uses the machine's Chrome.
const fs = require("fs"), { execFileSync } = require("child_process"), path = require("path");
const OUT = path.resolve("store"), RAW = path.resolve("shots"), HERE = path.resolve("app/src/main/res/mipmap-xxxhdpi");
fs.mkdirSync(OUT, { recursive: true });
const FONT = `<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:wght@700;800&family=Noto+Sans+SC:wght@700;800&display=block">`;
const LIST = [["en-plan", "See the fare<br>before you book", "1-fare-before-you-book"], ["en-coming", "See your driver<br>and the car", "2-driver-and-car"], ["en-trip", "Share your trip<br>with family", "3-share-trip"],
  ["en-chat", "Chat or call<br>in the app", "4-chat-or-call"], ["en-later", "Book a car<br>for later", "5-book-for-later"], ["en-doffer", "Drivers: get new<br>ride requests", "6-driver-requests"],
  ["en-dearn", "Drivers: see<br>what you earn", "7-driver-earnings"], ["zh-plan", "In English<br>and in 中文", "8-chinese"]];
function shoot(html, w, h, name) {
  fs.writeFileSync("page.html", html);
  execFileSync("google-chrome", ["--headless=new", "--no-sandbox", "--hide-scrollbars", "--force-device-scale-factor=1", "--allow-file-access-from-files", "--virtual-time-budget=15000", `--window-size=${w},${h}`, `--screenshot=${OUT}/${name}.png`, "file://" + path.resolve("page.html")], { stdio: "ignore" });
  console.log(name);
}
for (const [raw, words, name] of LIST) {
  if (!fs.existsSync(`${RAW}/${raw}.png`)) { console.log("missing", raw); continue; }
  shoot(`<!doctype html><meta charset=utf-8>${FONT}<style>*{margin:0;box-sizing:border-box}body{width:1080px;height:1920px;overflow:hidden;background:radial-gradient(circle at 50% 0,#3a301a,#0E0E10 60%);text-align:center}
    h1{font:800 82px/1.08 "Bricolage Grotesque","Noto Sans SC",sans-serif;color:#F3EEE2;letter-spacing:-1.5px;height:296px;padding-top:62px}
    img{display:block;margin:20px auto 0;height:1604px;border-radius:36px 36px 0 0;box-shadow:0 0 0 3px #D4AF5A}</style><h1>${words}</h1><img src="file://${RAW}/${raw}.png">`, 1080, 1920, name);
}
const MARK = c => `<svg viewBox="72 72 368 368"><g fill="none" stroke="${c}" stroke-linecap="round"><path d="M368 143.5A160 160 0 1 0 368 368.5" stroke-width="46"/><path d="M318 199A82 82 0 1 0 318 313" stroke-width="40"/></g><circle cx="262" cy="256" r="27" fill="${c}"/></svg>`;
shoot(`<!doctype html><meta charset=utf-8>${FONT}<style>*{margin:0;box-sizing:border-box}body{width:1024px;height:500px;overflow:hidden;background:linear-gradient(120deg,#E3C375,#C99F45);display:flex;align-items:center;padding:0 84px;gap:56px;color:#17120A;font-family:"Bricolage Grotesque","Noto Sans SC",sans-serif}
  svg{width:220px;height:220px;flex:none;overflow:visible}h1{font-size:68px;line-height:1.02;font-weight:800;letter-spacing:-1.5px;white-space:nowrap}h2{font-size:46px;font-weight:800;margin-top:6px}p{font-size:31px;font-weight:700;margin-top:20px}</style>${MARK("#17120A")}<div><h1>Caocao Car Team</h1><h2>曹操车队</h2><p>See the fare before you book</p></div>`, 1024, 500, "banner");
