package server

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"

	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/store"
)

func TestModeration(t *testing.T) {
	ctx := context.Background()
	db, err := store.Open(ctx, ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	seed, err := contract.LoadSeed("../../../contract")
	if err != nil {
		t.Fatal(err)
	}
	user, _ := db.UserForApple(ctx, "x", "")
	db.SeedIfEmpty(ctx, user, seed.Library)
	p := seed.Library.Packs[0]
	p.Name, p.Shared, p.UpdatedAt = "<b>Bold</b>", true, contract.Now()
	if err := db.Put(ctx, user, contract.Changes{Packs: []contract.Pack{p}}); err != nil {
		t.Fatal(err)
	}
	h := New(Config{BaseURL: "https://z.example", Store: db, Apple: fakeApple{}, Seed: seed,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil))})
	call := func(method, path, body string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, "https://z.example"+path, strings.NewReader(body))
		if !strings.HasPrefix(body, "{") {
			r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	listing, _ := db.Discover(ctx)
	reports := "/api/v1/discover/" + listing[0].ID + "/reports"
	for _, c := range []struct {
		path, body string
		want       int
	}{
		{reports, `{"reason":"spam"}`, 204},
		{reports, `{"reason":"boring"}`, 400},
		{"/api/v1/discover/nope/reports", `{"reason":"spam"}`, 404},
	} {
		if w := call("POST", c.path, c.body); w.Code != c.want {
			t.Errorf("%s %s: %d %s, want %d", c.path, c.body, w.Code, w.Body, c.want)
		}
	}

	// A failed alert is sent again; a sent one isn't.
	var subject, text string
	fail := func(context.Context, string, string) error { return errors.New("mail is down") }
	keep := func(_ context.Context, s, t string) error { subject, text = s, t; return nil }
	if tried, err := sendAlert(ctx, db, "https://z.example", fail); !tried || err == nil {
		t.Errorf("failing alert: %v %v", tried, err)
	}
	if tried, err := sendAlert(ctx, db, "https://z.example", keep); !tried || err != nil {
		t.Fatalf("alert: %v %v", tried, err)
	}
	if tried, _ := sendAlert(ctx, db, "https://z.example", keep); tried {
		t.Error("the same report was alerted twice")
	}
	if subject != "Ziren: a shared pack was reported" || !strings.Contains(text, "Reported as spam: 1") || !strings.Contains(text, "<b>Bold</b>") {
		t.Errorf("%s\n%s", subject, text)
	}
	link := regexp.MustCompile(`https://z\.example(/moderation\?t=(\S+))`).FindStringSubmatch(text)
	if link == nil {
		t.Fatal("no link in the alert")
	}

	// Opening the link changes nothing; its buttons do.
	if w := call("GET", link[1], ""); w.Code != 200 || !strings.Contains(w.Body.String(), "1 × spam") ||
		!strings.Contains(w.Body.String(), "&lt;b&gt;Bold") || !strings.Contains(w.Body.String(), "Take this pack down") {
		t.Errorf("%d %s", w.Code, w.Body)
	}
	press := func(token, do string) int {
		return call("POST", "/moderation", url.Values{"t": {token}, "do": {do}}.Encode()).Code
	}
	count := func() int { got, _ := db.Discover(ctx); return len(got) }
	if w := call("GET", "/moderation?t=forged", ""); w.Code != 404 || press("forged", "hide") != 404 || press(link[2], "x") != 400 || count() != 1 {
		t.Errorf("a bad link or button worked: %d, %d listed", w.Code, count())
	}
	for _, c := range []struct {
		do     string
		listed int
		says   string
	}{
		{"hide", 0, "This pack is kept out"}, {"allow", 1, "No open reports"},
		{"hide-singer", 0, "Everything by this singer is kept out"}, {"allow", 1, "This pack is allowed"},
	} {
		if code := press(link[2], c.do); code != 303 || count() != c.listed {
			t.Errorf("%s: %d, %d listed", c.do, code, count())
		}
		if w := call("GET", link[1], ""); !strings.Contains(w.Body.String(), c.says) {
			t.Errorf("after %s the page doesn't say %q", c.do, c.says)
		}
	}
}
