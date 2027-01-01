import SwiftUI

/// How a frieze is drawn: its padding, the room over the figures, and
/// whether Greek key bands run above and below it.
struct FriezeStyle {
    var pad: Double = 12
    /// Room kept clear above the tallest figure, for the playhead's dot.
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

    static let player = FriezeStyle(pad: 12, head: 8, plinth: 16, borders: true)
    static let overview = FriezeStyle(pad: 12, head: 8, plinth: 16, borders: true)
    /// A routine's steps, where nothing plays.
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
            let dot = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
            ctx.fill(dot, with: .color(style.onGlaze ? Theme.lightGold : Theme.ink))
            if !style.onGlaze { ctx.stroke(dot, with: .color(Theme.siren), lineWidth: 1.5) }
        }
    }
}

extension FriezeCanvas {
    private func closed(_ points: [CGPoint]) -> Path { Path { $0.addLines(points); $0.closeSubpath() } }

    private func round(_ width: Double) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    /// Figure k's shape on the ground: its contour, or only the low base
    /// when an emblem stands on it.
    private func figureShape(_ k: Int, _ l: FriezeLayout, _ samples: Int) -> Path {
        closed(figures[k].emblem == nil ? l.outline(k, samples: samples) : l.base(k))
    }

    /// Figure k's emblem, standing on its base or hanging in the room over
    /// it, as large as its slot and the room allow.
    private func drawEmblem(_ emblem: FriezeEmblem, _ k: Int, _ l: FriezeLayout, _ color: Color, in ctx: inout GraphicsContext) {
        let art = EmblemArt.of(emblem)
        let base = l.ground - l.plinth
        let room = base - l.ceiling
        // A hanging emblem touches nothing beside it, so it may take the whole slot.
        let s = min((art.floats ? 0.98 : 0.88) * l.figureWidth / art.width, 0.95 * room / art.height)
        guard s > 0 else { return }
        let w = art.width * s
        let h = art.height * s
        // A standing emblem overlaps its base a hair, so no clay shows between them.
        let top = art.floats ? min(base - room / 2 - h / 2, base - h - 2) : base + 0.4 - h
        let place = CGAffineTransform(translationX: l.x0(k) + (l.figureWidth - w) / 2, y: top).scaledBy(x: s, y: s)
        ctx.fill(art.fill.applying(place), with: .color(color))
        for line in art.lines {
            ctx.stroke(line.path.applying(place), with: .color(color), style: round(max(line.width * s, 0.75)))
        }
        ctx.fill(art.reserved.applying(place), with: .color(Theme.background))
        ctx.stroke(art.incised.applying(place), with: .color(Theme.background), style: round(max(0.7, style.incision)))
    }

    fileprivate func drawOnClay(_ l: FriezeLayout, _ samples: Int, _ size: CGSize, in ctx: inout GraphicsContext) {
        for k in figures.indices {
            let fill: Color = current.map { k < $0 ? Theme.finishedRidge : k == $0 ? Theme.siren : Theme.ink } ?? Theme.ink
            let figure = figureShape(k, l, samples)
            ctx.fill(figure, with: .color(fill))
            // Incised: the clay shows through between two figures.
            ctx.stroke(figure, with: .color(Theme.background), style: round(style.incision))
            if let emblem = figures[k].emblem { drawEmblem(emblem, k, l, fill, in: &ctx) }
        }
        if let current, figures.indices.contains(current) {
            ctx.stroke(figureShape(current, l, samples), with: .color(Theme.ink), style: round(1.3))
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

/// An exercise's frieze, one figure per key, for the player and the exercise
/// screen. While the player plays this step, the current key is added white
/// and a dot follows the sound; Reduce Motion moves it note to note.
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
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : nil, paused: !player.isPlaying)) { _ in
                let pos = player.position(at: player.playhead())
                let head = pos.map { Playhead(figure: $0.keyIndex, beat: snapped($0.beatInKey, frieze.figures, $0.keyIndex)) }
                FriezeCanvas(figures: frieze.figures, style: style, current: pos?.keyIndex ?? 0, playhead: head, range: range)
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

    /// With Reduce Motion the dot jumps from note to note instead of gliding.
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
        let figures = e.pattern.map { Frieze.exercise($0, category: e.category, max: Frieze.thumbnailFigures).figures } ?? []
        self.init(figures: figures, key: "e:\(e.category):\(e.pattern.hashValue)", size: size, style: style)
    }

    /// A routine: one figure per step.
    init(routine r: Routine, store: LibraryStore, size: CGSize = CGSize(width: 64, height: 48), style: FriezeStyle = .thumbnail) {
        let steps = r.steps.compactMap { s in store.exercise(s.exerciseID).flatMap { e in e.pattern.map { (pattern: $0.withOverrides(s), category: Optional(e.category)) } } }
        let figures = Frieze.sampleRoutine(steps)
        var h = Hasher()
        for s in steps { h.combine(s.pattern); h.combine(s.category) }
        self.init(figures: figures, key: "r:\(h.finalize())", size: size, style: style)
    }
}

extension FriezeFigure {
    /// A step on a routine's frieze: a pattern stands as its contour, and a
    /// step with no notes as an emblem.
    nonisolated init(step s: Step, exercise e: Exercise) {
        self.init(step: s, exercise: e, waveforms: [:])
        guard e.pattern == nil else { return }
        emblem = e.media.map { $0.isVideo ? .video : .audio } ?? .text
    }

    /// A step on the jar that ends a routine, where the brush needs a line to
    /// follow: a pattern stands as its contour, a video or recording as its
    /// waveform (by sha256), and a text step as a flat plinth.
    nonisolated init(step s: Step, exercise e: Exercise, waveforms: [String: [Float]]) {
        self.init(contour: e.pattern.map { Contour($0.withOverrides(s), category: e.category) }
            ?? Contour(peaks: e.media.flatMap { waveforms[$0.sha256] } ?? []))
    }
}

extension Frieze {
    /// A routine's figures, at most a dozen so a long routine still reads.
    static func sampleRoutine(_ steps: [(pattern: Pattern, category: String?)]) -> [FriezeFigure] {
        let idx = sample(steps.count, max: 12)
        return routine(idx.map { steps[$0] })
    }
}
