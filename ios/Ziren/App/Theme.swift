import SwiftUI
import UIKit

/// The black-figure look of an Attic vase: the clay is the ground, and
/// cards, keys and controls are glaze-black figures on it. Text on the clay
/// is ink; text on a figure is cream. Bright clay marks what is live, added
/// red what is done, coral what can't be undone. Pack colours are the
/// singer's own data and stay as they chose them.
enum Theme {
    // MARK: Colours

    /// The clay ground every screen sits on.
    static let background = Color(hex: 0xD9A060)
    /// Cards: glaze-black figures on the clay.
    static let surface = Color(hex: 0x1A1612)
    static let ridge = Color(hex: 0x1A1612)
    /// The incised line around and inside figures.
    static let border = Color(hex: 0x9A6A3E)
    /// Buttons and chips that sit on the clay.
    static let control = Color(hex: 0x1A1612)
    static let controlBorder = Color(hex: 0x9A6A3E)
    /// Controls inside a card: a lighter black so they read on the glaze.
    static let well = Color(hex: 0x2E251D)
    static let divider = Color(hex: 0x4A3828)
    static let tabBar = Color(hex: 0x1A1612)
    static let tabBorder = Color(hex: 0x4A3828)

    /// Text on a figure.
    static let text = Color(hex: 0xF4EAD8)
    static let secondary = Color(hex: 0xCDA57A)
    /// Between text and secondary: descriptions, inactive labels.
    static let tertiary = Color(hex: 0xE2CFB0)

    /// Text on the clay ground.
    static let onGround = Color(hex: 0x1A1612)
    static let groundSecondary = Color(hex: 0x4A2E14)

    /// Bright clay: what is live, and the main action.
    static let gold = Color(hex: 0xF2B56A)
    static let lightGold = Color(hex: 0xF6C27F)
    static let ink = Color(hex: 0x1A1612)
    static let goldBorder = Color(hex: 0x5A3A22)
    /// The quieter words on a chosen chip, which is cream with ink on it.
    static let inkSecondary = Color(hex: 0x5A4632)

    /// Added red: a figure of the frieze already sung.
    static let finishedRidge = Color(hex: 0xA34A36)
    /// Notes outside the singer's range, marked on the frieze.
    static let outOfRange = Color(hex: 0xE8503A)
    /// The incised brown, for a pack with no colour of its own.
    static let restingRidge = Color(hex: 0x9A6A3E)
    /// Added white: the key being sung.
    static let siren = Color(hex: 0xF4EAD8)

    static let coral = Color(hex: 0xF07C6A)
    /// The words on a destructive button, over `coralBackground`.
    static let coralText = Color(hex: 0xFF9A8B)
    /// The red that confirms a delete, and a row's swipe to delete.
    static let deleteRed = Color(hex: 0xD93A2B)
    static let coralBackground = Color(hex: 0x2A1418)
    static let coralBorder = Color(hex: 0x5A2A2E)
    /// A warning written on the clay, where coral would not read.
    static let coralOnGround = Color(hex: 0x6E1F14)

    // The piano strip.
    static let pianoBackground = Color(hex: 0x1A1612)
    static let whiteKey = Color(hex: 0xEBC48E)
    static let keyTint = Color(hex: 0xF0D7AE)
    static let blackKey = Color(hex: 0x1A1612)
    /// The key's root when it falls on a black key: dark clay, not a lit gold.
    static let blackKeyTint = Color(hex: 0x8A6440)

    // The editor's key pad: black naturals, dark clay sharps, so a sharp
    // never looks like a lit key.
    static let padKey = Color(hex: 0x1A1612)
    static let padBlackKey = Color(hex: 0xB98A55)

    // MARK: Fonts
    //
    // Cormorant Garamond for titles, Manrope for text, IBM Plex Mono for
    // numbers. Each scales with Dynamic Type from the text style it is
    // relative to.

    static func title(_ size: CGFloat = 34, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom("CormorantGaramond-Bold", size: size, relativeTo: style)
    }

    static func body(_ size: CGFloat = 15, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(manrope(weight), size: size, relativeTo: style)
    }

