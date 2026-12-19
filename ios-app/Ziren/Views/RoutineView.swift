import SwiftUI

struct RoutineView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    var routineID: String
    @State private var adding = false
    @State private var confirmDelete = false

    static let kindNames = ["quick": "Quick", "giggable": "Giggable", "full": "Full", "custom": "Custom"]

    var body: some View {
        if let routine = store.routine(routineID) {
            content(routine)
        } else {
            ContentUnavailableView("Deleted", systemImage: "trash", description: Text("This warm-up was deleted."))
        }
    }

    @ViewBuilder
    private func content(_ routine: Routine) -> some View {
        List {
            Section {
                header(routine)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 12, trailing: 4))
                    .listRowBackground(Color.clear)
                Button {
                    Task { try? await player.start(routine) }
                } label: {
                    Label("Play · \(Estimate.label(store.seconds(routine)))", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .disabled(routine.steps.isEmpty)
            }
            if let first = routine.steps.first.flatMap({ store.exercise($0.exerciseID) }), first.category == "grit" {
                Section {
                    Label("This starts with grit. Warm up gently first: grit is easier on your voice after hums, trills and slides.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section("Exercises") {
                ForEach(Array(routine.steps.enumerated()), id: \.offset) { i, step in
                    StepRow(step: step, number: i + 1) { remove(at: i) }
                        // Deleting is the row's own button in edit mode, so the list
                        // adds no delete column and nothing slides sideways.
                        .deleteDisabled(true)
                        .swipeActions(edge: .trailing) {
                            Button("Remove", systemImage: "trash", role: .destructive) { remove(at: i) }
                        }
                }
                .onMove { from, to in
                    guard var r = store.routine(routineID) else { return }
                    r.steps.move(fromOffsets: from, toOffset: to)
                    save(r)
                }
                Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
            }
            Section {
                Button("Delete warm-up", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The name is edited in the header, so the bar stays empty.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(isPresented: $adding) {
            ExercisePicker { e in
                guard var r = store.routine(routineID) else { return }
                r.steps.append(Step(exerciseID: e.id))
                save(r)
            }
        }
        .confirmationDialog("Delete \(routine.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(routine: routine.id)
                SyncService.shared.soon()
                dismiss()
            }
        }
    }

    /// The name, editable in place, and one line of tappable details under it.
    private func header(_ routine: Routine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Warm-up name", text: binding(routine, \.name))
                .font(.largeTitle.bold())
                .submitLabel(.done)
                .accessibilityLabel("Name")
            WrapLayout(spacing: 8) {
                    Menu {
                        Picker("Kind", selection: binding(routine, \.kind)) {
                            ForEach(Wire.kinds, id: \.self) { Text(Self.kindNames[$0] ?? $0).tag($0) }
                        }
                    } label: {
                        Chip(icon: "timer", text: Self.kindNames[routine.kind] ?? routine.kind.capitalized, menu: true)
                    }
                    .accessibilityLabel("Kind, \(Self.kindNames[routine.kind] ?? routine.kind)")
                    Menu {
                        Picker("Project", selection: binding(routine, \.projectID)) {
                            Text("None").tag(String?.none)
                            ForEach(store.liveProjects) { p in Text(p.name).tag(Optional(p.id)) }
                        }
                    } label: {
                        Chip(icon: "folder", text: projectName(routine) ?? "No project", menu: true)
                    }
                    .accessibilityLabel("Project, \(projectName(routine) ?? "none")")
                    Button {
                        guard var r = store.routine(routineID) else { return }
                        r.widgetPinned.toggle()
                        save(r)
                    } label: {
                        Chip(icon: routine.widgetPinned ? "pin.fill" : "pin", text: "Widget", on: routine.widgetPinned)
                    }
                    .accessibilityLabel("Show in widget")
                    .accessibilityValue(routine.widgetPinned ? "On" : "Off")
                    if routine.origin == "claude" {
                        Chip(icon: "sparkles", text: "Claude").accessibilityLabel("Made by Claude")
                    }
            }
            .buttonStyle(.borderless)
        }
    }

    private func projectName(_ r: Routine) -> String? {
        r.projectID.flatMap { store.projects[$0] }.flatMap { $0.deletedAt == nil ? $0.name : nil }
    }

    private func remove(at i: Int) {
        guard var r = store.routine(routineID), r.steps.indices.contains(i) else { return }
        r.steps.remove(at: i)
        save(r)
    }

    private func save(_ r: Routine) {
        store.save(r)
        SyncService.shared.soon()
    }

    private func binding<T>(_ r: Routine, _ path: WritableKeyPath<Routine, T>) -> Binding<T> {
        Binding(get: { store.routine(r.id)?[keyPath: path] ?? r[keyPath: path] },
                set: { v in
                    guard var cur = store.routine(r.id) else { return }
                    cur[keyPath: path] = v
                    save(cur)
                })
    }
}

/// Lays its children out in rows, left to right, starting a new row when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .init(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.init(width: width, height: nil))
            if var last = rows.last, last.width + spacing + size.width <= width {
                last.items.append(i)
                last.width += spacing + size.width
                last.height = max(last.height, size.height)
                rows[rows.count - 1] = last
            } else {
                rows.append(([i], min(size.width, width), size.height))
            }
        }
        return rows
    }
}

