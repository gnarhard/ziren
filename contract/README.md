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
| `fixtures/discover/*.json` | A Discover answer, as the app reads it |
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
| `pack` | name, color, sort, owner_id, owner_name, shared | Groups routines (e.g. "Adelitas Way tour", "Solo") |
| `routine` | pack_id, name, description, kind, target_minutes, widget_pinned, origin, **steps[]** | Steps are embedded and ordered; a routine is one sync unit |
| `exercise` | name, category, tags, instrument_id, origin, **pattern**, **media**, **instructions**, **cue** | All embedded; an exercise is one sync unit. It needs at least one of pattern, media and instructions |
| `settings` | vocal_low, vocal_high, voice_id, speech_rate | One per singer, `id` is always `00000000-0000-0000-0000-000000000000` |

Deviation from the original spec, on purpose: Pattern, Cue and RoutineStep are not separate records. Each only ever belongs to one parent, and embedding them means an edit is one write and last-write-wins never splits a routine from its steps.

A pack's `owner_id` and `owner_name` are set by the server on every pull: the singer's own user ID and the display name from `PATCH /api/v1/me` (null until they set one). The server ignores them on push. For now every pack belongs to the singer who holds it.

A pack's `shared` (default false) says its owner offers it in Discover. It is the owner's to set and syncs like any other field. Packs are free: a pack has no price. See Discover below.

A routine's `description` is one or two plain sentences, at most 280 characters, or null when empty.

`origin` is `seed`, `user` or `claude`. The app shows "from Claude" on `claude` records until the singer edits one (the app then sets `user`) or taps Keep.

`category` is one of `scale`, `arpeggio`, `lip_trill`, `siren`, `sustain`, `staccato`, `grit`, `other`.

`kind` (routine) is one of `quick`, `giggable`, `full`, `custom`. Singers see `giggable` as "Aggressive".

## Exercise parts

An exercise is any mix of three parts, and needs at least one. A part that is absent or `null` is not there.

- `pattern`: the piano ladder below.
- `media`: one audio or video file the singer picked on the phone.

  ```json
  {"sha256": "…", "kind": "video", "content_type": "video/mp4", "size_bytes": 1048576, "duration_ms": 42000, "name": "Jaw release.mov"}
  ```

  - `kind` is `audio` (content type `audio/mp4`, AAC in `.m4a`) or `video` (`video/mp4`, H.264 in `.mp4`, at most 960×540). The phone converts every import to these before upload.
  - `size_bytes` is at most 25 MB for audio and 200 MB for video. `duration_ms` is from 1 to 1 800 000.
  - `name` is the file's original name, at most 120 characters, for display.
  - The file syncs through `/api/v1/blobs` like a recorded cue. Claude can't set or change `media`.
- `instructions`: `{"text": "…", "read_aloud": false}`. `text` is 1 to 1000 characters and shows in the player. With `read_aloud` true the phone speaks it after the cue.

`instrument_id` is required even when there is no pattern, so a pattern switched back on has a sound.

### How a step plays

1. The cue, then 0.4 s.
2. The instructions read aloud, if `read_aloud` is true, then 0.4 s.
3. The body, `repeat_count` times with 0.6 s between passes. The body is the media's sound, then the pattern; when there are both, 0.6 s between them. A video's picture plays muted, in step with its sound.
4. 0.6 s, then the next step. A step's `rest_seconds` is not played: steps run back to back. The field stays in the schema so older routines still validate, and Claude's tools no longer set it.

A step whose exercise has instructions and no pattern or media is **text-only**: after its cue and read-aloud it waits until the singer taps Next. It never moves on by itself. Steps with instructions and a pattern or media show the text and carry on.

Media that isn't on the phone yet is left out of the step; nothing is fetched at play time.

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
   - If `prelude` is `root`: a `note` event at `k` from `t` for `prelude_beats × gate`, velocity 96, as loud as the notes that follow. If `fifth`: two `note` events at `k` and `k+7`. If `triad`: three at `k`, `k+4`, `k+7`. All with the same timing. Then `t += prelude_beats` (unless `prelude` is `none`).
   - For each note: if `offset` is not null, a `note` event at `k + offset` from `t` for `beats × gate`, velocity 96. Then `t += beats`.
   - If this is not the last key: `t += rest_beats`.
5. **Total.** `total_beats = t`. Seconds are `beats × 60 / tempo_bpm`.

Events are ordered by `start`, then by `midi` ascending. Times are rounded to 6 decimal places before comparing in tests.

A routine step can override `tempo_bpm`, `ladder.start` and `ladder.end`; overrides apply before expansion, and are ignored when the exercise has no pattern.

### Duration estimate

- Exercise pattern: `total_beats × 60 / tempo_bpm` seconds, or 0 with no pattern.
- Media: `duration_ms / 1000`, or 0 with no media.
- Cue: `0.6 + 0.35 × words` seconds, where words are whitespace-separated in the cue text. A recorded cue uses its real length when known.
- Read-aloud: the same word formula on the instructions text when `read_aloud` is true, else 0.
- Step: `cue + read_aloud + (media + pattern) × repeat_count`. A text-only step is `cue + read_aloud`: the time the singer spends on it isn't known. `rest_seconds` is left out, since it isn't played.
- Routine: the sum of its steps.

## Sync

`GET /api/v1/sync?since=<cursor>` returns every record changed after the cursor, deletes included, oldest first, at most 500 per page with `has_more`. A missing cursor means everything. `POST /api/v1/sync` sends local changes and says how many were accepted and which were refused. It returns no cursor: the app keeps the cursor from its last pull, so it never skips another device's changes. Its own pushed records come back on the next pull, which is harmless.

