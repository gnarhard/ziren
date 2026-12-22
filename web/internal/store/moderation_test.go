package store

import (
	"context"
	"encoding/base64"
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
	m, err := s.Moderated(ctx, b, p.ID)
	if err != nil || !m.Shared || m.Hidden || m.SingerHidden || len(m.Pack.Routines) != 4 ||
		len(m.Reports) != 2 || m.Reports[0].Reason != "offensive" || m.Reports[0].Count != 2 {
		t.Errorf("%+v %v", m, err)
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
	if m, _ = s.Moderated(ctx, b, p.ID); !m.Hidden || len(m.Reports) != 0 {
		t.Errorf("%+v", m)
	}
	s.AllowInDiscover(ctx, b, p.ID)
	if len(listed(t, s)) != 2 {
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
	s.AllowInDiscover(ctx, a, p.ID)
	if len(listed(t, s)) != 2 {
		t.Error("allowing one of their packs didn't undo stopping the singer")
	}
	// Their account can still be deleted, and takes the rows with it.
	s.HideFromDiscover(ctx, a, "")
	if err := s.DeleteUser(ctx, a, func(string, string) string { return "x" }); err != nil {
		t.Fatal(err)
	}
	if _, err = s.Moderated(ctx, a, p.ID); !errors.Is(err, ErrNotFound) {
		t.Error(err)
	}
	if err := s.HideFromDiscover(ctx, a, ""); !errors.Is(err, ErrNotFound) {
		t.Errorf("hiding a deleted singer: %v", err)
	}
}

func TestDueAlerts(t *testing.T) {
	s, _, b, p := sharing(t)
	ctx := context.Background()
	now := time.Now()
	s.Now = func() time.Time { return now }
	id := listed(t, s)[0].ID
	due := func(want int, when string) []Moderated {
		t.Helper()
		got, err := s.DueAlerts(ctx)
		if err != nil || len(got) != want {
			t.Fatalf("%s: %d due, %v; want %d", when, len(got), err, want)
		}
		return got
	}
	due(0, "before any report")
	s.Report(ctx, id, "spam")
	due(1, "after a report")
	got := due(1, "when the alert wasn't sent")
	if got[0].UserID != b || got[0].PackID != p.ID {
		t.Errorf("%+v", got[0])
	}
	now = now.Add(time.Second)
	if err := s.Alerted(ctx, got, now); err != nil {
		t.Fatal(err)
	}
	now = now.Add(time.Hour)
	s.Report(ctx, id, "offensive")
	due(0, "an hour after the alert")
	now = now.Add(24 * time.Hour)
	s.Alerted(ctx, due(1, "a day after, with a new report"), now.Add(time.Second))
	now = now.Add(48 * time.Hour)
	due(0, "later, with nothing new")
}

func TestModerationToken(t *testing.T) {
	s, a, b, p := sharing(t)
	token := s.ModerationToken(b, p.ID)
	if u, k, ok := s.OpenModerationToken(token); !ok || u != b || k != p.ID {
		t.Errorf("%q %q %v", u, k, ok)
	}
	raw, _ := base64.RawURLEncoding.DecodeString(token)
	forged := base64.RawURLEncoding.EncodeToString(append(raw[:32:32], a+"\x00"+p.ID...))
	for _, bad := range []string{"", "x", "!!", token[:len(token)-4], forged} {
		if _, _, ok := s.OpenModerationToken(bad); ok {
			t.Errorf("opened %q", bad)
		}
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
