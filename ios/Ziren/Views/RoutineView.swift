import SwiftUI

struct RoutineView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    var routineID: String
    @State private var adding = false
    @State private var waveforms: [String: [Float]] = [:]
    @FocusState private var editingDescription: Bool

    static let kindNames = ["quick": "Quick", "giggable": "Aggressive", "full": "Full", "custom": "Custom"]

    var body: some View {
        if let routine = store.routine(routineID) {
            content(routine)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "trash").font(.system(size: 40, weight: .light))
                Text("Deleted").font(Theme.title(34))
                Text("This warm-up was deleted.").font(Theme.body(15)).foregroundStyle(Theme.groundSecondary)
            }
            .foregroundStyle(Theme.onGround)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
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
                    Label("This starts with grit. Warm up gently first: grit is easier on your voice after hums, trills, and slides.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.coral)
                        .listRowBackground(Theme.surface)
                }
            }
            Section {
                ForEach(Array(routine.steps.enumerated()), id: \.offset) { i, step in
                    // Long press drags to reorder (onMove below); swipe removes.
                    StepRow(step: step, number: i + 1)
                        .deletable("Remove", menu: false) { remove(at: i) }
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
            } footer: {
                // In the footer, not in rows: a list clips its rows to the
                // section's rounded corners, which cut off the dashed border.
                VStack(spacing: 12) {
                    Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
                        .buttonStyle(DashedButtonStyle())
                    ConfirmingDeleteButton(title: "Delete warm-up", question: "Delete \(routine.name)?") {
                        store.delete(routine: routine.id)
                        SyncService.shared.soon()
                        dismiss()
                    }
                }
                .padding(.top, 14)
            }
            .listRowSeparator(.hidden)
        }
        // A grouped list leaves a wide gap above its first section.
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .figureBackButton()
        .toolbar {
            // The name is edited in the header, so the bar stays empty.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            // Return adds a line in the description, so it needs its own way out.
            ToolbarItemGroup(placement: .keyboard) {
                if editingDescription {
                    Spacer()
                    Button("Done") { editingDescription = false }.fontWeight(.semibold)
                }
            }
        }
        #if DEBUG
        // -ZirenAddExercise YES, for screenshots.
        .task { if UserDefaults.standard.bool(forKey: "ZirenAddExercise") { adding = true } }
        #endif
        .sheet(isPresented: $adding) {
            ExercisePicker { e in
                guard var r = store.routine(routineID) else { return }
                r.steps.append(Step(exerciseID: e.id))
                save(r)
            }
            .noTabBarMargin()
        }
    }

    /// One figure per step, and the big Play.
    private func overview(_ routine: Routine) -> some View {
        // A pattern stands as its contour, a video or recording as its
        // waveform, and a text step as a flat plinth.
        let figures = routine.steps.compactMap { s -> FriezeFigure? in
            guard let e = store.exercise(s.exerciseID) else { return nil }
            if let p = e.pattern { return FriezeFigure(contour: Contour(p.withOverrides(s), category: e.category)) }
            return FriezeFigure(contour: Contour(peaks: e.media.flatMap { waveforms[$0.sha256] } ?? []))
        }
        let media = routine.steps.compactMap { store.exercise($0.exerciseID)?.media }
        return VStack(spacing: 12) {
            FriezeCanvas(figures: figures, style: .routine, current: nil)
                .task(id: media.map(\.sha256)) {
                    for m in media where waveforms[m.sha256] == nil {
                        if let w = await MediaStore.waveform(m, count: 12, rms: true) { waveforms[m.sha256] = w }
                    }
                }
                .frame(height: 120)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement()
                .accessibilityLabel("\(routine.steps.count) exercises, one figure each")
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
                .focused($editingDescription)
                .accessibilityLabel("Description")
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) { DashedLine() }
            UpdatedLine(date: routine.updatedAt)
            WrapLayout(spacing: 8) {
                    FigureMenu(selection: binding(routine, \.kind),
                               options: Wire.kinds.map { ($0, Self.kindNames[$0] ?? $0) }) {
                        Chip(icon: "timer", text: Self.kindNames[routine.kind] ?? routine.kind.capitalized, menu: true)
                    }
                    .accessibilityLabel("Kind, \(Self.kindNames[routine.kind] ?? routine.kind)")
                    FigureMenu(selection: binding(routine, \.packID),
                               options: [(String?.none, "No pack")] + store.livePacks.map { (Optional($0.id), $0.name) }) {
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
        PackColors.color(r.packID.flatMap { store.packs[$0] }?.color) ?? Theme.restingRidge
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

/// One exercise in a warm-up.
struct StepRow: View {
    @Environment(LibraryStore.self) private var store
    var step: Step
    var number: Int

    var body: some View {
        if let e = store.exercise(step.exerciseID) {
            // The link is hidden and the row draws its own chevron: a list
            // gives a visible link the system's grey one.
            ZStack {
                NavigationLink { ExerciseEditor(exercise: e) } label: { EmptyView() }.opacity(0)
                row(e)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        } else {
            Label("Missing exercise", systemImage: "questionmark.circle")
                .font(Theme.body(15)).foregroundStyle(Theme.secondary)
        }
    }

    private func row(_ e: Exercise) -> some View {
        HStack(spacing: 10) {
            Text("\(number)").font(Theme.mono(14)).foregroundStyle(Theme.secondary)
                .frame(width: 30)
            ExerciseThumbnail(exercise: e, size: CGSize(width: 56, height: 42))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(Theme.body(15, .bold)).lineLimit(1)
                Text(detail(e)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            // Set by Claude or an older version; the app no longer changes it.
            if step.repeats > 1 {
                Text("×\(step.repeats)").font(Theme.mono(12)).foregroundStyle(Theme.secondary)
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.text)
    }

    private func detail(_ e: Exercise) -> String {
        let range = e.pattern?.withOverrides(step).sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" }
        return e.stepDetail(range: range, seconds: Estimate.stepSeconds(step, e) ?? 0)
    }
}

struct ExercisePicker: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var path = NavigationPath()
    /// A new video or text exercise with nothing in it yet: it joins the
    /// routine when the editor first saves it.
    @State private var waiting: String?
    var pick: (Exercise) -> Void

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if search.isEmpty {
                    Button { path.append(NewExerciseRoute()) } label: { Label("New exercise", systemImage: "plus") }
                        .buttonStyle(DashedButtonStyle())
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(Wire.categories, id: \.self) { cat in
                    let items = store.exercises.filter { $0.category == cat && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { e in
                                Button {
                                    pick(e)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        ExerciseThumbnail(exercise: e)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(e.name).font(Theme.body(16, .bold, relativeTo: .headline)).foregroundStyle(Theme.text)
                                            Text(detail(e)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "plus.circle").font(.system(size: 20)).foregroundStyle(Theme.lightGold)
                                    }
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Theme.surface)
                                .listRowSeparatorTint(Theme.divider)
                            }
                        } header: {
                            Eyebrow(text: Wire.categoryName(cat))
                        }
                    }
                }
            }
            .figureList()
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                SearchField(prompt: "Search exercises", text: $search)
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
                    .background(Theme.background)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                FigureToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.buttonStyle(NavChipStyle()) }
                ToolbarItem(placement: .principal) {
                    Text("Add exercise").font(Theme.body(16, .heavy)).foregroundStyle(Theme.onGround)
                }
            }
            .navigationDestination(for: NewExerciseRoute.self) { _ in
                // A new exercise joins the routine at once; the editor then opens
                // in place of the picker so the singer can shape it.
                NewExerciseView { e in
                    if e.savable != nil {
                        store.save(e)
                        SyncService.shared.soon()
                        pick(e)
                    } else {
                        waiting = e.id
                    }
                    var p = NavigationPath()
                    p.append(e)
                    path = p
                }
            }
            .navigationDestination(for: Exercise.self) { e in
                ExerciseEditor(exercise: e, saved: { s in
                    if s.id == waiting {
                        waiting = nil
                        pick(s)
                    }
                })
                    .toolbar {
                        FigureToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { dismiss() }.buttonStyle(NavChipStyle(prominent: true))
                        }
                    }
            }
        }
        .presentationBackground(Theme.background)
    }

    private func detail(_ e: Exercise) -> String {
        let range = e.pattern?.sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" }
        return e.stepDetail(range: range, seconds: Estimate.stepSeconds(Step(exerciseID: e.id), e) ?? 0)
    }
}
