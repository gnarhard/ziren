package contract

import (
	"fmt"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"
)

var (
	uuidShape  = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	colorShape = regexp.MustCompile(`^#[0-9A-Fa-f]{6}$`)
	idShape    = regexp.MustCompile(`^[a-z0-9_]+$`)
	shaShape   = regexp.MustCompile(`^[0-9a-f]{64}$`)
)

// ValidID reports whether s is a lowercase UUID.
func ValidID(s string) bool { return uuidShape.MatchString(s) }

// ValidSHA256 reports whether s is a lowercase hex SHA-256.
func ValidSHA256(s string) bool { return shaShape.MatchString(s) }

type problems []string

func (p *problems) add(format string, args ...any) { *p = append(*p, fmt.Sprintf(format, args...)) }

func (p problems) err() error {
	if len(p) == 0 {
		return nil
	}
	return fmt.Errorf("%s", strings.Join(p, "; "))
}

func (p *problems) base(b Base) {
	if !ValidID(b.ID) {
		p.add("id must be a lowercase UUID")
	}
	if b.UpdatedAt.IsZero() {
		p.add("updated_at is required")
	}
}

func (p *problems) text(field, s string, max int) {
	if strings.TrimSpace(s) == "" {
		p.add("%s is required", field)
	} else if utf8.RuneCountInString(s) > max {
		p.add("%s is longer than %d characters", field, max)
	}
}

func (p *problems) midi(field string, n int) {
	if n < 0 || n > 127 {
		p.add("%s must be a MIDI note from 0 to 127", field)
	}
}

func (pr Pack) Validate() error {
	var p problems
	p.base(pr.Base)
	p.text("name", pr.Name, 80)
	if pr.Color != "" && !colorShape.MatchString(pr.Color) {
		p.add("color must look like #E0457B")
	}
	return p.err()
}

func (r Routine) Validate() error {
	var p problems
	p.base(r.Base)
	p.text("name", r.Name, 80)
	if r.Description != nil && utf8.RuneCountInString(*r.Description) > 280 {
		p.add("description is longer than 280 characters")
	}
	if !slices.Contains(Kinds, r.Kind) {
		p.add("kind must be one of %s", strings.Join(Kinds, ", "))
	}
	if r.PackID != nil && !ValidID(*r.PackID) {
		p.add("pack_id must be a lowercase UUID")
	}
	if r.TargetMinutes != nil && (*r.TargetMinutes < 1 || *r.TargetMinutes > 120) {
		p.add("target_minutes must be from 1 to 120")
	}
	if r.Origin != "" && !slices.Contains(Origins, r.Origin) {
		p.add("origin must be seed, user or claude")
	}
	if len(r.Steps) > 60 {
		p.add("a routine has at most 60 steps")
	}
	for i, s := range r.Steps {
		if !ValidID(s.ExerciseID) {
			p.add("step %d: exercise_id must be a lowercase UUID", i+1)
		}
		if s.RepeatCount < 0 || s.RepeatCount > 10 {
			p.add("step %d: repeat_count must be from 1 to 10", i+1)
		}
		if s.RestSeconds < 0 || s.RestSeconds > 300 {
			p.add("step %d: rest_seconds must be from 0 to 300", i+1)
		}
		if s.TempoBPM != nil && (*s.TempoBPM < 30 || *s.TempoBPM > 240) {
			p.add("step %d: tempo_bpm must be from 30 to 240", i+1)
		}
		if s.LadderStart != nil {
			p.midi(fmt.Sprintf("step %d: ladder_start", i+1), *s.LadderStart)
		}
		if s.LadderEnd != nil {
			p.midi(fmt.Sprintf("step %d: ladder_end", i+1), *s.LadderEnd)
		}
	}
	return p.err()
}

func (pt Pattern) Validate() error {
	var p problems
	if len(pt.Notes) == 0 || len(pt.Notes) > 64 {
		p.add("pattern needs 1 to 64 notes")
	}
	for i, n := range pt.Notes {
		if n.Beats <= 0 || n.Beats > 32 {
			p.add("note %d: beats must be above 0 and at most 32", i+1)
		}
		if n.Offset != nil && (*n.Offset < -24 || *n.Offset > 36) {
			p.add("note %d: offset must be from -24 to 36 semitones", i+1)
		}
	}
	if pt.TempoBPM < 30 || pt.TempoBPM > 240 {
		p.add("tempo_bpm must be from 30 to 240")
	}
	p.midi("ladder.start", pt.Ladder.Start)
	p.midi("ladder.end", pt.Ladder.End)
	if pt.Ladder.Step < 1 || pt.Ladder.Step > 12 {
		p.add("ladder.step must be from 1 to 12 semitones")
	}
	if _, err := pt.Ladder.Keys(); err != nil && pt.Ladder.Step >= 1 {
		p.add("%s", err)
	}
	if pt.CountIn < 0 || pt.CountIn > 8 {
		p.add("count_in must be from 0 to 8")
	}
	if pt.Prelude != "" && !slices.Contains([]string{"none", "root", "fifth", "triad"}, pt.Prelude) {
		p.add("prelude must be none, root, fifth or triad")
	}
	if pt.PreludeBeats < 0 || pt.PreludeBeats > 8 {
		p.add("prelude_beats must be from 0 to 8")
	}
	if pt.RestBeats < 0 || pt.RestBeats > 16 {
		p.add("rest_beats must be from 0 to 16")
	}
	if pt.Gate < 0 || pt.Gate > 1 {
		p.add("gate must be from 0 to 1")
	}
	return p.err()
}

