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
