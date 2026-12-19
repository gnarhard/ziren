package api

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/r2"
)

func soundBankAPI(t *testing.T, bucket *r2.Bucket) (*http.ServeMux, contract.Seed) {
	t.Helper()
	seed, err := contract.LoadSeed("../../../contract")
	if err != nil {
		t.Fatal(err)
	}
	a := &API{Seed: seed, Bucket: bucket, Log: slog.New(slog.NewTextHandler(io.Discard, nil))}
	mux := http.NewServeMux()
	a.Routes(mux)
	return mux, seed
}

func TestSoundBank(t *testing.T) {
	bucket := &r2.Bucket{AccountID: "acct", Name: "ziren-audio", AccessKeyID: "key", SecretAccessKey: "secret"}
	mux, seed := soundBankAPI(t, bucket)
	if len(seed.Catalog.SoundBanks) == 0 {
		t.Fatal("the catalog lists no sound banks")
	}
	b := seed.Catalog.SoundBanks[0]

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/v1/sound-banks/"+b.ID, nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status %d: %s", rec.Code, rec.Body)
	}
	var out struct {
		URL       string `json:"url"`
		ExpiresAt string `json:"expires_at"`
		SHA256    string `json:"sha256"`
		SizeBytes int64  `json:"size_bytes"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.URL, "/ziren-audio/sound-banks/"+b.SHA256+".sf2?") || !strings.Contains(out.URL, "X-Amz-Expires=3600") {
		t.Errorf("url %q is not a one-hour GET for the bank's key", out.URL)
	}
	if out.SHA256 != b.SHA256 || out.SizeBytes != b.SizeBytes || out.ExpiresAt == "" {
		t.Errorf("got %+v, want sha %s size %d", out, b.SHA256, b.SizeBytes)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/v1/sound-banks/nope", nil))
	if rec.Code != http.StatusNotFound {
		t.Errorf("unknown bank: status %d", rec.Code)
	}
}

func TestSoundBankStorageOff(t *testing.T) {
	mux, seed := soundBankAPI(t, nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/v1/sound-banks/"+seed.Catalog.SoundBanks[0].ID, nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Errorf("status %d, want 503", rec.Code)
	}
}
