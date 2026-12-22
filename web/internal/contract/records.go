// Package contract holds the Go side of contract/: the synced records, the
// pattern expansion algorithm and the duration estimate. contract/README.md is
// the source of truth; the tests check this package against its fixtures.
package contract

import (
	"encoding/json"
	"time"
)

// SettingsID is the fixed ID of each singer's one settings record.
const SettingsID = "00000000-0000-0000-0000-000000000000"

// TimeLayout is how every time goes over the wire.
const TimeLayout = "2006-01-02T15:04:05.000Z"

// Time is a UTC instant that marshals with milliseconds, as the contract says.
type Time struct{ time.Time }

func Now() Time { return Time{time.Now().UTC().Truncate(time.Millisecond)} }

func (t Time) MarshalJSON() ([]byte, error) {
	return json.Marshal(t.UTC().Format(TimeLayout))
}

func (t *Time) UnmarshalJSON(b []byte) error {
	var s string
	if err := json.Unmarshal(b, &s); err != nil {
		return err
	}
	p, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		return err
	}
	t.Time = p.UTC().Truncate(time.Millisecond)
	return nil
}

func (t Time) String() string { return t.UTC().Format(TimeLayout) }

// Base is what every synced record has.
type Base struct {
	ID        string `json:"id"`
	UpdatedAt Time   `json:"updated_at"`
	DeletedAt *Time  `json:"deleted_at,omitempty"`
}

type Pack struct {
	Base
	Name  string `json:"name"`
	Color string `json:"color,omitempty"`
	Sort  int    `json:"sort"`
	// OwnerID and OwnerName are stamped by the server on pull and ignored on
	// push.
	OwnerID   *string `json:"owner_id,omitempty"`
	OwnerName *string `json:"owner_name,omitempty"`
	// Shared says the owner offers the pack in Discover. Packs are free.
	Shared bool `json:"shared"`
}

type Step struct {
	ExerciseID  string   `json:"exercise_id"`
	RepeatCount int      `json:"repeat_count,omitempty"`
	RestSeconds float64  `json:"rest_seconds,omitempty"`
	TempoBPM    *float64 `json:"tempo_bpm,omitempty"`
	LadderStart *int     `json:"ladder_start,omitempty"`
	LadderEnd   *int     `json:"ladder_end,omitempty"`
}

// Repeats is RepeatCount with its default.
func (s Step) Repeats() int {
	if s.RepeatCount < 1 {
		return 1
	}
	return s.RepeatCount
}

type Routine struct {
	Base
	PackID        *string  `json:"pack_id,omitempty"`
	Name          string   `json:"name"`
	Description   *string  `json:"description,omitempty"`
	Kind          string   `json:"kind"`
	TargetMinutes *float64 `json:"target_minutes,omitempty"`
	WidgetPinned  bool     `json:"widget_pinned"`
	Sort          int      `json:"sort"`
	Origin        string   `json:"origin,omitempty"`
	Steps         []Step   `json:"steps"`
}

type Note struct {
	Offset *int    `json:"offset"`
	Beats  float64 `json:"beats"`
}

type Ladder struct {
	Start     int    `json:"start"`
	End       int    `json:"end"`
	Step      int    `json:"step"`
	Direction string `json:"direction"`
}

type Pattern struct {
	Notes        []Note  `json:"notes"`
	TempoBPM     float64 `json:"tempo_bpm"`
	Ladder       Ladder  `json:"ladder"`
	CountIn      int     `json:"count_in,omitempty"`
	Prelude      string  `json:"prelude,omitempty"`
	PreludeBeats float64 `json:"prelude_beats,omitempty"`
	RestBeats    float64 `json:"rest_beats,omitempty"`
	Gate         float64 `json:"gate,omitempty"`
}

type Cue struct {
	Text        string  `json:"text"`
	AudioSHA256 *string `json:"audio_sha256,omitempty"`
	AudioMS     *int    `json:"audio_ms,omitempty"`
}

// Media is one audio or video file an exercise plays, synced as a blob.
type Media struct {
	SHA256      string  `json:"sha256"`
	Kind        string  `json:"kind"`
	ContentType string  `json:"content_type"`
	SizeBytes   int64   `json:"size_bytes"`
	DurationMS  int     `json:"duration_ms"`
	Name        *string `json:"name,omitempty"`
}

