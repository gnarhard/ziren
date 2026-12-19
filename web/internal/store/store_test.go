package store

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/contract"
)

const contractDir = "../../../contract"

func open(t *testing.T) (*Store, string) {
	t.Helper()
	s, err := Open(context.Background(), ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	u, err := s.UserForApple(context.Background(), "test-"+t.Name(), "")
	if err != nil {
		t.Fatal(err)
	}
	return s, u
}

type syncFixture struct {
	Description string `json:"description"`
	Steps       []struct {
		Push           *contract.Changes        `json:"push"`
		Pull           *struct{ Since *string } `json:"pull"`
		SetDisplayName *string                  `json:"set_display_name"`
		Expect         struct {
			Accepted *int `json:"accepted"`
			Rejected []struct {
				Type, ID, Reason string
				CurrentName      string `json:"current_name"`
			} `json:"rejected"`
			Packs     []string `json:"packs"`
			Exercises []string `json:"exercises"`
			Routines  []string `json:"routines"`
			Names     []string `json:"names"`
			Deleted   []string `json:"deleted"`
			HasMore   bool     `json:"has_more"`
			// Owner "self" means every pulled pack's owner_id is the singer.
			Owner        string          `json:"owner"`
			OwnerName    json.RawMessage `json:"owner_name"`
			Descriptions []string        `json:"descriptions"`
			Shared       []bool          `json:"shared"`
			Prices       []*int          `json:"prices"`
		} `json:"expect"`
	} `json:"steps"`
}

func ids[T any](xs []T, id func(T) string) []string {
	out := []string{}
	for _, x := range xs {
		out = append(out, id(x))
	}
	return out
}

func eq(a, b []string) bool {
	if a == nil {
		a = []string{}
	}
	if b == nil {
		b = []string{}
	}
	return slices.Equal(a, b)
}

func TestSyncFixtures(t *testing.T) {
	files, _ := filepath.Glob(filepath.Join(contractDir, "fixtures", "sync", "*.json"))
	if len(files) == 0 {
		t.Fatal("no sync fixtures")
	}
	for _, f := range files {
		t.Run(filepath.Base(f), func(t *testing.T) {
			raw, err := os.ReadFile(f)
			if err != nil {
				t.Fatal(err)
			}
			var fx syncFixture
			if err := json.Unmarshal(raw, &fx); err != nil {
				t.Fatal(err)
			}
			s, u := open(t)
			ctx := context.Background()
			last := int64(0)
			for i, step := range fx.Steps {
				want := step.Expect
				switch {
				case step.SetDisplayName != nil:
					if err := s.SetDisplayName(ctx, u, *step.SetDisplayName); err != nil {
						t.Fatalf("step %d: %v", i+1, err)
					}
				case step.Push != nil:
					got, err := s.Push(ctx, u, *step.Push)
					if err != nil {
						t.Fatalf("step %d: %v", i+1, err)
					}
					if want.Accepted != nil && got.Accepted != *want.Accepted {
						t.Errorf("step %d: accepted %d, want %d (rejected %+v)", i+1, got.Accepted, *want.Accepted, got.Rejected)
					}
					if len(got.Rejected) != len(want.Rejected) {
						t.Fatalf("step %d: rejected %+v, want %+v", i+1, got.Rejected, want.Rejected)
					}
					for j, r := range want.Rejected {
						g := got.Rejected[j]
						if g.Type != r.Type || g.ID != r.ID || g.Reason != r.Reason {
							t.Errorf("step %d: rejected[%d] = %s %s %s, want %s %s %s", i+1, j, g.Type, g.ID, g.Reason, r.Type, r.ID, r.Reason)
						}
						if r.CurrentName != "" {
							var cur struct{ Name string }
							json.Unmarshal(g.Current, &cur)
							if cur.Name != r.CurrentName {
								t.Errorf("step %d: current copy is %q, want %q", i+1, cur.Name, r.CurrentName)
							}
						}
					}
				case step.Pull != nil:
					since := int64(0)
					if step.Pull.Since != nil && *step.Pull.Since == "last" {
						since = last
					}
					got, err := s.Pull(ctx, u, since)
					if err != nil {
						t.Fatalf("step %d: %v", i+1, err)
					}
					if last, err = ParseCursor(got.Cursor); err != nil {
						t.Fatal(err)
					}
					if want.Packs != nil && !eq(ids(got.Packs, func(p contract.Pack) string { return p.ID }), want.Packs) {
						t.Errorf("step %d: packs %v, want %v", i+1, ids(got.Packs, func(p contract.Pack) string { return p.ID }), want.Packs)
					}
					if want.Exercises != nil && !eq(ids(got.Exercises, func(e contract.Exercise) string { return e.ID }), want.Exercises) {
						t.Errorf("step %d: exercises differ", i+1)
					}
					if want.Routines != nil && !eq(ids(got.Routines, func(r contract.Routine) string { return r.ID }), want.Routines) {
						t.Errorf("step %d: routines differ", i+1)
					}
					if want.Names != nil && !eq(ids(got.Exercises, func(e contract.Exercise) string { return e.Name }), want.Names) {
						t.Errorf("step %d: names %v, want %v", i+1, ids(got.Exercises, func(e contract.Exercise) string { return e.Name }), want.Names)
					}
					for _, p := range got.Packs {
						if want.Owner == "self" && (p.OwnerID == nil || *p.OwnerID != u) {
							t.Errorf("step %d: pack %s owner_id %v, want the singer", i+1, p.ID, p.OwnerID)
						}
						if want.OwnerName != nil {
							var name *string
							json.Unmarshal(want.OwnerName, &name)
							if (name == nil) != (p.OwnerName == nil) || name != nil && *name != *p.OwnerName {
								t.Errorf("step %d: pack %s owner_name %v, want %s", i+1, p.ID, p.OwnerName, want.OwnerName)
							}
						}
					}
					if want.Shared != nil {
						shared := []bool{}
						for _, p := range got.Packs {
							shared = append(shared, p.Shared)
						}
						if !slices.Equal(shared, want.Shared) {
							t.Errorf("step %d: shared %v, want %v", i+1, shared, want.Shared)
						}
					}
					if want.Prices != nil {
						if len(got.Packs) != len(want.Prices) {
							t.Fatalf("step %d: %d packs, want %d prices", i+1, len(got.Packs), len(want.Prices))
						}
						for j, p := range got.Packs {
							w := want.Prices[j]
							if (w == nil) != (p.PriceCents == nil) || w != nil && *w != *p.PriceCents {
								t.Errorf("step %d: pack %s price_cents %v, want %v", i+1, p.ID, p.PriceCents, w)
							}
						}
					}
					if want.Descriptions != nil {
						var ds []string
						for _, r := range got.Routines {
							if r.Description != nil {
								ds = append(ds, *r.Description)
							}
						}
						if !eq(ds, want.Descriptions) {
							t.Errorf("step %d: descriptions %v, want %v", i+1, ds, want.Descriptions)
						}
					}
					var deleted []string
					for _, p := range got.Packs {
						if p.DeletedAt != nil {
							deleted = append(deleted, p.ID)
						}
					}
					if want.Deleted != nil && !eq(deleted, want.Deleted) {
						t.Errorf("step %d: deleted %v, want %v", i+1, deleted, want.Deleted)
					}
					if got.HasMore != want.HasMore {
						t.Errorf("step %d: has_more %v", i+1, got.HasMore)
					}
				}
			}
		})
	}
}

func TestSingersAreSeparate(t *testing.T) {
	s, a := open(t)
	ctx := context.Background()
	b, _ := s.UserForApple(ctx, "someone-else", "")
	seed, err := contract.LoadSeed(contractDir)
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := s.SeedIfEmpty(ctx, a, seed.Library); !ok || err != nil {
		t.Fatalf("seed a: %v %v", ok, err)
	}
	if ok, _ := s.SeedIfEmpty(ctx, a, seed.Library); ok {
		t.Error("seeded twice")
	}
	got, _ := s.Pull(ctx, b, 0)
	if got.Changes.Len() != 0 {
		t.Errorf("b sees %d of a's records", got.Changes.Len())
	}
	if _, err := s.Routine(ctx, b, seed.Library.Routines[0].ID); !errors.Is(err, ErrNotFound) {
		t.Errorf("b can read a's routine: %v", err)
	}
	// b can use the same IDs without touching a's copies.
	s.SeedIfEmpty(ctx, b, seed.Library)
	r := seed.Library.Routines[0]
	r.Name, r.UpdatedAt = "b's quick", contract.Time{Time: time.Now()}
	if resp, _ := s.Push(ctx, b, contract.Changes{Routines: []contract.Routine{r}}); resp.Accepted != 1 {
		t.Fatalf("push: %+v", resp)
	}
	ra, _ := s.Routine(ctx, a, r.ID)
	if ra.Name != "Quick" {
		t.Errorf("a's routine became %q", ra.Name)
	}
}

func TestPullPages(t *testing.T) {
	s, u := open(t)
	ctx := context.Background()
	var c contract.Changes
	for i := range PageSize + 3 {
		id := contract.Time{Time: time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)}
		c.Packs = append(c.Packs, contract.Pack{Base: contract.Base{ID: uuidN(i), UpdatedAt: id}, Name: "p", Color: "#000000", Sort: i})
	}
	if err := s.Put(ctx, u, c); err != nil {
		t.Fatal(err)
	}
	first, _ := s.Pull(ctx, u, 0)
	if len(first.Packs) != PageSize || !first.HasMore {
		t.Fatalf("first page: %d has_more=%v", len(first.Packs), first.HasMore)
	}
	since, _ := ParseCursor(first.Cursor)
	second, _ := s.Pull(ctx, u, since)
	if len(second.Packs) != 3 || second.HasMore {
		t.Fatalf("second page: %d has_more=%v", len(second.Packs), second.HasMore)
	}
	since, _ = ParseCursor(second.Cursor)
	third, _ := s.Pull(ctx, u, since)
	if third.Changes.Len() != 0 || third.Cursor != second.Cursor {
		t.Fatalf("third page: %d cursor %s", third.Changes.Len(), third.Cursor)
	}
}

