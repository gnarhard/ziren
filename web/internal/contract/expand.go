package contract

import (
	"errors"
	"fmt"
	"math"
	"sort"
	"strings"
)

// Event is one sound in an expanded pattern. Times are in beats.
type Event struct {
	Kind     string  `json:"kind"` // "note" or "click"
	MIDI     int     `json:"midi"`
	Start    float64 `json:"start"`
	Beats    float64 `json:"beats"`
	Velocity int     `json:"velocity"`
	// Prelude marks a note played before a key to give its pitch, not sung. Not on the wire.
	Prelude bool `json:"-"`
}

// Expansion is a pattern laid out in time.
type Expansion struct {
	Keys       []int   `json:"keys"`
	Events     []Event `json:"events"`
	TotalBeats float64 `json:"total_beats"`
	Seconds    float64 `json:"seconds"`
}

// preludeChords are the intervals each prelude plays before a key.
var preludeChords = map[string][]int{"root": {0}, "fifth": {0, 7}, "triad": {0, 4, 7}}

// clickMIDI is the pitch the count-in clicks are written at in MIDI files.
const clickMIDI = 76

var ErrNoKeys = errors.New("the ladder has no keys: check start, end and direction")

// Keys lists the root of each key on a ladder, in play order.
func (l Ladder) Keys() ([]int, error) {
	if l.Step < 1 {
		return nil, errors.New("the ladder step must be at least 1 semitone")
	}
	var up []int
	switch l.Direction {
	case "up", "up_down":
		for k := l.Start; k <= l.End; k += l.Step {
			up = append(up, k)
		}
	case "down":
		for k := l.Start; k >= l.End; k -= l.Step {
			up = append(up, k)
		}
	default:
		return nil, fmt.Errorf("ladder direction %q is not up, down or up_down", l.Direction)
	}
	if len(up) == 0 {
		return nil, ErrNoKeys
	}
	if l.Direction == "up_down" {
		for i := len(up) - 2; i >= 0; i-- {
			up = append(up, up[i])
		}
	}
	return up, nil
}

// GateOrDefault is Gate with its default.
func (p Pattern) GateOrDefault() float64 {
	if p.Gate <= 0 {
		return 0.95
	}
	return p.Gate
}

// WithOverrides applies a routine step's overrides to a copy of p.
func (p Pattern) WithOverrides(s Step) Pattern {
	if s.TempoBPM != nil {
		p.TempoBPM = *s.TempoBPM
	}
	if s.LadderStart != nil {
		p.Ladder.Start = *s.LadderStart
	}
	if s.LadderEnd != nil {
		p.Ladder.End = *s.LadderEnd
	}
	return p
}

func round6(f float64) float64 { return math.Round(f*1e6) / 1e6 }

// Expand lays a pattern out in time, exactly as contract/README.md says.
func (p Pattern) Expand() (Expansion, error) {
	keys, err := p.Ladder.Keys()
	if err != nil {
		return Expansion{}, err
	}
	if p.TempoBPM <= 0 {
		return Expansion{}, errors.New("tempo_bpm must be above 0")
	}
	gate := p.GateOrDefault()
	var ev []Event
	t := 0.0
	for i := 0; i < p.CountIn; i++ {
		ev = append(ev, Event{Kind: "click", MIDI: clickMIDI, Start: float64(i), Beats: 0.5, Velocity: 80})
	}
	t = float64(p.CountIn)
	for ki, k := range keys {
		for _, iv := range preludeChords[p.Prelude] {
			ev = append(ev, Event{Kind: "note", MIDI: k + iv, Start: t, Beats: p.PreludeBeats * gate, Velocity: 96, Prelude: true})
		}
		if _, ok := preludeChords[p.Prelude]; ok {
			t += p.PreludeBeats
		}
		for _, n := range p.Notes {
			if n.Offset != nil {
				ev = append(ev, Event{Kind: "note", MIDI: k + *n.Offset, Start: t, Beats: n.Beats * gate, Velocity: 96})
			}
			t += n.Beats
		}
		if ki < len(keys)-1 {
			t += p.RestBeats
		}
	}
	for i := range ev {
		ev[i].Start = round6(ev[i].Start)
		ev[i].Beats = round6(ev[i].Beats)
	}
	sort.SliceStable(ev, func(a, b int) bool {
		if ev[a].Start != ev[b].Start {
			return ev[a].Start < ev[b].Start
		}
		return ev[a].MIDI < ev[b].MIDI
	})
	return Expansion{Keys: keys, Events: ev, TotalBeats: round6(t), Seconds: round6(t * 60 / p.TempoBPM)}, nil
}

// CueSeconds estimates how long a cue takes to say.
func CueSeconds(c Cue) float64 {
	if c.AudioSHA256 != nil && c.AudioMS != nil {
		return float64(*c.AudioMS) / 1000
	}
	return 0.6 + 0.35*float64(len(strings.Fields(c.Text)))
}

// ReadAloudSeconds estimates how long the instructions take to read aloud: 0
// unless read_aloud is on.
func ReadAloudSeconds(in *Instructions) float64 {
	if in == nil || !in.ReadAloud {
		return 0
	}
	return 0.6 + 0.35*float64(len(strings.Fields(in.Text)))
}

// StepSeconds estimates one routine step: cue, read-aloud, media and pattern
// times repeats, then rest. Overrides are ignored when there is no pattern.
func StepSeconds(s Step, e Exercise) (float64, error) {
	body := 0.0
	if e.Pattern != nil {
		x, err := e.Pattern.WithOverrides(s).Expand()
		if err != nil {
			return 0, err
		}
		body += x.Seconds
	}
	if e.Media != nil {
		body += float64(e.Media.DurationMS) / 1000
	}
	return round6(CueSeconds(e.Cue) + ReadAloudSeconds(e.Instructions) + body*float64(s.Repeats()) + s.RestSeconds), nil
}

// RoutineSeconds estimates a whole routine. Steps whose exercise is missing or
// deleted are skipped and counted in missing.
func RoutineSeconds(r Routine, exercises map[string]Exercise) (seconds float64, missing int, err error) {
	for _, s := range r.Steps {
		e, ok := exercises[s.ExerciseID]
		if !ok || e.DeletedAt != nil {
			missing++
			continue
		}
		sec, err := StepSeconds(s, e)
		if err != nil {
			return 0, missing, fmt.Errorf("exercise %q: %w", e.Name, err)
		}
		seconds += sec
	}
	return round6(seconds), missing, nil
}
