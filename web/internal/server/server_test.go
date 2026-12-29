package server

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"

	"github.com/gnarhard/ziren/web/internal/auth"
	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/store"
)

type fakeApple struct{}

func (fakeApple) Verify(_ context.Context, token, _ string) (auth.Identity, error) {
	if token != "good" {
		return auth.Identity{}, auth.ErrInvalid
	}
	return auth.Identity{Subject: "apple-sub-1"}, nil
}

type harness struct {
	t    *testing.T
	srv  *httptest.Server
	seed contract.Seed
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	db, err := store.Open(context.Background(), ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	seed, err := contract.LoadSeed("../../../contract")
	if err != nil {
		t.Fatal(err)
	}
	h := &harness{t: t, seed: seed}
	var handler http.Handler
	h.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { handler.ServeHTTP(w, r) }))
	t.Cleanup(h.srv.Close)
	handler = New(Config{BaseURL: h.srv.URL, Store: db, Apple: fakeApple{}, Seed: seed,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)), DevLogin: true})
	return h
}

func (h *harness) do(method, path, token string, body any, out any) int {
	h.t.Helper()
	var rd io.Reader
	ctype := "application/json"
	switch b := body.(type) {
	case nil:
	case url.Values:
		rd, ctype = strings.NewReader(b.Encode()), "application/x-www-form-urlencoded"
	default:
		raw, _ := json.Marshal(b)
		rd = bytes.NewReader(raw)
	}
	req, _ := http.NewRequest(method, h.srv.URL+path, rd)
	req.Header.Set("Content-Type", ctype)
	req.Header.Set("Accept", "application/json, text/event-stream")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := client.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	if out != nil {
		if s, ok := out.(*string); ok {
			*s = string(raw)
		} else if err := json.Unmarshal(raw, out); err != nil {
			h.t.Fatalf("%s %s: %d %s", method, path, resp.StatusCode, raw)
		}
	}
	return resp.StatusCode
}

type tokens struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	UserID       string `json:"user_id"`
}

func TestAppFlow(t *testing.T) {
	h := newHarness(t)
	if code := h.do("POST", "/api/v1/auth/apple", "", map[string]string{"identity_token": "bad"}, nil); code != 401 {
		t.Errorf("bad Apple token: %d", code)
	}
	var tk tokens
	if code := h.do("POST", "/api/v1/auth/apple", "", map[string]string{"identity_token": "good", "nonce": "n"}, &tk); code != 200 || tk.AccessToken == "" {
		t.Fatalf("sign in: %d", code)
	}
	if code := h.do("GET", "/api/v1/sync", "", nil, nil); code != 401 {
		t.Errorf("sync signed out: %d", code)
	}

	// A new singer starts with the seed library, identical to the app's copy.
	var pull contract.PullResponse
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, &pull)
	if len(pull.Routines) != 4 || len(pull.Exercises) != 14 || len(pull.Packs) != 1 {
		t.Fatalf("seed: %d routines %d exercises %d packs", len(pull.Routines), len(pull.Exercises), len(pull.Packs))
	}

	// An edit from the phone lands, and a stale one is refused.
	r := pull.Routines[0]
	r.Name = "Car warm-up"
	r.UpdatedAt = contract.Now()
	var push contract.PushResponse
	h.do("POST", "/api/v1/sync", tk.AccessToken, contract.Changes{Routines: []contract.Routine{r}}, &push)
	if push.Accepted != 1 {
		t.Fatalf("push: %+v", push)
	}
	old := pull.Routines[0]
	h.do("POST", "/api/v1/sync", tk.AccessToken, contract.Changes{Routines: []contract.Routine{old}}, &push)
	if len(push.Rejected) != 1 || push.Rejected[0].Reason != "stale" {
		t.Fatalf("stale push: %+v", push)
	}
	var next contract.PullResponse
	h.do("GET", "/api/v1/sync?since="+pull.Cursor, tk.AccessToken, nil, &next)
	if len(next.Routines) != 1 || next.Routines[0].Name != "Car warm-up" {
		t.Fatalf("pull since: %+v", next.Changes)
	}

	// MIDI export.
	var mid string
	if code := h.do("GET", "/api/v1/exercises/"+pull.Exercises[0].ID+".mid", tk.AccessToken, nil, &mid); code != 200 || !strings.HasPrefix(mid, "MThd") {
		t.Errorf("midi: %d %q", code, mid[:min(len(mid), 20)])
	}

	// Blobs answer 503 without R2.
	if code := h.do("POST", "/api/v1/blobs", tk.AccessToken, map[string]any{"sha256": strings.Repeat("a", 64), "size": 10, "content_type": "audio/mp4"}, nil); code != 503 {
		t.Errorf("blobs without R2: %d", code)
	}

	// Refresh rotates; the old refresh token stops working after the grace period (store tests cover the timing).
	var fresh tokens
	if code := h.do("POST", "/api/v1/auth/refresh", "", map[string]string{"refresh_token": tk.RefreshToken}, &fresh); code != 200 || fresh.UserID != tk.UserID {
		t.Fatalf("refresh: %d %+v", code, fresh)
	}

	// The same Apple account signs in to the same singer.
	var again tokens
	h.do("POST", "/api/v1/auth/apple", "", map[string]string{"identity_token": "good"}, &again)
	if again.UserID != tk.UserID {
		t.Errorf("second sign-in made a new singer")
	}
	var catalog contract.Catalog
	if h.do("GET", "/api/v1/catalog", "", nil, &catalog); len(catalog.Templates) == 0 {
		t.Error("catalog empty")
	}
}

