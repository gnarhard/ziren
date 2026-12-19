package auth

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func b64(v any) string {
	b, _ := json.Marshal(v)
	return base64.RawURLEncoding.EncodeToString(b)
}

func TestVerify(t *testing.T) {
	key, _ := rsa.GenerateKey(rand.Reader, 2048)
	other, _ := rsa.GenerateKey(rand.Reader, 2048)
	fetches := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fetches++
		json.NewEncoder(w).Encode(map[string]any{"keys": []map[string]string{{
			"kty": "RSA", "kid": "k1", "alg": "RS256",
			"n": base64.RawURLEncoding.EncodeToString(key.N.Bytes()),
			"e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(key.E)).Bytes()),
		}}})
	}))
	defer srv.Close()
	now := time.Unix(1_800_000_000, 0)
	a := NewApple("com.gnarhard.ziren")
	a.KeysURL, a.Now = srv.URL, func() time.Time { return now }

	nonceHash := func(n string) string { s := sha256.Sum256([]byte(n)); return hex.EncodeToString(s[:]) }
	sign := func(k *rsa.PrivateKey, kid string, c map[string]any) string {
		head := b64(map[string]string{"alg": "RS256", "kid": kid})
		body := b64(c)
		d := sha256.Sum256([]byte(head + "." + body))
		sig, _ := rsa.SignPKCS1v15(rand.Reader, k, crypto.SHA256, d[:])
		return head + "." + body + "." + base64.RawURLEncoding.EncodeToString(sig)
	}
	good := func() map[string]any {
		return map[string]any{"iss": AppleIssuer, "aud": "com.gnarhard.ziren", "exp": now.Unix() + 600, "iat": now.Unix(),
			"sub": "001234.abc", "email": "x@privaterelay.appleid.com", "nonce": nonceHash("n1")}
	}
	id, err := a.Verify(context.Background(), sign(key, "k1", good()), "n1")
	if err != nil || id.Subject != "001234.abc" {
		t.Fatalf("good token: %+v %v", id, err)
	}
	cases := map[string]func() (string, string){
		"wrong nonce":  func() (string, string) { return sign(key, "k1", good()), "n2" },
		"no nonce":     func() (string, string) { return sign(key, "k1", good()), "" },
		"other signer": func() (string, string) { return sign(other, "k1", good()), "n1" },
		"unknown kid":  func() (string, string) { return sign(key, "k9", good()), "n1" },
		"wrong aud": func() (string, string) {
			c := good()
			c["aud"] = "com.example.other"
			return sign(key, "k1", c), "n1"
		},
		"wrong iss": func() (string, string) {
			c := good()
			c["iss"] = "https://evil.example"
			return sign(key, "k1", c), "n1"
		},
		"expired": func() (string, string) {
			c := good()
			c["exp"] = now.Unix() - 60
			return sign(key, "k1", c), "n1"
		},
		"alg none": func() (string, string) {
			tok := sign(key, "k1", good())
			parts := strings.Split(tok, ".")
			return b64(map[string]string{"alg": "none", "kid": "k1"}) + "." + parts[1] + ".", "n1"
		},
	}
	for name, mk := range cases {
		tok, nonce := mk()
		if _, err := a.Verify(context.Background(), tok, nonce); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if fetches > 2 {
		t.Errorf("fetched Apple's keys %d times", fetches)
	}
}
