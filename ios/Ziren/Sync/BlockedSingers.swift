import Foundation

/// The singers whose packs this phone leaves out of Discover. The list stays
/// on the phone: Discover is the same for everyone, signed in or not.
@Observable
final class BlockedSingers {
    static let shared = BlockedSingers()

    struct Singer: Codable, Identifiable, Equatable {
        /// The `owner_key` on their packs.
        var id: String
        /// What they were called when blocked, to unblock them by.
        var name: String?
    }

    private(set) var singers: [Singer]
    private let defaults: UserDefaults
    private static let key = "blockedSingers"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        singers = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Singer].self, from: $0) } ?? []
    }

    func block(_ pack: DiscoverPack) {
        guard !singers.contains(where: { $0.id == pack.ownerKey }) else { return }
        singers.append(Singer(id: pack.ownerKey, name: pack.ownerName))
        save()
    }

    func unblock(_ id: String) {
        singers.removeAll { $0.id == id }
        save()
    }

    func visible(_ packs: [DiscoverPack]) -> [DiscoverPack] {
        packs.filter { p in !singers.contains { $0.id == p.ownerKey } }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(singers), forKey: Self.key)
    }
}