// connectClaude walks the OAuth flow the way Claude does and returns an
// access token for /mcp.
func connectClaude(t *testing.T, h *harness, appToken string) string {
	t.Helper()
	var reg struct {
		ClientID string `json:"client_id"`
	}
	redirect := "https://claude.ai/api/mcp/auth_callback"
	if code := h.do("POST", "/oauth/register", "", map[string]any{"client_name": "Claude", "redirect_uris": []string{"https://evil.example/cb"}}, nil); code != 400 {
		t.Errorf("foreign redirect registered: %d", code)
	}
	h.do("POST", "/oauth/register", "", map[string]any{"client_name": "Claude", "redirect_uris": []string{redirect}}, &reg)
	verifier := "a-very-long-pkce-verifier-string-that-is-at-least-43-characters"
	sum := sha256.Sum256([]byte(verifier))
	params := url.Values{
		"response_type": {"code"}, "client_id": {reg.ClientID}, "redirect_uri": {redirect},
		"code_challenge": {base64.RawURLEncoding.EncodeToString(sum[:])}, "code_challenge_method": {"S256"}, "state": {"xyz"},
	}
	var page string
	if code := h.do("GET", "/oauth/authorize?"+params.Encode(), "", nil, &page); code != 200 || !strings.Contains(page, "Code from the app") {
		t.Fatalf("authorize page: %d", code)
	}
	wrong := url.Values{}
	for k, v := range params {
		wrong[k] = v
	}
	wrong.Set("connect_code", "ZZZZZZ")
	if code := h.do("POST", "/oauth/authorize", "", wrong, nil); code != 401 {
		t.Errorf("wrong connect code: %d", code)
	}
	var cc struct{ Code string }
	if code := h.do("POST", "/api/v1/connect-codes", appToken, nil, &cc); code != 201 {
		t.Fatalf("connect code: %d", code)
	}
	params.Set("connect_code", strings.ToLower(cc.Code))
	h.do("POST", "/oauth/authorize", "", params, &page)
	m := regexp.MustCompile(`[?&]code=([^&"]+)`).FindStringSubmatch(page)
	if m == nil {
		t.Fatalf("no code in %s", page)
	}
	code, _ := url.QueryUnescape(m[1])
	var tok struct {
		AccessToken string `json:"access_token"`
	}
	form := url.Values{"grant_type": {"authorization_code"}, "code": {code}, "client_id": {reg.ClientID}, "redirect_uri": {redirect}, "code_verifier": {"wrong-verifier-wrong-verifier-wrong-verifier-x"}}
	if status := h.do("POST", "/oauth/token", "", form, nil); status != 400 {
		t.Errorf("wrong verifier: %d", status)
	}
	// The code was spent on the failed try, so walk again.
	cc.Code = ""
	h.do("POST", "/api/v1/connect-codes", appToken, nil, &cc)
	params.Set("connect_code", cc.Code)
	h.do("POST", "/oauth/authorize", "", params, &page)
	m = regexp.MustCompile(`[?&]code=([^&"]+)`).FindStringSubmatch(page)
	code, _ = url.QueryUnescape(m[1])
	form.Set("code", code)
	form.Set("code_verifier", verifier)
	if status := h.do("POST", "/oauth/token", "", form, &tok); status != 200 || tok.AccessToken == "" {
		t.Fatalf("token: %d", status)
	}
	return tok.AccessToken
}

