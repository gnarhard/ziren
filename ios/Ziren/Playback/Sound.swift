import Foundation
import os

/// Where each sound plays from: the bank the singer chose for it, then the
/// bank built into the app, then the synth. Playback never fails because of
/// a bank; a bank that's missing, lacks the sound or won't load is skipped.
nonisolated enum Sound {
    /// The bank built into the app. Not in the catalog.
    static let builtinID = "builtin"
    static let catalog = LibraryStore.bundledCatalog()
    private static let log = Logger(subsystem: "com.gnarhard.ziren", category: "sound")

    /// The built-in bank, if this build carries one.
    static var builtinURL: URL? { Bundle.main.url(forResource: "Ziren", withExtension: "sf2") }

    /// The GM program a catalog sound plays. Anything unknown plays piano.
    static func program(for instrument: String) -> Int {
        catalog?.instruments.first { $0.id == instrument }?.gmProgram ?? 0
    }

    struct Source: Sendable {
        var bankID: String
        var url: URL
        var preset: SoundBankPreset
    }

    /// The banks to try for one sound, in order.
    static func sources(for instrument: String, chosen: String? = nil, banks: [SoundBank]? = nil,
                        installed: (String) -> URL? = SoundBankFiles.installed, builtin: URL? = builtinURL) -> [Source] {
        let program = program(for: instrument)
        let chosen = chosen ?? SoundChoices.bank(for: instrument)
        var out: [Source] = []
        if chosen != builtinID, let b = (banks ?? catalog?.soundBanks ?? []).first(where: { $0.id == chosen }),
           let preset = b.preset(for: program), let url = installed(b.id) {
            out.append(Source(bankID: b.id, url: url, preset: preset))
        }
        if let builtin {
            out.append(Source(bankID: builtinID, url: builtin, preset: SoundBankPreset(bank: 0, preset: program)))
        }
        return out
    }

    /// One pass of an exercise, clicks included.
    static func render(_ x: Expansion, instrument: String, sources: [Source]? = nil) async -> [Float] {
        for s in sources ?? Self.sources(for: instrument) {
            if var out = await BankCache.shared.bank(s.url).render(x, preset: s.preset) {
                Synth.addClicks(x, into: &out)
                Synth.softClip(&out)
                return out
            }
            log.notice("Bank \(s.bankID, privacy: .public) couldn't play \(instrument, privacy: .public); trying the next.")
        }
        return Synth.render(x, instrument: instrument)
    }

    /// One held note, for hearing a pitch on its own.
    static func tone(_ midi: Int, seconds: Double, instrument: String = "piano", sources: [Source]? = nil) async -> [Float] {
        for s in sources ?? Self.sources(for: instrument) {
            if var out = await BankCache.shared.bank(s.url).tone(midi, seconds: seconds, preset: s.preset) {
                Synth.softClip(&out)
                return out
            }
        }
        return Synth.tone(midi, seconds: seconds, instrument: instrument)
    }
}

/// Keeps the last few banks loaded, so switching steps doesn't reload samples.
actor BankCache {
    static let shared = BankCache()
    private var banks: [URL: SampleBank] = [:]
    private var order: [URL] = []
    /// A sampled piano can take hundreds of megabytes, so keep few.
    private let limit = 2

    func bank(_ url: URL) -> SampleBank {
        if let b = banks[url] {
            order.removeAll { $0 == url }
            order.append(url)
            return b
        }
        let b = SampleBank(url: url)
        banks[url] = b
        order.append(url)
        while order.count > limit {
            let old = order.removeFirst()
            if let gone = banks.removeValue(forKey: old) { Task { await gone.unload() } }
        }
        return b
    }

    func drop(_ url: URL) async {
        order.removeAll { $0 == url }
        await banks.removeValue(forKey: url)?.unload()
    }
}

/// Which bank plays each sound. Kept in the App Group, per phone, not synced:
/// a bank is a download on this phone.
nonisolated enum SoundChoices {
    private static let key = "soundBanks"
    private static var defaults: UserDefaults { UserDefaults(suiteName: LibraryStore.appGroup) ?? .standard }

    static func bank(for instrument: String) -> String {
        (defaults.dictionary(forKey: key) as? [String: String])?[instrument] ?? Sound.builtinID
    }

    static func set(_ bank: String, for instrument: String) {
        var all = (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[instrument] = bank == Sound.builtinID ? nil : bank
        defaults.set(all, forKey: key)
    }

    /// The sounds that play from this bank.
    static func instruments(using bank: String) -> Set<String> {
        Set(((defaults.dictionary(forKey: key) as? [String: String]) ?? [:]).filter { $0.value == bank }.keys)
    }

    /// Every sound that played from this bank goes back to the built-in one.
    static func forget(_ bank: String) {
        let all = (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        defaults.set(all.filter { $0.value != bank }, forKey: key)
    }
}

/// Downloaded banks: Application Support/SoundBanks/<id>.sf2, kept out of
/// backups. A file is only moved here after its size and sha256 check out.
nonisolated enum SoundBankFiles {
    static var directory: URL {
        var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundBanks", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? dir.setResourceValues(v)
        }
        return dir
    }

    static func file(for id: String) -> URL { directory.appendingPathComponent("\(id).sf2") }

    static func installed(_ id: String) -> URL? {
        let f = file(for: id)
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    /// Where the cut copies of banks are kept (SoundFontSplit). Caches: a
    /// copy is made again in a moment when it is gone.
    static var splits: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SoundBankSplits", isDirectory: true)
    }

    /// Deletes a bank's file and the copies cut from it. The copies share the
    /// bank's samples on disk, so its room isn't free while one is left.
    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(for: id))
        SoundFontSplit.removeCopies(of: id, in: splits)
    }
}
