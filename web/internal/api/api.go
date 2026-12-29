// Package api serves the app's HTTP API under /api/v1, as contract/openapi.yaml
// describes it.
package api

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gnarhard/ziren/web/internal/auth"
	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/midi"
	"github.com/gnarhard/ziren/web/internal/r2"
	"github.com/gnarhard/ziren/web/internal/store"
)

const (
	maxBody      = 4 << 20
	maxPushItems = 2000
	uploadLife   = 15 * time.Minute
	downloadLife = time.Hour
)

// Verifier checks a Sign in with Apple identity token.
type Verifier interface {
	Verify(ctx context.Context, token, nonce string) (auth.Identity, error)
}

// AppleGrants gets and revokes the Apple tokens behind Sign in with Apple.
type AppleGrants interface {
	Exchange(ctx context.Context, code string) (refreshToken string, err error)
	Revoke(ctx context.Context, refreshToken string) error
}

// API is the app's HTTP API.
type API struct {
	Store  *store.Store
	Apple  Verifier
	Grants AppleGrants // nil: deleting an account doesn't tell Apple
	Bucket *r2.Bucket  // nil or unconfigured: blob endpoints answer 503
	Seed   contract.Seed
	Log    *slog.Logger
	Email  *EmailSignIn
	// DevLogin turns on POST /api/v1/auth/dev, which signs in a test
	// singer without Apple. Never on in production.
	DevLogin bool
}

// Routes adds the API's handlers to mux.
func (a *API) Routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /healthz", a.health)
	mux.HandleFunc("POST /api/v1/auth/apple", a.signInApple)
	mux.HandleFunc("POST /api/v1/auth/email", a.emailCode)
	mux.HandleFunc("POST /api/v1/auth/email/verify", a.signInEmailCode)
	mux.HandleFunc("POST /api/v1/auth/refresh", a.refresh)
	mux.HandleFunc("POST /api/v1/auth/signout", a.signOut)
	if a.DevLogin {
		mux.HandleFunc("POST /api/v1/auth/dev", a.signInDev)
	}
	mux.HandleFunc("GET /api/v1/catalog", a.catalog)
	mux.HandleFunc("GET /api/v1/discover", a.discover)
	mux.HandleFunc("POST /api/v1/discover/{id}/reports", a.report)
	mux.HandleFunc("GET /api/v1/sound-banks/{id}", a.soundBank)
	mux.Handle("POST /api/v1/connect-codes", a.signedIn(a.connectCode))
	mux.Handle("DELETE /api/v1/connections", a.signedIn(a.disconnect))
	mux.Handle("GET /api/v1/me", a.signedIn(a.me))
	mux.Handle("PATCH /api/v1/me", a.signedIn(a.updateMe))
	mux.Handle("DELETE /api/v1/me", a.signedIn(a.deleteMe))
	mux.Handle("GET /api/v1/sync", a.signedIn(a.pull))
	mux.Handle("POST /api/v1/sync", a.signedIn(a.push))
	mux.Handle("POST /api/v1/blobs", a.signedIn(a.newBlob))
	mux.Handle("GET /api/v1/blobs/{sha256}", a.signedIn(a.getBlob))
	mux.Handle("GET /api/v1/exercises/{file}", a.signedIn(a.exerciseMIDI))
}

// Error writes the contract's error shape.
func Error(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]any{"error": map[string]string{"code": code, "message": message}})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	if err := dec.Decode(v); err != nil {
		Error(w, http.StatusBadRequest, "bad_json", "The body is not the JSON this endpoint expects: "+err.Error())
		return false
	}
	return true
}

type userKey struct{}

// User is the signed-in singer's ID, inside a signedIn handler.
func User(ctx context.Context) string { s, _ := ctx.Value(userKey{}).(string); return s }

// signedIn lets through only requests with a valid app access token.
func (a *API) signedIn(h http.HandlerFunc) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok || token == "" {
			w.Header().Set("WWW-Authenticate", `Bearer realm="ziren"`)
			Error(w, http.StatusUnauthorized, "signed_out", "Sign in first.")
			return
		}
		user, client, _, err := a.Store.Access(r.Context(), token)
		if errors.Is(err, store.ErrBadToken) || err == nil && client != store.AppClient {
			w.Header().Set("WWW-Authenticate", `Bearer realm="ziren", error="invalid_token"`)
			Error(w, http.StatusUnauthorized, "invalid_token", "The access token is not valid or has expired. Refresh it or sign in again.")
			return
		}
		if err != nil {
			a.fail(w, r, err)
			return
		}
		h(w, r.WithContext(context.WithValue(r.Context(), userKey{}, user)))
	})
}

