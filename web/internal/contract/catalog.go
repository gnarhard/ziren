package contract

import (
	"encoding/json"
	"fmt"
	"io/fs"
	"os"
)

type Instrument struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	GMProgram int    `json:"gm_program"`
}

type Template struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Category string  `json:"category"`
	Cue      string  `json:"cue"`
	Pattern  Pattern `json:"pattern"`
}

// Catalog is contract/seed/catalog.json: shared, read-only, the same for
// every singer.
type Catalog struct {
	Version     int          `json:"version"`
	Instruments []Instrument `json:"instruments"`
	Templates   []Template   `json:"templates"`
	raw         []byte
}

// Library is contract/seed/library.json: the starting projects, routines and
// exercises.
type Library struct {
	Version   int        `json:"version"`
	Projects  []Project  `json:"projects"`
	Routines  []Routine  `json:"routines"`
	Exercises []Exercise `json:"exercises"`
}

// Seed is everything under contract/seed.
type Seed struct {
	Catalog Catalog
	Library Library
}

// LoadSeed reads contract/seed from the contract folder dir.
func LoadSeed(dir string) (Seed, error) { return LoadSeedFS(os.DirFS(dir)) }

// LoadSeedFS reads seed/catalog.json and seed/library.json from a contract
// folder, such as the copy embedded in package github.com/gnarhard/ziren/contract.
func LoadSeedFS(dir fs.FS) (Seed, error) {
	var s Seed
	raw, err := fs.ReadFile(dir, "seed/catalog.json")
	if err != nil {
		return s, err
	}
	if err := json.Unmarshal(raw, &s.Catalog); err != nil {
		return s, fmt.Errorf("catalog.json: %w", err)
	}
	s.Catalog.raw = raw
	lib, err := fs.ReadFile(dir, "seed/library.json")
	if err != nil {
		return s, err
	}
	if err := json.Unmarshal(lib, &s.Library); err != nil {
		return s, fmt.Errorf("library.json: %w", err)
	}
	return s, nil
}

// Raw is the catalog file exactly as shipped, for serving to the app.
func (c Catalog) Raw() []byte { return c.raw }

func (c Catalog) Instrument(id string) (Instrument, bool) {
	for _, in := range c.Instruments {
		if in.ID == id {
			return in, true
		}
	}
	return Instrument{}, false
}

func (c Catalog) Template(id string) (Template, bool) {
	for _, t := range c.Templates {
		if t.ID == id {
			return t, true
		}
	}
	return Template{}, false
}
