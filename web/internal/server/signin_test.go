package server

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/api"
	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/store"
)

type sentMail struct{ to, subject, text, html string }

// mailHarness is a server that keeps the mail it sends.
type mailHarness struct {
	*harness
	db     *store.Store
	sent   []sentMail
	alerts []string
	fail   error
}

func newMailHarness(t *testing.T, change func(*Config)) *mailHarness {
	t.Helper()
	db, err := store.Open(context.Background(), ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	seed, err := contract.LoadSeed("../../../contract")
	if err != nil {
		t.Fatal(err)
	}
	m := &mailHarness{harness: &harness{t: t, seed: seed}, db: db}
	var handler http.Handler
	m.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { handler.ServeHTTP(w, r) }))
	t.Cleanup(m.srv.Close)
	c := Config{BaseURL: "https://ziren.example", Store: db, Apple: fakeApple{}, Seed: seed, Log: slog.New(slog.NewTextHandler(io.Discard, nil)),
		Mail: func(_ context.Context, to, subject, text, html string) error {
			if m.fail != nil {
				return m.fail
			}
			m.sent = append(m.sent, sentMail{to, subject, text, html})
			return nil
		},
		Alert: func(_ context.Context, subject, _ string) error {
			m.alerts = append(m.alerts, subject)
			return nil
		},
	}
	if change != nil {
		change(&c)
	}
	handler = New(c)
	return m
}

type emailAnswer struct {
	Request   string `json:"request"`
	ExpiresIn int    `json:"expires_in"`
	Error     struct{ Code, Message string }
}

func (m *mailHarness) ask(email string) (int, emailAnswer) {
	m.t.Helper()
	var a emailAnswer
	status := m.do("POST", "/api/v1/auth/email", "", map[string]string{"email": email}, &a)
	return status, a
}

func (m *mailHarness) verify(request, code string) (int, tokens, string) {
	m.t.Helper()
	var out struct {
		tokens
		Error struct{ Code string }
	}
	status := m.do("POST", "/api/v1/auth/email/verify", "", map[string]string{"request": request, "code": code}, &out)
	return status, out.tokens, out.Error.Code
}

var sixDigits = regexp.MustCompile(`\b\d{6}\b`)

func TestEmailSignIn(t *testing.T) {
	m := newMailHarness(t, nil)
	status, a := m.ask(" Mara@Example.com ")
	if status != 200 || a.Request == "" || a.ExpiresIn != 600 || len(m.sent) != 1 {
		t.Fatalf("ask: %d %+v, %d sent", status, a, len(m.sent))
	}
	mail := m.sent[0]
	code := sixDigits.FindString(mail.text)
	link := "https://ziren.example/signin#" + code
	if mail.to != "mara@example.com" || code == "" || !strings.Contains(mail.text, link) || !strings.Contains(mail.html, `href="`+link+`"`) ||
		!strings.Contains(mail.subject, code) || strings.Contains(mail.text+mail.html, a.Request) {
		t.Errorf("mail: %+v", mail)
	}
	wrong := "000000"
	if code == wrong {
		wrong = "000001"
	}
	if status, _, e := m.verify(a.Request, wrong); status != 401 || e != "bad_code" {
		t.Errorf("wrong code: %d %s", status, e)
	}
	status, tk, _ := m.verify(a.Request, code)
	if status != 200 || tk.AccessToken == "" || tk.RefreshToken == "" {
		t.Fatalf("verify: %d", status)
	}
	if status, _, e := m.verify(a.Request, code); status != 401 || e != "code_expired" {
		t.Errorf("used twice: %d %s", status, e)
	}
	var me struct{ Email *string }
	m.do("GET", "/api/v1/me", tk.AccessToken, nil, &me)
	if me.Email == nil || *me.Email != "mara@example.com" {
		t.Errorf("me: %v", me.Email)
	}
	var pull contract.PullResponse
	m.do("GET", "/api/v1/sync", tk.AccessToken, nil, &pull)
	if len(pull.Routines) != 4 {
		t.Errorf("a new singer has %d routines", len(pull.Routines))
	}

	// The answer doesn't say that the address has an account now.
	status, b := m.ask("mara@example.com")
	if status != 200 || b.ExpiresIn != a.ExpiresIn || b.Request == a.Request {
		t.Errorf("ask again: %d %+v", status, b)
	}
	_, again, _ := m.verify(b.Request, sixDigits.FindString(m.sent[1].text))
	if again.UserID != tk.UserID {
		t.Errorf("signed in as %q, want %q", again.UserID, tk.UserID)
	}

	var apple tokens
	m.do("POST", "/api/v1/auth/apple", "", map[string]string{"identity_token": "good", "nonce": "n"}, &apple)
	var raw string
	m.do("GET", "/api/v1/me", apple.AccessToken, nil, &raw)
	if !strings.Contains(raw, `"email":null`) {
		t.Errorf("an Apple account's me: %s", raw)
	}
}

