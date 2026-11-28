#!/usr/bin/env bash
# Installs the test build on an emulator and checks the things that matter:
#   1. the app opens the website,
#   2. the page can reach the app's helper (CaocaoNative),
#   3. sharing keeps reading GPS and calling the database with the app in the background and the screen off.
# It has no real driver login, so the database answers "not allowed" (401). That still proves the whole path.
set -u
PKG=io.github.pikapoketcgmy.caocaodriver
RIDE=00000000-0000-4000-8000-000000000001
KEY=sb_publishable_cfkopJTYzWNrPkUXplfdcQ_WxSgBgwy
problems=0
say(){ echo; echo "=== $*"; }
bad(){ echo "PROBLEM: $*"; problems=$((problems+1)); }
js(){ node ci/page.js "$1"; }
count(){ adb logcat -d -s Caocao:V | grep -c "$1" || true; }

adb install -r caocao-driver-debug.apk || bad "install failed"
adb shell pm grant $PKG android.permission.ACCESS_FINE_LOCATION
adb shell pm grant $PKG android.permission.ACCESS_COARSE_LOCATION
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
adb logcat -c

say "0. is the emulator online yet?"
for i in $(seq 1 30); do
  if adb shell ping -c 1 -W 2 pikapoketcgmy-lgtm.github.io >/dev/null 2>&1; then echo "online after $i tries"; break; fi
  sleep 2
done
adb shell date

say "1. open the app"
adb shell am start -W -n $PKG/.MainActivity
sleep 25
PID=$(adb shell pidof $PKG | tr -d '\r')
[ -n "$PID" ] || bad "the app is not running"
adb forward tcp:9222 localabstract:webview_devtools_remote_$PID
where(){ js 'location.href + " | " + document.title + " | " + (document.body ? document.body.innerText.replace(/\s+/g," ").slice(0,160) : "")'; }
page=$(where)
echo "page: $page"
if ! echo "$page" | grep -q "pikapoketcgmy-lgtm.github.io/caocao.car.team/"; then
  echo "not there yet; the app's log says:"; adb logcat -d -s Caocao:V chromium:V | tail -15
  sleep 20; page=$(where); echo "page after waiting: $page"
fi
adb exec-out screencap -p > shot-1-open.png
echo "$page" | grep -q "pikapoketcgmy-lgtm.github.io/caocao.car.team/" || bad "the website did not load"
echo "user agent: $(js 'navigator.userAgent')"

say "2. the page can reach the app"
bridge=$(js 'typeof CaocaoNative + " version " + CaocaoNative.version() + " " + CaocaoNative.status()')
echo "bridge: $bridge"
echo "$bridge" | grep -q 'object version 1 {"running":false,"perm":true}' || bad "the helper is missing or gave an unexpected answer"

say "3. start sharing the way the page does"
js "CaocaoNative.startRide(JSON.stringify({token:'not-a-real-login',key:'$KEY',ride:'$RIDE',title:'Test ride',text:'Sharing test'})); 'asked'"
sleep 3
adb emu geo fix 101.6869 3.1390; sleep 3
adb emu geo fix 101.6875 3.1396; sleep 4
st=$(js 'CaocaoNative.status()'); echo "status in front: $st"
echo "$st" | grep -q '"running":true' || bad "sharing did not start"
echo "$st" | grep -q '"fixAge":-1' && bad "no GPS position reached the service"
adb exec-out screencap -p > shot-2-sharing.png
front=$(count "position not saved (401)"); echo "database calls so far: $front"
[ "$front" -ge 1 ] || bad "the service did not call the database"

say "4. another app in front (home screen), car keeps moving"
adb shell input keyevent KEYCODE_HOME
sleep 2
for i in 1 2 3 4 5; do adb emu geo fix 101.69$i 3.14$i; sleep 3; done
back=$(count "position not saved (401)"); echo "database calls so far: $back"
[ "$back" -ge $((front+3)) ] || bad "sharing slowed down or stopped in the background ($front -> $back)"
echo "status in the background: $(js 'CaocaoNative.status()')"

say "5. screen off, car keeps moving"
adb shell input keyevent KEYCODE_SLEEP
sleep 3
for i in 1 2 3 4 5; do adb emu geo fix 101.70$i 3.15$i; sleep 3; done
off=$(count "position not saved (401)"); echo "database calls so far: $off"
[ "$off" -ge $((back+3)) ] || bad "sharing slowed down or stopped with the screen off ($back -> $off)"
adb shell dumpsys activity services $PKG | grep -E "ServiceRecord|isForeground=|foregroundServiceType|types=" | head -6
adb shell input keyevent KEYCODE_WAKEUP
adb shell input keyevent 82
sleep 1

say "6. the page was asked for a fresh login when the database refused"
echo "status: $(js 'CaocaoNative.status()')"

say "7. stop"
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 2
js "CaocaoNative.stopRide(); 'asked to stop'"
sleep 3
st=$(js 'CaocaoNative.status()'); echo "status after stop: $st"
echo "$st" | grep -q '"running":false' || bad "sharing did not stop"
adb exec-out screencap -p > shot-3-after.png

say "the app's own log"
adb logcat -d -s Caocao:V | tail -60
say "crashes"
if adb logcat -d | grep -E "FATAL EXCEPTION|ANR in $PKG" ; then adb logcat -d -s AndroidRuntime:E | tail -40; bad "the app crashed"; else echo "none"; fi

say "RESULT: $problems problem(s)"
exit $problems
