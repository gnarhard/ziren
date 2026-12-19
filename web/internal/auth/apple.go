// Package auth checks Sign in with Apple identity tokens.
package auth

import (
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	AppleIssuer  = "https://appleid.apple.com"
	AppleKeysURL = "https://appleid.apple.com/auth/keys"
	keysLife     = 24 * time.Hour
)

var ErrInvalid = errors.New("the Apple sign-in could not be verified")

// Identity is who Apple says signed in.
type Identity struct {
	Subject string // stable Apple user ID for this app's team
	Email   string // may be empty or a private relay address
}

// Apple verifies identity tokens for one or more bundle IDs.
type Apple struct {
	Audiences []string // bundle IDs the token may be for
	KeysURL   string
	Client    *http.Client
	Now       func() time.Time

	mu      sync.Mutex
	keys    map[string]*rsa.PublicKey
	fetched time.Time
}

func NewApple(audiences ...string) *Apple {
	return &Apple{Audiences: audiences, KeysURL: AppleKeysURL, Client: &http.Client{Timeout: 10 * time.Second}, Now: time.Now}
}

type header struct {
	Alg string `json:"alg"`
	Kid string `json:"kid"`
}

type claims struct {
	Iss   string          `json:"iss"`
	Aud   json.RawMessage `json:"aud"`
	Exp   int64           `json:"exp"`
	Iat   int64           `json:"iat"`
	Sub   string          `json:"sub"`
	Email string          `json:"email"`
	Nonce string          `json:"nonce"`
}

func (c claims) audiences() []string {
	var one string
	if json.Unmarshal(c.Aud, &one) == nil {
		return []string{one}
	}
	var many []string
	json.Unmarshal(c.Aud, &many)
	return many
}

// Verify checks an identity token. The token must carry the SHA-256 (hex) of
// nonce, the way the app sends it to Apple.
func (a *Apple) Verify(ctx context.Context, token, nonce string) (Identity, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return Identity{}, fmt.Errorf("%w: not a JWT", ErrInvalid)
	}
	var h header
	if err := decodePart(parts[0], &h); err != nil || h.Alg != "RS256" {
		return Identity{}, fmt.Errorf("%w: unexpected header", ErrInvalid)
	}
	key, err := a.key(ctx, h.Kid)
	if err != nil {
		return Identity{}, err
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return Identity{}, fmt.Errorf("%w: bad signature encoding", ErrInvalid)
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(key, crypto.SHA256, digest[:], sig); err != nil {
		return Identity{}, fmt.Errorf("%w: bad signature", ErrInvalid)
	}
	var c claims
	if err := decodePart(parts[1], &c); err != nil {
		return Identity{}, fmt.Errorf("%w: unreadable claims", ErrInvalid)
	}
	now := a.Now()
	switch {
	case c.Iss != AppleIssuer:
		return Identity{}, fmt.Errorf("%w: wrong issuer", ErrInvalid)
	case !slices.ContainsFunc(c.audiences(), func(s string) bool { return slices.Contains(a.Audiences, s) }):
		return Identity{}, fmt.Errorf("%w: issued for another app", ErrInvalid)
	case now.Unix() >= c.Exp+30: // 30 s for clock skew
		return Identity{}, fmt.Errorf("%w: expired", ErrInvalid)
	case c.Sub == "":
		return Identity{}, fmt.Errorf("%w: no subject", ErrInvalid)
	}
	// The app makes a fresh nonce for every sign-in and sends Apple its
	// SHA-256, so a token copied from somewhere else can't be replayed.
	sum := sha256.Sum256([]byte(nonce))
	if nonce == "" || c.Nonce != hex.EncodeToString(sum[:]) {
		return Identity{}, fmt.Errorf("%w: nonce does not match", ErrInvalid)
	}
	return Identity{Subject: c.Sub, Email: c.Email}, nil
}

func decodePart(s string, v any) error {
	b, err := base64.RawURLEncoding.DecodeString(s)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, v)
}

// key returns Apple's public key with this ID, fetching the set when it is
// old or the ID is new (Apple rotates keys).
func (a *Apple) key(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if k, ok := a.keys[kid]; ok && a.Now().Sub(a.fetched) < keysLife {
		return k, nil
	}
	// Don't let unknown key IDs make us hammer Apple.
	if a.keys != nil && a.Now().Sub(a.fetched) < time.Minute {
		if k, ok := a.keys[kid]; ok {
			return k, nil
		}
		return nil, fmt.Errorf("%w: unknown key", ErrInvalid)
	}
	keys, err := a.fetch(ctx)
	if err != nil {
		return nil, fmt.Errorf("fetching Apple's keys: %w", err)
	}
	a.keys, a.fetched = keys, a.Now()
	if k, ok := keys[kid]; ok {
		return k, nil
	}
	return nil, fmt.Errorf("%w: unknown key", ErrInvalid)
}

func (a *Apple) fetch(ctx context.Context) (map[string]*rsa.PublicKey, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, a.KeysURL, nil)
	if err != nil {
		return nil, err
	}
	resp, err := a.Client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("status %d", resp.StatusCode)
	}
	var set struct {
		Keys []struct {
			Kty, Kid, N, E string
		} `json:"keys"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20)).Decode(&set); err != nil {
		return nil, err
	}
	out := map[string]*rsa.PublicKey{}
	for _, k := range set.Keys {
		if k.Kty != "RSA" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil {
			continue
		}
		out[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
	}
	if len(out) == 0 {
		return nil, errors.New("no RSA keys in the set")
	}
	return out, nil
}
