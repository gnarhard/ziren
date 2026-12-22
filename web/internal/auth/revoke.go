package auth

import (
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// AppleGrants trades the app's authorization codes for Apple refresh tokens,
// and revokes those when a singer deletes their account, as Apple requires.
type AppleGrants struct {
	BaseURL string // Apple's origin; tests point it elsewhere
	Client  *http.Client
	Now     func() time.Time

	clientID, teamID, keyID string
	key                     *ecdsa.PrivateKey
}

// NewAppleGrants takes the bundle ID, the developer team, and a Sign in with
// Apple key: its ID and the text of its .p8 file.
func NewAppleGrants(clientID, teamID, keyID, privateKey string) (*AppleGrants, error) {
	if clientID == "" || teamID == "" || keyID == "" {
		return nil, errors.New("the bundle ID, team ID and key ID are all required")
	}
	block, _ := pem.Decode([]byte(strings.TrimSpace(privateKey)))
	if block == nil {
		return nil, errors.New("the Apple private key is not a PEM file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("the Apple private key could not be read")
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok || key.Curve.Params().BitSize != 256 {
		return nil, errors.New("the Apple private key is not a P-256 key")
	}
	return &AppleGrants{BaseURL: AppleIssuer, Client: &http.Client{Timeout: 10 * time.Second}, Now: time.Now,
		clientID: clientID, teamID: teamID, keyID: keyID, key: key}, nil
}

// Exchange trades a one-time authorization code for a refresh token.
func (g *AppleGrants) Exchange(ctx context.Context, code string) (string, error) {
	var out struct {
		RefreshToken string `json:"refresh_token"`
	}
	err := g.post(ctx, "/auth/token", url.Values{"grant_type": {"authorization_code"}, "code": {code}}, &out)
	if err == nil && out.RefreshToken == "" {
		err = errors.New("Apple sent no refresh token")
	}
	return out.RefreshToken, err
}

// Revoke ends the singer's Sign in with Apple link to the app. Apple also
// answers OK for a token that no longer works.
func (g *AppleGrants) Revoke(ctx context.Context, refreshToken string) error {
	return g.post(ctx, "/auth/revoke", url.Values{"token": {refreshToken}, "token_type_hint": {"refresh_token"}}, nil)
}

func (g *AppleGrants) post(ctx context.Context, path string, form url.Values, out any) error {
	secret, err := g.clientSecret()
	if err != nil {
		return err
	}
	form.Set("client_id", g.clientID)
	form.Set("client_secret", secret)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, g.BaseURL+path, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := g.Client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	body := json.NewDecoder(http.MaxBytesReader(nil, resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		var e struct {
			Error string `json:"error"`
		}
		body.Decode(&e)
		return fmt.Errorf("Apple answered %d %q", resp.StatusCode, e.Error)
	}
	if out == nil {
		return nil
	}
	return body.Decode(out)
}

// clientSecret is a short-lived ES256 JWT that proves we hold the key.
func (g *AppleGrants) clientSecret() (string, error) {
	now := g.Now().Unix()
	head, err := encodePart(map[string]string{"alg": "ES256", "kid": g.keyID})
	if err != nil {
		return "", err
	}
	body, err := encodePart(map[string]any{"iss": g.teamID, "iat": now, "exp": now + 300, "aud": AppleIssuer, "sub": g.clientID})
	if err != nil {
		return "", err
	}
	digest := sha256.Sum256([]byte(head + "." + body))
	r, s, err := ecdsa.Sign(rand.Reader, g.key, digest[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return head + "." + body + "." + base64.RawURLEncoding.EncodeToString(sig), nil
}

func encodePart(v any) (string, error) {
	b, err := json.Marshal(v)
	return base64.RawURLEncoding.EncodeToString(b), err
}
