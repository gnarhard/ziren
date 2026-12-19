# Sampled Instruments Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Play the five catalog sounds from a bundled SoundFont instead of synthesizing them, with the current synth as fallback.

**Architecture:** A trimmed MIT-licensed SoundFont ships in the app. A `SampleBank` actor holds one `AVAudioEngine` in offline manual-rendering mode with an `AVAudioUnitSampler`, and renders an `Expansion`'s note events to `[Float]` at 44.1 kHz. A `Sound` facade picks the preset from the catalog's `gm_program`, mixes in the synthesized count-in click, and falls back to `Synth` when the bank fails. The player and the range tone call `Sound` instead of `Synth`.

**Tech Stack:** Swift 6, AVFoundation (`AVAudioEngine` manual rendering, `AVAudioUnitSampler`), Swift Testing, XcodeGen. The bank is trimmed with a stdlib-only Python 3 script.

**Spec:** `docs/superpowers/specs/2026-12-19-sampled-instruments-design.md`

## Global Constraints

- Nothing at play time comes from the network. The bank is a bundle resource.
- No change to `contract/`, `web/` or instrument ids. `Instrument.gmProgram` picks the preset; nothing is hard-coded per id except the fallback to piano (program 0).
- Bank file at most 40 MB (40 × 1024 × 1024 bytes).
- Source bank: MuseScore_General.sf2, MIT license (it comes from FluidR3, MIT). Don't use GeneralUser GS: its license warns that some samples' origin is unknown, and this app goes in the App Store. Don't use Salamander: the SF2 builds are 232 MB or more.
- `Synth.sampleRate` becomes `44_100.0`. Everything that uses it (`Cues.format`, `Player`, tests) follows.
- Playback never fails because of the bank. If the bank fails, use `Synth`.
- Copy: plain, short sentences.
- Commits: Conventional Commits, scoped `feat(ios): …`, `docs: …`.
- Run tests with `make ios-test`. For one suite: `xcodebuild … test -only-testing:ZirenTests/<Suite>`, with the same flags as `XCODEBUILD` in the `Makefile`. Run `make ios-project` after adding files.

## Review Focus

1. **The bank is missing or a preset won't load.** Expect synth sound, not silence or a crash. Test: `SoundTests.fallsBackWithoutBank` (Task 2).
2. **A long held note on organ or soft synth (8 s).** Expect it to keep sounding to the note-off, because the SF2 loops; it must not die out after the raw sample ends. Test: `SoundTests.sustainedNoteHolds` (Task 2).
3. **Back-to-back renders.** Expect no notes or reverb tail carried from one step into the next. Test: `SoundTests.rendersAreRepeatable` (Task 2).
4. **Render time on a long step.** Expect a 30-second exercise to render well inside the player's look-ahead. Test: `SoundTests.rendersQuickly`, under 5 s on the simulator (Task 2).
5. **Two renders at once** (the player scheduling ahead while the singer taps the range tone). Expect both correct, because the actor serializes them. Test: `SoundTests.concurrentRendersMatch` (Task 2).

---

### Task 1: Trimmed sound bank

**Files:**
- Create: `ios-app/scripts/trim_sf2.py`
- Create: `ios-app/Ziren/Resources/Sounds/Ziren.sf2` (generated once, checked in)
- Create: `ios-app/Ziren/Resources/Sounds/README.md`
- Create: `ios-app/Ziren/Resources/Sounds/LICENSE.txt`

**Interfaces:**
- Produces: bundle resource `Ziren.sf2` (melodic bank 0, presets 0, 4, 16, 24, 89) and `LICENSE.txt`, both found with `Bundle.main.url(forResource:withExtension:)`. XcodeGen adds both as resources through `path: Ziren`.

- [ ] **Step 1: Download the source bank into the scratchpad, never into the repo**

Get `MuseScore_General.sf2` (v0.2) from MuseScore's mirror: `https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/`, which has the `.sf2` and its license file. Record the sha256 and the size. Read the license file. If it isn't MIT, stop and report.

