#!/usr/bin/env bash
# Runs the automatic tests (CaocaoDriverUITests) on the simulated iPhone picked earlier ($SIM) and prints what they found.
set -uo pipefail
SHARED=/tmp/caocao-ios-test
APP_ID=com.caocaocarteam.app
rm -rf "$SHARED"; mkdir -p "$SHARED"
: > test.log
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" -b | tail -1
echo "testing on: $SIM_NAME"

# A test cannot close the web page's own process from inside the simulated iPhone, so this does it when a test asks.
(
  while [ ! -f "$SHARED/helper-stop" ]; do
    if [ -f "$SHARED/kill-page" ]; then
      rm -f "$SHARED/kill-page"
      pids=$(pgrep -f "com.apple.WebKit.WebContent" | tr '\n' ' ')
      if [ -n "$pids" ]; then kill -9 $pids 2>/dev/null; fi
      echo "${pids:-none found}" > "$SHARED/kill-page-done.tmp"
      mv "$SHARED/kill-page-done.tmp" "$SHARED/kill-page-done"
    fi
    # an alert, handed to the simulated iPhone the way Apple would
    if [ -f "$SHARED/send-alert" ]; then
      rm -f "$SHARED/send-alert"
      said=$(xcrun simctl push "$SIM" "$APP_ID" ios/ci/test-alert.json 2>&1 | tail -1)
      echo "${said:-no answer}" > "$SHARED/send-alert-done.tmp"
      mv "$SHARED/send-alert-done.tmp" "$SHARED/send-alert-done"
    fi
    sleep 0.3
  done
) &
helper=$!

failed=0
# Runs the named tests one after another, in the order of their letters.
run() {
  echo "running $*"
  only=()
  for t in "$@"; do only+=("-only-testing:CaocaoDriverUITests/DriverAppUITests/$t"); done
  if ! TEST_RUNNER_CAOCAO_TEST_DIR="$SHARED" xcodebuild test-without-building -project ios/CaocaoDriver.xcodeproj -scheme CaocaoDriver \
      -destination "id=$SIM" -derivedDataPath "$RUNNER_TEMP/dd-test" "${only[@]}" >> test.log 2>&1; then
    failed=$((failed + 1))
    echo "  not everything passed"
  fi
}
run testA_DriverApp testB_PageComesBack testD_LockedPhone
# The simulated iPhone is locked now. Start it afresh, and forget the driver's answer about location so it asks again.
xcrun simctl shutdown "$SIM"
xcrun simctl boot "$SIM"
xcrun simctl bootstatus "$SIM" -b | tail -1
xcrun simctl privacy "$SIM" reset location "$APP_ID" || echo "(could not reset the location answer)"
run testC_LocationRefused testE_Alerts
touch "$SHARED/helper-stop"
wait "$helper" 2>/dev/null

echo "----- what the tests found"
cat "$SHARED/report.txt" 2>/dev/null || echo "(the tests wrote no report)"
echo
echo "----- the app's own notes"
cat "$SHARED/log.txt" 2>/dev/null || echo "(the app wrote no notes)"
echo "----- crashes"
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i caocao || echo "none"
echo "----- the test tool's verdict"
grep -E "Test Case .*(passed|failed)|error:|\*\* TEST" test.log | tail -16
if [ "$failed" -ne 0 ]; then
  echo "----- the end of the test tool's log"
  tail -40 test.log
fi
echo "tests that did not pass: $failed"
exit "$failed"
