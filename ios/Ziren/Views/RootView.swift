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
                    // Screens laid out to fit without scrolling stop above it.
                    .environment(\.tabBarInset, barHeight)
                    .toolbar(.hidden, for: .tabBar)
                    .tag(t)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if let message = player.errorMessage {
                    // Shown over the bar in the figure's colours, not as a system alert.
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.coral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Can't play").font(Theme.body(14, .bold))
                            Text(message).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button("OK") { player.errorMessage = nil }.buttonStyle(QuietButtonStyle())
                    }
                    .card(radius: 16, padding: 12)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.coralBorder).padding(4).allowsHitTesting(false))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if player.isActive {
                    MiniPlayer { showPlayer = true }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                TabBar(selection: $tab)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
        .background(Theme.background)
        // Full screen, not a sheet: the player uses the whole width and height.
        .fullScreenCover(isPresented: $showPlayer) { PlayerView() }
        .onChange(of: player.routine?.id) { old, new in
            // Starting a routine from anywhere opens the player.
            if old == nil, new != nil, new != "preview", !Self.keepMini { showPlayer = true }
            // The routine ended or was stopped (by Siri, say): nothing to show.
            if new == nil { showPlayer = false }
        }
    }

    /// Debug: `-ZirenMiniPlayer YES` leaves an autoplayed routine in the mini player.
    private static var keepMini: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "ZirenMiniPlayer")
        #else
        false
        #endif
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

    /// Lays `content` out to fill the screen without scrolling, and falls
    /// back to a scroll view only when it can't fit, such as at the largest
    /// text sizes.
    func fitsWithoutScrolling() -> some View {
        ViewThatFits(in: .vertical) {
            self
            ScrollView { self }.scrollBounceBehavior(.basedOnSize)
        }
    }
}

extension EnvironmentValues {
    /// Height of the floating tab bar and mini player.
    @Entry var tabBarInset: CGFloat = 0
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
        // The top line is part of the background, so the Discover circle,
        // which rises above the bar, covers it instead of being cut by it.
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                Theme.tabBar.ignoresSafeArea(edges: .bottom)
                Rectangle().fill(Theme.tabBorder).frame(height: 1)
            }
        }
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
                        .foregroundStyle(on ? Theme.ink : Theme.lightAccent)
                        .frame(width: 40, height: 40)
                        .background(on ? Theme.accent : Theme.control, in: Circle())
                        .overlay(Circle().strokeBorder(on ? Theme.accent : Theme.controlBorder, lineWidth: 1.5))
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
        .foregroundStyle(on ? Theme.accent : Theme.secondary)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// Discover. The server doesn't list every shared pack yet, so for now it
/// shows the shared packs in your library: yours, and ones you saved.
struct DiscoverView: View {
    @Environment(LibraryStore.self) private var store

    private var live: [Pack] { store.livePacks.filter(\.shared) }

    /// Who made the pack, as Discover shows it to everyone.
    private func creator(_ p: Pack) -> String {
        guard SyncService.shared.owns(p) else { return "by \(p.ownerName ?? "another singer")" }
        return p.ownerName.map { "by \($0) (you)" } ?? "by you"
    }

    var body: some View {
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Discover").font(Theme.title(34)).foregroundStyle(Theme.onGround).accessibilityAddTraits(.isHeader)
                    Text(live.isEmpty ? "No shared packs yet" : "\(live.count) shared \(live.count == 1 ? "pack is" : "packs are") live")
                        .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                }
                .clayRow(top: 8, bottom: 8)
                if !live.isEmpty {
                    Eyebrow(text: "Live in Discover").clayRow(top: 8, bottom: 4)
                    ForEach(live) { p in
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill").font(.system(size: 20)).foregroundStyle(Theme.ink)
                                .frame(width: 48, height: 48)
                                .background(PackColors.color(p.color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(1)
                                Text(creator(p)).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.tertiary).lineLimit(1)
                                Text(PackRow.meta(store.routines.filter { $0.packID == p.id && $0.deletedAt == nil }, store: store))
                                    .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            LiveBadge(price: p.priceCents)
                        }
                        .card(radius: 16)
                        .clayRow()
                    }
                }
                VStack(spacing: 12) {
                    Image(systemName: "safari").font(.system(size: 36, weight: .light))
                    Text("More packs coming soon").font(Theme.title(26))
                    Text(live.isEmpty
                         ? "Turn on Share in Discover in a pack's settings to offer it here. Soon you'll find packs other singers share, too."
                         : "Soon you'll find packs other singers share here, and save them to your library.")
                        .font(Theme.body(14)).foregroundStyle(Theme.groundSecondary)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Theme.onGround)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 16)
                .clayRow(top: 16, bottom: 16)
            }
            .clayList()
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// "Live" on a shared pack, with what it asks.
private struct LiveBadge: View {
    var price: Int?
    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                Text("LIVE").font(Theme.body(11, .heavy, relativeTo: .caption)).tracking(0.7)
            }
            .foregroundStyle(Theme.accent)
            Text(Pack.priceLabel(price)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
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
                    .background(Theme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.nextKey() } label: {
                Image(systemName: "forward.fill").font(.system(size: 17)).foregroundStyle(Theme.text).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next key")
        }
        .padding(.leading, 10 + MeanderFrame.depth + 4)
        .padding(.trailing, 6 + MeanderFrame.depth + 4)
        .padding(.vertical, 4 + MeanderFrame.depth + 4)
        .figure(radius: 18, incised: false)
        // The tab bar's Greek key, in its colour, run round the rim and its corners.
        .overlay { MeanderFrame(color: Theme.border, inset: 4, radius: 14) }
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .padding(.horizontal, 10)
        // Enough to clear the top of the Discover circle, which rises over the bar.
        .padding(.bottom, 18)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityAction(named: "Open player", open)
    }

    private var subtitle: String {
        guard let r = player.routine else { return "" }
        return "\(r.name) · \(player.index + 1) of \(player.items.count)"
    }
}
