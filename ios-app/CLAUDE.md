# ios-app: rules for the Swift side

Read the root `CLAUDE.md` first. These rules add to it.

## Shape

- `project.yml` is the project. `Ziren.xcodeproj` is generated (`make ios-project`) and not committed. Add files by putting them in a source folder, never by editing the project in Xcode.
- Targets:
  - `Ziren` (app): sources `Ziren/` and `Shared/`.
  - `ZirenWidget` (widget extension): sources `ZirenWidget/` and `Shared/`, built with the `WIDGET` flag.
  - `ZirenTests`: Swift Testing; reads `../contract` as a folder resource.
- `Shared/` compiles into both the app and the widget, so it must not touch the player, the network or anything app-only. Guard app-only code with `#if !WIDGET`.
- Bundle IDs are `com.gnarhard.ziren` and `com.gnarhard.ziren.widget`; the App Group is `group.com.gnarhard.ziren`; the team is `434U4RYP38`.

## Swift

- Swift 6 with default MainActor isolation. Mark model and pure code (`Records`, `Expansion`, `Synth`, `Cues`) `nonisolated`, so it can run off the main thread.
- AppIntents protocol requirements are nonisolated. Mark members that touch `LibraryStore` or `Player` `@MainActor`.
- Callbacks that AVFoundation calls on its own threads, such as `scheduleBuffer` completions and tap blocks, must be `@Sendable` closures that hop back with `Task { @MainActor in … }`. A closure that inherits the main actor traps at run time.

## Data

- `LibraryStore` is the app's single source of truth: a JSON file in the App Group, seeded from the bundled `contract/seed/library.json` on first launch. The widget reads it with `readSnapshot()` and never writes.
- Every write goes through `save`/`delete`, which mark the record dirty and stamp `updated_at`. Stamps only move forward, even within one millisecond, so that two quick edits both get pushed.
- Wire formats come from `contract/`. `Wire` sets the date format (ISO 8601 with milliseconds). Encode an absent optional the way the schema says: some fields must be sent as `null`.
- Sync order is pull, push, then pull again if anything was rejected (see `contract/README.md`). The push response has no cursor; keep the cursor from the last pull.

## Sound

- Nothing at play time comes from the network. `Player` renders each step to a buffer before it plays (instrument voices from `Sound`, spoken cues from `Cues`) and keeps one step queued ahead.
- `Sound` plays each sound from the bank the singer picked (`SoundChoices`, downloaded by `SoundBankStore`), then the built-in `Ziren.sf2` if the build has one, then `Synth`. `SampleBank` renders offline through `AVAudioUnitSampler`; it returns nil rather than failing, so playback never breaks because of a bank.
- Cues are the singer's recording if there is one (`cues/<sha256>.m4a` in Application Support), otherwise text to speech written to a buffer with `AVSpeechSynthesizer.write`.

## Running it

- `make ios-test` runs the tests on the simulator (`IOS_SIM="iPhone 18 Pro"` by default). Signing is off for simulator builds.
- Against a local server: `make web-run`, then launch the Debug app with `-ZirenDevSync YES` to sign in as the test singer and sync. Add `-ZirenAutoplay <routine id>` to start a routine, or `-ZirenDownloadBank <bank id>` to download a sound bank (add `-serverURL https://ziren.gnarhard.com`, since the local server has no R2). For screenshots: `-ZirenTab packs|routines|discover|exercises|settings`, `-ZirenOpenRoutine <id>`, `-ZirenOpenExercise <id>` (with `-ZirenTab exercises`), `-ZirenPatternEditor YES` and `-ZirenOpenSounds YES` (with `-ZirenTab settings`). These flags exist only in Debug builds.
- Don't pass `-allowProvisioningUpdates` or register IDs in the developer account without the owner asking.
