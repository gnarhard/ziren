package ziren

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
)

func TestOpenServesFromEmbeddedSeed(t *testing.T) {
	s, err := Open(context.Background(), Options{
		BaseURL:      "https://ziren.example.com/",
		DatabasePath: filepath.Join(t.TempDir(), "ziren.db"),
		DevLogin:     true,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	srv := httptest.NewServer(s.Handler())
	defer srv.Close()

	res, err := http.Get(srv.URL + "/.well-known/oauth-authorization-server")
	if err != nil {
		t.Fatal(err)
	}
	var meta struct{ Issuer string }
	json.NewDecoder(res.Body).Decode(&meta)
	res.Body.Close()
	if meta.Issuer != "https://ziren.example.com" {
		t.Fatalf("issuer %q", meta.Issuer)
	}

	res, err = http.Post(srv.URL+"/api/v1/auth/dev", "application/json", nil)
	if err != nil {
		t.Fatal(err)
	}
	var tok struct {
		AccessToken string `json:"access_token"`
	}
	json.NewDecoder(res.Body).Decode(&tok)
	res.Body.Close()
	req, _ := http.NewRequest("GET", srv.URL+"/api/v1/sync", nil)
	req.Header.Set("Authorization", "Bearer "+tok.AccessToken)
	res, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var pull struct {
		Routines []json.RawMessage `json:"routines"`
	}
	json.NewDecoder(res.Body).Decode(&pull)
	res.Body.Close()
	if len(pull.Routines) != 3 {
		t.Fatalf("a new singer should get the 3 seed routines, got %d", len(pull.Routines))
	}
}

func TestOpenNeedsBaseAndDatabase(t *testing.T) {
	if _, err := Open(context.Background(), Options{BaseURL: "https://x"}); err == nil {
		t.Fatal("no error without DatabasePath")
	}
}
