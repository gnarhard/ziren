package contract

import (
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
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
	Projects  []Project  `json:"projects"`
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
	for _, p := range lib.Projects {
		if err := p.Validate(); err != nil {
			t.Errorf("project %q: %v", p.Name, err)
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
