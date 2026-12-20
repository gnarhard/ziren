package contract

import (
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// root is the repo's contract folder, which this package must match.
var root = filepath.Join("..", "..", "..", "contract")

type expansionFixture struct {
	About      string  `json:"about"`
	Pattern    Pattern `json:"pattern"`
	Keys       []int   `json:"keys"`
	Events     []Event `json:"events"`
	TotalBeats float64 `json:"total_beats"`
	Seconds    float64 `json:"seconds"`
	Error      string  `json:"error"`
}

func readJSON(t *testing.T, path string, v any) {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(b, v); err != nil {
		t.Fatalf("%s: %v", path, err)
	}
}

func TestExpansionFixtures(t *testing.T) {
	files, _ := filepath.Glob(filepath.Join(root, "fixtures", "expansion", "*.json"))
	if len(files) == 0 {
		t.Fatal("no expansion fixtures found")
	}
	for _, f := range files {
		t.Run(filepath.Base(f), func(t *testing.T) {
			var fx expansionFixture
			readJSON(t, f, &fx)
			got, err := fx.Pattern.Expand()
			if fx.Error != "" {
				if fx.Error == "no_keys" && errors.Is(err, ErrNoKeys) {
					return
				}
				t.Fatalf("want error %q, got %v", fx.Error, err)
			}
			if err != nil {
				t.Fatal(err)
			}
			if !equalInts(got.Keys, fx.Keys) {
				t.Errorf("keys = %v, want %v", got.Keys, fx.Keys)
			}
			if len(got.Events) != len(fx.Events) {
				t.Fatalf("%d events, want %d:\n got %v\nwant %v", len(got.Events), len(fx.Events), got.Events, fx.Events)
			}
			for i := range fx.Events {
				g, w := got.Events[i], fx.Events[i]
				if g.Kind != w.Kind || g.MIDI != w.MIDI || g.Velocity != w.Velocity || !near(g.Start, w.Start) || !near(g.Beats, w.Beats) {
					t.Errorf("event %d = %+v, want %+v", i, g, w)
				}
			}
			if !near(got.TotalBeats, fx.TotalBeats) || !near(got.Seconds, fx.Seconds) {
				t.Errorf("total %v beats / %v s, want %v / %v", got.TotalBeats, got.Seconds, fx.TotalBeats, fx.Seconds)
			}
		})
	}
}

type library struct {
	Packs     []Pack     `json:"packs"`
	Routines  []Routine  `json:"routines"`
	Exercises []Exercise `json:"exercises"`
}

func loadLibrary(t *testing.T) library {
	var lib library
	readJSON(t, filepath.Join(root, "seed", "library.json"), &lib)
	return lib
}

func TestSeedLibraryIsValid(t *testing.T) {
	lib := loadLibrary(t)
	byID := map[string]Exercise{}
	for _, e := range lib.Exercises {
		if err := e.Validate(); err != nil {
			t.Errorf("exercise %q: %v", e.Name, err)
		}
		byID[e.ID] = e
	}
	for _, p := range lib.Packs {
		if err := p.Validate(); err != nil {
			t.Errorf("pack %q: %v", p.Name, err)
		}
	}
	for _, r := range lib.Routines {
		if err := r.Validate(); err != nil {
			t.Errorf("routine %q: %v", r.Name, err)
		}
		sec, missing, err := RoutineSeconds(r, byID)
		if err != nil || missing > 0 {
			t.Errorf("routine %q: %d missing exercises, %v", r.Name, missing, err)
		}
		// Each seed routine should land within 15% of its target length.
		if r.TargetMinutes != nil {
			want := *r.TargetMinutes * 60
			if math.Abs(sec-want)/want > 0.15 {
				t.Errorf("routine %q runs %.0f s, target %.0f s", r.Name, sec, want)
			}
		}
		t.Logf("%-9s %2d steps  %5.1f min", r.Name, len(r.Steps), sec/60)
	}
}

type catalog struct {
	Instruments []struct {
		ID string `json:"id"`
	} `json:"instruments"`
	Templates []struct {
		ID      string  `json:"id"`
		Pattern Pattern `json:"pattern"`
	} `json:"templates"`
}

func TestCatalogTemplatesExpand(t *testing.T) {
	var c catalog
	readJSON(t, filepath.Join(root, "seed", "catalog.json"), &c)
	if len(c.Instruments) == 0 || len(c.Templates) == 0 {
		t.Fatal("catalog is empty")
	}
	for _, tp := range c.Templates {
		if err := tp.Pattern.Validate(); err != nil {
			t.Errorf("template %s: %v", tp.ID, err)
		}
	}
	lib := loadLibrary(t)
	ids := map[string]bool{}
	for _, in := range c.Instruments {
		ids[in.ID] = true
	}
	for _, e := range lib.Exercises {
		if !ids[e.InstrumentID] {
			t.Errorf("exercise %q uses unknown instrument %q", e.Name, e.InstrumentID)
		}
	}
}

func TestTimeRoundTrip(t *testing.T) {
	var v struct{ At Time }
	if err := json.Unmarshal([]byte(`{"At":"2026-12-18T21:46:59.123456Z"}`), &v); err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(v)
	if string(b) != `{"At":"2026-12-18T21:46:59.123Z"}` {
		t.Errorf("got %s", b)
	}
}

func near(a, b float64) bool { return math.Abs(a-b) < 1e-6 }

func equalInts(a, b []int) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func TestCatalogSoundBanks(t *testing.T) {
	seed, err := LoadSeed("../../../contract")
	if err != nil {
		t.Fatal(err)
	}
	programs := map[string]bool{}
	for _, in := range seed.Catalog.Instruments {
		programs[strconv.Itoa(in.GMProgram)] = true
	}
	doc, err := os.ReadFile("../../../contract/seed/SOUND_BANKS.md")
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string]bool{}
	for _, b := range seed.Catalog.SoundBanks {
		if seen[b.ID] || b.ID == "" || b.ID == "builtin" {
			t.Errorf("bank id %q is empty, reserved or repeated", b.ID)
		}
		seen[b.ID] = true
		if !ValidSHA256(b.SHA256) || b.SizeBytes <= 0 || b.Name == "" || b.Description == "" || b.License == "" || b.Attribution == "" {
			t.Errorf("bank %q is missing a field: %+v", b.ID, b)
		}
		if b.Key() != "sound-banks/"+b.SHA256+".sf2" {
			t.Errorf("bank %q key %q", b.ID, b.Key())
		}
		// A bank plays only the sounds it has a preset for, but it must have one.
		if len(b.Presets) == 0 {
			t.Errorf("bank %q has no presets", b.ID)
		}
		for gm := range b.Presets {
			if !programs[gm] {
				t.Errorf("bank %q maps GM program %s, which no catalog sound plays", b.ID, gm)
			}
		}
		// SOUND_BANKS.md records the same file.
		if !strings.Contains(string(doc), "## "+b.ID+"\n") || !strings.Contains(string(doc), b.SHA256) {
			t.Errorf("bank %q or its sha256 is not in SOUND_BANKS.md", b.ID)
		}
	}

	var fx struct {
		BankID   string `json:"bank_id"`
		Response struct {
			URL       string `json:"url"`
			ExpiresAt Time   `json:"expires_at"`
			SHA256    string `json:"sha256"`
			SizeBytes int64  `json:"size_bytes"`
		} `json:"response"`
	}
	raw, err := os.ReadFile("../../../contract/fixtures/sound_banks/download.json")
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw, &fx); err != nil {
		t.Fatal(err)
	}
	b, ok := seed.Catalog.SoundBank(fx.BankID)
	if !ok || b.SHA256 != fx.Response.SHA256 || b.SizeBytes != fx.Response.SizeBytes || fx.Response.URL == "" {
		t.Errorf("fixture does not match the catalog: %+v", fx)
	}
}

