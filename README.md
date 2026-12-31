# Caocao Car Team: the Google Play app

This branch (`play-store`) holds the Android app made for Google Play: one app for passengers and drivers, ID
`com.caocaocarteam.app`. It started from the driver app on the branch `driver-app`, whose file on the website
(ID `io.github.pikapoketcgmy.caocaodriver`) goes on as before and is not touched from here.

What it has beyond the website's driver app: it follows a passenger's ride with the phone locked (`RideNewsService`,
no location needed), tells either side of chat messages and in-app calls (`RideTalk`), explains what location is used
for before Android asks, opens the phone's share sheet, uses the phone's back key inside the app, and never fetches an
app file. It targets Android 16, which Google Play asks for.

Every push builds it and tries it on emulators (`.github/workflows/play-store.yml`, `ci/play-test.sh`), with a made-up
database (`ci/fake-db.js`). Nothing is sent to Google from here. The bundle is built unsigned; the upload key is never
stored in the files of this repository. Each upload to Google needs a higher `versionCode` in `app/build.gradle`.

The rest of this file is about the website's driver app and the iPhone app, on the branch `driver-app`.

---

# Caocao Car Team: the Android driver app and the iPhone app

This branch holds two small apps: the Android one is for drivers, the iPhone one is for passengers and drivers. Each one opens the same web link as everyone else
(https://caocaocarteam.com/) and adds the one thing a web page cannot do by itself:
during a ride it keeps sharing the driver's position while the phone is locked or another app is in front.

The website itself lives on the `main` branch.

| | Android | iPhone |
|---|---|---|
| Code | `app/` (Java, nothing but Android itself) | `ios/` (Swift, nothing but iOS itself) |
| Drivers get it from | https://caocaocarteam.com/driver/ | not handed out yet: this needs the company's Apple developer membership |
| Automatic build and test | `.github/workflows/driver-app.yml`, on an Android emulator | `.github/workflows/driver-app-ios.yml`, on a simulated iPhone |

## How they fit together

The page finds a helper called `CaocaoNative` inside either app, with the same jobs in both:
`startRide(...)`, `stopRide()`, `status()` and `keepScreenOn(...)`.
When a driver's ride starts, the page calls `startRide` with the ride and the driver's login. The app then reads GPS
and saves the position to the database, moving or standing, screen on or off. It stops when the page says so,
when the ride is over, or after 20 minutes of failures. Positions only ever go to the company's own database.

**Android** (`app/`)

- `MainActivity` shows the website in a web view and gives the page the helper.
- `ShareService` does the sharing, with a notification on show while it runs.

**iPhone** (`ios/`)

- `WebViewController` shows the website in a web view. `PageBridge.js` is put into the page before the page's own
  code runs: it gives the page the helper, and answers the page's GPS requests from the app, so the iPhone asks the
  driver for location once and not twice.
- `RideSharer` reads GPS and does the sharing. The iPhone shows its location mark while it runs.
- An iPhone puts the web page to sleep while the phone is locked. The page therefore hands the iPhone app a login
  with plenty of time left (see `longLogin` in the website), and the app asks the page for a new one in good time.
- `TestHook.swift` exists only in test builds. It is not in the app drivers install; the build checks that.

## The website's address

The website is at https://caocaocarteam.com/, the company's own name, since 30 November 2026. It started at
https://pikapoketcgmy-lgtm.github.io/caocao.car.team/; GitHub sends that first address on to the new one.

- Android, from version 1.1: `SiteRules.java` holds the rule. The app still starts at the first address and accepts
  both, so the same app worked before and after the move. Version 1.0 knew only the first address: on a phone that
  still has it, the website opens in the phone's browser until the driver installs 1.1.
  `ci/site-rules-check.sh` checks the rule.
- iPhone: the app opens https://caocaocarteam.com/ directly. `WebViewController.swift` and `PageBridge.js` each
  name the address.
- `site-check/` is a report on both addresses, seen from outside (names, forwarding, certificate, files).

Any other address opens in the phone's browser, not in the app.

## Building and testing

Every push to this branch that touches an app makes GitHub build that app and try it out.

- Android: `ci/site-rules-check.sh`, then `ci/emulator-test.sh` on an emulator. The unsigned result and the screenshots are kept in the
  pre-release named `driver-app-build`.
- iPhone: `ios/ci/page-bridge-test.js` checks `PageBridge.js`; XcodeGen makes the Xcode project from
  `ios/project.yml`; `ios/ci/simulator-test.sh` runs the tests in `ios/CaocaoDriverUITests` on a simulated iPhone
  (opening, the location question, sharing in front, out of sight and locked, the page being closed by the phone,
  location refused); `ios/ci/build.sh release` checks that the version for real iPhones builds.
  Screenshots, notes and the Xcode project are kept in the pre-release named `driver-app-ios-build`.

Neither test has a real driver login, so the database answers "not allowed" (401). That still proves the whole path
from GPS to database.

To open the iPhone project on a Mac: install XcodeGen (`brew install xcodegen`), run `xcodegen generate` in `ios/`,
and open `ios/CaocaoDriver.xcodeproj` in Xcode. Or take the ready-made project from the `driver-app-ios-build` pre-release.

## Publishing

**Android**

1. The unsigned file from the automatic build is signed with the company's own key, which is **not** stored in this
   repository. Whoever holds the key file signs with Android's `apksigner`.
2. The signed file is put on the `main` branch as `caocao-driver.apk`, which publishes it on the website.

Version 1.0 was built from commit `a3456fd` of this branch.
Signing certificate SHA-256: `2104eec9466dbcaf1046cb8493fad1637cb6c9034590c52c1bd7b361899ecb05`

**iPhone**

Not published yet. Drivers will get it through Apple's TestFlight. The app's fixed name at Apple (its bundle ID) is
`com.caocaocarteam.app`; it can never be changed once a build has been uploaded. In the Apple developer account that ID
needs Push Notifications and Time Sensitive Notifications ticked.

Adding or changing `testflight/run.txt` on this branch (only once the secrets below are set) makes GitHub build, sign and upload a version
(`.github/workflows/driver-app-testflight.yml`). It needs four repository secrets, set once by the owner under
Settings > Secrets and variables > Actions: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`
(an App Store Connect API key with the Admin role, which Apple needs for signing in the cloud).
No Apple certificate, key or password belongs in the files of this repository.
A TestFlight build stops working 90 days after its upload, so a new one has to go up before then.

## Alerts (Android, from version 1.2)

`WatchService.java` keeps watch while the app is out of sight. The page asks for it with `CaocaoNative.startWatch`:
for a driver who is online with no ride (rings like a call when a new request appears), and for a passenger with a
ride going (driver accepted, arrived, cancelled). `Alerts.java` holds the notifications. With the app on screen the
page makes the sounds itself and the service stays quiet. It needs location allowed (Android's rule for this kind of
background service) and notifications allowed for the app.

## Alerts (iPhone)

An iPhone puts an app to sleep once it is out of sight, so the iPhone app cannot keep watch as the Android one does.
Instead the company's server sends each alert through Apple. `PushAlerts.swift` holds the app's side. The page decides
when the iPhone asks the person (`CaocaoNative.pushAsk`), reads the phone's address (`CaocaoNative.pushState`) and saves
it on the server for whoever is logged in. New requests and calls ring with `ring.wav`, made for this app.
The website's and server's side is on the branch `iphone-alerts`, with the steps to put it live in `server/README.md`.
