# The server functions

## Notifications, and alerts for the iPhone app

`push/` is the source of the Supabase edge function `push`. The version here can also send to the iPhone app, through Apple.
It is live since 22 December 2026, together with `db/iphone-alerts.sql`. It was put live in this order. Steps 4 and 5 go together: step 4 also takes an account's old phones off its
notifications when it logs in on a new one, and the website of step 5 then puts the new phone back in every case.

1. In the Apple developer account, make a key with Apple Push Notifications service (APNs) switched on.
2. In Supabase, under Edge Functions > Secrets, set `APNS_KEY_P8` (the whole .p8 file), `APNS_KEY_ID` and `APPLE_TEAM_ID`.
   No key belongs in this repository.
3. Deploy `push/index.ts` with `push/apple.ts` as the function `push`, with JWT checking off as now (the function checks the login itself).
4. Run `db/iphone-alerts.sql` as a migration.
5. Merge this branch into `main`, which publishes the website.
6. On an iPhone with the TestFlight app: log in, turn on notifications, and send a test notification.

Check `apple.ts` with `node --experimental-strip-types server/push/apple-test.ts`.

## Deleting an account in the app

`account/` is the source of the Supabase edge function `account`, which deletes the caller's own account. What is deleted,
what is kept and for how long is in `db/account-delete.sql`, and the privacy policy says the same in words: change them together.
**It is not live yet**, and neither are `db/account-delete.sql` and this branch's website.

To put it live, in this order. Each step is safe on its own: the website before step 3 works with steps 1 and 2 done.

1. Run `db/account-delete.sql` as a migration.
2. Deploy `account/index.ts` as the function `account`, with JWT checking off like the others (the function checks the login itself).
3. Merge this branch into `main`, which publishes the website. The iPhone and Android apps show the website, so they need no new version.
4. Make a new test account in the app and delete it there. Never test with a real person's account.

To switch back: put the old website back first (revert the merge, with a new id in `index.html` and `version.txt`), then run
`db/account-delete-rollback.sql`. The function can stay; it does nothing without the database part. A deleted account cannot be brought back.

Good to know:
- Names kept for money or safety are forgotten when their time is up, the next time an admin opens the admin page or anyone deletes an account.
- An online payment that arrives more than 30 minutes after it was started, for an account deleted meanwhile, stays in
  `payments` with the note "account deleted" and no name. It has to be paid back by hand if the person writes in.
- Someone who deletes their account and signs up again starts afresh: promo codes count from zero, and an unpaid
  cancellation fee is not carried over. A driver needs to send the photos and be approved again.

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

### APAD and account deletion live together (branch `apad-with-account-delete`)

Both database files were tested together on a copy of the live database structure, in both orders, with each switch-back.
Use this order. The website before step 5 works with steps 2 to 4 done.

1. Check that `main` is still what this branch was merged with, that the live database functions have not changed since
   22 December 2026, and that no ride is under way.
2. Run `db/account-delete.sql` as a migration.
3. Run `db/2026-12-22-apad.sql` as a migration.
4. Deploy `account/index.ts` as the function `account`, with JWT checking off like the others.
5. Merge the branch into `main`, which publishes the website. The phone apps need no new version.
6. Test with a new test account only: agree to the terms, send an identity photo, add an emergency contact, send a
   question, then delete the account. Leave the two strict rules off.

To switch back: put the old website back first (revert the merge, with a new id in `index.html` and `version.txt`), then run
`db/2026-12-22-apad-rollback.sql`, `db/account-delete-rollback.sql` or both, in any order. To take back only one of the two,
publish the website of the other branch and run only that rollback file.
