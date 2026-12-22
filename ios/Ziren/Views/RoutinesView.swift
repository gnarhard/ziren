import SwiftUI

/// The routines tab: one big "Warm up now", pack filters, then every routine.
struct RoutinesView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(SyncService.self) private var sync
    @State private var filter: PackFilter = .all
    @State private var path: [String] = []
    @State private var deleting: Routine?

    enum PackFilter: Hashable {
        case all, none, pack(String)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                header.clayRow(top: 8, bottom: 7)
                if let hero = store.defaultRoutine { HeroCard(routine: hero).clayRow(top: 7, bottom: 7) }
                filters.clayRow(top: 7, bottom: 7, horizontal: 0)
                ForEach(shown) { r in
                    RoutineRow(routine: r).routineTile()
                        .askingToDelete(deleting?.id == r.id, "Delete \(r.name)?",
                                        cancel: { deleting = nil },
                                        delete: { store.delete(routine: r.id); SyncService.shared.soon(); deleting = nil })
                        .clayRow()
                        .deletable { deleting = r }
                }
                if shown.isEmpty {
                    Text("No routines here yet.")
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.groundSecondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                        .clayRow()
                }
            }
            .clayList()
            .refreshable { await sync.sync() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in RoutineView(routineID: id) }
            #if DEBUG
            .task { if let id = UserDefaults.standard.string(forKey: "ZirenOpenRoutine"), path.isEmpty { path = [id] } }
            #endif
        }
    }

    private var header: some View {
        HStack {
            Text("Routines").font(Theme.title(34)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { addRoutine() } label: {
                AddButtonFace()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New routine")
        }
        .frame(minHeight: 48)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(.all, "All", count: store.routines.count, color: nil)
                ForEach(store.livePacks) { p in
                    chip(.pack(p.id), p.name, count: store.routines.filter { $0.packID == p.id }.count, color: PackColors.color(p.color) ?? Theme.secondary)
                }
                let loose = store.routines.filter(isLoose).count
                if loose > 0 { chip(.none, "No pack", count: loose, color: Theme.restingRidge) }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityLabel("Filter by pack")
    }

    private func chip(_ f: PackFilter, _ label: String, count: Int, color: Color?) -> some View {
        let on = filter == f
        return Button { filter = f } label: {
            HStack(spacing: 7) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(label).font(Theme.body(13, .bold, relativeTo: .footnote))
                Text("\(count)").font(Theme.body(13, .semibold, relativeTo: .footnote))
                    .foregroundStyle(on ? Theme.inkSecondary : Theme.secondary)
            }
            .foregroundStyle(on ? Theme.ink : Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(on ? Theme.text : Theme.control, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func isLoose(_ r: Routine) -> Bool {
        r.packID == nil || store.packs[r.packID!]?.deletedAt != nil
    }

    private var shown: [Routine] {
        switch filter {
        case .all: store.routines
        case .none: store.routines.filter(isLoose)
        case .pack(let id): store.routines.filter { $0.packID == id }
        }
    }

    private func addRoutine() {
        var packID: String?
        if case .pack(let id) = filter { packID = id }
        let r = Routine(name: "New warm-up", packID: packID, sort: store.routines.count)
        store.save(r)
        SyncService.shared.soon()
        path.append(r.id)
    }
}

/// "Warm up now": the routine the widget would start, with a big Play.
struct HeroCard: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize
    var routine: Routine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                FriezeThumbnail(routine: routine, store: store, size: CGSize(width: g.size.width, height: 84), style: .hero)
            }
            .frame(height: 84)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: "Warm up now", onFigure: true)
                    (Text(routine.name).font(Theme.body(18, .heavy, relativeTo: .title3))
                     + Text("  · \(meta)").font(Theme.body(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Theme.secondary))
                    if let d = routine.description {
                        Text(d).font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.tertiary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    Task { try? await player.start(routine) }
                } label: {
                    // Not a Label: in a list row it drops its title.
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Play")
                    }
                    .lineLimit(1).fixedSize()
                }
                .buttonStyle(GoldButtonStyle())
                .accessibilityLabel("Play \(routine.name)")
            }
        }
        .card(radius: 18)
    }

    private var meta: String { "\(Estimate.label(store.seconds(routine))) · \(routine.steps.count) exercises" }
}

struct RoutineRow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    var routine: Routine
    var showPack = true

    var body: some View {
        HStack(spacing: 12) {
                HStack(spacing: 12) {
                    FriezeThumbnail(routine: routine, store: store)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(routine.name).font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(1)
                            if routine.widgetPinned {
                                Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Theme.lightGold)
                                    .accessibilityLabel("In the widget")
                            }
                            if routine.origin == "claude" {
                                Text("Claude")
                                    .font(Theme.body(10, .heavy, relativeTo: .caption2))
                                    .foregroundStyle(Theme.lightGold)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.goldBorder))
                                    .accessibilityLabel("Made by Claude")
                            }
                        }
                        if let d = routine.description {
                            Text(d).font(Theme.body(13, relativeTo: .subheadline)).foregroundStyle(Theme.tertiary).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            if showPack {
                                Circle().fill(packColor).frame(width: 7, height: 7)
                            }
                            Text(meta).lineLimit(1)
                        }
                        .font(Theme.body(12, relativeTo: .caption))
                        .foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .hiddenLink(routine.id)
            Button {
                Task { try? await player.start(routine) }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.lightGold)
                    .frame(width: 44, height: 44)
                    .overlay(Circle().strokeBorder(Theme.controlBorder, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(routine.name)")
        }
        .frame(minHeight: 92)
    }

    private var pack: Pack? { routine.packID.flatMap { store.packs[$0] }.flatMap { $0.deletedAt == nil ? $0 : nil } }
    private var packColor: Color { PackColors.color(pack?.color) ?? Theme.restingRidge }

    private var meta: String {
        var parts = ["\(Estimate.label(store.seconds(routine)))", "\(routine.steps.count) exercises"]
        if showPack { parts.append(pack?.name ?? "No pack") }
        return parts.joined(separator: " · ")
    }
}

extension View {
    /// A routine row as a black tile on the clay.
    func routineTile() -> some View {
        padding(.leading, 10)
            .padding(.trailing, 12)
            .figure(radius: 14, incised: false)
    }
}
