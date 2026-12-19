import SwiftUI
import UIKit

/// The night-sea look: deep blue water, gold for what is live, coral for
/// what can't be undone. Pack colours are the singer's own data and stay as
/// they chose them.
enum Theme {
    // MARK: Colours

    static let background = Color(hex: 0x07141F)
    static let surface = Color(hex: 0x0D2030)
    static let ridge = Color(hex: 0x10273A)
    static let border = Color(hex: 0x1C3A52)
    /// Buttons and chips that sit on the background.
    static let control = Color(hex: 0x0F2536)
    static let controlBorder = Color(hex: 0x27506B)
    static let divider = Color(hex: 0x112A3E)
    static let tabBar = Color(hex: 0x05111B)
    static let tabBorder = Color(hex: 0x17324A)

    static let text = Color(hex: 0xEAF4F7)
    static let secondary = Color(hex: 0x93AFC0)
    /// Between text and secondary: descriptions, inactive labels.
    static let tertiary = Color(hex: 0xC2D6E0)

    static let gold = Color(hex: 0xE8C36A)
    static let lightGold = Color(hex: 0xF2D27C)
    static let ink = Color(hex: 0x1A1305)
    static let goldBorder = Color(hex: 0x5A4A22)

    static let finishedRidge = Color(hex: 0x6B5B33)
    static let upcomingRidge = Color(hex: 0x2A4A60)
    /// Ridges in a thumbnail, where nothing is playing.
    static let restingRidge = Color(hex: 0x4F7A95)

    static let coral = Color(hex: 0xF07C6A)
    static let coralBackground = Color(hex: 0x2A1418)
    static let coralBorder = Color(hex: 0x5A2A2E)

    // The piano strip.
    static let pianoBackground = Color(hex: 0x04101A)
    static let whiteKey = Color(hex: 0xDCE8EE)
    static let keyTint = Color(hex: 0xBFE3EC)
    static let blackKey = Color(hex: 0x0D2030)

    // The editor's key pad.
    static let padKey = Color(hex: 0x16344A)
    static let padBlackKey = Color(hex: 0x091A27)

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
        nav.titleTextAttributes = [.foregroundColor: UIColor(text), .font: uiFont("Manrope-Bold", 17, .headline)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(text), .font: uiFont("CormorantGaramond-Bold", 34, .largeTitle)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UITableView.appearance().backgroundColor = UIColor(background)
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

/// A card on the night sea: surface colour, thin border, rounded.
struct Card: ViewModifier {
    var radius: CGFloat = 16
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border))
    }
}

extension View {
    func card(radius: CGFloat = 16, padding: CGFloat = 12) -> some View { modifier(Card(radius: radius, padding: padding)) }
}

/// Gold capsule: the main action on a screen.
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
            .opacity(enabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

/// Dark rounded button with a thin border.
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

/// The small upper-case label over a group: "WARM UP NOW".
struct Eyebrow: View {
    var text: String
    var body: some View {
        Text(text.uppercased())
            .font(Theme.body(11, .bold, relativeTo: .caption))
            .tracking(0.7)
            .foregroundStyle(Theme.secondary)
    }
}

/// The Greek key band that edges the tab bar and screen headers.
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
