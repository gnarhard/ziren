import CoreGraphics
import Foundation

// The frieze: a pattern drawn as a row of black figures on a clay band, one
// per key of its ladder, side by side on a ground line. Every note stands at
// its true height, so a ladder that climbs draws figures that climb, and one
// that comes back down draws them coming back down.

/// The shape of one pass of a pattern: the pitch sung at each beat, in
/// semitones above the key's root, with a smooth glide into each note.
nonisolated struct Contour: Hashable, Sendable {
    struct Segment: Hashable, Sendable {
        var start: Double
        var beats: Double
        /// Where it settles, in semitones above the root.
        var pitch: Double
        /// Where the glide into it starts.
        var from: Double
        /// How many beats the glide takes; 0 is a step.
        var glide: Double
        /// False for the prelude, which the instrument plays but nobody sings.
        var sung = true
    }

    var segments: [Segment]
    var beats: Double
    var lo: Double
    var hi: Double

    /// One pitch all through, however long: its line alone would be flat.
    var isHeldNote: Bool { lo == hi && segments.contains(where: \.sung) }

    /// The pitch range a figure's height maps to; at least one semitone.
    var range: Double { max(hi - lo, 1) }

    /// The pitch at a beat. Before the start it is the first pitch, after the
    /// end the last.
    func pitch(at t: Double) -> Double {
        guard let first = segments.first else { return 0 }
        if t <= first.start { return first.from }
        let s = segments.last(where: { $0.start <= t }) ?? first
        let u = t - s.start
        guard s.glide > 0, u < s.glide else { return s.pitch }
        let k = u / s.glide
        return s.from + (s.pitch - s.from) * k * k * (3 - 2 * k)
    }

    /// Height at a beat from 0 (lowest pitch) to 1 (highest).
    func height(at t: Double) -> Double { (pitch(at: t) - lo) / range }

    /// The glide length the boards use: a short scoop, or most of the note on a siren.
    static func glide(beats: Double, siren: Bool) -> Double { siren ? beats * 0.55 : min(0.14, beats * 0.35) }

    init(segments: [Segment]) {
        self.segments = segments
        let last = segments.last
        beats = last.map { $0.start + $0.beats } ?? 0
        let pitches = segments.flatMap { [$0.pitch, $0.from] }
        lo = pitches.min() ?? 0
        hi = pitches.max() ?? 0
    }

    /// A recording's loudness as a figure: one beat per bar, the loudest a
    /// twelve-semitone peak, so it stands as tall as an octave pattern. With
    /// no bars (a text step, or a file not on the phone) it is a flat plinth.
    init(peaks: [Float]) {
        guard !peaks.isEmpty else {
            self.init(segments: [Segment(start: 0, beats: 1, pitch: 0, from: 0, glide: 0, sung: false)])
            return
        }
        var from = 0.0
        self.init(segments: peaks.enumerated().map { i, p in
            let pitch = Double(p) * 12
            defer { from = pitch }
            return Segment(start: Double(i), beats: 1, pitch: pitch, from: from, glide: 0.3)
        })
    }

    /// One pass of a pattern: the prelude (flat on the root), then the notes.
    /// A rest holds the pitch before it. A siren glides over 55% of each note.
    init(_ p: Pattern, category: String? = nil) {
        let siren = category == "siren"
        var segs: [Segment] = []
        var t = 0.0
        var prev: Double?
        let pre = p.preludeBeats ?? 0
        if let prelude = p.prelude, prelude != "none", pre > 0 {
            segs.append(Segment(start: 0, beats: pre, pitch: 0, from: 0, glide: 0, sung: false))
            prev = 0
            t = pre
        }
        // A rest before the first sung note holds that note.
        let firstSung = p.notes.lazy.compactMap(\.offset).first.map(Double.init) ?? 0
        for n in p.notes where n.beats > 0 {
            let target = n.offset.map(Double.init) ?? prev ?? firstSung
            let from = prev ?? target
            let g = from == target ? 0 : Self.glide(beats: n.beats, siren: siren)
            segs.append(Segment(start: t, beats: n.beats, pitch: target, from: from, glide: g))
            prev = target
            t += n.beats
        }
        self.init(segments: segs)
    }
}

/// What a step with no notes stands as on a routine's frieze: an eye for a
/// video, a songbird for a recording, an inscribed stone for text.
nonisolated enum FriezeEmblem: Hashable, Sendable {
    case video, audio, text
}

