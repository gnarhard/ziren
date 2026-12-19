import SwiftUI

/// How a frieze is drawn: its padding, the room over the figures, and
/// whether Greek key bands run above and below it.
struct FriezeStyle {
    var pad: Double = 12
    /// Room kept clear above the tallest figure, for the siren to stand in.
    var head: Double = 0
    /// How far above the ground the lowest note sits.
    var plinth: Double = 14
    /// Greek key bands above and below the figures.
    var borders = false
    /// The incised line between two figures.
    var incision: Double = 0.9
    var groundLine: Double = 1.6
    /// Drawn on black glaze instead of clay, as a bright clay line with a
    /// faint fill, so what is under it still shows: the pattern editor's grid.
    var onGlaze = false
    /// A set place for the figures, in place of fitting them to the box.
    var fixed: Fixed?

    struct Fixed {
        var minX: Double
        var width: Double
        var ground: Double
        var unit: Double
        var plinth: Double
        var lo: Double
    }

    static let player = FriezeStyle(pad: 12, head: 24, plinth: 16, borders: true)
    static let overview = FriezeStyle(pad: 12, head: 24, plinth: 16, borders: true)
    /// A routine's steps, where no siren walks.
    static let routine = FriezeStyle(pad: 10, head: 4, plinth: 12, borders: true)
    static let thumbnail = FriezeStyle(pad: 5, plinth: 4, incision: 0.5, groundLine: 1)
    static let hero = FriezeStyle(pad: 9, plinth: 10, incision: 0.8, groundLine: 1.4)

    /// The depth of a Greek key band, and the gap between it and the figures.
    static let band = 7.0
    static let bandGap = 7.0

    func layout(_ figures: [FriezeFigure], in size: CGSize) -> FriezeLayout {
        if let f = fixed {
            return FriezeLayout(figures: figures, minX: f.minX, width: f.width, ground: f.ground, unit: f.unit, plinth: f.plinth, lo: f.lo)
        }
        let edge = borders ? Self.band + Self.bandGap : 0
        return FriezeLayout(figures: figures, size: size, pad: pad, head: head + edge, foot: edge, plinth: plinth)
    }
}

/// Where the playhead is: which figure, and the beat within its contour.
struct Playhead: Equatable {
    var figure: Int
    var beat: Double
}

/// A frieze on the clay: black figures side by side on a ground line.
/// Figures before `current` are sung (added red), `current` is added white
/// with a black edge, later ones are black. With no current figure they are
/// all black. With `range`, any stretch the singer can't reach is edged in
/// red on every figure that isn't sung yet.
struct FriezeCanvas: View {
    var figures: [FriezeFigure]
    var style: FriezeStyle
    var current: Int?
    var playhead: Playhead?
    /// The siren walks at the playhead; she bobs while it plays.
    var showSiren = false
    var bobbing = false
    var time: Double = 0
    /// A highlighted stretch of the current figure, in beats: the selected note.
    var highlight: ClosedRange<Double>?
    /// The singer's range, to mark the notes outside it.
    var range: ClosedRange<Int>?

    var body: some View {
        Canvas { ctx, size in
            guard !figures.isEmpty else { return }
            let l = style.layout(figures, in: size)
            let samples = max(8, Int(l.figureWidth / 1.5))
            if style.onGlaze {
                drawOnGlaze(l, samples, in: &ctx)
            } else {
                drawOnClay(l, samples, size, in: &ctx)
            }
            guard let playhead, figures.indices.contains(playhead.figure) else { return }
            let c = figures[playhead.figure].contour
            let p = l.point(playhead.figure, beat: min(max(0, playhead.beat), c.beats))
            if showSiren {
                let bob = bobbing ? sin(time * 7) * 0.8 : 0
                Siren.draw(in: &ctx, at: CGPoint(x: p.x, y: p.y + bob), singing: bobbing && Int(time * 3) % 2 == 0, onGlaze: style.onGlaze)
            } else {
                let dot = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                ctx.fill(dot, with: .color(style.onGlaze ? Theme.lightGold : Theme.ink))
                if !style.onGlaze { ctx.stroke(dot, with: .color(Theme.siren), lineWidth: 1.5) }
            }
        }
    }
}

extension FriezeCanvas {
    private func closed(_ points: [CGPoint]) -> Path { Path { $0.addLines(points); $0.closeSubpath() } }

