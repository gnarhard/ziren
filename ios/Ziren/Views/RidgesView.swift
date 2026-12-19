import SwiftUI

/// How a stack of ridges is drawn: padding, height of a ridge, how far right
/// the highest key sits, and line widths.
struct RidgeStyle {
    var pad: Double = 14
    /// A ridge's height as a share of the box's height.
    var amp: Double = 0.24
    /// How far right a row with shift 1 sits, as a share of the box's width.
    var shift: Double = 0.15
    var line: Double = 1.5
    var currentLine: Double = 2.5
    /// Where a lone ridge's lowest pitch sits, as a share of the box's
    /// height. Without it the ridge is centred.
    var base: Double?

    static let player = RidgeStyle(pad: 16, amp: 54.0 / 276, shift: 56.0 / 336)
    static let overview = RidgeStyle(pad: 10, amp: 0.34, shift: 0.22, line: 1.4, currentLine: 2)
    static let thumbnail = RidgeStyle(pad: 5, amp: 0.36, shift: 0.18, line: 1.2, currentLine: 1.6)
    static let hero = RidgeStyle(pad: 8, amp: 0.4, shift: 90.0 / 332, line: 1.5, currentLine: 1.9)

    func layout(_ rows: [RidgeRow], in size: CGSize) -> RidgeLayout {
        RidgeLayout(rows: rows, size: size, pad: pad, amp: Double(size.height) * amp, shiftWidth: Double(size.width) * shift,
                    base: base.map { Double(size.height) * $0 })
    }
}

/// Where the playhead is: which row, and the beat within its contour.
struct Playhead: Equatable {
    var row: Int
    var beat: Double
}

/// Stacked ridges on black glaze. Rows before `current` are played (dull
/// added white), `current` is bright clay and drawn again on top, later rows
/// are incised. With no current row every ridge is drawn in the resting
/// colour. With `range`, any stretch the singer can't reach is red on every
/// row that isn't played yet.
struct RidgeCanvas: View {
    var rows: [RidgeRow]
    var style: RidgeStyle
    var current: Int?
    var playhead: Playhead?
    /// The siren rides the playhead; she bobs while it plays.
    var showSiren = false
    var bobbing = false
    var time: Double = 0
    /// A highlighted stretch of the current row, in beats: the selected note.
    var highlight: ClosedRange<Double>?
    var background: Color = Theme.ridge
    /// The singer's range, to mark the notes outside it.
    var range: ClosedRange<Int>?

    var body: some View {
        Canvas { ctx, size in
            guard !rows.isEmpty else { return }
            let l = style.layout(rows, in: size)
            // A lone ridge is drawn large, so its curves need more points.
            let samples = max(24, Int(size.width / (rows.count == 1 ? 1 : 3)))
            for k in rows.indices {
                let (line, fill) = l.hill(k, samples: samples)
                ctx.fill(Path { $0.addLines(fill); $0.closeSubpath() }, with: .color(background))
                let color: Color
                if let current {
                    color = k < current ? Theme.playedRidge : k == current ? Theme.gold : Theme.upcomingRidge
                } else {
                    color = Theme.restingRidge
                }
                ctx.stroke(Path { $0.addLines(line) }, with: .color(color),
                           style: StrokeStyle(lineWidth: style.line, lineCap: .round, lineJoin: .round))
                if let range, current.map({ k >= $0 }) ?? true {
                    strokeOutside(k, range, l, samples, width: style.line, in: &ctx)
                }
            }
            guard let current, rows.indices.contains(current) else { return }
            ctx.stroke(Path { $0.addLines(l.line(current, samples: samples)) }, with: .color(Theme.gold),
                       style: StrokeStyle(lineWidth: style.currentLine, lineCap: .round, lineJoin: .round))
            if let range { strokeOutside(current, range, l, samples, width: style.currentLine, in: &ctx) }
            if let highlight {
                ctx.stroke(Path { $0.addLines(l.line(current, from: highlight.lowerBound, to: highlight.upperBound, samples: samples)) },
                           with: .color(Theme.siren), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
            if let playhead, rows.indices.contains(playhead.row) {
                let c = rows[playhead.row].contour
                let p = l.point(playhead.row, beat: min(max(0, playhead.beat), c.beats))
                if showSiren {
                    let bob = bobbing ? sin(time * 7) * 0.8 : 0
                    Siren.draw(in: &ctx, at: CGPoint(x: p.x, y: p.y + bob), singing: bobbing && Int(time * 3) % 2 == 0)
                } else {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Theme.lightGold))
                }
            }
        }
    }
}

