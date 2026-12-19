# Sampled instruments and sound banks

## Why

The five sounds are synthesized on the phone (`ios-app/Ziren/Playback/Synth.swift`) and sound thin. A singer pitching to them wants something that sounds like a real instrument. Some singers want the best sound there is and are glad to download a big file for it; that's their choice. This reverses the "SoundFont instruments" departure in `docs/spec.md`.

## Goals

- Piano, electric piano, soft synth, organ and guitar play from real samples out of the box, from a small bank inside the app.
- Settings → Sounds offers every bank we can legally share as an optional download, with its size.
- The singer picks, **per sound**, which bank plays it: built-in or any downloaded bank that has that instrument.
- Every existing exercise sounds better with no edits. Instrument ids stay the same.

## Non-goals

- New instruments beyond the five.
- Choosing a bank per exercise or per routine.
- Syncing bank choices or downloads between devices. Downloads live on one phone, so the choices do too.
- Letting Claude (MCP) pick banks.

## Anti-goals

- A routine that waits on the network, or fails, because a bank isn't on the phone. Playing with no signal is a product rule.
- A step that plays late or glitches because rendering is slower.
- Shipping or serving a bank whose license we haven't read, or leaving out attribution a license requires.
- Ziren files mixed into other paths in the bucket, or bucket access widened (the bucket also holds singers' recorded cues).

## Constraints

- `/api/v1` never breaks. Additions only.
- The app works fully while signed out. Downloading a bank must not need sign-in.
- The bucket `ziren-audio` has no public access. Downloads go through presigned GET URLs, as cues do.
- The owner has approved uploading the banks to `ziren-audio`. Credentials: the local rclone remote `gnarhard:` (Cloudflare R2, same account).
- The built-in bank is at most 40 MB.

## Approaches

| Approach | Trade-off |
|---|---|
| Built-in bank only | Small and simple, but caps quality at a ~40 MB bank. The owner wants the big banks available. |
| **Built-in bank, plus downloads from our R2 via a presigning endpoint (chosen)** | One new public endpoint and a catalog addition. Files are stable and under our control. |
| Download straight from the original sites | No hosting, but GeneralUser's author asks people not to hotlink, Salamander's SF2 is a community conversion that could vanish, and the app breaks when their URLs move. |
| Apple-hosted assets (On-Demand Resources / Background Assets) | No server work, but iOS may purge On-Demand Resources, and Apple-hosted Background Assets need iOS 26 (the app targets iOS 18). |

Per-sound choice: the owner picked it over one app-wide "pack" switch, because some banks (Salamander) only have a piano.

## Design

### Banks

| id | Source | License | Size (about) | Has |
|---|---|---|---|---|
| `builtin` | MuseScore General, trimmed to the five presets, in the app bundle | MIT | ≤ 40 MB | all five |
| `musescore_general` | MuseScore General v0.2 (full `.sf2`) | MIT | 200 MB | all five |
| `fluidr3_gm` | FluidR3 GM | MIT | 141 MB | all five |
| `generaluser_gs` | GeneralUser GS (latest v2.x) | GeneralUser GS license (permissive; notes uncertain sample origin) | 30 MB | all five |
| `salamander_grand` | Salamander Grand Piano, an SF2 conversion | CC-BY 3.0 (Alexander Holm) | 232 MB | piano only |

The builder reads each license before uploading. If a license forbids redistribution in an app, leave that bank out and say so.

### Contract (additive)

- `contract/seed/catalog.json` gets `sound_banks`: a list of `{id, name, license, attribution, size_bytes, sha256, presets}`. `presets` maps a catalog `gm_program` (as a string key) to `{bank, preset}` in that file, so a bank whose presets aren't at GM numbers still works. `builtin` is not listed; it's part of the app.
- New endpoint `GET /api/v1/sound-banks/{id}`, **no sign-in**: `200 {url, expires_at, sha256, size_bytes}`, a presigned R2 GET for `sound-banks/<sha256>.sf2`, valid one hour. Answers `404` for an unknown id and `503` when storage is off, using the existing error shape.
- `contract/README.md`, `openapi.yaml` and the schema are updated. Fixtures: a catalog fixture with `sound_banks` that both sides parse.

### Server (`web/`)

- The handler looks the id up in the catalog and presigns the key. It never streams bytes.
- `list_instruments` and the other MCP tools are unchanged.
- `web/README.md` documents the `sound-banks/` prefix.

### Bucket

- Upload each bank once as `sound-banks/<sha256>.sf2`, `Content-Type: application/octet-stream`, then check the hash after upload.
- Keep each bank's source URL, version, sha256 and license in `contract/seed/SOUND_BANKS.md`.

### App (`ios-app/`)

- **Rendering.** A `SampleBank` actor holds one `AVAudioEngine` in offline manual-rendering mode with an `AVAudioUnitSampler`. It renders an `Expansion`'s note events to `[Float]` at 44.1 kHz. It reloads the instrument only when the bank file or preset changes, so a routine pays the load once per sound. The count-in click stays synthesized. `Synth.sampleRate` goes to 44.1 kHz.
- **Choice.** A device-local map from instrument id to bank id, in the App Group's `UserDefaults`, so intents and widgets that start playback see the same choice. Default: `builtin` for every sound.
- **Resolve at play time.** For each sound: the chosen bank, if its file is on the phone and has that program; else `builtin`; else the synth. Log every fallback. Never wait, never fail.
- **Downloads.** Settings → Sounds lists each bank with its name, size, license and a Download button. Ask the server for the URL, then download with a background `URLSession`, so it keeps going if the app is closed. Show progress. Check the sha256 and size, store the file in Application Support `SoundBanks/<id>.sf2`, and exclude it from backup. On failure, show a plain message and a Retry. Each downloaded bank has a Remove button; removing it sets any sound that used it back to built-in.
- **Picking.** Under the banks, one row per sound with a picker of "Built-in" plus each downloaded bank that has it, and a preview button that plays a short phrase.
- **Editor preview.** A preview button next to the "Sound" picker in the exercise editor plays the phrase with the singer's chosen bank for that sound.
- **Range tone.** The held tone in range settings uses the piano as chosen.
- **Credits.** Settings → Credits shows every bank's attribution and license text, with the built-in first.
- **Memory.** A 232 MB bank may cost several hundred MB of RAM once loaded. Measure peak memory while playing Salamander on a device or simulator. If loading fails or memory runs out, fall back to built-in for that sound, never crash.

### Docs

- `docs/spec.md`: replace the departure row and the line about the voices under "Built".

## Left to the builder

- The trim script and the exact presets in each bank, as long as every bank's `presets` map is right.
- Render-engine tuning: block size, gain per bank so banks play about equally loud, and warm-up.
- The download UI's look, within the copy rules (plain, short sentences).
- Tests. They must cover: fallback when the chosen bank is missing; a bank without the program; a sha mismatch rejecting a download; the endpoint's 200, 404 and 503; the catalog parsing on both sides; long held organ or pad notes sustaining; repeat renders matching.
