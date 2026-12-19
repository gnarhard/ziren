package midi

import (
	"bytes"
	"testing"

	"github.com/gnarhard/siren/web/internal/contract"
)

func TestWrite(t *testing.T) {
	x := contract.Expansion{
		Events: []contract.Event{
			{Kind: "click", MIDI: 76, Start: 0, Beats: 0.5, Velocity: 80},
			{Kind: "note", MIDI: 60, Start: 1, Beats: 1, Velocity: 96},
		},
		TotalBeats: 2,
	}
	b := Write(x, 120, 0)
	if !bytes.HasPrefix(b, []byte("MThd\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0MTrk")) {
		t.Fatalf("header % x", b[:22])
	}
	track := b[18:]
	want := []byte{
		0, 0, 0, 0,
		0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20, // 500000 µs per beat
		0x00, 0xC0, 0x00, // program 0
		0x00, 0x99, 76, 80, // click on, channel 10
		0x81, 0x70, 0x89, 76, 0, // 240 ticks later: click off
		0x81, 0x70, 0x90, 60, 96, // at 480: note on
		0x83, 0x60, 0x80, 60, 0, // at 960: note off
		0x00, 0xFF, 0x2F, 0x00, // end at 960 (2 beats)
	}
	want[3] = byte(len(want) - 4)
	if !bytes.Equal(track, want) {
		t.Errorf("track\n got % x\nwant % x", track, want)
	}
}
