import SwiftUI

enum Tab: Hashable, CaseIterable {
    case packs, routines, discover, exercises, settings

    #if DEBUG
    /// -ZirenTab packs|routines|discover|exercises|settings, for screenshots.
    static var launch: Tab? {
        switch UserDefaults.standard.string(forKey: "ZirenTab") {
        case "packs": .packs
        case "discover": .discover
        case "exercises": .exercises
        case "settings": .settings
        case "routines": .routines
        default: nil
        }
    }
    #endif

    var title: String {
        switch self {
        case .packs: "Packs"
        case .routines: "Routines"
        case .discover: "Discover"
        case .exercises: "Exercises"
        case .settings: "Settings"
        }
    }

    /// The icon when the tab is on. Only some symbols have a filled form:
    /// "waveform.fill" doesn't exist, so the Exercises icon vanished.
    var selectedIcon: String { self == .packs ? "folder.fill" : icon }

    var icon: String {
        switch self {
        case .packs: "folder"
        case .routines: "list.bullet.rectangle"
        case .discover: "safari"
        case .exercises: "waveform"
        case .settings: "slider.horizontal.3"
        }
    }
}

/// Five tabs on the night sea, with the mini player riding above the bar.
struct RootView: View {
    @Environment(Player.self) private var player
    #if DEBUG
    @State private var tab: Tab = Tab.launch ?? .routines
    #else
    @State private var tab: Tab = .routines
    #endif
    @State private var showPlayer = false
    /// Height of the tab bar plus the mini player, measured.
    @State private var barHeight: CGFloat = 0

    var body: some View {
        TabView(selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { t in
                screen(t)
                    // The bar floats over the tabs, and a safe-area inset doesn't
                    // reach scroll views inside a tab's NavigationStack, so give
                    // every scroll view in the tab room to scroll clear of it,
                    // with a gap so the last row doesn't butt against it.
                    .contentMargins(.bottom, barHeight + 24, for: .scrollContent)
                    .toolbar(.hidden, for: .tabBar)
                    .tag(t)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if player.isActive {
                    MiniPlayer { showPlayer = true }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                TabBar(selection: $tab)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
        .background(Theme.background)
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .alert("Can't play", isPresented: .constant(player.errorMessage != nil)) {
            Button("OK") { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .onChange(of: player.routine?.id) { old, new in
            // Starting a routine from anywhere opens the player.
            if old == nil, new != nil, new != "preview" { showPlayer = true }
            // The routine ended or was stopped (by Siri, say): nothing to show.
            if new == nil { showPlayer = false }
        }
    }

    @ViewBuilder private func screen(_ t: Tab) -> some View {
        switch t {
        case .packs: PacksView()
        case .routines: RoutinesView()
        case .discover: DiscoverView()
        case .exercises: ExerciseListView()
        case .settings: SettingsView()
        }
    }
}

extension View {
    /// For a sheet shown from inside a tab: it covers the tab bar, so its
    /// scroll views don't need the room the tabs keep for the bar.
    func noTabBarMargin() -> some View { contentMargins(.bottom, 0, for: .scrollContent) }
}

struct TabBar: View {
    @Binding var selection: Tab

    var body: some View {
        VStack(spacing: 0) {
            MeanderBand().padding(.top, 2)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { selection = t } label: { item(t) }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(t.title)
                        .accessibilityAddTraits(selection == t ? [.isSelected, .isButton] : .isButton)
                        .accessibilityShowsLargeContentViewer { Label(t.title, systemImage: t.icon) }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 2)
        }
        .background(Theme.tabBar.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Theme.tabBorder).frame(height: 1) }
        // Like the system tab bar: labels stop growing, and a long press shows them large.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    @ViewBuilder private func item(_ t: Tab) -> some View {
        let on = selection == t
        VStack(spacing: 3) {
            if t == .discover {
                // The bar's meander runs round the Discover button.
                ZStack {
                    Circle().fill(Theme.tabBar).frame(width: 60, height: 60)
                    MeanderRing(radius: 22.5)
                    Image(systemName: t.icon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(on ? Theme.ink : Theme.lightGold)
                        .frame(width: 40, height: 40)
                        .background(on ? Theme.gold : Theme.control, in: Circle())
                        .overlay(Circle().strokeBorder(on ? Theme.gold : Theme.controlBorder, lineWidth: 1.5))
                }
                .frame(width: 60, height: 60)
                .offset(y: -24)
                .padding(.bottom, -24)
            } else {
                Image(systemName: on ? t.selectedIcon : t.icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 28)
            }
            Text(t.title).font(Theme.body(11, .bold, relativeTo: .caption2)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(on ? Theme.gold : Theme.secondary)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

struct DiscoverView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "safari")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.onGround)
                Text("Coming soon").font(Theme.title(34)).foregroundStyle(Theme.onGround)
                Text("Find packs other singers share, and save them to your library.")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.groundSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .background(Theme.background)
        }
    }
}

/// The playing routine, above the tab bar. Tap to open the player.
struct MiniPlayer: View {
    @Environment(Player.self) private var player
    var open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let item = player.current {
                RidgeThumbnail(exercise: item.exercise, size: CGSize(width: 44, height: 34))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.exercise.name ?? "Getting ready…")
                    .font(Theme.body(14, .bold, relativeTo: .subheadline)).lineLimit(1)
                Text(subtitle).font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.gold, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.nextKey() } label: {
                Image(systemName: "forward.fill").font(.system(size: 17)).foregroundStyle(Theme.text).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next key")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .figure(radius: 16, incised: false)
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.text, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityAction(named: "Open player", open)
    }

    private var subtitle: String {
        guard let r = player.routine else { return "" }
        return "\(r.name) · \(player.index + 1) of \(player.items.count)"
    }
}
