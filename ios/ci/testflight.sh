#!/usr/bin/env bash
# Builds the iPhone app for TestFlight, signs it with Apple's cloud signing and uploads it.
# Needs APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (from the repository's secrets) and BUILD_NUMBER.
set -euo pipefail
umask 077
missing=""
for v in APPLE_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 BUILD_NUMBER; do
  if [ -z "${!v:-}" ]; then missing="$missing $v"; fi
done
if [ -n "$missing" ]; then echo "PROBLEM: not set yet:$missing"; exit 1; fi

work="$RUNNER_TEMP/testflight"
rm -rf "$work"; mkdir -p "$work"
trap 'rm -rf "$work"' EXIT
printf '%s\n' "$ASC_KEY_P8" > "$work/key.p8"
if ! openssl pkey -in "$work/key.p8" -noout 2>/dev/null; then echo "PROBLEM: ASC_KEY_P8 is not a whole .p8 file"; exit 1; fi

# Signed only at the export below. Signing this step too would need a registered test iPhone, which the team has not got.
echo "building version $(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' ios/project.yml), build $BUILD_NUMBER"
if ! xcodebuild archive -project ios/CaocaoDriver.xcodeproj -scheme CaocaoDriver -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$work/app.xcarchive" -derivedDataPath "$RUNNER_TEMP/dd-testflight" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" > "$work/archive.log" 2>&1; then
  grep -E "error:" "$work/archive.log" | sort -u | head -20 || true
  tail -20 "$work/archive.log"
  exit 1
fi
app="$work/app.xcarchive/Products/Applications/CaocaoDriver.app"
if strings "$app/CaocaoDriver" | grep -c "CAOCAO_TEST_DIR" > /dev/null; then echo "PROBLEM: the test helper is inside the app"; exit 1; fi

# What the app is allowed to do (alerts) travels with its signature. Give the unsigned app a stand-in signature that
# carries it, so that the export below asks Apple for it.
sed 's/\$(CAOCAO_APS)/production/' ios/CaocaoDriver/CaocaoDriver.entitlements > "$work/app.entitlements"
codesign --force --sign - --entitlements "$work/app.entitlements" "$app"

export_app() {      # $1: export (a file here, to look at) or upload (to Apple)
cat > "$work/export.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
P
xcodebuild -exportArchive -archivePath "$work/app.xcarchive" -exportPath "$work/out-$1" -exportOptionsPlist "$work/export.plist" \
  -allowProvisioningUpdates -authenticationKeyPath "$work/key.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
}

echo "signing"
export_app export
mkdir "$work/look"
unzip -q "$work/out-export/"*.ipa -d "$work/look"
if ! codesign -d --entitlements - --xml "$work/look/Payload/CaocaoDriver.app" 2>/dev/null | tr -d ' \n\t' | grep -c "<key>aps-environment</key><string>production</string>" > /dev/null; then
  echo "PROBLEM: the signed app may not receive alerts. Is Push Notifications ticked for this app ID in the Apple developer account?"
  exit 1
fi
echo "signed, and allowed to receive alerts; uploading"
export_app upload
echo "uploaded: Apple now processes build $BUILD_NUMBER, then it shows in App Store Connect under TestFlight"
