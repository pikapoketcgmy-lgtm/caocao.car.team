#!/usr/bin/env bash
# Runs the automatic test (CaocaoDriverUITests) on the simulated iPhone picked earlier ($SIM) and prints what it found.
set -uo pipefail
SHARED=/tmp/caocao-ios-test
rm -rf "$SHARED"; mkdir -p "$SHARED"
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" -b | tail -2
echo "testing on: $SIM_NAME"
TEST_RUNNER_CAOCAO_TEST_DIR="$SHARED" xcodebuild test-without-building -project ios/CaocaoDriver.xcodeproj -scheme CaocaoDriver \
  -destination "id=$SIM" -derivedDataPath "$RUNNER_TEMP/dd-test" > test.log 2>&1
code=$?
echo "----- what the test found"
cat "$SHARED/report.txt" 2>/dev/null || echo "(the test wrote no report)"
echo
echo "----- the app's own notes"
cat "$SHARED/log.txt" 2>/dev/null || echo "(the app wrote no notes)"
echo "----- crashes"
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i caocao || echo "none"
echo "----- the test tool's verdict"
grep -E "Test Case|error:|\*\* TEST|Executed [0-9]+ test" test.log | tail -12
if [ $code -ne 0 ]; then
  echo "----- the end of the test tool's log"
  tail -30 test.log
fi
exit $code
