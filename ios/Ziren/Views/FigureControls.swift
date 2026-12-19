import SwiftUI
import UIKit

// System controls in the app's look. On iOS 26 and later the system draws
// bar buttons and menus in white glass, which fights the black figures on
// clay, so the app draws its own.

/// A drop-down: tap the label for a black-figure list of choices under it,
/// or over it when there is more room above. The system popover draws its
/// arrow in white and squeezes the list near the bottom of the screen, so
/// the list is drawn in a clear full-screen cover instead.
struct FigureMenu<Value: Hashable, Label: View>: View {
    @Binding var selection: Value
    var options: [(value: Value, name: String)]
    @ViewBuilder var label: () -> Label
    @State private var open = false
    @State private var anchor: CGRect = .zero

    var body: some View {
        Button { show(true) } label: { label() }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchor = $0 }
            .fullScreenCover(isPresented: $open) {
                DropDownList(anchor: anchor, options: options, selection: selection) { picked in
                    if let picked { selection = picked }
                    show(false)
                }
                .presentationBackground(.clear)
            }
    }

    /// The cover comes and goes without sliding; the list fades itself.
    private func show(_ on: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { open = on }
    }
}

private struct DropDownList<Value: Hashable>: View {
    var anchor: CGRect
    var options: [(value: Value, name: String)]
    var selection: Value
    /// The choice, or nil when the singer taps outside the list.
    var done: (Value?) -> Void
    @State private var shown = false

    private static var rowHeight: CGFloat { 49 }
    private static var width: CGFloat { 260 }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.frame(in: .global)
            let wanted = CGFloat(options.count) * Self.rowHeight + 8
            let below = safe.maxY - anchor.maxY - 12
            let above = anchor.minY - safe.minY - 12
            let down = below >= min(wanted, 380) || below >= above
            let height = min(wanted, 380, down ? below : above)
            let x = min(max(anchor.maxX - Self.width, safe.minX + 12), safe.maxX - 12 - Self.width)
            let y = down ? anchor.maxY + 6 : anchor.minY - 6 - height
            ZStack(alignment: .topLeading) {
                Color.black.opacity(shown ? 0.25 : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { done(nil) }
                    .accessibilityHidden(true)
                list
                    .frame(width: Self.width, height: height)
                    .figure(radius: 14, incised: false)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                    .offset(x: x - safe.minX, y: y - safe.minY)
                    .opacity(shown ? 1 : 0)
                    .scaleEffect(shown ? 1 : 0.96, anchor: down ? .top : .bottom)
            }
        }
        .onAppear { withAnimation(.snappy(duration: 0.18)) { shown = true } }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { done(nil) }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { i in
                        if i > 0 { Rectangle().fill(Theme.divider).frame(height: 1) }
                        row(options[i]).id(i)
                    }
                }
                .padding(.vertical, 4)
            }
            .noTabBarMargin()
            .scrollBounceBehavior(.basedOnSize)
            .onAppear {
                if let i = options.firstIndex(where: { $0.value == selection }) { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }

    private func row(_ o: (value: Value, name: String)) -> some View {
        let on = o.value == selection
        return Button { done(o.value) } label: {
            HStack(spacing: 10) {
                Text(o.name).font(Theme.body(16, on ? .bold : .regular)).foregroundStyle(on ? Theme.lightAccent : Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.lightAccent) }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A round black-figure button face for a navigation bar.
struct NavCircle: View {
    var systemImage: String
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.lightAccent)
            .frame(width: 44, height: 44)
            .background(Theme.control, in: Circle())
            .overlay(Circle().strokeBorder(Theme.controlBorder, lineWidth: 1.5))
    }
}

/// A word button for a navigation bar: Edit, Cancel, Save. Prominent is the
/// turquoise one that confirms.
struct NavChipStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(15, .heavy))
            .foregroundStyle(prominent ? Theme.ink : Theme.lightAccent)
            // A sheet's leading bar slot squeezes its item to a circle otherwise.
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(prominent ? Theme.accent : Theme.control, in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? Theme.ink : Theme.controlBorder, lineWidth: 1.5))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// A small secondary action on a figure: icon and words in a clay-edged capsule.
struct PillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PillLabelStyle())
            .font(Theme.body(14, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(Theme.well, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.controlBorder, lineWidth: 1))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.lightAccent)
            configuration.title
        }
    }
}

/// A toolbar item without the glass the system puts behind it on iOS 26.
struct FigureToolbarItem<Content: View>: ToolbarContent {
    var placement: ToolbarItemPlacement
    @ViewBuilder var content: () -> Content

    var body: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: placement, content: content).sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement, content: content)
        }
    }
}

extension View {
    /// A black-figure back button in place of the system one.
    func figureBackButton() -> some View { modifier(FigureBack()) }
}

private struct FigureBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(true)
            .toolbar {
                FigureToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { NavCircle(systemImage: "chevron.left") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Back")
                }
            }
    }
}

/// Hiding the system back button also turns off swiping from the edge to go
/// back. This turns it on again whenever there is a screen to go back to.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
