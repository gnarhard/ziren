import SwiftUI

struct HomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(SyncService.self) private var sync
    @State private var showSettings = false
    @State private var showPlayer = false
    @State private var newRoutine: Routine?

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.routines) { r in
                            RoutineRow(routine: r)
                        }
                    }
                }
                Section {
                    NavigationLink {
                        ExerciseListView()
                    } label: {
                        Label("Exercises", systemImage: "pianokeys")
                    }
                }
            }
            .navigationTitle("Warm-ups")
            .navigationDestination(for: Routine.ID.self) { id in RoutineView(routineID: id) }
            .navigationDestination(item: $newRoutine) { r in RoutineView(routineID: r.id) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { addRoutine() } label: { Label("New warm-up", systemImage: "plus") }
                }
            }
            .refreshable { await sync.sync() }
            .safeAreaInset(edge: .bottom) {
                if player.isActive {
                    MiniPlayer { showPlayer = true }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showPlayer) { PlayerView() }
            .alert("Can't play", isPresented: .constant(player.errorMessage != nil)) {
                Button("OK") { player.errorMessage = nil }
            } message: {
                Text(player.errorMessage ?? "")
            }
        }
    }

    private struct RoutineSection { var title: String; var routines: [Routine] }

    private var sections: [RoutineSection] {
        let routines = store.routines
        var out: [RoutineSection] = []
        for p in store.liveProjects {
            let rs = routines.filter { $0.projectID == p.id }
            if !rs.isEmpty { out.append(RoutineSection(title: p.name, routines: rs)) }
        }
        let loose = routines.filter { r in r.projectID == nil || store.projects[r.projectID!]?.deletedAt != nil }
        if !loose.isEmpty { out.append(RoutineSection(title: out.isEmpty ? "Routines" : "Other", routines: loose)) }
        return out
    }

    private func addRoutine() {
        let r = Routine(name: "New warm-up", projectID: store.liveProjects.first?.id, sort: store.routines.count)
        store.save(r)
        SyncService.shared.soon()
        newRoutine = r
    }
}

struct RoutineRow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    var routine: Routine

    var body: some View {
        NavigationLink(value: routine.id) {
            HStack(spacing: 12) {
                Button {
                    Task { try? await player.start(routine) }
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.ziren)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(routine.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(routine.name).font(.headline)
                    Text("\(Estimate.label(store.seconds(routine))) · \(routine.steps.count) exercises")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if routine.origin == "claude" {
                    Image(systemName: "sparkles").foregroundStyle(.secondary).accessibilityLabel("From Claude")
                }
                if routine.widgetPinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("In the widget")
                }
            }
            .padding(.vertical, 4)
        }
    }
}
