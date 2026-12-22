package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/contract"
)

func TestDeleteUser(t *testing.T) {
	s, a := open(t)
	ctx := context.Background()
	b, _ := s.UserForApple(ctx, "someone-else", "")
	seed, err := contract.LoadSeed(contractDir)
	if err != nil {
		t.Fatal(err)
	}
	s.SeedIfEmpty(ctx, a, seed.Library)
	s.SeedIfEmpty(ctx, b, seed.Library)
	app, _ := s.Issue(ctx, a, AppClient)
	claude, _ := s.Issue(ctx, a, "claude")
	code, _, _ := s.NewConnectCode(ctx, a)
	s.AddBlob(ctx, a, "sha-a", "audio/mp4", 1)
	s.AddBlob(ctx, b, "sha-b", "audio/mp4", 1)
	s.SaveAppleToken(ctx, a, "apple-old")
	s.SaveAppleToken(ctx, a, "apple-a")
	s.SaveAppleToken(ctx, b, "apple-b")

	if err := s.DeleteUser(ctx, a, func(sha, _ string) string { return "a/" + sha }); err != nil {
		t.Fatal(err)
	}
	for _, tok := range []string{app.Access, claude.Access} {
		if _, _, _, err := s.Access(ctx, tok); !errors.Is(err, ErrBadToken) {
			t.Errorf("token still works: %v", err)
		}
	}
	if _, err := s.TakeConnectCode(ctx, code); !errors.Is(err, ErrBadToken) {
		t.Errorf("connect code still works: %v", err)
	}
	for _, table := range []string{"records", "tokens", "connect_codes", "blobs", "apple_tokens"} {
		var n int
		if err := s.db.QueryRow(`SELECT count(*) FROM `+table+` WHERE user_id = ?`, a).Scan(&n); err != nil || n != 0 {
			t.Errorf("%s keeps %d rows (%v)", table, n, err)
		}
	}
	files, _ := s.DoomedFiles(ctx)
	if len(files) != 1 || files[0].Key != "a/sha-a" {
		t.Errorf("doomed files %v", files)
	}
	if doomed, err := s.DoomedAppleTokens(ctx); err != nil || len(doomed) != 1 || doomed[0] != "apple-a" {
		t.Errorf("doomed Apple tokens %v (%v)", doomed, err)
	}
	if got, _ := s.Pull(ctx, b, 0); got.Changes.Len() == 0 {
		t.Error("b lost their records")
	}
	if has, _ := s.HasBlob(ctx, b, "sha-b"); !has {
		t.Error("b lost their file")
	}
}

// Erasing the newest rows must not make their sequence numbers come round
// again, or a phone that already has them would skip the next change.
func TestPurgeKeepsSequence(t *testing.T) {
	s, u := open(t)
	ctx := context.Background()
	seed, err := contract.LoadSeed(contractDir)
	if err != nil {
		t.Fatal(err)
	}
	s.SeedIfEmpty(ctx, u, seed.Library)
	gone := seed.Library.Routines[0]
	at := contract.Time{Time: time.Now().Add(-40 * 24 * time.Hour)}
	gone.UpdatedAt, gone.DeletedAt = contract.Now(), &at
	if err := s.Put(ctx, u, contract.Changes{Routines: []contract.Routine{gone}}); err != nil {
		t.Fatal(err)
	}
	pull, _ := s.Pull(ctx, u, 0)
	since, err := ParseCursor(pull.Cursor)
	if err != nil {
		t.Fatal(err)
	}
	if n, err := s.PurgeDeleted(ctx); n != 1 || err != nil {
		t.Fatalf("purged %d: %v", n, err)
	}
	next := seed.Library.Routines[1]
	next.Name, next.UpdatedAt = "From Claude", contract.Now()
	if err := s.Put(ctx, u, contract.Changes{Routines: []contract.Routine{next}}); err != nil {
		t.Fatal(err)
	}
	got, _ := s.Pull(ctx, u, since)
	if len(got.Routines) != 1 || got.Routines[0].Name != "From Claude" {
		t.Errorf("the phone missed the change: %+v", got.Changes)
	}
}
