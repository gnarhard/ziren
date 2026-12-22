import SwiftUI

/// Pack colours: the earth and mineral pigments of a painted vase, muted to
/// sit with the clay and the black glaze, each light enough for an ink glyph
/// and far enough from the clay to be picked out on it.
enum PackColors {
    static let swatches: [(hex: String, name: String)] = [
        ("#D9788C", "Madder"), ("#C8643B", "Terracotta"), ("#B4553E", "Oxblood"), ("#9A9A55", "Olive"),
        ("#6E9C88", "Verdigris"), ("#6A93AB", "Aegean"), ("#9A7294", "Murex"), ("#E2CFB0", "Bone"),
    ]

    /// Colours packs used to offer, shown as the pigment that took the place
    /// of each, so older packs fit the theme without rewriting their records.
    /// The first two are yellows, which were lost against the clay.
    static let retired: [String: String] = [
        "#E6B93A": "#D9788C", "#D9A23F": "#D9788C", "#F08A3C": "#C8643B", "#E0457B": "#B4553E", "#4CB77A": "#9A9A55",
        "#2FB3B3": "#6E9C88", "#5B93F2": "#6A93AB", "#9B6CF0": "#9A7294", "#7894A5": "#6A93AB",
    ]

    /// How a pack's colour is drawn.
    static func color(_ hex: String?) -> Color? {
        Color(hexString: hex.map { retired[$0.uppercased()] ?? $0 })
    }
}

struct PacksView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(API.self) private var api
    /// Packs and routines (a routine is pushed by its id), so a NavigationPath:
    /// a typed path of packs dropped every routine link.
    @State private var path = NavigationPath()
    @State private var editing: PackDraft?
    @State private var undo: DeletedPack?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Packs").font(Theme.title(34)).accessibilityAddTraits(.isHeader)
                            Text(summary).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                        }
                        Spacer()
                        Button { editing = PackDraft(pack: nil) } label: {
                            AddButtonFace()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New pack")
                    }
                    .clayRow(top: 8, bottom: 7)
                    if store.livePacks.isEmpty {
                        VStack(spacing: 14) {
                            Text("Group your routines into packs, like a show, a tour, or a teacher's set. Share a pack and other singers see it in Discover.")
                                .font(Theme.body(15)).foregroundStyle(Theme.tertiary).multilineTextAlignment(.center)
                            Button("New pack") { editing = PackDraft(pack: nil) }.buttonStyle(GoldButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .card(radius: 18, padding: 20)
                        .clayRow(top: 7, bottom: 7)
                    }
                    // Buttons, not NavigationLinks: a list puts its own chevron on links.
                    ForEach(store.livePacks) { p in
                        Button { path.append(PacksRoute.pack(p.id)) } label: { PackRow(pack: p, routines: routines(in: p.id), by: by(p)) }
                            .buttonStyle(.plain)
                            .clayRow(top: 5, bottom: 5)
                            .deletable { undo = store.deletePack(p) }
                    }
                    let loose = looseRoutines
                    if !loose.isEmpty {
                        Button { path.append(PacksRoute.none) } label: { PackRow(pack: nil, routines: loose, by: nil) }
                            .buttonStyle(.plain)
                            .clayRow(top: 5, bottom: 5)
                    }
            }
            .clayList()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PacksRoute.self) { route in
                switch route {
                case .pack(let id): PackDetail(packID: id, edit: { editing = PackDraft(pack: store.packs[id]) }, open: { path.append($0) })
                case .none: PackDetail(packID: nil, edit: {}, open: { path.append($0) })
                }
            }
            .navigationDestination(for: String.self) { id in RoutineView(routineID: id) }
        }
        #if DEBUG
        // -ZirenEditPack <pack id>|new, for screenshots.
        .task { if let id = UserDefaults.standard.string(forKey: "ZirenEditPack") { editing = PackDraft(pack: store.packs[id]) } }
        #endif
        .sheet(item: $editing) { d in
            PackSheet(draft: d) { deleted in
                path = NavigationPath()
                undo = deleted
            }
            .noTabBarMargin()
            .presentationDetents([.medium, .large])
        }
        .overlay(alignment: .bottom) {
            if let u = undo {
                UndoToast(text: "Deleted “\(u.pack.name)”") { restore(u) } dismiss: { undo = nil }
                    .id(u.pack.id)
                    .padding(.bottom, 12)
            }
        }
        .animation(.default, value: undo?.pack.id)
    }

    private var summary: String {
        let n = store.livePacks.count
        return n == 1 ? "1 pack" : "\(n) packs"
    }

    private func by(_ p: Pack) -> String {
        SyncService.shared.owns(p) ? "by you" : "by \(p.ownerName ?? "another singer")"
    }

    private func routines(in id: String) -> [Routine] { store.routines.filter { $0.packID == id } }

    private var looseRoutines: [Routine] {
        store.routines.filter { r in r.packID == nil || store.packs[r.packID!]?.deletedAt != nil }
    }

    private func restore(_ u: DeletedPack) {
        var p = u.pack
        p.deletedAt = nil
        store.save(p)
        for id in u.routineIDs {
            guard var r = store.routine(id) else { continue }
            r.packID = p.id
            store.save(r)
        }
        SyncService.shared.soon()
        undo = nil
    }
}

