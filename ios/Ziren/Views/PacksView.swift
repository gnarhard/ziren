import SwiftUI

/// Pack colours the sheet offers. Packs keep whatever colour they have.
enum PackColors {
    static let swatches: [(hex: String, name: String)] = [
        ("#E0457B", "Pink"), ("#F08A3C", "Orange"), ("#E6B93A", "Gold"), ("#4CB77A", "Green"),
        ("#2FB3B3", "Teal"), ("#5B93F2", "Blue"), ("#9B6CF0", "Violet"), ("#7894A5", "Slate"),
    ]
}

struct PacksView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(API.self) private var api
    @State private var path: [PacksRoute] = []
    @State private var editing: PackDraft?
    @State private var undo: DeletedPack?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                    if store.livePacks.isEmpty {
                        VStack(spacing: 14) {
                            Text("Group your routines into packs, like a show, a tour or a teacher's set. Share a pack and other singers see it in Discover.")
                                .font(Theme.body(15)).foregroundStyle(Theme.tertiary).multilineTextAlignment(.center)
                            Button("New pack") { editing = PackDraft(pack: nil) }.buttonStyle(GoldButtonStyle())
                        }
                        .frame(maxWidth: .infinity)
                        .card(radius: 18, padding: 20)
                    }
                    VStack(spacing: 10) {
                        ForEach(store.livePacks) { p in
                            NavigationLink(value: PacksRoute.pack(p.id)) { PackRow(pack: p, routines: routines(in: p.id), by: by(p)) }
                                .buttonStyle(.plain)
                        }
                        let loose = looseRoutines
                        if !loose.isEmpty {
                            NavigationLink(value: PacksRoute.none) { PackRow(pack: nil, routines: loose, by: nil) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PacksRoute.self) { route in
                switch route {
                case .pack(let id): PackDetail(packID: id, edit: { editing = PackDraft(pack: store.packs[id]) })
                case .none: PackDetail(packID: nil, edit: {})
                }
            }
            .navigationDestination(for: String.self) { id in RoutineView(routineID: id) }
        }
        .sheet(item: $editing) { d in
            PackSheet(draft: d) { deleted in
                path.removeAll()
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
                .background(Color(hexString: pack?.color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 12))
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

    var body: some View {
        let pack = packID.flatMap { store.packs[$0] }
        let mine = pack.map { SyncService.shared.owns($0) } ?? true
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: pack == nil ? "tray" : "folder.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 64, height: 64)
                        .background(Color(hexString: pack?.color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack?.name ?? "No pack").font(Theme.title(32)).lineLimit(2)
                        if let pack {
                            Text(mine ? "by you" : "by \(pack.ownerName ?? "another singer")")
                                .font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary)
                        }
                        Text(PackRow.meta(routines, store: store)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                    }
                }
                Eyebrow(text: "Routines")
                VStack(spacing: 8) {
                    ForEach(routines) { r in
                        RoutineRow(routine: r, showPack: false).routineTile()
                    }
                    if routines.isEmpty {
                        Text("No routines yet.").font(Theme.body(14)).foregroundStyle(Theme.groundSecondary)
                            .frame(maxWidth: .infinity, minHeight: 64)
                    }
                }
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
            .padding(16)
        }
        .background(Theme.background)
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
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill").foregroundStyle(Theme.ink)
                            .frame(width: 40, height: 40)
                            .background(Color(hexString: color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: 10))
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
                    if draft.pack != nil {
                        Button("Delete pack", role: .destructive) { confirming = true }
                            .buttonStyle(DestructiveButtonStyle())
                    }
                }
                .padding(20)
            }
            .foregroundStyle(Theme.onGround)
            .background(Theme.background)
            .navigationTitle(draft.pack == nil ? "New pack" : "Edit pack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                FigureToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.buttonStyle(NavChipStyle()) }
                FigureToolbarItem(placement: .confirmationAction) {
                    Button(draft.pack == nil ? "Create" : "Save") { save() }.disabled(trimmed.isEmpty).buttonStyle(NavChipStyle(prominent: true))
                }
            }
            .confirmationDialog("Delete “\(draft.pack?.name ?? "")”?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { delete() }
            } message: {
                Text(confirmBody)
            }
        }
        .onAppear {
            name = draft.pack?.name ?? ""
            color = draft.pack?.color ?? PackColors.swatches[store.livePacks.count % PackColors.swatches.count].hex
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
        store.save(p)
        SyncService.shared.soon()
        dismiss()
    }

    private func delete() {
        guard var p = draft.pack else { return }
        let moved = inPack.map(\.id)
        for var r in inPack {
            r.packID = nil
            store.save(r)
        }
        let before = p
        p.deletedAt = Wire.now()
        store.save(p)
        SyncService.shared.soon()
        deleted(DeletedPack(pack: before, routineIDs: moved))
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
            .foregroundStyle(Color(hex: 0xFF9A8B))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.coralBackground.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.coralBorder))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}
