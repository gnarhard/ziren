package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// sharing gives two singers the seed library with every pack shared, b's newer.
func sharing(t *testing.T) (s *Store, a, b string, p contract.Pack) {
	t.Helper()
	s, a = open(t)
	ctx := context.Background()
	b, _ = s.UserForApple(ctx, "someone-else", "")
	seed, err := contract.LoadSeed(contractDir)
	if err != nil {
		t.Fatal(err)
	}
	p = seed.Library.Packs[0]
	p.Shared = true
	for i, u := range []string{a, b} {
		if _, err := s.SeedIfEmpty(ctx, u, seed.Library); err != nil {
			t.Fatal(err)
		}
		p.UpdatedAt = contract.Time{Time: contract.Now().Add(time.Duration(i) * time.Second)}
		if err := s.Put(ctx, u, contract.Changes{Packs: []contract.Pack{p}}); err != nil {
			t.Fatal(err)
		}
	}
	return s, a, b, p
}

func listed(t *testing.T, s *Store) []contract.DiscoverPack {
	t.Helper()
	got, err := s.Discover(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	return got
}

func TestReportAndTakeDown(t *testing.T) {
	s, a, b, p := sharing(t)
	ctx := context.Background()
	all := listed(t, s)
	if len(all) != 2 || all[0].OwnerKey == all[1].OwnerKey || len(all[0].OwnerKey) != 32 {
		t.Fatalf("%d packs, owner keys %q %q", len(all), all[0].OwnerKey, all[1].OwnerKey)
	}
	for _, reason := range []string{"spam", "offensive", "offensive"} {
		if err := s.Report(ctx, all[0].ID, reason); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.Report(ctx, "nope", "spam"); !errors.Is(err, ErrNotFound) {
		t.Errorf("reporting an unlisted pack: %v", err)
	}
	if len(listed(t, s)) != 2 {
		t.Error("a report alone hid a pack")
	}
	m, err := s.Moderation(ctx)
	if err != nil || len(m) != 1 {
		t.Fatalf("%v %v", m, err)
	}
	if m[0].UserID != b || m[0].PackID != p.ID || !m[0].Shared || m[0].Hidden || len(m[0].Pack.Routines) != 4 ||
		len(m[0].Reports) != 2 || m[0].Reports[0].Reason != "offensive" || m[0].Reports[0].Count != 2 {
		t.Errorf("%+v", m[0])
	}

	// Taken down, b's copy goes; a's copy of the same seed pack stays.
	if err := s.HideFromDiscover(ctx, b, p.ID); err != nil {
		t.Fatal(err)
	}
	if got := listed(t, s); len(got) != 1 || got[0].ID != all[1].ID {
		t.Errorf("after the take-down: %d packs", len(got))
	}
	if err := s.Report(ctx, all[0].ID, "spam"); !errors.Is(err, ErrNotFound) {
		t.Errorf("reporting a pack that was taken down: %v", err)
	}
	if m, _ = s.Moderation(ctx); len(m) != 1 || !m[0].Hidden || len(m[0].Reports) != 0 {
		t.Errorf("%+v", m)
	}
	s.AllowInDiscover(ctx, b, p.ID)
	if m, _ = s.Moderation(ctx); len(m) != 0 || len(listed(t, s)) != 2 {
		t.Error("allowing the pack again didn't undo the take-down")
	}

	// Stopping a singer covers packs they share later.
	if err := s.HideFromDiscover(ctx, a, ""); err != nil {
		t.Fatal(err)
	}
	p.UpdatedAt = contract.Time{Time: contract.Now().Add(time.Minute)}
	s.Put(ctx, a, contract.Changes{Packs: []contract.Pack{p}})
	if got := listed(t, s); len(got) != 1 || got[0].ID != all[0].ID {
		t.Errorf("after stopping a singer: %d packs", len(got))
	}
	if m, _ = s.Moderation(ctx); len(m) != 1 || m[0].PackID != "" || !m[0].Hidden {
		t.Errorf("%+v", m)
	}
	// Their account can still be deleted, and takes the rows with it.
	if err := s.DeleteUser(ctx, a, func(string, string) string { return "x" }); err != nil {
		t.Fatal(err)
	}
	if m, _ = s.Moderation(ctx); len(m) != 0 {
		t.Errorf("%+v", m)
	}
	if err := s.HideFromDiscover(ctx, a, ""); !errors.Is(err, ErrNotFound) {
		t.Errorf("hiding a deleted singer: %v", err)
	}
}

func TestWordFilter(t *testing.T) {
	s, _, b, p := sharing(t)
	ctx := context.Background()
	s.SetDisplayName(ctx, b, "Total SLUTS")
	if got := listed(t, s); len(got) != 1 {
		t.Errorf("a crude name is listed: %d packs", len(got))
	}
	s.SetDisplayName(ctx, b, "Bea")
	p.Name, p.UpdatedAt = "Scunthorpe grapes, therapist-approved", contract.Time{Time: contract.Now().Add(time.Minute)}
	s.Put(ctx, b, contract.Changes{Packs: []contract.Pack{p}})
	if got := listed(t, s); len(got) != 2 {
		t.Errorf("an ordinary name was caught: %d packs", len(got))
	}
}