/// One figure of a frieze: a contour, and how far up its root stands.
nonisolated struct FriezeFigure: Hashable, Sendable {
    var contour: Contour
    /// Semitones from the frieze's lowest root up to this figure's root.
    var lift: Double = 0
    /// The key's root as a MIDI note, when the figure stands for one key.
    var root: Int?
    /// Drawn on the low base in place of the contour, for a step with no notes.
    var emblem: FriezeEmblem?
    /// How many semitones a held note is raised by, so that it stands as a
    /// colonnade: one long roof, held up. Only for show: the contour keeps its
    /// pitches.
    var rise: Double = 0

    /// The rise of a held note: a fifth, lower than most patterns reach.
    static let heldRise = 7.0

    /// The lowest and highest it stands, in semitones over the lowest root.
    var bottom: Double { lift + contour.lo }
    var top: Double { lift + contour.hi + rise }

    /// Where a raised note comes up and goes back down, in beats. It comes up
    /// after the prelude, which nobody sings.
    private var ledges: (up: ClosedRange<Double>, down: ClosedRange<Double>) {
        let beats = contour.beats, slope = beats * 0.02
        let sung = contour.segments.first(where: \.sung)?.start ?? 0
        let from = max(sung, beats * 0.08), to = beats * 0.92
        return (from...(from + slope), (to - slope)...to)
    }

    /// How much of the rise there is at a beat.
    func raised(at t: Double) -> Double {
        guard rise > 0 else { return 0 }
        func ease(_ r: ClosedRange<Double>) -> Double {
            let x = min(max((t - r.lowerBound) / max(r.upperBound - r.lowerBound, 1e-9), 0), 1)
            return x * x * (3 - 2 * x)
        }
        let (up, down) = ledges
        return rise * (ease(up) - ease(down))
    }

    /// The beats a raised note's flat top lasts, or nil if it isn't raised.
    var roof: ClosedRange<Double>? {
        guard rise > 0, ledges.up.upperBound < ledges.down.lowerBound else { return nil }
        return ledges.up.upperBound...ledges.down.lowerBound
    }

    /// The beats a line needs points at to draw the rise without cut corners.
    var raisedBeats: [Double] {
        guard rise > 0 else { return [] }
        return [ledges.up, ledges.down].flatMap { r in (0...8).map { r.lowerBound + (r.upperBound - r.lowerBound) * Double($0) / 8 } }
    }

    /// The stretches, in beats, where the singer would leave `range`. The
    /// notes still play; the frieze marks them.
    func outside(_ range: ClosedRange<Int>) -> [ClosedRange<Double>] {
        guard let root else { return [] }
        return contour.segments.compactMap { s in
            guard s.sung, !range.contains(root + Int(s.pitch.rounded())) else { return nil }
            return s.start...(s.start + s.beats)
        }
    }
}

