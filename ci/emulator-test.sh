#!/usr/bin/env bash
# Installs the test build on an emulator and checks the things that matter:
#   1. the app opens the website,
#   2. Android asks the driver for location, and the page's own GPS works once allowed,
#   3. the page can reach the app's helper (CaocaoNative),
#   4. sharing keeps reading GPS and calling the database with the app in the background and the screen off,
#   4b. watching for new ride requests keeps going in the background, and the ringing notification shows,
#   5. the app file published on the website is signed with the company's key, installs and opens.
# It also reports whether Google accepts the website's map key on the address the website is at.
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
# tap the button of an Android question (found by its internal name), if it is on screen
tap(){
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb shell cat /sdcard/ui.xml > ui.xml 2>/dev/null
  xy=$(python3 -c '
import re,sys
s=open("ui.xml",encoding="utf-8",errors="ignore").read()
m=re.search(r"resource-id=\"[^\"]*"+re.escape(sys.argv[1])+r"\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"",s)
print("%d %d"%((int(m.group(1))+int(m.group(3)))//2,(int(m.group(2))+int(m.group(4)))//2) if m else "")
' "$1")
  if [ -n "$xy" ]; then adb shell input tap $xy; echo "tapped $1 at $xy"; return 0; fi
  echo "no $1 on screen"; return 1
}

adb install -r caocao-driver-debug.apk || bad "install failed"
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
# The website moved to the company's own name on 30 November 2026. The app starts at the website's first address,
# at GitHub, which sends it on; it must end up at the company's name, over https.
on_site(){ echo "$1" | grep -Eq '^https://(www\.)?caocaocarteam\.com/'; }
page=$(where)
echo "page: $page"
if ! on_site "$page"; then
  echo "not there yet; the app's log says:"; adb logcat -d -s Caocao:V chromium:V | tail -15
  sleep 20; page=$(where); echo "page after waiting: $page"
fi
adb exec-out screencap -p > shot-1-open.png
on_site "$page" || bad "the app did not end up on the website at caocaocarteam.com"
echo "$page" | grep -q "Caocao\|曹操" || bad "the page that loaded is not the Caocao website"
echo "the website is at: ${page%% | *}"
echo "user agent: $(js 'navigator.userAgent')"

say "2. the page can reach the app; nothing is allowed yet"
bridge=$(js 'typeof CaocaoNative + " version " + CaocaoNative.version() + " " + CaocaoNative.status()')
echo "bridge: $bridge"
echo "$bridge" | grep -q 'object version 4 {"running":false,"perm":false}' || bad "the helper is missing or gave an unexpected answer"
kind=$(js 'String(CaocaoNative.locationKind())'); echo "location allowed: $kind"
echo "$kind" | grep -qE '^"?(fine|coarse|none)"?$' || bad "the app did not say how exact a position it may use"
mark=$(js 'document.documentElement.getAttribute("data-app") + " " + typeof window.caocaoNativeWake + " " + typeof CaocaoNative.startRide + " " + typeof CaocaoNative.status + " " + typeof CaocaoNative.keepScreenOn')
echo "the website inside the app: $mark"
[ "$mark" = "android function function function function" ] || bad "the website did not recognise that it is inside the app"

say "2b. the page wants GPS: Android asks the driver, the driver allows it"
js "navigator.geolocation.getCurrentPosition(function(p){window.__geo='ok '+p.coords.latitude.toFixed(3)},function(e){window.__geo='refused '+e.code},{enableHighAccuracy:true,timeout:25000}); 'asked'"
sleep 4
adb exec-out screencap -p > shot-2-ask-location.png
tap permission_allow_foreground_only_button || bad "Android did not ask for location"
sleep 2
adb emu geo fix 101.6869 3.1390; sleep 5
geo=$(js 'String(window.__geo)'); echo "the page's own GPS: $geo"
echo "$geo" | grep -q "^ok 3.139" || bad "the page did not get a position after the driver allowed it"
echo "status: $(js 'CaocaoNative.status()')"

say "3. start sharing the way the page does"
# Nobody is logged in here, so the website would rightly stop a share it knows nothing about.
# Set its part aside for now and count how often the app asks it for a fresh login.
js 'window.__pageWake = window.caocaoNativeWake; window.__asked = 0; window.caocaoNativeWake = function(){ window.__asked++; }; "website set aside for the test"'
js "CaocaoNative.startRide(JSON.stringify({token:'not-a-real-login',key:'$KEY',ride:'$RIDE',title:'Test ride',text:'Sharing test'})); 'asked'"
sleep 3
adb exec-out screencap -p > shot-3-ask-notify.png
tap permission_allow_button || echo "(no question about notifications)"
sleep 1
adb emu geo fix 101.6869 3.1390; sleep 3
adb emu geo fix 101.6875 3.1396; sleep 4
st=$(js 'CaocaoNative.status()'); echo "status in front: $st"
echo "$st" | grep -q '"running":true' || bad "sharing did not start"
echo "$st" | grep -q '"fixAge":-1' && bad "no GPS position reached the service"
adb exec-out screencap -p > shot-4-sharing.png
notes=$(adb shell dumpsys notification --noredact | grep -c "NotificationRecord.*pkg=$PKG" || true); echo "notifications on show: $notes"
[ "$notes" -ge 1 ] || bad "the sharing notification is not showing"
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
asked=$(js 'String(window.__asked)'); echo "times the app asked the page: $asked"
[ "${asked:-0}" -ge 1 ] 2>/dev/null || bad "the app did not ask the page for a fresh login"

say "7. stop"
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 2
# the website's own rule: a share with no ride behind it (nobody is logged in) must be stopped
js 'window.__pageWake(); "website asked to look"'
sleep 3
st=$(js 'CaocaoNative.status()'); echo "status after stop: $st"
echo "$st" | grep -q '"running":false' || bad "sharing did not stop"
adb exec-out screencap -p > shot-5-after.png

say "7a. watching for new ride requests with the app out of sight"
echo "notifications allowed: $(js 'String(CaocaoNative.canNotify())'), helper version: $(js 'String(CaocaoNative.version())')"
before=$(js 'String(window.__asked)')
js "CaocaoNative.startWatch(JSON.stringify({mode:'wait',token:'not-a-real-login',key:'$KEY',title:'Test',text:'Waiting test',texts:{new:['New ride request','Tap to open']}})); 'asked'"
sleep 4
st=$(js 'CaocaoNative.watchStatus()'); echo "watching in front: $st"
echo "$st" | grep -q '"running":true' || bad "watching did not start"
echo "$st" | grep -q '"positions":true' || bad "a waiting driver's position is not being followed"
adb shell input keyevent KEYCODE_HOME
sleep 14
adb shell dumpsys activity services $PKG | grep -E "ServiceRecord|isForeground=|types=" | head -6
adb shell dumpsys activity services $PKG | grep -q "WatchService" || bad "the watching service is not running in the background"
after=$(js 'String(window.__asked)'); echo "times the app asked the page for a login: $before -> $after"
[ "${after:-0}" -gt "${before:-0}" ] 2>/dev/null || bad "watching did not call the database in the background"
echo "test ring: $(js 'String(CaocaoNative.testAlert())')"
sleep 2
adb shell dumpsys notification --noredact > notes.txt
grep -E "NotificationRecord.*pkg=$PKG" notes.txt | head -5
grep -q "channel=requests" notes.txt || grep -q "pkg=$PKG.* id=10 " notes.txt || bad "the ringing notification for a new request did not show"
adb exec-out screencap -p > shot-6-ring.png
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 3
adb shell dumpsys notification --noredact > notes.txt
if grep -q "pkg=$PKG.* id=10 " notes.txt; then bad "the ringing did not stop when the app was opened"; fi
js 'CaocaoNative.stopWatch(); "asked to stop"'
sleep 2
st=$(js 'CaocaoNative.watchStatus()'); echo "watching after stop: $st"
echo "$st" | grep -q '"running":false' || bad "watching did not stop"

say "7c. choosing a photo (a driver's IC, licence, car)"
js "var i=document.createElement('input');i.type='file';i.accept='image/*';i.id='ciPhoto';i.style.cssText='position:fixed;left:0;top:0;width:100vw;height:100vh;z-index:2147483647;opacity:.01';document.body.appendChild(i);'added'"
size=$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1); adb shell input tap $(( ${size%x*} / 2 )) $(( ${size#*x} / 2 ))
sleep 4
top=$(adb shell dumpsys activity activities | grep -E "topResumedActivity|mResumedActivity" | head -1); echo "on top after tapping the photo box: $top"
adb exec-out screencap -p > shot-7-photo.png
echo "$top" | grep -q "$PKG/.MainActivity" && bad "tapping a photo box did not open the phone's photo chooser"
adb shell input keyevent KEYCODE_BACK
sleep 3
top=$(adb shell dumpsys activity activities | grep -E "topResumedActivity|mResumedActivity" | head -1)
echo "$top" | grep -q "$PKG/.MainActivity" || { adb shell input keyevent KEYCODE_BACK; sleep 2; }
adb shell pidof $PKG >/dev/null || bad "the app died after the photo chooser was closed"
echo "page after closing the chooser without a photo: $(js "var i=document.getElementById('ciPhoto'),n=i.files.length;i.remove();'files chosen: '+n")"

say "7b. does Google accept the website's map key on this address? (for the owner to know; not an app fault)"
js 'location.href = new URL("driver/", location.href).href; "opening the page for drivers, which has no map of its own"'
sleep 8
echo "page: $(js 'location.href')"
ask_google(){ js "$(sed "s/__WHICH__/$1/" ci/map-key-check.js)"; }
wrong=$(ask_google wrong); echo "a key spoiled on purpose: $wrong"
js 'location.reload(); "page loaded afresh"'
sleep 8
real=$(ask_google real); echo "the website's key: $real"
case "$wrong|$real" in
  refused*"|accepted"*) echo "MAP KEY: accepted on this address" ;;
  refused*"|refused"*)  echo "MAP KEY: REFUSED on this address. The website shows its other map until the address is allowed for the key in Google's console." ;;
  *) echo "MAP KEY: could not tell this time" ;;
esac

say "the app's own log"
adb logcat -d -s Caocao:V | tail -60
say "crashes"
if adb logcat -d | grep -E "FATAL EXCEPTION|ANR in $PKG" ; then adb logcat -d -s AndroidRuntime:E | tail -40; bad "the app crashed"; else echo "none"; fi

say "8. the app file published on the website (the one drivers install)"
SIGNED_BY=2104eec9466dbcaf1046cb8493fad1637cb6c9034590c52c1bd7b361899ecb05
SIGNER="$ANDROID_HOME/build-tools/35.0.0/apksigner"
# an app file starts with the letters PK; anything else (a holding page, for example) is not it
fetch_apk(){ curl -fsSL --max-time 60 -o published.apk "$1" && [ "$(head -c 2 published.apk)" = "PK" ] && echo "downloaded from $1"; }
if fetch_apk "https://caocaocarteam.com/caocao-driver.apk" || fetch_apk "https://pikapoketcgmy-lgtm.github.io/caocao.car.team/caocao-driver.apk"; then
  sha256sum published.apk
  "$SIGNER" verify --print-certs published.apk | grep -E "certificate DN|certificate SHA-256" | head -2
  "$SIGNER" verify --print-certs published.apk | grep -q "certificate SHA-256 digest: $SIGNED_BY" || bad "the published file is not signed with the company's key"
  adb uninstall $PKG >/dev/null
  adb install published.apk || bad "the published file does not install"
  adb logcat -c
  adb shell am start -W -n $PKG/.MainActivity | grep -E "Status|LaunchState"
  sleep 25
  adb exec-out screencap -p > shot-6-published.png
  [ -n "$(adb shell pidof $PKG | tr -d '\r')" ] || bad "the published app is not running after being opened"
  if adb logcat -d | grep -E "FATAL EXCEPTION"; then bad "the published app crashed"; else echo "opened without a crash"; fi
  adb shell dumpsys package $PKG | grep -E "versionName|versionCode|targetSdk" | head -3
else
  bad "the app file cannot be downloaded from the website"
fi

say "RESULT: $problems problem(s)"
exit $problems
