package mcpserver

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/modelcontextprotocol/go-sdk/auth"

	"github.com/gnarhard/ziren/web/internal/store"
)

// OAuth 2.1 for /mcp, the way Claude's connectors expect it. The server is its
// own authorization server. Instead of a password, the sign-in page asks for
// the six-character code the singer gets in the app (Settings, Connect
// Claude), which says whose account the connector may use.
//
// Clients register themselves (RFC 7591). A client ID is the signed
// registration, so nothing is stored and strangers can't fill the disk.

const (
	scope    = "routines"
	codeLife = 5 * time.Minute
	maxForm  = 64 << 10

	// At most this many wrong connect codes per address per window.
	guessLimit  = 10
	guessWindow = 10 * time.Minute
)

// claudeRedirects are the only web addresses that may receive a code. Claude
// Code listens on the singer's computer instead, see allowedRedirect.
var claudeRedirects = []string{
	"https://claude.ai/api/mcp/auth_callback",
	"https://claude.com/api/mcp/auth_callback",
}

func loopback(u *url.URL) bool {
	ip := net.ParseIP(u.Hostname())
	return u.Scheme == "http" && u.User == nil && u.Fragment == "" && (u.Hostname() == "localhost" || ip != nil && ip.IsLoopback())
}

func allowedRedirect(s string) bool {
	u, err := url.Parse(s)
	return err == nil && (slices.Contains(claudeRedirects, s) || loopback(u))
}

// sameRedirect compares a requested redirect URI with a registered one. An app
// on the singer's computer may use another port each time (RFC 8252).
func sameRedirect(registered, requested string) bool {
	if registered == requested {
		return true
	}
	a, errA := url.Parse(registered)
	b, errB := url.Parse(requested)
	return errA == nil && errB == nil && loopback(a) && loopback(b) &&
		a.Hostname() == b.Hostname() && a.Path == b.Path && a.RawQuery == b.RawQuery
}

type client struct {
	Name      string   `json:"n,omitempty"`
	Redirects []string `json:"r"`
}

type code struct {
	user, client, redirect, challenge string
	expires                           time.Time
	used                              bool
}

// OAuth is the authorization server for /mcp.
type OAuth struct {
	Base  string // public origin, which is also the issuer
	Store *store.Store
	Log   *slog.Logger
	// IPHeaders are request headers that carry the visitor's address, set by
	// the proxy in front (Fly-Client-IP, CF-Connecting-IP). The first one
	// present wins; with none, the connection's address is used.
	IPHeaders []string

	mu      sync.Mutex
	codes   map[[sha256.Size]byte]*code
	guesses map[string][]time.Time
}

func NewOAuth(base string, s *store.Store, log *slog.Logger) *OAuth {
	return &OAuth{Base: strings.TrimRight(base, "/"), Store: s, Log: log, IPHeaders: []string{"Fly-Client-IP"}, codes: map[[sha256.Size]byte]*code{}, guesses: map[string][]time.Time{}}
}

func (o *OAuth) resource() string { return o.Base + "/mcp" }

func (o *OAuth) Routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /.well-known/oauth-protected-resource", o.protectedResource)
	mux.HandleFunc("GET /.well-known/oauth-protected-resource/mcp", o.protectedResource)
	mux.HandleFunc("GET /.well-known/oauth-authorization-server", o.authorizationServer)
	mux.HandleFunc("POST /oauth/register", o.register)
	mux.HandleFunc("GET /oauth/authorize", o.authorize)
	mux.HandleFunc("POST /oauth/authorize", o.authorize)
	mux.HandleFunc("POST /oauth/token", o.token)
	mux.HandleFunc("POST /oauth/revoke", o.revoke)
}

// Protect lets only requests with a valid Claude access token through, and
// puts the singer's ID in the token info.
func (o *OAuth) Protect(h http.Handler) http.Handler {
	verify := func(ctx context.Context, token string, _ *http.Request) (*auth.TokenInfo, error) {
		user, id, expires, err := o.Store.Access(ctx, token)
		if errors.Is(err, store.ErrBadToken) || err == nil && id == store.AppClient {
			return nil, auth.ErrInvalidToken
		}
		if err != nil {
			return nil, err
		}
		c, _ := o.parseClient(id)
		return &auth.TokenInfo{Scopes: []string{scope}, Expiration: expires, UserID: user, Extra: map[string]any{"app": c.Name}}, nil
	}
	return auth.RequireBearerToken(verify, &auth.RequireBearerTokenOptions{
		ResourceMetadataURL: o.Base + "/.well-known/oauth-protected-resource/mcp",
		Scopes:              []string{scope},
	})(h)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func oauthError(w http.ResponseWriter, status int, kind, description string) {
	writeJSON(w, status, map[string]string{"error": kind, "error_description": description})
}

func (o *OAuth) protectedResource(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"resource":                 o.resource(),
		"authorization_servers":    []string{o.Base},
		"scopes_supported":         []string{scope},
		"bearer_methods_supported": []string{"header"},
		"resource_name":            "Ziren",
	})
}

