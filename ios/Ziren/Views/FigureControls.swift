import SwiftUI
import UIKit

// System controls in the app's look. On iOS 26 and later the system draws
// bar buttons and menus in white glass, which fights the black figures on
// clay, so the app draws its own.

/// A drop-down: tap the label for a black-figure list of choices under it.
struct FigureMenu<Value: Hashable, Label: View>: View {
    @Binding var selection: Value
    var options: [(value: Value, name: String)]
    @ViewBuilder var label: () -> Label
    @State private var open = false

    var body: some View {
        Button { open = true } label: { label() }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .top) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(options.indices, id: \.self) { i in
                                if i > 0 { Divider().overlay(Theme.divider) }
                                row(options[i]).id(i)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .noTabBarMargin()
                    .onAppear {
                        if let i = options.firstIndex(where: { $0.value == selection }) { proxy.scrollTo(i, anchor: .center) }
                    }
                }
                .frame(width: 260, height: min(380, CGFloat(options.count) * 49 + 8))
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Theme.surface)
            }
    }

    private func row(_ o: (value: Value, name: String)) -> some View {
        let on = o.value == selection
        return Button {
            selection = o.value
            open = false
        } label: {
            HStack(spacing: 10) {
                Text(o.name).font(Theme.body(16, on ? .bold : .regular)).foregroundStyle(on ? Theme.gold : Theme.text)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.gold) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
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
            .foregroundStyle(Theme.lightGold)
            .frame(width: 44, height: 44)
            .background(Theme.control, in: Circle())
            .overlay(Circle().strokeBorder(Theme.controlBorder, lineWidth: 1.5))
    }
}

/// A word button for a navigation bar: Edit, Cancel, Save. Prominent is the
/// gold one that confirms.
struct NavChipStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(15, .heavy))
            .foregroundStyle(prominent ? Theme.ink : Theme.lightGold)
            // A sheet's leading bar slot squeezes its item to a circle otherwise.
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(prominent ? Theme.gold : Theme.control, in: Capsule())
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
            configuration.icon.font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.lightGold)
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
