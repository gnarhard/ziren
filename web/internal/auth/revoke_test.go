package auth

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/pem"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestAppleGrants(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	p8 := string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}))
	now := time.Unix(1_800_000_000, 0)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.ParseForm()
		parts := strings.Split(r.PostForm.Get("client_secret"), ".")
		if len(parts) != 3 || r.PostForm.Get("client_id") != "com.gnarhard.ziren" {
			t.Errorf("bad client: %v", parts)
			return
		}
		var h header
		var c claims
		decodePart(parts[0], &h)
		decodePart(parts[1], &c)
		sig, _ := base64.RawURLEncoding.DecodeString(parts[2])
		d := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
		if len(sig) != 64 || !ecdsa.Verify(&key.PublicKey, d[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
			t.Error("client secret has a bad signature")
		}
		if h.Alg != "ES256" || h.Kid != "KEY1" || c.Iss != "TEAM1" || c.Sub != "com.gnarhard.ziren" ||
			c.audiences()[0] != AppleIssuer || c.Iat != now.Unix() || c.Exp != now.Unix()+300 {
			t.Errorf("client secret %+v %+v", h, c)
		}
		switch f := r.PostForm; {
		case r.URL.Path == "/auth/token" && f.Get("grant_type") == "authorization_code" && f.Get("code") == "good":
			io.WriteString(w, `{"refresh_token":"r1"}`)
		case r.URL.Path == "/auth/revoke" && f.Get("token") == "r1" && f.Get("token_type_hint") == "refresh_token":
		default:
			w.WriteHeader(http.StatusBadRequest)
			io.WriteString(w, `{"error":"invalid_grant"}`)
		}
	}))
	defer srv.Close()

	g, err := NewAppleGrants("com.gnarhard.ziren", "TEAM1", "KEY1", p8)
	if err != nil {
		t.Fatal(err)
	}
	g.BaseURL, g.Now = srv.URL, func() time.Time { return now }
	ctx := context.Background()
	if tok, err := g.Exchange(ctx, "good"); tok != "r1" || err != nil {
		t.Errorf("exchange: %q %v", tok, err)
	}
	if _, err := g.Exchange(ctx, "secret-code"); err == nil || !strings.Contains(err.Error(), "invalid_grant") || strings.Contains(err.Error(), "secret-code") {
		t.Errorf("bad code: %v", err)
	}
	if err := g.Revoke(ctx, "r1"); err != nil {
		t.Errorf("revoke: %v", err)
	}
	if err := g.Revoke(ctx, "other"); err == nil {
		t.Error("a refused revoke passed")
	}
	for _, bad := range []string{"", "nonsense"} {
		if _, err := NewAppleGrants("com.gnarhard.ziren", "TEAM1", "KEY1", bad); err == nil {
			t.Errorf("key %q accepted", bad)
		}
	}
}
