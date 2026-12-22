# Ziren: rules for every change

Ziren is a vocal warm-up app: a native iOS app (`ios/`) that plays routines hands-free, and a Go server (`web/`) that syncs them and lets Claude build them over MCP. `docs/spec.md` says what we're building; `contract/` says exactly how the two halves talk.

These rules apply to the whole repo. `web/CLAUDE.md` and `ios/CLAUDE.md` add rules for each side.

## Layout

```
contract/   the shared truth: API, record schemas, seed library, golden fixtures
docs/       spec and decisions
web/        Go server: API, sync, R2 audio, MCP for Claude (SQLite; runs inside the gnarhard server)
ios/        SwiftUI app, widgets and App Intents (XcodeGen project)
```

## The contract comes first

1. A change that crosses the wire (a field, an endpoint, a rule like the expansion algorithm or the conflict rule) starts in `contract/`: update `contract/README.md`, `openapi.yaml` or the schema, and the fixtures.
2. Then change both `web/` and `ios/` in the same commit, so `main` never has the two sides disagreeing.
3. Both test suites read `contract/fixtures` and `contract/seed`. Never copy those files into a side; reference them.
4. Golden fixtures are written by hand, or generated once and then checked by hand. Never regenerate a fixture just to make a failing test pass; find out which side is wrong.
5. Until the app is in the App Store, `/api/v1` may change in place (owner decision, 2026-12-19). After that it never breaks: a breaking change is `/api/v2`, served next to `v1` until the app in the App Store no longer calls `v1`.

## Product rules that code must keep

- **Plays with no signal.** Nothing the player needs at play time may come from the network. Audio, sounds and routines are on the device before a routine can start.
- **One tap, then hands off.** Starting a routine from a widget, Siri or the Action button needs no further touch. Don't add confirmation steps to playback.
- **Every singer's data is theirs.** Every server row carries `user_id` and every query filters by it. The one exception is Discover, which lists the packs singers chose to share, with the moderation page that acts on reports of them. Shared things (templates, instruments) live in `contract/seed/catalog.json`, not in user tables.
- **Claude can't make sound files.** The MCP server sets cue text, never audio. Speech is generated on the phone.
- **Grit comes last.** Aggressive and grit exercises are never the first step of a routine. Claude's tools refuse it; the app warns the singer but lets them do it, since it's their voice.

## Working here

- Commands, run from the repo root:
  - `make test`: both sides, plus the contract check
  - `make web-test`, `make ios-test`, `make contract-check`
  - `make ios-project`: regenerate `ios/Ziren.xcodeproj` from `ios/project.yml` (the `.xcodeproj` is not committed)
- Commit messages: Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`), scoped when it helps: `feat(web): …`, `fix(ios): …`, `feat(contract): …`.
- Plain, short sentences in docs, UI copy and error messages. Say what happened and what to do.
- No secrets in the repo. The server reads them from Fly secrets (see `web/README.md`); the app keeps tokens in the Keychain.
- Production runs inside the gnarhard server (Fly app `gnarhard`, repo `gnarhard/gnarhard`) on `ziren.gnarhard.com`, with recorded cues in the R2 bucket `ziren-audio`. That machine also holds the owner's private notes vault, so Ziren code runs next to it: keep Ziren to its own hostname, database file and secrets. Don't deploy, change Fly secrets or touch the bucket without the owner asking.