type rpcResult struct {
	Result struct {
		Content []struct{ Text string } `json:"content"`
		IsError bool                    `json:"isError"`
	} `json:"result"`
	Error *struct{ Message string } `json:"error"`
}

func (h *harness) tool(token, name string, args any) (string, bool) {
	h.t.Helper()
	var out rpcResult
	status := h.do("POST", "/mcp", token, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call",
		"params": map[string]any{"name": name, "arguments": args}}, &out)
	if status != 200 || out.Error != nil {
		h.t.Fatalf("%s: %d %+v", name, status, out.Error)
	}
	if len(out.Result.Content) == 0 {
		return "", out.Result.IsError
	}
	return out.Result.Content[0].Text, out.Result.IsError
}

// Each named test singer is an account of their own; the same name is the same one.
func TestDevSingers(t *testing.T) {
	h := newHarness(t)
	var app, mara, again tokens
	h.do("POST", "/api/v1/auth/dev", "", nil, &app)
	h.do("POST", "/api/v1/auth/dev?singer=mara", "", nil, &mara)
	h.do("POST", "/api/v1/auth/dev?singer=mara", "", nil, &again)
	name := func(token string) string {
		var me struct {
			DisplayName *string `json:"display_name"`
		}
		h.do("GET", "/api/v1/me", token, nil, &me)
		if me.DisplayName == nil {
			return ""
		}
		return *me.DisplayName
	}
	h.do("PATCH", "/api/v1/me", mara.AccessToken, map[string]any{"display_name": "Mara"}, nil)
	if got := name(again.AccessToken); got != "Mara" {
		t.Errorf("mara signed in again is %q", got)
	}
	if got := name(app.AccessToken); got == "Mara" {
		t.Error("the app's test singer is mara too")
	}
}

func TestClaudeFlow(t *testing.T) {
	h := newHarness(t)
	var tk tokens
	h.do("POST", "/api/v1/auth/dev", "", nil, &tk)
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, nil)

	if code := h.do("POST", "/mcp", "", map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, nil); code != 401 {
		t.Errorf("mcp without token: %d", code)
	}
	if code := h.do("POST", "/mcp", tk.AccessToken, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, nil); code != 401 {
		t.Errorf("the app's token works on /mcp: %d", code)
	}
	claude := connectClaude(t, h, tk.AccessToken)
	if code := h.do("GET", "/api/v1/sync", claude, nil, nil); code != 401 {
		t.Errorf("Claude's token works on the app API: %d", code)
	}

	var init rpcResult
	h.do("POST", "/mcp", claude, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": map[string]any{
		"protocolVersion": "2025-06-18", "capabilities": map[string]any{}, "clientInfo": map[string]any{"name": "test", "version": "1"}}}, &init)
	if init.Error != nil {
		t.Fatalf("initialize: %+v", init.Error)
	}

	text, isErr := h.tool(claude, "list_routines", map[string]any{})
	if isErr || !strings.Contains(text, "Aggressive") {
		t.Fatalf("list_routines: %s", text)
	}
	text, _ = h.tool(claude, "get_vocal_range", map[string]any{})
	if !strings.Contains(text, `"low":"A2"`) {
		t.Errorf("range: %s", text)
	}

	// Out of range is refused.
	text, isErr = h.tool(claude, "create_exercise", map[string]any{"template_id": "five_note_scale", "ladder_start": "C4", "ladder_end": "C5"})
	if !isErr || !strings.Contains(text, "Not saved") {
		t.Errorf("out of range accepted: %s", text)
	}
	// Too fast is refused.
	text, isErr = h.tool(claude, "create_exercise", map[string]any{"template_id": "five_note_scale", "ladder_start": "A2", "ladder_end": "C3", "tempo_bpm": 400})
	if !isErr {
		t.Errorf("tempo 400 accepted: %s", text)
	}
	text, isErr = h.tool(claude, "create_exercise", map[string]any{"name": "Grit bursts", "category": "grit", "template_id": "staccato_ha", "ladder_start": "A2", "ladder_end": "C3"})
	if isErr {
		t.Fatalf("create grit: %s", text)
	}
	var grit struct{ ID, Origin string }
	json.Unmarshal([]byte(text), &grit)
	if grit.Origin != "claude" {
		t.Errorf("origin %q", grit.Origin)
	}

	var pull contract.PullResponse
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, &pull)
	hum := pull.Exercises[0].ID
	for _, e := range pull.Exercises {
		if e.Name == "Five-note hum" {
			hum = e.ID
		}
	}
	text, isErr = h.tool(claude, "create_routine", map[string]any{"name": "Grit first", "steps": []map[string]any{{"exercise_id": grit.ID}, {"exercise_id": hum}}})
	if !isErr || !strings.Contains(text, "can't come first") {
		t.Errorf("grit first accepted: %s", text)
	}
	text, isErr = h.tool(claude, "create_routine", map[string]any{"name": "Rock set", "steps": []map[string]any{{"exercise_id": hum}, {"exercise_id": grit.ID, "repeat_count": 2}}})
	if isErr {
		t.Fatalf("create routine: %s", text)
	}
	var made struct {
		ID      string
		Minutes float64
	}
	json.Unmarshal([]byte(text), &made)
	if made.Minutes <= 0 {
		t.Errorf("minutes %v", made.Minutes)
	}

	// The phone sees Claude's routine on its next pull.
	var after contract.PullResponse
	h.do("GET", "/api/v1/sync?since="+pull.Cursor, tk.AccessToken, nil, &after)
	if len(after.Routines) != 1 || after.Routines[0].Origin != "claude" {
		t.Fatalf("phone pull: %+v", after.Routines)
	}

	// An exercise in use can't be deleted; a routine can, and comes back.
	if _, isErr := h.tool(claude, "delete_exercise", map[string]any{"id": grit.ID}); !isErr {
		t.Error("deleted an exercise in use")
	}
	if _, isErr := h.tool(claude, "delete_routine", map[string]any{"id": made.ID}); isErr {
		t.Error("delete routine failed")
	}
	if text, isErr := h.tool(claude, "restore_deleted", map[string]any{"type": "routine", "id": made.ID}); isErr {
		t.Errorf("restore: %s", text)
	}
	text, _ = h.tool(claude, "estimate_duration", map[string]any{"routine_id": made.ID})
	if !strings.Contains(text, "Five-note hum") {
		t.Errorf("estimate: %s", text)
	}

	// Disconnecting in the app ends Claude's access.
	h.do("DELETE", "/api/v1/connections", tk.AccessToken, nil, nil)
	if code := h.do("POST", "/mcp", claude, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, nil); code != 401 {
		t.Errorf("Claude still connected: %d", code)
	}
}