- [ ] **Step 2: Write `trim_sf2.py`**

Usage: `python3 -I ios-app/scripts/trim_sf2.py SRC.sf2 OUT.sf2 0:0 0:4 0:16 0:24 0:89`, where each argument is `bank:preset`. Stdlib only (`struct`).

Algorithm:
1. Parse the RIFF `sfbk`: `INFO`, `sdta` (`smpl`, optional `sm24`), and `pdta` (`phdr pbag pmod pgen inst ibag imod igen shdr`).
2. Keep the listed presets. Through their `pgen` instrument generators (oper 41), find the instruments, and through `igen` sampleID (oper 53), the samples. Also keep the stereo-link partners (`shdr.wSampleLink`) of kept samples.
3. Copy only kept sample data, with the 46 zero points after each sample that the spec requires. Rewrite `shdr` start, end and loop offsets, and remap sample links.
4. Rebuild every pdta list with remapped indices, each with its terminal record (`EOP`, `EOI`, `EOS`).
5. Write `INFO` unchanged except `ICMT`, which gets: "Trimmed for Ziren from MuseScore_General.sf2 v0.2. MIT license."

Print each kept preset's name and the output size.

- [ ] **Step 3: Generate and check the bank**

Run the script into `ios-app/Ziren/Resources/Sounds/Ziren.sf2`.
Expected: five presets printed (a piano, an electric piano, an organ, a nylon guitar, a warm pad), size ≤ 40 MB.
If it's over 40 MB, stop and report the size. Don't drop layers without the owner's say.

- [ ] **Step 4: Write `README.md` and `LICENSE.txt`**

README: the source URL, version, sha256 and size, the license, the exact trim command, and the presets kept by GM number and name. LICENSE.txt: the source bank's license text, verbatim.

- [ ] **Step 5: Commit**

```bash
git add ios-app/scripts/trim_sf2.py ios-app/Ziren/Resources/Sounds
git commit -m "feat(ios): add a trimmed MIT sound bank for the five sounds"
```

---

### Task 2: Render from the bank, fall back to the synth

**Files:**
- Create: `ios-app/Ziren/Playback/SampleBank.swift`
- Create: `ios-app/Ziren/Playback/Sound.swift`
- Modify: `ios-app/Ziren/Playback/Synth.swift` (sample rate; expose clicks)
- Modify: `ios-app/Ziren/Playback/Player.swift:211-227` (`render` calls `Sound.render`)
- Modify: `ios-app/Ziren/Playback/Pitch.swift:178-197` (range tone from `Sound.tone`)
- Modify: `ios-app/ZirenTests/ContractTests.swift` (`SoundTests`, `PitchTests.findsPianoPitch`)
- Modify: `docs/spec.md` (the departure row and the voices line under "Built")

**Interfaces:**
- Consumes: `Ziren.sf2` from Task 1; `Instrument.gmProgram`; `LibraryStore.bundledCatalog()`.
- Produces:
  - `actor SampleBank { static let shared: SampleBank; init(url: URL?); func render(_ x: Expansion, program: Int) -> [Float]?; func tone(_ midi: Int, seconds: Double, program: Int) -> [Float]? }`. Returns `nil` when the bank or preset won't load. Note events only; clicks are left out.
  - `nonisolated enum Sound { static func render(_ x: Expansion, instrument: String, bank: SampleBank = .shared) async -> [Float]; static func tone(_ midi: Int, seconds: Double, instrument: String = "piano", bank: SampleBank = .shared) async -> [Float]; static func program(for instrument: String) -> Int }`. An unknown id gives 0.
  - `Synth.addClicks(_ x: Expansion, into out: inout [Float])`.

- [ ] **Step 1: Write the failing tests in `SoundTests`**

Use the pattern already in `rendersEveryInstrument`. Rewrite that test to call `await Sound.render`, and add:

