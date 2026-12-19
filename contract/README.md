# The contract

Everything the Go server (`web/`) and the iOS app (`ios/`) must agree on lives here. Neither side may change a shape, a rule or a number in this folder without changing the other side in the same commit.

| File | What it fixes |
| --- | --- |
| `openapi.yaml` | Every HTTP endpoint the app calls, with request and response bodies |
| `schema/records.schema.json` | The records that sync (JSON Schema 2020-12); `openapi.yaml` points at them |
| `seed/catalog.json` | Shared, read-only catalog: instruments, pattern templates and downloadable sound banks |
| `seed/SOUND_BANKS.md` | Where each sound bank comes from: source, version, sha256, size, licence and presets |
| `seed/library.json` | The starting routines and exercises, transcribed from "vocal warmups v12" |
| `fixtures/expansion/*.json` | Golden cases for pattern expansion: a pattern in, exact note events out |
| `fixtures/sync/*.json` | Golden sync scenarios: pushes and pulls in order, with what each must return |
| `fixtures/sound_banks/*.json` | A sound bank download answer, as the app reads it |

Both test suites read these files directly: `web/` from `../contract`, `ios/` as bundled test resources. If a fixture changes, both suites must still pass.

## Wire rules

- JSON, UTF-8, `snake_case` keys. Unknown keys are ignored on read. New fields are always optional with a default, so an older app that drops one loses nothing it needed.
- IDs are lowercase UUID strings made by whoever creates the record (usually the phone). The server keys every row by `(user_id, type, id)`, so the same seed ID can exist once per singer.
- Times are RFC 3339 UTC with milliseconds: `2026-12-18T21:46:59.123Z`.
- Absent and `null` mean the same thing.
- Every synced record has `id`, `updated_at` and `deleted_at` (null unless deleted). Deletes are soft; the server purges after 30 days.
- Errors: `{"error": {"code": "snake_case_code", "message": "Human sentence."}}` with a 4xx or 5xx status.
- All API paths start with `/api/v1`. Until the app ships in the App Store, `v1` may change in place; after that, a breaking change means `/api/v2`.

## Records

| Record | Holds | Notes |
| --- | --- | --- |
| `pack` | name, color, sort, owner_id, owner_name, shared, price_cents | Groups routines (e.g. "Adelitas Way tour", "Solo") |
| `routine` | pack_id, name, description, kind, target_minutes, widget_pinned, origin, **steps[]** | Steps are embedded and ordered; a routine is one sync unit |
| `exercise` | name, category, tags, instrument_id, origin, **pattern**, **cue** | Pattern and cue are embedded; an exercise is one sync unit |
| `settings` | vocal_low, vocal_high, voice_id, speech_rate | One per singer, `id` is always `00000000-0000-0000-0000-000000000000` |

Deviation from the original spec, on purpose: Pattern, Cue and RoutineStep are not separate records. Each only ever belongs to one parent, and embedding them means an edit is one write and last-write-wins never splits a routine from its steps.

A pack's `owner_id` and `owner_name` are set by the server on every pull: the singer's own user ID and the display name from `PATCH /api/v1/me` (null until they set one). The server ignores them on push. For now every pack belongs to the singer who holds it.

A pack's `shared` (default false) says its owner offers it in Discover, and `price_cents` (0 to 9999, US cents; null or absent means free) is what they ask for it. The price is a placeholder: nothing is charged, and Discover doesn't list packs yet. Both are the owner's to set and sync like any other field.

A routine's `description` is one or two plain sentences, at most 280 characters, or null when empty.

`origin` is `seed`, `user` or `claude`. The app shows "from Claude" on `claude` records until the singer edits one (the app then sets `user`) or taps Keep.

`category` is one of `scale`, `arpeggio`, `lip_trill`, `siren`, `sustain`, `staccato`, `grit`, `other`.

`kind` (routine) is one of `quick`, `giggable`, `full`, `custom`.

## Patterns

A pattern is a short melody that repeats once per key on a ladder of keys.

```json
{
  "notes": [{"offset": 0, "beats": 1}, {"offset": 4, "beats": 1}, {"offset": 7, "beats": 2}, {"offset": null, "beats": 1}],
  "tempo_bpm": 120,
  "ladder": {"start": 48, "end": 55, "step": 1, "direction": "up"},
  "count_in": 0,
  "prelude": "triad",
  "prelude_beats": 2,
  "rest_beats": 1,
  "gate": 0.95
}
```