    static func mono(_ size: CGFloat = 13, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = switch weight {
        case .medium: "IBMPlexMono-Medium"
        case .semibold, .bold, .heavy, .black: "IBMPlexMono-SemiBold"
        default: "IBMPlexMono-Regular"
        }
        return .custom(name, size: size, relativeTo: style)
    }

    private static func manrope(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium: "Manrope-Medium"
        case .semibold: "Manrope-SemiBold"
        case .bold: "Manrope-Bold"
        case .heavy, .black: "Manrope-ExtraBold"
        default: "Manrope-Regular"
        }
    }

    /// UIKit fonts for the bars SwiftUI doesn't style itself.
    static func uiFont(_ name: String, _ size: CGFloat, _ style: UIFont.TextStyle) -> UIFont {
        let f = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: f)
    }

    /// Navigation and tab bars in the theme's colours and fonts.
    @MainActor static func applyAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(background)
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor(onGround), .font: uiFont("Manrope-Bold", 17, .headline)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(onGround), .font: uiFont("CormorantGaramond-Bold", 34, .largeTitle)]
        UINavigationBar.appearance().tintColor = UIColor(onGround)
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UITableView.appearance().backgroundColor = UIColor(background)
        // Pull to refresh spins in ink on the clay, not the system's grey.
        UIRefreshControl.appearance().tintColor = UIColor(onGround)

        // Sliders: a bright clay knob ringed in black on a dark well, not iOS's white.
        let knob = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { _ in
            let r = CGRect(x: 1.5, y: 1.5, width: 25, height: 25)
            UIColor(gold).setFill()
            UIColor(ink).setStroke()
            let p = UIBezierPath(ovalIn: r)
            p.lineWidth = 3
            p.fill()
            p.stroke()
        }
        UISlider.appearance().setThumbImage(knob, for: .normal)
        UISlider.appearance().minimumTrackTintColor = UIColor(gold)
        UISlider.appearance().maximumTrackTintColor = UIColor(well)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// A pack's colour, "#E0457B", or nil if it isn't one.
    init?(hexString s: String?) {
        guard var s, s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }
}

/// A black figure on the clay: glaze, cream text, and an incised line just
/// inside the edge.
struct Card: ViewModifier {
    var radius: CGFloat = 16
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .figure(radius: radius)
    }
}

/// The glaze and incised line of a card, for views that lay out their own padding.
struct Figure: ViewModifier {
    var radius: CGFloat = 16
    var incised = true
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Theme.text)
            .tint(Theme.gold)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                if incised {
                    RoundedRectangle(cornerRadius: max(0, radius - 4)).strokeBorder(Theme.border, lineWidth: 1).padding(4)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func card(radius: CGFloat = 16, padding: CGFloat = 12) -> some View { modifier(Card(radius: radius, padding: padding)) }
    func figure(radius: CGFloat = 16, incised: Bool = true) -> some View { modifier(Figure(radius: radius, incised: incised)) }

    /// A form or list whose rows are black figures on the clay. Give each
    /// section `.listRowBackground(Theme.surface)`, and its header and footer
    /// their own ground colours: they would otherwise take the rows' cream.
    func figureList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
            .foregroundStyle(Theme.text)
            .tint(Theme.gold)
    }
}

/// A row that opens another screen: label, value, and a chevron in the
/// figure's colours. Use it in place of a bare NavigationLink, whose
/// chevron is the system's grey.
struct FigureLink<Destination: View>: View {
    var label: String
    var value: String?
    var destination: () -> Destination
    init(_ label: String, value: String? = nil, @ViewBuilder destination: @escaping () -> Destination) {
        self.label = label
        self.value = value
        self.destination = destination
    }

