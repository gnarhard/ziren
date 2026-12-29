import CoreGraphics
import Foundation

// The finish of a routine: a jar thrown on a potter's wheel and painted with
// the routine just sung. This file is the timing and the shape, worked out
// from the seconds since it began; VaseCanvas draws it.

/// What has happened by a moment `t`.
///
/// A place on the jar is an angle round it, `offset`, in radians from the
/// frieze's first figure. The brush stays where it is and the jar turns under
/// it, so what is painted is everything that has passed the brush.
nonisolated struct VaseShow: Equatable, Sendable {
    /// Figures round the jar.
    var figures: Int
    var t: Double

    /// The three times round: glaze, then the figures, then their red.
    enum Coat: Int { case glaze, figures, red }

    static let paintFrom = 1.35
    /// The wheel turns evenly until here, then slows to a stop.
    static let slowFrom = 3.8
    static let stop = 5.6
    static let end = 6.3
    /// Where the brush touches the jar, in radians right of the middle.
    static let brush = 0.87

    /// The fewest and most figures that go round.
    static let few = 6, many = 12

    /// A routine's figures to go round the jar: a short routine repeats, a
    /// long one is thinned out. `once` is how many before it repeats.
    static func around(_ figures: [FriezeFigure]) -> [FriezeFigure] {
        guard !figures.isEmpty else { return around([FriezeFigure(contour: Contour(peaks: []))]) }
        let some = Frieze.sample(figures.count, max: many).map { figures[$0] }
        let times = Int((Double(few) / Double(some.count)).rounded(.up))
        return (0..<times).flatMap { _ in some }
    }

    /// The angle one figure takes up.
    var figureAngle: Double { 2 * .pi / Double(max(figures, 1)) }

    /// How far the wheel still turns once the last figure is painted, which
    /// brings that figure to the middle.
    private var settle: Double { Self.brush - figureAngle / 2 }

    private var slowing: Double { Self.stop - Self.slowFrom }

    /// Radians a second, before it slows: three times round and the settling.
    private var speed: Double { (3 * 2 * .pi + settle) / (Self.slowFrom - Self.paintFrom + slowing / 2) }

    /// When the brush has gone round for the last time.
    var paintedBy: Double { Self.stop - (2 * settle * slowing / speed).squareRoot() }

    /// How far the jar has turned since the brush first touched it.
    var turned: Double {
        let left = max(0, Self.stop - max(t, Self.slowFrom))
        let eased = speed * (slowing - left * left / slowing) / 2
        return speed * (min(t, Self.slowFrom) - Self.paintFrom) + eased
    }

    /// Everything up to this offset has had this coat.
    func painted(_ coat: Coat) -> Double { max(0, turned - Double(coat.rawValue) * 2 * .pi) }

    /// The coat going on now, or nil when the brush is away.
    var painting: Coat? {
        guard t >= Self.paintFrom, t < paintedBy else { return nil }
        return Coat(rawValue: Int(turned / (2 * .pi)))
    }

    /// How near the brush is, from 0 (out of sight) to 1 (on the jar).
    var brushIn: Double {
        min(Self.ease((t - Self.paintFrom + 0.3) / 0.3), 1 - Self.ease((t - paintedBy) / 0.35))
    }

    /// Where a place on the jar is seen, in radians right of the middle.
    func view(_ offset: Double) -> Double { Self.brush + offset - turned }

    /// The offset that ends up in the middle: the last figure's.
    var front: Double { 2 * .pi - figureAngle / 2 }

    /// 0 is a lump of clay, 1 the thrown jar. It springs a little past.
    var thrown: Double {
        let s = t - 0.3
        return s <= 0 ? 0 : 1 - exp(-3.8 * s) * (cos(4.4 * s) + 0.5 * sin(4.4 * s))
    }

    /// The handles grow out once the jar stands.
    var handles: Double { Self.ease((t - 1.1) / 0.3) }

    /// How far off the wheel the jar has hopped, from 0 to 1.
    var hop: Double {
        let s = (t - (Self.stop - 0.1)) / 0.42
        return s > 0 && s < 1 ? 4 * s * (1 - s) : 0
    }

    /// How much the jar squashes as it lands, dying away.
    var squash: Double {
        let s = t - (Self.stop + 0.32)
        return s > 0 ? exp(-9 * s) * sin(20 * s) : 0
    }

    /// The olive branches, from nothing to full grown.
    var branches: Double { min(max((t - 5.1) / 1.1, 0), 1) }

    static func ease(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

/// The jar's outline: how wide it is at each height. Heights run from 0 at
/// the foot to 1 at the lip, and widths are in the same units.
nonisolated struct VaseShape: Equatable, Sendable {
    /// From VaseShow: 0 a lump, 1 a jar.
    var thrown: Double

    /// How far above the jar we stand, as the slope of the view.
    static let tilt = 0.17

    /// A lump is squat; the jar rises to its full height.
    var height: Double { 0.34 + 0.66 * thrown }

    func radius(_ u: Double) -> Double {
        let u = min(max(u, 0), 1), p = min(max(thrown, 0), 1.1)
        // A ball of clay, a little flat where it sits.
        let off = u > 0.4 ? (u - 0.4) / 0.6 : (0.4 - u) / 0.4 * 0.7
        let lump = 0.02 + 0.21 * (1 - off * off).squareRoot()
        return max(0.02, lump + (Self.jar(u) - lump) * p)
    }

    /// The last angle, left or right of the middle, that can be seen at this
    /// height. Looking down a little, it is past the side where the jar
    /// narrows upward, and short of it where the jar widens.
    func edge(_ u: Double) -> Double {
        let d = 0.004
        let a = max(0, u - d), b = min(1, u + d)
        let slope = (radius(b) - radius(a)) / ((b - a) * height)
        return acos(min(max(slope * Self.tilt, -0.9), 0.9))
    }

    /// Foot, stem, belly, shoulder, neck and lip.
    private static let points: [(u: Double, r: Double)] = [
        (0, 0.165), (0.03, 0.17), (0.05, 0.125), (0.075, 0.1), (0.2, 0.215), (0.38, 0.325), (0.54, 0.36),
        (0.66, 0.335), (0.74, 0.262), (0.79, 0.182), (0.84, 0.137), (0.93, 0.13), (0.955, 0.15), (0.97, 0.185), (1, 0.19),
    ]

    /// The body is averaged over its neighbours too, so its curve has no
    /// kinks where the points are. The foot and the lip keep their edges.
    private static let table: [Double] = {
        var t = (0...400).map { smooth(Double($0) / 400) }
        for _ in 0..<3 {
            let was = t
            for i in 44...360 { t[i] = was[(i - 9)...(i + 9)].reduce(0, +) / 19 }
        }
        return t
    }()

    private static func jar(_ u: Double) -> Double {
        let x = min(max(u, 0), 1) * 400
        let i = min(Int(x), 399)
        return table[i] + (table[i + 1] - table[i]) * (x - Double(i))
    }

    /// A curve through the points that never bulges past them (monotone cubic).
    private static func smooth(_ u: Double) -> Double {
        let p = points
        let k = min(p.lastIndex { $0.u <= u } ?? 0, p.count - 2)
        func chord(_ i: Int) -> Double { (p[i + 1].r - p[i].r) / (p[i + 1].u - p[i].u) }
        func slope(_ i: Int) -> Double {
            guard i > 0, i < p.count - 1 else { return chord(min(i, p.count - 2)) }
            let a = chord(i - 1), b = chord(i)
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        let h = p[k + 1].u - p[k].u, x = (u - p[k].u) / h
        let x2 = x * x, x3 = x2 * x
        return (2 * x3 - 3 * x2 + 1) * p[k].r + (x3 - 2 * x2 + x) * h * slope(k)
            + (3 * x2 - 2 * x3) * p[k + 1].r + (x3 - x2) * h * slope(k + 1)
    }
}
