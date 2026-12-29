# Email sign-in implementation plan

> **For agentic workers:** use superpowers:executing-plans, task by task. Steps use checkboxes.

**Goal:** Singers can make an account or sign in with a link or code sent to any email address.

**Architecture:** The server makes a request (a secret for the phone, a 6-digit code for the inbox) and trades the pair for the same tokens Apple sign-in gives. The link only carries the code into the app. The host server supplies the mailer.

**Tech stack:** Go and SQLite (`web/`), SwiftUI (`ios/`), the gnarhard server's SMTP mailer (Resend).

**Spec:** `docs/superpowers/specs/2026-12-29-email-sign-in-design.md`

## Global constraints

- Codes: 6 digits, 10 minutes, one use, 5 wrong tries.
- Limits: 5 an hour and 10 a day per address; 20 an hour and 40 a day per internet address; 80 a day in total.
- The app and server say the same for a new address and a known one.
- Never log or commit a code, a secret, or the reviewer's address. This repo is public.
- Contract, `web/` and `ios/` change together on `main`. No system alerts or sheets in the app.

## Review focus

- An address typed with capitals or spaces, or a code pasted with a space: works (tasks 1, 4).
- An old email's code after Send again: refused with words that say to use the newest email (task 4).
- The link opened when nothing is waiting, or when already signed in: a plain message, nothing breaks (task 4).
- The app closed by iOS while the singer is in Mail: the link still works (task 4).
- The account deleted while a code is waiting: the code is dead (task 1).

## Tasks

### 1. Store: requests, codes, limits

Files: create `web/internal/store/email.go`, `email_test.go`; modify `store.go` (schema, `migrate`), `account.go` (`DeleteUser`), `migrate_test.go`.

Produces:
- `NormalizeEmail(s string) (string, bool)`
- `(*Store) NewEmailRequest(ctx, email, ip, fixedCode string) (request, code string, err error)`; errors `ErrTooMany`, `ErrMailFull`. A fixed code isn't counted as mail.
- `(*Store) DropEmailRequest(ctx, request string) error`, for mail that didn't go
- `(*Store) TakeEmailCode(ctx, request, code string) (user string, err error)`; errors `ErrBadCode`, `ErrCodeExpired`
- `(*Store) SignInEmail(ctx, user string) (string, error)`

- [ ] Failing tests: new then returning address is one user; same address as an Apple user's is another user; wrong code four times then right works, five times doesn't; expired; used twice; another request's secret; each limit and its reset; `ErrMailFull` at 80; delete kills a waiting code and signing in again makes a new user; a database from before this change opens and keeps its rows
- [ ] Implement. The code is stored hashed with the request secret, which the database never holds, so a copy of the database gives nobody a code. IPv6 counts by /64.
- [ ] `go test ./web/internal/store`

### 2. API, email, page

Files: contract `openapi.yaml`, `README.md`; create `web/internal/api/email.go`, `web/internal/server/signin.go`, `signin_test.go`; modify `api.go`, `server.go`, `pages.go`, `home.go`, `ziren.go`, `cmd/ziren/main.go`, `web/README.md`.

Produces: the wire in the spec, and `ziren.Options{Mail, ReviewEmail, ReviewCode}` with `Mail func(ctx context.Context, to, subject, text, html string) error`.

- [ ] Failing tests through the HTTP harness: email to tokens to `/me` with the address; `/me` null for Apple; each error code; the email holds the link and the code; the reviewer's address sends nothing and takes the fixed code; no mailer answers 503; a failed send answers 503 and isn't counted; `/signin` never changes anything and has a strict CSP; the link file claims `/signin` only; the owner hears once when the total is reached
- [ ] Implement, with the privacy and support pages
- [ ] `make contract-check web-test`

### 3. gnarhard server

Files, in a branch off its `origin/main`: `internal/mailer/mailer.go` and test, `internal/config/config.go`, `main.go`, `.env.example`, `README.md`.

- [ ] Failing test: a message with `HTML` is `multipart/alternative` with both parts; one without is as before
- [ ] `Message.HTML string`; `Mail`, `ReviewEmail` and `ReviewCode` passed to `ziren.Open`, from `ZIREN_REVIEW_EMAIL` and `ZIREN_REVIEW_CODE`

### 4. App

Files: create `ios/Ziren/Sync/EmailSignIn.swift`, `ios/Ziren/Views/EmailSignInRows.swift`, `ios/ZirenTests/EmailSignInTests.swift`; modify `API.swift`, `SyncService.swift`, `SettingsView.swift`, `RootView.swift`, `ZirenApp.swift`, `PrivacyInfo.xcprivacy`, `project.yml`.

Produces: `EmailSignIn.shared` (`send(to:)`, `verify(_:)`, `open(_ url: URL) -> Bool`, `cancel()`, `static code(in: URL) -> String?`, `static digits(_: String) -> String`), and `SyncService.mustSwitch`, `switchAccount()`, `keepAccount()`.

- [ ] Failing tests: codes read from both links and from nothing else; pasted codes cleaned; a waiting request survives a new instance and lapses after 10 minutes; `sync()` changes nothing until a different account is accepted
- [ ] Implement, then `make ios-test`
- [ ] Whole flow in the simulator against `make web-run`, each state compared with the screens around it

### 5. Review, then release

- [ ] One independent review of the diff, for security first. Fix what holds up.
- [ ] Push `main`. Update the module in gnarhard, set the two secrets, merge, wait for the deploy. Check `/signin`, the link file and a real email.
- [ ] Associated Domains on `com.gnarhard.ziren`, then `make ios-release` (build 17)
- [ ] Review notes, `docs/release.md`