func TestEmailErrors(t *testing.T) {
	m := newMailHarness(t, nil)
	if status, a := m.ask("mara"); status != 400 || a.Error.Code != "bad_email" {
		t.Errorf("not an address: %d %+v", status, a)
	}
	// Mail that doesn't go isn't counted: six in a row, where five is the limit.
	m.fail = errors.New("smtp is down")
	for range 6 {
		if status, a := m.ask("a@example.com"); status != 503 || a.Error.Code != "email_unavailable" || a.Request != "" {
			t.Fatalf("mail down: %d %+v", status, a)
		}
	}
	m.fail = nil
	for range 5 {
		if status, _ := m.ask("a@example.com"); status != 200 {
			t.Fatalf("ask: %d", status)
		}
	}
	if status, a := m.ask("a@example.com"); status != 429 || a.Error.Code != "too_many" {
		t.Errorf("sixth in a day: %d %+v", status, a)
	}

	off := newMailHarness(t, func(c *Config) { c.Mail = nil })
	if status, a := off.ask("a@example.com"); status != 503 || a.Error.Code != "email_unavailable" {
		t.Errorf("no mailer: %d %+v", status, a)
	}
}

func TestReviewerSignsInWithoutMail(t *testing.T) {
	m := newMailHarness(t, func(c *Config) { c.ReviewEmail, c.ReviewCode = "Review@Example.com", "424242" })
	status, a := m.ask("review@example.com")
	if status != 200 || len(m.sent) != 0 {
		t.Fatalf("ask: %d, %d sent", status, len(m.sent))
	}
	if status, _, e := m.verify(a.Request, "424243"); status != 401 || e != "bad_code" {
		t.Errorf("wrong code: %d %s", status, e)
	}
	if status, tk, _ := m.verify(a.Request, "424242"); status != 200 || tk.AccessToken == "" {
		t.Errorf("verify: %d", status)
	}
	// The fixed code opens nobody else's account.
	_, b := m.ask("mara@example.com")
	if sixDigits.FindString(m.sent[0].text) != "424242" {
		if status, _, _ := m.verify(b.Request, "424242"); status != 401 {
			t.Errorf("the reviewer's code on another account: %d", status)
		}
	}
	// Half set up is off, not an account with an empty code.
	half := newMailHarness(t, func(c *Config) { c.ReviewEmail = "review@example.com" })
	if status, _ := half.ask("review@example.com"); status != 200 || len(half.sent) != 1 {
		t.Errorf("no code set: %d, %d sent", status, len(half.sent))
	}
}

func TestOwnerHearsOnceWhenTheDaysMailIsUsedUp(t *testing.T) {
	m := newMailHarness(t, nil)
	for i := range store.EmailsPerDay {
		if _, _, err := m.db.NewEmailRequest(context.Background(), "a"+string(rune('a'+i/26))+string(rune('a'+i%26))+"@example.com", "1.1.1."+string(rune('0'+i%10))+string(rune('0'+i/10)), ""); err != nil {
			t.Fatal(err)
		}
	}
	for range 3 {
		if status, a := m.ask("late@example.com"); status != 429 || a.Error.Code != "too_many" || !strings.Contains(a.Error.Message, "Apple") {
			t.Errorf("past the total: %d %+v", status, a)
		}
	}
	if len(m.alerts) != 1 {
		t.Errorf("alerts: %v", m.alerts)
	}
}

