# Ziren server

Go and SQLite. One handler serves the app's sync API (`/api/v1`, see `../contract/openapi.yaml`) and the MCP server Claude builds routines through (`/mcp`, OAuth 2.1).

It is a library, `web/ziren`. In production the gnarhard server (repo `gnarhard/gnarhard`, Fly app `gnarhard`) imports it and serves it on `ziren.gnarhard.com`. `cmd/ziren` runs it on its own for development.

## Run it

From the repo root:

```sh
make web-run       # http://localhost:8080 with dev sign-in, database web/tmp/ziren.db
make web-test
```

`ZIREN_DEV_LOGIN=1` adds `POST /api/v1/auth/dev`, which signs in a fixed test singer without Apple. The simulator build of the app uses it. Never set it in production.

`make web-demo` runs the same server on its own database, `web/tmp/demo.db`, with four more test singers who share packs in Discover (`scripts/demo_singers.py`), to show reporting and blocking. `POST /api/v1/auth/dev?singer=<name>` signs in any other test singer.

`cmd/ziren` reads:

| Variable | Default | |
|---|---|---|
| `PORT` | 8080 | |
| `BASE_URL` | `http://localhost:$PORT` | Public origin; the OAuth issuer |
| `DATABASE_PATH` | `ziren.db` | SQLite, WAL |
| `APPLE_AUDIENCES` | `com.gnarhard.ziren` | Bundle IDs Sign in with Apple tokens may be for, comma-separated |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | | A Sign in with Apple key; the last is the text of its `.p8` file. Without it, deleting an account doesn't end its link with Apple |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | | Cloudflare R2 for recorded cues. Without them, `/api/v1/blobs` answers 503 and everything else works |
| `R2_BUCKET` | `ziren-audio` | |
| `SUPPORT_EMAIL` | | Contact shown on `/privacy` and `/support`. Without it they point to the App Store page |
| `R2_ENDPOINT` | | Override for tests or another S3-compatible store |

With `ZIREN_DEV_LOGIN=1`, sign-in emails are printed to the console instead of sent. Without it `cmd/ziren` has no mailer, and signing in by email answers 503.

`cmd/ziren` sends no alerts when a pack is reported. A server that mounts package `ziren` sets `Options.Alert` to get them, `Options.Mail` to send sign-in emails, and `Options.ReviewEmail` and `ReviewCode` for App Review's account.

The seed library is compiled in from `../contract/seed` (package `github.com/gnarhard/ziren/contract`), so the binary needs no files beside it.

## Website

`/` is Ziren's home page, next to `/support` and `/privacy`. It lives in `internal/server/home.html`, and `DESIGN.md` says how it should look. The routines, their drawings, and the exercise the hero plays all come from `contract/seed/library.json`. The questions are in `home.go`, once for the page and for search engines. `appStoreURL` there turns "Coming soon" into a link. `scripts/webfont.mjs` makes the web fonts from the app's fonts.

## Layout

| Package | |
|---|---|
| `ziren` | The public API: `Open(ctx, Options)`, `Handler()`, `Close()`. Runs the daily purge of records deleted 30+ days ago and of deleted accounts' files |
| `cmd/ziren` | Config from the environment, for development |
| `internal/contract` | Record types, validation, pattern expansion, duration estimates, seed loading. Tested against `../contract/fixtures` |
| `internal/store` | SQLite: records keyed `(user_id, type, id)`, the change sequence, tokens, connect codes, blob index |
| `internal/api` | `/api/v1` handlers |
| `internal/mcpserver` | OAuth (connect codes from the app instead of a password) and the MCP tools |
| `internal/auth` | Sign in with Apple: identity token checks, and revoking tokens when an account is deleted |
| `internal/r2` | SigV4 presigned URLs, no SDK |
| `internal/midi` | Standard MIDI File writer |
| `internal/server` | Puts it all on one mux; the end-to-end tests live here |

## Connect Claude

1. In the app: Settings → Connect Claude. It shows a six-character code.
2. In Claude: Settings → Connectors → Add custom connector, URL `https://ziren.gnarhard.com/mcp`.
3. Claude opens the sign-in page; type the code.

The MCP tools refuse ladders outside the singer's saved range, tempos over 200 bpm, and routines that open with grit. Everything Claude makes is marked `origin: claude` and syncs to the phone.

## Production (owner only)

The gnarhard server mounts Ziren when `ZIREN_URL` is set (see "Ziren" in that repo's README). Its database is `/data/ziren.db` on the `gnarhard_data` volume, and the R2 secrets are Fly secrets on the `gnarhard` app.

To ship a Ziren server change: push it to `main` here, then in the gnarhard repo run `go get github.com/gnarhard/ziren@main && go mod tidy`, and merge that the usual way (merging to `main` there deploys).

R2: the bucket `ziren-audio` (Gnarhard account, no public access). Its API token "ziren-audio read-write (ziren server)" can read and write objects in that bucket only. The access key ID is the token's ID; the secret is the SHA-256 of the token's value.

What's in the bucket:

| Prefix | Holds | Written by |
| --- | --- | --- |
| `users/<user id>/blobs/<sha256>.m4a` | Each singer's recorded cues | The app, through presigned PUTs from `POST /api/v1/blobs` |
| `sound-banks/<sha256>.sf2` | The downloadable SoundFont banks in `contract/seed/catalog.json` `sound_banks`, byte for byte as `contract/seed/SOUND_BANKS.md` describes them | The owner, by hand: `rclone copyto <file> gnarhard:ziren-audio/sound-banks/<sha256>.sf2`, then `rclone hashsum sha256` to check. The server only signs GETs for them (`GET /api/v1/sound-banks/{id}`) |
