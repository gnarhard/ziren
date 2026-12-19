import CryptoKit
import Foundation
import Testing
@testable import Ziren

/// A tiny SoundFont made at test time: one looped 440 Hz sine, played by a
/// preset at each GM program asked for. Small enough to build in memory, and
/// enough to prove the sampler path: pitch, timing, loops and fallback.
///
/// With `layers` above 1 the instrument has a zone for every key in each of
/// that many velocity layers, as a big sampled piano does: 3 layers is 384
/// zones, more than Apple's sampler keeps.
enum TestSoundFont {
    static func make(programs: [Int] = [0, 4, 16, 24, 89], layers: Int = 1) throws -> URL {
        let name = "test-\(programs.map(String.init).joined(separator: "-"))\(layers > 1 ? "-l\(layers)" : "").sf2"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data(programs: programs, layers: layers).write(to: url)
        return url
    }

    static func data(programs: [Int], layers: Int = 1) -> Data {
        // 440 Hz at 44 kHz is exactly 100 frames a cycle, so the loop is seamless.
        let rate = 44_000, length = 8_800, loopStart = 4_400
        var smpl = Data()
        for i in 0..<length {
            let v = Int16(12_000 * sin(2 * Double.pi * Double(i) / 100))
            smpl.le(UInt16(bitPattern: v))
        }
        for _ in 0..<46 { smpl.le(UInt16(0)) }

        var phdr = Data(), pbag = Data(), pgen = Data()
        for (i, p) in programs.enumerated() {
            phdr.name("P\(p)"); phdr.le(UInt16(p)); phdr.le(UInt16(0)); phdr.le(UInt16(i))
            phdr.le(UInt32(0)); phdr.le(UInt32(0)); phdr.le(UInt32(0))
            pbag.le(UInt16(i)); pbag.le(UInt16(0))
            pgen.le(UInt16(41)); pgen.le(UInt16(0)) // instrument 0
        }
        phdr.name("EOP"); phdr.le(UInt16(0)); phdr.le(UInt16(0)); phdr.le(UInt16(programs.count))
        phdr.le(UInt32(0)); phdr.le(UInt32(0)); phdr.le(UInt32(0))
        pbag.le(UInt16(programs.count)); pbag.le(UInt16(0))
        pgen.le(UInt32(0))
        let pmod = Data(count: 10)

        var inst = Data(), ibag = Data(), igen = Data()
        inst.name("Sine"); inst.le(UInt16(0))
        var zones = 0
        for key in 0..<(layers > 1 ? 128 : 1) {
            for layer in 0..<layers {
                ibag.le(UInt16(igen.count / 4)); ibag.le(UInt16(0))
                if layers > 1 {
                    igen.le(UInt16(43)); igen.append(UInt8(key)); igen.append(UInt8(key)) // keyRange, first
                    igen.le(UInt16(44)); igen.append(UInt8(layer * 128 / layers)); igen.append(UInt8((layer + 1) * 128 / layers - 1)) // velRange
                }
                igen.le(UInt16(54)); igen.le(UInt16(1)) // sampleModes: loop
                igen.le(UInt16(53)); igen.le(UInt16(0)) // sampleID 0, last
                zones += 1
            }
        }
        inst.name("EOI"); inst.le(UInt16(zones))
        ibag.le(UInt16(igen.count / 4)); ibag.le(UInt16(0))
        igen.le(UInt32(0))
        let imod = Data(count: 10)

        var shdr = Data()
        shdr.name("Sine"); shdr.le(UInt32(0)); shdr.le(UInt32(length)); shdr.le(UInt32(loopStart)); shdr.le(UInt32(length))
        shdr.le(UInt32(rate)); shdr.append(69); shdr.append(0); shdr.le(UInt16(0)); shdr.le(UInt16(1))
        shdr.name("EOS"); shdr.append(Data(count: 26))

        var info = Data()
        info.chunk("ifil", { var d = Data(); d.le(UInt16(2)); d.le(UInt16(1)); return d }())
        info.chunk("isng", Data("EMU8000\0".utf8))
        info.chunk("INAM", Data("Ziren test\0\0".utf8))
        var pdta = Data()
        for (id, d) in [("phdr", phdr), ("pbag", pbag), ("pmod", pmod), ("pgen", pgen), ("inst", inst),
                        ("ibag", ibag), ("imod", imod), ("igen", igen), ("shdr", shdr)] { pdta.chunk(id, d) }
        var body = Data("sfbk".utf8)
        body.list("INFO", info)
        body.list("sdta", { var d = Data(); d.chunk("smpl", smpl); return d }())
        body.list("pdta", pdta)
        var out = Data()
        out.chunk("RIFF", body)
        return out
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func name(_ s: String) {
        var b = Array(s.utf8.prefix(19))
        b += [UInt8](repeating: 0, count: 20 - b.count)
        append(contentsOf: b)
    }
    mutating func chunk(_ id: String, _ d: Data) {
        append(Data(id.utf8)); le(UInt32(d.count)); append(d)
        if d.count % 2 == 1 { append(0) }
    }
    mutating func list(_ type: String, _ d: Data) {
        var inner = Data(type.utf8)
        inner.append(d)
        chunk("LIST", inner)
    }
}

private func rms(_ s: ArraySlice<Float>) -> Float {
    guard !s.isEmpty else { return 0 }
    return (s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot()
}

private func maxDiff(_ a: [Float], _ b: [Float]) -> Float {
    zip(a, b).reduce(0) { Swift.max($0, abs($1.0 - $1.1)) }
}

@Suite(.serialized) struct SampleBankTests {
    let x: Expansion
    init() throws {
        let p = Pattern(notes: [Note(offset: 0, beats: 1), Note(offset: nil, beats: 0.5), Note(offset: 7, beats: 1)], tempoBPM: 120,
                        ladder: Ladder(start: 48, end: 50, step: 1, direction: "up"), countIn: 2, prelude: "triad", preludeBeats: 1)
        x = try p.expand()
    }

    private func source(_ url: URL, program: Int = 0) -> Sound.Source {
        Sound.Source(bankID: "test", url: url, preset: SoundBankPreset(bank: 0, preset: program))
    }

    @Test func usesCatalogPrograms() {
        #expect(Sound.program(for: "piano") == 0)
        #expect(Sound.program(for: "electric_piano") == 4)
        #expect(Sound.program(for: "soft_synth") == 89)
        #expect(Sound.program(for: "unknown") == 0)
    }

    @Test func choosesBanksInOrder() throws {
        let catalog = try #require(Sound.catalog)
        let bank = try #require(catalog.soundBanks.first)
        let file = URL(fileURLWithPath: "/tmp/x.sf2"), builtin = URL(fileURLWithPath: "/tmp/b.sf2")
        // Chosen and downloaded: that bank, then the built-in one.
        var s = Sound.sources(for: "organ", chosen: bank.id, installed: { _ in file }, builtin: builtin)
        #expect(s.map(\.bankID) == [bank.id, Sound.builtinID])
        #expect(s[0].preset == bank.preset(for: 16))
        // Not downloaded: built-in only.
        s = Sound.sources(for: "organ", chosen: bank.id, installed: { _ in nil }, builtin: builtin)
        #expect(s.map(\.bankID) == [Sound.builtinID])
        // The bank lacks the sound: skipped.
        var lacking = bank
        lacking.presets = [:]
        s = Sound.sources(for: "organ", chosen: bank.id, banks: [lacking], installed: { _ in file }, builtin: nil)
        #expect(s.isEmpty)
    }

    @Test func fallsBackWithoutBank() async throws {
        for sources in [[], [source(URL(fileURLWithPath: "/nonexistent.sf2"))], [source(try TestSoundFont.make(programs: [0]), program: 16)]] {
            let s = await Sound.render(x, instrument: "piano", sources: sources)
            #expect(s == Synth.render(x, instrument: "piano"))
        }
        let t = await Sound.tone(60, seconds: 0.5, sources: [source(URL(fileURLWithPath: "/nonexistent.sf2"))])
        #expect(t == Synth.tone(60, seconds: 0.5))
    }

    @Test func playsFromTheBank() async throws {
        let url = try TestSoundFont.make()
        for program in [0, 4, 16, 24, 89] {
            let s = await Sound.render(x, instrument: "piano", sources: [source(url, program: program)])
            #expect(s != Synth.render(x, instrument: "piano"), "program \(program) fell back")
            #expect(s.count >= Int((x.seconds + SampleBank.tail) * Synth.sampleRate) - 1)
            let peak = s.map(abs).max() ?? 0
            #expect(peak > 0.01 && peak <= 1, "program \(program) peak \(peak)")
        }
    }

    @Test func notesStartOnTheirFrame() async throws {
        let url = try TestSoundFont.make()
        let p = Pattern(notes: [Note(offset: 0, beats: 1)], tempoBPM: 60, ladder: Ladder(start: 69, end: 69, step: 1, direction: "up"))
        let x = try p.expand()
        let bank = SampleBank(url: url)
        let s = try #require(await bank.render(x, preset: SoundBankPreset(bank: 0, preset: 0)))
        let rate = Synth.sampleRate
        let start = Int(x.seconds(beats: x.events[0].start) * rate)
        #expect(rms(s[max(0, start - 600)..<start]) < 0.001, "sound before the note")
        #expect(rms(s[start..<start + 2_000]) > 0.01, "no sound at the note")
    }

    @Test func sustainedNoteHolds() async throws {
        let url = try TestSoundFont.make()
        let p = Pattern(notes: [Note(offset: 0, beats: 8)], tempoBPM: 60, ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"))
        let x = try p.expand()
        for program in [16, 89] {
            let s = try #require(await SampleBank(url: url).render(x, preset: SoundBankPreset(bank: 0, preset: program)))
            let rate = Int(Synth.sampleRate)
            let early = rms(s[rate / 2..<rate * 3 / 2]), late = rms(s[rate * 7..<rate * 8])
            #expect(late > early * 0.25, "program \(program): \(late) vs \(early)")
        }
    }

    @Test func rendersAreRepeatable() async throws {
        let bank = SampleBank(url: try TestSoundFont.make())
        let a = try #require(await bank.render(x, preset: SoundBankPreset(bank: 0, preset: 0)))
        _ = await bank.tone(72, seconds: 3, preset: SoundBankPreset(bank: 0, preset: 16))
        let b = try #require(await bank.render(x, preset: SoundBankPreset(bank: 0, preset: 0)))
        #expect(a.count == b.count)
        #expect(maxDiff(a, b) < 1e-3)
    }

    @Test func concurrentRendersMatch() async throws {
        let url = try TestSoundFont.make()
        let sources = [source(url)]
        let serialA = await Sound.render(x, instrument: "piano", sources: sources)
        let serialB = await Sound.tone(60, seconds: 1.2, sources: sources)
        async let a = Sound.render(x, instrument: "piano", sources: sources)
        async let b = Sound.tone(60, seconds: 1.2, sources: sources)
        let (ra, rb) = await (a, b)
        #expect(ra.count == serialA.count && maxDiff(ra, serialA) < 1e-3)
        #expect(rb.count == serialB.count && maxDiff(rb, serialB) < 1e-3)
    }

    @Test func rendersQuickly() async throws {
        let url = try TestSoundFont.make()
        let p = Pattern(notes: [Note(offset: 0, beats: 1), Note(offset: 4, beats: 1), Note(offset: 7, beats: 2)], tempoBPM: 120,
                        ladder: Ladder(start: 48, end: 72, step: 1, direction: "up"))
        let x = try p.expand()
        #expect(x.seconds >= 30)
        let clock = ContinuousClock()
        let took = await clock.measure { _ = await Sound.render(x, instrument: "piano", sources: [source(url)]) }
        #expect(took < .seconds(5), "\(took)")
    }

    @Test func findsSampledPitch() async throws {
        let url = try TestSoundFont.make()
        for midi in [40, 52, 60, 72, 79] {
            let tone = await Sound.tone(midi, seconds: 0.5, sources: [source(url)])
            let s = Array(tone.prefix(Int(0.3 * Synth.sampleRate)))
            let f = try #require(Pitch.detect(s, sampleRate: Synth.sampleRate), "midi \(midi)")
            #expect(Music.midi(frequency: f).note == midi, "midi \(midi) read as \(f) Hz")
        }
    }

    /// Apple's sampler keeps 256 zones of a preset and plays silence for the
    /// rest: here, every key from 86 up. The preset is cut into parts, so
    /// every key sounds.
    @Test func playsPresetsOverTheSamplerLimit() async throws {
        let bank = SampleBank(url: try TestSoundFont.make(programs: [0], layers: 3))
        for midi in [24, 60, 84, 85, 86, 100, 120] {
            let s = try #require(await bank.tone(midi, seconds: 0.3, preset: SoundBankPreset(bank: 0, preset: 0)))
            #expect(rms(s.prefix(Int(0.3 * Synth.sampleRate))) > 0.01, "midi \(midi) is silent")
        }
    }

    @Test func cutsBigPresetsIntoParts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("splits-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        // Under the limit: left alone.
        #expect(SoundFontSplit.plan(for: try TestSoundFont.make(programs: [0]), bank: 0, preset: 0, in: dir) == nil)

        let url = try TestSoundFont.make(programs: [0], layers: 3)
        let plan = try #require(SoundFontSplit.plan(for: url, bank: 0, preset: 0, in: dir))
        // Three zones a key: 85 keys fit in a part.
        #expect(plan.keys == [0...84, 85...127])
        #expect(SoundFontSplit.plan(for: url, bank: 0, preset: 0, in: dir) == plan, "the copy is made once")
        // The parts are presets of the copy, and each now fits.
        #expect(SoundFontSplit.plan(for: plan.url, bank: 0, preset: 0, in: dir) == nil)
        #expect(SoundFontSplit.plan(for: plan.url, bank: 0, preset: 1, in: dir) == nil)
        // A preset the bank lacks, and a file that is no bank.
        #expect(SoundFontSplit.plan(for: url, bank: 0, preset: 5, in: dir) == nil)
        #expect(SoundFontSplit.plan(for: URL(fileURLWithPath: "/nonexistent.sf2"), bank: 0, preset: 0, in: dir) == nil)

        SoundFontSplit.removeCopies(of: url.deletingPathExtension().lastPathComponent, in: dir)
        #expect(!FileManager.default.fileExists(atPath: plan.url.path), "copies go with their bank")
    }

    /// The sampler can drop part of a note the first time it reads it from
    /// the file. A pass like that must not be the one that is kept.
    @Test func rerunsUntilTwoPassesAgree() {
        let clean: [Float] = [0.1, 0.2, 0.3]
        let dropped: [Float] = [0.1, 0, 0.3]
        func run(_ passes: [[Float]?], limit: Int = 4) -> (out: [Float]?, runs: Int) {
            var runs = 0
            let out = SampleBank.settled(limit: limit) {
                defer { runs += 1 }
                return runs < passes.count ? passes[runs] : passes.last ?? nil
            }
            return (out, runs)
        }
        // Two passes when the first is good.
        #expect(run([clean, clean]).out == clean)
        #expect(run([clean, clean]).runs == 2)
        // A third when the first dropped something.
        #expect(run([dropped, clean, clean]).out == clean)
        #expect(run([dropped, clean, clean]).runs == 3)
        // It gives up at the limit, with the last pass.
        #expect(run([dropped, clean, dropped, clean, clean]).out == clean)
        #expect(run([dropped, clean, dropped, clean, clean]).runs == 4)
        // A pass that fails after one worked leaves the one that worked.
        #expect(run([clean, nil]).out == clean)
        #expect(run([nil]).out == nil)
    }

    @Test func checksDownloads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bank-check.bin")
        try Data("ziren".utf8).write(to: url)
        let good = SHA256.hash(data: Data("ziren".utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(try SoundBankStore.check(url, size: 5, sha256: good))
        #expect(try !SoundBankStore.check(url, size: 5, sha256: String(repeating: "0", count: 64)), "sha256 mismatch must reject")
        #expect(try !SoundBankStore.check(url, size: 6, sha256: good), "size mismatch must reject")
    }

    @Test func installRejectsAMismatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bank-install.bin")
        try Data("not a bank".utf8).write(to: url)
        let bank = SoundBank(id: "test_bank", name: "Test", license: "MIT", attribution: "", sizeBytes: 10,
                             sha256: String(repeating: "a", count: 64), presets: [:])
        #expect(!SoundBankStore.install(url, as: bank))
        #expect(SoundBankFiles.installed("test_bank") == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path), "a bad download is thrown away")
    }

    @Test func removingABankResetsItsSounds() {
        SoundChoices.set("fluidr3_gm", for: "organ")
        SoundChoices.set("generaluser_gs", for: "piano")
        SoundChoices.forget("fluidr3_gm")
        #expect(SoundChoices.bank(for: "organ") == Sound.builtinID)
        #expect(SoundChoices.bank(for: "piano") == "generaluser_gs")
        SoundChoices.forget("generaluser_gs")
    }

    @Test func downloadFixtureMatchesCatalog() throws {
        struct Fixture: Decodable {
            var bank_id: String
            var response: API.SoundBankLink
        }
        let f = try Wire.decoder().decode(Fixture.self, from: Data(contentsOf: contractURL("fixtures/sound_banks/download.json")))
        let bank = try #require(Sound.catalog?.soundBanks.first { $0.id == f.bank_id })
        #expect(f.response.sha256 == bank.sha256 && f.response.sizeBytes == bank.sizeBytes)
    }

    @Test func catalogListsBanks() throws {
        let c = try Wire.decoder().decode(Catalog.self, from: Data(contentsOf: contractURL("seed/catalog.json")))
        #expect(!c.soundBanks.isEmpty)
        for b in c.soundBanks {
            #expect(b.sha256.count == 64 && b.sizeBytes > 0, "\(b.id)")
            #expect(!b.presets.isEmpty, "\(b.id) has no presets")
            let programs = Set(c.instruments.map { String($0.gmProgram) })
            for k in b.presets.keys { #expect(programs.contains(k), "\(b.id) maps program \(k), which no sound plays") }
        }
    }
}