/// A small capsule for one detail of a warm-up.
struct Chip: View {
    var icon: String
    var text: String
    var menu = false
    var on = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).imageScale(.small)
            Text(text).lineLimit(1)
            if menu { Image(systemName: "chevron.down").imageScale(.small).font(.caption2.weight(.semibold)) }
        }
        .font(.footnote)
        .foregroundStyle(on ? Color.ziren : Color.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(on ? Color.ziren.opacity(0.15) : Color(.tertiarySystemFill)))
    }
}

/// One exercise in a warm-up. The same layout in and out of edit mode: in
/// edit mode the number turns into a remove button in the same spot.
struct StepRow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.editMode) private var editMode
    var step: Step
    var number: Int
    var onRemove: () -> Void

    private var editing: Bool { editMode?.wrappedValue.isEditing == true }

    var body: some View {
        if let e = store.exercise(step.exerciseID) {
            // A link greys out and keeps its chevron in edit mode, so the row drops it while editing.
            if editing {
                row(e)
            } else {
                NavigationLink { ExerciseEditor(exercise: e) } label: { row(e) }
            }
        } else {
            Label("Missing exercise", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }

    private func row(_ e: Exercise) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Text("\(number)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    .opacity(editing ? 0 : 1)
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.white, .red)
                }
                .buttonStyle(.borderless)
                .opacity(editing ? 1 : 0)
                .disabled(!editing)
                .accessibilityHidden(!editing)
                .accessibilityLabel("Remove \(e.name)")
            }
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name)
                Text(detail(e)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            // Set by Claude or an older version; the app no longer changes it.
            if step.repeats > 1 {
                Text("×\(step.repeats)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func detail(_ e: Exercise) -> String {
        let p = e.pattern.withOverrides(step)
        let range = p.sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" } ?? ""
        return "\(range) · \(Estimate.label(Estimate.stepSeconds(step, e) ?? 0))"
    }
}

struct ExercisePicker: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var pick: (Exercise) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(Wire.categories, id: \.self) { cat in
                    let items = store.exercises.filter { $0.category == cat && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
                    if !items.isEmpty {
                        Section(Wire.categoryName(cat)) {
                            ForEach(items) { e in
                                Button {
                                    pick(e)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.name).foregroundStyle(Color.primary)
                                        Text(detail(e)).font(.caption).foregroundStyle(Color.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func detail(_ e: Exercise) -> String {
        let range = e.pattern.sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" }
        let time = Estimate.label((try? e.pattern.expand().seconds) ?? 0)
        return [range, time].compactMap { $0 }.joined(separator: " · ")
    }
}
