import AppIntents
import Foundation

/// A routine, as Siri, Shortcuts and the widget see it.
struct RoutineEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Warm-up"
    static let defaultQuery = RoutineQuery()

    var id: String
    var name: String
    var minutes: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(minutes) min")
    }

    @MainActor init(_ r: Routine, store: LibraryStore) {
        id = r.id
        name = r.name
        minutes = max(1, Int((store.seconds(r) / 60).rounded()))
    }
}

struct RoutineQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [RoutineEntity] {
        let store = LibraryStore.shared
        store.reload()
        return identifiers.compactMap { store.routine($0) }.map { RoutineEntity($0, store: store) }
    }

    @MainActor func entities(matching string: String) async throws -> [RoutineEntity] {
        let store = LibraryStore.shared
        store.reload()
        return store.routines.filter { $0.name.localizedCaseInsensitiveContains(string) }.map { RoutineEntity($0, store: store) }
    }

    @MainActor func suggestedEntities() async throws -> [RoutineEntity] {
        let store = LibraryStore.shared
        store.reload()
        return store.routines.map { RoutineEntity($0, store: store) }
    }

    @MainActor func defaultResult() async -> RoutineEntity? {
        let store = LibraryStore.shared
        store.reload()
        return store.defaultRoutine.map { RoutineEntity($0, store: store) }
    }
}

/// Starts a routine without opening the app: from Siri, Shortcuts, CarPlay
/// voice, the Action button or the widget. AudioPlaybackIntent makes the
/// system run it in the app's process, in the background.
struct StartRoutineIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Warm-up"
    static let description = IntentDescription("Plays a Ziren warm-up routine, hands-free.")

    @Parameter(title: "Warm-up")
    var routine: RoutineEntity?

    init() {}

    @MainActor init(routineID: String) {
        let store = LibraryStore.shared
        if let r = store.routine(routineID) {
            routine = RoutineEntity(r, store: store)
        }
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$routine)")
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        #if WIDGET
        return .result(dialog: "")
        #else
        let store = LibraryStore.shared
        store.reload()
        guard let r = routine.flatMap({ store.routine($0.id) }) ?? store.defaultRoutine else {
            return .result(dialog: "You have no warm-ups yet.")
        }
        try await Player.shared.start(r)
        return .result(dialog: "Starting \(r.name).")
        #endif
    }
}

/// Stops whatever is playing.
struct StopWarmupIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Stop Warm-up"

    init() {}

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGET
        Player.shared.stop()
        #endif
        return .result()
    }
}