enum PacksRoute: Hashable { case pack(String), none }

struct DeletedPack: Equatable {
    var pack: Pack
    var routineIDs: [String]
}

struct PackRow: View {
    @Environment(LibraryStore.self) private var store
    var pack: Pack?
    var routines: [Routine]
    var by: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: pack == nil ? "tray" : "folder.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.ink)
                .frame(width: 48, height: 48)
                .background(PackColors.color(pack?.color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(pack?.name ?? "No pack").font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(1)
                if let by { Text(by).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.tertiary) }
                Text(PackRow.meta(routines, store: store)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .card(radius: 16)
        .contentShape(Rectangle())
    }

    static func meta(_ rs: [Routine], store: LibraryStore) -> String {
        let n = rs.count == 1 ? "1 routine" : "\(rs.count) routines"
        let secs = rs.map { store.seconds($0) }.reduce(0, +)
        return secs > 0 ? "\(n) · \(Estimate.label(secs))" : n
    }
}

struct PackDetail: View {
    @Environment(LibraryStore.self) private var store
    @Environment(API.self) private var api
    @Environment(\.dismiss) private var dismiss
    var packID: String?
    var edit: () -> Void
    /// Opens a routine by its id.
    var open: (String) -> Void
    @State private var deleting: Routine?

    var body: some View {
        let pack = packID.flatMap { store.packs[$0] }
        let mine = pack.map { SyncService.shared.owns($0) } ?? true
        List {
                HStack(spacing: 14) {
                    Image(systemName: pack == nil ? "tray" : "folder.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 64, height: 64)
                        .background(PackColors.color(pack?.color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack?.name ?? "No pack").font(Theme.title(32)).lineLimit(2)
                        if let pack {
                            Text(([mine ? "by you" : "by \(pack.ownerName ?? "another singer")"]
                                  + (pack.shared ? ["shared"] : [])).joined(separator: " · "))
                                .font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary)
                        }
                        Text(PackRow.meta(routines, store: store)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                        if let pack {
                            // A pack changes when any of its routines does.
                            UpdatedLine(date: ([pack.updatedAt] + routines.map(\.updatedAt)).max() ?? pack.updatedAt)
                        }
                    }
                }
                .clayRow(top: 16, bottom: 9)
                Eyebrow(text: "Routines").clayRow(top: 9, bottom: 9)
                ForEach(routines) { r in
                    RoutineRow(routine: r, showPack: false).routineTile()
                        .askingToDelete(deleting?.id == r.id, "Delete \(r.name)?",
                                        cancel: { deleting = nil },
                                        delete: { store.delete(routine: r.id); SyncService.shared.soon(); deleting = nil })
                        .clayRow()
                        .deletable(enabled: mine) { deleting = r }
                }
                if routines.isEmpty {
                    Text("No routines yet.").font(Theme.body(14)).foregroundStyle(Theme.groundSecondary)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .clayRow()
                }
                Group {
                    if mine {
                        Button { addRoutine() } label: {
                            Label("New routine", systemImage: "plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(DashedButtonStyle())
                    } else if let pack {
                        Text("Saved from Discover. Only \(pack.ownerName ?? "its owner") can change it; their updates reach you when you sync.")
                            .font(Theme.body(13)).foregroundStyle(Theme.groundSecondary)
                    }
                }
                .clayRow(top: 14, bottom: 16)
        }
        .clayList()
        .navigationBarTitleDisplayMode(.inline)
        .figureBackButton()
        .toolbar {
            if pack != nil, mine {
                FigureToolbarItem(placement: .topBarTrailing) { Button("Edit", action: edit).buttonStyle(NavChipStyle()) }
            }
        }
        .onChange(of: pack?.deletedAt) { _, d in if d != nil { dismiss() } }
    }

    private var routines: [Routine] {
        guard let packID else {
            return store.routines.filter { r in r.packID == nil || store.packs[r.packID!]?.deletedAt != nil }
        }
        return store.routines.filter { $0.packID == packID }
    }

    private func addRoutine() {
        let r = Routine(name: "New warm-up", packID: packID, sort: store.routines.count)
        store.save(r)
        SyncService.shared.soon()
        open(r.id)
    }
}

struct PackDraft: Identifiable {
    var id = UUID()
    var pack: Pack?
}

/// Create, rename or recolour a pack; delete it after a confirm.
struct PackSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var draft: PackDraft
    var deleted: (DeletedPack) -> Void
    @State private var name = ""
    @State private var color = PackColors.swatches[0].hex
    @State private var shared = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill").foregroundStyle(Theme.ink)
                            .frame(width: 40, height: 40)
                            .background(PackColors.color(color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 10))
                        Text(trimmed.isEmpty ? "New pack" : trimmed).font(Theme.body(17, .bold)).lineLimit(1)
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(text: "Name")
                        TextField("Name this pack", text: $name, prompt: Text("Name this pack").foregroundStyle(Theme.secondary))
                            .font(Theme.body(17))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .foregroundStyle(Theme.text)
                            .tint(Theme.gold)
                            .background(Theme.control, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
                            .onChange(of: name) { _, v in if v.count > 40 { name = String(v.prefix(40)) } }
                            .submitLabel(.done)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Color")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 8), spacing: 10) {
                            ForEach(PackColors.swatches, id: \.hex) { s in
                                Button { color = s.hex } label: {
                                    Circle().fill(Color(hexString: s.hex)!)
                                        .frame(width: 34, height: 34)
                                        .overlay {
                                            if color == s.hex {
                                                Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.ink)
                                            }
                                        }
                                        .overlay(Circle().strokeBorder(color == s.hex ? Theme.ink : .clear, lineWidth: 2).padding(-4))
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(s.name)
                                .accessibilityAddTraits(color == s.hex ? .isSelected : [])
                            }
                        }
                    }
                    sharing
                    if draft.pack != nil {
                        ConfirmingDeleteButton(title: "Delete pack", question: "Delete “\(draft.pack?.name ?? "")”?",
                                               detail: confirmBody) { delete() }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(Theme.onGround)
            .background(Theme.background)
            .navigationTitle(draft.pack == nil ? "New pack" : "Edit pack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                FigureToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.buttonStyle(NavChipStyle()) }
                FigureToolbarItem(placement: .topBarTrailing) {
                    Button(draft.pack == nil ? "Create" : "Save") { save() }.disabled(trimmed.isEmpty).buttonStyle(NavChipStyle(prominent: true))
                }
            }
        }
        .onAppear {
            name = draft.pack?.name ?? ""
            color = draft.pack?.color.map { PackColors.retired[$0.uppercased()] ?? $0 } ?? PackColors.swatches[store.livePacks.count % PackColors.swatches.count].hex
            shared = draft.pack?.shared ?? false
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Sharing")
            Toggle(isOn: $shared) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share in Discover").font(Theme.body(16, .semibold)).foregroundStyle(Theme.text)
                    Text("Anyone can see its routines and exercises, and your name. No hateful or sexual content, and no spam.")
                        .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                }
            }
            .toggleStyle(FigureToggleStyle())
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .figure(radius: 14, incised: false)
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var inPack: [Routine] { draft.pack.map { p in store.routines.filter { $0.packID == p.id } } ?? [] }