    var body: some View {
        ZStack {
            NavigationLink(destination: destination) { EmptyView() }.opacity(0)
            HStack(spacing: 8) {
                Text(label).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if let value { Text(value).foregroundStyle(Theme.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A form section's footer, written on the clay.
struct GroundFooter: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary)
    }
}

/// Bright clay capsule ringed in black: the main action on a screen.
struct GoldButtonStyle: ButtonStyle {
    /// Nil is a capsule.
    var radius: CGFloat?
    var height: CGFloat = 48
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? height / 2)
        return configuration.label
            .font(Theme.body(16, .heavy, relativeTo: .headline))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .frame(minHeight: height)
            .background(Theme.gold.opacity(configuration.isPressed ? 0.8 : 1), in: shape)
            .overlay(shape.stroke(Theme.ink, lineWidth: 3))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

/// Black rounded button with an incised border.
struct QuietButtonStyle: ButtonStyle {
    var radius: CGFloat = 13
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(14, .bold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Theme.control.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border))
            .contentShape(RoundedRectangle(cornerRadius: radius))
    }
}

/// The small upper-case label over a group: "WARM UP NOW". Ink on the
/// clay; pass `onFigure` inside a card.
struct Eyebrow: View {
    var text: String
    var onFigure = false
    var body: some View {
        Text(text.uppercased())
            .font(Theme.body(onFigure ? 11 : 12, .bold, relativeTo: .caption))
            .tracking(0.7)
            .foregroundStyle(onFigure ? Theme.secondary : Theme.onGround)
    }
}

/// A plus in a bright clay circle ringed in black, for a screen's header.
struct AddButtonFace: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(Theme.ink)
            .frame(width: 44, height: 44)
            .background(Theme.gold, in: Circle())
            .overlay(Circle().stroke(Theme.ink, lineWidth: 3))
    }
}

/// The Greek key band that edges the tab bar.
/// The meander of MeanderBand bent into a ring: the key's base line runs
/// round the inside, its hooks point out.
struct MeanderRing: View {
    var color: Color = Theme.border
    /// Radius of the base line.
    var radius: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            // Whole units round the circle, each 12 points long at the base line.
            let n = max(6, Int((2 * .pi * radius / 12).rounded()))
            let unit = 2 * Double.pi / Double(n)
            // A point of the straight band (x along, y down, base line at 6.5) on the ring.
            func at(_ i: Int, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
                let a = -Double.pi / 2 + (Double(i) + Double(x) / 12) * unit
                let r = radius + (6.5 - y)
                return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
            }
            var p = Path()
            for i in 0..<n {
                let pts: [(CGFloat, CGFloat)] = [(0, 6.5), (9, 6.5), (9, 0.5), (3, 0.5), (3, 4), (6, 4), (6, 3)]
                p.move(to: at(i, pts[0].0, pts[0].1))
                for (a, b) in zip(pts, pts.dropFirst()) {
                    // Split the runs along the ring so they curve with it.
                    for k in 1...4 {
                        let t = CGFloat(k) / 4
                        p.addLine(to: at(i, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
                    }
                }
                p.move(to: at(i, 9, 6.5))
                for k in 1...3 { p.addLine(to: at(i, 9 + CGFloat(k), 6.5)) }
            }
            ctx.stroke(p, with: .color(color), lineWidth: 1)
        }
        .frame(width: (radius + 7) * 2, height: (radius + 7) * 2)
        .accessibilityHidden(true)
    }
}

/// The Greek key run round a rounded box as one unbroken band, bending
/// with the corners as on the rim of a vase. `inset` is from the box's
/// edge; `radius` is the corner of the band's outer line, and must be more
/// than `depth` so the inner line still turns.
struct MeanderFrame: View {
    var color: Color = Theme.border
    var inset: CGFloat = 5
    var radius: CGFloat = 14
    var lineWidth: CGFloat = 1

    /// Band depth; the hooks rise from the inner line toward the outer.
    static let depth: CGFloat = 7