extension RidgeCanvas {
    /// Row k's out-of-range stretches, in red over its own colour.
    fileprivate func strokeOutside(_ k: Int, _ range: ClosedRange<Int>, _ l: RidgeLayout, _ samples: Int,
                                   width: Double, in ctx: inout GraphicsContext) {
        for s in rows[k].outside(range) {
            ctx.stroke(Path { $0.addLines(l.line(k, from: s.lowerBound, to: s.upperBound, samples: samples)) },
                       with: .color(Theme.outOfRange), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The siren who rides the ridge, in added white: the archaic half-bird
/// woman of black-figure vases, standing on the line and facing the way the
/// ladder climbs. Drawn from a 120 by 100 figure whose feet rest at (78, 91),
/// about 19 points tall.
enum Siren {
    static let scale: CGFloat = 0.22

    static func draw(in ctx: inout GraphicsContext, at p: CGPoint, singing: Bool) {
        var outer = ctx
        outer.translateBy(x: p.x, y: p.y - 1.3)
        var g = outer
        g.scaleBy(x: scale, y: scale)
        g.translateBy(x: -78, y: -91)
        let white = GraphicsContext.Shading.color(Theme.siren)
        for part in [tail, body, hair, head] { g.fill(part, with: white) }
        g.stroke(legs, with: white, style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))
        g.stroke(feet, with: white, style: StrokeStyle(lineWidth: 3.8, lineCap: .round))
        // Incised in the glaze colour: wing bands, breast, the fillet in her hair.
        g.stroke(incise, with: .color(Theme.ridge), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        // Song: two arcs at her mouth, the far one only every other beat.
        let song = GraphicsContext.Shading.color(Theme.lightGold)
        var near = Path()
        near.addArc(center: CGPoint(x: 6.306, y: -14.5), radius: 2.4, startAngle: .degrees(-45.1), endAngle: .degrees(45.1), clockwise: false)
        outer.stroke(near, with: song, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        if singing {
            var far = Path()
            far.addArc(center: CGPoint(x: 7.078, y: -14.5), radius: 4.4, startAngle: .degrees(-44.8), endAngle: .degrees(44.8), clockwise: false)
            outer.stroke(far, with: song, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
    }

    static let tail = Path { p in
        p.move(to: sirenPoint(52, 57))
        p.addLine(to: sirenPoint(22, 59))
        p.addQuadCurve(to: sirenPoint(15.5, 63.5), control: sirenPoint(14, 59.5))
        p.addQuadCurve(to: sirenPoint(16.5, 68.5), control: sirenPoint(11.5, 66.5))
        p.addQuadCurve(to: sirenPoint(19.5, 73.5), control: sirenPoint(14, 72.5))
        p.addQuadCurve(to: sirenPoint(24.5, 76.5), control: sirenPoint(18.5, 77.5))
        p.addLine(to: sirenPoint(54, 67))
        p.closeSubpath()
    }
    static let body = Path { p in
        p.move(to: sirenPoint(86, 34))
        p.addCurve(to: sirenPoint(98, 56), control1: sirenPoint(98, 37), control2: sirenPoint(103, 47))
        p.addCurve(to: sirenPoint(78, 65), control1: sirenPoint(94, 62), control2: sirenPoint(87, 65))
        p.addLine(to: sirenPoint(48, 64))
        p.addCurve(to: sirenPoint(5, 25), control1: sirenPoint(34, 60), control2: sirenPoint(18, 44))
        p.addCurve(to: sirenPoint(68, 37), control1: sirenPoint(26, 32), control2: sirenPoint(50, 37))
        p.addCurve(to: sirenPoint(86, 34), control1: sirenPoint(76, 37), control2: sirenPoint(81, 35))
        p.closeSubpath()
    }
    static let hair = Path { p in
        p.move(to: sirenPoint(86, 6))
        p.addCurve(to: sirenPoint(76, 18), control1: sirenPoint(80, 7), control2: sirenPoint(76, 12))
        p.addCurve(to: sirenPoint(76, 28), control1: sirenPoint(76, 22), control2: sirenPoint(78, 24))
        p.addCurve(to: sirenPoint(75, 39), control1: sirenPoint(74, 32), control2: sirenPoint(77, 35))
        p.addCurve(to: sirenPoint(74, 51), control1: sirenPoint(73, 43), control2: sirenPoint(76, 47))
        p.addLine(to: sirenPoint(88, 50))
        p.addLine(to: sirenPoint(90, 20))
        p.closeSubpath()
    }
    static let head = Path { p in
        p.move(to: sirenPoint(86, 6))
        p.addCurve(to: sirenPoint(101.5, 13), control1: sirenPoint(93, 4), control2: sirenPoint(100, 7))
        p.addLine(to: sirenPoint(102, 16))
        p.addLine(to: sirenPoint(105.5, 21.5))
        p.addLine(to: sirenPoint(102.3, 22.7))
        p.addLine(to: sirenPoint(103.3, 24.8))
        p.addLine(to: sirenPoint(101.6, 25.8))
        p.addLine(to: sirenPoint(102.2, 28.6))
        p.addCurve(to: sirenPoint(94, 33), control1: sirenPoint(100.5, 31.5), control2: sirenPoint(97, 33))
        p.addLine(to: sirenPoint(94.5, 38))
        p.addLine(to: sirenPoint(82, 40))
        p.addLine(to: sirenPoint(80, 12))
        p.addCurve(to: sirenPoint(86, 6), control1: sirenPoint(81, 9), control2: sirenPoint(83, 7))
        p.closeSubpath()
    }
    static let legs = Path { p in
        p.move(to: sirenPoint(85, 62))
        p.addLine(to: sirenPoint(79.5, 76))
        p.addLine(to: sirenPoint(85, 88.5))
        p.move(to: sirenPoint(70, 63))
        p.addLine(to: sirenPoint(64, 76))
        p.addLine(to: sirenPoint(68.5, 88.5))
    }
    static let feet = Path { p in
        p.move(to: sirenPoint(78.5, 90))
        p.addLine(to: sirenPoint(94, 90))
        p.move(to: sirenPoint(61.5, 90))
        p.addLine(to: sirenPoint(75.5, 90))
    }
    static let incise = Path { p in
        p.move(to: sirenPoint(66, 39))
        p.addLine(to: sirenPoint(61, 62))
        p.move(to: sirenPoint(61, 39))
        p.addLine(to: sirenPoint(56, 61.5))
        p.move(to: sirenPoint(88, 37.5))
        p.addCurve(to: sirenPoint(94, 53), control1: sirenPoint(93, 41), control2: sirenPoint(95.5, 47))
        p.move(to: sirenPoint(83.5, 9.5))
        p.addCurve(to: sirenPoint(100, 10.5), control1: sirenPoint(89, 7), control2: sirenPoint(95, 7.5))
    }
}

private nonisolated func sirenPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// An exercise's ridges, one per key, for the player and the exercise screen.
/// While the player plays this step, the current key is bright clay and the siren
/// rides it; Reduce Motion moves her note to note.
struct ExerciseRidges: View {
    @Environment(Player.self) private var player
    @Environment(LibraryStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pattern: Pattern
    var category: String?
    var style: RidgeStyle = .player
    /// Follow the player: only when it is playing this pattern.
    var live = false
    /// What fills each hill. Clear lets what is behind the ridges show.
    var background: Color = Theme.ridge

    var body: some View {
        let ridges = Ridges.exercise(pattern, category: category)
        if live {
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : nil, paused: !player.isPlaying)) { tl in
                let pos = player.position(at: player.playhead())
                let head = pos.map { Playhead(row: $0.keyIndex, beat: snapped($0.beatInKey, ridges.rows, $0.keyIndex)) }
                RidgeCanvas(rows: ridges.rows, style: style, current: pos?.keyIndex ?? 0, playhead: head,
                            showSiren: true, bobbing: player.isPlaying && !reduceMotion,
                            time: tl.date.timeIntervalSinceReferenceDate, background: background, range: range)
                    .accessibilityElement()
                    .accessibilityLabel(label(pos, keys: ridges.keys))
            }
        } else {
            RidgeCanvas(rows: ridges.rows, style: style, current: nil, background: background, range: range)
                .accessibilityElement()
                .accessibilityLabel(summary(ridges.keys))
        }
    }

    private var range: ClosedRange<Int> {
        store.settings.vocalLow...max(store.settings.vocalLow, store.settings.vocalHigh)
    }

    /// With Reduce Motion the siren jumps from note to note instead of gliding.
    private func snapped(_ beat: Double, _ rows: [RidgeRow], _ k: Int) -> Double {
        guard reduceMotion, rows.indices.contains(k) else { return beat }
        let segs = rows[k].contour.segments
        return segs.last(where: { $0.start <= beat })?.start ?? beat
    }

    private func label(_ pos: StepPosition?, keys: [Int]) -> String {
        guard let pos, keys.indices.contains(pos.keyIndex) else { return summary(keys) }
        return "Key \(pos.keyIndex + 1) of \(pos.keyCount), starting on \(Music.noteName(keys[pos.keyIndex]))"
    }

    private func summary(_ keys: [Int]) -> String {
        guard let first = keys.first, let hi = keys.max() else { return "No keys" }
        return "\(keys.count) keys, from \(Music.noteName(first)) up to \(Music.noteName(hi))"
    }
}

/// A small picture of a pattern or routine, rendered once and kept.
struct RidgeThumbnail: View {
    var rows: [RidgeRow]
    var key: String
    var size = CGSize(width: 64, height: 48)
    var style: RidgeStyle = .thumbnail
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let img = image() {
                Image(uiImage: img).resizable()
            } else {
                Theme.ridge
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
        .accessibilityHidden(true)
    }

    private func image() -> UIImage? {
        let k = "\(key):\(Int(size.width))x\(Int(size.height))@\(scale)" as NSString
        if let hit = Self.cache.object(forKey: k) { return hit }
        let r = ImageRenderer(content: RidgeCanvas(rows: rows, style: style, current: nil)
            .frame(width: size.width, height: size.height)
            .background(Theme.ridge))
        r.scale = scale
        guard let img = r.uiImage else { return nil }
        Self.cache.setObject(img, forKey: k)
        return img
    }

    private static let cache = NSCache<NSString, UIImage>()
}

extension RidgeThumbnail {
    /// An exercise: up to eight of its keys.
    init(exercise e: Exercise, size: CGSize = CGSize(width: 64, height: 48), style: RidgeStyle = .thumbnail) {
        let rows = Ridges.exercise(e.pattern, category: e.category, max: Ridges.thumbnailRows).rows
        self.init(rows: rows, key: "e:\(e.category):\(e.pattern.hashValue)", size: size, style: style)
    }

    /// A routine: one ridge per step.
    init(routine r: Routine, store: LibraryStore, size: CGSize = CGSize(width: 64, height: 48), style: RidgeStyle = .thumbnail) {
        let steps = r.steps.compactMap { s in store.exercise(s.exerciseID).map { (pattern: $0.pattern.withOverrides(s), category: Optional($0.category)) } }
        let rows = Ridges.sampleRoutine(steps)
        var h = Hasher()
        for s in steps { h.combine(s.pattern); h.combine(s.category) }
        self.init(rows: rows, key: "r:\(h.finalize())", size: size, style: style)
    }
}

extension Ridges {
    /// A routine's ridges, at most a dozen so a long routine still reads.
    static func sampleRoutine(_ steps: [(pattern: Pattern, category: String?)]) -> [RidgeRow] {
        let idx = sample(steps.count, max: 12)
        return routine(idx.map { steps[$0] })
    }
}
