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

    static let editor = RidgeStyle(pad: 14, amp: 42.0 / 180, shift: 49.0 / 336)
    static let player = RidgeStyle(pad: 16, amp: 54.0 / 276, shift: 56.0 / 336)
    static let overview = RidgeStyle(pad: 10, amp: 0.34, shift: 0.22, line: 1.4, currentLine: 2)
    static let thumbnail = RidgeStyle(pad: 5, amp: 0.36, shift: 0.18, line: 1.2, currentLine: 1.6)
    static let hero = RidgeStyle(pad: 8, amp: 0.4, shift: 90.0 / 332, line: 1.5, currentLine: 1.9)

    func layout(_ rows: [RidgeRow], in size: CGSize) -> RidgeLayout {
        RidgeLayout(rows: rows, size: size, pad: pad, amp: Double(size.height) * amp, shiftWidth: Double(size.width) * shift)
    }
}

/// Where the playhead is: which row, and the beat within its contour.
struct Playhead: Equatable {
    var row: Int
    var beat: Double
}

/// Stacked ridges on the night sea. Rows before `current` are finished,
/// `current` is gold and drawn again on top, later rows are upcoming. With
/// no current row every ridge is drawn in the resting colour.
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

    var body: some View {
        Canvas { ctx, size in
            guard !rows.isEmpty else { return }
            let l = style.layout(rows, in: size)
            let samples = max(24, Int(size.width / 3))
            for k in rows.indices {
                let (line, fill) = l.hill(k, samples: samples)
                ctx.fill(Path { $0.addLines(fill); $0.closeSubpath() }, with: .color(background))
                let color: Color
                if let current {
                    color = k < current ? Theme.finishedRidge : k == current ? Theme.gold : Theme.upcomingRidge
                } else {
                    color = Theme.restingRidge
                }
                ctx.stroke(Path { $0.addLines(line) }, with: .color(color),
                           style: StrokeStyle(lineWidth: style.line, lineCap: .round, lineJoin: .round))
            }
            guard let current, rows.indices.contains(current) else { return }
            ctx.stroke(Path { $0.addLines(l.line(current, samples: samples)) }, with: .color(Theme.gold),
                       style: StrokeStyle(lineWidth: style.currentLine, lineCap: .round, lineJoin: .round))
            if let highlight {
                var glow = ctx
                glow.addFilter(.shadow(color: Theme.gold.opacity(0.9), radius: 4))
                glow.stroke(Path { $0.addLines(l.line(current, from: highlight.lowerBound, to: highlight.upperBound, samples: samples)) },
                            with: .color(.white), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
            if let playhead, rows.indices.contains(playhead.row) {
                let c = rows[playhead.row].contour
                let p = l.point(playhead.row, beat: min(max(0, playhead.beat), c.beats))
                if showSiren {
                    let bob = bobbing ? sin(time * 7) * 0.8 : 0
                    Siren.draw(in: &ctx, at: CGPoint(x: p.x, y: p.y + bob), singing: bobbing && Int(time * 3) % 2 == 0)
                } else {
                    var dot = ctx
                    dot.addFilter(.shadow(color: Theme.gold.opacity(0.85), radius: 4))
                    dot.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Theme.lightGold))
                }
            }
        }
    }
}

/// The little siren who rides the ridge: a 24-point glyph whose tail sits on
/// the line.
enum Siren {
    static func draw(in ctx: inout GraphicsContext, at p: CGPoint, singing: Bool) {
        var g = ctx
        g.translateBy(x: p.x - 12, y: p.y - 15.5)
        g.addFilter(.shadow(color: Color(red: 232 / 255, green: 195 / 255, blue: 106 / 255).opacity(0.85), radius: 5))
        let white = GraphicsContext.Shading.color(.white)
        var hair = Path()
        hair.move(to: CGPoint(x: 14.4, y: 3.1))
        hair.addCurve(to: CGPoint(x: 10, y: 9.2), control1: CGPoint(x: 11, y: 2.7), control2: CGPoint(x: 9.4, y: 5.6))
        g.stroke(hair, with: white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        g.fill(Path(ellipseIn: CGRect(x: 15 - 2.4, y: 5.2 - 2.4, width: 4.8, height: 4.8)), with: white)
        var body = Path()
        body.move(to: CGPoint(x: 15.2, y: 7.9))
        body.addCurve(to: CGPoint(x: 12.2, y: 16), control1: CGPoint(x: 17, y: 10.6), control2: CGPoint(x: 16, y: 14))
        body.addCurve(to: CGPoint(x: 6, y: 16.6), control1: CGPoint(x: 9.8, y: 17.3), control2: CGPoint(x: 7.7, y: 17.4))
        g.stroke(body, with: white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        var tail = Path()
        tail.move(to: CGPoint(x: 6, y: 16.6)); tail.addLine(to: CGPoint(x: 3.5, y: 14.6))
        tail.move(to: CGPoint(x: 6, y: 16.6)); tail.addLine(to: CGPoint(x: 4, y: 19.3))
        g.stroke(tail, with: white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        // Song: two arcs, the far one only every other beat.
        var near = Path()
        near.addArc(center: CGPoint(x: 17.03, y: 5.3), radius: 2.6, startAngle: .degrees(-40.8), endAngle: .degrees(40.8), clockwise: false)
        g.stroke(near, with: .color(Theme.lightGold), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        if singing {
            var far = Path()
            far.addArc(center: CGPoint(x: 17.8, y: 5.3), radius: 4.6, startAngle: .degrees(-42.4), endAngle: .degrees(42.4), clockwise: false)
            g.stroke(far, with: .color(Theme.lightGold), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
    }
}

/// An exercise's ridges, one per key, for the player and the exercise screen.
/// While the player plays this step, the current key is gold and the siren
/// rides it; Reduce Motion moves her note to note.
struct ExerciseRidges: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pattern: Pattern
    var category: String?
    var style: RidgeStyle = .player
    /// Follow the player: only when it is playing this pattern.
    var live = false

    var body: some View {
        let ridges = Ridges.exercise(pattern, category: category)
        if live {
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : nil, paused: !player.isPlaying)) { tl in
                let pos = player.position(at: player.playhead())
                let head = pos.map { Playhead(row: $0.keyIndex, beat: snapped($0.beatInKey, ridges.rows, $0.keyIndex)) }
                RidgeCanvas(rows: ridges.rows, style: style, current: pos?.keyIndex ?? 0, playhead: head,
                            showSiren: true, bobbing: player.isPlaying && !reduceMotion,
                            time: tl.date.timeIntervalSinceReferenceDate)
                    .accessibilityElement()
                    .accessibilityLabel(label(pos, keys: ridges.keys))
            }
        } else {
            RidgeCanvas(rows: ridges.rows, style: style, current: nil)
                .accessibilityElement()
                .accessibilityLabel(summary(ridges.keys))
        }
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