func (o *OAuth) authorizationServer(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"issuer":                                         o.Base,
		"authorization_endpoint":                         o.Base + "/oauth/authorize",
		"token_endpoint":                                 o.Base + "/oauth/token",
		"registration_endpoint":                          o.Base + "/oauth/register",
		"revocation_endpoint":                            o.Base + "/oauth/revoke",
		"response_types_supported":                       []string{"code"},
		"grant_types_supported":                          []string{"authorization_code", "refresh_token"},
		"code_challenge_methods_supported":               []string{"S256"},
		"token_endpoint_auth_methods_supported":          []string{"none"},
		"scopes_supported":                               []string{scope},
		"authorization_response_iss_parameter_supported": true,
	})
}

func (o *OAuth) sign(payload string) string {
	mac := hmac.New(sha256.New, o.Store.Key())
	mac.Write([]byte("client\x00" + payload))
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func (o *OAuth) clientID(c client) string {
	b, _ := json.Marshal(c)
	payload := base64.RawURLEncoding.EncodeToString(b)
	return payload + "." + o.sign(payload)
}

func (o *OAuth) parseClient(id string) (client, bool) {
	var c client
	payload, mac, ok := strings.Cut(id, ".")
	if !ok || !hmac.Equal([]byte(mac), []byte(o.sign(payload))) {
		return c, false
	}
	b, err := base64.RawURLEncoding.DecodeString(payload)
	return c, err == nil && json.Unmarshal(b, &c) == nil
}

func (o *OAuth) register(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name      string   `json:"client_name"`
		Redirects []string `json:"redirect_uris"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		oauthError(w, http.StatusBadRequest, "invalid_client_metadata", "the body is not a JSON client registration")
		return
	}
	if len(req.Redirects) == 0 || len(req.Redirects) > 5 || slices.ContainsFunc(req.Redirects, func(s string) bool { return len(s) > 300 || !allowedRedirect(s) }) {
		oauthError(w, http.StatusBadRequest, "invalid_redirect_uri", "redirect_uris must be Claude's callback or a localhost address")
		return
	}
	if n := []rune(req.Name); len(n) > 60 {
		req.Name = string(n[:60])
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"client_id":                  o.clientID(client{req.Name, req.Redirects}),
		"client_id_issued_at":        o.Store.Now().Unix(),
		"client_name":                req.Name,
		"redirect_uris":              req.Redirects,
		"grant_types":                []string{"authorization_code", "refresh_token"},
		"response_types":             []string{"code"},
		"token_endpoint_auth_method": "none",
		"scope":                      scope,
	})
}

var challengeShape = regexp.MustCompile(`^[A-Za-z0-9_-]{43}$`)

func (o *OAuth) namesUs(resource string) bool {
	resource = strings.TrimRight(resource, "/")
	return resource == "" || resource == o.resource() || resource == o.Base
}

var page = template.Must(template.New("").Parse(`<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Connect Ziren</title>
<style>
:root { color-scheme: light dark; --accent: #E0457B }
body { font: 1rem/1.5 system-ui, sans-serif; max-width: 24rem; margin: 15vh auto; padding: 0 1rem }
h1 { font-size: 1.25rem }
label, input, button { display: block; width: 100%; box-sizing: border-box; font: inherit }
input { margin-top: .5rem; padding: .6rem; min-height: 2.75rem; letter-spacing: .3em; text-transform: uppercase; font-size: 1.25rem; text-align: center }
button { margin-top: .75rem; padding: .6rem; min-height: 2.75rem; background: var(--accent); color: white; border: 0; border-radius: .4rem }
.error { color: light-dark(#b00020, #ff8a80) }
.muted { opacity: .7 }
</style>
{{if .Return}}<h1>Connected</h1>
<p>Going back to {{.Host}}. If nothing happens, <a href="{{.Return}}">continue</a>.</p>
<script>location.replace({{.Return}})</script>
{{else if .Fatal}}<h1>This link doesn't work</h1>
<p>{{.Fatal}}</p>
<p>Start again from the app that sent you here.</p>
{{else}}<h1>Let {{if .Client}}“{{.Client}}”{{else}}this app{{end}} build your routines?</h1>
<p>It will be able to read, make, change, and delete your routines and exercises in Ziren. You will go back to <strong>{{.Host}}</strong>.</p>
<p class="muted">In the Ziren app, open Settings and tap Connect Claude to get a code.</p>
<form method="post" action="/oauth/authorize">
{{range $name, $value := .Params}}<input type="hidden" name="{{$name}}" value="{{$value}}">
{{end}}<label for="code">Code from the app</label>
<input id="code" name="connect_code" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" maxlength="9" required autofocus>
{{if .Error}}<p class="error">{{.Error}}</p>{{end}}
<button type="submit">Connect</button>
</form>
<p><a href="{{.Cancel}}">Cancel</a></p>
{{end}}
</html>`))

type pageData struct {
	Client, Host, Error, Fatal, Cancel string
	Return                             string
	Params                             map[string]string
}

func render(w http.ResponseWriter, status int, d pageData) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Frame-Options", "DENY")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self' https://claude.ai https://claude.com http://localhost:* http://127.0.0.1:*; frame-ancestors 'none'")
	w.WriteHeader(status)
	page.Execute(w, d)
}

// ClientIP is the visitor's address.
func (o *OAuth) ClientIP(r *http.Request) string {
	for _, h := range o.IPHeaders {
		if ip := strings.TrimSpace(r.Header.Get(h)); ip != "" {
			return ip
		}
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return host
}

// allowGuess counts one try from ip and says whether it is within the limit.
func (o *OAuth) allowGuess(ip string) bool {
	o.mu.Lock()
	defer o.mu.Unlock()
	now := o.Store.Now()
	kept := o.guesses[ip][:0]
	for _, t := range o.guesses[ip] {
		if now.Sub(t) < guessWindow {
			kept = append(kept, t)
		}
	}
	if len(kept) >= guessLimit {
		o.guesses[ip] = kept
		return false
	}
	o.guesses[ip] = append(kept, now)
	return true
}

func (o *OAuth) authorize(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxForm)
	if err := r.ParseForm(); err != nil {
		render(w, http.StatusBadRequest, pageData{Fatal: "The request could not be read."})
		return
	}
	params := map[string]string{}
	for _, name := range []string{"response_type", "client_id", "redirect_uri", "code_challenge", "code_challenge_method", "state", "scope", "resource"} {
		if v := r.Form.Get(name); v != "" {
			params[name] = v
		}
	}
	fatal := func(reason string) { render(w, http.StatusBadRequest, pageData{Fatal: reason}) }
	c, ok := o.parseClient(params["client_id"])
	if !ok {
		fatal("The app is not registered with this server.")
		return
	}
	redirect := params["redirect_uri"]
	if !allowedRedirect(redirect) || !slices.ContainsFunc(c.Redirects, func(s string) bool { return sameRedirect(s, redirect) }) {
		fatal("The app asked to send you to an address it didn't register.")
		return
	}
	target, _ := url.Parse(redirect)
	back := func(values ...string) string {
		u := *target
		q := u.Query()
		for i := 0; i < len(values); i += 2 {
			q.Set(values[i], values[i+1])
		}
		if params["state"] != "" {
			q.Set("state", params["state"])
		}
		q.Set("iss", o.Base)
		u.RawQuery = q.Encode()
		return u.String()
	}
	switch {
	case params["response_type"] != "code":
		http.Redirect(w, r, back("error", "unsupported_response_type"), http.StatusFound)
		return
	case params["code_challenge_method"] != "S256" || !challengeShape.MatchString(params["code_challenge"]):
		http.Redirect(w, r, back("error", "invalid_request", "error_description", "PKCE with S256 is required"), http.StatusFound)
		return
	case !o.namesUs(params["resource"]):
		http.Redirect(w, r, back("error", "invalid_target"), http.StatusFound)
		return
	}
	d := pageData{Client: c.Name, Host: target.Host, Params: params, Cancel: back("error", "access_denied")}
	if r.Method != http.MethodPost {
		render(w, http.StatusOK, d)
		return
	}
	ip := o.ClientIP(r)
	if !o.allowGuess(ip) {
		o.Log.Warn("connect refused", "reason", "too many tries", "ip", ip)
		d.Error = "Too many tries. Wait ten minutes and try again."
		render(w, http.StatusTooManyRequests, d)
		return
	}
	user, err := o.Store.TakeConnectCode(r.Context(), r.PostForm.Get("connect_code"))
	if errors.Is(err, store.ErrBadToken) {
		o.Log.Warn("connect refused", "reason", "wrong code", "ip", ip)
		d.Error = "That code isn't right or has expired. Get a new one in the app."
		render(w, http.StatusUnauthorized, d)
		return
	}
	if err != nil {
		o.Log.Error("connect code", "err", err)
		d.Error = "Something went wrong. Try again."
		render(w, http.StatusInternalServerError, d)
		return
	}
	o.Log.Info("claude connected", "client", c.Name, "to", target.Host, "user", user)
	d.Return = back("code", o.newCode(user, params["client_id"], redirect, params["code_challenge"]))
	render(w, http.StatusOK, d)
}

func (o *OAuth) newCode(user, client, redirect, challenge string) string {
	secret := rand.Text() + rand.Text()
	now := o.Store.Now()
	o.mu.Lock()
	defer o.mu.Unlock()
	for k, c := range o.codes {
		if now.After(c.expires) {
			delete(o.codes, k)
		}
	}
	o.codes[sha256.Sum256([]byte(secret))] = &code{user: user, client: client, redirect: redirect, challenge: challenge, expires: now.Add(codeLife)}
	return secret
}

func (o *OAuth) takeCode(secret string) (code, error) {
	o.mu.Lock()
	defer o.mu.Unlock()
	c, ok := o.codes[sha256.Sum256([]byte(secret))]
	if !ok || o.Store.Now().After(c.expires) || c.used {
		return code{}, store.ErrBadToken
	}
	c.used = true
	return *c, nil
}

func (o *OAuth) exchange(r *http.Request) (store.Pair, error) {
	form := r.PostForm
	c, err := o.takeCode(form.Get("code"))
	if err != nil {
		return store.Pair{}, err
	}
	verifier := sha256.Sum256([]byte(form.Get("code_verifier")))
	challenge := base64.RawURLEncoding.EncodeToString(verifier[:])
	uri := form.Get("redirect_uri")
	if c.client != form.Get("client_id") || uri != "" && uri != c.redirect || subtle.ConstantTimeCompare([]byte(challenge), []byte(c.challenge)) != 1 {
		return store.Pair{}, store.ErrBadToken
	}
	return o.Store.Issue(r.Context(), c.user, c.client)
}

func (o *OAuth) token(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxForm)
	if err := r.ParseForm(); err != nil {
		oauthError(w, http.StatusBadRequest, "invalid_request", "the form could not be read")
		return
	}
	if !o.namesUs(r.PostForm.Get("resource")) {
		oauthError(w, http.StatusBadRequest, "invalid_target", "this server issues tokens only for "+o.resource())
		return
	}
	var p store.Pair
	var err error
	switch kind := r.PostForm.Get("grant_type"); kind {
	case "authorization_code":
		p, err = o.exchange(r)
	case "refresh_token":
		client := r.PostForm.Get("client_id")
		if client == store.AppClient {
			err = store.ErrBadToken // the app refreshes through /api/v1/auth/refresh
		} else {
			p, err = o.Store.Refresh(r.Context(), r.PostForm.Get("refresh_token"), client)
		}
	default:
		oauthError(w, http.StatusBadRequest, "unsupported_grant_type", fmt.Sprintf("grant_type %q is not supported", kind))
		return
	}
	if errors.Is(err, store.ErrReused) {
		o.Log.Warn("claude sign-in ended: refresh token used twice", "ip", o.ClientIP(r))
	}
	if errors.Is(err, store.ErrBadToken) {
		oauthError(w, http.StatusBadRequest, "invalid_grant", store.ErrBadToken.Error())
		return
	}
	if err != nil {
		oauthError(w, http.StatusInternalServerError, "server_error", "the server could not issue a token")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  p.Access,
		"token_type":    "Bearer",
		"expires_in":    int(store.AccessLife.Seconds()),
		"refresh_token": p.Refresh,
		"scope":         scope,
	})
}

func (o *OAuth) revoke(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxForm)
	if err := r.ParseForm(); err != nil {
		oauthError(w, http.StatusBadRequest, "invalid_request", "the form could not be read")
		return
	}
	if err := o.Store.Revoke(r.Context(), r.PostForm.Get("token")); err != nil {
		oauthError(w, http.StatusInternalServerError, "server_error", "the token could not be revoked")
		return
	}
	w.WriteHeader(http.StatusOK)
}
