# Ziren spec

The original spec is the Claude Doc "Siren" (https://claude.ai/artifact/LvHNaEYJz8vB2QcDGB2bkx), with a copy in the owner's vault at `gnarhard/siren.md`. The app was called Siren there; it was renamed Ziren on 2026-12-18. This file records what was built and every place the build departs from that spec, with the reason. Where the two disagree, this file and `contract/` win.

## Built

- **Routines from the recording.** *Vocal Warmups v12* became 14 exercises and three routines: Quick (5 min), Giggable (10 min) and Full (20 min). They live in `contract/seed/library.json`, and every new singer starts with them. The catalog (`contract/seed/catalog.json`) has 12 templates and 5 instruments.
- **Player.**
  - Each step plays a spoken cue, a short gap, then the exercise laddered through the singer's range, repeated as set, then the step's rest.
  - It keeps playing in the background, survives interruptions and route changes, and shows on the lock screen with remote controls.
- **Editing.**
  - Routines are renamed in place, and their kind, project and widget pin are set from a row of chips under the name. Steps are reordered and removed in edit mode without the list shifting.
  - The app doesn't set repeats: to do more of an exercise, extend its notes. Repeats and rests that Claude sets still play, and the step shows ×N.
  - Exercises can be made from templates, fitted to the singer's range, and given their own ladder, tempo, prelude and cue. The singer can record their own cue.
- **Settings.**
  - The singer's range: each end is nudged by semitones and played on the piano, or found by singing to the edge of the range while the app listens.
  - The cue voice: any English voice on the phone. Automatic picks a Siri voice if iOS offers one, then Premium, then Enhanced, then iOS's default.
- **Hands-free starts.**
  - `StartRoutineIntent` (an `AudioPlaybackIntent`) and `StopWarmupIntent`.
  - Siri phrases through `AppShortcutsProvider`.
  - Widgets in small, medium, large and two Lock Screen sizes, with interactive play buttons.
  - The `ziren://play/<id>` URL.
- **Sync.** Every device gets the same library. The singer signs in with Apple, and the app works fully while signed out.
- **Claude.** An MCP server with tools to read and write the library, a `build_warmup` prompt, and guardrails.

## Departures from the original spec

| Spec | Built | Why |
|---|---|---|
| Separate repos, server on the existing Fly/Laravel stack | One monorepo (`contract/`, `web/`, `ios-app/`). The Go server is a library (`web/ziren`) that the gnarhard server mounts on `ziren.gnarhard.com`, with its own SQLite file | The owner asked for Go and SQLite in one repo, hosted on the existing gnarhard server. The old `gnarhard/siren` repo (a 2020 Laravel scaffold) was replaced |
| Audio files on the server's disk | Recorded cues in the R2 bucket `ziren-audio`, through presigned URLs, addressed by SHA-256 | The owner asked for R2. The server never handles audio bytes |
| SwiftData | A JSON file in the App Group (`LibraryStore`) | The library is small (tens of records). The widget and intents read it without a model container, and sync is simpler to reason about |
| SoundFont instruments | Voices synthesized on the device (piano, electric piano, soft synth, organ, guitar, click) | No large asset to bundle or license. Each step renders before it plays, so play time needs no network or disk |
| Push returns a new cursor | Push returns only `accepted` and `rejected`; the cursor comes from pulls | A cursor taken after your own push would skip other devices' changes made in between |
| OAuth sign-in with a password | OAuth 2.1 + PKCE + dynamic client registration. The sign-in page asks for a 6-character code made in the app | The singer has no password; Sign in with Apple happens only on the phone |
| Grit not first: enforced everywhere | Claude's tools refuse it; the app warns | It's the singer's voice and their call |
| Apple nonce optional | Nonce required | Without it a captured identity token could be replayed |

## Not done yet

- Apple: registering the bundle IDs and the App Group, and a signed device build. Only simulator builds have run.
- CarPlay templates. Starting by voice works through the intent; there is no CarPlay UI.
- Account deletion in the app (the App Store requires it before release).
