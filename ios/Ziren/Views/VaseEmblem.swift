import SwiftUI

/// An emblem made ready to be painted round the jar. The jar is round, so a
/// flat drawing can't just be placed on it: every shape is broken into points
/// close together, which VaseCanvas bends round it one by one. And the brush
/// needs a line to follow, so it is given the emblem's top edge.
struct VaseEmblem {
    /// A closed shape, as the points round each of its loops.
    typealias Shape = [[CGPoint]]

    /// In the figure's colour. Each is filled by itself, so none cuts another.
    /// As offsets round the jar from the figure's start, and heights up the
    /// flat frieze.
    private(set) var solid: [Shape]
    /// Left in clay, inside the figure.
    private(set) var clay: [Shape]
    /// How high the brush is at even steps across the figure.
    private let line: [Double]
    private let slot: Double

    /// For the figures of `flat`, a frieze that goes round the jar: one unit
    /// across it is `across` points, and one unit up it is `up`. `incision` is
    /// how many points wide the incised lines are.
    init?(_ emblem: FriezeEmblem, on flat: FriezeLayout, across: Double, up: Double, incision: Double) {
        let art = EmblemArt.of(emblem)
        guard let place = art.place(in: flat, slot: 0, across: across, up: up) else { return nil }
        let scale = place.a * across
        // About two points apart, so that no corner shows as it bends.
        let step = 2 / scale
        func ready(_ p: Path) -> Shape { p.points(every: step).map { $0.map { $0.applying(place) } } }
        func stroked(_ p: Path, _ width: Double) -> Path { p.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)) }

        // Lines are made into shapes too, so they narrow towards the jar's side.
        solid = [ready(art.fill)] + art.lines.map { ready(stroked($0.path, max($0.width, 0.75 / scale))) }
        clay = [art.reserved, stroked(art.incised, incision / scale)].filter { !$0.isEmpty }.map(ready)

        slot = flat.figureWidth
        let base = flat.ground - flat.plinth
        let top = Self.topEdge(of: solid, width: slot, base: base)
        // A little smoothing, so the brush doesn't jump up a straight side.
        let reach = Self.steps / 20
        line = top.indices.map { i in
            let near = top[max(0, i - reach)...min(top.count - 1, i + reach)]
            return near.reduce(0, +) / Double(near.count)
        }
    }

    /// Where the brush is, `x` radians into the figure.
    func brush(at x: Double) -> Double {
        let at = min(max(x / slot, 0), 1) * Double(Self.steps), i = min(Int(at), Self.steps - 1)
        return line[i] + (line[i + 1] - line[i]) * (at - Double(i))
    }

    private static let steps = 80

    /// The highest point of the shapes at even steps across, or the base
    /// where there is nothing over it. Up is less.
    private static func topEdge(of shapes: [Shape], width: Double, base: Double) -> [Double] {
        var top = [Double](repeating: base, count: steps + 1)
        let gap = width / Double(steps)
        for loop in shapes.joined() {
            for (a, b) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
                let (l, r) = a.x < b.x ? (a, b) : (b, a)
                let first = max(0, Int((l.x / gap).rounded(.up))), last = min(steps, Int((r.x / gap).rounded(.down)))
                guard first <= last else { continue }
                for i in first...last {
                    let part = r.x > l.x ? (Double(i) * gap - l.x) / (r.x - l.x) : 0
                    top[i] = min(top[i], l.y + (r.y - l.y) * part)
                }
            }
        }
        return top
    }
}

extension Path {
    /// The path's loops as points no further apart than `step`.
    func points(every step: Double) -> [[CGPoint]] {
        var loops: [[CGPoint]] = []
        var now = CGPoint.zero, start = CGPoint.zero
        func far(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(b.x - a.x, b.y - a.y) }
        func add(_ length: Double, _ at: (Double) -> CGPoint) {
            let n = max(1, Int((length / step).rounded(.up)))
            for i in 1...n { loops[loops.count - 1].append(at(Double(i) / Double(n))) }
            now = loops[loops.count - 1].last!
        }
        func straight(to p: CGPoint) {
            let a = now
            guard a != p else { return }
            add(far(a, p)) { CGPoint(x: a.x + (p.x - a.x) * $0, y: a.y + (p.y - a.y) * $0) }
        }
        func curve(to p: CGPoint, _ c1: CGPoint, _ c2: CGPoint) {
            let a = now
            func mix(_ t: Double, _ k: KeyPath<CGPoint, CGFloat>) -> Double {
                let u = 1 - t
                return u * u * u * a[keyPath: k] + 3 * u * u * t * c1[keyPath: k] + 3 * u * t * t * c2[keyPath: k] + t * t * t * p[keyPath: k]
            }
            add(far(a, c1) + far(c1, c2) + far(c2, p)) { CGPoint(x: mix($0, \.x), y: mix($0, \.y)) }
        }
        forEach { e in
            switch e {
            case .move(let p):
                loops.append([p])
                now = p
                start = p
            case .line(let p): straight(to: p)
            case .quadCurve(let p, let c):
                let a = now
                curve(to: p, CGPoint(x: a.x + (c.x - a.x) * 2 / 3, y: a.y + (c.y - a.y) * 2 / 3),
                      CGPoint(x: p.x + (c.x - p.x) * 2 / 3, y: p.y + (c.y - p.y) * 2 / 3))
            case .curve(let p, let c1, let c2): curve(to: p, c1, c2)
            case .closeSubpath: straight(to: start)
            }
        }
        return loops.filter { $0.count > 2 }
    }
}
