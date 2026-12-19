# Siren server

Go and SQLite. One handler serves the app's sync API (`/api/v1`, see `../contract/openapi.yaml`) and the MCP server Claude builds routines through (`/mcp`, OAuth 2.1).

It is a library, `web/siren`. In production the gnarhard server (repo `gnarhard/gnarhard`, Fly app `gnarhard`) imports it and serves it on `siren.gnarhard.com`. `cmd/siren` runs it on its own for development.

## Run it

From the repo root:

```sh
make web-run       # http://localhost:8080 with dev sign-in, database web/tmp/siren.db
make web-test
```

`SIREN_DEV_LOGIN=1` adds `POST /api/v1/auth/dev`, which signs in a fixed test singer without Apple. The simulator build of the app uses it. Never set it in production.

`cmd/siren` reads:

| Variable | Default | |
|---|---|---|
| `PORT` | 8080 | |
| `BASE_URL` | `http://localhost:$PORT` | Public origin; the OAuth issuer |
| `DATABASE_PATH` | `siren.db` | SQLite, WAL |
| `APPLE_AUDIENCES` | `com.gnarhard.siren` | Bundle IDs Sign in with Apple tokens may be for, comma-separated |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | | Cloudflare R2 for recorded cues. Without them, `/api/v1/blobs` answers 503 and everything else works |
| `R2_BUCKET` | `siren-audio` | |
| `R2_ENDPOINT` | | Override for tests or another S3-compatible store |

The seed library is compiled in from `../contract/seed` (package `github.com/gnarhard/siren/contract`), so the binary needs no files beside it.

## Layout

| Package | |
|---|---|
| `siren` | The public API: `Open(ctx, Options)`, `Handler()`, `Close()`. Runs the daily purge of records deleted 30+ days ago |
| `cmd/siren` | Config from the environment, for development |
| `internal/contract` | Record types, validation, pattern expansion, duration estimates, seed loading. Tested against `../contract/fixtures` |
| `internal/store` | SQLite: records keyed `(user_id, type, id)`, the change sequence, tokens, connect codes, blob index |
| `internal/api` | `/api/v1` handlers |
| `internal/mcpserver` | OAuth (connect codes from the app instead of a password) and the MCP tools |
| `internal/auth` | Sign in with Apple identity token checks |
| `internal/r2` | SigV4 presigned URLs, no SDK |
| `internal/midi` | Standard MIDI File writer |
| `internal/server` | Puts it all on one mux; the end-to-end tests live here |

## Connect Claude

1. In the app: Settings → Connect Claude. It shows a six-character code.
2. In Claude: Settings → Connectors → Add custom connector, URL `https://siren.gnarhard.com/mcp`.
3. Claude opens the sign-in page; type the code.

The MCP tools refuse ladders outside the singer's saved range, tempos over 200 bpm, and routines that open with grit. Everything Claude makes is marked `origin: claude` and syncs to the phone.

## Production (owner only)

The gnarhard server mounts Siren when `SIREN_URL` is set (see "Siren" in that repo's README). Its database is `/data/siren.db` on the `gnarhard_data` volume, and the R2 secrets are Fly secrets on the `gnarhard` app.

To ship a Siren server change: push it to `main` here, then in the gnarhard repo run `go get github.com/gnarhard/siren@main && go mod tidy`, and merge that the usual way (merging to `main` there deploys).

R2: the bucket `siren-audio` (Gnarhard account, no public access). Its API token "siren-audio read-write (siren server)" can read and write objects in that bucket only. The access key ID is the token's ID; the secret is the SHA-256 of the token's value.
