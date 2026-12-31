#!/usr/bin/env bash
set -u
PKG=com.caocaocarteam.app
adb root >/dev/null 2>&1; sleep 3; adb wait-for-device; adb shell setprop persist.sys.timezone Asia/Kuala_Lumpur
adb shell wm size 1080x2040; adb shell settings put global sysui_demo_allowed 1; adb shell cmd overlay enable com.android.internal.systemui.navbar.gestural
sleep 4
demo(){ adb shell am broadcast -a com.android.systemui.demo -e command "$@" >/dev/null; }
adb install -r debug.apk; adb shell pm grant $PKG android.permission.ACCESS_FINE_LOCATION; adb shell pm grant $PKG android.permission.ACCESS_COARSE_LOCATION; adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS
adb emu geo fix 101.6865 3.1343
adb shell am start -W -n $PKG/io.github.pikapoketcgmy.caocaodriver.MainActivity; sleep 25
demo enter; demo clock -e hhmm 0941; demo battery -e level 100 -e plugged false; demo network -e wifi show -e level 4 -e fully true; demo network -e mobile show -e datatype none -e level 4 -e fully true; demo notifications -e visible false
adb forward tcp:9222 localabstract:webview_devtools_remote_$(adb shell pidof $PKG | tr -d '\r')
node ci/shots/shoot.js; r=$?
adb logcat -d | grep -A15 "FATAL EXCEPTION" | head -30
exit $r
