#!/usr/bin/env bash
set -u
adb shell settings put global hide_error_dialogs 1
PKG=com.caocaocarteam.app
adb shell wm size 1080x2040; adb shell settings put system show_touches 1; adb shell cmd overlay enable com.android.internal.systemui.navbar.gestural; sleep 3
node ci/fake-db.js & DB=$!
adb install -r debug.apk; adb emu geo fix 101.6851 3.1306
adb shell am start -W -n $PKG/io.github.pikapoketcgmy.caocaodriver.MainActivity --es caocao.test.db http://10.0.2.2:8099; sleep 25
node ci/shots/film.js; r=$?
adb logcat -d -s Caocao:V | tail -40; adb logcat -d | grep -A15 "FATAL EXCEPTION" | head -30
kill $DB; exit $r
