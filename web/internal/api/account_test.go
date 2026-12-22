package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestSweepFilesRetriesAndWaitsForLateUploads(t *testing.T) {
	a, u := blobAPI(t)
	ctx := context.Background()
	down := true
	var deleted []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if down {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		deleted = append(deleted, r.Method+" "+r.URL.Path)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()
	a.Bucket.Endpoint = srv.URL
	sha := strings.Repeat("a", 64)
	a.Store.AddBlob(ctx, u, sha, "video/mp4", 1)
	if err := a.Store.DeleteUser(ctx, u, func(s, ct string) string { return blobKey(u, s, ct) }); err != nil {
		t.Fatal(err)
	}
	left := func() int { f, _ := a.Store.DoomedFiles(ctx); return len(f) }

	SweepFiles(ctx, a.Store, a.Bucket, a.Log)
	if left() != 1 {
		t.Fatal("a failed delete was forgotten")
	}
	down = false
	SweepFiles(ctx, a.Store, a.Bucket, a.Log)
	if want := "DELETE /ziren-audio/users/" + u + "/blobs/" + sha + ".mp4"; len(deleted) != 1 || deleted[0] != want {
		t.Fatalf("deleted %v, want %s", deleted, want)
	}
	if left() != 1 {
		t.Fatal("forgotten while an upload link could still work")
	}
	a.Store.Now = func() time.Time { return time.Now().Add(time.Hour) }
	SweepFiles(ctx, a.Store, a.Bucket, a.Log)
	if left() != 0 || len(deleted) != 2 {
		t.Errorf("%d left, deleted %v", left(), deleted)
	}
}