/// Where each figure of a frieze stands. Figures share the band's width
/// evenly, first on the left. One semitone is the same height everywhere,
/// so a figure's top edge is its notes at their true pitch.
nonisolated struct FriezeLayout: Sendable {
    var figures: [FriezeFigure]
    /// The band's left edge and width.
    var minX: Double
    var width: Double
    /// The ground line every figure stands on.
    var ground: Double
    /// The height of one semitone.
    var unit: Double
    /// How far above the ground the lowest pitch sits, so no figure is flat.
    var plinth: Double
    /// The lowest pitch in the frieze, in semitones above the lowest root.
    var lo: Double
    /// The top of the room the figures stand in: the tallest one reaches it.
    var ceiling: Double

    init(figures: [FriezeFigure], minX: Double, width: Double, ground: Double, unit: Double, plinth: Double, lo: Double) {
        self.figures = figures
        self.minX = minX
        self.width = width
        self.ground = ground
        self.unit = unit
        self.plinth = plinth
        self.lo = lo
        let hi = figures.map(\.top).max() ?? lo
        ceiling = ground - plinth - (hi - lo) * unit
    }

    /// Fit the figures in a box: `pad` on every side, `head` more above the
    /// tallest figure and `foot` more under the ground line.
    init(figures: [FriezeFigure], size: CGSize, pad: Double, head: Double = 0, foot: Double = 0, plinth: Double) {
        let lo = figures.map(\.bottom).min() ?? 0
        let hi = figures.map(\.top).max() ?? 0
        let ground = Double(size.height) - pad - foot
        // A short box gives up the plinth before it gives up the figures.
        let room = max(0, ground - pad - head)
        let plinth = min(plinth, room / 3)
        self.init(figures: figures, minX: pad, width: max(1, Double(size.width) - 2 * pad), ground: ground,
                  unit: (room - plinth) / max(hi - lo, 1), plinth: plinth, lo: lo)
        // The whole room, even when every figure is flat.
        ceiling = ground - room
    }

    var figureWidth: Double { figures.isEmpty ? 0 : width / Double(figures.count) }

    func x0(_ k: Int) -> Double { minX + Double(k) * figureWidth }

    /// Where a pitch of figure k sits, in semitones above its root.
    func y(_ k: Int, pitch: Double) -> Double { ground - plinth - (figures[k].lift + pitch - lo) * unit }

    /// The point on figure k's top edge at a beat of its contour.
    func point(_ k: Int, beat t: Double) -> CGPoint {
        let c = figures[k].contour
        return CGPoint(x: x0(k) + (c.beats > 0 ? t / c.beats : 0) * figureWidth, y: y(k, pitch: c.pitch(at: t) + figures[k].raised(at: t)))
    }

    /// Figure k's top edge from beat a to beat b. `samples` is how many
    /// points a whole figure gets, on top of the ones each glide needs: a
    /// quick glide falls between two even samples, which would cut its corners.
    func line(_ k: Int, from a: Double = 0, to b: Double? = nil, samples: Int = 24) -> [CGPoint] {
        let c = figures[k].contour
        let end = b ?? c.beats
        let n = max(2, Int((Double(samples) * (end - a) / max(c.beats, 0.001)).rounded(.up)))
        let even = (0...n).map { a + (end - a) * Double($0) / Double(n) }
        let glides = c.segments.flatMap { s in
            s.glide > 0 ? (0...8).map { s.start + s.glide * Double($0) / 8 } : [s.start]
        }
        return (even + (glides + figures[k].raisedBeats).filter { $0 > a && $0 < end }).sorted().map { point(k, beat: $0) }
    }

    /// Figure k's whole shape: its top edge, closed along the ground.
    func outline(_ k: Int, samples: Int = 24) -> [CGPoint] {
        line(k, samples: samples) + [CGPoint(x: x0(k) + figureWidth, y: ground), CGPoint(x: x0(k), y: ground)]
    }

    /// What is left in clay inside figure k when it is a raised note: the gaps
    /// between its columns, and a line along its roof. One unit across is
    /// `across` points and one unit up `up`, as for an emblem.
    func openings(_ k: Int, across: Double = 1, up: Double = 1) -> [[CGPoint]] {
        guard let roof = figures[k].roof else { return [] }
        let left = point(k, beat: roof.lowerBound), right = point(k, beat: roof.upperBound)
        let floor = y(k, pitch: figures[k].contour.lo)
        let wide = right.x - left.x, tall = floor - left.y
        func at(_ x: Double, _ part: Double) -> CGPoint { CGPoint(x: x, y: floor - tall * part) }
        // Columns a little narrower than the gaps, and as many as look right for its height.
        let gaps = max(1, Int((wide * across / (tall * up * 0.38)).rounded()))
        let gap = wide / (Double(gaps) + 0.8 * Double(gaps + 1))
        guard gap * across >= 0.6 else { return [] }
        var shapes = (0..<gaps).map { i -> [CGPoint] in
            let l = left.x + gap * (0.8 + 1.8 * Double(i)), r = l + gap, flare = gap * 0.2
            // Each column spreads under the roof.
            return [at(l, 0.03), at(l, 0.66), at(l + flare, 0.74), at(r - flare, 0.74), at(r, 0.66), at(r, 0.03)]
        }
        let line = min(0.9, tall * up * 0.03) / (tall * up)
        if line * tall * up >= 0.35 {
            let xs = (0...24).map { left.x + wide * Double($0) / 24 }
            shapes.append(xs.map { at($0, 0.86 - line / 2) } + xs.reversed().map { at($0, 0.86 + line / 2) })
        }
        return shapes
    }

    /// Figure k's low base alone: what an emblem stands on.
    func base(_ k: Int) -> [CGPoint] {
        let x = x0(k), top = ground - plinth
        return [CGPoint(x: x, y: top), CGPoint(x: x + figureWidth, y: top),
                CGPoint(x: x + figureWidth, y: ground), CGPoint(x: x, y: ground)]
    }
}

nonisolated enum Frieze {
    /// The most figures a thumbnail shows.
    static let thumbnailFigures = 8

    /// An exercise: one figure per key of its ladder, in the order they are
    /// sung, each lifted by its distance from the lowest key. With `max`, at
    /// most that many keys, sampled evenly. Also returns which key each
    /// figure stands for.
    static func exercise(_ p: Pattern, category: String?, max: Int? = nil) -> (figures: [FriezeFigure], keyIndices: [Int], keys: [Int]) {
        guard let keys = try? p.ladder.keys(), !keys.isEmpty else { return ([], [], []) }
        let contour = Contour(p, category: category)
        let lo = keys.min()!
        let idx = sample(keys.count, max: max ?? keys.count)
        // Over several keys a held note climbs. In one key it needs raising.
        let rise = contour.isHeldNote && keys.max() == lo ? FriezeFigure.heldRise : 0
        return (idx.map { FriezeFigure(contour: contour, lift: Double(keys[$0] - lo), root: keys[$0], rise: rise) }, idx, keys)
    }

    /// n indices spread evenly over 0..<count, ends included.
    static func sample(_ count: Int, max: Int) -> [Int] {
        guard count > max, max > 1 else { return Array(0..<Swift.min(count, Swift.max(max, 1))) }
        return (0..<max).map { Int((Double($0) * Double(count - 1) / Double(max - 1)).rounded()) }
    }
}
