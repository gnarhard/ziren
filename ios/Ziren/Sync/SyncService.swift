import Foundation
import Observation

/// Pull, push, pull again if anything was refused: the order contract/README.md
/// gives. Runs on launch, on coming to the foreground and shortly after edits.
/// Everything works without it; it only keeps devices and Claude in step.
@Observable
final class SyncService {
    static let shared = SyncService()

    private(set) var isSyncing = false
    private(set) var lastSynced: Date?
    private(set) var lastError: String?
    /// The name the singer goes by. Packs show it as their owner.
    private(set) var displayName: String?
    /// The address the singer signs in with, "Apple" for an Apple account, or
    /// nil until the server has said.
    private(set) var account: String?
    /// Whose library this phone holds: the last account synced, if any.
    private var lastUser: String? {
        didSet { defaults.set(lastUser, forKey: Self.userKey) }
    }

    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private let api: API
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let defaults: UserDefaults

    init(api: API = .shared, store: LibraryStore = .shared, defaults: UserDefaults = .standard) {
        self.api = api
        self.store = store
        self.defaults = defaults
        displayName = defaults.string(forKey: Self.nameKey)
        account = defaults.string(forKey: Self.accountKey)
        lastUser = defaults.string(forKey: Self.userKey)
    }

    /// Signed in to a different account than the one whose library is on this
    /// phone. Nothing syncs until the singer picks: switching replaces the
    /// library, and edits that never synced would be gone.
    var mustSwitch: Bool {
        guard let user = api.tokens?.userID, let lastUser else { return false }
        return user != lastUser
    }

    /// Take the signed-in account's library in place of the one here.
    func switchAccount() async {
        while isSyncing { try? await Task.sleep(for: .milliseconds(100)) }
        guard mustSwitch, let user = api.tokens?.userID else { return }
        store.reset()
        displayName = nil
        account = nil
        lastSynced = nil
        for key in [Self.uploadedKey, Self.nameKey, Self.namePendingKey, Self.accountKey] { defaults.removeObject(forKey: key) }
        lastUser = user
        await sync()
    }

    /// Sign out again and leave the library here as it was.
    func keepAccount() async { await api.signOut() }

    private static let userKey = "syncedUserID"
    private static let uploadedKey = "uploadedCues"
    private static let nameKey = "displayName"
    private static let namePendingKey = "displayNamePending"
    private static let accountKey = "signedInAs"

    /// The singer whose library this is: the one signed in, else the last one synced.
    var userID: String? { api.tokens?.userID ?? lastUser }

    /// Whether a pack is the singer's own.
    func owns(_ p: Pack) -> Bool { p.isOwned(by: userID) }

    /// Save the singer's name here now, and on the server at the next sync.
    func setDisplayName(_ name: String) {
        let t = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !t.isEmpty, t != displayName else { return }
        displayName = t
        defaults.set(t, forKey: Self.nameKey)
        defaults.set(true, forKey: Self.namePendingKey)
        soon()
    }

    /// The account changed while a sync was waiting for the server.
    private struct AccountChanged: Error {}

    /// Every request goes out as whoever is signed in at that moment. So
    /// after each wait, a sync has to stop if that is no longer the singer
    /// it began for, or one account's library would end up in another.
    private func still(_ user: String) throws {
        if api.tokens?.userID != user { throw AccountChanged() }
    }

    private func syncName(_ user: String) async throws {
        let me: API.Me
        if defaults.bool(forKey: Self.namePendingKey), let name = displayName {
            me = try await api.setDisplayName(name)
            try still(user)
            defaults.set(false, forKey: Self.namePendingKey)
        } else {
            me = try await api.me()
            try still(user)
        }
        account = me.email ?? "Apple"
        defaults.set(account, forKey: Self.accountKey)
        if let n = me.displayName {
            displayName = n
            defaults.set(n, forKey: Self.nameKey)
        } else if let name = displayName {
            // Named while signed out: send it up now.
            _ = try await api.setDisplayName(name)
            try still(user)
        }
    }

