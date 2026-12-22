import Foundation

// The synced records, exactly as contract/schema/records.schema.json describes
// them. Change the contract first, then the Go types, then these.

nonisolated enum Wire {
    static let settingsID = "00000000-0000-0000-0000-000000000000"
    static let categories = ["scale", "arpeggio", "lip_trill", "siren", "sustain", "staccato", "grit", "other"]
    static let kinds = ["quick", "giggable", "full", "custom"]

    /// "lip_trill" reads as "Lip Trill".
    static func categoryName(_ category: String) -> String {
        category.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func formatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }

    /// Now, cut to whole milliseconds so it survives the trip through JSON.
    static func now() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(formatter().string(from: date))
        }
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            let s = try c.decode(String.self)
            if let date = formatter().date(from: s) { return date }
            let plain = ISO8601DateFormatter()
            if let date = plain.date(from: s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an RFC 3339 time: \(s)")
        }
        return d
    }
}

/// Every synced record has an id and the time it last changed.
nonisolated protocol Record: Codable, Identifiable, Equatable, Sendable {
    var id: String { get }
    var updatedAt: Date { get set }
    var deletedAt: Date? { get set }
}

nonisolated struct Pack: Record, Hashable {
    var id: String
    var updatedAt: Date
    var deletedAt: Date?
    var name: String
    var color: String?
    var sort: Int
    /// Set by the server on pull; it ignores them on push. Nil on a pack made
    /// here and not yet synced, which is the singer's own.
    var ownerID: String?
    var ownerName: String?
    /// The owner offers it in Discover, free.
    var shared = false

    enum CodingKeys: String, CodingKey {
        case id, name, color, sort, shared
        case updatedAt = "updated_at", deletedAt = "deleted_at", ownerID = "owner_id", ownerName = "owner_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        sort = try c.decodeIfPresent(Int.self, forKey: .sort) ?? 0
        ownerID = try c.decodeIfPresent(String.self, forKey: .ownerID)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)
        // Packs saved before sharing existed don't have it.
        shared = try c.decodeIfPresent(Bool.self, forKey: .shared) ?? false
    }

    init(id: String = UUID().uuidString.lowercased(), name: String, color: String? = nil, sort: Int = 0) {
        self.id = id
        self.updatedAt = Wire.now()
        self.name = name
        self.color = color
        self.sort = sort
    }

    /// Whether the singer with this user ID owns it. Unsynced packs are theirs.
    func isOwned(by userID: String?) -> Bool { ownerID == nil || ownerID == userID }
}

extension Routine {
    static let maxDescription = 280

    /// A description as the wire wants it: trimmed, cut to 280 characters, nil when empty.
    static func cleanDescription(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(maxDescription))
    }
}

nonisolated struct Step: Codable, Equatable, Hashable, Sendable {
    var exerciseID: String
    var repeatCount: Int?
    var restSeconds: Double?
    var tempoBPM: Double?
    var ladderStart: Int?
    var ladderEnd: Int?

    var repeats: Int { max(1, repeatCount ?? 1) }

    init(exerciseID: String, repeatCount: Int? = 1, restSeconds: Double? = 0) {
        self.exerciseID = exerciseID
        self.repeatCount = repeatCount
        self.restSeconds = restSeconds
    }

    enum CodingKeys: String, CodingKey {
        case exerciseID = "exercise_id", repeatCount = "repeat_count", restSeconds = "rest_seconds"
        case tempoBPM = "tempo_bpm", ladderStart = "ladder_start", ladderEnd = "ladder_end"
    }
}

nonisolated struct Routine: Record, Hashable {
    var id: String
    var updatedAt: Date
    var deletedAt: Date?
    var packID: String?
    var name: String
    /// One or two plain sentences, at most 280 characters; nil when empty.
    var description: String?
    var kind: String
    var targetMinutes: Double?
    var widgetPinned: Bool
    var sort: Int
    var origin: String?
    var steps: [Step]

    enum CodingKeys: String, CodingKey {
        case id, name, description, kind, sort, origin, steps
        case updatedAt = "updated_at", deletedAt = "deleted_at", packID = "pack_id"
        case targetMinutes = "target_minutes", widgetPinned = "widget_pinned"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        packID = try c.decodeIfPresent(String.self, forKey: .packID)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        kind = try c.decode(String.self, forKey: .kind)
        targetMinutes = try c.decodeIfPresent(Double.self, forKey: .targetMinutes)
        widgetPinned = try c.decodeIfPresent(Bool.self, forKey: .widgetPinned) ?? false
        sort = try c.decodeIfPresent(Int.self, forKey: .sort) ?? 0
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        steps = try c.decodeIfPresent([Step].self, forKey: .steps) ?? []
    }

    init(id: String = UUID().uuidString.lowercased(), name: String, kind: String = "custom", packID: String? = nil,
         steps: [Step] = [], sort: Int = 0) {
        self.id = id
        self.updatedAt = Wire.now()
        self.name = name
        self.kind = kind
        self.packID = packID
        self.steps = steps
        self.sort = sort
        self.widgetPinned = false
        self.origin = "user"
    }
}