func uuidN(i int) string {
	const hex = "0123456789abcdef"
	b := []byte("00000000-0000-4000-8000-000000000000")
	for p, n := len(b)-1, i; n > 0; p-- {
		b[p] = hex[n%16]
		n /= 16
	}
	return string(b)
}

func TestTokens(t *testing.T) {
	s, u := open(t)
	ctx := context.Background()
	now := time.Now()
	s.Now = func() time.Time { return now }
	p, err := s.Issue(ctx, u, AppClient)
	if err != nil {
		t.Fatal(err)
	}
	if got, client, _, err := s.Access(ctx, p.Access); err != nil || got != u || client != AppClient {
		t.Fatalf("access: %v %v %v", got, client, err)
	}
	next, err := s.Refresh(ctx, p.Refresh, AppClient)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.Refresh(ctx, p.Refresh, "someone"); !errors.Is(err, ErrBadToken) {
		t.Errorf("refresh as another client: %v", err)
	}
	now = now.Add(5 * time.Minute) // past the grace period
	if _, err := s.Refresh(ctx, p.Refresh, AppClient); !errors.Is(err, ErrBadToken) {
		t.Fatalf("reused refresh token: %v", err)
	}
	if _, _, _, err := s.Access(ctx, next.Access); !errors.Is(err, ErrBadToken) {
		t.Errorf("reuse should end the whole grant, but its access token still works: %v", err)
	}
	q, _ := s.Issue(ctx, u, AppClient)
	now = now.Add(AccessLife + time.Second)
	if _, _, _, err := s.Access(ctx, q.Access); !errors.Is(err, ErrBadToken) {
		t.Errorf("expired access token works: %v", err)
	}
	if err := s.Revoke(ctx, q.Refresh); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Refresh(ctx, q.Refresh, AppClient); !errors.Is(err, ErrBadToken) {
		t.Errorf("revoked refresh token works: %v", err)
	}
}

func TestConnectCodes(t *testing.T) {
	s, u := open(t)
	ctx := context.Background()
	now := time.Now()
	s.Now = func() time.Time { return now }
	code, _, err := s.NewConnectCode(ctx, u)
	if err != nil {
		t.Fatal(err)
	}
	if len(code) != 6 {
		t.Fatalf("code %q", code)
	}
	if got, err := s.TakeConnectCode(ctx, " "+code[:3]+"-"+code[3:]+" "); err != nil || got != u {
		t.Fatalf("take with dash and spaces: %q %v", got, err)
	}
	if _, err := s.TakeConnectCode(ctx, code); !errors.Is(err, ErrBadToken) {
		t.Errorf("code used twice: %v", err)
	}
	old, _, _ := s.NewConnectCode(ctx, u)
	now = now.Add(11 * time.Minute)
	if _, err := s.TakeConnectCode(ctx, old); !errors.Is(err, ErrBadToken) {
		t.Errorf("expired code works: %v", err)
	}
}