func TestSignInPage(t *testing.T) {
	m := newMailHarness(t, nil)
	_, a := m.ask("a@example.com")
	resp, err := http.Get(m.srv.URL + "/signin")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	csp := resp.Header.Get("Content-Security-Policy")
	if resp.StatusCode != 200 || !strings.Contains(string(raw), "Open Ziren") || !strings.Contains(resp.Header.Get("Cache-Control"), "no-store") ||
		!strings.Contains(csp, "script-src 'sha256-") || strings.Contains(csp, "script-src 'unsafe-inline'") || !strings.Contains(csp, "frame-ancestors 'none'") {
		t.Errorf("page: %d %v %s", resp.StatusCode, resp.Header, raw)
	}
	_, rest, _ := strings.Cut(string(raw), "<script>")
	script, _, _ := strings.Cut(rest, "</script>")
	if sum := sha256.Sum256([]byte(script)); !strings.Contains(csp, "'sha256-"+base64.StdEncoding.EncodeToString(sum[:])+"'") {
		t.Errorf("the browser would refuse the page's script: %s\n%s", csp, script)
	}
	// Opening the page used nothing up.
	if status, _, _ := m.verify(a.Request, sixDigits.FindString(m.sent[0].text)); status != 200 {
		t.Errorf("verify after the page was opened: %d", status)
	}

	var links struct {
		Applinks struct {
			Details []struct {
				AppIDs     []string            `json:"appIDs"`
				Components []map[string]string `json:"components"`
			} `json:"details"`
		} `json:"applinks"`
	}
	resp, err = http.Get(m.srv.URL + "/.well-known/apple-app-site-association")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.Header.Get("Content-Type") != "application/json" {
		t.Errorf("link file is %s", resp.Header.Get("Content-Type"))
	}
	m.do("GET", "/.well-known/apple-app-site-association", "", nil, &links)
	d := links.Applinks.Details
	if len(d) != 1 || len(d[0].AppIDs) != 1 || d[0].AppIDs[0] != "434U4RYP38.com.gnarhard.ziren" || len(d[0].Components) != 1 || d[0].Components[0]["/"] != "/signin" {
		t.Errorf("link file: %+v", links)
	}
}

// Fly answers without Cloudflare too, and then the visitor writes
// CF-Connecting-IP. A new one each time must not get round the limits.
func TestMadeUpAddressDoesNotDodgeTheLimit(t *testing.T) {
	m := newMailHarness(t, func(c *Config) { c.IPHeaders = []string{"CF-Connecting-IP", "Fly-Client-IP"} })
	send := func(i int, fly string) int {
		req, _ := http.NewRequest("POST", m.srv.URL+"/api/v1/auth/email", strings.NewReader(fmt.Sprintf(`{"email":"s%d@example.com"}`, i)))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("CF-Connecting-IP", fmt.Sprintf("203.0.113.%d", i))
		req.Header.Set("Fly-Client-IP", fly)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	for i := range 30 {
		send(i, "198.51.100.9")
	}
	if len(m.sent) != 20 {
		t.Errorf("one machine got %d emails out, want 20", len(m.sent))
	}
	for i := range 30 { // many singers share one of Cloudflare's addresses
		if status := send(100+i, "172.64.1.2"); status != 200 {
			t.Fatalf("singer %d behind Cloudflare: %d", i, status)
		}
	}
}

func TestMailThatTimesOutIsDropped(t *testing.T) {
	m := newMailHarness(t, nil)
	m.fail = context.DeadlineExceeded
	defer func(d time.Duration) { api.MailWait = d }(api.MailWait)
	api.MailWait = 0 // over before it starts
	for i := range 6 {
		if status, a := m.ask("a@example.com"); status != 503 {
			t.Fatalf("time-out %d: %d %+v", i, status, a)
		}
	}
}
