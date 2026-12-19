# Exercises made of audio, video and text

Approved 2026-12-19.

## Why

Not every warm-up is a pitch ladder on a piano. Breathing, jaw and tongue work, straw phonation and a coach's sing-along track don't fit a note pattern. An exercise should be able to carry a recording, a video that shows how, or written instructions, alone or together with a pattern.

## What the singer gets

An exercise has three optional parts and needs at least one:

- **Pattern.** Today's piano ladder, unchanged. It can now be switched off.
- **Media.** One audio or one video file, picked from Photos or Files. It's stored on the phone and synced through R2.
- **Instructions.** Text up to 1000 characters, shown large in the player. A switch, off by default, reads it aloud after the cue.

## How a step plays

1. The cue, recorded or spoken, as today.
2. The instructions, read aloud when that switch is on.
3. The body, played `repeat_count` times with 0.6 s between passes. The body is the media (if any) followed by the pattern (if any).
4. The step's rest, as today.

- **Audio** is decoded into the step's buffer like the cue, so it plays with the screen off and in the car.
- **Video:** its sound track goes into the buffer the same way, and the picture plays muted in the player, in the frieze's place, kept in step with the audio clock. With the screen locked, the sound plays on and the picture picks up again when the singer looks. *(My call. The approved design paused at a video step while the screen was locked. Letting the sound play on keeps routines hands-free and is simpler to build.)*
- **Text-only exercise** (instructions, no pattern, no media): after its cue and any read-aloud text, the player holds on the step until the singer taps Next, or uses the next-track button on the lock screen, AirPods or car. It never moves on by itself. A step with instructions plus a pattern or media shows the text and carries on as normal. *(Owner, 2026-12-19: "text instructions don't auto-continue". Applying it only to text-only steps is my call.)*
- **Media not on the phone yet:** the step plays without it and the player shows "This video isn't on this phone yet." Nothing is fetched at play time. Media downloads in the background after each sync, like recorded cues.

## Wire (contract first)

`/api/v1` changes in place (allowed until the App Store release).

On the exercise record:

- `pattern` becomes optional: absent or null means no pattern. `instrument_id` stays required, so switching a pattern back on has a sound to use.
- `media`: optional object, null when absent:
  - `sha256`
  - `kind`: `audio` or `video`
  - `content_type`: `audio/mp4` or `video/mp4`
  - `size_bytes`
  - `duration_ms`
  - `name` (the original file name, up to 120 characters, for display)
- `instructions`: optional object, null when absent: `{text (1–1000), read_aloud (bool, default false)}`.
- Rule: at least one of `pattern`, `media`, `instructions`. The server refuses a push that breaks it (`invalid`).

Blobs (`POST /api/v1/blobs`):

- Also accepts `video/mp4`.
- Size limits: audio stays at 5 MB for cues, but up to 25 MB is allowed for exercise audio; video up to 200 MB. To keep one rule, the limit goes by content type: `audio/*` 25 MB, `video/mp4` 200 MB.
- The R2 key ends in `.m4a` for audio and `.mp4` for video. `GET` looks up the stored content type to build the key, so existing cue keys don't change.

Imports are normalised on the phone before upload:

- Audio goes to AAC `.m4a` (`AVAssetExportPresetAppleM4A`).
- Video goes to H.264 `.mp4` at 960×540 at most (`AVAssetExportPreset960x540`).
- The app refuses a result over the limit with "That video is too long. Pick one under about N minutes."

The duration estimate in `contract/README.md` becomes:

- step = cue + read-aloud + (media + pattern) × repeats + rest
- read-aloud uses the cue's word formula
- media is `duration_ms`
- a text-only step counts only its cue and read-aloud

Fixtures:

- A sync fixture pushes a media exercise, a text-only exercise and an invalid one with no parts.
- The schema validates seed and fixtures, as today.

## Server (`web/`)

- `Exercise.Pattern` becomes `*Pattern`.
- New `Media` and `Instructions` types, with validation for the at-least-one rule, the limits and the sha shape.
- Every use of `e.Pattern` (MIDI export, range check, MCP views, estimate) handles nil.
- The MIDI export answers 404 `no_pattern` for an exercise with no pattern.
- The blob endpoint handles the type and size rules above.
- **MCP:**
  - `create_exercise` and `update_exercise` take `instructions` (with `read_aloud`) and `pattern_off: true`.
  - They refuse to set `media`, saying "Claude can't attach audio or video. Add it in the app."
  - An update keeps any media already there.
  - `list_exercises` and `get_routine` show which parts each exercise has.
  - The grit-first rule is unchanged.

## App (`ios/`)

- **Records:** `Exercise.pattern: Pattern?`, plus `Media` and `Instructions`. Everything that reads `pattern` (frieze, rows, estimate, range warning, player) handles nil. A row's meta line shows the parts, for example "Video · 1:20" or "Text".
- **Storage:** `MediaStore` keeps files at `media/<sha256>.<m4a|mp4>` in Application Support, out of backups. It imports through `PhotosPicker` and `.fileImporter`, transcodes, hashes and saves. Sync uploads media before the exercises that point at it and downloads missing media after a pull, the same way it handles cue recordings today.
- **Player:**
  - `render` lays out cue, read-aloud, body × repeats and rest. `StepTiming` gains `mediaStart` and `mediaSeconds`.
  - A step whose exercise is text-only is a *hold* step. Once its audio ends, the player sets `isHolding`, schedules nothing after it, and shows a large "Next" button. `next()` (button or remote command) moves on.
  - Now Playing shows "Tap next when you're done".
  - The player view shows the video with `AVPlayerLayer` while the playhead is inside the media span, and shows the instructions text in place of the frieze when there is no pattern.
- **Editor:**
  - The part picker becomes Pattern · Media · Text · Sound · Cue. Keys folds into Pattern, along with an on/off switch for the pattern.
  - Media has pick, replace and remove, plus a preview.
  - Text is a multi-line field. This is a second exception to the one-line rule, with a Done key above the keyboard like the routine description. It also has the read-aloud switch.
  - Saving with all three parts off isn't possible: the last part's switch is disabled, with a note.
- **New exercise:** "Blank" stays. Two choices join the templates: "Video or audio" and "Text".
- Debug launch flags for the new parts follow the existing `-ZirenExercisePart` pattern.

## Non-goals

- Recording audio or video in the app.
- Links to YouTube or other sites.
- Trimming or editing media.
- More than one media file per exercise.
- Storage quotas.
- Screenshots (owner, 2026-12-19).

## Anti-goals

- Anything fetched from the network at play time.
- Extra taps to start a routine.
- Claude making or attaching media.

## Approaches considered

1. **Optional parts on one exercise record** (chosen). One sync unit, as today. It fits "and/or" and needs no new record types.
2. **A separate `media_exercise` record type.** Clean separation, but it can't mix a pattern with a video, and it doubles the sync, MCP and editor surface.
3. **Media as a link.** Cheapest, but breaks "plays with no signal". Rejected.

Sources: picking from Photos and Files (owner's choice), not recording in the app.

## Left to the builder

- Exact layout of the media and text parts within `Theme`.
- The video's corner radius and its placement next to `NowCard`.
- Transcode progress UI.
- Wording of error figures, following the plain-sentence rule.