func (e Exercise) Validate() error {
	var p problems
	p.base(e.Base)
	p.text("name", e.Name, 80)
	if !slices.Contains(Categories, e.Category) {
		p.add("category must be one of %s", strings.Join(Categories, ", "))
	}
	if !idShape.MatchString(e.InstrumentID) {
		p.add("instrument_id must be a catalog instrument id")
	}
	if e.Origin != "" && !slices.Contains(Origins, e.Origin) {
		p.add("origin must be seed, user or claude")
	}
	if len(e.Tags) > 12 {
		p.add("at most 12 tags")
	}
	if e.Pattern == nil && e.Media == nil && e.Instructions == nil {
		p.add("an exercise needs a pattern, media or instructions")
	}
	if e.Pattern != nil {
		if err := e.Pattern.Validate(); err != nil {
			p.add("pattern: %s", err)
		}
	}
	if m := e.Media; m != nil {
		if !ValidSHA256(m.SHA256) {
			p.add("media.sha256 must be a lowercase hex SHA-256")
		}
		switch {
		case m.Kind == "audio" && m.ContentType == "audio/mp4", m.Kind == "video" && m.ContentType == "video/mp4":
		default:
			p.add("media must be kind audio with content_type audio/mp4, or kind video with video/mp4")
		}
		if limit, ok := MediaLimit(m.ContentType); ok && (m.SizeBytes < 1 || m.SizeBytes > limit) {
			p.add("media.size_bytes must be from 1 to %d", limit)
		}
		if m.DurationMS < 1 || m.DurationMS > 1_800_000 {
			p.add("media.duration_ms must be from 1 to 1800000")
		}
		if m.Name != nil && utf8.RuneCountInString(*m.Name) > 120 {
			p.add("media.name is longer than 120 characters")
		}
	}
	if in := e.Instructions; in != nil {
		p.text("instructions.text", in.Text, 1000)
	}
	p.text("cue.text", e.Cue.Text, 200)
	if e.Cue.AudioSHA256 != nil && !ValidSHA256(*e.Cue.AudioSHA256) {
		p.add("cue.audio_sha256 must be a lowercase hex SHA-256")
	}
	return p.err()
}

func (s Settings) Validate() error {
	var p problems
	if s.ID != SettingsID {
		p.add("settings id must be %s", SettingsID)
	}
	if s.UpdatedAt.IsZero() {
		p.add("updated_at is required")
	}
	p.midi("vocal_low", s.VocalLow)
	p.midi("vocal_high", s.VocalHigh)
	if s.VocalLow >= s.VocalHigh {
		p.add("vocal_low must be below vocal_high")
	}
	if s.SpeechRate != 0 && (s.SpeechRate < 0.3 || s.SpeechRate > 0.7) {
		p.add("speech_rate must be from 0.3 to 0.7")
	}
	return p.err()
}

// RangeProblem says why a pattern leaves the singer's range, or "" if it doesn't.
func (pt Pattern) RangeProblem(low, high int) string {
	x, err := pt.Expand()
	if err != nil {
		return err.Error()
	}
	lo, hi := 128, -1
	for _, e := range x.Events {
		if e.Kind != "note" || e.Velocity < 96 { // preludes are piano support, not sung
			continue
		}
		lo, hi = min(lo, e.MIDI), max(hi, e.MIDI)
	}
	switch {
	case hi < 0:
		return ""
	case lo < low:
		return fmt.Sprintf("the lowest sung note is %s, below the saved low of %s", NoteName(lo), NoteName(low))
	case hi > high:
		return fmt.Sprintf("the highest sung note is %s, above the saved high of %s", NoteName(hi), NoteName(high))
	}
	return ""
}

var noteNames = []string{"C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"}

// NoteName names a MIDI note the way the app shows it: 60 is C4.
func NoteName(m int) string { return fmt.Sprintf("%s%d", noteNames[((m%12)+12)%12], m/12-1) }
