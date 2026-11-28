# Caocao Car Team: Android driver app

This branch holds the small Android app for drivers. It opens the same web link as everyone else
(https://pikapoketcgmy-lgtm.github.io/caocao.car.team/) and, during a ride, keeps sharing the
driver's position while the phone is locked or another app is in front.

The website itself lives on the `main` branch. Drivers install the app from
https://pikapoketcgmy-lgtm.github.io/caocao.car.team/caocao-driver.apk

## How it fits together

- `MainActivity` shows the website in a web view and gives the page a helper called `CaocaoNative`.
- When a driver's ride starts, the page calls `CaocaoNative.startRide(...)` with the ride and the driver's login.
- `ShareService` then reads GPS and saves the position to the database, moving or standing, screen on or off.
  It stops when the page says so, when the ride is over, or after 20 minutes of failures.
- The app uses nothing but Android itself: no extra libraries.

## Building and publishing

1. Every push to this branch makes GitHub build the app and try it on an emulator
   (`.github/workflows/driver-app.yml`, `ci/emulator-test.sh`). The unsigned result is kept in the
   pre-release named `driver-app-build`.
2. The unsigned file is then signed with the company's own key, which is **not** stored in this
   repository. Whoever holds the key file signs with Android's `apksigner`.
3. The signed file is put on the `main` branch as `caocao-driver.apk`, which publishes it on the website.

Version 1.0 was built from commit `a3456fd` of this branch.
Signing certificate SHA-256: `2104eec9466dbcaf1046cb8493fad1637cb6c9034590c52c1bd7b361899ecb05`