func TestMe(t *testing.T) {
	h := newHarness(t)
	var tk tokens
	h.do("POST", "/api/v1/auth/dev", "", nil, &tk)
	if code := h.do("GET", "/api/v1/me", "", nil, nil); code != 401 {
		t.Errorf("me signed out: %d", code)
	}
	var me struct {
		UserID      string  `json:"user_id"`
		DisplayName *string `json:"display_name"`
	}
	if code := h.do("GET", "/api/v1/me", tk.AccessToken, nil, &me); code != 200 || me.UserID != tk.UserID || me.DisplayName != nil {
		t.Fatalf("me: %d %+v", code, me)
	}
	for _, bad := range []string{"", "   ", strings.Repeat("x", 41)} {
		if code := h.do("PATCH", "/api/v1/me", tk.AccessToken, map[string]string{"display_name": bad}, nil); code != 400 {
			t.Errorf("display_name %q: %d", bad, code)
		}
	}
	if code := h.do("PATCH", "/api/v1/me", tk.AccessToken, map[string]string{"display_name": "  Sam Rivers  "}, &me); code != 200 || me.DisplayName == nil || *me.DisplayName != "Sam Rivers" {
		t.Fatalf("patch: %d %+v", code, me)
	}
	if code := h.do("PATCH", "/api/v1/me", tk.AccessToken, map[string]string{"display_name": strings.Repeat("é", 40)}, nil); code != 200 {
		t.Errorf("40 characters: %d", code)
	}
	h.do("PATCH", "/api/v1/me", tk.AccessToken, map[string]string{"display_name": "Sam"}, nil)

	// Packs come back owned by the singer, with their name.
	var pull contract.PullResponse
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, &pull)
	if len(pull.Packs) == 0 {
		t.Fatal("no packs")
	}
	for _, p := range pull.Packs {
		if p.OwnerID == nil || *p.OwnerID != tk.UserID || p.OwnerName == nil || *p.OwnerName != "Sam" {
			t.Errorf("pack %s owner %v %v", p.ID, p.OwnerID, p.OwnerName)
		}
	}
}

