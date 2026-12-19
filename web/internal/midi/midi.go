// Package midi writes an expanded pattern as a Standard MIDI File (type 0).
package midi

import (
	"bytes"
	"encoding/binary"
	"math"
	"sort"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// TicksPerBeat is the file's resolution.
const TicksPerBeat = 480

const (
	noteChannel  = 0
	clickChannel = 9 // General MIDI percussion
)

type message struct {
	tick int
	data []byte
	off  bool // note-offs sort before note-ons at the same tick
}

// Write lays out x as a type-0 file at tempo bpm with a General MIDI program.
func Write(x contract.Expansion, tempoBPM float64, program int) []byte {
	var msgs []message
	usPerBeat := int(math.Round(60_000_000 / tempoBPM))
	msgs = append(msgs,
		message{0, []byte{0xFF, 0x51, 0x03, byte(usPerBeat >> 16), byte(usPerBeat >> 8), byte(usPerBeat)}, false},
		message{0, []byte{0xC0 | noteChannel, byte(program & 0x7F)}, false},
	)
	for _, e := range x.Events {
		ch := byte(noteChannel)
		if e.Kind == "click" {
			ch = clickChannel
		}
		on := int(math.Round(e.Start * TicksPerBeat))
		off := int(math.Round((e.Start + e.Beats) * TicksPerBeat))
		if off <= on {
			off = on + 1
		}
		msgs = append(msgs,
			message{on, []byte{0x90 | ch, byte(e.MIDI), byte(e.Velocity)}, false},
			message{off, []byte{0x80 | ch, byte(e.MIDI), 0}, true},
		)
	}
	sort.SliceStable(msgs, func(i, j int) bool {
		if msgs[i].tick != msgs[j].tick {
			return msgs[i].tick < msgs[j].tick
		}
		return msgs[i].off && !msgs[j].off
	})
	var track bytes.Buffer
	last := 0
	for _, m := range msgs {
		writeVLQ(&track, m.tick-last)
		track.Write(m.data)
		last = m.tick
	}
	end := int(math.Round(x.TotalBeats * TicksPerBeat))
	writeVLQ(&track, max(0, end-last))
	track.Write([]byte{0xFF, 0x2F, 0x00})

	var out bytes.Buffer
	out.WriteString("MThd")
	binary.Write(&out, binary.BigEndian, uint32(6))
	binary.Write(&out, binary.BigEndian, uint16(0)) // format 0
	binary.Write(&out, binary.BigEndian, uint16(1)) // one track
	binary.Write(&out, binary.BigEndian, uint16(TicksPerBeat))
	out.WriteString("MTrk")
	binary.Write(&out, binary.BigEndian, uint32(track.Len()))
	out.Write(track.Bytes())
	return out.Bytes()
}

func writeVLQ(b *bytes.Buffer, n int) {
	var stack [5]byte
	i := len(stack) - 1
	stack[i] = byte(n & 0x7F)
	for n >>= 7; n > 0; n >>= 7 {
		i--
		stack[i] = byte(n&0x7F) | 0x80
	}
	b.Write(stack[i:])
}
