# The notification function, and alerts for the iPhone app

`push/` is the source of the Supabase edge function `push`. The version here can also send to the iPhone app, through Apple.
**It is not live yet**, and neither are `db/iphone-alerts.sql` and this branch's website.

To put it live, in this order. Steps 4 and 5 go together: step 4 also takes an account's old phones off its
notifications when it logs in on a new one, and the website of step 5 then puts the new phone back in every case.

1. In the Apple developer account, make a key with Apple Push Notifications service (APNs) switched on.
2. In Supabase, under Edge Functions > Secrets, set `APNS_KEY_P8` (the whole .p8 file), `APNS_KEY_ID` and `APPLE_TEAM_ID`.
   No key belongs in this repository.
3. Deploy `push/index.ts` with `push/apple.ts` as the function `push`, with JWT checking off as now (the function checks the login itself).
4. Run `db/iphone-alerts.sql` as a migration.
5. Merge this branch into `main`, which publishes the website.
6. On an iPhone with the TestFlight app: log in, turn on notifications, and send a test notification.

Check `apple.ts` with `node --experimental-strip-types server/push/apple-test.ts`.

## APAD licence features (branch apad-ready, not live)

Made on 22 December 2026 to match APAD's licence conditions for e-hailing apps, in force since 1 February 2024.

- Branch `apad-ready` starts from `main`. Branch `apad-with-account-delete` is the same work merged with `account-delete`,
  for when account deletion is live first or goes live together with this.
- To go live: 1. run `db/2026-12-22-apad.sql` on the database (safe to run twice; it changes nothing people see by itself);
  2. publish the branch on `main`. In that order: the website hides the new parts while the database does not know them.
- To switch back: publish the earlier `main` again with a new id in `index.html` and `version.txt`, then run
  `db/2026-12-22-apad-rollback.sql`. It puts the earlier functions back, switches the strict rules off and keeps what people
  sent (photos, papers, complaints). Safe to run twice, and `db/2026-12-22-apad.sql` can be run again later.
- Two rules start switched off, under Prices in the admin page: drivers need valid papers to go online, and passengers
  need an identity photo to book. Switch them on when the licence is granted.