nonisolated struct Note: Codable, Equatable, Hashable, Sendable {
    /// Semitones above the key's root; nil is a rest.
    var offset: Int?
    var beats: Double

    enum CodingKeys: String, CodingKey { case offset, beats }

    init(offset: Int?, beats: Double) {
        self.offset = offset
        self.beats = beats
    }

    // offset is required on the wire but may be null, so encode it explicitly.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let offset { try c.encode(offset, forKey: .offset) } else { try c.encodeNil(forKey: .offset) }
        try c.encode(beats, forKey: .beats)
    }
}

nonisolated struct Ladder: Codable, Equatable, Hashable, Sendable {
    var start: Int
    var end: Int
    var step: Int
    var direction: String
}

nonisolated struct Pattern: Codable, Equatable, Hashable, Sendable {
    var notes: [Note]
    var tempoBPM: Double
    var ladder: Ladder
    var countIn: Int?
    var prelude: String?
    var preludeBeats: Double?
    var restBeats: Double?
    var gate: Double?

    enum CodingKeys: String, CodingKey {
        case notes, ladder, prelude, gate
        case tempoBPM = "tempo_bpm", countIn = "count_in", preludeBeats = "prelude_beats", restBeats = "rest_beats"
    }
}

nonisolated struct Cue: Codable, Equatable, Hashable, Sendable {
    var text: String
    var audioSHA256: String?
    var audioMS: Int?

    enum CodingKeys: String, CodingKey {
        case text, audioSHA256 = "audio_sha256", audioMS = "audio_ms"
    }
}

/// One audio or video file an exercise plays (contract/README.md "Exercise parts").
nonisolated struct Media: Codable, Equatable, Hashable, Sendable {
    var sha256: String
    /// "audio" or "video".
    var kind: String
    /// "audio/mp4" or "video/mp4".
    var contentType: String
    var sizeBytes: Int64
    var durationMS: Int
    /// The file's original name, for display.
    var name: String?

    var isVideo: Bool { kind == "video" }
    var seconds: Double { Double(durationMS) / 1000 }

    enum CodingKeys: String, CodingKey {
        case sha256, kind, name
        case contentType = "content_type", sizeBytes = "size_bytes", durationMS = "duration_ms"
    }
}

/// Text the player shows, and reads aloud when asked.
nonisolated struct Instructions: Codable, Equatable, Hashable, Sendable {
    static let maxText = 1000
    var text: String
    var readAloud: Bool

    init(text: String, readAloud: Bool = false) {
        self.text = text
        self.readAloud = readAloud
    }

    enum CodingKeys: String, CodingKey { case text, readAloud = "read_aloud" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        readAloud = try c.decodeIfPresent(Bool.self, forKey: .readAloud) ?? false
    }
}

/// Any mix of a pattern, media and instructions, with at least one.
nonisolated struct Exercise: Record, Hashable {
    var id: String
    var updatedAt: Date
    var deletedAt: Date?
    var name: String
    var category: String
    var tags: [String]?
    var instrumentID: String
    var origin: String?
    /// The piano ladder; nil when the exercise has none.
    var pattern: Pattern?
    var media: Media?
    var instructions: Instructions?
    var cue: Cue

    init(id: String, updatedAt: Date, deletedAt: Date? = nil, name: String, category: String, tags: [String]?,
         instrumentID: String, origin: String?, pattern: Pattern?, media: Media? = nil, instructions: Instructions? = nil, cue: Cue) {
        self.id = id
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.name = name
        self.category = category
        self.tags = tags
        self.instrumentID = instrumentID
        self.origin = origin
        self.pattern = pattern
        self.media = media
        self.instructions = instructions
        self.cue = cue
    }

    /// Only instructions: the player waits on it until the singer moves on.
    var isTextOnly: Bool { instructions != nil && pattern == nil && media == nil }

    enum CodingKeys: String, CodingKey {
        case id, name, category, tags, origin, pattern, media, instructions, cue
        case updatedAt = "updated_at", deletedAt = "deleted_at", instrumentID = "instrument_id"
    }
}

