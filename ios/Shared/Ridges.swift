import CoreGraphics
import Foundation

// Ridges: a pattern drawn as a line of hills, one per key of its ladder,
// stacked top to bottom like waves and drawn back to front. Ported from the
// night-sea design boards (Main and Playing); keep the two in step.

/// The shape of one pass of a pattern: the pitch sung at each beat, in
/// semitones above the key's root, with a smooth glide into each note.
nonisolated struct Contour: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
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

    /// The pitch range the ridge's height maps to; at least one semitone.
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

/// One ridge in a stack: a contour, and how far right it sits, from 0 to 1.
nonisolated struct RidgeRow: Equatable, Sendable {
    var contour: Contour
    var shift: Double
    /// The key's root as a MIDI note, when the row stands for one key.
    var root: Int?

    /// The stretches, in beats, where the singer would leave `range`. The
    /// notes still play; the ridge marks them.
    func outside(_ range: ClosedRange<Int>) -> [ClosedRange<Double>] {
        guard let root else { return [] }
        return contour.segments.compactMap { s in
            guard s.sung, !range.contains(root + Int(s.pitch.rounded())) else { return nil }
            return s.start...(s.start + s.beats)
        }
    }
}

/// Where each ridge of a stack sits in a box. Row 0 is at the back (top);
/// each later row is one gap lower, and further right by its shift.
nonisolated struct RidgeLayout: Sendable {
    var rows: [RidgeRow]
    var size: CGSize
    /// Padding on every side.
    var pad: Double
    /// The height of a ridge from its lowest to its highest pitch.
    var amp: Double
    /// How far right a row with shift 1 sits.
    var shiftWidth: Double
    /// Where a lone ridge's lowest pitch sits. Without it the ridge is centred.
    var base: Double?

    var ridgeWidth: Double { max(1, Double(size.width) - 2 * pad - shiftWidth) }
    var gap: Double { rows.count > 1 ? (Double(size.height) - 2 * pad - amp) / Double(rows.count - 1) : 0 }

    /// The baseline of a row: where its lowest pitch sits.
    func baseY(_ k: Int) -> Double {
        rows.count > 1 ? pad + amp + Double(k) * gap : base ?? (Double(size.height) + amp) / 2
    }

    func x0(_ k: Int) -> Double { pad + rows[k].shift * shiftWidth }

    /// The point on row k at a beat of its contour.
    func point(_ k: Int, beat t: Double) -> CGPoint {
        let c = rows[k].contour
        let x = x0(k) + (c.beats > 0 ? t / c.beats : 0) * ridgeWidth
        return CGPoint(x: x, y: baseY(k) - c.height(at: t) * amp)
    }

    /// Row k's line from beat a to beat b, sampled finely enough to look smooth.
    func line(_ k: Int, from a: Double = 0, to b: Double? = nil, samples: Int = 90) -> [CGPoint] {
        let c = rows[k].contour
        let end = b ?? c.beats
        let n = max(2, Int((Double(samples) * (end - a) / max(c.beats, 0.001)).rounded(.up)))
        return (0...n).map { point(k, beat: a + (end - a) * Double($0) / Double(n)) }
    }

    /// Row k as a filled hill: its line, closed a little under its baseline.
    func hill(_ k: Int, samples: Int = 90) -> (line: [CGPoint], fill: [CGPoint]) {
        let l = line(k, samples: samples)
        let y = baseY(k) + 3
        return (l, l + [CGPoint(x: x0(k) + ridgeWidth, y: y), CGPoint(x: x0(k), y: y)])
    }
}

nonisolated enum Ridges {
    /// The most ridges a thumbnail shows.
    static let thumbnailRows = 8

    /// An exercise: one ridge per key of its ladder, each shifted right by its
    /// distance in semitones from the lowest key. With `max`, at most that many
    /// keys, sampled evenly. Also returns which key each row stands for.
    static func exercise(_ p: Pattern, category: String?, max: Int? = nil) -> (rows: [RidgeRow], keyIndices: [Int], keys: [Int]) {
        guard let keys = try? p.ladder.keys(), !keys.isEmpty else { return ([], [], []) }
        let contour = Contour(p, category: category)
        let lo = keys.min()!, span = Swift.max(keys.max()! - lo, 1)
        let idx = sample(keys.count, max: max ?? keys.count)
        let rows = idx.map { RidgeRow(contour: contour, shift: Double(keys[$0] - lo) / Double(span), root: keys[$0]) }
        return (rows, idx, keys)
    }

    /// A routine: one ridge per step, each its exercise's contour, stepping
    /// right from first to last.
    static func routine(_ steps: [(pattern: Pattern, category: String?)]) -> [RidgeRow] {
        let n = steps.count
        return steps.enumerated().map { i, s in
            RidgeRow(contour: Contour(s.pattern, category: s.category), shift: n > 1 ? Double(i) / Double(n - 1) : 0)
        }
    }

    /// n indices spread evenly over 0..<count, ends included.
    static func sample(_ count: Int, max: Int) -> [Int] {
        guard count > max, max > 1 else { return Array(0..<Swift.min(count, Swift.max(max, 1))) }
        return (0..<max).map { Int((Double($0) * Double(count - 1) / Double(max - 1)).rounded()) }
    }

    /// The width the right shift takes: `perSemitone` per semitone between the
    /// lowest and highest key, but never more than a third of the box.
    static func shiftWidth(keys: [Int], perSemitone: Double, width: Double, pad: Double) -> Double {
        guard let lo = keys.min(), let hi = keys.max() else { return 0 }
        return min(Double(hi - lo) * perSemitone, (width - 2 * pad) / 3)
    }
}
