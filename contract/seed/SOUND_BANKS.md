# Sound banks

Where each SoundFont bank comes from, what it may be used for, and which presets play the five sounds. `catalog.json` `sound_banks` must match this file.

Each downloadable bank is stored once in the R2 bucket `ziren-audio` as `sound-banks/<sha256>.sf2`. The file is the original, byte for byte: the sha256 and size below are of the `.sf2` itself, not of any archive it came in.

The five sounds are the catalog's GM programs: 0 piano, 4 electric piano, 16 organ, 24 nylon guitar, 89 warm pad (soft synth). Presets are written `bank:preset`, read from each file's `phdr` chunk. Every bank below has its GM sounds on melodic bank 0 at the GM program number.

## builtin (in the app)

Not a download. Meant to ship in the app as `ios/Ziren/Resources/Sounds/Ziren.sf2`, cut down from MuseScore General v0.2 with `ios/scripts/trim_sf2.py`. The app plays it when the file is in the bundle and falls back to its synth when it isn't, so adding the file needs no code change.

| | |
|---|---|
| Source | MuseScore General v0.2 (see `musescore_general`) |
| Command | `python3 -I ios/scripts/trim_sf2.py MuseScore_General.sf2 ios/Ziren/Resources/Sounds/Ziren.sf2 0:0 0:4 0:16 0:24 0:89` |
| License | MIT (`ios/Ziren/Resources/Sounds/licenses/musescore_general.txt`) |
| Attribution | Instrument sounds from MuseScore General by Frank Wen, Michael Cowgill and S. Christian Collins. MIT license. |
| Presets | `0:0` Grand Piano, `0:4` Tine Electric Piano, `0:16` Drawbar Organ, `0:24` Nylon String Guitar, `0:89` Warm Pad |

