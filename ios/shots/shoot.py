"""Takes the App Store screenshots: the real app on a simulated iPhone, showing made-up people (demo.js).
   python3 ios/shots/shoot.py <simulator id> <app> <folder for the pictures>"""
import json, os, subprocess, sys, time
SIM, APP, OUT = sys.argv[1:4]
ID, HERE, TALK = "com.caocaocarteam.app", os.path.dirname(os.path.abspath(__file__)), "/tmp/caocao-shots"
SCENES = json.load(open(HERE + "/steps.json"))
os.makedirs(OUT, exist_ok=True); os.makedirs(TALK, exist_ok=True)
subprocess.run(["cp", HERE + "/demo.js", TALK + "/demo.js"], check=True)
number = 0

def sim(*a, env=None, check=True):
    return subprocess.run(["xcrun", "simctl", *a], check=check, env={**os.environ, **(env or {})}, capture_output=True, text=True).stdout

def page(js, wait=15):
    """Runs a piece of JavaScript in the app's page and gives back its answer."""
    global number
    number += 1
    out = f"{TALK}/out-{number}.txt"
    with open(TALK + "/cmd.tmp", "w") as f: f.write(f"{number}\npage\n{js}")
    os.rename(TALK + "/cmd.tmp", TALK + "/cmd.txt")
    end = time.time() + wait
    while time.time() < end:
        if os.path.exists(out): return open(out).read()
        time.sleep(0.1)
    return "NO ANSWER"

def until(js, wait):
    end = time.time() + wait
    while time.time() < end:
        if page(js) == "yes": return True
        time.sleep(0.5)
    return False

sim("status_bar", SIM, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
    "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100")
sim("install", SIM, APP)
sim("privacy", SIM, "grant", "location", ID)
sim("location", SIM, "set", "3.1343,101.6865")
print(sim("launch", SIM, ID, env={"SIMCTL_CHILD_CAOCAO_TEST_DIR": TALK, "SIMCTL_CHILD_CAOCAO_DEMO_JS": TALK + "/demo.js"}))
bad = 0
if not until("window.__demo&&document.querySelector('#sheet [data-act]')?'yes':'no'", 90):
    print("PROBLEM: the page with made-up people did not open"); print(open(TALK + "/log.txt").read()); sys.exit(1)
for lang in ("en", "zh"):
    for scene, how in SCENES.items():
        sim("location", SIM, "set", "%s,%s" % tuple(how["at"]))
        page("localStorage.setItem('demo.lang','%s');localStorage.setItem('demo.scene','%s');setTimeout(function(){location.reload()},50);'ok'" % (lang, scene))
        time.sleep(1.5)
        ok = until("window.__demo==='%s'&&document.documentElement.lang.slice(0,2)==='%s'&&document.querySelector('#sheet [data-act=logout],#sheet [data-act=chat],#sheet [data-act=accept]')?'yes':'no'" % (scene, lang), 40)
        until("window.google&&google.maps&&google.maps.Map?'yes':'no'", 20)
        time.sleep(2.5)
        for step in how["do"]:
            js = step[3:] if step.startswith("js:") else "(function(){var e=document.querySelector('%s');if(!e)return 'missing';e.click();return 'ok'})()" % step
            said = page(js)
            if said != "ok": ok = False; print("PROBLEM:", lang, scene, step[:60], said)
            time.sleep(0.8)
        time.sleep(5)
        sim("io", SIM, "screenshot", "--type=png", f"{OUT}/{lang}-{scene}.png")
        print(lang, scene, "ok" if ok else "NOT RIGHT"); bad += not ok
print("app's notes:\n" + open(TALK + "/log.txt").read()[-1500:])
sys.exit(1 if bad else 0)