    private var confirmBody: String {
        let n = inPack.count
        if n == 0 { return "It has no routines. You can undo this for a few seconds." }
        return "Its \(n == 1 ? "1 routine moves" : "\(n) routines move") to No pack, so nothing you sing is lost. You can undo this for a few seconds."
    }

    private func save() {
        var p = draft.pack ?? Pack(name: trimmed, color: color, sort: store.livePacks.count)
        p.name = trimmed
        p.color = color
        p.shared = shared
        store.save(p)
        SyncService.shared.soon()
        dismiss()
    }

    private func delete() {
        guard let p = draft.pack else { return }
        deleted(store.deletePack(p))
        dismiss()
    }
}

/// "Deleted “Rock gig”  Undo" for a few seconds.
struct UndoToast: View {
    var text: String
    var undo: () -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(Theme.body(14, .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            Button("Undo", action: undo)
                .font(Theme.body(14, .heavy))
                .foregroundStyle(Theme.lightGold)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .foregroundStyle(Theme.text)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.controlBorder))
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task {
            try? await Task.sleep(for: .seconds(5))
            dismiss()
        }
        .accessibilityElement(children: .contain)
    }
}

struct DashedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(15, .bold))
            .foregroundStyle(Theme.onGround)
            .frame(minHeight: 52)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.onGround, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct DestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(16, .bold))
            .foregroundStyle(Theme.coralText)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.coralBackground.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.coralBorder))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}
