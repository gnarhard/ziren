package store

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/contract"
)

func TestDiscover(t *testing.T) {
	s, a := open(t)
	ctx := context.Background()
	b, _ := s.UserForApple(ctx, "someone-else", "")
	seed, err := contract.LoadSeed(contractDir)
	if err != nil {
		t.Fatal(err)
	}
	s.SeedIfEmpty(ctx, a, seed.Library)
	s.SeedIfEmpty(ctx, b, seed.Library)
	s.SetDisplayName(ctx, b, "Bea")
	if got, err := s.Discover(ctx); err != nil || got == nil || len(got) != 0 {
		t.Fatalf("nothing is shared yet: %v %v", got, err)
	}

	// Both share the same seed pack; b's later. a's first exercise has files.
	sha, name, ms := strings.Repeat("a", 64), "secret file.m4a", 900
	e := seed.Library.Exercises[0]
	e.UpdatedAt = contract.Now()
	e.Cue.AudioSHA256, e.Cue.AudioMS = &sha, &ms
	e.Media = &contract.Media{SHA256: sha, Kind: "audio", ContentType: "audio/mp4", SizeBytes: 9, DurationMS: 900, Name: &name}
	unused := e
	unused.ID, unused.Name = "99999999-9999-4999-8999-999999999999", "Private exercise"
	p := seed.Library.Packs[0]
	p.Shared, p.UpdatedAt = true, contract.Now()
	empty := p
	empty.ID, empty.Name = "88888888-8888-4888-8888-888888888888", "Empty"
	if err := s.Put(ctx, a, contract.Changes{Packs: []contract.Pack{p, empty}, Exercises: []contract.Exercise{e, unused}}); err != nil {
		t.Fatal(err)
	}
	p.UpdatedAt = contract.Time{Time: p.UpdatedAt.Add(time.Second)}
	if err := s.Put(ctx, b, contract.Changes{Packs: []contract.Pack{p}}); err != nil {
		t.Fatal(err)
	}

	got, err := s.Discover(ctx)
	if err != nil || len(got) != 2 {
		t.Fatalf("%d packs, %v", len(got), err)
	}
	if got[0].OwnerName == nil || *got[0].OwnerName != "Bea" || got[1].OwnerName != nil {
		t.Errorf("owners %v %v, want b's newer pack first", got[0].OwnerName, got[1].OwnerName)
	}
	if got[0].ID == got[1].ID {
		t.Error("two singers' copies of a seed pack share a listing ID")
	}
	if len(got[1].Routines) != 3 || len(got[1].Exercises) != 14 {
		t.Errorf("%d routines, %d exercises", len(got[1].Routines), len(got[1].Exercises))
	}
	raw, _ := json.Marshal(got)
	for _, private := range []string{a, b, sha, name, "Private exercise"} {
		if strings.Contains(string(raw), private) {
			t.Errorf("Discover gives away %q", private)
		}
	}

	// Unshared, or with its owner gone, a pack leaves the list.
	p.Shared, p.UpdatedAt = false, contract.Time{Time: p.UpdatedAt.Add(time.Second)}
	s.Put(ctx, b, contract.Changes{Packs: []contract.Pack{p}})
	s.DeleteUser(ctx, a, func(string, string) string { return "x" })
	if got, _ := s.Discover(ctx); len(got) != 0 {
		t.Errorf("still lists %d", len(got))
	}
}
