import Foundation
import Observation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// The singer's routines, exercises, packs and settings, kept as one JSON
/// file in the App Group so the widget and App Intents read the same copy.
/// There are dozens of records, not thousands, so a file beats a database.
@Observable
final class LibraryStore {
    nonisolated static let appGroup = "group.com.gnarhard.ziren"
    static let shared = LibraryStore()

    private(set) var packs: [String: Pack] = [:]
    private(set) var routinesByID: [String: Routine] = [:]
    private(set) var exercisesByID: [String: Exercise] = [:]
    private(set) var settings = Settings()
    /// Records changed here and not yet accepted by the server, as "type:id".
    private(set) var dirty: Set<String> = []
    var cursor: String?

    @ObservationIgnored private let url: URL?

    nonisolated struct Snapshot: Codable {
        var packs: [Pack] = []
        var routines: [Routine] = []
        var exercises: [Exercise] = []
        var settings: Settings?
        var dirty: [String] = []
        var cursor: String?
    }

    /// A store backed by a file. Pass nil for one that only lives in memory (tests, previews).
    init(url: URL? = LibraryStore.defaultURL, seed: Library? = nil) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let snap = try? Wire.decoder().decode(Snapshot.self, from: data) {
            apply(snap)
        } else if let lib = seed ?? Self.bundledLibrary() {
            // First launch: the seed library, clean, so it never overwrites what the server has.
            for p in lib.packs { packs[p.id] = p }
            for r in lib.routines { routinesByID[r.id] = r }
            for e in lib.exercises { exercisesByID[e.id] = e }
            persist()
        }
    }

    static var defaultURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("library.json")
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("library.json")
    }

    /// The saved file, read without the store, for the widget's timeline.
    nonisolated static func readSnapshot() -> Snapshot? {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("library.json"),
            let data = try? Data(contentsOf: url) else { return nil }
        return try? Wire.decoder().decode(Snapshot.self, from: data)
    }

    static func bundledLibrary(in bundle: Bundle = .main) -> Library? {
        guard let url = bundle.url(forResource: "library", withExtension: "json", subdirectory: "seed")
            ?? bundle.url(forResource: "library", withExtension: "json"),
            let data = try? Data(contentsOf: url) else { return nil }
        return try? Wire.decoder().decode(Library.self, from: data)
    }

    nonisolated static func bundledCatalog(in bundle: Bundle = .main) -> Catalog? {
        guard let url = bundle.url(forResource: "catalog", withExtension: "json", subdirectory: "seed")
            ?? bundle.url(forResource: "catalog", withExtension: "json"),
            let data = try? Data(contentsOf: url) else { return nil }
        return try? Wire.decoder().decode(Catalog.self, from: data)
    }

    /// Re-read the file, for the widget and intents after the app changed it.
    func reload() {
        guard let url, let data = try? Data(contentsOf: url),
              let snap = try? Wire.decoder().decode(Snapshot.self, from: data) else { return }
        apply(snap)
    }

    private func apply(_ snap: Snapshot) {
        packs = Dictionary(snap.packs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        routinesByID = Dictionary(snap.routines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        exercisesByID = Dictionary(snap.exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        settings = snap.settings ?? Settings()
        dirty = Set(snap.dirty)
        cursor = snap.cursor
    }

    private func persist() {
        guard let url else { return }
        let snap = Snapshot(packs: Array(packs.values), routines: Array(routinesByID.values),
                            exercises: Array(exercisesByID.values),
                            settings: settings.updatedAt == .distantPast ? nil : settings,
                            dirty: dirty.sorted(), cursor: cursor)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Wire.encoder().encode(snap).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            print("library: could not save: \(error)")
        }
        #if canImport(WidgetKit) && !WIDGET
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: Reading

    var routines: [Routine] {
        routinesByID.values.filter { $0.deletedAt == nil }.sorted { ($0.sort, $0.name) < ($1.sort, $1.name) }
    }

    var exercises: [Exercise] {
        exercisesByID.values.filter { $0.deletedAt == nil }.sorted { $0.name < $1.name }
    }

    var livePacks: [Pack] {
        packs.values.filter { $0.deletedAt == nil }.sorted { ($0.sort, $0.name) < ($1.sort, $1.name) }
    }

    func routine(_ id: String) -> Routine? { routinesByID[id].flatMap { $0.deletedAt == nil ? $0 : nil } }
    func exercise(_ id: String) -> Exercise? { exercisesByID[id].flatMap { $0.deletedAt == nil ? $0 : nil } }

    func seconds(_ r: Routine) -> Double { Estimate.routineSeconds(r, exercises: exercisesByID) }

    /// The routine the widget and "Warm up" start when none is named: the
    /// first pinned one, else the first.
    var defaultRoutine: Routine? { routines.first(where: \.widgetPinned) ?? routines.first }

    // MARK: Writing (marks records dirty for the next push)

    /// A new updated_at, always later than the last one, so two edits in the
    /// same millisecond still count as two.
    private func stamp(after previous: Date?) -> Date {
        let now = Wire.now()
        guard let previous, now <= previous else { return now }
        return previous.addingTimeInterval(0.001)
    }

    func save(_ r: Routine) {
        var r = r
        r.updatedAt = stamp(after: routinesByID[r.id]?.updatedAt)
        routinesByID[r.id] = r
        dirty.insert("routine:\(r.id)")
        persist()
    }

    func save(_ e: Exercise) {
        var e = e
        e.updatedAt = stamp(after: exercisesByID[e.id]?.updatedAt)
        if e.origin == nil || e.origin == "seed" || e.origin == "claude" { e.origin = "user" }
        exercisesByID[e.id] = e
        dirty.insert("exercise:\(e.id)")
        persist()
    }

    func save(_ p: Pack) {
        var p = p
        p.updatedAt = stamp(after: packs[p.id]?.updatedAt)
        packs[p.id] = p
        dirty.insert("pack:\(p.id)")
        persist()
    }

    func save(_ s: Settings) {
        var s = s
        s.id = Wire.settingsID
        s.updatedAt = stamp(after: settings.updatedAt)
        settings = s
        dirty.insert("settings:\(s.id)")
        persist()
    }

    func delete(routine id: String) {
        guard var r = routinesByID[id] else { return }
        r.deletedAt = Wire.now()
        save(r)
    }

    func delete(exercise id: String) {
        guard var e = exercisesByID[id] else { return }
        e.deletedAt = Wire.now()
        save(e)
    }

    /// Routines that still play this exercise.
    func routines(using exerciseID: String) -> [Routine] {
        routines.filter { $0.steps.contains { $0.exerciseID == exerciseID } }
    }

    // MARK: Sync

    func dirtyChanges() -> Changes {
        var c = Changes()
        for key in dirty.sorted() {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "pack": if let p = packs[parts[1]] { c.packs.append(p) }
            case "routine": if let r = routinesByID[parts[1]] { c.routines.append(r) }
            case "exercise": if let e = exercisesByID[parts[1]] { c.exercises.append(e) }
            case "settings": c.settings.append(settings)
            default: break
            }
        }
        return c
    }

    /// The server accepted these (or refused them for good): stop pushing them,
    /// unless they changed again since the push was sent.
    func markPushed(_ sent: Changes) {
        for p in sent.packs where packs[p.id]?.updatedAt == p.updatedAt { dirty.remove("pack:\(p.id)") }
        for r in sent.routines where routinesByID[r.id]?.updatedAt == r.updatedAt { dirty.remove("routine:\(r.id)") }
        for e in sent.exercises where exercisesByID[e.id]?.updatedAt == e.updatedAt { dirty.remove("exercise:\(e.id)") }
        for s in sent.settings where settings.updatedAt == s.updatedAt { dirty.remove("settings:\(s.id)") }
        persist()
    }

    /// Take records from a pull. A local copy that is dirty and newer wins; it
    /// goes up on the next push. Everything else takes the server's copy.
    func applyPulled(_ c: Changes, cursor newCursor: String?) {
        func take<R: Record>(_ incoming: R, _ type: String, _ local: R?) -> Bool {
            let key = "\(type):\(incoming.id)"
            if let local, dirty.contains(key), local.updatedAt > incoming.updatedAt { return false }
            dirty.remove(key)
            return true
        }
        for p in c.packs where take(p, "pack", packs[p.id]) { packs[p.id] = p }
        for r in c.routines where take(r, "routine", routinesByID[r.id]) { routinesByID[r.id] = r }
        for e in c.exercises where take(e, "exercise", exercisesByID[e.id]) { exercisesByID[e.id] = e }
        for s in c.settings where take(s, "settings", settings) { settings = s }
        if let newCursor { cursor = newCursor }
        persist()
    }

    /// After the singer deleted their account: keep the warm-ups, forget the
    /// server. Everything is dirty, so signing in again backs it all up.
    func detach(from user: String?) {
        cursor = nil
        for (id, p) in packs where p.isOwned(by: user) {
            packs[id]?.ownerID = nil
            packs[id]?.ownerName = nil
        }
        // Stamps stay: a new account's seed is older than any edit made here.
        dirty = Set(packs.keys.map { "pack:\($0)" } + routinesByID.keys.map { "routine:\($0)" }
            + exercisesByID.keys.map { "exercise:\($0)" })
        if settings.updatedAt != .distantPast {
            dirty.insert("settings:\(settings.id)")
        }
        persist()
    }

    /// After signing out, or into a different account: forget the cursor and
    /// start from the seed again.
    func reset() {
        packs = [:]; routinesByID = [:]; exercisesByID = [:]; settings = Settings(); dirty = []; cursor = nil
        if let lib = Self.bundledLibrary() {
            for p in lib.packs { packs[p.id] = p }
            for r in lib.routines { routinesByID[r.id] = r }
            for e in lib.exercises { exercisesByID[e.id] = e }
        }
        persist()
    }
}