```swift
@Test func usesCatalogPrograms() {
    #expect(Sound.program(for: "piano") == 0)
    #expect(Sound.program(for: "soft_synth") == 89)
    #expect(Sound.program(for: "unknown") == 0)
}
@Test func bankLoadsEveryInstrument() async throws { // each catalog program: SampleBank.shared.render(x, program:) != nil, peak in 0.01...1
}
@Test func fallsBackWithoutBank() async throws {
    let s = await Sound.render(x, instrument: "piano", bank: SampleBank(url: nil))
    #expect(s.count >= Int(x.seconds * Synth.sampleRate)); #expect((s.map(abs).max() ?? 0) > 0.01)
}
@Test func sustainedNoteHolds() async throws { // organ (16) and pad (89): one note, 8 beats at 60 bpm; RMS of seconds 7–8 > 0.25 × RMS of seconds 0.5–1.5
}
@Test func rendersAreRepeatable() async throws { // render x twice on .shared; same count; max abs diff < 1e-3
}
@Test func concurrentRendersMatch() async throws { // async let a = render(x, piano), b = tone(60, 1.2); compare each to its serial render, max abs diff < 1e-3
}
@Test func rendersQuickly() async throws { // ladder 48...72, step 1, 120 bpm (≥ 30 s); ContinuousClock duration < .seconds(5)
}
@Test func bankIsSmall() throws { // Ziren.sf2 file size <= 40 * 1024 * 1024
}
```

Change `PitchTests.findsPianoPitch` to `async` and use `await Sound.tone(midi, seconds: 0.5)`. It keeps the midi list `[40, 52, 60, 72, 79]` and the rule that the detected note equals `midi`.

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `make ios-project`, then the `SoundTests` and `PitchTests` suites.
Expected: they don't compile, with `cannot find 'Sound' in scope`.

- [ ] **Step 3: Implement `SampleBank`**

- Engine: `enableManualRenderingMode(.offline, format: Cues.format, maximumFrameCount: 512)`, with the sampler connected to the main mixer. Build it lazily on first use and keep it. Remember the loaded program and call `loadSoundBankInstrument(at:program:bankMSB: UInt8(kAUSampleBankMSB), bankLSB: UInt8(kAUSampleBankLSB))` only when the program changes. A throw makes `render` return `nil`.
- Timing: render in 512-frame blocks. Send each note-on and note-off at its exact frame through `sampler.auAudioUnit.scheduleMIDIEventBlock`, at `AUEventSampleTimeImmediate + offsetInBlock`. Note-on frame = `round(x.seconds(beats: e.start) × rate)`; note-off = `round(x.seconds(beats: e.start + e.beats) × rate)`. Velocity: the event's own `velocity`.
- Length: `x.seconds + 1.0` s of tail. A sampled release outlasts the synth's 0.5 s.
- Clean state: before each render, send All Notes Off (CC 123) and All Sound Off (CC 120), then `sampler.reset()` and `engine.reset()`. That makes `rendersAreRepeatable` pass.
- Gain: scale the output by one constant `bankGain` so a forte piano chord peaks near the synth's level (about 0.2–0.5). Tune it by ear on the simulator and leave it as a named constant.
- `tone` renders one note-on at 0 and one note-off at `seconds`, plus 1.0 s of tail.

- [ ] **Step 4: Implement `Sound` and wire it in**

- `Sound.render`: `bank.render(x, program:)`, or `Synth.render(x, instrument:)` when that's `nil` (log once through `os.Logger`, category "sound"). On the bank path, add the clicks with `Synth.addClicks`, then soft-clip the result the way `Synth.render` does.
- `Sound.tone`: same fallback, to `Synth.tone`.
- `Synth`: set `sampleRate = 44_100.0`, and move the click loop out of `render` into `addClicks`.
- `Player.render`: replace the `Task.detached { Synth.render }` block with `await Sound.render(x, instrument:)`. The expand error still gives `[]`.
- `Pitch.swift` `play(_:)`: fetch the samples with `Task { let s = await Sound.tone(midi, seconds: 1.2); … }` and schedule them as now. The call site's signature stays sync.

