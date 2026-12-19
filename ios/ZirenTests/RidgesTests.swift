import CoreGraphics
import Testing
@testable import Ziren

@Suite struct RidgesTests {
    private func pattern(_ notes: [(Int?, Double)], start: Int = 48, end: Int = 55, dir: String = "up_down",
                         prelude: String? = nil, preludeBeats: Double? = nil) -> Pattern {
        Pattern(notes: notes.map { Note(offset: $0.0, beats: $0.1) }, tempoBPM: 120,
                ladder: Ladder(start: start, end: end, step: 1, direction: dir),
                countIn: nil, prelude: prelude, preludeBeats: preludeBeats, restBeats: nil, gate: nil)
    }

    @Test func oneRidgePerKey() {
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)])
        let all = Ridges.exercise(p, category: "scale")
        #expect(all.rows.count == 15)
        #expect(all.rows.first?.shift == 0)
        #expect(all.rows[7].shift == 1)
        #expect(all.rows.last?.shift == 0)
        let thumb = Ridges.exercise(p, category: "scale", max: Ridges.thumbnailRows)
        #expect(thumb.rows.count == 8)
        #expect(thumb.keyIndices.first == 0)
        #expect(thumb.keyIndices.last == 14)
    }

    @Test func marksOnlySungNotesOutsideTheRange() {
        // Root 48 with a root prelude, then 48, 52, 55. The range stops at 53.
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)], start: 48, end: 48, dir: "up", prelude: "root", preludeBeats: 1)
        let row = Ridges.exercise(p, category: "scale").rows[0]
        #expect(row.outside(40...53) == [2...3])
        #expect(row.outside(40...60).isEmpty)
        // The prelude plays the root but isn't sung, so it's never marked.
        #expect(row.outside(50...60) == [1...1.5])
    }

    @Test func heightAtKnownBeats() {
        let c = Contour(pattern([(0, 0.5), (4, 0.5), (7, 1)]))
        #expect(c.beats == 2)
        #expect(c.lo == 0 && c.hi == 7)
        #expect(c.pitch(at: 0.25) == 0)
        // Settled once the glide (0.14 beats) is over.
        #expect(c.pitch(at: 0.75) == 4)
        #expect(c.pitch(at: 1.5) == 7)
        #expect(c.height(at: 1.5) == 1)
        #expect(c.height(at: 0) == 0)
    }

    @Test func glideEndpoints() {
        let c = Contour(pattern([(0, 0.5), (4, 0.5)]))
        let g = Contour.glide(beats: 0.5, siren: false)
        #expect(abs(g - 0.14) < 1e-9)
        #expect(c.pitch(at: 0.5) == 0)
        #expect(abs(c.pitch(at: 0.5 + g / 2) - 2) < 1e-9)
        #expect(c.pitch(at: 0.5 + g) == 4)
        // Short notes glide over 35% of the note.
        #expect(abs(Contour.glide(beats: 0.2, siren: false) - 0.07) < 1e-9)
    }

    @Test func restHoldsThePitchBefore() {
        let c = Contour(pattern([(0, 0.5), (5, 0.5), (nil, 1), (0, 0.5)]))
        #expect(c.pitch(at: 1.5) == 5)
        #expect(c.hi == 5)
    }

    @Test func sirenGlidesOverMostOfTheNote() {
        let p = pattern([(0, 2), (12, 2)])
        let siren = Contour(p, category: "siren")
        let scale = Contour(p, category: "scale")
        #expect(abs(Contour.glide(beats: 2, siren: true) - 1.1) < 1e-9)
        #expect(abs(siren.pitch(at: 2.55) - 6) < 1e-9)
        #expect(siren.pitch(at: 3.1) == 12)
        #expect(scale.pitch(at: 2.55) == 12)
    }

    @Test func preludeIsFlat() {
        let c = Contour(pattern([(7, 1)], prelude: "triad", preludeBeats: 2))
        #expect(c.beats == 3)
        #expect(c.pitch(at: 1) == 0)
        #expect(c.pitch(at: 2.5) == 7)
    }

    @Test func layoutStacksDownAndRight() {
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)])
        let rows = Ridges.exercise(p, category: "scale").rows
        let l = RidgeLayout(rows: rows, size: CGSize(width: 336, height: 180), pad: 14, amp: 42, shiftWidth: 49)
        #expect(abs(l.gap - (180 - 28 - 42) / 14.0) < 1e-9)
        #expect(l.baseY(0) == 56)
        #expect(l.x0(0) == 14)
        #expect(l.x0(7) == 63)
        let top = l.point(7, beat: 1.5)
        #expect(abs(top.y - (l.baseY(7) - 42)) < 1e-9)
        #expect(abs(l.point(0, beat: 2).x - (14 + l.ridgeWidth)) < 1e-9)
    }

    /// The pattern editor draws its ridge over a grid of beats and half
    /// steps: every note must sit on its pitch's line, at its beat.
    @Test @MainActor func editorRidgeFallsOnItsGrid() {
        let c = Contour(pattern([(0, 1), (4, 1), (7, 2)]), category: "scale")
        let size = CGSize(width: 340, height: 240)
        let grid = PatternGrid(c, in: size)
        // The root and a line to spare each side of what is sung.
        #expect(grid.low == -1)
        #expect(grid.high == 8)
        #expect(grid.beats == 4)
        let canvas = CGSize(width: size.width - grid.ridgeInset, height: size.height)
        let l = grid.ridgeStyle(c, height: size.height).layout([RidgeRow(contour: c, shift: 0)], in: canvas)
        for (beat, pitch) in [(0.0, 0.0), (1.9, 4.0), (4.0, 7.0)] {
            let at = l.point(0, beat: beat)
            #expect(abs(at.x + grid.ridgeInset - grid.x(beat)) < 1e-6)
            #expect(abs(at.y - grid.y(pitch)) < 1e-6)
        }
        #expect(abs(grid.beat(at: grid.x(2.5)) - 2.5) < 1e-9)

        // A pattern below the root keeps the root on the grid.
        let down = PatternGrid(Contour(pattern([(-5, 1), (-12, 1)])), in: size)
        #expect(down.low == -13)
        #expect(down.high == 1)
        // One note, or none, still gets a grid.
        let one = PatternGrid(Contour(pattern([(0, 1)])), in: size)
        #expect(one.high - one.low == PatternGrid.leastSpan)
        let none = PatternGrid(Contour(segments: []), in: size)
        #expect(none.beats == 4)
        #expect(none.high - none.low == PatternGrid.leastSpan)
    }

    @Test func routineOneRidgePerStep() {
        let p = pattern([(0, 1)])
        let rows = Ridges.routine([(p, "scale"), (p, "siren"), (p, nil)])
        #expect(rows.map(\.shift) == [0, 0.5, 1])
    }
}
