import SwiftUI

// Rows on the clay are list rows, so a swipe deletes and a long press offers
// Delete, the same on every screen.

extension View {
    /// A list that looks like the clay page: no rows, no separators, no grey.
    func clayList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .environment(\.defaultMinListRowHeight, 0)
    }

    /// A row of a clay list: clear, unruled, inset like the page.
    func clayRow(top: CGFloat = 4, bottom: CGFloat = 4, horizontal: CGFloat = 16) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: horizontal, bottom: bottom, trailing: horizontal))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// Swipe left for a red Delete, or long-press for a menu with Delete.
    /// `menu: false` leaves long press free, such as for dragging to reorder.
    func deletable(_ title: String = "Delete", menu: Bool = true, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if enabled {
                Button(role: .destructive, action: action) { Label(title, systemImage: "trash") }
                    .tint(Theme.deleteRed)
            }
        }
        .contextMenu {
            if menu, enabled {
                Button(role: .destructive, action: action) { Label(title, systemImage: "trash") }
            }
        }
    }
}

extension View {
    /// Opens `value` when the list row is tapped, without the chevron a list
    /// adds to a visible NavigationLink. Only works inside a List.
    func hiddenLink<V: Hashable>(_ value: V) -> some View {
        background(NavigationLink(value: value) { EmptyView() }.opacity(0))
    }
}

extension Theme {
    static let deleteRed = Color(hex: 0xD93A2B)
}

extension LibraryStore {
    /// Deletes an exercise and takes it out of every routine that uses it.
    func deleteExercise(_ id: String) {
        delete(exercise: id)
        for var r in routines(using: id) {
            r.steps.removeAll { $0.exerciseID == id }
            save(r)
        }
        SyncService.shared.soon()
    }

    /// Deletes a pack. Its routines move to No pack, so nothing sung is lost.
    /// Returns what Undo needs.
    func deletePack(_ pack: Pack) -> DeletedPack {
        let moved = routines.filter { $0.packID == pack.id }
        for var r in moved {
            r.packID = nil
            save(r)
        }
        var p = pack
        p.deletedAt = Wire.now()
        save(p)
        SyncService.shared.soon()
        return DeletedPack(pack: pack, routineIDs: moved.map(\.id))
    }

    /// "Delete Scales? It will also come out of Quick, Full."
    func deleteExerciseMessage(_ e: Exercise) -> String {
        let users = routines(using: e.id).map(\.name)
        return users.isEmpty ? "Delete \(e.name)?" : "Delete \(e.name)? It will also come out of \(users.joined(separator: ", "))."
    }
}

extension View {
    /// Asks before deleting the routine in `item`, then deletes it.
    func confirmDeleting(routine item: Binding<Routine?>, store: LibraryStore) -> some View {
        confirmationDialog(item.wrappedValue.map { "Delete \($0.name)?" } ?? "",
                           isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: item.wrappedValue) { r in
            Button("Delete", role: .destructive) {
                store.delete(routine: r.id)
                SyncService.shared.soon()
            }
        }
    }

    /// Asks before deleting the exercise in `item`, then deletes it.
    func confirmDeleting(exercise item: Binding<Exercise?>, store: LibraryStore) -> some View {
        confirmationDialog(item.wrappedValue.map { store.deleteExerciseMessage($0) } ?? "",
                           isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: item.wrappedValue) { e in
            Button("Delete", role: .destructive) { store.deleteExercise(e.id) }
        }
    }
}
