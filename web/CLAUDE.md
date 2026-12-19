# web/: Siren's Go server

Read the root CLAUDE.md and `../contract/README.md` first.

- Standard library first. The only dependencies are the MCP SDK, modernc SQLite (no cgo) and google/uuid. Ask before adding one.
- `internal/contract` mirrors `../contract/schema`. Change the schema, then the Go types, then the Swift ones, in one commit.
- Every query filters by `user_id`. A test in `internal/store` proves singers can't see each other's records; keep it passing.
- Errors to the app use `api.Error(w, status, code, message)`: the code is stable, the message is for people.
- MCP tools return refusals as tool errors (`refuse(...)`) with what to do instead, so Claude can fix the call. Guardrails live in the tools, not in the instructions text.
- `go vet ./... && go test ./...` before calling anything done. The end-to-end tests in `internal/server` run the real mux.
- Don't deploy, set Fly secrets or touch the R2 bucket unless the owner asks.