- Cursors are opaque strings made from the server's change sequence, never from clocks.
- **Conflicts:** a pushed record replaces the stored one if its `updated_at` is the same or newer. An older one is refused and listed in `rejected` with the server's copy, which the app then takes. This is last-write-wins per record, with a guard against an offline phone clobbering a newer edit from Claude.
- The app pushes only records it marked dirty. Seeded records start clean, so reinstalling never overwrites server edits.
- Pull, then push, then pull again if the push returned anything rejected.

## Discover

`GET /api/v1/discover` lists every shared pack that has a routine, newest `updated_at` first, at most 100, each with its routines and the exercises they play. It needs no sign-in and answers everyone the same: the singer's own packs are in the list like any other, and nothing marks them. The app shows it that way too.

An entry's `id` is the server's own, not the pack's record ID, since two singers can hold the same seed pack. It never carries a user ID, a recording's or file's hash, or a file's name. The order and IDs don't depend on who asks.

`owner_key` is the server's opaque name for the pack's singer, the same on all their packs and stable over time. It is what the app blocks by. It is not the user ID and works nowhere else.

**Reporting.** `POST /api/v1/discover/{id}/reports` with `{"reason": "…"}` needs no sign-in and answers 204. `reason` is `offensive`, `harmful` (could hurt a voice), `spam`, `copied`, or `blocked`. The server counts reports per pack and reason and stores nothing about who sent them. A pack that isn't listed answers 404 `not_listed`. A report hides nothing by itself: a moderator takes the pack down or keeps it.

**Blocking.** The phone keeps the list of blocked singers and leaves their packs out of what it shows, signed in or not. The server's answer stays the same for everyone and never learns who blocked whom. Blocking also sends a `blocked` report for the pack it was done from, so a moderator sees it. A block works without a signal; its report is then lost.

**What is never listed.** Packs a moderator took down, packs of a singer a moderator stopped from sharing, and packs whose names or texts contain a word on the server's list of slurs and crude words. The owner's library is untouched and still says `shared`.

## Signing in

With Apple, or with an email address. Both end in the same tokens, and everything after that is the same. The two kinds of account stay apart, even for one address.

**By email.** `POST /api/v1/auth/email` with `{"email": "…"}` mails a link and a six-digit code, and answers `{request, expires_in}`. `POST /api/v1/auth/email/verify` with `{"request": "…", "code": "123456"}` answers tokens.

- `request` is a secret for the phone that asked. The app keeps it until it signs in or `expires_in` passes. A code or link is no use without it.
- A code works once, for 10 minutes, and dies after five wrong tries.
- The link is `https://ziren.gnarhard.com/signin#<code>`. iPhones open it in the app. In a browser, the page shows the code and a button to `ziren://signin/<code>`. The app reads the code from either. Opening the page changes nothing.
- An inbox gets at most 10 emails a day, and 5 of them asked for from one internet address. There are also limits for each internet address and for everyone together.

| Status | Code | |
|---|---|---|
| 400 | `bad_email` | Not an email address |
| 429 | `too_many` | A limit was reached |
| 503 | `email_unavailable` | The email couldn't be sent |
| 401 | `bad_code` | Wrong; try again |
| 401 | `code_expired` | Old, used, or tried too often; ask for a new email |

`GET /api/v1/me` gives the address in `email`, or null for an Apple account.

## Deleting the account

`DELETE /api/v1/me` erases the singer: records, sign-ins on every device, Claude's connections, connect codes and files. The server also revokes the singer's Apple token, using the `authorization_code` the app sent when they signed in; if Apple is down it tries again every day. It can't be undone, and signing in again makes a new singer with a new user ID. A code still waiting in an email stops working.

The phone keeps its routines. After a 204 the app forgets its tokens, cursor, display name and list of uploaded files, takes its packs' `owner_id` off, and marks every record dirty, so signing in later backs the whole library up again. Other devices find out when their token is refused; they sign out and keep what they have.

## Audio

Cue recordings and exercise audio are AAC in `.m4a`; exercise video is H.264 in `.mp4`. All are addressed by lowercase hex SHA-256. Audio uploads are at most 25 MB, video at most 200 MB. `POST /api/v1/blobs` returns a presigned PUT URL for Cloudflare R2 (or `exists: true` if the server already has it); `GET /api/v1/blobs/{sha256}` returns a presigned GET URL. A cue points at its audio with `audio_sha256`. Generated speech never leaves the phone.

## Sound banks

The app plays each sound (`instruments` in the catalog) from a SoundFont bank. One small bank is built into the app; it is not in the catalog. The singer can download others: `sound_banks` in `seed/catalog.json` lists them, and `seed/SOUND_BANKS.md` records where each comes from.

Each entry has `id`, `name`, `license`, `attribution`, `size_bytes`, `sha256` (of the `.sf2` file) and `presets`, which maps a GM program number, written as a string, to the `{bank, preset}` that plays it. A bank only plays the sounds it has a preset for (Salamander Grand Piano has only the piano), and every program it maps must be one a catalog sound plays.

The file is in R2 at `sound-banks/<sha256>.sf2`. `GET /api/v1/sound-banks/{id}` needs no sign-in and returns `{url, expires_at, sha256, size_bytes}`: a presigned GET URL good for one hour. It answers 404 for an id not in the catalog and 503 when the server has no storage. The app checks the size and sha256 of what it downloads and throws the file away if either is wrong.

When a sound can't play from the chosen bank (not downloaded, no preset for the program, or it fails to load), the app plays it from the built-in bank, and failing that from its own synth.

## Connecting Claude

The MCP endpoint is `/mcp`, OAuth 2.1 with PKCE and dynamic client registration. The authorize page asks for a six-character code the singer gets from the app (Settings → Connect Claude, valid 10 minutes, one use). That ties the Claude connector to the singer's account without a web sign-in.
