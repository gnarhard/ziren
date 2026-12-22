# Ziren

A vocal warm-up app for working singers. Tap once, put the phone down, and Ziren talks you through a routine: a spoken cue, the exercise played on piano and laddered through your range, a rest, then the next step. It plays with no signal, from a widget, Siri, CarPlay or the Action button.

Claude can build routines too. Connect Ziren as a custom connector, ask for "a 7-minute warm-up for a rock gig", and the routine shows up on your phone.

## What's here

| | |
|---|---|
| [`contract/`](contract/README.md) | How the app and server talk: OpenAPI, record schema, the seed library, golden fixtures |
| [`web/`](web/README.md) | Go server: sync API, recorded cues in R2, MCP server for Claude. SQLite on Fly.io |
| `ios/` | SwiftUI app, widgets and App Intents. The Xcode project comes from `project.yml` via XcodeGen |
| [`docs/spec.md`](docs/spec.md) | What we're building, and where it differs from the original spec |

The starting library comes from *Vocal Warmups v12*. It has 14 exercises, arranged as four routines:

- **Quick** (5 min): hum, lip roll, gah, "yeah", ah ladder
- **Aggressive** (10 min): adds slides on "nay", runs and leaps
- **Full** (20 min): all 14 exercises
- **Tired voice** (5 min): gentle and mid-range, for the day after a long gig

## Get going

You need Go 1.27, Xcode 27 and XcodeGen (`brew install xcodegen`).

```sh
make test          # contract check, Go tests, iOS tests on the simulator
make web-run       # local server on :8080 with a test sign-in
make ios-project   # then open ios/Ziren.xcodeproj
```

Run the Debug app against the local server with the launch argument `-ZirenDevSync YES`.

Rules for working in the repo are in [`CLAUDE.md`](CLAUDE.md).
