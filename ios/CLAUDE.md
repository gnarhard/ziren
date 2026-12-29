# ios: rules for the Swift side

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
- Every part of a step (cue, read-aloud, media, pattern pass) and the pitch finder's tone is brought to -14 LUFS by `Loudness` (BS.1770 meter plus a look-ahead limiter). Don't add fixed gains or peak caps on top; change `Loudness.target` instead.

## Look: black-figure pottery

Every screen is a black-figure vase: black figures on bright clay. Build every control from `Theme` and its parts, never from iOS's own look.

- Ground is `Theme.background` (clay). Text written on it is `Theme.onGround` or `groundSecondary`, and group labels are `Eyebrow`.
- Content sits on black figures: `.card()`, `.figure()` or a `figureList()` row with `.listRowBackground(Theme.surface)`. Text on a figure is `Theme.text`, `secondary` or `tertiary`, and an incised `Theme.border` line runs just inside the edge.
- Buttons: `GoldButtonStyle` for the one main action (bright clay ringed in black), `QuietButtonStyle` for the rest, `DestructiveButtonStyle` for a screen's delete or stop, `AddButtonFace` for a header's add. Choices are `Segmented`, menus `FigureMenu`, links `FigureLink`, switches `FigureToggleStyle`, search `SearchField` (not `.searchable`, whose bar is grey glass). A list's chevron, toggle, slider or spinner must take theme colours: no system greys, white knobs or blue tints.
- Type: `Theme.title` (Cormorant) for names and headings, `Theme.body` (Manrope) for text, `Theme.mono` for numbers, notes and details.
- No floating system UI: no `.alert`, `.confirmationDialog`, `ContentUnavailableView` or action sheet. A delete asks in place with `ConfirmingDeleteButton` or `.askingToDelete` (`Views/Deleting.swift`), and an error shows as a figure on the screen it belongs to.
- Text fields are one line, with `.submitLabel(.done)` so Return closes the keyboard. Only a routine's description and an exercise's text take line breaks, and each has a Done key above the keyboard. Every screen with a text field also sets `.scrollDismissesKeyboard(.interactively)`.
- Before you call UI finished, screenshot it in the simulator with the launch flags below and compare it with the screens around it.

## Running it

- `make ios-test` runs the tests on the simulator (`IOS_SIM="iPhone 18 Pro"` by default). Simulator builds are signed ad hoc, which needs no account; an unsigned app can't use the Keychain.
- Against a local server: `make web-run`, then launch the Debug app with `-ZirenDevSync YES` to sign in as the test singer and sync. Add `-ZirenAutoplay <routine id>` to start a routine, or `-ZirenDownloadBank <bank id>` to download a sound bank (add `-serverURL https://ziren.gnarhard.com`, since the local server has no R2). For screenshots: `-ZirenTab packs|routines|discover|exercises|settings`, `-ZirenOpenRoutine <id>`, `-ZirenAddExercise YES` (with `-ZirenOpenRoutine`), `-ZirenOpenExercise <id>` (with `-ZirenTab exercises`), `-ZirenPatternEditor YES`, `-ZirenExercisePart Pattern|Media|Text|Sound|Cue` (with `-ZirenOpenExercise`) and `-ZirenOpenSounds YES`, `-ZirenOpenSettings voice|connect|credits|account|blocked`, `-ZirenEmailSignIn <address>|ask` (asks for a sign-in email, or only opens the address field; the local server prints it, and `xcrun simctl openurl booted ziren://signin/<code>` stands in for tapping the link) or `-ZirenFindPitch low|high` (each with `-ZirenTab settings`), `-ZirenEditPack <pack id>|new` (with `-ZirenTab packs`), `-ZirenOpenDiscover YES` (with `-ZirenTab discover`, opens the first shared pack; add `-ZirenReportPack YES` to open its report reasons), `-ZirenMiniPlayer YES` (with `-ZirenAutoplay`, keeps the player minimised), `-ZirenFinish <routine id>` (shows that routine's finish; add `-ZirenFinishAt <seconds>` to hold one moment of its animation, 6.3 being the end). These flags exist only in Debug builds.
- Don't pass `-allowProvisioningUpdates` or register IDs in the developer account without the owner asking.

## Releasing to TestFlight

- Run `make ios-release`. It bumps `CURRENT_PROJECT_VERSION` in project.yml, runs the tests, archives, exports a signed IPA and uploads it with `xcrun altool`. Commit the project.yml bump afterwards. `ARGS="--no-bump"` re-uploads the current build number; `ARGS="--skip-tests"` skips the tests.
- It needs `APPLE_ID` and `APPLE_APP_SPECIFIC_PASSWORD` in `ios/.release-env` (gitignored) or the shell. The script stops before any build step if either is missing.
- Never upload with `xcodebuild -exportArchive` and `destination: upload`, and never with Xcode's account sign-in. On this team that path always fails at its upload-account step with `Unexpected nil property at path: 'Actor/relationships/providerId'`, and signing out and back in doesn't help. altool skips that sign-in. The gigabull and tipelodeon release scripts upload the same way.