- `offset` is semitones above the current key's root; `null` is a rest. The app shows offsets as scale degrees, but stores semitones so no mode is ever implied.
- `ladder.start` and `ladder.end` are MIDI note numbers (60 = C4) for the root of the first and last key. `direction` is `up`, `down` or `up_down`.
- `prelude` is what the piano plays before each key: `none`, `root` (the root note), `fifth` (root and fifth, the open chord the source recording uses) or `triad` (root, major third, fifth).
- `gate` is how much of each note's beats it sounds, 0 to 1.

### Expansion (the algorithm both sides implement)

1. **Keys.** `up`: `start, start+step, …` while `≤ end`. `down`: `start, start-step, …` while `≥ end`. `up_down`: the `up` list, then the same list reversed without its last element (`48,49,50` → `48,49,50,49,48`). `step` is at least 1. A ladder with no keys is invalid.
2. **Clock.** Time `t` is in beats from 0.
3. **Count-in.** For `i` in `0 ..< count_in`: a `click` event at `t = i` lasting `0.5` beats, velocity 80. Then `t = count_in`.
4. **Each key `k`, in order:**
   - If `prelude` is `root`: a `note` event at `k` from `t` for `prelude_beats × gate`, velocity 80. If `fifth`: two `note` events at `k` and `k+7`. If `triad`: three at `k`, `k+4`, `k+7`. All with the same timing. Then `t += prelude_beats` (unless `prelude` is `none`).
   - For each note: if `offset` is not null, a `note` event at `k + offset` from `t` for `beats × gate`, velocity 96. Then `t += beats`.
   - If this is not the last key: `t += rest_beats`.
5. **Total.** `total_beats = t`. Seconds are `beats × 60 / tempo_bpm`.

Events are ordered by `start`, then by `midi` ascending. Times are rounded to 6 decimal places before comparing in tests.

A routine step can override `tempo_bpm`, `ladder.start` and `ladder.end`; overrides apply before expansion.

### Duration estimate

- Exercise: `total_beats × 60 / tempo_bpm` seconds.
- Cue: `0.6 + 0.35 × words` seconds, where words are whitespace-separated in the cue text. A recorded cue uses its real length when known.
- Step: `cue + exercise × repeat_count + rest_seconds`.
- Routine: the sum of its steps.

## Sync

`GET /api/v1/sync?since=<cursor>` returns every record changed after the cursor, deletes included, oldest first, at most 500 per page with `has_more`. A missing cursor means everything. `POST /api/v1/sync` sends local changes and says how many were accepted and which were refused. It returns no cursor: the app keeps the cursor from its last pull, so it never skips another device's changes. Its own pushed records come back on the next pull, which is harmless.

- Cursors are opaque strings made from the server's change sequence, never from clocks.
- **Conflicts:** a pushed record replaces the stored one if its `updated_at` is the same or newer. An older one is refused and listed in `rejected` with the server's copy, which the app then takes. This is last-write-wins per record, with a guard against an offline phone clobbering a newer edit from Claude.
- The app pushes only records it marked dirty. Seeded records start clean, so reinstalling never overwrites server edits.
- Pull, then push, then pull again if the push returned anything rejected.

## Audio

Cue recordings are AAC in `.m4a`, addressed by lowercase hex SHA-256. `POST /api/v1/blobs` returns a presigned PUT URL for Cloudflare R2 (or `exists: true` if the server already has it); `GET /api/v1/blobs/{sha256}` returns a presigned GET URL. A cue points at its audio with `audio_sha256`. Generated speech never leaves the phone.

## Sound banks

The app plays each sound (`instruments` in the catalog) from a SoundFont bank. One small bank is built into the app; it is not in the catalog. The singer can download others: `sound_banks` in `seed/catalog.json` lists them, and `seed/SOUND_BANKS.md` records where each comes from.

Each entry has `id`, `name`, `license`, `attribution`, `size_bytes`, `sha256` (of the `.sf2` file) and `presets`, which maps a GM program number, written as a string, to the `{bank, preset}` that plays it. A bank only plays the sounds it has a preset for (Salamander Grand Piano has only the piano), and every program it maps must be one a catalog sound plays.

The file is in R2 at `sound-banks/<sha256>.sf2`. `GET /api/v1/sound-banks/{id}` needs no sign-in and returns `{url, expires_at, sha256, size_bytes}`: a presigned GET URL good for one hour. It answers 404 for an id not in the catalog and 503 when the server has no storage. The app checks the size and sha256 of what it downloads and throws the file away if either is wrong.

When a sound can't play from the chosen bank (not downloaded, no preset for the program, or it fails to load), the app plays it from the built-in bank, and failing that from its own synth.

## Connecting Claude

The MCP endpoint is `/mcp`, OAuth 2.1 with PKCE and dynamic client registration. The authorize page asks for a six-character code the singer gets from the app (Settings → Connect Claude, valid 10 minutes, one use). That ties the Claude connector to the singer's account without a web sign-in.
