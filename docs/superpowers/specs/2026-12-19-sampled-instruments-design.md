# Sampled instruments

## Why

The five sounds are synthesized on the phone (`ios-app/Ziren/Playback/Synth.swift`) and sound thin. A singer pitching to them wants something that sounds like a real instrument. This reverses the "SoundFont instruments" departure in `docs/spec.md`.

## Goals

- Piano, electric piano, soft synth, organ and guitar played from real samples.
- Every existing exercise sounds better with no edits. Instrument ids stay the same.
- Still plays with no signal: the samples ship inside the app.

## Non-goals

- Downloadable packs, R2 hosting, a pack store, or new instruments.
- Changes to the contract, the server or the MCP tools.

## Anti-goals

- Any network or download step before a routine can play.
- A step that plays late or glitches because rendering is slower.
- Shipping samples whose license we haven't checked, or leaving out attribution a license requires.

## Approaches

| Approach | Trade-off |
|---|---|
| **One sample bank in the app (chosen)** | +20–40 MB to the app. No contract or server change. Works offline at once. |
| Downloadable packs from R2 | The singer picks sounds and the app stays small, but it needs a contract change, hosting, a download screen, and a gate so play never waits on a download. More than was asked for. |
| Better synthesis | No asset, but a synthesized piano never sounds real. Doesn't fix the complaint. |

The owner approved the first one.

## Design

- **Bank.** One SoundFont (`.sf2`) in the app bundle, built from freely licensed sources. Candidates: GeneralUser GS or FluidR3_GM (MIT) for the General MIDI programs, and Salamander Grand Piano (CC-BY 3.0) for the piano. The builder checks each license. They can trim the bank to only the programs it needs, to keep the size down.
- **Mapping.** Each catalog instrument's `gm_program` (from `contract/seed/catalog.json`) picks the preset. Nothing is hard-coded per id.
- **Rendering.** Each step's pattern is rendered offline: `AVAudioEngine` in manual rendering mode, with an `AVAudioUnitSampler` loaded from the bank and fed note-on and note-off events from the `Expansion`. The player keeps its current flow: render a step's samples, then schedule them. `Player.render` and `Synth.render`'s callers get the same kind of `[Float]` back.
- **Click.** The count-in click stays synthesized.
- **Fallback.** If the bank or a preset fails to load, use the current synth for that instrument and log it. Playback never fails because of the bank.
- **Sample rate.** Raise `Synth.sampleRate` from 24 kHz to 44.1 kHz. That covers cues, the range tone in Settings, and pitch detection tests.
- **Range tone.** The single held tone (`Synth.tone`, used in the range settings) comes from the sampler too, as piano.
- **Preview.** A play button next to the "Sound" picker in the exercise editor plays a short phrase in that sound.
- **Attribution.** A credits line in Settings for every source that needs one.
- **Docs.** Update the departure row in `docs/spec.md` and the line about the voices in its "Built" list.

## Left to the builder

- Which bank and presets sound best, and the final size. Under about 40 MB.
- How to keep render time within the player's look-ahead. Options: reuse one engine and sampler across renders, or warm them up at launch.
- Velocity scaling, so the samples play about as loud as the synth does now.
- Tests: render each instrument with the bank and check length and loudness; pitch detection still passes on sampled notes; fall back to synth when the bank is missing.
