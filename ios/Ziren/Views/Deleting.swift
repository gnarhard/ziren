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

    /// "It will also come out of Quick, Full.", or nil if no routine uses it.
    func deleteExerciseDetail(_ e: Exercise) -> String? {
        let users = routines(using: e.id).map(\.name)
        return users.isEmpty ? nil : "It will also come out of \(users.joined(separator: ", "))."
    }
}

// Deleting asks in place: the question opens where the button or row was,
// never in a dialog floating over the screen.

extension View {
    /// Covers a row with the delete question while `asking` is true, so it
    /// keeps the row's place and shape.
    func askingToDelete(_ asking: Bool, _ question: String, detail: String? = nil, confirm: String = "Delete",
                        radius: CGFloat = 14, cancel: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        overlay {
            if asking {
                DeleteQuestion(question: question, detail: detail, confirm: confirm, cancel: cancel, delete: delete)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius))
                    .overlay(RoundedRectangle(cornerRadius: max(0, radius - 4)).strokeBorder(Theme.coralBorder).padding(4).allowsHitTesting(false))
                    .contentShape(RoundedRectangle(cornerRadius: radius))
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.2), value: asking)
    }
}

/// The question, on a black figure: what goes, then Cancel and Delete.
struct DeleteQuestion: View {
    var question: String
    var detail: String?
    var confirm = "Delete"
    var cancel: () -> Void
    var delete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(question).font(Theme.body(15, .bold)).foregroundStyle(Theme.text).lineLimit(1)
                if let detail {
                    Text(detail).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Cancel", action: cancel).buttonStyle(QuietButtonStyle())
            Button(confirm, role: .destructive, action: delete).buttonStyle(DeleteChipStyle())
        }
        .accessibilityElement(children: .contain)
    }
}

/// The red button that confirms a delete.
struct DeleteChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(14, .heavy))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Theme.deleteRed.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.ink, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 13))
    }
}

/// A screen's big delete button. The first tap turns it into the question,
/// in the same place; only the second deletes.
struct ConfirmingDeleteButton: View {
    var title: String
    var question: String
    var detail: String?
    var confirm = "Delete"
    var action: () -> Void
    @State private var asking = false

    var body: some View {
        Group {
            if asking {
                DeleteQuestion(question: question, detail: detail, confirm: confirm,
                               cancel: { asking = false }, delete: action)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 52)
                    .background(Theme.coralBackground, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.coralBorder))
                    .transition(.opacity)
            } else {
                Button(title, role: .destructive) { asking = true }
                    .buttonStyle(DestructiveButtonStyle())
            }
        }
        .animation(.snappy(duration: 0.2), value: asking)
    }
}
