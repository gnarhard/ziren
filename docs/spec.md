# Ziren spec

The original spec is the Claude Doc "Siren" (https://claude.ai/artifact/LvHNaEYJz8vB2QcDGB2bkx), with a copy in the owner's vault at `gnarhard/siren.md`. The app was called Siren there; it was renamed Ziren on 2026-12-18. This file records what was built and every place the build departs from that spec, with the reason. Where the two disagree, this file and `contract/` win.

## Built

- **Routines from the recording.** *Vocal Warmups v12* became 14 exercises and four routines: Quick (5 min), Aggressive (10 min), Full (20 min) and Tired voice (5 min). They sit in the pack "Grayson’s Warmups" and live in `contract/seed/library.json`, and every new singer starts with them. The catalog (`contract/seed/catalog.json`) has 12 templates and 5 instruments.
- **Player.**
  - Each step plays a spoken cue, a short gap, then the exercise laddered through the singer's range, repeated as set, then the step's rest.
  - It keeps playing in the background and shows on the lock screen with remote controls. Dictation, a call or another app's sound pauses it, and it plays on when that ends if it was playing before. If the singer had paused it, or the headphones came out, it stays paused until they press Play.
  - A routine played to its end shows "Routine complete" and a jar, thrown and painted with the figures just sung. It waits if the app is in the background, and stays until it is closed or another routine starts. Stopping part way, previews and a minimised player just close.
- **Editing.**
  - Routines are renamed in place, and their kind, pack and widget pin are set from a row of chips under the name. Steps are reordered and removed in edit mode without the list shifting.
  - The app doesn't set repeats: to do more of an exercise, extend its notes. Repeats and rests that Claude sets still play, and the step shows ×N.
  - Exercises can be made from templates, fitted to the singer's range, and given their own ladder, tempo, prelude and cue. The singer can record their own cue.
- **Pattern editor.** A pattern moves from key to key, so the editor names no fixed notes. The grid, notes and keyboard count from the starting note, 1, to its octave, 8; 9 and up go on past it and 5↓ is the 5 below. The keyboard always begins on 1.
- **Exercise parts.** An exercise is any mix of a pattern, one audio or video file, and text. The singer picks the file from Photos or Files; the phone converts it, stores it and syncs it through R2. The player plays the file's sound in the step's audio and shows a video muted, in step with it. Any exercise can carry text: it shows on the player above the pattern or video and can be read aloud. A text-only step waits until the singer taps Next. Where a pattern's frieze would stand, a video shows its first frame and a recording its waveform, in lists, the editor and the player. On a routine's frieze, its thumbnail and the jar at its end, a step with no pattern stands as an emblem on the low base: an eye for a video, a songbird for a recording, an inscribed stone for text. In exercise lists text shows its stone, and a file that isn't on the phone yet its emblem. A single held note has no rise or fall to draw, so it stands as a colonnade, unless the exercise's keys already make it climb. Claude can write text exercises but can't attach files.
- **Sounds.** Each sound plays from the bank the singer picked for it, else the built-in bank, else the synth. Banks download in the background from R2, are checked against the catalog's size and sha256, and stay out of backups. Removing one sends its sounds back to the built-in voice. Settings → Sounds → Credits shows every bank's license.
- **Settings.**
  - The singer's range: each end is nudged by semitones and played on the piano, or found by singing to the edge of the range while the app listens.
  - The cue voice: any English voice on the phone. Automatic picks a Siri voice if iOS offers one, then Premium, then Enhanced, then iOS's default.
- **Hands-free starts.**
  - `StartRoutineIntent` (an `AudioPlaybackIntent`) and `StopWarmupIntent`.
  - Siri phrases through `AppShortcutsProvider`.
  - Widgets in small, medium, large and two Lock Screen sizes, with interactive play buttons.
  - The `ziren://play/<id>` URL.
- **Discover.** One public list of every shared pack, newest first and the same for everyone: your own packs are in it unmarked. A pack opens to its routines and their exercises. Anyone can report a pack or block its singer; the owner gets an email with a link to take the pack down. It is for looking; saving a pack to your library is not built.
- **Sync.** Every device gets the same library. The singer signs in with Apple or an email link, and the app works fully while signed out. Settings → Delete account erases the singer from the server and keeps the routines on the phone.
- **Claude.** An MCP server with tools to read and write the library, a `build_warmup` prompt, and guardrails.

## Departures from the original spec

| Spec | Built | Why |
|---|---|---|
| Separate repos, server on the existing Fly/Laravel stack | One monorepo (`contract/`, `web/`, `ios/`). The Go server is a library (`web/ziren`) that the gnarhard server mounts on `ziren.gnarhard.com`, with its own SQLite file | The owner asked for Go and SQLite in one repo, hosted on the existing gnarhard server. The old `gnarhard/siren` repo (a 2020 Laravel scaffold) was replaced |
| Audio files on the server's disk | Recorded cues in the R2 bucket `ziren-audio`, through presigned URLs, addressed by SHA-256 | The owner asked for R2. The server never handles audio bytes |
| SwiftData | A JSON file in the App Group (`LibraryStore`) | The library is small (tens of records). The widget and intents read it without a model container, and sync is simpler to reason about |
| SoundFont instruments | SoundFont banks the singer downloads in Settings → Sounds and picks per sound (`contract/seed/SOUND_BANKS.md`). Each step renders through the bank on the device before it plays. Voices synthesized on the device play any sound with no bank on the phone, and the count-in clicks | Real instruments sound better to pitch to. The banks are 32 MB to 1.27 GB, too big to ship in the app. A built-in bank cut from MuseScore General is planned, but its piano alone is 100 MB, over the 40 MB limit, so the app ships without one for now |
| Push returns a new cursor | Push returns only `accepted` and `rejected`; the cursor comes from pulls | A cursor taken after your own push would skip other devices' changes made in between |
| OAuth sign-in with a password | OAuth 2.1 + PKCE + dynamic client registration. The sign-in page asks for a 6-character code made in the app | The singer has no password; signing in happens only on the phone |
| Grit not first: enforced everywhere | Claude's tools refuse it; the app warns | It's the singer's voice and their call |
| Apple nonce optional | Nonce required | Without it a captured identity token could be replayed |

## Not done yet

- The App Store release. `docs/release.md` has the checklist.
- Discover: saving a shared pack.
- CarPlay templates. Starting by voice works through the intent; there is no CarPlay UI.