- [ ] **Step 5: Run the tests and make sure they pass**

Run: `make ios-test`
Expected: all suites pass, including `SoundTests`, `PitchTests` and the contract tests.

- [ ] **Step 6: Listen**

Build to the simulator with `make ios-build` and run it. Play the Quick routine and the range tone. Check: it sounds like the instrument, there are no clicks at step joins, the count-in tick is audible, and cues sound normal at 44.1 kHz. Note `bankGain` if you changed it.

- [ ] **Step 7: Update `docs/spec.md`**

- Departure row: "Voices synthesized on the device" becomes "A trimmed MIT SoundFont (from MuseScore General) in the app, rendered on the device before each step; the synth is the fallback". Why: "Real instruments sound better to pitch to. The bank is about N MB and needs no network."
- "Built": a line that the five sounds are sampled.

- [ ] **Step 8: Commit**

```bash
git add ios-app/Ziren/Playback ios-app/ZirenTests/ContractTests.swift docs/spec.md
git commit -m "feat(ios): play sounds from the sample bank, synth as fallback"
```

---

### Task 3: Hear a sound before picking it; credits

**Files:**
- Modify: `ios-app/Ziren/Playback/Player.swift` (add `previewSound`)
- Modify: `ios-app/Ziren/Views/ExerciseViews.swift:77-79` (button next to the "Sound" picker)
- Modify: `ios-app/Ziren/Views/SettingsView.swift` (a "Credits" row)
- Create: `ios-app/Ziren/Views/CreditsView.swift`
- Test: `ios-app/ZirenTests/ContractTests.swift` (`SoundTests.previewPhrase`)

**Interfaces:**
- Consumes: `Sound.render` from Task 2.
- Produces: `nonisolated static func previewPhrase() -> Pattern` on `Player` (nonisolated: the target defaults to MainActor and tests are not): notes at offsets 0, 4, 7, 12, each 0.5 beat; the last one 1.5 beats; 120 bpm; a one-key ladder at 60; no count-in; no prelude. Also `func previewSound(_ instrumentID: String) async`, which plays that phrase through the player's engine the way `preview(_:)` does.

- [ ] **Step 1: Write the failing test**

```swift
@Test func previewPhrase() throws {
    let x = try Player.previewPhrase().expand()
    #expect(x.events.filter { $0.kind == .note }.map(\.midi) == [60, 64, 67, 72])
    #expect(x.seconds <= 2.5)
}
```

- [ ] **Step 2: Run it and make sure it fails**

Expected: `type 'Player' has no member 'previewPhrase'`.

- [ ] **Step 3: Implement**

- `previewPhrase` and `previewSound`, as given under Interfaces.
- In the "Sound" row, an `HStack` with the picker and a borderless button: `Image(systemName: "speaker.wave.2")`, accessibility label "Hear this sound", action `Task { await player.previewSound(exercise.instrumentID) }`.
- Settings: a `NavigationLink("Credits")` in its own section at the bottom, above "Developer". It opens `CreditsView`: one line, "Instrument sounds from MuseScore General, MIT license.", then the text of `LICENSE.txt` from the bundle in a selectable monospaced `Text`.

- [ ] **Step 4: Run the tests and check by hand**

Run: `make ios-test`. Expected: PASS.
On the simulator, tap the speaker for each of the five sounds; each plays its phrase in that sound. Open Settings → Credits; the license text shows.

- [ ] **Step 5: Commit**

```bash
git add ios-app/Ziren/Playback/Player.swift ios-app/Ziren/Views ios-app/ZirenTests/ContractTests.swift
git commit -m "feat(ios): hear a sound before picking it, credit the sample bank"
```
