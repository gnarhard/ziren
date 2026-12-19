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

// SoundBankPreset is where a GM program lives in a SoundFont bank.
type SoundBankPreset struct {
	Bank   int `json:"bank"`
	Preset int `json:"preset"`
}

// SoundBank is a SoundFont the app can download and play sounds from. The
// file is in R2 at sound-banks/<sha256>.sf2. The bank built into the app is
// not listed.
type SoundBank struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	// Description says what the bank sounds like and what to expect from it.
	Description string `json:"description"`
	License     string `json:"license"`
	Attribution string `json:"attribution"`
	SizeBytes   int64  `json:"size_bytes"`
	SHA256      string `json:"sha256"`
	// Presets maps a GM program number, as a string, to its preset.
	Presets map[string]SoundBankPreset `json:"presets"`
}

// Key is where the bank is stored in R2.
func (b SoundBank) Key() string { return "sound-banks/" + b.SHA256 + ".sf2" }

// Catalog is contract/seed/catalog.json: shared, read-only, the same for
// every singer.
type Catalog struct {
	Version     int          `json:"version"`
	Instruments []Instrument `json:"instruments"`
	Templates   []Template   `json:"templates"`
	SoundBanks  []SoundBank  `json:"sound_banks"`
	raw         []byte
}

// Library is contract/seed/library.json: the starting packs, routines and
// exercises.
type Library struct {
	Version   int        `json:"version"`
	Packs     []Pack     `json:"packs"`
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

func (c Catalog) SoundBank(id string) (SoundBank, bool) {
	for _, b := range c.SoundBanks {
		if b.ID == id {
			return b, true
		}
	}
	return SoundBank{}, false
}

func (c Catalog) Template(id string) (Template, bool) {
	for _, t := range c.Templates {
		if t.ID == id {
			return t, true
		}
	}
	return Template{}, false
}
