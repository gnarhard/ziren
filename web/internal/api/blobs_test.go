package api

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gnarhard/ziren/web/internal/r2"
	"github.com/gnarhard/ziren/web/internal/store"
)

func blobAPI(t *testing.T) (*API, string) {
	t.Helper()
	s, err := store.Open(context.Background(), ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	u, err := s.UserForApple(context.Background(), "test-"+t.Name(), "")
	if err != nil {
		t.Fatal(err)
	}
	bucket := &r2.Bucket{AccountID: "acct", Name: "ziren-audio", AccessKeyID: "key", SecretAccessKey: "secret"}
	return &API{Store: s, Bucket: bucket, Log: slog.New(slog.NewTextHandler(io.Discard, nil))}, u
}

func asUser(r *http.Request, u string) *http.Request {
	return r.WithContext(context.WithValue(r.Context(), userKey{}, u))
}

func postBlob(t *testing.T, a *API, u, sha, contentType string, size int64) (int, map[string]any) {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"sha256": sha, "size": size, "content_type": contentType})
	rec := httptest.NewRecorder()
	a.newBlob(rec, asUser(httptest.NewRequest("POST", "/api/v1/blobs", bytes.NewReader(body)), u))
	var out map[string]any
	json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

func errCode(out map[string]any) string {
	e, _ := out["error"].(map[string]any)
	c, _ := e["code"].(string)
	return c
}

func TestBlobVideoAccepted(t *testing.T) {
	a, u := blobAPI(t)
	sha := strings.Repeat("c", 64)
	code, out := postBlob(t, a, u, sha, "video/mp4", 150<<20)
	if code != http.StatusOK {
		t.Fatalf("status %d: %v", code, out)
	}
	if url, _ := out["upload_url"].(string); !strings.Contains(url, "/blobs/"+sha+".mp4?") {
		t.Errorf("upload url %q is not for an .mp4 key", url)
	}
}

func TestBlobLimits(t *testing.T) {
	a, u := blobAPI(t)
	for _, c := range []struct {
		name, contentType string
		size              int64
		want              string
	}{
		{"audio over 25 MB", "audio/mp4", 25<<20 + 1, "bad_size"},
		{"video over 200 MB", "video/mp4", 200<<20 + 1, "bad_size"},
		{"quicktime", "video/quicktime", 1000, "bad_type"},
	} {
		code, out := postBlob(t, a, u, strings.Repeat("d", 64), c.contentType, c.size)
		if code != http.StatusBadRequest || errCode(out) != c.want {
			t.Errorf("%s: %d %v, want 400 %s", c.name, code, out, c.want)
		}
	}
	if code, out := postBlob(t, a, u, strings.Repeat("e", 64), "audio/mp4", 25<<20); code != http.StatusOK {
		t.Errorf("audio at 25 MB: %d %v", code, out)
	}
}

func TestBlobGetUsesStoredType(t *testing.T) {
	a, u := blobAPI(t)
	ctx := context.Background()
	video, audio := strings.Repeat("1", 64), strings.Repeat("2", 64)
	if err := a.Store.AddBlob(ctx, u, video, "video/mp4", 100); err != nil {
		t.Fatal(err)
	}
	if err := a.Store.AddBlob(ctx, u, audio, "audio/mp4", 100); err != nil {
		t.Fatal(err)
	}
	for sha, ext := range map[string]string{video: ".mp4", audio: ".m4a"} {
		r := asUser(httptest.NewRequest("GET", "/api/v1/blobs/"+sha, nil), u)
		r.SetPathValue("sha256", sha)
		rec := httptest.NewRecorder()
		a.getBlob(rec, r)
		var out struct{ URL string }
		json.Unmarshal(rec.Body.Bytes(), &out)
		if rec.Code != http.StatusOK || !strings.Contains(out.URL, "/blobs/"+sha+ext+"?") {
			t.Errorf("%s: %d %q, want a %s key", ext, rec.Code, out.URL, ext)
		}
	}
}
