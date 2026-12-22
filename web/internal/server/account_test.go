package server

import (
	"strings"
	"testing"
)

func TestDeleteAccount(t *testing.T) {
	h := newHarness(t)
	var tk, again tokens
	good := map[string]string{"identity_token": "good", "nonce": "n"}
	h.do("POST", "/api/v1/auth/apple", "", good, &tk)
	claude := connectClaude(t, h, tk.AccessToken)
	if code := h.do("DELETE", "/api/v1/me", "", nil, nil); code != 401 {
		t.Errorf("delete signed out: %d", code)
	}
	if code := h.do("DELETE", "/api/v1/me", claude, nil, nil); code != 401 {
		t.Errorf("Claude could delete the account: %d", code)
	}
	if code := h.do("DELETE", "/api/v1/me", tk.AccessToken, nil, nil); code != 204 {
		t.Fatalf("delete: %d", code)
	}
	if code := h.do("GET", "/api/v1/sync", tk.AccessToken, nil, nil); code != 401 {
		t.Errorf("access token still works: %d", code)
	}
	if code := h.do("POST", "/api/v1/auth/refresh", "", map[string]string{"refresh_token": tk.RefreshToken}, nil); code != 401 {
		t.Errorf("refresh token still works: %d", code)
	}
	if code := h.do("POST", "/mcp", claude, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, nil); code != 401 {
		t.Errorf("Claude still connected: %d", code)
	}
	h.do("POST", "/api/v1/auth/apple", "", good, &again)
	if again.UserID == "" || again.UserID == tk.UserID {
		t.Errorf("signing in again gave singer %q", again.UserID)
	}
}

func TestSitePages(t *testing.T) {
	h := newHarness(t)
	for path, want := range map[string]string{"/privacy": "Ziren privacy policy", "/support": "Ziren support"} {
		var body string
		if code := h.do("GET", path, "", nil, &body); code != 200 || !strings.Contains(body, want) || !strings.Contains(body, "App Store page") || !strings.HasSuffix(body, "</html>") {
			t.Errorf("%s: %d %s", path, code, body)
		}
	}
}
