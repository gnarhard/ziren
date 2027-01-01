# Ziren 1.0: App Store release

## Before submitting

Done:

- [x] Delete the account in the app (Settings → Delete account).
- [x] Privacy manifest, microphone text, export compliance flag.
- [x] Privacy and support pages, live with the support email.
- [x] The server is deployed: account deletion, Discover, and emails about reported packs.
- [x] Discover lists the packs singers share.
- [x] Discover has what App Review guideline 1.2 asks for: a word filter, Report pack, Block singer, and a contact on `/support`.
- [x] Build 15 is on TestFlight and attached to version 1.0.
- [x] Deleting an account also ends its link with Apple. Anyone signed in from a build before 15 has to sign out and in once.
- [x] App Store Connect is filled in: listing, framed screenshots (6.9, 6.5 and 6.3 inch), privacy answers, age rating, content rights, review contact, and notes. Free, in every country except mainland China, which wants two extra filings. Not offered on Mac or Vision Pro. The privacy answers are published.

To do, in this order:

Apple reviewed build 15 and asked for more information (guideline 2.1). The answers are in `ios/fastlane/metadata/review_information/notes.txt`.

- [x] Upload build 16, with the fixes for silence after the background and the playhead's dot.
- [x] Upload build 17, with signing in by email. The server has to be deployed first: iPhones read which links open the app from it when they install the build.
- [x] Upload build 18, with the painted jar at the end of a routine.
- [x] Upload build 19, with emblems on a routine's frieze for steps with no notes.
- [x] Upload build 20, with the emblems painted on the jar.
- [x] Upload build 21, with the emblems in thumbnails and a held note that isn't flat.
- [x] Upload build 22, which stays paused after dictation or a call if the singer had paused.
- [ ] Attach build 22 to version 1.0 in App Store Connect.
- [ ] Put the demo account in App Store Connect, under Sign-In Information: the address and code set as `ZIREN_REVIEW_EMAIL` and `ZIREN_REVIEW_CODE` on the server. They stay out of this public repo.
- [ ] Add Email Address to the privacy answers and publish them.
- [ ] Try it from TestFlight on a phone, signed out and signed in. Sign in by email, and check that the link opens the app. Start a routine, play something in another app, come back, and tap Play. Dictate in another app twice: while a routine plays, which should play on afterwards, and while it is paused, which should stay paused.
- [ ] Record the screen on that phone, starting with the app's launch: play a routine, sign in, share a pack, report a pack, block a singer, and delete the account last.
- [ ] Send the review notes to App Store Connect, reply to Apple with the same text and the recording, and resubmit.
- [ ] Once Apple approves it: set `appStoreURL` in `web/internal/server/home.go`, deploy, and add `https://ziren.gnarhard.com/sitemap.xml` to Google Search Console and Bing Webmaster Tools.

## Moderating Discover

When packs are reported, the server emails the owner what each one says and a private link to keep it, take it down, or take down everything by its singer. The same link undoes it. Emails go out at most every 15 minutes, and about the same pack at most once a day. Apple expects an answer within 24 hours. Don't forward these emails: whoever has a link can use it.

## Listing

The text is in `ios/fastlane/metadata`, the screenshots in `ios/fastlane/screenshots`. The screenshots are rendered from the App Store canvas; the raw captures are in `ios/AppStore/screenshots`. To send both to App Store Connect, without submitting:

```
cd ios
set -a; . ./.release-env; set +a
PATH="/opt/homebrew/opt/ruby/bin:$PATH" bundle exec fastlane ios listing
```

`.release-env` needs the team's API key: `APP_STORE_CONNECT_API_KEY_KEY_ID`, `_ISSUER_ID`, and `_KEY_FILEPATH`. The review contact is set in App Store Connect and kept out of this public repo.

## Privacy answers

Match `ios/Ziren/Resources/PrivacyInfo.xcprivacy`: user ID, name, email address, audio, photos or videos, and other user content. All are linked to the singer and used only to run the app. No tracking.

## Age rating

User-generated content: yes, because of Discover. Everything else: no or none. Social media is no because Discover has no likes, comments, follows, or shares. Change it if that changes.
