# Siren server

Go and SQLite. One binary serves the app's sync API (`/api/v1`, see `../contract/openapi.yaml`) and the MCP server Claude builds routines through (`/mcp`, OAuth 2.1).

## Run it

```sh
SIREN_DEV_LOGIN=1 go run ./cmd/siren        # http://localhost:8080, database siren.db
go test ./...
```

`SIREN_DEV_LOGIN=1` adds `POST /api/v1/auth/dev`, which signs in a fixed test singer without Apple. The simulator build of the app uses it. Never set it in production.

| Variable | Default | |
|---|---|---|
| `PORT` | 8080 | |
| `BASE_URL` | `http://localhost:$PORT` | Public origin; the OAuth issuer |
| `DATABASE_PATH` | `siren.db` | SQLite, WAL |
| `CONTRACT_DIR` | `../contract` | The server reads `seed/` from here |
| `APPLE_AUDIENCES` | `com.gnarhard.siren` | Bundle IDs Sign in with Apple tokens may be for, comma-separated |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` | | Cloudflare R2 for recorded cues. Without them, `/api/v1/blobs` answers 503 and everything else works |
| `R2_BUCKET` | `siren-audio` | |
| `R2_ENDPOINT` | | Override for tests or another S3-compatible store |

## Layout

| Package | |
|---|---|
| `cmd/siren` | Config from the environment, the daily purge of records deleted 30+ days ago |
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
2. In Claude: Settings → Connectors → Add custom connector, URL `https://siren.fly.dev/mcp`.
3. Claude opens the sign-in page; type the code.

The MCP tools refuse ladders outside the singer's saved range, tempos over 200 bpm, and routines that open with grit. Everything Claude makes is marked `origin: claude` and syncs to the phone.

## Deploy (owner only)

Not deployed yet. First time, from the repo root:

```sh
fly apps create siren
fly volumes create siren_data --app siren --region dfw --size 1
fly secrets set --app siren R2_ACCOUNT_ID=… R2_ACCESS_KEY_ID=… R2_SECRET_ACCESS_KEY=…
fly deploy . --config web/fly.toml --dockerfile web/Dockerfile
```

R2: make the bucket `siren-audio` with no public access, and an API token with Object Read & Write on that bucket only.
