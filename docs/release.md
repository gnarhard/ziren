# Ziren 1.0: App Store release

## Before submitting

Done:

- [x] Delete the account in the app (Settings → Delete account).
- [x] Privacy manifest, microphone text, export compliance flag.
- [x] Privacy and support pages, written but not deployed.
- [x] Discover lists the packs singers share.
- [x] Discover has what App Review guideline 1.2 asks for: a word filter, Report pack, Block singer, and a contact on `/support`.
- [x] Four 6.9-inch screenshots in `ios/AppStore/screenshots`.

To do, in this order:

- [ ] Set two Fly secrets and pass them in the gnarhard server: `SUPPORT_EMAIL` as `ziren.Options.SupportEmail` (the address is picked; don't commit it, this repo is public) and `MODERATION_KEY` as `ziren.Options.ModerationKey` (20 random characters or more).
- [ ] Revoke the Apple token when an account is deleted. Apple asks this of apps with Sign in with Apple. It needs a Sign in with Apple key from the developer account.
- [ ] Deploy the server. Until then, account deletion, Discover, `/privacy` and `/support` don't work in production.
- [ ] Upload a build (`make ios-release`) and try it on a phone, signed out and signed in.
- [ ] Fill in App Store Connect: listing, privacy answers, age rating, review notes.

## Moderating Discover

Open `https://ziren.gnarhard.com/moderation` and type the moderation key as the password. It lists reported packs, with buttons to keep one, take it down, or take down everything by its singer. Nothing tells you about a new report yet: the server only logs `a shared pack was reported`. Look every day, since Apple expects an answer within 24 hours.

## Listing (draft)

- **Name:** Ziren
- **Subtitle:** Hands-free vocal warm-ups
- **Category:** Music
- **Keywords:** vocal,warm up,singing,singer,voice,scales,lip trill,exercises,range,choir,practice,piano
- **Privacy URL:** `https://ziren.gnarhard.com/privacy`
- **Support URL:** `https://ziren.gnarhard.com/support`

**Description**

> Tap once and warm up. Ziren plays your vocal warm-up from start to finish: it says what to sing, plays the piano and moves up and down your range, so your hands stay on the wheel, the mic stand or your coffee.
>
> Start with four routines, from 5 to 20 minutes, one of them for a tired voice. Then make them yours. Set your range, build your own exercises, add a recording or video, and record your own cues.
>
> Start from a widget, Siri or the Lock Screen. Once a routine is on your phone, it plays with no signal.
>
> Signing in is optional. It backs up your warm-ups, keeps your devices in step and lets Claude build routines for you.

## Privacy answers

Match `ios/Ziren/Resources/PrivacyInfo.xcprivacy`: user ID, name, audio, photos or videos, and other user content. All are linked to the singer and used only to run the app. No tracking.

## Review notes (draft)

> Ziren works fully without an account. To hear it, open Routines and tap Play. Sign in with Apple is in Settings and only adds sync. Delete account is in the same place. The microphone is used only to record a cue and to find your vocal range. Discover shows packs that singers share. Each has Report pack and Block singer at the bottom, and we review reports within 24 hours.
