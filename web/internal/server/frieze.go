package server

import (
	"math"
	"strconv"
	"strings"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// The website's friezes: patterns as rows of black figures, drawn the way
// ios/Shared/Frieze.swift draws them. A figure's top edge is its notes, at
// their true height.

// frieze is an SVG 100 high. Figures are its polygons' points.
type frieze struct {
	Label   string
	Width   int
	Figures []string
}

const (
	figureWidth = 100
	friezeHead  = 4.0  // room above the tallest figure
	plinth      = 12.0 // height of the lowest note, so no figure is flat
)

// figure is one pass of a pattern, standing lift semitones up.
type figure struct {
	pattern contract.Pattern
	lift    int
	siren   bool
}

// point is a place in one pass: how far through it, and the pitch there.
type point struct{ x, pitch float64 }

// contour is the top edge of one pass: the prelude flat on the root, then
// the notes, each with a glide into it. A rest holds the pitch before it.
func (f figure) contour() []point {
	p := f.pattern
	prev, t := math.NaN(), 0.0
	var out []point
	if p.Prelude != "" && p.Prelude != "none" && p.PreludeBeats > 0 {
		out = append(out, point{0, 0}, point{p.PreludeBeats, 0})
		prev, t = 0, p.PreludeBeats
	}
	for _, n := range p.Notes {
		if n.Offset != nil && math.IsNaN(prev) {
			prev = float64(*n.Offset)
		}
	}
	for _, n := range p.Notes {
		pitch := prev
		if n.Offset != nil {
			pitch = float64(*n.Offset)
		}
		glide := math.Min(0.14, n.Beats*0.35)
		if f.siren {
			glide = n.Beats * 0.55
		}
		if pitch != prev {
			for i := 0.0; i < 8; i++ {
				k := i / 8
				out = append(out, point{t + glide*k, prev + (pitch-prev)*k*k*(3-2*k)})
			}
			out = append(out, point{t + glide, pitch})
		} else {
			out = append(out, point{t, pitch})
		}
		t += n.Beats
		out = append(out, point{t, pitch})
		prev = pitch
	}
	for i := range out {
		out[i].x /= t
		out[i].pitch += float64(f.lift)
	}
	return out
}

func num(f float64) string { return strconv.FormatFloat(math.Round(f*100)/100, 'f', -1, 64) }

// drawFrieze stands figures side by side on one ground line and one scale.
// The second result places a pitch, counted from lift 0, in the drawing.
func drawFrieze(label string, figures []figure) (frieze, func(pitch float64) float64) {
	contours := make([][]point, len(figures))
	lo, hi := math.Inf(1), math.Inf(-1)
	for i, f := range figures {
		contours[i] = f.contour()
		for _, p := range contours[i] {
			lo, hi = math.Min(lo, p.pitch), math.Max(hi, p.pitch)
		}
	}
	unit := (100 - friezeHead - plinth) / math.Max(hi-lo, 1)
	y := func(pitch float64) float64 { return 100 - plinth - (pitch-lo)*unit }
	out := frieze{Label: label, Width: figureWidth * len(figures)}
	for i, c := range contours {
		x0 := float64(i * figureWidth)
		points := []string{num(x0) + ",100"}
		for _, p := range c {
			points = append(points, num(x0+p.x*figureWidth)+","+num(y(p.pitch)))
		}
		out.Figures = append(out.Figures, strings.Join(append(points, num(x0+figureWidth)+",100"), " "))
	}
	return out, y
}
