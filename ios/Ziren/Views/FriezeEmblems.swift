import SwiftUI

// A step with no notes has no contour to draw, so on a routine's frieze it
// stands as an emblem on the low base: an eye for a video, a songbird for a
// recording, an inscribed stone for text. Each is a black figure with its
// details incised, so the clay shows through them.

/// One emblem, drawn in its own box `width` by `height`, y down. A standing
/// emblem's foot is the box's bottom edge.
struct EmblemArt {
    var width: Double
    var height: Double
    /// Hangs in the room over the base instead of standing on it.
    var floats = false
    /// Closed shapes painted in the figure's colour. Draw them all clockwise:
    /// two that run opposite ways leave a hole where they overlap.
    var fill = Path()
    /// Lines in the figure's colour, each with its width in the box's units.
    var lines: [(path: Path, width: Double)] = []
    /// Closed shapes left in clay inside the figure.
    var reserved = Path()
    /// Lines incised through the figure.
    var incised = Path()

    /// Where it goes in slot k of a frieze: standing on the base or hanging in
    /// the room over it, as large as the slot and the room allow. One unit
    /// across the layout is `across` points and one unit up it `up`: they
    /// differ on the jar, where across is an angle. Nil if there is no room.
    func place(in l: FriezeLayout, slot k: Int, across: Double = 1, up: Double = 1) -> CGAffineTransform? {
        let slot = l.figureWidth * across
        let base = (l.ground - l.plinth) * up
        let room = base - l.ceiling * up
        // A hanging emblem touches nothing beside it, so it may take the whole slot.
        let s = min((floats ? 0.98 : 0.88) * slot / width, 0.95 * room / height)
        guard s > 0 else { return nil }
        let h = height * s
        // A standing emblem overlaps its base a hair, so no clay shows between them.
        let top = floats ? min(base - room / 2 - h / 2, base - h - 2) : base + 0.4 - h
        return CGAffineTransform(translationX: l.x0(k) * across + (slot - width * s) / 2, y: top).scaledBy(x: s, y: s)
            .concatenating(CGAffineTransform(scaleX: 1 / across, y: 1 / up))
    }

    /// How wide to cut the incised lines when the emblem is drawn at `scale`:
    /// `width`, or thinner where that would eat the figure between them. Nil
    /// when it is so small that they would only blur.
    func incision(_ width: Double, scale: Double) -> Double? {
        let w = min(width, 4.5 * scale)
        return w < 0.35 ? nil : w
    }

    static func of(_ emblem: FriezeEmblem) -> EmblemArt {
        switch emblem {
        case .video: return video
        case .audio: return audio
        case .text: return text
        }
    }

    /// A video: the eye of an Attic eye-cup under its brow, hanging over the base.
    static let video: EmblemArt = {
        var a = EmblemArt(width: 100, height: 64, floats: true)
        a.fill.move(to: pt(3, 44))
        a.fill.addCurve(to: pt(72, 21), control1: pt(20, 22), control2: pt(50, 14))
        a.fill.addCurve(to: pt(97.5, 36), control1: pt(84, 25), control2: pt(92, 31))
        a.fill.addCurve(to: pt(49, 60), control1: pt(88, 50), control2: pt(70, 60))
        a.fill.addCurve(to: pt(3, 44), control1: pt(29, 60), control2: pt(13, 53))
        a.fill.closeSubpath()
        var line0 = Path()
        line0.move(to: pt(6, 26))
        line0.addCurve(to: pt(95, 19), control1: pt(26, 3), control2: pt(66, -1))
        a.lines.append((path: line0, width: 6.5))
        a.incised.addEllipse(in: CGRect(x: 35.5, y: 22.5, width: 31, height: 31))
        a.incised.addEllipse(in: CGRect(x: 44, y: 31, width: 14, height: 14))
        return a
    }()

