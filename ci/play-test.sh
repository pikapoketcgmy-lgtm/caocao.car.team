#!/usr/bin/env bash
# Installs the test build of the Google Play app on an emulator and tries what matters, as a passenger and as a driver.
# The website is the real one, with nobody logged in. The database is ci/fake-db.js with one made-up ride, so no real
# customer, driver or ride is touched.
set -u
PART=${PART:-all}       # "passenger" or "driver" does one half, so the two can run at the same time
PKG=com.caocaocarteam.app
MAIN=$PKG/io.github.pikapoketcgmy.caocaodriver.MainActivity
RIDE=00000000-0000-4000-8000-000000000001
API=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
# a made-up login whose "sub" is ...a1; it opens nothing
TOKEN=x.$(printf '{"sub":"00000000-0000-4000-8000-0000000000a1"}' | base64 -w0 | tr -d = | tr '/+' '_-').x
problems=0
say(){ echo; echo "=== $*"; }
bad(){ echo "PROBLEM: $*"; problems=$((problems+1)); }
js(){ node ci/page.js "$1"; }
ctl(){ curl -s "http://127.0.0.1:8099/ctl?$1" >/dev/null; }
asked(){ curl -s http://127.0.0.1:8099/seen | python3 -c 'import json,sys;print(json.load(sys.stdin)["seen"].get(sys.argv[1],0))' "$1"; }
shot(){ adb exec-out screencap -p > "shot-$API-$1.png"; }
ui(){ adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > ui.xml 2>/dev/null; }
has(){ ui; grep -q "$1" ui.xml; }
tap(){
  ui
  xy=$(python3 -c '
import re,sys
s=open("ui.xml",encoding="utf-8",errors="ignore").read()
m=re.search(r"resource-id=\"[^\"]*"+re.escape(sys.argv[1])+r"\"[^>]*bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"",s)
print("%d %d"%((int(m.group(1))+int(m.group(3)))//2,(int(m.group(2))+int(m.group(4)))//2) if m else "")
' "$1")
  if [ -n "$xy" ]; then adb shell input tap $xy; echo "tapped $1"; return 0; fi
  echo "no $1 on screen; in front: $(adb shell dumpsys window | grep -m1 mCurrentFocus | tr -d '\r')"; return 1
}
notes(){ adb shell dumpsys notification --noredact > notes.txt; }
showing(){ notes; grep -q "pkg=$PKG.* id=$1 " notes.txt; }
wait_for(){ for _ in $(seq 1 "$2"); do showing "$1" && return 0; sleep 1; done; return 1; }
top(){ adb shell dumpsys activity activities | grep -E "topResumedActivity|mResumedActivity" | head -1; }
devtools(){ adb forward tcp:9222 localabstract:webview_devtools_remote_$(adb shell pidof $PKG | tr -d '\r') >/dev/null; }
open_app(){ adb shell am start -W -n $MAIN --es caocao.test.db http://10.0.2.2:8099 >/dev/null; sleep 2; }
service(){ adb shell dumpsys activity services $PKG | grep -q "$1"; }

# "Pixel Launcher isn't responding" and the like come from a slow emulator and cover the app: keep them away
adb shell settings put global hide_error_dialogs 1
node ci/fake-db.js & DB=$!
adb install -r debug.apk || bad "install failed"
adb logcat -c
for i in $(seq 1 30); do adb shell ping -c 1 -W 2 caocaocarteam.com >/dev/null 2>&1 && break; sleep 2; done

say "1. open the app (Android level $API)"
open_app; sleep 25; devtools
page=$(js 'location.href + " | " + (document.body ? document.body.innerText.replace(/\s+/g," ").slice(0,120) : "")'); echo "$page"
echo "$page" | grep -q '^https://caocaocarteam\.com/' || bad "the app did not open the website"
echo "$page" | grep -q "Caocao\|曹操" || bad "the page that loaded is not the Caocao website"
shot 1-open
mark=$(js 'document.documentElement.getAttribute("data-app") + " " + CaocaoNative.version() + " " + CaocaoNative.platform() + " " + CaocaoNative.store() + " " + typeof navigator.share'); echo "in the app: $mark"
[ "$mark" = "android 7 android play function" ] || bad "the website does not see the app as expected"
bars=$(adb shell dumpsys window displays | grep -oE "statusBars[^}]*frame=\[[0-9,]+\]\[[0-9,]+\]" | head -1); echo "status bar: $bars"
dpr=$(js 'String(devicePixelRatio)'); h=$(js 'String(innerHeight)'); full=$(adb shell wm size | grep -oE '[0-9]+$' | tail -1)
echo "page height $h x $dpr of $full"
python3 -c "import sys;sys.exit(0 if float('$h')*float('$dpr')<$full-40 else 1)" || bad "the page runs under the status or navigation bar"

W=$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | cut -dx -f1); H=$full
if [ "$PART" != driver ]; then
say "2. the keyboard does not cover the page"
js "var i=document.createElement('input');i.id='ciType';i.style.cssText='position:fixed;left:0;bottom:0;width:100vw;height:60px;z-index:2147483647';document.body.appendChild(i);'ok'"
sleep 1; y=$(js "var r=document.getElementById('ciType').getBoundingClientRect();String(Math.round((r.top+r.height/2)*devicePixelRatio))"); 
adb shell input tap $((W/2)) $((y+60)); sleep 4; h2=$(js 'String(innerHeight)'); shot 2-typing
echo "page height with the keyboard: $h -> $h2"
if adb shell dumpsys input_method | grep -q "mInputShown=true"; then [ "$h2" -lt "$h" ] 2>/dev/null || bad "the keyboard covers the page"; else echo "(no keyboard came up on this emulator)"; fi
adb shell input keyevent KEYCODE_ESCAPE; js "document.getElementById('ciType').remove();'ok'"; sleep 1
open_app

say "3. location: the app says what it is for, then Android asks"
ask="window.__geo='';navigator.geolocation.getCurrentPosition(function(p){window.__geo='ok '+p.coords.latitude.toFixed(3)},function(e){window.__geo='refused '+e.code},{enableHighAccuracy:true,timeout:30000}); 'asked'"
js "$ask"; sleep 3; shot 3-tell-location
has "even when the app is closed or not in use" || bad "the explanation about location did not show first"
grep -q permission_allow ui.xml && bad "Android's question came before the explanation"
tap "android:id/button2" || bad "no Not now button"
sleep 3; geo=$(js 'String(window.__geo)'); echo "after Not now: $geo"
echo "$geo" | grep -q "^refused" || bad "the page got a position after Not now"
has permission_allow && bad "Android's question came although the person said Not now"
echo "allowed: $(js 'String(CaocaoNative.locationKind())')"

say "4. a passenger who has not allowed location still gets news of the ride"
js 'window.__pageWake = window.caocaoNativeWake; window.caocaoNativeWake = function(){}; "website set aside for the test"'
W1="{mode:'ride',ride:'$RIDE',status:'requested',token:'$TOKEN',key:'k',title:'Caocao',text:'Watching your ride',texts:{accepted:['Your driver is on the way','Tap to open'],arrived:['Your driver has arrived','Tap to open'],cancelled:['The ride was cancelled','Tap to open']}}"
js "CaocaoNative.startWatch(JSON.stringify($W1)); 'asked'"; sleep 3
tap permission_allow_button || echo "(no question about notifications)"; sleep 4
st=$(js 'CaocaoNative.watchStatus()'); echo "$st"
echo "$st" | grep -q '"running":true,"mode":"ride"' || bad "following the ride did not start"
echo "$st" | grep -q '"okAge":-1' && bad "the app got no answer about the ride"
showing 3 || bad "no notification shows that the ride is being followed"
adb shell dumpsys activity services $PKG | grep -E "ServiceRecord|types=" | head -4
adb shell input keyevent KEYCODE_HOME; sleep 2; adb shell input keyevent KEYCODE_SLEEP
ctl status=accepted; wait_for 11 15 && echo "accepted: told, with the phone locked" || bad "no alert that the driver accepted"
adb shell input keyevent KEYCODE_WAKEUP; adb shell input keyevent 82; sleep 2; adb shell cmd statusbar expand-notifications; sleep 2; shot 4-passenger-alert; adb shell cmd statusbar collapse
open_app; sleep 1; showing 11 && bad "the alert stays after the app was opened"
adb shell input keyevent KEYCODE_HOME; sleep 6
ctl message=1; wait_for 11 15 && grep -q "Message from your driver" notes.txt && echo "chat: told" || bad "no alert for a chat message"
ctl call=offer; wait_for 12 15 && grep -q "Your driver is calling" notes.txt && echo "call: rings" || bad "an in-app call does not ring"
ctl call=end; sleep 8; showing 12 && bad "it keeps ringing after the caller hung up"
ctl status=in_trip; sleep 8; service RideNewsService && bad "following did not end when the trip started"
showing 3 && bad "the notification stayed after following ended"

say "5. location allowed: Agree, then Android's question"
open_app; sleep 15; js "$ask"; sleep 3
tap "android:id/button1" || bad "no Agree button"
sleep 3; shot 5-ask-location
tap permission_allow_foreground_only_button || tap permission_allow_button || bad "Android did not ask for location"
sleep 2; adb emu geo fix 101.6869 3.1390; sleep 6
geo=$(js 'String(window.__geo)'); echo "position: $geo"; echo "$geo" | grep -q "^ok 3.139" || bad "the page got no position after Agree"

fi

if [ "$PART" != passenger ]; then
if [ "$PART" = driver ]; then
  for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS; do adb shell pm grant $PKG android.permission.$p 2>/dev/null; done
  js 'window.__pageWake = window.caocaoNativeWake; window.caocaoNativeWake = function(){}; "website set aside for the test"'
fi
say "6. an online driver: position goes to the company and a new request rings with the phone locked"
js "CaocaoNative.startWatch(JSON.stringify({mode:'wait',token:'$TOKEN',key:'k',title:'Caocao',text:'Online',texts:{'new':['New ride request','Tap to open and accept']}})); 'asked'"; sleep 5
st=$(js 'CaocaoNative.watchStatus()'); echo "$st"; echo "$st" | grep -q '"mode":"wait".*"positions":true' || bad "watching for requests did not start with positions"
adb shell dumpsys activity services $PKG | grep -E "ServiceRecord|types=" | head -4
adb shell input keyevent KEYCODE_HOME; sleep 1; adb shell input keyevent KEYCODE_SLEEP
for i in 1 2 3 4; do adb emu geo fix 101.69$i 3.14$i; sleep 5; done
curl -s http://127.0.0.1:8099/seen | grep -o '"rpc/driver_poll":"[^}]*}' ; curl -s http://127.0.0.1:8099/seen | grep -q 'p_lat' || bad "no position was sent while waiting with the screen off"
ctl offer=1; wait_for 10 15 && echo "new request: rings" || bad "a new request does not ring"
ctl offer=0; sleep 8; showing 10 && bad "it keeps ringing after the request went to someone else"
adb shell input keyevent KEYCODE_WAKEUP; adb shell input keyevent 82; sleep 1; open_app
js 'CaocaoNative.stopWatch(); "stop"'; sleep 2; service WatchService && bad "going offline did not stop it"

say "7. a driver on a ride: position shared in front, behind another app and with the screen off"
ctl status=accepted
js "CaocaoNative.startRide(JSON.stringify({token:'$TOKEN',key:'k',ride:'$RIDE',title:'Caocao',text:'Sharing your position with the passenger',gone:['The passenger cancelled','Tap to open']})); 'asked'"; sleep 4
adb emu geo fix 101.70 3.15; sleep 4; a=$(asked rpc/update_ride_location); echo "saved in front: $a"; [ "$a" -ge 1 ] || bad "no position saved"
shot 7-sharing
adb shell input keyevent KEYCODE_HOME; for i in 1 2 3 4 5; do adb emu geo fix 101.71$i 3.15$i; sleep 3; done; b=$(asked rpc/update_ride_location); echo "behind another app: $b"; [ "$b" -ge $((a+3)) ] || bad "sharing slowed down behind another app"
adb shell input keyevent KEYCODE_SLEEP; for i in 1 2 3 4 5; do adb emu geo fix 101.72$i 3.16$i; sleep 3; done; c=$(asked rpc/update_ride_location); echo "screen off: $c"; [ "$c" -ge $((b+3)) ] || bad "sharing slowed down with the screen off"
ctl message=2; wait_for 11 15 && grep -q "Message from your passenger" notes.txt && echo "chat: told" || bad "the driver is not told of a chat message"
adb shell cmd notification >/dev/null 2>&1
ctl status=cancelled; sleep 20; notes; grep -q "The passenger cancelled" notes.txt && echo "cancelled: told" || bad "the driver is not told that the passenger cancelled"
service ShareService && bad "sharing went on after the ride was cancelled"
adb shell input keyevent KEYCODE_WAKEUP; adb shell input keyevent 82; sleep 1

say "8. the phone's back key and Share trip"
# the link is really tapped: a web view skips pages nobody touched when it goes back
open_app; js "var a=document.createElement('a');a.href='/privacy/';a.textContent='.';a.style.cssText='position:fixed;left:0;top:0;width:100vw;height:100vh;z-index:2147483647';document.body.appendChild(a);'link'"; sleep 1
adb shell input tap $((W/2)) $((H/2)); sleep 6; echo "at: $(js 'location.pathname')"
adb shell input keyevent KEYCODE_BACK; sleep 5; at=$(js 'location.pathname'); echo "after back: $at"; [ "$at" = "/" ] || bad "back did not leave the privacy page"
js "navigator.share({title:'Caocao',text:'Follow my trip',url:'https://caocaocarteam.com/trip/'}); 'asked'"; sleep 4; shot 8-share; t=$(top); echo "$t"
echo "$t" | grep -qi "chooser\|resolver\|intentresolver" || bad "the phone's share sheet did not open"
adb shell input keyevent KEYCODE_BACK; sleep 2; open_app
js 'location.href="/caocao-driver.apk"; "asked for the app file"'; sleep 4; echo "at: $(js 'location.pathname')"; top | grep -q "$PKG" || bad "the app file was opened somewhere"
adb shell input keyevent KEYCODE_BACK; sleep 2; top | grep -q "$PKG" && bad "back on the first screen did not put the app aside"
adb shell pidof $PKG >/dev/null || bad "back closed the app"

say "9. choosing a photo"
open_app; js "var i=document.createElement('input');i.type='file';i.accept='image/*';i.id='ciPhoto';i.style.cssText='position:fixed;left:0;top:0;width:100vw;height:100vh;z-index:2147483647;opacity:.01';document.body.appendChild(i);'added'"
adb shell input tap $((W/2)) $((H/2)); sleep 4; t=$(top); echo "$t"; echo "$t" | grep -q "MainActivity" && bad "the photo chooser did not open"
adb shell input keyevent KEYCODE_BACK; sleep 2

fi

say "the app's own log"; adb logcat -d -s Caocao:V | tail -70
say "crashes"; # the app's own crashes carry its name ("Process: com..."); a crash of the test's own tool for reading the screen does not count
if adb logcat -d | grep -E "AndroidRuntime: Process: $PKG|ANR in $PKG|Fatal signal.*caocaocarteam"; then adb logcat -d -s AndroidRuntime:E | tail -40; bad "the app crashed"; else echo none; fi

if [ "$PART" != passenger ]; then
say "10. the version made for Google Play, as a phone would get it from the bundle"
adb uninstall $PKG >/dev/null; java -jar bundletool.jar install-apks --apks=play.apks --adb="$(command -v adb)" || bad "the Google Play version does not install"
adb logcat -c; adb shell am start -W -n $MAIN | grep -E "Status|LaunchState"; sleep 25; shot 9-play-version
[ -n "$(adb shell pidof $PKG | tr -d '\r')" ] || bad "the Google Play version is not running"
adb shell dumpsys package $PKG | grep -E "versionName|versionCode|targetSdk" | head -3
adb logcat -d | grep -E "AndroidRuntime: Process: $PKG|ANR in $PKG" && bad "the Google Play version crashed"
# Only a debuggable app may be looked into. The test phones run a developer edition of Android, where the web view opens
# that door by itself for every app, so the open door counts only on an ordinary Android.
flags=$(adb shell dumpsys package $PKG | grep -m1 -E "pkgFlags|flags=\["); echo "$flags"; [ -n "$flags" ] || bad "could not read the app's flags"
echo "$flags" | grep -q DEBUGGABLE && bad "the Google Play version is a debug build"
dev=$(adb shell getprop ro.debuggable | tr -d '\r'); door=$(adb shell cat /proc/net/unix | grep -c "webview_devtools_remote_$(adb shell pidof $PKG | tr -d '\r')"); echo "developer edition of Android: $dev, door: $door"
[ "$door" != 0 ] && [ "$dev" != 1 ] && bad "the Google Play version can be looked into"
fi
kill $DB
say "RESULT: $problems problem(s) on Android level $API"
exit $problems
