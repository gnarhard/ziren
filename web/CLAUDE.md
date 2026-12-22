# web/: Ziren's Go server

Read the root CLAUDE.md and `../contract/README.md` first.

- Standard library first. The only dependencies are the MCP SDK, modernc SQLite (no cgo) and google/uuid. Ask before adding one.
- `internal/contract` mirrors `../contract/schema`. Change the schema, then the Go types, then the Swift ones, in one commit.
- Every query filters by `user_id`, except `store.Discover`, which reads only shared packs and strips who owns them down to a display name and an opaque key, and its moderation (`store/moderation.go`), which only the report endpoint, the alerts and `/moderation` use. A test in `internal/store` proves singers can't see each other's records; keep it passing.
- Errors to the app use `api.Error(w, status, code, message)`: the code is stable, the message is for people.
- MCP tools return refusals as tool errors (`refuse(...)`) with what to do instead, so Claude can fix the call. Guardrails live in the tools, not in the instructions text.
- `go vet ./... && go test ./...` before calling anything done. The end-to-end tests in `internal/server` run the real mux.
- `ziren` is the only public package; everything else stays under `internal/`. The gnarhard server depends on `ziren.Options`, so change it with care.
- Ziren runs on the same machine as the owner's private notes vault. Never read files outside `Options.DatabasePath`, and never log tokens, codes or audio URLs.
- Don't deploy, set Fly secrets or touch the R2 bucket unless the owner asks.