    /// A recording: a songbird, standing on the base.
    static let audio: EmblemArt = {
        var a = EmblemArt(width: 84, height: 100)
        a.fill.move(to: pt(8, 70))
        a.fill.addCurve(to: pt(47, 45), control1: pt(16, 54), control2: pt(32, 45))
        a.fill.addCurve(to: pt(65, 64), control1: pt(60, 45), control2: pt(67, 53))
        a.fill.addCurve(to: pt(33, 85), control1: pt(63, 77), control2: pt(48, 85))
        a.fill.addCurve(to: pt(8, 70), control1: pt(22, 85), control2: pt(13, 80))
        a.fill.closeSubpath()
        a.fill.move(to: pt(20, 80))
        a.fill.addLine(to: pt(2, 90))
        a.fill.addLine(to: pt(6, 81))
        a.fill.addLine(to: pt(0, 80))
        a.fill.addLine(to: pt(14, 62))
        a.fill.closeSubpath()
        a.fill.move(to: pt(47, 52))
        a.fill.addCurve(to: pt(54, 28), control1: pt(49, 41), control2: pt(51, 34))
        a.fill.addLine(to: pt(65, 31))
        a.fill.addCurve(to: pt(65, 60), control1: pt(62, 40), control2: pt(63, 50))
        a.fill.closeSubpath()
        a.fill.addEllipse(in: CGRect(x: 49, y: 9.5, width: 21, height: 21))
        a.fill.move(to: pt(68.5, 17))
        a.fill.addLine(to: pt(73, 22.5))
        a.fill.addLine(to: pt(68.5, 24))
        a.fill.closeSubpath()
        a.fill.move(to: pt(57, 23))
        a.fill.addCurve(to: pt(47, 49), control1: pt(52, 28), control2: pt(50, 38))
        a.fill.addLine(to: pt(38, 47))
        a.fill.addCurve(to: pt(53, 10), control1: pt(44, 34), control2: pt(41, 14))
        a.fill.closeSubpath()
        var line0 = Path()
        line0.move(to: pt(34, 84))
        line0.addLine(to: pt(34, 97.5))
        line0.addLine(to: pt(41, 97.5))
        a.lines.append((path: line0, width: 2.6))
        var line1 = Path()
        line1.move(to: pt(45, 82))
        line1.addLine(to: pt(45, 97.5))
        line1.addLine(to: pt(52, 97.5))
        a.lines.append((path: line1, width: 2.6))
        a.reserved.addEllipse(in: CGRect(x: 60, y: 17.2, width: 3.6, height: 3.6))
        a.incised.move(to: pt(20, 68))
        a.incised.addCurve(to: pt(55, 59), control1: pt(28, 57), control2: pt(43, 54))
        a.incised.move(to: pt(24, 74))
        a.incised.addCurve(to: pt(52, 66), control1: pt(31, 66), control2: pt(42, 63))
        a.incised.move(to: pt(30, 79))
        a.incised.addCurve(to: pt(49, 72), control1: pt(35, 73), control2: pt(42, 71))
        a.incised.move(to: pt(52, 14))
        a.incised.addCurve(to: pt(63, 10.5), control1: pt(56, 15), control2: pt(60, 13))
        return a
    }()

    /// Text: an inscribed stone, with its lines of writing cut into it.
    static let text: EmblemArt = {
        var a = EmblemArt(width: 50, height: 100)
        a.fill.move(to: pt(9, 94))
        a.fill.addLine(to: pt(11.5, 31))
        a.fill.addLine(to: pt(38.5, 31))
        a.fill.addLine(to: pt(41, 94))
        a.fill.closeSubpath()
        a.fill.move(to: pt(5.5, 31))
        a.fill.addLine(to: pt(5.5, 26.5))
        a.fill.addLine(to: pt(44.5, 26.5))
        a.fill.addLine(to: pt(44.5, 31))
        a.fill.closeSubpath()
        a.fill.move(to: pt(7, 26.5))
        a.fill.addLine(to: pt(25, 10))
        a.fill.addLine(to: pt(43, 26.5))
        a.fill.closeSubpath()
        a.fill.move(to: pt(25, 1.5))
        a.fill.addCurve(to: pt(25, 13), control1: pt(29.5, 5), control2: pt(29.5, 10.5))
        a.fill.addCurve(to: pt(25, 1.5), control1: pt(20.5, 10.5), control2: pt(20.5, 5))
        a.fill.closeSubpath()
        a.fill.move(to: pt(4, 100))
        a.fill.addLine(to: pt(4, 94))
        a.fill.addLine(to: pt(46, 94))
        a.fill.addLine(to: pt(46, 100))
        a.fill.closeSubpath()
        a.incised.move(to: pt(16.5, 41))
        a.incised.addLine(to: pt(33.5, 41))
        a.incised.move(to: pt(16.5, 50))
        a.incised.addLine(to: pt(33.5, 50))
        a.incised.move(to: pt(16.5, 59))
        a.incised.addLine(to: pt(33.5, 59))
        a.incised.move(to: pt(16.5, 68))
        a.incised.addLine(to: pt(33.5, 68))
        a.incised.move(to: pt(16.5, 77))
        a.incised.addLine(to: pt(26, 77))
        return a
    }()
}

private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
