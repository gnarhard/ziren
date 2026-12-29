# Sign in with an email link

Approved by the owner on 2026-12-29, with the lines marked *(my call)*.

## Why

Sign in with Apple is the only way to have an account. Singers who don't want to use it can't sync, share or connect Claude. It also makes a second account awkward to get, such as the one App Review's video needs.

## What the singer gets

In Settings, under the Apple button, is **Continue with email**.

1. They type their address and tap Send. The row changes to "Check your email", with a field for the code, Send again (after 30 seconds) and Use another email.
2. The email has a **Sign in to Ziren** button, and a 6-digit code under it.
3. Tapping the button on that phone opens Ziren, signed in. Typing the code does the same. Mail's codes also show up above the iPhone keyboard.

A new address makes an account with the starter routines. A known one signs in. The app and the server say the same thing either way, so nobody can use it to find out who has an account.

When signed in, Settings shows which account it is: the address, or "Signed in with Apple". Sync, sharing, Claude and Delete account work the same for both.

If the link opens in a browser instead (a laptop, or a mail app with its own browser), the page shows the code to type and an **Open Ziren** button.

## Approaches

- **Link plus backup code (chosen).** One tap on the phone. The link only carries the code into the app, so there is one sign-in system. It needs Associated Domains and a page on our site.
- **Code only.** Less to build, but everyone types six digits.
- **Password.** Familiar, and easy to hand to a reviewer. It also needs password storage, resets, and a check that the address is real, which is this same email anyway.

## Goals and limits

- Not in this change: passwords, joining an Apple account to an email account, changing an account's address, signing in on the web.
- Apple and email accounts stay separate, even with the same address. The server never matches on the email Apple may have given.
- It must not be able to use up the mail that carries pack reports and backup failures.

## Rules

- A code lasts 10 minutes and works once. Five wrong tries end it. *(five: my call)* After Send again only the newest email works, because the app keeps only the newest secret. The server doesn't end the earlier one, or a stranger could cancel someone's sign-in by typing their address.
- The app gets a secret back when it asks for an email, and has to send it with the code. So a link or code only works on the phone that asked, and a forwarded or stolen email is no use elsewhere. The app keeps the secret in the Keychain, so the link still works if iOS closed the app meanwhile.
- Loading the page uses nothing up; only the app's own request does. Mail scanners that open links do no harm.
- The code sits after `#` in the link, which browsers don't send. It never reaches the server's log.
- Sending limits *(my call)*: 10 emails a day to one inbox, at most 5 of them asked for from one internet address, 20 an hour and 40 a day from one internet address, 80 a day in total. Resend's free plan stops at 100 a day for the whole gnarhard account, and drops the rest. Past 80, the app says to try tomorrow or use Apple, and the owner gets one alert that day. On a paid Resend plan, raise the total.
- Guesses: with those limits, someone attacking one address gets at most 50 guesses a day at a million codes.

## A different account on the same phone

The app already swaps the phone's library for the account's when a different singer signs in. Edits that never synced are lost without a word. With two kinds of accounts this will happen a lot more, so the app now asks first, in the row *(my call)*:

> This is a different account. Its routines will replace the ones on this phone. What you synced stays in your other account. Changes you never synced, and anything from an account you deleted, will be gone.

Use this account goes on; Cancel signs out again and changes nothing. A sync that is still running for the first account stops as soon as another one signs in.

## Wire (contract first)

- `POST /api/v1/auth/email` with `{email}` answers `{request, expires_in}`. Errors: `bad_email` 400, `too_many` 429, `email_unavailable` 503 (no mailer, or the mail didn't go).
- `POST /api/v1/auth/email/verify` with `{request, code}` answers the same tokens as the Apple sign-in. Errors: `bad_code` 401 (wrong, tries left), `code_expired` 401 (old, used, or out of tries).
- `GET /api/v1/me` gains `email`: the sign-in address, or null for an Apple account.
- The link is `https://ziren.gnarhard.com/signin#<code>`. The page's button opens `ziren://signin/<code>`.
- `GET /.well-known/apple-app-site-association` lets the app claim `/signin` and nothing else.

## Server

- `users` gains `sign_in_email`, unique, lower case, by migration. The existing `email` column (from Apple) is untouched.
- A table of email requests: hash of the secret, hash of the code, address, tries, times. Rows are erased within two days; the limits are counted from them, so they survive a restart.
- `ziren.Options` gains `Mail func(ctx, to, subject, text, html string) error`, `ReviewEmail` and `ReviewCode`.
- With dev sign-in on and no mailer, the email is printed to the console.

**The reviewer's account.** For `ReviewEmail` no mail is sent and the code is `ReviewCode`. Everything else is a normal account, limits included. Both are Fly secrets. This repo is public, so neither goes in it or in the review notes file: they go in App Store Connect's own demo account fields.

**gnarhard repo.** Its mailer learns to send an HTML part beside the plain text, for the button. Ziren's mail goes out as "Ziren" from the existing `contact@gnarhard.com`. Click tracking in Resend must stay off (the default): it rewrites links, and the app would no longer open.

## Privacy

Changed in the same commit: `/privacy` (the address we keep, and that Resend delivers the mail; an address typed but never confirmed is erased within two days), and `PrivacyInfo.xcprivacy` (Email Address, linked, app functionality). The App Store privacy answers need the same line; only the owner can change those.

## Tests

- **Server:** new and returning address, wrong code, five tries, expired, used twice, another phone's secret, each limit, the reviewer's account, deleting and signing in again, Apple and email accounts with one address staying apart, the migration, and the page never using a code up.
- **App:** reading both kinds of link, a link with no request waiting, a request surviving a restart, and the different-account question, both answers.
- **By hand:** the simulator for every screen state. The link that opens the app directly can only be checked on a real iPhone, from TestFlight, after the server is live.

## Order of release

1. Merge here, then update the gnarhard repo and set the two secrets. Merging there deploys.
2. Check the link file is live. iPhones fetch it when the app is installed, so it has to be there before anyone installs build 17.
3. Turn on Associated Domains for `com.gnarhard.ziren`, then upload build 17, which also has the routine wording.
4. Test on the phone, record App Review's video, update the review notes and privacy answers, and resubmit.