func TestClaudeExerciseParts(t *testing.T) {
	h := newHarness(t)
	var tk tokens
	h.do("POST", "/api/v1/auth/dev", "", nil, &tk)
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, nil)
	claude := connectClaude(t, h, tk.AccessToken)
	var init rpcResult
	h.do("POST", "/mcp", claude, map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": map[string]any{
		"protocolVersion": "2025-06-18", "capabilities": map[string]any{}, "clientInfo": map[string]any{"name": "test", "version": "1"}}}, &init)

	// Text alone is an exercise.
	text, isErr := h.tool(claude, "create_exercise", map[string]any{"name": "Jaw massage", "instructions": "Massage your jaw in small circles.", "read_aloud": true})
	if isErr {
		t.Fatalf("text exercise: %s", text)
	}
	var made struct {
		ID           string
		Origin       string
		Parts        []string
		Instructions string
	}
	json.Unmarshal([]byte(text), &made)
	if made.Origin != "claude" || len(made.Parts) != 1 || made.Parts[0] != "text" || made.Instructions == "" {
		t.Errorf("text exercise view: %s", text)
	}

	// Rewording the text keeps read-aloud as the singer set it.
	if text, isErr = h.tool(claude, "update_exercise", map[string]any{"id": made.ID, "instructions": "Massage your jaw in slow circles."}); isErr {
		t.Fatalf("reword: %s", text)
	}
	if !strings.Contains(text, `"read_aloud":true`) {
		t.Errorf("rewording turned read-aloud off: %s", text)
	}

	// Claude can't attach media.
	text, isErr = h.tool(claude, "create_exercise", map[string]any{"name": "Demo", "instructions": "Watch.", "media": map[string]any{"sha256": strings.Repeat("a", 64)}})
	if !isErr || !strings.Contains(text, "Claude can't attach audio or video. Add it in the app.") {
		t.Errorf("media accepted: %s", text)
	}

	// Nothing at all is refused.
	text, isErr = h.tool(claude, "create_exercise", map[string]any{"name": "Empty"})
	if !isErr || !strings.Contains(text, "Give a template_id, notes, instructions, or a mix.") {
		t.Errorf("empty exercise: %s", text)
	}

	// The app adds a video exercise; Claude renames it and the video stays.
	video := contract.Exercise{Base: contract.Base{ID: "b1111111-1111-4111-8111-111111111111", UpdatedAt: contract.Now()}, Name: "Jaw video",
		Category: "other", InstrumentID: "piano", Origin: "user", Cue: contract.Cue{Text: "Watch."},
		Media: &contract.Media{SHA256: strings.Repeat("ab", 32), Kind: "video", ContentType: "video/mp4", SizeBytes: 1000, DurationMS: 42000}}
	var pushed contract.PushResponse
	h.do("POST", "/api/v1/sync", tk.AccessToken, contract.Changes{Exercises: []contract.Exercise{video}}, &pushed)
	if pushed.Accepted != 1 {
		t.Fatalf("push video: %+v", pushed)
	}
	if text, isErr = h.tool(claude, "update_exercise", map[string]any{"id": video.ID, "name": "Jaw release"}); isErr {
		t.Fatalf("rename video: %s", text)
	}
	var pull contract.PullResponse
	h.do("GET", "/api/v1/sync", tk.AccessToken, nil, &pull)
	for _, e := range pull.Exercises {
		if e.ID == video.ID && (e.Name != "Jaw release" || e.Media == nil || *e.Media != *video.Media) {
			t.Errorf("after rename: %+v media %+v", e, e.Media)
		}
	}

	// Switching off the only part is refused; with instructions it works.
	var hum string
	for _, e := range pull.Exercises {
		if e.Name == "Five-note hum" {
			hum = e.ID
		}
	}
	text, isErr = h.tool(claude, "update_exercise", map[string]any{"id": hum, "pattern_off": true})
	if !isErr || !strings.Contains(text, "needs a pattern, media or instructions") {
		t.Errorf("pattern off with nothing left: %s", text)
	}
	text, isErr = h.tool(claude, "update_exercise", map[string]any{"id": hum, "pattern_off": true, "instructions": "Hum softly on your own."})
	if isErr || strings.Contains(text, `"notes"`) || !strings.Contains(text, `"parts":["text"]`) {
		t.Errorf("pattern off with instructions: %s", text)
	}
}