    /// Erases the singer's account on the server. The warm-ups stay on this
    /// phone, ready to back up again if they ever sign in again.
    func deleteAccount() async throws {
        pending?.cancel()
        // Let a running sync finish, then hold the next one off, so neither
        // writes the old account's cursor back.
        while isSyncing { try await Task.sleep(for: .milliseconds(100)) }
        isSyncing = true
        defer { isSyncing = false }
        let user = userID
        try await api.deleteAccount()
        store.detach(from: user)
        displayName = nil
        account = nil
        lastSynced = nil
        lastError = nil
        for key in [Self.uploadedKey, Self.nameKey, Self.namePendingKey, Self.accountKey] {
            defaults.removeObject(forKey: key)
        }
        lastUser = nil
    }

    /// Sync a couple of seconds from now, so a burst of edits goes up once.
    func soon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await sync()
        }
    }

    func sync() async {
        guard let user = api.tokens?.userID, !mustSwitch, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            lastUser = user
            try await syncName(user)
            try await pullAll(user)
            // Cue recordings are small and go first; exercise media moves after.
            await uploadBlobs(user, media: false)
            try still(user)
            let changes = store.dirtyChanges()
            if !changes.isEmpty {
                let resp = try await api.push(changes)
                store.markPushed(changes) // they went up as this user, whoever it is now
                try still(user)
                if !resp.rejected.isEmpty {
                    for r in resp.rejected where r.reason != "stale" {
                        print("sync: \(r.type) \(r.id) refused: \(r.message ?? r.reason)")
                    }
                    try await pullAll(user)
                }
            }
            lastSynced = Date()
            lastError = nil
        } catch {
            // Nothing went wrong for whoever is signed in now.
            guard api.tokens?.userID == user else { return }
            lastError = error.localizedDescription
        }
        moveFiles(user)
    }

    @ObservationIgnored private var movingFiles = false

    /// Uploads and downloads of audio and video, up to 200 MB each, run on
    /// their own after the records sync, so edits never wait behind them.
    /// A file that fails is tried again on the next sync; a phone without a
    /// file plays the exercise without it.
    private func moveFiles(_ user: String) {
        guard !movingFiles else { return }
        movingFiles = true
        Task {
            await uploadBlobs(user, media: true)
            await downloadBlobs(user)
            movingFiles = false
        }
    }

    private func pullAll(_ user: String) async throws {
        var more = true
        var pages = 0
        while more, pages < 100 {
            let page = try await api.pull(since: store.cursor)
            try still(user)
            store.applyPulled(page.changes, cursor: page.cursor)
            more = page.hasMore
            pages += 1
        }
    }

    /// Recorded cues and exercise media go up before the exercises that point
    /// at them. Every exercise is checked, not just changed ones, so a file
    /// whose upload failed is tried again on the next sync.
    private func uploadBlobs(_ user: String, media: Bool) async {
        guard api.tokens?.userID == user else { return }
        var uploaded = Set(defaults.stringArray(forKey: Self.uploadedKey) ?? [])
        var files: [(sha: String, file: URL, type: String)] = []
        for e in store.exercises {
            if !media, let sha = e.cue.audioSHA256 { files.append((sha, Cues.file(for: sha), "audio/mp4")) }
            if media, let m = e.media { files.append((m.sha256, MediaStore.file(for: m), m.contentType)) }
        }
        for f in files where !uploaded.contains(f.sha) && FileManager.default.fileExists(atPath: f.file.path) {
            guard api.tokens?.userID == user else { return }
            do {
                try await api.uploadBlob(f.file, sha: f.sha, contentType: f.type)
                uploaded.insert(f.sha)
            } catch {
                print("sync: upload failed: \(error)")
            }
        }
        // The account may have been deleted or changed while files went up.
        guard api.tokens?.userID == user else { return }
        defaults.set(Array(uploaded), forKey: Self.uploadedKey)
    }

    /// Fetch recordings and exercise media added on another device, so they
    /// are on the phone before a routine plays.
    private func downloadBlobs(_ user: String) async {
        for e in store.exercises {
            guard api.tokens?.userID == user else { return }
            if let sha = e.cue.audioSHA256 {
                let file = Cues.file(for: sha)
                if !FileManager.default.fileExists(atPath: file.path) { try? await api.downloadBlob(sha: sha, to: file) }
            }
            if let m = e.media, !MediaStore.has(m) {
                try? await api.downloadBlob(sha: m.sha256, to: MediaStore.file(for: m))
            }
        }
    }
}
