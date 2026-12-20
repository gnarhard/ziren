package contract

import (
	"math"
	"strings"
	"testing"
)

func partsExercise() Exercise {
	return Exercise{Base: Base{ID: "a1111111-1111-4111-8111-111111111111", UpdatedAt: Now()}, Name: "Jaw", Category: "other",
		InstrumentID: "piano", Cue: Cue{Text: "Jaw."}}
}

func pattern() *Pattern {
	return &Pattern{Notes: []Note{{Offset: ptr(0), Beats: 1}}, TempoBPM: 120, Ladder: Ladder{Start: 48, End: 48, Step: 1, Direction: "up"}}
}

func video() *Media {
	return &Media{SHA256: strings.Repeat("ab", 32), Kind: "video", ContentType: "video/mp4", SizeBytes: 1 << 20, DurationMS: 42000}
}

func ptr[T any](v T) *T { return &v }

func TestExerciseNeedsAPart(t *testing.T) {
	e := partsExercise()
	err := e.Validate()
	if err == nil || !strings.Contains(err.Error(), "an exercise needs a pattern, media or instructions") {
		t.Fatalf("no parts: %v", err)
	}
	for name, set := range map[string]func(*Exercise){
		"pattern":      func(e *Exercise) { e.Pattern = pattern() },
		"media":        func(e *Exercise) { e.Media = video() },
		"instructions": func(e *Exercise) { e.Instructions = &Instructions{Text: "Breathe."} },
	} {
		e := partsExercise()
		set(&e)
		if err := e.Validate(); err != nil {
			t.Errorf("%s alone: %v", name, err)
		}
	}
}

func TestMediaValidation(t *testing.T) {
	for name, change := range map[string]func(*Media){
		"kind and type disagree": func(m *Media) { m.Kind = "audio" },
		"audio too big":          func(m *Media) { m.Kind, m.ContentType, m.SizeBytes = "audio", "audio/mp4", MaxAudioBytes+1 },
		"video too big":          func(m *Media) { m.SizeBytes = MaxVideoBytes + 1 },
		"no duration":            func(m *Media) { m.DurationMS = 0 },
		"bad sha":                func(m *Media) { m.SHA256 = "nope" },
		"long name":              func(m *Media) { m.Name = ptr(strings.Repeat("n", 121)) },
	} {
		e := partsExercise()
		e.Media = video()
		change(e.Media)
		if err := e.Validate(); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
	e := partsExercise()
	e.Instructions = &Instructions{Text: strings.Repeat("a", 1001)}
	if err := e.Validate(); err == nil {
		t.Error("1001-character instructions: no error")
	}
}

func TestStepSecondsWithoutPattern(t *testing.T) {
	e := partsExercise()
	e.Instructions = &Instructions{Text: "Small circles, slow jaw.", ReadAloud: true}
	got, err := StepSeconds(Step{RestSeconds: 5, TempoBPM: ptr(90.0)}, e)
	if err != nil || math.Abs(got-2.95) > 1e-9 {
		t.Errorf("text only, rest not counted: %v, %v; want 2.95", got, err)
	}
	if !e.TextOnly() {
		t.Error("TextOnly is false")
	}
	v := partsExercise()
	v.Cue.Text = "Watch."
	v.Media = video()
	got, err = StepSeconds(Step{RepeatCount: 2}, v)
	if err != nil || math.Abs(got-84.95) > 1e-9 {
		t.Errorf("video: %v, %v; want 84.95", got, err)
	}
	if v.TextOnly() {
		t.Error("video is TextOnly")
	}
}