nonisolated struct Settings: Record {
    var id: String = Wire.settingsID
    var updatedAt: Date = .distantPast
    var deletedAt: Date?
    var vocalLow: Int = 45
    var vocalHigh: Int = 71
    var voiceID: String?
    var speechRate: Double? = 0.5

    enum CodingKeys: String, CodingKey {
        case id
        case updatedAt = "updated_at", deletedAt = "deleted_at", vocalLow = "vocal_low", vocalHigh = "vocal_high"
        case voiceID = "voice_id", speechRate = "speech_rate"
    }
}

/// The body of a push, and most of a pull.
nonisolated struct Changes: Codable, Sendable, Equatable {
    var packs: [Pack] = []
    var routines: [Routine] = []
    var exercises: [Exercise] = []
    var settings: [Settings] = []

    var isEmpty: Bool { packs.isEmpty && routines.isEmpty && exercises.isEmpty && settings.isEmpty }
    var count: Int { packs.count + routines.count + exercises.count + settings.count }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        packs = try c.decodeIfPresent([Pack].self, forKey: .packs) ?? []
        routines = try c.decodeIfPresent([Routine].self, forKey: .routines) ?? []
        exercises = try c.decodeIfPresent([Exercise].self, forKey: .exercises) ?? []
        settings = try c.decodeIfPresent([Settings].self, forKey: .settings) ?? []
    }
}

/// A shared pack as everyone sees it in Discover, with all it plays.
nonisolated struct DiscoverPack: Decodable, Sendable, Identifiable, Equatable {
    /// The listing's own ID, not the pack record's.
    var id: String
    /// The server's opaque name for the singer, the same on all their packs.
    var ownerKey: String
    var name: String
    var color: String?
    var ownerName: String?
    var updatedAt: Date
    var routines: [Routine]
    var exercises: [Exercise]

    enum CodingKeys: String, CodingKey {
        case id, name, color, routines, exercises, ownerKey = "owner_key", ownerName = "owner_name", updatedAt = "updated_at"
    }
}

nonisolated struct DiscoverResponse: Decodable, Sendable {
    var packs: [DiscoverPack]
}

nonisolated struct PullResponse: Decodable, Sendable {
    var changes: Changes
    var cursor: String
    var hasMore: Bool

    enum CodingKeys: String, CodingKey { case cursor, hasMore = "has_more" }

    init(from decoder: Decoder) throws {
        changes = try Changes(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try c.decode(String.self, forKey: .cursor)
        hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
    }
}

nonisolated struct PushResponse: Decodable, Sendable {
    struct Rejected: Decodable, Sendable {
        var type: String
        var id: String
        var reason: String
        var message: String?
    }
    var accepted: Int
    var rejected: [Rejected]
}

/// The seed library: contract/seed/library.json.
nonisolated struct Library: Decodable, Sendable {
    var version: Int
    var packs: [Pack]
    var routines: [Routine]
    var exercises: [Exercise]
}

nonisolated struct Instrument: Decodable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var gmProgram: Int

    enum CodingKeys: String, CodingKey { case id, name, gmProgram = "gm_program" }
}

nonisolated struct Template: Decodable, Sendable, Identifiable {
    var id: String
    var name: String
    var category: String
    var cue: String
    var pattern: Pattern
}

/// Where a GM program lives in a SoundFont bank.
nonisolated struct SoundBankPreset: Codable, Sendable, Hashable {
    var bank: Int
    var preset: Int
}

/// A SoundFont the singer can download (contract/README.md "Sound banks").
/// The bank built into the app is not one of these.
nonisolated struct SoundBank: Decodable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    /// What the bank sounds like and what to expect from it.
    var about: String? = nil
    var license: String
    var attribution: String
    var sizeBytes: Int64
    var sha256: String
    /// GM program number, as a string, to its preset.
    var presets: [String: SoundBankPreset]

    enum CodingKeys: String, CodingKey {
        case id, name, license, attribution, sha256, presets, sizeBytes = "size_bytes", about = "description"
    }

    func preset(for program: Int) -> SoundBankPreset? { presets[String(program)] }
}

nonisolated struct Catalog: Decodable, Sendable {
    var version: Int
    var instruments: [Instrument]
    var templates: [Template]
    var soundBanks: [SoundBank]

    enum CodingKeys: String, CodingKey { case version, instruments, templates, soundBanks = "sound_banks" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        instruments = try c.decode([Instrument].self, forKey: .instruments)
        templates = try c.decode([Template].self, forKey: .templates)
        soundBanks = try c.decodeIfPresent([SoundBank].self, forKey: .soundBanks) ?? []
    }
}