func (a *API) fail(w http.ResponseWriter, r *http.Request, err error) {
	a.Log.Error("request failed", "method", r.Method, "path", r.URL.Path, "err", err)
	Error(w, http.StatusInternalServerError, "server_error", "Something went wrong on the server. Try again.")
}

func (a *API) health(w http.ResponseWriter, r *http.Request) {
	if err := a.Store.Ping(r.Context()); err != nil {
		Error(w, http.StatusServiceUnavailable, "database_down", "The database is not answering.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

type tokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
	UserID       string `json:"user_id"`
}

func (a *API) issue(w http.ResponseWriter, r *http.Request, user string) {
	p, err := a.Store.Issue(r.Context(), user, store.AppClient)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, tokenResponse{p.Access, p.Refresh, int(store.AccessLife.Seconds()), user})
}

// startAccount finds or makes the singer behind an Apple ID and gives a new
// account the seed library.
func (a *API) startAccount(ctx context.Context, sub, email string) (string, error) {
	user, err := a.Store.UserForApple(ctx, sub, email)
	if err != nil {
		return "", err
	}
	return user, a.seedSinger(ctx, user)
}

// seedSinger gives a new account the seed library.
func (a *API) seedSinger(ctx context.Context, user string) error {
	seeded, err := a.Store.SeedIfEmpty(ctx, user, a.Seed.Library)
	if seeded {
		a.Log.Info("new singer", "user", user)
	}
	return err
}

func (a *API) signInApple(w http.ResponseWriter, r *http.Request) {
	var in struct {
		IdentityToken     string `json:"identity_token"`
		Nonce             string `json:"nonce"`
		AuthorizationCode string `json:"authorization_code"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	id, err := a.Apple.Verify(r.Context(), in.IdentityToken, in.Nonce)
	if errors.Is(err, auth.ErrInvalid) {
		Error(w, http.StatusUnauthorized, "apple_rejected", "Apple's sign-in could not be verified. Try signing in again.")
		return
	}
	if err != nil {
		a.fail(w, r, err)
		return
	}
	user, err := a.startAccount(r.Context(), id.Subject, id.Email)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	a.keepAppleToken(r.Context(), user, in.AuthorizationCode)
	a.issue(w, r, user)
}

func (a *API) signInDev(w http.ResponseWriter, r *http.Request) {
	sub := "dev"
	if singer := r.URL.Query().Get("singer"); singer != "" {
		sub += ":" + singer
	}
	user, err := a.startAccount(r.Context(), sub, "")
	if err != nil {
		a.fail(w, r, err)
		return
	}
	a.issue(w, r, user)
}

func (a *API) refresh(w http.ResponseWriter, r *http.Request) {
	var in struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	p, err := a.Store.Refresh(r.Context(), in.RefreshToken, store.AppClient)
	if errors.Is(err, store.ErrBadToken) {
		Error(w, http.StatusUnauthorized, "invalid_grant", "That refresh token is not valid any more. Sign in again.")
		return
	}
	if err != nil {
		a.fail(w, r, err)
		return
	}
	user, _, _, err := a.Store.Access(r.Context(), p.Access)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, tokenResponse{p.Access, p.Refresh, int(store.AccessLife.Seconds()), user})
}

func (a *API) signOut(w http.ResponseWriter, r *http.Request) {
	var in struct {
		RefreshToken string `json:"refresh_token"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if err := a.Store.Revoke(r.Context(), in.RefreshToken); err != nil {
		a.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) catalog(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "public, max-age=3600")
	w.Write(a.Seed.Catalog.Raw())
}

// discover lists the shared packs, the same for everyone.
func (a *API) discover(w http.ResponseWriter, r *http.Request) {
	packs, err := a.Store.Discover(r.Context())
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, contract.DiscoverResponse{Packs: packs})
}

// report counts a report of a shared pack. It needs no sign-in, as Discover
// doesn't, and nothing about who sent it is kept.
func (a *API) report(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Reason string `json:"reason"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if !slices.Contains(store.ReportReasons, in.Reason) {
		Error(w, http.StatusBadRequest, "bad_reason", "The reason must be one of: "+strings.Join(store.ReportReasons, ", ")+".")
		return
	}
	id := r.PathValue("id")
	err := a.Store.Report(r.Context(), id, in.Reason)
	if errors.Is(err, store.ErrNotFound) {
		Error(w, http.StatusNotFound, "not_listed", "That pack is no longer in Discover.")
		return
	}
	if err != nil {
		a.fail(w, r, err)
		return
	}
	a.Log.Warn("a shared pack was reported", "listing", id, "reason", in.Reason)
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) connectCode(w http.ResponseWriter, r *http.Request) {
	code, expires, err := a.Store.NewConnectCode(r.Context(), User(r.Context()))
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"code": code, "expires_at": contract.Time{Time: expires.UTC()}})
}

func (a *API) disconnect(w http.ResponseWriter, r *http.Request) {
	if err := a.Store.RevokeClients(r.Context(), User(r.Context())); err != nil {
		a.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

type meResponse struct {
	UserID      string  `json:"user_id"`
	DisplayName *string `json:"display_name"`
	Email       *string `json:"email"` // null for an Apple account
}

func (a *API) writeMe(w http.ResponseWriter, r *http.Request) {
	user := User(r.Context())
	name, err := a.Store.DisplayName(r.Context(), user)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	email, err := a.Store.SignInEmail(r.Context(), user)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	out := meResponse{UserID: user}
	if name != "" {
		out.DisplayName = &name
	}
	if email != "" {
		out.Email = &email
	}
	writeJSON(w, http.StatusOK, out)
}

func (a *API) me(w http.ResponseWriter, r *http.Request) { a.writeMe(w, r) }

func (a *API) updateMe(w http.ResponseWriter, r *http.Request) {
	var in struct {
		DisplayName *string `json:"display_name"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	if in.DisplayName != nil {
		name := strings.TrimSpace(*in.DisplayName)
		if n := utf8.RuneCountInString(name); n < 1 || n > store.MaxDisplayName {
			Error(w, http.StatusBadRequest, "bad_display_name", "Your name must be 1 to 40 characters.")
			return
		}
		if err := a.Store.SetDisplayName(r.Context(), User(r.Context()), name); err != nil {
			a.fail(w, r, err)
			return
		}
	}
	a.writeMe(w, r)
}

func (a *API) pull(w http.ResponseWriter, r *http.Request) {
	since, err := store.ParseCursor(r.URL.Query().Get("since"))
	if err != nil {
		Error(w, http.StatusBadRequest, "bad_cursor", err.Error()+" Pull again without since.")
		return
	}
	resp, err := a.Store.Pull(r.Context(), User(r.Context()), since)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (a *API) push(w http.ResponseWriter, r *http.Request) {
	var in contract.Changes
	if !readJSON(w, r, &in) {
		return
	}
	if in.Len() > maxPushItems {
		Error(w, http.StatusRequestEntityTooLarge, "too_many", "Push at most 2000 records at a time.")
		return
	}
	resp, err := a.Store.Push(r.Context(), User(r.Context()), in)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// blobKey is where a singer's file lives in R2: .mp4 for video, .m4a for audio.
func blobKey(user, sha, contentType string) string {
	ext := ".m4a"
	if contentType == "video/mp4" {
		ext = ".mp4"
	}
	return "users/" + user + "/blobs/" + sha + ext
}

func (a *API) newBlob(w http.ResponseWriter, r *http.Request) {
	if !a.Bucket.Configured() {
		Error(w, http.StatusServiceUnavailable, "storage_off", "Audio storage is not set up on this server.")
		return
	}
	var in struct {
		SHA256      string `json:"sha256"`
		Size        int64  `json:"size"`
		ContentType string `json:"content_type"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	limit, allowed := contract.MediaLimit(in.ContentType)
	switch {
	case !contract.ValidSHA256(in.SHA256):
		Error(w, http.StatusBadRequest, "bad_sha256", "sha256 must be 64 lowercase hex characters.")
		return
	case !allowed:
		Error(w, http.StatusBadRequest, "bad_type", "content_type must be audio/mp4 or video/mp4.")
		return
	case in.Size <= 0 || in.Size > limit:
		Error(w, http.StatusBadRequest, "bad_size", "Files must be between 1 byte and 25 MB for audio or 200 MB for video.")
		return
	}
	ctx, user := r.Context(), User(r.Context())
	key := blobKey(user, in.SHA256, in.ContentType)
	if has, err := a.Store.HasBlob(ctx, user, in.SHA256); err != nil {
		a.fail(w, r, err)
		return
	} else if has {
		if there, err := a.Bucket.Exists(ctx, key); err == nil && there {
			writeJSON(w, http.StatusOK, map[string]any{"exists": true})
			return
		}
	}
	u, err := a.Bucket.Presign(http.MethodPut, key, uploadLife, in.ContentType, in.Size)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	if err := a.Store.AddBlob(ctx, user, in.SHA256, in.ContentType, in.Size); err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"exists":     false,
		"upload_url": u,
		"headers":    map[string]string{"Content-Type": in.ContentType},
		"expires_at": contract.Time{Time: time.Now().Add(uploadLife).UTC()},
	})
}

func (a *API) getBlob(w http.ResponseWriter, r *http.Request) {
	if !a.Bucket.Configured() {
		Error(w, http.StatusServiceUnavailable, "storage_off", "Audio storage is not set up on this server.")
		return
	}
	sha := r.PathValue("sha256")
	user := User(r.Context())
	contentType, has, err := a.Store.BlobType(r.Context(), user, sha)
	if err != nil {
		a.fail(w, r, err)
		return
	} else if !has || !contract.ValidSHA256(sha) {
		Error(w, http.StatusNotFound, "not_found", "There is no file with that hash.")
		return
	}
	u, err := a.Bucket.Presign(http.MethodGet, blobKey(user, sha, contentType), downloadLife, "", 0)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"url": u, "expires_at": contract.Time{Time: time.Now().Add(downloadLife).UTC()}})
}

// soundBank gives a presigned URL for a catalog sound bank. No sign-in:
// the banks are the same for everyone and the app downloads them signed out.
func (a *API) soundBank(w http.ResponseWriter, r *http.Request) {
	b, ok := a.Seed.Catalog.SoundBank(r.PathValue("id"))
	if !ok {
		Error(w, http.StatusNotFound, "not_found", "There is no sound bank with that ID.")
		return
	}
	if !a.Bucket.Configured() {
		Error(w, http.StatusServiceUnavailable, "storage_off", "Sound banks can't be downloaded from this server right now.")
		return
	}
	u, err := a.Bucket.Presign(http.MethodGet, b.Key(), downloadLife, "", 0)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"url":        u,
		"expires_at": contract.Time{Time: time.Now().Add(downloadLife).UTC()},
		"sha256":     b.SHA256,
		"size_bytes": b.SizeBytes,
	})
}

var midFile = regexp.MustCompile(`^([0-9a-f-]{36})\.mid$`)

func (a *API) exerciseMIDI(w http.ResponseWriter, r *http.Request) {
	m := midFile.FindStringSubmatch(r.PathValue("file"))
	if m == nil {
		Error(w, http.StatusNotFound, "not_found", "Ask for an exercise as <id>.mid.")
		return
	}
	e, err := a.Store.Exercise(r.Context(), User(r.Context()), m[1])
	if errors.Is(err, store.ErrNotFound) {
		Error(w, http.StatusNotFound, "not_found", "There is no exercise with that ID.")
		return
	}
	if err != nil {
		a.fail(w, r, err)
		return
	}
	if e.Pattern == nil {
		Error(w, http.StatusNotFound, "no_pattern", "This exercise has no pattern to export.")
		return
	}
	x, err := e.Pattern.Expand()
	if err != nil {
		Error(w, http.StatusUnprocessableEntity, "bad_pattern", err.Error())
		return
	}
	program := 0
	if in, ok := a.Seed.Catalog.Instrument(e.InstrumentID); ok {
		program = in.GMProgram
	}
	w.Header().Set("Content-Type", "audio/midi")
	w.Header().Set("Content-Disposition", `attachment; filename="`+safeName(e.Name)+`.mid"`)
	w.Write(midi.Write(x, e.Pattern.TempoBPM, program))
}

func safeName(s string) string {
	return strings.Map(func(r rune) rune {
		if r < 32 || r == '"' || r == '\\' || r == '/' {
			return -1
		}
		return r
	}, s)
}
