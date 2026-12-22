package api

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/gnarhard/ziren/web/internal/auth"
)

type fakeApple struct {
	down    bool
	revoked chan string
}

func (f *fakeApple) Verify(context.Context, string, string) (auth.Identity, error) {
	return auth.Identity{Subject: "sub"}, nil
}

func (f *fakeApple) Exchange(_ context.Context, code string) (string, error) {
	if f.down {
		return "", errors.New("down")
	}
	return "token-for-" + code, nil
}

func (f *fakeApple) Revoke(_ context.Context, token string) error {
	if f.down {
		return errors.New("down")
	}
	f.revoked <- token
	return nil
}

func TestDeletingAnAccountTellsApple(t *testing.T) {
	a, _ := blobAPI(t)
	ctx := context.Background()
	f := &fakeApple{revoked: make(chan string, 5)}
	a.Apple, a.Grants = f, f
	signIn := func(body string) string {
		t.Helper()
		w := httptest.NewRecorder()
		a.signInApple(w, httptest.NewRequest("POST", "/", strings.NewReader(body)))
		if w.Code != http.StatusOK {
			t.Fatalf("sign in: %d %s", w.Code, w.Body)
		}
		u, err := a.Store.UserForApple(ctx, "sub", "")
		if err != nil {
			t.Fatal(err)
		}
		return u
	}
	doomed := func() []string { d, _ := a.Store.DoomedAppleTokens(ctx); return d }
	drop := func(u string) {
		t.Helper()
		if err := a.Store.DeleteUser(ctx, u, func(string, string) string { return "x" }); err != nil {
			t.Fatal(err)
		}
	}

	// Apple being down stops neither the deletion nor, later, the revoking.
	u := signIn(`{"identity_token":"t","nonce":"n","authorization_code":"c1"}`)
	drop(u)
	f.down = true
	SweepApple(ctx, a.Store, f, a.Log)
	if !slices.Equal(doomed(), []string{"token-for-c1"}) {
		t.Fatalf("a failed revoke was forgotten: %v", doomed())
	}
	f.down = false
	SweepApple(ctx, a.Store, f, a.Log)
	if len(doomed()) != 0 || <-f.revoked != "token-for-c1" {
		t.Errorf("not revoked; left %v", doomed())
	}

	// Older apps send no code, and Apple may refuse one. Both still sign in.
	drop(signIn(`{"identity_token":"t","nonce":"n"}`))
	f.down = true
	drop(signIn(`{"identity_token":"t","nonce":"n","authorization_code":"c2"}`))
	f.down = false
	if len(doomed()) != 0 {
		t.Errorf("doomed %v", doomed())
	}

	// The delete endpoint revokes by itself.
	signIn(`{"identity_token":"t","nonce":"n","authorization_code":"c3"}`)
	mux := http.NewServeMux()
	a.Routes(mux)
	u, _ = a.Store.UserForApple(ctx, "sub", "")
	p, err := a.Store.Issue(ctx, u, "")
	if err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest("DELETE", "/api/v1/me", nil)
	r.Header.Set("Authorization", "Bearer "+p.Access)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusNoContent {
		t.Fatalf("delete: %d %s", w.Code, w.Body)
	}
	select {
	case got := <-f.revoked:
		if got != "token-for-c3" {
			t.Errorf("revoked %q", got)
		}
	case <-time.After(5 * time.Second):
		t.Error("Apple was not told")
	}
}
