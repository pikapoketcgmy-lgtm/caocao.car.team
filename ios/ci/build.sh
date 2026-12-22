#!/usr/bin/env bash
# Builds the iPhone app.  bash ios/ci/build.sh test     the test version, for the simulated iPhone ($SIM)
#                         bash ios/ci/build.sh release  the version for real iPhones, unsigned: checks that it builds
set -uo pipefail
kind="$1"
log="build-$kind.log"
if [ "$kind" = "test" ]; then
  xcodebuild build-for-testing -project ios/CaocaoDriver.xcodeproj -scheme CaocaoDriver \
    -destination "id=$SIM" -derivedDataPath "$RUNNER_TEMP/dd-test" > "$log" 2>&1
else
  xcodebuild build -project ios/CaocaoDriver.xcodeproj -scheme CaocaoDriver -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath "$RUNNER_TEMP/dd-release" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" > "$log" 2>&1
fi
code=$?
echo "----- what the compiler said"
grep -E "(error|warning):" "$log" | sed "s#$PWD/##" | sort -u | head -80 || true
grep -E "^\*\* " "$log" || true
if [ $code -ne 0 ]; then
  echo "----- the end of the build log"
  tail -40 "$log"
  exit $code
fi
if [ "$kind" = "release" ]; then
  APP="$RUNNER_TEMP/dd-release/Build/Products/Release-iphoneos/CaocaoDriver.app"
  echo "----- the app"
  ls "$APP"
  du -sh "$APP"
  plutil -p "$APP/Info.plist" | grep -E "CFBundleIdentifier|CFBundleDisplayName|CFBundleShortVersionString|CFBundleVersion|MinimumOSVersion|DTXcode\"|DTSDKName|UIBackgroundModes|location\"|NSLocationWhenInUse|UILaunchScreen|UIColorName|CFBundleIcons|AppIcon" || true
  # without these two sentences the iPhone closes the app when a driver takes a photo, and refuses calls
  for k in NSCameraUsageDescription NSMicrophoneUsageDescription NSLocationWhenInUseUsageDescription; do
    if ! plutil -extract "$k" raw -o - "$APP/Info.plist" > /dev/null 2>&1; then echo "PROBLEM: $k is missing"; exit 1; fi
  done
  if [ ! -f "$APP/ring.wav" ]; then echo "PROBLEM: the ring for new requests is missing"; exit 1; fi
  lipo -archs "$APP/CaocaoDriver"
  if strings "$APP/CaocaoDriver" | grep -q "CAOCAO_TEST_DIR"; then
    echo "PROBLEM: the test helper is inside the app for real iPhones"
    exit 1
  fi
  echo "the test helper is not in this app: good"
  echo "----- parts of iOS that Apple wants a stated reason for (none expected)"
  nm -u "$APP/CaocaoDriver" 2>/dev/null | grep -E "mach_absolute_time|NSUserDefaults|NSFileCreationDate|NSFileModificationDate|NSURLContentModificationDateKey|NSURLCreationDateKey|NSURLVolumeAvailableCapacity|NSFileSystemFreeSize|activeInputModes|_stat$|_fstat$|_lstat$|_getattrlist" || echo "none"
fi
