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
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(Color.clear)
                overview(routine)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
            }
            .listRowSeparator(.hidden)
            if let first = routine.steps.first.flatMap({ store.exercise($0.exerciseID) }), first.category == "grit" {
                Section {
                    Label("This starts with grit. Warm up gently first: grit is easier on your voice after hums, trills and slides.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.coral)
                        .listRowBackground(Theme.surface)
                }
            }
            Section {
                ForEach(Array(routine.steps.enumerated()), id: \.offset) { i, step in
                    StepRow(step: step, number: i + 1) { remove(at: i) }
                        // Deleting is the row's own button in edit mode, so the list
                        // adds no delete column and nothing slides sideways.
                        .deleteDisabled(true)
                        .swipeActions(edge: .trailing) {
                            Button("Remove", systemImage: "trash", role: .destructive) { remove(at: i) }
                        }
                        .listRowBackground(Theme.surface)
                        .listRowSeparatorTint(Theme.divider)
                }
                .onMove { from, to in
                    guard var r = store.routine(routineID) else { return }
                    r.steps.move(fromOffsets: from, toOffset: to)
                    save(r)
                }
                if routine.steps.isEmpty {
                    Text("No exercises yet").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .listRowBackground(Theme.surface)
                }
            } header: {
                Eyebrow(text: "Exercises")
            }
            Section {
                Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
                    .buttonStyle(DashedButtonStyle())
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                Button("Delete warm-up", role: .destructive) { confirmDelete = true }
                    .buttonStyle(DestructiveButtonStyle())
                    .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .listRowSeparator(.hidden)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The name is edited in the header, so the bar stays empty.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            ToolbarItem(placement: .topBarTrailing) { EditButton().font(Theme.body(14, .heavy)) }
        }
        .sheet(isPresented: $adding) {
            ExercisePicker { e in
                guard var r = store.routine(routineID) else { return }
                r.steps.append(Step(exerciseID: e.id))
                save(r)
            }
            .noTabBarMargin()
        }
        .confirmationDialog("Delete \(routine.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(routine: routine.id)
                SyncService.shared.soon()
                dismiss()
            }
        }
    }

    /// One ridge per step, and the big Play.
    private func overview(_ routine: Routine) -> some View {
        let steps = routine.steps.compactMap { s in store.exercise(s.exerciseID).map { (pattern: $0.pattern.withOverrides(s), category: Optional($0.category)) } }
        return VStack(spacing: 12) {
            RidgeCanvas(rows: Ridges.routine(steps), style: .overview, current: nil)
                .frame(height: 120)
                .background(Theme.ridge, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement()
                .accessibilityLabel("\(routine.steps.count) exercises, one ridge each")
            Button {
                Task { try? await player.start(routine) }
            } label: {
                Label("Play · \(Estimate.label(store.seconds(routine)))", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GoldButtonStyle(radius: 14, height: 52))
            .disabled(routine.steps.isEmpty)
        }
        .card(radius: 18)
    }

    /// The name, editable in place, and one line of tappable details under it.
    private func header(_ routine: Routine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Warm-up name", text: binding(routine, \.name))
                .font(Theme.title(38))
                .submitLabel(.done)
                .accessibilityLabel("Name")
                .padding(.bottom, 2)
                .overlay(alignment: .bottom) { DashedLine() }
            TextField("Add a description", text: descriptionBinding(routine),
                      prompt: Text("Add a description").foregroundStyle(Theme.groundSecondary.opacity(0.8)), axis: .vertical)
                .font(Theme.body(15))
                .foregroundStyle(Theme.groundSecondary)
                .lineLimit(2...4)
                .accessibilityLabel("Description")
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) { DashedLine() }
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
                        Picker("Pack", selection: binding(routine, \.packID)) {
                            Text("No pack").tag(String?.none)
                            ForEach(store.livePacks) { p in Text(p.name).tag(Optional(p.id)) }
                        }
                    } label: {
                        Chip(icon: nil, dot: packColor(routine), text: packName(routine) ?? "No pack", menu: true)
                    }
                    .accessibilityLabel("Pack, \(packName(routine) ?? "none")")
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

    private func packColor(_ r: Routine) -> Color {
        Color(hexString: r.packID.flatMap { store.packs[$0] }?.color) ?? Theme.restingRidge
    }

    /// Edits keep what was typed; what's saved is trimmed and cut to 280.
    private func descriptionBinding(_ r: Routine) -> Binding<String> {
        Binding(get: { store.routine(r.id)?.description ?? "" },
                set: { v in
                    guard var cur = store.routine(r.id) else { return }
                    let cut = String(v.prefix(Routine.maxDescription))
                    cur.description = cut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : cut
                    save(cur)
                })
    }

    private func packName(_ r: Routine) -> String? {
        r.packID.flatMap { store.packs[$0] }.flatMap { $0.deletedAt == nil ? $0.name : nil }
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
    var icon: String?
    var dot: Color?
    var text: String
    var menu = false
    var on = false

    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
            if let icon { Image(systemName: icon).imageScale(.small) }
            Text(text).lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
        }
        .font(Theme.body(13, .bold, relativeTo: .footnote))
        .foregroundStyle(on ? Theme.ink : Theme.text)
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .background(on ? Theme.gold : Theme.control, in: Capsule())
        .overlay(Capsule().strokeBorder(on ? Theme.ink : Theme.border, lineWidth: on ? 1.5 : 1))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The dashed underline of a field you can type in.
struct DashedLine: View {
    var body: some View {
        Line().stroke(Theme.groundSecondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).frame(height: 1)
    }

    private nonisolated struct Line: Shape {
        func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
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
                Text("\(number)").font(Theme.mono(14)).foregroundStyle(Theme.secondary)
                    .opacity(editing ? 0 : 1)
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(Theme.text, Theme.coral)
                }
                .buttonStyle(.borderless)
                .opacity(editing ? 1 : 0)
                .disabled(!editing)
                .accessibilityHidden(!editing)
                .accessibilityLabel("Remove \(e.name)")
            }
            .frame(width: 30)
            RidgeThumbnail(exercise: e, size: CGSize(width: 56, height: 42))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(Theme.body(15, .bold)).lineLimit(1)
                Text(detail(e)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            // Set by Claude or an older version; the app no longer changes it.
            if step.repeats > 1 {
                Text("×\(step.repeats)").font(Theme.mono(12)).foregroundStyle(Theme.secondary)
            }
        }
        .foregroundStyle(Theme.text)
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