    private func round(_ width: Double) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    fileprivate func drawOnClay(_ l: FriezeLayout, _ samples: Int, _ size: CGSize, in ctx: inout GraphicsContext) {
        for k in figures.indices {
            let fill: Color = current.map { k < $0 ? Theme.finishedRidge : k == $0 ? Theme.siren : Theme.ink } ?? Theme.ink
            let shape = closed(l.outline(k, samples: samples))
            ctx.fill(shape, with: .color(fill))
            // Incised: the clay shows through between two figures.
            ctx.stroke(shape, with: .color(Theme.background), style: round(style.incision))
        }
        if let current, figures.indices.contains(current) {
            ctx.stroke(closed(l.outline(current, samples: samples)), with: .color(Theme.ink), style: round(1.3))
        }
        if let range {
            for k in figures.indices where current.map({ k >= $0 }) ?? true {
                strokeOutside(k, range, l, samples, width: max(1.5, style.incision * 2.5), in: &ctx)
            }
        }
        ctx.stroke(Path { $0.move(to: CGPoint(x: l.minX, y: l.ground)); $0.addLine(to: CGPoint(x: l.minX + l.width, y: l.ground)) },
                   with: .color(Theme.ink), style: round(style.groundLine))
        guard style.borders else { return }
        ctx.stroke(Self.greekKey(from: l.minX, to: l.minX + l.width, y: style.pad, hooksDown: false), with: .color(Theme.ink), lineWidth: 1)
        ctx.stroke(Self.greekKey(from: l.minX, to: l.minX + l.width, y: Double(size.height) - style.pad - FriezeStyle.band, hooksDown: true),
                   with: .color(Theme.ink), lineWidth: 1)
    }

    fileprivate func drawOnGlaze(_ l: FriezeLayout, _ samples: Int, in ctx: inout GraphicsContext) {
        for k in figures.indices {
            ctx.fill(closed(l.outline(k, samples: samples)), with: .color(Theme.gold.opacity(0.14)))
            ctx.stroke(Path { $0.addLines(l.line(k, samples: samples)) }, with: .color(Theme.gold), style: round(3))
            if let range { strokeOutside(k, range, l, samples, width: 3, in: &ctx) }
        }
        if let highlight, let current, figures.indices.contains(current) {
            ctx.stroke(Path { $0.addLines(l.line(current, from: highlight.lowerBound, to: highlight.upperBound, samples: samples)) },
                       with: .color(Theme.siren), style: round(4.5))
        }
    }

    /// Figure k's out-of-range stretches, in red along its top edge.
    fileprivate func strokeOutside(_ k: Int, _ range: ClosedRange<Int>, _ l: FriezeLayout, _ samples: Int,
                                   width: Double, in ctx: inout GraphicsContext) {
        for s in figures[k].outside(range) {
            ctx.stroke(Path { $0.addLines(l.line(k, from: s.lowerBound, to: s.upperBound, samples: samples)) },
                       with: .color(Theme.outOfRange), style: round(width))
        }
    }

    /// The Greek key of `MeanderBand`, in whole keys centred between two
    /// edges. With `hooksDown` it is turned over, for the band under the figures.
    static func greekKey(from x0: Double, to x1: Double, y: Double, hooksDown: Bool) -> Path {
        let n = max(0, Int((x1 - x0) / 12))
        let start = x0 + ((x1 - x0) - Double(n) * 12) / 2
        func at(_ x: Double, _ v: Double) -> CGPoint { CGPoint(x: x, y: y + (hooksDown ? FriezeStyle.band - v : v)) }
        var p = Path()
        for i in 0..<n {
            let x = start + Double(i) * 12
            p.move(to: at(x, 6.5))
            for (dx, v) in [(9.0, 6.5), (9, 0.5), (3, 0.5), (3, 4), (6, 4), (6, 3)] { p.addLine(to: at(x + dx, v)) }
            p.move(to: at(x + 9, 6.5))
            p.addLine(to: at(x + 12, 6.5))
        }
        return p
    }
}

/// The siren who walks the frieze: the archaic half-bird woman of
/// black-figure vases, standing on the figure being sung and facing the way
/// the frieze runs. On the clay she is a black figure incised in clay; on
/// the glaze she is added white. Drawn from a 120 by 100 figure whose feet rest at (78, 91),
/// about 19 points tall.
enum Siren {
    static let scale: CGFloat = 0.22