// Instructions are text the player shows, and reads aloud when asked.
type Instructions struct {
	Text      string `json:"text"`
	ReadAloud bool   `json:"read_aloud"`
}

// An Exercise is any mix of a pattern, media and instructions, with at least one.
type Exercise struct {
	Base
	Name         string        `json:"name"`
	Category     string        `json:"category"`
	Tags         []string      `json:"tags,omitempty"`
	InstrumentID string        `json:"instrument_id"`
	Origin       string        `json:"origin,omitempty"`
	Pattern      *Pattern      `json:"pattern,omitempty"`
	Media        *Media        `json:"media,omitempty"`
	Instructions *Instructions `json:"instructions,omitempty"`
	Cue          Cue           `json:"cue"`
}

// TextOnly reports whether the exercise is only instructions. The player
// waits on such a step until the singer moves on.
func (e Exercise) TextOnly() bool { return e.Instructions != nil && e.Pattern == nil && e.Media == nil }

// Size limits for media blobs.
const (
	MaxAudioBytes = 25 << 20
	MaxVideoBytes = 200 << 20
)

// MediaLimit is the largest blob allowed for a content type, and whether the
// type is allowed at all.
func MediaLimit(contentType string) (int64, bool) {
	switch contentType {
	case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac":
		return MaxAudioBytes, true
	case "video/mp4":
		return MaxVideoBytes, true
	}
	return 0, false
}

type Settings struct {
	Base
	VocalLow   int     `json:"vocal_low"`
	VocalHigh  int     `json:"vocal_high"`
	VoiceID    *string `json:"voice_id,omitempty"`
	SpeechRate float64 `json:"speech_rate,omitempty"`
}

// DefaultSettings is what a singer has before saving any: A2 to B4.
func DefaultSettings() Settings {
	return Settings{Base: Base{ID: SettingsID}, VocalLow: 45, VocalHigh: 71, SpeechRate: 0.5}
}

// Changes is the body of a sync push, and most of a pull.
type Changes struct {
	Packs     []Pack     `json:"packs,omitempty"`
	Routines  []Routine  `json:"routines,omitempty"`
	Exercises []Exercise `json:"exercises,omitempty"`
	Settings  []Settings `json:"settings,omitempty"`
}

func (c Changes) Len() int {
	return len(c.Packs) + len(c.Routines) + len(c.Exercises) + len(c.Settings)
}

type PullResponse struct {
	Changes
	Cursor  string `json:"cursor"`
	HasMore bool   `json:"has_more"`
}

// DiscoverPack is a shared pack as everyone sees it in Discover.
type DiscoverPack struct {
	ID        string     `json:"id"` // the listing's own, not the pack record's
	Name      string     `json:"name"`
	Color     string     `json:"color,omitempty"`
	OwnerKey  string     `json:"owner_key"` // the same on all of a singer's packs; not their user ID
	OwnerName *string    `json:"owner_name,omitempty"`
	UpdatedAt Time       `json:"updated_at"`
	Routines  []Routine  `json:"routines"`
	Exercises []Exercise `json:"exercises"`
}

type DiscoverResponse struct {
	Packs []DiscoverPack `json:"packs"`
}

type Rejected struct {
	Type    string          `json:"type"`
	ID      string          `json:"id"`
	Reason  string          `json:"reason"`
	Message string          `json:"message,omitempty"`
	Current json.RawMessage `json:"current,omitempty"`
}

type PushResponse struct {
	Accepted int        `json:"accepted"`
	Rejected []Rejected `json:"rejected"`
}

// Record types as the wire names them.
const (
	TypePack     = "pack"
	TypeRoutine  = "routine"
	TypeExercise = "exercise"
	TypeSettings = "settings"
)

var (
	Categories = []string{"scale", "arpeggio", "lip_trill", "siren", "sustain", "staccato", "grit", "other"}
	Kinds      = []string{"quick", "giggable", "full", "custom"}
	Origins    = []string{"seed", "user", "claude"}
)