    var body: some View {
        Canvas { ctx, size in
            let d = Self.depth
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            let r = min(radius, rect.width / 2, rect.height / 2)
            guard r > d, rect.width > 4 * d, rect.height > 4 * d else { return }
            let edge = RoundedEdge(rect: rect, radius: r)
            var p = Path()
            p.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .circular)
            p.addRoundedRect(in: rect.insetBy(dx: d, dy: d), cornerSize: CGSize(width: r - d, height: r - d), style: .circular)
            // Whole keys round the edge, each about 12 points along the outer line.
            let n = max(4, (edge.length / 12).rounded())
            let u = edge.length / n
            let hook: [(CGFloat, CGFloat)] = [(0.25, d), (0.25, d * 0.25), (0.75, d * 0.25), (0.75, d * 0.65), (0.5, d * 0.65)]
            for i in 0..<Int(n) {
                let x0 = CGFloat(i) * u
                p.move(to: edge.point(x0 + hook[0].0 * u, inward: hook[0].1))
                for (a, b) in zip(hook, hook.dropFirst()) {
                    // Split each run so it bends with a corner it crosses.
                    for k in 1...4 {
                        let t = CGFloat(k) / 4
                        p.addLine(to: edge.point(x0 + (a.0 + (b.0 - a.0) * t) * u, inward: a.1 + (b.1 - a.1) * t))
                    }
                }
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The edge of a rounded rectangle walked by distance, clockwise from the
/// start of the top side.
private struct RoundedEdge {
    var rect: CGRect
    var radius: CGFloat

    private var w: CGFloat { rect.width - 2 * radius }
    private var h: CGFloat { rect.height - 2 * radius }
    private var arc: CGFloat { .pi / 2 * radius }
    var length: CGFloat { 2 * (w + h) + 4 * arc }

    /// The point `s` along the edge, moved `inward` toward the middle.
    func point(_ s: CGFloat, inward: CGFloat) -> CGPoint {
        var s = s.truncatingRemainder(dividingBy: length)
        if s < 0 { s += length }
        let r = radius
        // Sides as start point and inward normal; corners as centre and start angle.
        let sides: [(CGPoint, CGVector, CGFloat)] = [
            (CGPoint(x: rect.minX + r, y: rect.minY), CGVector(dx: 1, dy: 0), w),
            (CGPoint(x: rect.maxX, y: rect.minY + r), CGVector(dx: 0, dy: 1), h),
            (CGPoint(x: rect.maxX - r, y: rect.maxY), CGVector(dx: -1, dy: 0), w),
            (CGPoint(x: rect.minX, y: rect.maxY - r), CGVector(dx: 0, dy: -1), h),
        ]
        let corners: [(CGPoint, CGFloat)] = [
            (CGPoint(x: rect.maxX - r, y: rect.minY + r), -.pi / 2),
            (CGPoint(x: rect.maxX - r, y: rect.maxY - r), 0),
            (CGPoint(x: rect.minX + r, y: rect.maxY - r), .pi / 2),
            (CGPoint(x: rect.minX + r, y: rect.minY + r), .pi),
        ]
        for i in 0..<4 {
            let (start, dir, len) = sides[i]
            if s <= len {
                // Inward is the direction of travel turned a quarter clockwise.
                return CGPoint(x: start.x + dir.dx * s - dir.dy * inward, y: start.y + dir.dy * s + dir.dx * inward)
            }
            s -= len
            if s <= arc || i == 3 {
                let (c, a0) = corners[i]
                let a = a0 + min(s, arc) / r
                let rr = r - inward
                return CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
            }
            s -= arc
        }
        return rect.origin
    }
}

struct MeanderBand: View {
    var color: Color = Theme.border
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x: CGFloat = 0
            while x < size.width {
                p.move(to: CGPoint(x: x, y: 6.5))
                p.addLine(to: CGPoint(x: x + 9, y: 6.5))
                p.addLine(to: CGPoint(x: x + 9, y: 0.5))
                p.addLine(to: CGPoint(x: x + 3, y: 0.5))
                p.addLine(to: CGPoint(x: x + 3, y: 4))
                p.addLine(to: CGPoint(x: x + 6, y: 4))
                p.addLine(to: CGPoint(x: x + 6, y: 3))
                p.move(to: CGPoint(x: x + 9, y: 6.5))
                p.addLine(to: CGPoint(x: x + 12, y: 6.5))
                x += 12
            }
            ctx.stroke(p, with: .color(color), lineWidth: 1)
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}