// A price an older build of the app still sends is an unknown key: the pack
// is taken, and the price is gone when it is written again.
func TestPackPriceIsDropped(t *testing.T) {
	var p Pack
	body := `{"id":"77777777-7777-4777-8777-777777777777","updated_at":"2026-12-04T08:00:00.000Z","name":"Tour","sort":0,"shared":true,"price_cents":299}`
	if err := json.Unmarshal([]byte(body), &p); err != nil {
		t.Fatal(err)
	}
	if err := p.Validate(); err != nil {
		t.Fatal(err)
	}
	out, err := json.Marshal(p)
	if err != nil {
		t.Fatal(err)
	}
	if !p.Shared || strings.Contains(string(out), "price") {
		t.Errorf("got %s", out)
	}
}

// Preludes play as loud as the notes, so only their flag keeps them out of
// the sung range: fixture 03's fifths reach G3, its notes only D3.
func TestRangeLeavesOutPreludes(t *testing.T) {
	var fx expansionFixture
	readJSON(t, filepath.Join(root, "fixtures", "expansion", "03_down_fifth_triplets.json"), &fx)
	if got := fx.Pattern.RangeProblem(48, 52); got != "" {
		t.Errorf("RangeProblem(48, 52) = %q, want none", got)
	}
	if got := fx.Pattern.RangeProblem(48, 51); got == "" {
		t.Error("RangeProblem(48, 51) found no problem with a sung D3")
	}
}
