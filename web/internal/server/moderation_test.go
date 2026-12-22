package server

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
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
	const key = "a-long-moderation-key"
	cfg := Config{BaseURL: "https://z.example", Store: db, Apple: fakeApple{}, Seed: seed,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)), ModerationKey: key}
	h := New(cfg)
	call := func(h http.Handler, method, path, pass, body, site string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, "https://z.example"+path, strings.NewReader(body))
		if strings.HasPrefix(body, "{") {
			r.Header.Set("Content-Type", "application/json")
		} else {
			r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		}
		if pass != "" {
			r.SetBasicAuth("me", pass)
		}
		if site != "" {
			r.Header.Set("Sec-Fetch-Site", site)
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
		if w := call(h, "POST", c.path, "", c.body, ""); w.Code != c.want {
			t.Errorf("%s %s: %d %s, want %d", c.path, c.body, w.Code, w.Body, c.want)
		}
	}

	hide := url.Values{"user": {user}, "pack": {p.ID}, "do": {"hide"}}.Encode()
	for _, pass := range []string{"", "wrong"} {
		if w := call(h, "GET", "/moderation", pass, "", ""); w.Code != 401 || strings.Contains(w.Body.String(), "Bold") {
			t.Errorf("password %q: %d", pass, w.Code)
		}
		if w := call(h, "POST", "/moderation", pass, hide, "same-origin"); w.Code != 401 {
			t.Errorf("post with password %q: %d", pass, w.Code)
		}
	}
	if w := call(h, "GET", "/moderation", key, "", ""); w.Code != 200 || !strings.Contains(w.Body.String(), "1 × spam") ||
		!strings.Contains(w.Body.String(), "&lt;b&gt;Bold") || !strings.Contains(w.Body.String(), "Take down") {
		t.Errorf("%d %s", w.Code, w.Body)
	}
	if w := call(h, "POST", "/moderation", key, hide, "cross-site"); w.Code != 403 {
		t.Errorf("post from another site: %d", w.Code)
	}
	if got, _ := db.Discover(ctx); len(got) != 1 {
		t.Fatal("a refused post took the pack down")
	}
	if w := call(h, "POST", "/moderation", key, hide, "same-origin"); w.Code != 303 {
		t.Errorf("take down: %d %s", w.Code, w.Body)
	}
	if got, _ := db.Discover(ctx); len(got) != 0 {
		t.Error("the pack is still listed")
	}

	cfg.ModerationKey = ""
	if w := call(New(cfg), "GET", "/moderation", "", "", ""); w.Code != 404 {
		t.Errorf("with no key set: %d", w.Code)
	}
}
