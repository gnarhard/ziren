# Audio, Video and Text Exercises Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An exercise can be any mix of a pattern, one audio or video file, and text instructions, and plays that way on the phone, syncs, and can be written (text only) by Claude.

**Architecture:** The exercise record gets an optional `pattern`, an optional `media` and an optional `instructions`, with at least one required. The player renders each step to one audio buffer as today, now with read-aloud text and the media's sound in it. A video's picture plays muted and is kept in step with that buffer. A text-only step holds after its audio until the singer taps Next. Media files are normalised on the phone and synced through the existing R2 blob endpoint.

**Tech Stack:** Go 1.x stdlib + MCP SDK + modernc SQLite (`web/`), SwiftUI / AVFoundation / PhotosUI on iOS 26 with Swift 6 (`ios/`), JSON Schema 2020-12 (`contract/`).

**Spec:** `docs/superpowers/specs/2026-12-19-exercise-media-design.md`

## Global Constraints

- The contract changes first. Schema, Go types and Swift types change **in one commit** (root and `web/CLAUDE.md`).
- `/api/v1` changes in place; no `/api/v2`.
- Nothing at play time comes from the network. Media missing on the phone is skipped, never fetched.
- Claude can't attach media. MCP refuses `media` with: `Claude can't attach audio or video. Add it in the app.`
- Limits:
  - `instructions.text`: 1–1000 characters.
  - `media.name`: at most 120 characters.
  - Audio blobs: 25 MB (`audio/*`).
  - Video blobs: 200 MB (`video/mp4`).
  - `media.duration_ms`: 1 to 1 800 000.
- Media content types on the wire: `audio/mp4` (kind `audio`) and `video/mp4` (kind `video`). R2 keys: `users/<user>/blobs/<sha>.m4a` for audio types, `.mp4` for video.
- Phone files: `media/<sha256>.m4a|mp4` in Application Support, excluded from backup.
- Transcode presets: `AVAssetExportPresetAppleM4A` for audio, `AVAssetExportPreset960x540` with `.mp4` for video.
- Step layout:
  1. Cue.
  2. 0.4 s.
  3. Read-aloud (if on), then 0.4 s.
  4. Body × repeats, with 0.6 s between passes. The body is the media, then the pattern; if there is both, 0.6 s between them.
  5. The rest, then 0.6 s.
- Estimate: step = cue + read-aloud + (media + pattern) × repeats + rest. Read-aloud uses the cue word formula `0.6 + 0.35 × words`. A text-only step is cue + read-aloud + rest.
- UI follows `ios/CLAUDE.md` "Look": `Theme` parts only, no `.alert`, and the instructions field is the second allowed multi-line field (Done key above the keyboard).
- Copy, exact:
  - `This video isn't on this phone yet.` / `This recording isn't on this phone yet.`
  - `Tap next when you're done.`
  - `That file is too big. Pick one under 200 MB.` (video) / `… under 25 MB.` (audio)
- `go vet ./... && go test ./...` and `make ios-test` pass at the end of every task. No screenshots (owner).

## Review Focus

1. **A text-only step is the last step.** The player holds and doesn't close; Next then ends the routine. *(Task 5 test `holdOnLastStepWaitsForNext`.)*
2. **Media is set but the file isn't on the phone.** The step renders without it and the timing has no media span, so the player shows the "isn't on this phone yet" note instead of crashing or stalling. *(Task 5 test `missingMediaIsSkipped`.)*
3. **A video with no sound track.** The buffer gets silence for `duration_ms`, so the picture still has time to play. *(Task 4 test `silentVideoGivesSilenceOfItsLength`.)*
4. **A step has tempo or ladder overrides and its exercise has no pattern.** The overrides are ignored, with no crash on either side. The estimate still works. *(Task 1 tests `TestStepSecondsWithoutPattern` and `estimateWithoutPattern`.)*
5. **Claude updates an exercise that has media.** The media survives, and `pattern_off` on an exercise with no media and no instructions is refused. *(Task 3 tests.)*

---

### Task 1: The wire change (contract, Go types, Swift types)

One commit across `contract/`, `web/` and `ios/`.

**Files:**
- Modify: `contract/README.md` (Records table, new "Media and instructions" section, Duration estimate, Audio)
- Modify: `contract/schema/records.schema.json`
- Modify: `contract/openapi.yaml` (blobs: content types and size)
- Create: `contract/fixtures/sync/05_exercise_parts.json`
- Modify: `web/internal/contract/records.go`, `validate.go`, `expand.go`
- Modify: every `e.Pattern` user in `web/` (`internal/mcpserver/tools.go`, `internal/api/api.go` MIDI export) so it compiles. Full MCP behaviour is Task 3.
- Modify: `ios/Shared/Records.swift`, `ios/Shared/Expansion.swift` (`Estimate`)
- Modify: every `exercise.pattern` / `e.pattern` user in `ios/` so it compiles and treats nil as "no pattern" (FriezeView, ExerciseViews, PlayerView, Player, PatternEditor, RoutineView). Full UI is Tasks 5–7. Where a view needs a pattern and there is none, show nothing in its place.
- Test: `web/internal/contract/contract_test.go`, `ios/ZirenTests/ContractTests.swift`

**Interfaces:**
- Produces (Go):
  - `type Media struct{ SHA256 string "sha256"; Kind string "kind"; ContentType string "content_type"; SizeBytes int64 "size_bytes"; DurationMS int "duration_ms"; Name *string "name,omitempty" }`
  - `type Instructions struct{ Text string "text"; ReadAloud bool "read_aloud" }`
  - `Exercise.Pattern *Pattern "pattern,omitempty"`, `Exercise.Media *Media "media,omitempty"`, `Exercise.Instructions *Instructions "instructions,omitempty"`
  - `func (e Exercise) TextOnly() bool` (instructions, no pattern, no media)
  - `const MaxAudioBytes = 25 << 20`, `const MaxVideoBytes = 200 << 20`
  - `func MediaLimit(contentType string) (int64, bool)`: the size limit for an allowed content type
- Produces (Swift):
  - `nonisolated struct Media: Codable, Equatable, Hashable, Sendable { sha256, kind, contentType, sizeBytes: Int64, durationMS: Int, name: String? }` with snake_case keys
  - `nonisolated struct Instructions: Codable, Equatable, Hashable, Sendable { text: String; readAloud: Bool }`. Decode `read_aloud` as false when absent.
  - `Exercise.pattern: Pattern?`, `Exercise.media: Media?`, `Exercise.instructions: Instructions?`, `var isTextOnly: Bool`
  - `Estimate.readAloudSeconds(_ i: Instructions?) -> Double`
  - `Estimate.stepSeconds` keeps its signature and returns non-nil for exercises without a pattern

- [ ] **Step 1: Update the contract docs and schema.**
  - In `records.schema.json`:
    - `exercise.required` becomes `["name","category","instrument_id","cue"]`.
    - `pattern` becomes `oneOf [pattern, null]`.
    - Add `$defs.media` and `$defs.instructions` with the Global Constraints limits. `kind` enum is `audio`/`video`, and `content_type` enum is `audio/mp4`/`video/mp4`.
    - Add `"anyOf": [{"required":["pattern"], "properties":{"pattern":{"type":"object"}}}, {"required":["media"], …}, {"required":["instructions"], …}]` so a part present as null doesn't count.
  - In `openapi.yaml` blobs: `size.maximum: 209715200`, and add `video/mp4` to the `content_type` enum.
  - In the README, write the step layout and estimate rules exactly as in Global Constraints, plus the hold rule for text-only steps.

- [ ] **Step 2: Write the fixture `05_exercise_parts.json`.** Same shape as `01_last_write_wins.json`.
  - Step 1 pushes three exercises and expects `accepted: 3`:
    - video-only: `pattern: null`, `media {kind: video, content_type: video/mp4, size_bytes: 1048576, duration_ms: 42000, name: "Jaw release.mov"}`
    - text-only: `instructions {text: "Massage your jaw in small circles.", read_aloud: true}`
    - pattern plus audio
  - Step 2 pushes an exercise with `pattern: null` and no media or instructions. It expects `rejected: [{type: exercise, reason: invalid}]`.
  - Step 3 pushes an exercise with `instructions.text` of 1001 characters, and media of kind `audio` with `content_type: video/mp4`. Both are expected `invalid`.
  - Write it by hand; don't generate it.

- [ ] **Step 3: Write the failing Go tests** in `contract_test.go`:
  - `TestExerciseNeedsAPart`: `Validate()` errors with `"an exercise needs a pattern, media or instructions"` when all three are nil, and returns nil for each one alone.
  - `TestMediaValidation`: kind/content_type mismatch, a 25 MB + 1 audio, a 200 MB + 1 video, `duration_ms: 0` and a bad sha each error.
  - `TestStepSecondsWithoutPattern`: a text-only exercise with cue "Jaw." (1 word) and read-aloud text of 4 words, `Step{RestSeconds: 5, TempoBPM: ptr(90)}`, gives `0.95 + 2.0 + 5 = 7.95`. Video `duration_ms: 42000`, repeats 2, cue "Watch." gives `0.95 + 84 = 84.95`.

  `store_test.go` already runs every sync fixture, so fixture 05 is covered there.

- [ ] **Step 4: Run them and confirm they fail.** `go test ./web/internal/contract/ ./web/internal/store/` gives compile errors or FAIL on the new tests.

- [ ] **Step 5: Implement the Go types, validation and `StepSeconds`.**
  - `Exercise.Validate` validates the pattern only when it's non-nil.
  - `StepSeconds` skips expansion when `Pattern == nil`.
  - Then fix every compile error in `web/`:
    - MIDI export answers 404 `no_pattern` / `"This exercise has no pattern to export."` when there's no pattern.
    - `view()` and `checkExercise` skip pattern fields and the range check when the pattern is nil.
    - `apply()` allocates `e.Pattern` when it's nil and pattern fields are given.

- [ ] **Step 6: Run `go vet ./... && go test ./...`.** PASS.

- [ ] **Step 7: Write the failing Swift tests** in `ContractTests.swift`:
  - `exercisePartsDecode`: fixture 05's exercises decode. Video has `media?.kind == "video"` and `pattern == nil`; text-only has `isTextOnly == true` and `instructions?.readAloud == true`.
  - `exercisePartsRoundTrip`: encode then decode gives an equal value, and an exercise with no pattern encodes no `"pattern"` key or `null`.
  - `estimateWithoutPattern`: the same two numbers as the Go test.

  `fixturesDecode` already loops over every sync fixture.

- [ ] **Step 8: Implement the Swift records and `Estimate`.**
  - Swift has no validator, so the editor guard in Task 7 enforces the at-least-one rule.
  - Fix every compile error in `ios/` by treating a nil pattern as "nothing to draw or play".
  - The `Player.render` pattern part is skipped when the pattern is nil; the full layout comes in Task 5.

- [ ] **Step 9: Run `make test`.** The contract check, Go and iOS all pass.

- [ ] **Step 10: Commit.** `feat(contract): exercises can be pattern, media and instructions`, staging `contract/ web/ ios/` paths explicitly.

---

### Task 2: Media blobs on the server

**Files:**
- Modify: `web/internal/api/api.go` (`newBlob`, `getBlob`, `blobKey`, `audioTypes`, drop `maxAudio`)
- Modify: `web/internal/store/tokens.go`
- Test: `web/internal/api/blobs_test.go` (new; copy the setup style from `soundbanks_test.go`)

**Interfaces:**
- Consumes: `contract.MediaLimit`
- Produces:
  - `func (s *Store) BlobType(ctx, user, sha string) (contentType string, ok bool, err error)`
  - `func blobKey(user, sha, contentType string) string`: `.mp4` for `video/mp4`, `.m4a` otherwise

- [ ] **Step 1: Write the failing tests:**
  - `TestBlobVideoAccepted`: a POST with `video/mp4` and 150 MB answers 200 with an `upload_url` whose path ends `.mp4`.
  - `TestBlobLimits`: audio at 25 MB + 1 and video at 200 MB + 1 answer 400 `bad_size`. `video/quicktime` answers 400 `bad_type`.
  - `TestBlobGetUsesStoredType`: after adding a `video/mp4` blob, GET presigns a key ending `.mp4`. An old `audio/mp4` blob still gets `.m4a`.
  - The fake bucket must record the key it was asked to presign.

- [ ] **Step 2: Run `go test ./web/internal/api/`.** FAIL.

- [ ] **Step 3: Implement.**
  - `newBlob` checks the type and size with `contract.MediaLimit`.
  - The `bad_size` message is `"Files must be between 1 byte and 25 MB for audio or 200 MB for video."`.
  - The `bad_type` message is `"content_type must be audio/mp4 or video/mp4."`.
  - `getBlob` uses `BlobType`; its 404 message becomes `"There is no file with that hash."`.

- [ ] **Step 4: Run `go vet ./... && go test ./...`.** PASS.

- [ ] **Step 5: Commit.** `feat(web): accept video blobs and size them by type`.

---

### Task 3: Claude writes instructions, never media

**Files:**
- Modify: `web/internal/mcpserver/tools.go` (`exerciseIn`, `apply`, `createExercise`, `view`, `exerciseView`, tool descriptions, the `build_warmup` prompt text where it lists what an exercise is)
- Test: `web/internal/server/server_test.go` (extend `TestClaudeFlow`'s helper, or add `TestClaudeExerciseParts`)

**Interfaces:**
- New fields on `exerciseIn`:
  - `Instructions *string "instructions,omitempty"`: an empty string clears it
  - `ReadAloud *bool "read_aloud,omitempty"`
  - `PatternOff bool "pattern_off,omitempty"`
  - `Media json.RawMessage "media,omitempty"`: present only so it can be refused
- `exerciseView` gains:
  - `Parts []string "parts"`, in order `pattern`, `audio`|`video`, `text`
  - `Instructions string "instructions,omitempty"`
  - `MediaName string "media_name,omitempty"`
  - `MediaSeconds float64 "media_seconds,omitempty"`

- [ ] **Step 1: Write the failing tests** (through the real mux, like `TestClaudeFlow`):
  - `create_exercise` with only `name`, `instructions` and `read_aloud: true` is saved; it views as `parts: ["text"]` with `origin: claude`.
  - `create_exercise` with `media: {...}` is a tool error whose text contains `Claude can't attach audio or video. Add it in the app.`
  - `update_exercise` on an exercise pushed by the app with video media, changing only `name`, keeps `media` byte-equal (check by pulling).
  - `update_exercise` with `pattern_off: true` on a pattern-only exercise is a tool error containing `needs a pattern, media or instructions`. On one with instructions it succeeds and the view has no `notes`.
  - `create_exercise` with neither template/notes nor instructions is refused with `Give a template_id, notes, instructions, or a mix.`

- [ ] **Step 2: Run `go test ./web/internal/server/`.** FAIL.

- [ ] **Step 3: Implement.**
  - Refuse `media` first.
  - `pattern_off` sets `e.Pattern = nil` after the other fields are applied.
  - Pattern defaults (step, direction, gate, tempo cap) apply only when `e.Pattern != nil`.
  - In `createExercise`, the "without a template give tempo…" check applies only when notes are given.
  - Tool descriptions say an exercise can be text instructions alone. A text-only step waits for the singer to tap Next, so keep text-only steps few and say what to do in the text.

- [ ] **Step 4: Run `go vet ./... && go test ./...`.** PASS.

- [ ] **Step 5: Commit.** `feat(web): Claude can write text exercises and switch patterns off`.

---

### Task 4: Media on the phone: import, store, sync, decode

**Files:**
- Create: `ios/Ziren/Playback/MediaStore.swift`
- Modify: `ios/Ziren/Sync/API.swift` (`uploadBlob` takes a content type)
- Modify: `ios/Ziren/Sync/SyncService.swift` (upload and download media next to cues)
- Test: `ios/ZirenTests/MediaTests.swift` (new)

**Interfaces:**
- Produces:
  - `enum MediaStore`
    - `static var directory: URL`: `Application Support/media`, created on first use, `isExcludedFromBackup`
    - `static func file(for m: Media) -> URL`: `<sha>.m4a` for audio, `.mp4` for video
    - `static func has(_ m: Media) -> Bool`
    - `static func importFile(_ url: URL, kind: String) async throws -> Media`: transcodes with the Global Constraints presets into a temp file, refuses over the limit with the exact copy as a `LocalizedError`, hashes with SHA-256 (CryptoKit), moves it into place, and fills `durationMS` from the asset and `name` from `url.lastPathComponent`, cut to 120 characters
    - `nonisolated static func samples(_ m: Media) -> [Float]?`: nil when the file is missing. Otherwise the decoded sound through `Cues.recorded(_:)` (not `limited`), or `Synth.silence(Double(durationMS)/1000)` when the file has no readable audio track
  - `API.uploadBlob(_ file: URL, sha: String, contentType: String)`
  - `API.downloadBlob(sha:to:)` is unchanged

- [ ] **Step 1: Write the failing tests:**
  - `fileNamesByKind`: audio media gives a `.m4a` file name and video gives `.mp4`, both under `media/`.
  - `importAudioRoundTrip`:
    - Write 1 s of a 440 Hz sine to a temp `.caf` with `AVAudioFile`, then `importFile(kind: "audio")`.
    - `contentType == "audio/mp4"`, `durationMS` is within 950...1100, and `has(m)` is true.
    - `samples(m)!.count` is within ±10% of `Synth.sampleRate`.
  - `silentVideoGivesSilenceOfItsLength`: a `Media` of kind video pointing at a file that is a valid mp4 with no audio track gives silence of `durationMS` length. Make the file in the test with `AVAssetWriter` writing 1 s of black frames; if that's too heavy, write any non-audio file under the video name and assert the same.
  - `missingMediaHasNoSamples`: `samples(m)` is nil when the file is absent.

- [ ] **Step 2: Run `make ios-test`.** The new tests FAIL.

- [ ] **Step 3: Implement `MediaStore`.**
  - In `SyncService`:
    - `uploadCues` becomes `uploadBlobs`, which also uploads `e.media` files with their `contentType`.
    - `downloadCues` becomes `downloadBlobs`, which also downloads missing media to `MediaStore.file(for:)`.
    - Keep the `uploadedKey` set shared.
  - Cue uploads pass `"audio/mp4"`.

- [ ] **Step 4: Run `make ios-test`.** PASS.

- [ ] **Step 5: Commit.** `feat(ios): import, store and sync exercise media`.

---

### Task 5: The player plays media and text, and holds on text-only steps

**Files:**
- Modify: `ios/Ziren/Playback/StepTiming.swift`, `ios/Ziren/Playback/Player.swift`
- Test: `ios/ZirenTests/PlayerTimingTests.swift`

**Interfaces:**
- Consumes: `MediaStore.samples`, `Exercise.isTextOnly`, `Cues.spoken(_:settings:)`
- Produces:
  - `StepTiming` gains:
    - `readAloudSeconds: Double`
    - `mediaStarts: [Double]`: one per pass; empty when there's no media sound in the buffer
    - `mediaSeconds: Double`
    - `holds: Bool`
  - `passStarts` keeps its meaning: where each pass's pattern starts, so `keyTimes` and `position` keep working.
  - `Player.layout(cue:readAloud:media:pass:step:expansion:holds:) -> Rendered`: pure, static and nonisolated. It replaces the old `layout`; update `layoutWithAFakeCue` to call it.
  - `Player.isHolding: Bool` (observable)
  - `Player.mediaMissing: Bool`: the playing step's exercise has media that `MediaStore.has` says is absent
  - `Player.mediaTime() -> Double?`: seconds into the media at the playhead, or nil outside a media span. Task 6 uses it.

- [ ] **Step 1: Write the failing tests** (pure `layout` with fake sample arrays at `Synth.sampleRate`):
  - `layoutOrder`: cue 1 s, read-aloud 2 s, media 3 s, pattern pass 4 s, repeats 2, rest 5:
    - `readAloud` starts at 1.4.
    - `mediaStarts == [3.8, 11.4]`, from 1 + 0.4 + 2 + 0.4 = 3.8, then 3.8 + 3 + 0.6 + 4 = 11.4 after 0.6.
    - `passStarts == [7.4, 15.0]`.
    - Total is 15.0 + 4 + 5 + 0.6 = 24.6.
  - `textOnlyLayout`: cue 1 s, read-aloud 2 s, no media or pass. `holds == true`, `passStarts` and `mediaStarts` are empty, and total is 1 + 0.4 + 2 + 0.6 = 4.0, with no 0.4 after an empty body.
  - `missingMediaIsSkipped`: media nil with a pattern gives the same timing as the pattern-only layout with read-aloud empty.
  - `holdOnLastStepWaitsForNext`: drive `Player` through a seam. Make `finished(_:_:)` decide through a pure `nonisolated static func afterFinish(index: Int, count: Int, holds: Bool) -> FinishAction` with `enum FinishAction { case stop, hold, continue }`:
    - `afterFinish(2, 3, holds: true) == .hold`
    - `afterFinish(2, 3, holds: false) == .stop`
    - `afterFinish(0, 3, holds: true) == .hold`
    - `afterFinish(0, 3, holds: false) == .continue`

- [ ] **Step 2: Run `make ios-test`.** FAIL.

- [ ] **Step 3: Implement.**
  - `render`:
    - Read-aloud is `Cues.spoken(instructions.text, settings:)` when `readAloud` is on.
    - Media is `MediaStore.samples(e.media)`.
    - The pattern pass renders only when the pattern is non-nil.
  - `scheduleAhead` doesn't schedule past a step whose `timing.holds` is true; `nextToSchedule` stays put.
  - `finished` uses `afterFinish`:
    - `.hold` sets `isHolding = true`, stops the ticker and sets Now Playing's title line to `Tap next when you're done.`
    - `.stop` stops.
    - `.continue` keeps today's path.
  - `jump`, `next` and `stop` clear `isHolding`. `next()` on the last held step stops.
  - `mediaTime()` uses `playhead()` against `timing.mediaStarts` and `mediaSeconds`.

- [ ] **Step 4: Run `make ios-test`.** PASS.

- [ ] **Step 5: Commit.** `feat(ios): play media and read-aloud text, hold on text-only steps`.

---

### Task 6: Player screen: video, instructions, Next

**Files:**
- Create: `ios/Ziren/Views/StepVideo.swift`
- Modify: `ios/Ziren/Views/PlayerView.swift`

**Interfaces:**
- Consumes: `Player.mediaTime()`, `Player.isHolding`, `Player.mediaMissing`, `MediaStore.file(for:)`
- Produces: `struct StepVideo: View { let url: URL; let time: Double?; let playing: Bool }`. A `UIViewRepresentable` wraps an `AVPlayerLayer` with `isMuted = true`. When `time` is nil it shows the first frame. It seeks with zero tolerance when its own time differs from `time` by more than 0.15 s, and plays or pauses with `playing`.

- [ ] **Step 1: Implement `StepVideo`**, reading the time inside the existing `TimelineView`.

- [ ] **Step 2: Change `PlayerView.content`.** Where the frieze card is:
  - Video media present on the phone shows `StepVideo` in the same `.figure(radius: 16)` card at 16:9, above the key line. If the exercise also has a pattern, the frieze and `PianoStrip` stay below the video, and the frieze card shrinks to `minHeight: 90`.
  - No pattern and no video shows the instructions text in a `.card()` in `Theme.body(20)`, scrolling inside the card when long.
  - Instructions with a pattern or media show them under the cue line in `Theme.body(14)`, at most 3 lines, in place of `cue.text`'s 2 lines.
  - `player.mediaMissing` shows the exact missing copy as a figure line in `Theme.coralOnGround`, the same as the editor's range warning.
  - `player.isHolding` swaps the transport's play/pause for a `GoldButtonStyle` button labelled `Next` that calls `player.next()`, with `Tap next when you're done.` above it in `groundSecondary`.

- [ ] **Step 3: Build and smoke-test on the simulator.**
  - `make ios-build`, then launch with `-ZirenDevSync YES -ZirenAutoplay <routine id>` on a routine you've added a text-only exercise to.
  - The player holds after the cue and Next moves on.
  - No screenshots are needed (owner). Do check by eye against the screens around it, per `ios/CLAUDE.md`.

- [ ] **Step 4: Run `make ios-test`.** PASS.

- [ ] **Step 5: Commit.** `feat(ios): show video and instructions in the player, Next on held steps`.

---

### Task 7: Editing exercises: parts, media, text

**Files:**
- Modify: `ios/Ziren/Views/ExerciseViews.swift` (`ExerciseEditor`, `NewExerciseView`, `ExerciseRow.meta`)
- Create: `ios/Ziren/Views/ExerciseParts.swift` (the Pattern, Media and Text sections, to keep `ExerciseViews.swift` from growing past ~760 lines)
- Modify: `ios/CLAUDE.md` (the new debug flag values and the second multi-line field)
- Modify: `docs/spec.md` (a "Built" bullet for exercise parts)
- Test: `ios/ZirenTests/ContractTests.swift` (row meta and the part guard)

**Interfaces:**
- Consumes: `MediaStore.importFile`, `Exercise.pattern/media/instructions`
- Produces:
  - `enum ExercisePart: String, CaseIterable { case pattern = "Pattern", media = "Media", text = "Text", sound = "Sound", cue = "Cue" }`, replacing `Part`. Keys folds into the Pattern section.
  - `nonisolated static func ExerciseRow.meta(_ e: Exercise) -> String`
  - `nonisolated static func Exercise.canRemove(_ part: ExercisePart) -> Bool`: false when the part is the last one present

- [ ] **Step 1: Write the failing tests:**
  - `metaShowsParts`:
    - A video of 80 000 ms with no pattern gives `"Video · 1:20"`.
    - Text-only gives `"Text"`.
    - Pattern plus audio of 5 000 ms starts with today's pattern meta and ends with `" · Audio · 0:05"`.
  - `lastPartCantBeRemoved`: on text-only, `canRemove(.text) == false`. On pattern plus text, `canRemove(.text) == true` and `canRemove(.pattern) == true`.

- [ ] **Step 2: Run `make ios-test`.** FAIL.

- [ ] **Step 3: Implement.**
  - **Pattern section:**
    - A `FigureToggleStyle` switch, "Play a pattern", disabled with the note `An exercise needs at least one part.` when `!canRemove(.pattern)`.
    - Turning it on with no pattern sets the blank pattern from `NewExerciseView.blank()`, fitted to the range.
    - Below the switch, today's Keys section and the frieze (`wholeRun`) show only when the pattern is on. With the pattern off, the frieze area shows the video's first frame (`StepVideo(time: nil)`), the text, or nothing.
  - **Media section:**
    - With no media, show two `QuietButtonStyle` buttons: `From Photos` (`PhotosPicker`, filter `.any(of: [.videos])`; audio isn't in Photos) and `From Files` (`.fileImporter` with `[.audio, .movie]`).
    - The kind comes from the picked type's conformance to `.audiovisualContent` vs `.audio`.
    - While importing, show a `ProgressView` tinted `Theme.text` with `Getting it ready…`. An error shows as a figure line.
    - With media, show its name, kind and length in `Theme.mono`, a `Replace` button, and a `ConfirmingDeleteButton` "Remove", disabled when `!canRemove(.media)`.
  - **Text section:**
    - A multi-line `TextField(axis: .vertical)` with `lineLimit(4...12)`, the 1000-character cut, and the Done toolbar like the routine description.
    - A `Read it aloud` switch.
    - Emptying the text removes `instructions` unless it's the last part. Then the text stays, with the same note.
  - **New exercise:** below `Blank`, two `choice` rows:
    - `Video or audio` opens the editor on the Media part with `pattern: nil`.
    - `Text` opens it on the Text part with `pattern: nil` and `instructions: Instructions(text: "", readAloud: false)`.
    - Until the singer adds something, the editor's save skips writing an exercise with no parts. On leaving, an unsaved new exercise with no parts is dropped, not saved.
  - **Debug flag:** `-ZirenExercisePart Pattern|Media|Text|Sound|Cue`.
  - Docs:
    - In `ios/CLAUDE.md`, update the flag line, and in "Look" change "Only a routine's description takes line breaks" to name the exercise instructions too.
    - In `docs/spec.md`, add an "Exercise parts" bullet under "Built".

- [ ] **Step 4: Run `make test`.** Contract, Go and iOS all PASS. Then check each part by eye on the simulator with `-ZirenTab exercises -ZirenOpenExercise <id> -ZirenExercisePart Media`, and the same for `Text` and `Pattern`.

- [ ] **Step 5: Commit.** `feat(ios): edit an exercise's pattern, media and text`.
