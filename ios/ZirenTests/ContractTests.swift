import Foundation
import Testing
@testable import Ziren

private final class Marker {}

/// contract/, bundled into the test target by folder reference (see pack.yml).
func contractURL(_ path: String) throws -> URL {
    let root = try #require(Bundle(for: Marker.self).url(forResource: "contract", withExtension: nil), "contract/ is not in the test bundle")
    return root.appending(path: path)
}

private func files(in dir: String) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: contractURL(dir), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

struct ExpansionFixture: Decodable {
    struct Event: Decodable { var kind: String; var midi: Int; var start: Double; var beats: Double; var velocity: Int }
    var pattern: Pattern
    var keys: [Int]?
    var events: [Event]?
    var totalBeats: Double?
    var seconds: Double?
    var error: String?

    enum CodingKeys: String, CodingKey { case pattern, keys, events, error, seconds, totalBeats = "total_beats" }
}

@Suite struct ExpansionTests {
    @Test func matchesEveryFixture() throws {
        let fixtures = try files(in: "fixtures/expansion")
        #expect(!fixtures.isEmpty)
        for url in fixtures {
            let f = try JSONDecoder().decode(ExpansionFixture.self, from: Data(contentsOf: url))
            let name = url.lastPathComponent
            if let code = f.error {
                #expect(throws: (any Error).self, "\(name) should fail") { try f.pattern.expand() }
                do { _ = try f.pattern.expand() } catch { #expect(error.code == code, "\(name)") }
                continue
            }
            let x = try f.pattern.expand()
            #expect(x.keys == f.keys, "\(name) keys")
            let want = try #require(f.events)
            #expect(x.events.count == want.count, "\(name) event count")
            for (got, w) in zip(x.events, want) {
                #expect(got.kind.rawValue == w.kind && got.midi == w.midi && got.velocity == w.velocity, "\(name) \(got) vs \(w)")
                #expect(abs(got.start - w.start) < 1e-9 && abs(got.beats - w.beats) < 1e-9, "\(name) timing \(got) vs \(w)")
            }
            if let tb = f.totalBeats { #expect(abs(x.totalBeats - tb) < 1e-9, "\(name) total beats") }
            if let s = f.seconds { #expect(abs(x.seconds - s) < 1e-9, "\(name) seconds") }
        }
    }

    /// Preludes play as loud as the notes, so only their flag keeps them
    /// out of the sung range: fixture 03's fifths reach G3, its notes D3.
    @Test func sungRangeLeavesOutPreludes() throws {
        let url = try #require(try files(in: "fixtures/expansion").first { $0.lastPathComponent.hasPrefix("03_") })
        let f = try JSONDecoder().decode(ExpansionFixture.self, from: Data(contentsOf: url))
        let x = try f.pattern.expand()
        #expect(x.events.filter { $0.kind == .note }.allSatisfy { $0.velocity == 96 })
        #expect(f.pattern.sungRange() == 48...52)
    }

    @Test func noteNames() {
        #expect(Music.noteName(60) == "C4")
        #expect(Music.noteName(45) == "A2")
        #expect(Music.noteName(71) == "B4")
    }
}

@Suite struct SeedTests {
    func library() throws -> Library {
        try Wire.decoder().decode(Library.self, from: Data(contentsOf: contractURL("seed/library.json")))
    }

    @Test func libraryDecodesAndPlays() throws {
        let lib = try library()
        #expect(lib.routines.count == 4)
        #expect(lib.exercises.count == 14)
        let byID = Dictionary(uniqueKeysWithValues: lib.exercises.map { ($0.id, $0) })
        for e in lib.exercises {
            let p = try #require(e.pattern, "\(e.name) has no pattern")
            #expect(throws: Never.self) { try p.expand() }
        }
        for r in lib.routines {
            for s in r.steps { #expect(byID[s.exerciseID] != nil, "\(r.name) points at a missing exercise") }
            let minutes = Estimate.routineSeconds(r, exercises: byID) / 60
            let target = try #require(r.targetMinutes)
            #expect(abs(minutes - target) / target <= 0.15, "\(r.name) runs \(minutes) min, target \(target)")
        }
    }

    @Test func libraryRoundTrips() throws {
        let lib = try library()
        let c = { var c = Changes(); c.packs = lib.packs; c.routines = lib.routines; c.exercises = lib.exercises; return c }()
        let again = try Wire.decoder().decode(Changes.self, from: Wire.encoder().encode(c))
        #expect(again == c)
        let json = String(decoding: try Wire.encoder().encode(c.exercises[0]), as: UTF8.self)
        #expect(json.contains("\"updated_at\":\"2026-12-18T00:00:00.000Z\""), "times go out with milliseconds: \(json)")
    }

    @Test func catalogDecodes() throws {
        let c = try Wire.decoder().decode(Catalog.self, from: Data(contentsOf: contractURL("seed/catalog.json")))
        #expect(c.instruments.contains { $0.id == "piano" })
        for t in c.templates { #expect(throws: Never.self) { try t.pattern.expand() } }
    }
}

@Suite struct SyncWireTests {
    /// Every record in the sync fixtures is something the app must be able to read.
    @Test func fixturesDecode() throws {
        for url in try files(in: "fixtures/sync") {
            let obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            for step in obj["steps"] as? [[String: Any]] ?? [] {
                guard let push = step["push"] else { continue }
                let data = try JSONSerialization.data(withJSONObject: push)
                let c = try Wire.decoder().decode(Changes.self, from: data)
                #expect(c.count > 0, "\(url.lastPathComponent)")
            }
        }
    }

    /// Packs carry their owner; routines carry a description, sent only when set.
    @Test func ownersAndDescriptions() throws {
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: contractURL("fixtures/sync/04_pack_owners.json"))) as? [String: Any])
        let steps = try #require(obj["steps"] as? [[String: Any]])
        let c = try Wire.decoder().decode(Changes.self, from: JSONSerialization.data(withJSONObject: try #require(steps[0]["push"])))
        let p = try #require(c.packs.first)
        #expect(p.ownerID == "99999999-9999-4999-8999-999999999999" && p.ownerName == "Someone else")
        #expect(p.shared)
        let now = Date()
        #expect(UpdatedLine.label(now.addingTimeInterval(-10), now: now) == "Updated just now")
        #expect(UpdatedLine.label(now.addingTimeInterval(-3 * 3600), now: now).hasPrefix("Updated 3 hr"))
        let old = try Wire.decoder().decode(Pack.self, from: Data(#"{"id":"77777777-7777-4777-8777-777777777777","updated_at":"2026-12-04T08:00:00.000Z","name":"Old","sort":0}"#.utf8))
        #expect(!old.shared, "packs saved before sharing decode as private")
        // A price from an older build is dropped: packs are free.
        let priced = try Wire.decoder().decode(Pack.self, from: Data(#"{"id":"77777777-7777-4777-8777-777777777777","updated_at":"2026-12-04T08:00:00.000Z","name":"Tour","sort":0,"shared":true,"price_cents":299}"#.utf8))
        let sent = String(decoding: try Wire.encoder().encode(priced), as: UTF8.self)
        #expect(priced.shared && sent.contains("\"shared\":true") && !sent.contains("price"), "\(sent)")
        #expect(!p.isOwned(by: "11111111-1111-4111-8111-111111111111"))
        #expect(Pack(name: "Mine").isOwned(by: "11111111-1111-4111-8111-111111111111"))
        #expect(c.routines[0].description == "Five easy minutes in the green room.")
        #expect((c.routines[1].description?.count ?? 0) > Routine.maxDescription)
        let json = String(decoding: try Wire.encoder().encode(Routine(name: "x")), as: UTF8.self)
        #expect(!json.contains("description"), "an empty description is left out: \(json)")
        #expect(Routine.cleanDescription("  ") == nil)
        #expect(Routine.cleanDescription(String(repeating: "a", count: 300))?.count == 280)
    }
}

@Suite @MainActor struct StoreTests {
    func store() throws -> LibraryStore {
        let lib = try Wire.decoder().decode(Library.self, from: Data(contentsOf: contractURL("seed/library.json")))
        return LibraryStore(url: nil, seed: lib)
    }

    @Test func seedStartsClean() throws {
        let s = try store()
        #expect(s.routines.count == 4)
        #expect(s.dirtyChanges().isEmpty)
    }

    @Test func newerLocalEditSurvivesPull() throws {
        let s = try store()
        var r = try #require(s.routines.first)
        let serverCopy = r
        r.name = "Mine"
        s.save(r)
        var c = Changes()
        c.routines = [serverCopy] // older than the local edit
        s.applyPulled(c, cursor: "5")
        #expect(s.routine(r.id)?.name == "Mine")
        #expect(s.dirtyChanges().routines.count == 1)
        #expect(s.cursor == "5")
    }

    @Test func newerServerCopyWins() throws {
        let s = try store()
        var r = try #require(s.routines.first)
        r.name = "Mine"
        s.save(r)
        var server = r
        server.name = "From Claude"
        server.updatedAt = Date().addingTimeInterval(60)
        var c = Changes()
        c.routines = [server]
        s.applyPulled(c, cursor: nil)
        #expect(s.routine(r.id)?.name == "From Claude")
        #expect(s.dirtyChanges().isEmpty)
    }

    @Test func pushClearsOnlyWhatWasSent() throws {
        let s = try store()
        var r = try #require(s.routines.first)
        r.name = "One"
        s.save(r)
        let sent = s.dirtyChanges()
        r.name = "Two"
        s.save(r) // edited again while the push was in flight
        s.markPushed(sent)
        #expect(s.dirtyChanges().routines.first?.name == "Two")
    }

    @Test func deletingTheAccountKeepsTheLibrary() throws {
        let s = try store()
        let user = "11111111-1111-4111-8111-111111111111"
        var pack = try #require(s.livePacks.first)
        pack.ownerID = user
        var pulled = Changes()
        pulled.packs = [pack]
        s.applyPulled(pulled, cursor: "9")
        let seeded = try #require(s.routines.first)
        var mine = seeded
        mine.name = "Mine"
        s.save(mine)
        s.markPushed(s.dirtyChanges())

        s.detach(from: user)
        #expect(s.cursor == nil)
        #expect(s.routines.count == 4 && s.routine(seeded.id)?.name == "Mine")
        #expect(s.packs[pack.id]?.isOwned(by: nil) == true)
        let c = s.dirtyChanges()
        #expect(c.packs.count == 1 && c.routines.count == 4 && c.exercises.count == 14)

        // A new account pulls its seed first; the singer's edit must win.
        var seed = Changes()
        seed.routines = [seeded]
        s.applyPulled(seed, cursor: "20")
        #expect(s.routine(seeded.id)?.name == "Mine")
        #expect(s.dirtyChanges().routines.contains { $0.name == "Mine" })
    }

    @Test func deleteIsATombstone() throws {
        let s = try store()
        let r = try #require(s.routines.first)
        s.delete(routine: r.id)
        #expect(s.routine(r.id) == nil)
        #expect(s.dirtyChanges().routines.first?.deletedAt != nil)
    }
}

@Suite struct SoundTests {
    @Test func rendersEveryInstrument() throws {
        let p = Pattern(notes: [Note(offset: 0, beats: 1), Note(offset: nil, beats: 0.5), Note(offset: 7, beats: 1)], tempoBPM: 120,
                        ladder: Ladder(start: 48, end: 50, step: 1, direction: "up"), countIn: 2, prelude: "triad", preludeBeats: 1)
        let x = try p.expand()
        for inst in ["piano", "electric_piano", "soft_synth", "organ", "guitar", "unknown"] {
            let s = Synth.render(x, instrument: inst)
            #expect(s.count >= Int(x.seconds * Synth.sampleRate), "\(inst)")
            let peak = s.map(abs).max() ?? 0
            #expect(peak > 0.01 && peak <= 1, "\(inst) peak \(peak)")
        }
    }
}

@Suite struct PitchTests {
    private func sine(_ hz: Double, seconds: Double = 0.2, rate: Double = 48_000) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(0.3 * sin(2 * Double.pi * hz * Double($0) / rate)) }
    }

    @Test func frequencyToNote() {
        #expect(Music.midi(frequency: 440).note == 69)
        #expect(Music.midi(frequency: 261.63).note == 60)
        let flat = Music.midi(frequency: 440 * pow(2, -0.2 / 12))
        #expect(flat.note == 69 && abs(flat.cents + 20) < 0.5)
    }

    @Test func findsSinePitch() throws {
        for hz in [82.41, 110.0, 220.0, 440.0, 880.0] {
            let f = try #require(Pitch.detect(sine(hz), sampleRate: 48_000), "\(hz) Hz")
            #expect(abs(f - hz) / hz < 0.01, "\(hz) Hz read as \(f)")
        }
    }

    @Test func findsPianoPitch() throws {
        for midi in [40, 52, 60, 72, 79] {
            let s = Array(Synth.tone(midi, seconds: 0.5).prefix(Int(0.3 * Synth.sampleRate)))
            let f = try #require(Pitch.detect(s, sampleRate: Synth.sampleRate), "midi \(midi)")
            #expect(Music.midi(frequency: f).note == midi, "midi \(midi) read as \(f) Hz")
        }
    }

    @Test func silenceHasNoPitch() {
        #expect(Pitch.detect([Float](repeating: 0, count: 9_600), sampleRate: 48_000) == nil)
        #expect(Pitch.detect(sine(220).map { $0 * 0.001 }, sampleRate: 48_000) == nil)
    }

    @Test func steadyNoteNeedsAgreement() {
        var tracker = Pitch.Tracker(needed: 3)
        #expect(tracker.add(45) == nil)
        #expect(tracker.add(45) == nil)
        #expect(tracker.add(45) == 45)
        #expect(tracker.add(46) == nil)
        #expect(tracker.add(nil) == nil)
        #expect(tracker.add(46) == nil)
    }
}

@Suite struct VoiceTests {
    @Test func siriComesFirst() {
        let voices = [
            VoiceInfo(id: "com.apple.voice.compact.en-US.Samantha", name: "Samantha", language: "en-US", quality: 1),
            VoiceInfo(id: "com.apple.voice.premium.en-US.Zoe", name: "Zoe", language: "en-US", quality: 3),
            VoiceInfo(id: "com.apple.ttsbundle.siri_Nicky_en-US_compact", name: "Siri Voice 4", language: "en-US", quality: 2),
            VoiceInfo(id: "com.apple.voice.premium.fr-FR.Thomas", name: "Thomas", language: "fr-FR", quality: 3),
        ]
        #expect(VoiceInfo.best(voices, preferring: "en-US")?.name == "Siri Voice 4")
        #expect(VoiceInfo.best(voices.filter { !$0.isSiri }, preferring: "en-US")?.name == "Zoe")
        #expect(VoiceInfo.best(voices.filter { $0.language == "fr-FR" }, preferring: "en-US")?.name == "Thomas")
    }
}

@Suite struct DiscoverTests {
    @Test func readsTheList() throws {
        let r = try Wire.decoder().decode(DiscoverResponse.self, from: Data(contentsOf: contractURL("fixtures/discover/list.json")))
        #expect(r.packs.map(\.name) == ["Rock gig", "Vocal Warmups v12"])
        #expect(r.packs[0].ownerName == "Bea" && r.packs[1].ownerName == nil)
        #expect(r.packs[0].ownerKey == "a1b2c3d4e5f60718293a4b5c6d7e8f90")
        #expect(r.packs[0].routines[0].steps[0].exerciseID == r.packs[0].exercises[0].id)
        #expect(r.packs[0].exercises[0].media?.isVideo == true)
    }

    @Test @MainActor func blockingHidesAllOfASingersPacksUntilUnblocked() throws {
        let packs = try Wire.decoder().decode(DiscoverResponse.self, from: Data(contentsOf: contractURL("fixtures/discover/list.json"))).packs
        var second = packs[0]
        second.id = "another"
        let list = packs + [second]
        let defaults = try #require(UserDefaults(suiteName: "BlockedSingersTests"))
        defaults.removePersistentDomain(forName: "BlockedSingersTests")
        let blocked = BlockedSingers(defaults: defaults)
        #expect(blocked.visible(list) == list)
        blocked.block(packs[0])
        blocked.block(second)
        #expect(blocked.visible(list) == [packs[1]])
        // It is remembered, with the name to unblock by, once per singer.
        let reopened = BlockedSingers(defaults: defaults)
        #expect(reopened.singers.map(\.name) == ["Bea"])
        reopened.unblock(packs[0].ownerKey)
        #expect(BlockedSingers(defaults: defaults).visible(list) == list)
    }
}
