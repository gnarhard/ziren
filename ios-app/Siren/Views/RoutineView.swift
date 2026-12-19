import SwiftUI

struct RoutineView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    var routineID: String
    @State private var adding = false
    @State private var confirmDelete = false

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
                    StepRow(step: step, number: i + 1) { updated in
                        var r = routine
                        r.steps[i] = updated
                        save(r)
                    }
                }
                .onMove { from, to in
                    var r = routine
                    r.steps.move(fromOffsets: from, toOffset: to)
                    save(r)
                }
                .onDelete { offsets in
                    var r = routine
                    r.steps.remove(atOffsets: offsets)
                    save(r)
                }
                Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
            }
            Section {
                TextField("Name", text: binding(routine, \.name))
                Picker("Kind", selection: binding(routine, \.kind)) {
                    Text("Quick").tag("quick")
                    Text("Giggable").tag("giggable")
                    Text("Full").tag("full")
                    Text("Custom").tag("custom")
                }
                Picker("Project", selection: binding(routine, \.projectID)) {
                    Text("None").tag(String?.none)
                    ForEach(store.liveProjects) { p in Text(p.name).tag(Optional(p.id)) }
                }
                Toggle("Show in widget", isOn: binding(routine, \.widgetPinned))
                if routine.origin == "claude" {
                    Label("Made by Claude", systemImage: "sparkles").foregroundStyle(.secondary)
                }
            }
            Section {
                Button("Delete warm-up", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(routine.name)
        .toolbar { EditButton() }
        .sheet(isPresented: $adding) {
            ExercisePicker { e in
                var r = routine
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

struct StepRow: View {
    @Environment(LibraryStore.self) private var store
    var step: Step
    var number: Int
    var onChange: (Step) -> Void

    var body: some View {
        if let e = store.exercise(step.exerciseID) {
            NavigationLink {
                ExerciseEditor(exercise: e)
            } label: {
                HStack {
                    Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.name)
                        Text(detail(e)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Stepper("×\(step.repeats)", value: Binding(get: { step.repeats }, set: { v in
                        var s = step
                        s.repeatCount = v
                        onChange(s)
                    }), in: 1...10)
                    .labelsHidden()
                    .fixedSize()
                    Text("×\(step.repeats)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        } else {
            Label("Missing exercise", systemImage: "questionmark.circle").foregroundStyle(.secondary)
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
            List(store.exercises.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { e in
                Button {
                    pick(e)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(e.name).foregroundStyle(.primary)
                        Text(e.category.replacingOccurrences(of: "_", with: " ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
