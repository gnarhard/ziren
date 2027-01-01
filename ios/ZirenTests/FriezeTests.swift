import CoreGraphics
import Testing
@testable import Ziren

@Suite struct FriezeTests {
    private func pattern(_ notes: [(Int?, Double)], start: Int = 48, end: Int = 55, dir: String = "up_down",
                         prelude: String? = nil, preludeBeats: Double? = nil) -> Pattern {
        Pattern(notes: notes.map { Note(offset: $0.0, beats: $0.1) }, tempoBPM: 120,
                ladder: Ladder(start: start, end: end, step: 1, direction: dir),
                countIn: nil, prelude: prelude, preludeBeats: preludeBeats, restBeats: nil, gate: nil)
    }

    @Test func oneFigurePerKey() {
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)])
        let all = Frieze.exercise(p, category: "scale")
        #expect(all.figures.count == 15)
        // Up to the top key and back: each figure is lifted by its key.
        #expect(all.figures.first?.lift == 0)
        #expect(all.figures[7].lift == 7)
        #expect(all.figures.last?.lift == 0)
        let thumb = Frieze.exercise(p, category: "scale", max: Frieze.thumbnailFigures)
        #expect(thumb.figures.count == 8)
        #expect(thumb.keyIndices.first == 0)
        #expect(thumb.keyIndices.last == 14)
    }

    @Test func marksOnlySungNotesOutsideTheRange() {
        // Root 48 with a root prelude, then 48, 52, 55. The range stops at 53.
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)], start: 48, end: 48, dir: "up", prelude: "root", preludeBeats: 1)
        let row = Frieze.exercise(p, category: "scale").figures[0]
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

    /// Figures stand side by side in the order sung, and a note's height
    /// is its true pitch: a higher key stands higher, the same key the same.
    @Test func figuresStandAtTheirPitch() {
        let p = pattern([(0, 0.5), (4, 0.5), (7, 1)])
        let figures = Frieze.exercise(p, category: "scale").figures
        // 180 high: 14 of padding each side, 10 of head, a plinth of 12.
        // The notes span 14 semitones (7 of keys, 7 of pattern) over 130.
        let l = FriezeLayout(figures: figures, size: CGSize(width: 328, height: 180), pad: 14, head: 10, plinth: 12)
        #expect(l.ground == 166)
        #expect(abs(l.unit - 130.0 / 14) < 1e-9)
        #expect(l.figureWidth == 20)
        #expect(l.x0(0) == 14)
        #expect(l.x0(7) == 154)
        // The lowest note of the lowest key sits on the plinth.
        #expect(abs(l.point(0, beat: 0).y - 154) < 1e-9)
        // The top note of the top key reaches the head.
        #expect(abs(l.point(7, beat: 1.5).y - 24) < 1e-9)
        // The fifth of one key is as high as the root of the key a fifth up.
        #expect(abs(l.point(0, beat: 1.5).y - l.point(7, beat: 0).y) < 1e-9)
        // Up and back down: the first and last figures mirror each other.
        #expect(abs(l.point(14, beat: 1.5).y - l.point(0, beat: 1.5).y) < 1e-9)
        #expect(abs(l.point(14, beat: 2).x - 314) < 1e-9)
        // A figure is closed along the ground.
        #expect(l.outline(3).suffix(2) == [CGPoint(x: 94, y: 166), CGPoint(x: 74, y: 166)])
    }

    /// The playhead's dot rides the drawn edge: wherever it is, the line
    /// passes under it, however narrow the figure or quick the glide.
    @Test(arguments: ["scale", "siren"]) func theDotStaysOnTheDrawnLine(_ category: String) {
        let p = pattern([(0, 0.25), (12, 0.25), (0, 0.25), (7, 1), (nil, 0.5), (0, 0.5)])
        let figures = Frieze.exercise(p, category: category).figures
        let l = FriezeLayout(figures: figures, size: CGSize(width: 360, height: 220), pad: 12, plinth: 16)
        let line = l.line(3, samples: max(8, Int(l.figureWidth / 1.5)))
        let beats = figures[3].contour.beats
        let worst = (0...2000).map { i -> Double in
            let dot = l.point(3, beat: beats * Double(i) / 2000)
            return zip(line, line.dropFirst()).map { distance(dot, $0, $1) }.min()!
        }.max()!
        #expect(worst < 0.5, "the dot leaves the line by \(worst) pt")
        // Its peak is drawn at full height, not clipped between two samples.
        #expect(abs(line.map(\.y).min()! - l.y(3, pitch: 12)) < 1e-9)
    }

    private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
        let u = len == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len))
        return hypot(p.x - a.x - u * dx, p.y - a.y - u * dy)
    }

    /// The pattern editor draws its line over a grid of beats and half
    /// steps: every note must sit on its pitch's line, at its beat.
    @Test @MainActor func editorLineFallsOnItsGrid() {
        let c = Contour(pattern([(0, 1), (4, 1), (7, 2)]), category: "scale")
        let size = CGSize(width: 340, height: 240)
        let grid = PatternGrid(c, in: size)
        // The root and a line to spare each side of what is sung.
        #expect(grid.low == -1)
        #expect(grid.high == 8)
        #expect(grid.beats == 4)
        let l = grid.friezeStyle(c).layout([FriezeFigure(contour: c)], in: size)
        for (beat, pitch) in [(0.0, 0.0), (1.9, 4.0), (4.0, 7.0)] {
            let at = l.point(0, beat: beat)
            #expect(abs(at.x - grid.x(beat)) < 1e-6)
            #expect(abs(at.y - grid.y(pitch)) < 1e-6)
        }
        // The figure closes along the grid's lowest line.
        #expect(abs(l.ground - grid.y(-1)) < 1e-6)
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

    @Test func stepsCountFromTheStartingNote() {
        #expect([0, 3, 4, 7, 11, 12, 14, 15, 24, 36].map(Music.step) == ["1", "♭3", "3", "5", "7", "8", "9", "♭10", "15", "22"])
        #expect([-1, -5, -12, -13, -24].map(Music.step) == ["7↓", "5↓", "1↓", "7↓↓", "1↓↓"])
        #expect(Music.spokenStep(3) == "flat 3" && Music.spokenStep(-5) == "5, 1 octave below")
        #expect(PatternEditor.summary(pattern([(0, 1), (7, 1), (12, 2)])) == "3 notes · 4 beats · 1 5 8")
    }

    private func exercise(_ id: String, _ pattern: Pattern?, media: String? = nil) -> Exercise {
        Exercise(id: id, updatedAt: .distantPast, name: id, category: "scale", tags: nil, instrumentID: "piano", origin: "user", pattern: pattern,
                 media: media.map { Media(sha256: "ab", kind: $0, contentType: "\($0)/mp4", sizeBytes: 10, durationMS: 1000, name: nil) },
                 instructions: Instructions(text: "Breathe"), cue: Cue(text: ""))
    }

    @MainActor @Test func aRoutinesPictureHasEveryStep() {
        let store = LibraryStore(url: nil)
        for e in [exercise("sung", pattern([(0, 1), (7, 1)])), exercise("video", nil, media: "video"),
                  exercise("audio", nil, media: "audio"), exercise("text", nil)] { store.save(e) }
        var r = Routine(name: "Mixed")
        r.steps = ["text", "sung", "audio", "video"].map { Step(exerciseID: $0) }
        let figures = Frieze.routine(r, in: store)
        #expect(figures.map(\.emblem) == [.text, nil, .audio, .video])
        // Steps all stand on the same ground.
        #expect(figures.allSatisfy { $0.bottom == 0 && $0.root == nil })
        let thumb = FriezeThumbnail(routine: r, store: store)
        #expect(thumb.figures == figures)
        // Pictures are kept by key, so a different step needs a different key.
        r.steps[0] = Step(exerciseID: "video")
        #expect(FriezeThumbnail(routine: r, store: store).key != thumb.key)
        // A long routine is thinned, first and last kept.
        r.steps = (["text"] + [String](repeating: "sung", count: 30) + ["video"]).map { Step(exerciseID: $0) }
        let long = FriezeThumbnail(routine: r, store: store).figures
        #expect(long.count == 12 && long.first?.emblem == .text && long.last?.emblem == .video)
    }

    @Test func aHeldNoteStandsUpInsteadOfLyingFlat() {
        // One note for eight beats, whatever pitch it is held at.
        for offset in [0, 12] {
            let held = exercise("held", pattern([(offset, 8)], start: 60, end: 60, dir: "up"))
            let f = FriezeFigure(step: Step(exerciseID: "held"), exercise: held)
            #expect(f.bottom == 0 && f.top == FriezeFigure.heldRise)
            let l = FriezeLayout(figures: [f], size: CGSize(width: 120, height: 100), pad: 10, head: 4, plinth: 12)
            // On the base at both ends, and the top of the room all along the middle.
            #expect(abs(l.point(0, beat: 0).y - 78) < 1e-9 && abs(l.point(0, beat: 8).y - 78) < 1e-9)
            #expect([1.0, 2, 4, 6, 7].allSatisfy { abs(l.point(0, beat: $0).y - 14) < 1e-9 })
        }
        // A colonnade: the gaps are inside it, under its roof and over the base.
        let held = FriezeFigure(contour: Contour(pattern([(0, 8)])), rise: FriezeFigure.heldRise)
        let l = FriezeLayout(figures: [held], size: CGSize(width: 120, height: 100), pad: 10, head: 4, plinth: 12)
        let gaps = l.openings(0)
        #expect(gaps.count >= 3)
        #expect(gaps.joined().allSatisfy { $0.x > 10 && $0.x < 110 && $0.y > 14 && $0.y < 78 })
        // Nobody sings the prelude, so the note comes up after it.
        let after = FriezeFigure(contour: Contour(pattern([(0, 4)], prelude: "root", preludeBeats: 1)), rise: 7)
        #expect(after.raised(at: 1) == 0 && after.raised(at: 1.5) == 7)
        // A pattern that moves keeps its own shape.
        #expect(FriezeFigure(step: Step(exerciseID: "s"), exercise: exercise("s", pattern([(0, 1), (2, 1)]))).rise == 0)
    }

    @Test func aHeldNoteIsRaisedOnlyWhenItsKeysDoNotClimb() {
        let one = pattern([(0, 8)], start: 60, end: 60, dir: "up"), many = pattern([(0, 8)], start: 48, end: 55, dir: "up")
        let alone = Frieze.exercise(one, category: "sustain").figures
        #expect(alone.map(\.rise) == [FriezeFigure.heldRise])
        #expect(Frieze.exercise(many, category: "sustain").figures.allSatisfy { $0.rise == 0 })
        // Raised only for show: the range still goes by the note that is sung.
        #expect(alone[0].outside(50...62).isEmpty && alone[0].outside(50...59) == [0...8])
    }

    @MainActor @Test func theEditorsGridShowsAHeldNoteAtItsTruePitch() {
        let size = CGSize(width: 300, height: 200)
        let held = Frieze.exercise(pattern([(0, 8)], start: 60, end: 60, dir: "up"), category: "sustain").figures
        let c = held[0].contour
        let l = PatternGrid(c, in: size).friezeStyle(c).layout(held, in: size)
        #expect(abs(l.point(0, beat: 4).y - l.y(0, pitch: 0)) < 1e-9)
    }

    @Test func waveformContour() {
        let c = Contour(peaks: [0.5, 1, 0.25])
        #expect(c.segments.map(\.pitch) == [6, 12, 3])
        #expect(c.lo == 0 && c.hi == 12 && c.beats == 3)
        // A text step, or a file not on the phone yet: a flat plinth.
        let flat = Contour(peaks: [])
        #expect(flat.beats == 1 && flat.hi == 0)
    }

    @Test func emblemStandsOnTheBaseWithRoomOverIt() {
        // A step with no notes: only the low base, and the whole room over
        // it for the emblem, even when nothing else on the frieze is taller.
        let figures = [FriezeFigure(contour: Contour(peaks: []), emblem: .text)]
        let l = FriezeLayout(figures: figures, size: CGSize(width: 120, height: 100), pad: 10, head: 4, plinth: 12)
        #expect(l.ground == 90 && l.ceiling == 14)
        #expect(l.base(0).map(\.y) == [78, 78, 90, 90])
        #expect(l.base(0).map(\.x) == [10, 110, 110, 10])
        // Beside a sung figure the room is the same: the tallest note reaches the ceiling.
        let sung = FriezeFigure(contour: Contour(pattern([(0, 1), (12, 1)])))
        let both = FriezeLayout(figures: [sung, figures[0]], size: CGSize(width: 120, height: 100), pad: 10, head: 4, plinth: 12)
        #expect(both.ceiling == 14)
        #expect(abs(both.y(0, pitch: 12) - 14) < 1e-9)
    }

    @Test func aStepWithNoNotesStandsAsItsEmblem() {
        func exercise(_ pattern: Pattern?, _ kind: String?) -> Exercise {
            Exercise(id: "e", updatedAt: .distantPast, name: "E", category: "scale", tags: nil, instrumentID: "piano", origin: "user",
                     pattern: pattern,
                     media: kind.map { Media(sha256: "ab", kind: $0, contentType: "\($0)/mp4", sizeBytes: 10, durationMS: 1000, name: nil) },
                     instructions: Instructions(text: "Breathe"), cue: Cue(text: ""))
        }
        let step = Step(exerciseID: "e"), notes = pattern([(0, 1), (7, 1)])
        #expect(FriezeFigure(step: step, exercise: exercise(nil, "video")).emblem == .video)
        #expect(FriezeFigure(step: step, exercise: exercise(nil, "audio")).emblem == .audio)
        #expect(FriezeFigure(step: step, exercise: exercise(nil, nil)).emblem == .text)
        // Notes come first, whatever else the exercise has.
        let sung = FriezeFigure(step: step, exercise: exercise(notes, "video"))
        #expect(sung.emblem == nil && sung.contour == Contour(notes, category: "scale"))
    }

    @MainActor @Test func theSongbirdHasNoHolesWhereItsShapesOverlap() {
        // Shapes drawn in opposite directions cancel out where they overlap.
        let bird = EmblemArt.audio.fill
        #expect(bird.contains(CGPoint(x: 14, y: 70)), "tail and body")
        #expect(bird.contains(CGPoint(x: 44, y: 47)), "hair and body")
        #expect(bird.contains(CGPoint(x: 53, y: 20)), "hair and head")
    }
}