    static func draw(in ctx: inout GraphicsContext, at p: CGPoint, singing: Bool, onGlaze: Bool = false) {
        var outer = ctx
        outer.translateBy(x: p.x, y: p.y - 1.3)
        var g = outer
        g.scaleBy(x: scale, y: scale)
        g.translateBy(x: -78, y: -91)
        let white = GraphicsContext.Shading.color(onGlaze ? Theme.siren : Theme.ink)
        for part in [tail, body, hair, head] { g.fill(part, with: white) }
        g.stroke(legs, with: white, style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))
        g.stroke(feet, with: white, style: StrokeStyle(lineWidth: 3.8, lineCap: .round))
        // Incised in the ground's colour: wing bands, breast, the fillet in her hair.
        g.stroke(incise, with: .color(onGlaze ? Theme.ridge : Theme.background), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        // Song: two arcs at her mouth, the far one only every other beat.
        let song = GraphicsContext.Shading.color(onGlaze ? Theme.lightGold : Theme.ink)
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

/// An exercise's frieze, one figure per key, for the player and the exercise
/// screen. While the player plays this step, the current key is added white
/// and the siren walks it; Reduce Motion moves her note to note.
struct ExerciseFrieze: View {
    @Environment(Player.self) private var player
    @Environment(LibraryStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pattern: Pattern
    var category: String?
    var style: FriezeStyle = .player
    /// Follow the player: only when it is playing this pattern.
    var live = false

    var body: some View {
        let frieze = Frieze.exercise(pattern, category: category)
        if live {
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : nil, paused: !player.isPlaying)) { tl in
                let pos = player.position(at: player.playhead())
                let head = pos.map { Playhead(figure: $0.keyIndex, beat: snapped($0.beatInKey, frieze.figures, $0.keyIndex)) }
                FriezeCanvas(figures: frieze.figures, style: style, current: pos?.keyIndex ?? 0, playhead: head,
                             showSiren: true, bobbing: player.isPlaying && !reduceMotion,
                             time: tl.date.timeIntervalSinceReferenceDate, range: range)
                    .accessibilityElement()
                    .accessibilityLabel(label(pos, keys: frieze.keys))
            }
        } else {
            FriezeCanvas(figures: frieze.figures, style: style, current: nil, range: range)
                .accessibilityElement()
                .accessibilityLabel(summary(frieze.keys))
        }
    }

    private var range: ClosedRange<Int> {
        store.settings.vocalLow...max(store.settings.vocalLow, store.settings.vocalHigh)
    }

    /// With Reduce Motion the siren jumps from note to note instead of gliding.
    private func snapped(_ beat: Double, _ figures: [FriezeFigure], _ k: Int) -> Double {
        guard reduceMotion, figures.indices.contains(k) else { return beat }
        let segs = figures[k].contour.segments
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
struct FriezeThumbnail: View {
    var figures: [FriezeFigure]
    var key: String
    var size = CGSize(width: 64, height: 48)
    var style: FriezeStyle = .thumbnail
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let img = image() {
                Image(uiImage: img).resizable()
            } else {
                Theme.background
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
        let r = ImageRenderer(content: FriezeCanvas(figures: figures, style: style, current: nil)
            .frame(width: size.width, height: size.height)
            .background(Theme.background))
        r.scale = scale
        guard let img = r.uiImage else { return nil }
        Self.cache.setObject(img, forKey: k)
        return img
    }

    private static let cache = NSCache<NSString, UIImage>()
}

extension FriezeThumbnail {
    /// An exercise: up to eight of its keys.
    init(exercise e: Exercise, size: CGSize = CGSize(width: 64, height: 48), style: FriezeStyle = .thumbnail) {
        let figures = Frieze.exercise(e.pattern, category: e.category, max: Frieze.thumbnailFigures).figures
        self.init(figures: figures, key: "e:\(e.category):\(e.pattern.hashValue)", size: size, style: style)
    }

    /// A routine: one figure per step.
    init(routine r: Routine, store: LibraryStore, size: CGSize = CGSize(width: 64, height: 48), style: FriezeStyle = .thumbnail) {
        let steps = r.steps.compactMap { s in store.exercise(s.exerciseID).map { (pattern: $0.pattern.withOverrides(s), category: Optional($0.category)) } }
        let figures = Frieze.sampleRoutine(steps)
        var h = Hasher()
        for s in steps { h.combine(s.pattern); h.combine(s.category) }
        self.init(figures: figures, key: "r:\(h.finalize())", size: size, style: style)
    }
}

extension Frieze {
    /// A routine's figures, at most a dozen so a long routine still reads.
    static func sampleRoutine(_ steps: [(pattern: Pattern, category: String?)]) -> [FriezeFigure] {
        let idx = sample(steps.count, max: 12)
        return routine(idx.map { steps[$0] })
    }
}