**Status: blocked.** Trimmed to these five presets, the file is 106,617,862 bytes (101.7 MiB), over the 40 MiB limit. The Grand Piano alone is 100,402,738 bytes: it uses the AKAI "Splendid Grand" samples (94 MB of sample data, all four of the piano's instruments). Every other MuseScore General piano preset (`0:1`, `0:3`, `8:0`) uses the same samples. The other four sounds together are about 6.2 MB. The owner has to choose how to get under 40 MiB; layers were not dropped. Options, all MIT:

- Cut it from FluidR3 GM instead: all five presets come to 13,509,208 bytes.
- Keep MuseScore General for electric piano, organ, guitar and pad, and take the piano from FluidR3 GM.
- Drop piano velocity layers from MuseScore General.

Until then the app ships with no built-in bank, and a sound with no downloaded bank plays from the synth.

## musescore_general

| | |
|---|---|
| Name | MuseScore General |
| Source | https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General.sf2 (MuseScore's mirror; license in `MuseScore_General_License.md` next to it) |
| Version | 0.2 (13 May 2020; `VERSION` file says `0.2.0`; INFO `INAM` is `MuseScore_General v0.2`) |
| sha256 | `ee51d2c4b1525e70f19a45909c4fd7a2e26d91d115fa89dbf5a6bc413d8b9bf3` |
| Size | 215,614,036 bytes |
| License | MIT (FluidR3 by Frank Wen; FluidR3Mono by Michael Cowgill; MuseScore General by S. Christian Collins) |
| Attribution | MuseScore General by S. Christian Collins, based on FluidR3Mono by Michael Cowgill and FluidR3 by Frank Wen. Temple Blocks by Ethan Winer; Drumline Cymbals by Michael Schorsch. MIT license. |
| License text | `ios/Ziren/Resources/Sounds/licenses/musescore_general.txt` |
| Redistribution | Allowed. MIT permits copying and distributing, in an app or from our server, as long as the copyright and permission notice go with it. The license file also says its acknowledgements and copyright notices must be included in any derivative work, so the Credits screen shows the file in full. |

| GM | Preset | Name |
|---|---|---|
| 0 | `0:0` | Grand Piano |
| 4 | `0:4` | Tine Electric Piano |
| 16 | `0:16` | Drawbar Organ |
| 24 | `0:24` | Nylon String Guitar |
| 89 | `0:89` | Warm Pad |

Other presets at these program numbers: `8:0` Mellow Grand Piano, `128:0` Standard (drums); `8:4` Detuned Tine EP, `128:4` Standard 4; `8:16` Detuned Organ 1, `17:16` Drawbar Organ Expr., `18:16` Detuned Org. 1 Expr., `128:16` Power; `8:24` Ukulele, `128:24` Electronic; `17:89` Warm Pad Expr. The "Expr." presets take dynamics from CC2, not velocity, so they're not used.

## fluidr3_gm

| | |
|---|---|
| Name | FluidR3 GM |
| Source | Debian package `fluid-soundfont-gm` 3.1-6: https://deb.debian.org/debian/pool/main/f/fluid-soundfont/fluid-soundfont-gm_3.1-6_all.deb (sha256 of the `.deb`: `9965fbcc6acee17d6f72b685d28c7f968ec64eba14645445b476d5c6cc2eee4c`). The bank is `/usr/share/sounds/sf2/FluidR3_GM.sf2` inside it. License from `COPYING` in https://deb.debian.org/debian/pool/main/f/fluid-soundfont/fluid-soundfont_3.1.orig.tar.gz, the same text as the package's `copyright` file. |
| Version | Fluid Release 3 (upstream tarball 3.1, INFO `ICRD` Feb 24. 2008) |
| sha256 | `74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0` |
| Size | 148,398,306 bytes |
| License | MIT |
| Attribution | Fluid (R3) SoundFont, copyright (c) 2000-2002, 2008 Frank Wen. MIT license. |
| License text | `ios/Ziren/Resources/Sounds/licenses/fluidr3_gm.txt` |
| Redistribution | Allowed, with the copyright and permission notice. |

| GM | Preset | Name |
|---|---|---|
| 0 | `0:0` | Yamaha Grand Piano |
| 4 | `0:4` | Rhodes EP |
| 16 | `0:16` | DrawbarOrgan |
| 24 | `0:24` | Nylon String Guitar |
| 89 | `0:89` | Warm Pad |

Other presets at these program numbers: `128:0` Standard; `8:4` Detuned EP 1, `128:4` Standard 4; `8:16` Detuned Organ 1, `128:16` Power; `8:24` Ukulele, `128:24` Electronic.

## generaluser_gs

| | |
|---|---|
| Name | GeneralUser GS |
| Source | https://github.com/mrbumpy409/GeneralUser-GS (the author's repository), commit `684543d5e5efaef08d02be50dcda8d552478fa60`: https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/684543d5e5efaef08d02be50dcda8d552478fa60/GeneralUser-GS.sf2. License: `documentation/LICENSE.txt` at the same commit. Home page: https://www.schristiancollins.com/generaluser |
| Version | 2.0.3 (2026-02-22, per `documentation/CHANGELOG.md`; the file's INFO `INAM` still says `GeneralUser GS 2.0.3 BETA`) |
| sha256 | `9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe` |
| Size | 32,319,396 bytes |
| License | GeneralUser GS License v2.0 |
| Attribution | GeneralUser GS by S. Christian Collins. |
| License text | `ios/Ziren/Resources/Sounds/licenses/generaluser_gs.txt` |
| Redistribution | Allowed. The license says "Please feel free to use it in your software projects, and to modify the SoundFont bank or its packaging to suit your needs", and asks sites not to link to the author's download files but to "provide your own local copy instead", which is what serving it from our bucket does. Caveat, in the license itself: the author can't be 100% sure where every sample came from, though none came from commercial packages, and he has had no complaint since 2000. |

| GM | Preset | Name |
|---|---|---|
| 0 | `0:0` | Grand Piano |
| 4 | `0:4` | Tine Electric Piano |
| 16 | `0:16` | Tonewheel Organ |
| 24 | `0:24` | Nylon Guitar |
| 89 | `0:89` | Warm Pad |

Other presets at these program numbers: `11:0` Piano & Str.-Fade, `12:0` Bell Piano, `120:0` Standard 1 Kit, `128:0` Standard 1; `8:4` Chorused Tine EP, `11:4` Tine & FM EPs, `12:4` Bell Tine EP; `8:16` Detuned Tnwl. Organ, `11:16` Tonewheel Org noVel, `12:16` Detun Tnwl Org noVel, `120:16` Power Kit, `128:16` Power; `8:24` Ukulele, `120:24` Electronic Kit, `128:24` Electronic; `11:89` Solar Wind, `12:89` Solar Wind 2.

One sample header is slightly off: "Orchestra Hit-2xt" has its loop end one point past the sample end. It isn't used by any of the five presets.

## salamander_grand

| | |
|---|---|
| Name | Salamander Grand Piano |
| Source | FreePats SF2 build (assembled by roberto@zenvoid.org, per its readme): https://freepats.zenvoid.org/Piano/SalamanderGrandPiano/SalamanderGrandPiano-SF2-V3+20200602.tar.xz (310,397,984 bytes, sha256 `15edb061d7ba60d58332f72dba8f8ce40988048cc703f935e6320f37d650e213`), linked from https://freepats.zenvoid.org/Piano/acoustic-grand-piano.html. The bank is `SalamanderGrandPiano-V3+20200602.sf2` inside it, with `readme.txt`. The original samples (SFZ) are at https://archive.org/details/SalamanderGrandPianoV3. |
| Version | V3+20200602 SF2 |
| sha256 | `712d0e681efbe5203a8014e9b3e84168f1908c82f2f6fb13bd2c77d6d72c70b7` |
| Size | 1,266,462,334 bytes (1.18 GiB, 16-bit, 960 samples) |
| License | Creative Commons Attribution 3.0 Unported (CC BY 3.0) |
| Attribution | Salamander Grand Piano by Alexander Holm, CC BY 3.0 (https://creativecommons.org/licenses/by/3.0/). SF2 version by the FreePats project. |
| License text | `ios/Ziren/Resources/Sounds/licenses/salamander_grand.txt`: the archive's `readme.txt`, then the CC BY 3.0 legal code from https://creativecommons.org/licenses/by/3.0/legalcode.txt |
| Redistribution | Allowed. CC BY 3.0 lets anyone copy and redistribute the work, commercially too, if they credit the author and title, give the license or its URI with every copy, keep notices intact and add no terms or DRM that limit the recipient's rights. Serving the unchanged file from our bucket, with the license shown in Credits, meets that. It is a download, not part of the app bundle, so App Store DRM never wraps it. |

| GM | Preset | Name |
|---|---|---|
| 0 | `0:0` | Instrument |

The file has one preset, `0:0`, named "Instrument" (one instrument with 960 sample zones). It has no other sounds. Its INFO chunk carries no credit (`INAM` is "Sound Bank"), so the attribution must come from this file and Credits.

The file is 1.27 GB, not the 232 MB the design expected, and FreePats publishes no smaller SF2 of it. `AVAudioUnitSampler` doesn't load every sample. On a Mac it loaded in 0.55 s and rendered a C4 with a peak resident size of 229 MB. In the iOS simulator, rendering a 22-second exercise through it took the test process from about 130 MB to a peak footprint of 249 MB, so about 120 MB for the bank. Measure again on an iPhone. The app keeps at most two banks loaded.

Loaded as it is, the preset plays silence from G#4 to E6 (MIDI 68–88): `AVAudioUnitSampler` keeps 256 zones of a preset and this one has 960 (see "The sampler's zone limit" below). The app cuts it into four parts by key, and then all 88 keys play.

## salamander_lite

| | |
|---|---|
| Name | Salamander Lite |
| Source | `salamander_grand` above (sha256 `712d0e681efbe5203a8014e9b3e84168f1908c82f2f6fb13bd2c77d6d72c70b7`), cut down by Ziren |
| Command | `python3 -I ios/scripts/trim_sf2.py --layers 4 --comment "Salamander Lite: Salamander Grand Piano V3+20200602 SF2 (FreePats) cut to 4 velocity layers for Ziren. CC BY 3.0, Alexander Holm." SalamanderGrandPiano-V3+20200602.sf2 salamander_lite.sf2 0:0` |
| sha256 | `d82f924c05d18d30016f285b5f7ed774219e3e34d4d9fc9c9f652923318c132d` |
| Size | 312,849,848 bytes (298 MiB, 16-bit, 240 samples) |
| License | Creative Commons Attribution 3.0 Unported (CC BY 3.0) |
| Attribution | Salamander Grand Piano by Alexander Holm, CC BY 3.0 (https://creativecommons.org/licenses/by/3.0/). SF2 version by the FreePats project. Cut to 4 velocity layers for Ziren. |
| License text | `ios/Ziren/Resources/Sounds/licenses/salamander_lite.txt`: a note saying what Ziren changed, then `salamander_grand.txt` unchanged |
| Redistribution | Allowed, as for `salamander_grand`. CC BY 3.0 permits adaptations; the attribution and license text say it was changed and how. |

| GM | Preset | Name |
|---|---|---|
| 0 | `0:0` | Instrument |

Why it exists: the full bank is 1.27 GB, a lot to download and keep for a warm-up. It was first made because the full bank played silence from G#4 up, which was then put down to its size; the cause was the sampler's zone limit (below), and the app now plays both. `--layers 4` keeps, in each of the 30 key ranges, layers 1, 6, 11 and 16 of 16 (velocities 1–26, 27–50, 51–88, 89–127 at middle C), so the app's lead-in notes (velocity 80) and sung notes (96) still use different samples. Its 240 zones are under the limit. Checked through `SampleBank` in the iOS 27.3 simulator: all 88 keys, MIDI 21–108, play. Not yet measured on an iPhone.

## The sampler's zone limit

`AVAudioUnitSampler` keeps at most 256 zones of one preset in a layer (zones that share their settings land in one layer). A preset with more loads without an error. The zones past the limit then play silence, or play the wrong samples and can read outside them and crash. Found on a Mac and in the iOS 27.3 simulator with a made-up bank: 320 one-sample zones in a preset, and zones 256–319 are silent.

It counts every zone of every instrument the preset names, including zones no note can reach because the preset's key or velocity range shuts them out.

| Bank | Preset | Zones | Loaded as it is |
|---|---|---|---|
| `salamander_grand` | `0:0` | 960 (left and right, 16 layers, 30 key ranges) | Left channel silent for MIDI 68–88. The app renders in mono from the left, so those keys were silent. |
| `generaluser_gs` | `0:0` | 1,056, of which 200 can sound | Wrong samples from about MIDI 40 up, several times too loud; the probe crashed inside the sampler at MIDI 65. |
| `musescore_general` | `0:0` | 612 | Every key plays, and matches the cut version within 0.5 dB at velocities 80, 96 and 100. |
| `fluidr3_gm` | `0:0` | 360 | The same. |

The other presets the catalog uses are under 256 zones. Many presets it doesn't use are over.

What the app does (`ios/Ziren/Playback/SoundFontSplit.swift`): for a preset over the limit it drops the zones no note can reach and cuts the rest by key into parts of at most 256 zones. The parts are written as presets of a copy of the bank, in Caches. The copy is an APFS clone with only its last list (`pdta`) rewritten, so it shares the samples and costs a few kilobytes. `SampleBank` loads each part into its own sampler and sends each note to the part that holds its key. Copies are deleted with their bank, and made again when missing.

Checked through `SampleBank` in the iOS 27.3 simulator: all 88 keys of all four pianos play. Not yet heard on an iPhone.
