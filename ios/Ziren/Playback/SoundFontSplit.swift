import Foundation

/// Works round a limit in Apple's sampler. `AVAudioUnitSampler` keeps at most
/// 256 zones in one of its layers. A preset with more loads without an error,
/// and then the zones past the limit play silence, or read outside their
/// samples and crash. The full Salamander piano (960 zones) lost every note
/// from G#4 to E6 this way.
///
/// A preset over the limit first loses the zones no note can reach, then is
/// cut by key into parts of at most `limit` zones. Each part is one preset in
/// a copy of the bank, and `SampleBank` loads each into its own sampler and
/// sends every note to the part that holds its key. The copy is a clone: it
/// shares the bank's samples on disk and only its last list, the presets, is
/// rewritten, so it costs a few kilobytes.
nonisolated enum SoundFontSplit {
    /// The most zones one sampler is given.
    static let limit = 256
    /// Part of every copy's name. Raise it when the way parts are cut changes.
    static let version = 1

    /// A bank to load in place of the original: preset `i` on bank 0 plays `keys[i]`.
    struct Plan: Sendable, Equatable {
        var url: URL
        var keys: [ClosedRange<Int>]
    }

    /// The split copy for one preset of a bank, made on first use. Nil when
    /// the preset fits in one sampler as it is, or can't be split.
    static func plan(for source: URL, bank: Int, preset: Int, in directory: URL) -> Plan? {
        guard let file = try? FileHandle(forReadingFrom: source) else { return nil }
        defer { try? file.close() }
        guard let layout = Layout(file), let font = Font(file, layout),
              let cut = font.cut(bank: bank, preset: preset) else { return nil }
        let name = "\(source.deletingPathExtension().lastPathComponent).\(bank)-\(preset).\(layout.size).v\(version).sf2"
        let url = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard write(cut.presets, layout: layout, from: source, to: url) else { return nil }
        }
        return Plan(url: url, keys: cut.keys)
    }

    /// Deletes every copy made from this bank. A copy shares the bank's
    /// samples, so the space isn't free until the copies are gone too.
    static func removeCopies(of bankFile: String, in directory: URL) {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] where f.hasPrefix("\(bankFile).") {
            try? fm.removeItem(at: directory.appendingPathComponent(f))
        }
    }

    // MARK: The file

    /// Where the presets list sits. It must be the file's last chunk, as it
    /// is in every bank that follows the SoundFont layout, so that it can be
    /// rewritten without moving the samples.
    private struct Layout {
        var size: UInt64
        var presets: UInt64
        var presetsLength: Int

        init?(_ file: FileHandle) {
            guard let size = try? file.seekToEnd(), size < UInt64(UInt32.max),
                  let head = Self.read(file, at: 0, count: 12), head.count == 12,
                  head.prefix(4) == Data("RIFF".utf8), head.suffix(4) == Data("sfbk".utf8) else { return nil }
            let end = min(size, 8 + UInt64(head.u32(4)))
            var at: UInt64 = 12
            while at + 12 <= end {
                guard let h = Self.read(file, at: at, count: 12), h.count == 12 else { return nil }
                let length = UInt64(h.u32(4))
                if h.prefix(4) == Data("LIST".utf8), h.suffix(4) == Data("pdta".utf8) {
                    guard at + 8 + length == end, length < 64 << 20 else { return nil }
                    self.size = size
                    presets = at
                    presetsLength = Int(length) - 4
                    return
                }
                at += 8 + length + (length & 1)
            }
            return nil
        }

        static func read(_ file: FileHandle, at offset: UInt64, count: Int) -> Data? {
            guard (try? file.seek(toOffset: offset)) != nil else { return nil }
            return try? file.read(upToCount: count)
        }
    }

    private static func write(_ presets: Data, layout: Layout, from source: URL, to url: URL) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let draft = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).draft")
        defer { try? fm.removeItem(at: draft) }
        // A clone takes no room. Copying does the same on an iPhone's disk,
        // and elsewhere it is still right, only slower.
        if clonefile(source.path, draft.path, 0) != 0 {
            guard (try? fm.copyItem(at: source, to: draft)) != nil else { return false }
        }
        do {
            let out = try FileHandle(forUpdating: draft)
            defer { try? out.close() }
            try out.truncate(atOffset: layout.presets)
            try out.seek(toOffset: layout.presets)
            var list = Data("LIST".utf8)
            list.le(UInt32(presets.count + 4))
            list.append(Data("pdta".utf8))
            list.append(presets)
            try out.write(contentsOf: list)
            try out.seek(toOffset: 4)
            var riff = Data()
            riff.le(UInt32(layout.presets + UInt64(list.count) - 8))
            try out.write(contentsOf: riff)
            try out.synchronize()
        } catch {
            return false
        }
        var kept = draft
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? kept.setResourceValues(v)
        try? fm.removeItem(at: url)
        return (try? fm.moveItem(at: draft, to: url)) != nil
    }

    // MARK: Presets, instruments and zones

    private struct Zone {
        var generators: [(oper: UInt16, amount: UInt16)]
        /// Whole 10-byte modulator records.
        var modulators: Data

        func amount(_ oper: UInt16) -> UInt16? { generators.last { $0.oper == oper }?.amount }
        /// The keys or velocities the zone answers to, when it says.
        func range(_ oper: UInt16) -> ClosedRange<Int>? {
            guard let a = amount(oper) else { return nil }
            let lo = Int(a & 0xFF), hi = Int(a >> 8)
            return min(lo, hi)...max(lo, hi)
        }
    }

    private enum Generator {
        static let instrument: UInt16 = 41
        static let keyRange: UInt16 = 43
        static let velocityRange: UInt16 = 44
        static let sample: UInt16 = 53
    }

    /// One zone the sampler would make: an instrument zone with a sample,
    /// reached through one zone of the preset.
    private struct Unit {
        var presetZone: Int
        var zone: Int
        var keys: ClosedRange<Int>
    }

    private struct Font {
        var chunks: [String: Data] = [:]

        init?(_ file: FileHandle, _ layout: Layout) {
            guard let body = Layout.read(file, at: layout.presets + 12, count: layout.presetsLength),
                  body.count == layout.presetsLength else { return nil }
            var at = 0
            while at + 8 <= body.count {
                let id = String(decoding: body.subdata(in: at..<at + 4), as: UTF8.self)
                let length = Int(body.u32(at + 4))
                guard at + 8 + length <= body.count else { return nil }
                chunks[id] = body.subdata(in: at + 8..<at + 8 + length)
                at += 8 + length + (length & 1)
            }
            for (id, size) in Self.sizes {
                guard let c = chunks[id], c.count >= size, c.count % size == 0 else { return nil }
            }
        }

        static let sizes = ["phdr": 38, "pbag": 4, "pmod": 10, "pgen": 4, "inst": 22, "ibag": 4, "imod": 10, "igen": 4, "shdr": 46]

        private func count(_ id: String) -> Int { chunks[id]!.count / Self.sizes[id]! }
        private func record(_ id: String, _ i: Int) -> Data {
            let size = Self.sizes[id]!
            return chunks[id]!.subdata(in: i * size..<(i + 1) * size)
        }

        /// The zones of bags `first..<last`, read from a bag, generator and modulator chunk.
        private func zones(_ bag: String, _ gen: String, _ mod: String, _ first: Int, _ last: Int) -> [Zone]? {
            guard first <= last, last < count(bag) else { return nil }
            let bags = chunks[bag]!, gens = chunks[gen]!, mods = chunks[mod]!
            var out: [Zone] = []
            for b in first..<last {
                let g0 = Int(bags.u16(b * 4)), m0 = Int(bags.u16(b * 4 + 2))
                let g1 = Int(bags.u16(b * 4 + 4)), m1 = Int(bags.u16(b * 4 + 6))
                guard g0 <= g1, g1 * 4 <= gens.count, m0 <= m1, m1 * 10 <= mods.count else { return nil }
                out.append(Zone(generators: (g0..<g1).map { (gens.u16($0 * 4), gens.u16($0 * 4 + 2)) },
                                modulators: mods.subdata(in: m0 * 10..<m1 * 10)))
            }
            return out
        }

        /// The preset cut into parts of at most `limit` zones, as a new
        /// presets list and the keys each part plays. Nil when the preset is
        /// under the limit as it stands, or one key alone has more zones
        /// than fit.
        func cut(bank: Int, preset: Int) -> (presets: Data, keys: [ClosedRange<Int>])? {
            let presets = count("phdr") - 1, instruments = count("inst") - 1
            guard let p = (0..<presets).first(where: {
                let r = record("phdr", $0)
                return Int(r.u16(20)) == preset && Int(r.u16(22)) == bank
            }), let presetZones = zones("pbag", "pgen", "pmod", Int(record("phdr", p).u16(24)), Int(record("phdr", p + 1).u16(24)))
            else { return nil }

            // A zone without an instrument or a sample, when it comes first,
            // holds what the zones after it leave unsaid.
            func said(_ oper: UInt16, _ zone: Zone, _ first: Zone?, _ marker: UInt16) -> ClosedRange<Int> {
                zone.range(oper) ?? first.flatMap { $0.amount(marker) == nil ? $0.range(oper) : nil } ?? 0...127
            }
            var instrumentZones: [Int: [Zone]] = [:]
            var units: [Unit] = []
            // What the sampler counts: every zone with a sample, playable or not.
            var loaded = 0
            for (i, pz) in presetZones.enumerated() {
                guard let j = pz.amount(Generator.instrument).map(Int.init) else { continue }
                guard j < instruments else { return nil }
                if instrumentZones[j] == nil {
                    guard let z = zones("ibag", "igen", "imod", Int(record("inst", j).u16(20)), Int(record("inst", j + 1).u16(20))) else { return nil }
                    instrumentZones[j] = z
                }
                let all = instrumentZones[j]!
                let presetKeys = said(Generator.keyRange, pz, presetZones.first, Generator.instrument)
                let presetVelocities = said(Generator.velocityRange, pz, presetZones.first, Generator.instrument)
                for (k, z) in all.enumerated() where z.amount(Generator.sample) != nil {
                    loaded += 1
                    let keys = said(Generator.keyRange, z, all.first, Generator.sample).clamped(to: presetKeys)
                    let velocities = said(Generator.velocityRange, z, all.first, Generator.sample)
                    // A note sounds only inside both the preset zone's ranges and the instrument zone's.
                    guard presetKeys.overlaps(said(Generator.keyRange, z, all.first, Generator.sample)),
                          presetVelocities.overlaps(velocities) else { continue }
                    units.append(Unit(presetZone: i, zone: k, keys: keys))
                }
            }
            guard loaded > limit, !units.isEmpty else { return nil }

            // Walk up the keys, closing a part when the next key's zones won't fit.
            var parts: [(keys: ClosedRange<Int>, units: Set<Int>)] = []
            var low = 0
            var held = Set<Int>()
            for key in 0...127 {
                let here = Set(units.indices.filter { units[$0].keys.contains(key) })
                guard here.count <= limit else { return nil }
                if held.union(here).count > limit {
                    parts.append((low...key - 1, held))
                    low = key
                    held = here
                } else {
                    held.formUnion(here)
                }
            }
            parts.append((low...127, held))
            guard parts.count <= 128 else { return nil }

            // Each part is a preset: the original's zones, each pointing at a
            // copy of its instrument that keeps only the zones in the part.
            var phdr = Data(), pbag = Data(), pgen = Data(), pmod = Data()
            var inst = Data(), ibag = Data(), igen = Data(), imod = Data()
            func add(_ z: Zone, to bag: inout Data, _ gen: inout Data, _ mod: inout Data, instrument: Int? = nil) {
                bag.le(UInt16(truncatingIfNeeded: gen.count / 4))
                bag.le(UInt16(truncatingIfNeeded: mod.count / 10))
                for g in z.generators {
                    gen.le(g.oper)
                    gen.le(g.oper == Generator.instrument ? UInt16(truncatingIfNeeded: instrument ?? 0) : g.amount)
                }
                mod.append(z.modulators)
            }
            let original = record("phdr", p)
            for (n, part) in parts.enumerated() {
                phdr.append(original.prefix(20))
                phdr.le(UInt16(n))
                phdr.le(UInt16(0))
                phdr.le(UInt16(truncatingIfNeeded: pbag.count / 4))
                phdr.append(original.suffix(12))
                for (i, pz) in presetZones.enumerated() {
                    guard let j = pz.amount(Generator.instrument).map(Int.init) else {
                        // Only a first zone without an instrument means anything: it is the preset's global zone.
                        if i == 0 { add(pz, to: &pbag, &pgen, &pmod) }
                        continue
                    }
                    let kept = part.units.sorted().map { units[$0] }.filter { $0.presetZone == i }.map(\.zone)
                    guard !kept.isEmpty, let all = instrumentZones[j] else { continue }
                    add(pz, to: &pbag, &pgen, &pmod, instrument: inst.count / 22)
                    inst.append(record("inst", j).prefix(20))
                    inst.le(UInt16(truncatingIfNeeded: ibag.count / 4))
                    if let global = all.first, global.amount(Generator.sample) == nil { add(global, to: &ibag, &igen, &imod) }
                    for k in kept { add(all[k], to: &ibag, &igen, &imod) }
                }
            }
            // Every index is 16 bits wide.
            guard [pbag.count / 4, pgen.count / 4, pmod.count / 10, inst.count / 22, ibag.count / 4, igen.count / 4, imod.count / 10]
                .allSatisfy({ $0 < 0xFFFF }) else { return nil }

            // The closing record of each chunk.
            phdr.name("EOP")
            phdr.le(UInt32(0))
            phdr.le(UInt16(pbag.count / 4))
            phdr.append(Data(count: 12))
            pbag.le(UInt16(pgen.count / 4))
            pbag.le(UInt16(pmod.count / 10))
            pgen.append(Data(count: 4))
            pmod.append(Data(count: 10))
            inst.name("EOI")
            inst.le(UInt16(ibag.count / 4))
            ibag.le(UInt16(igen.count / 4))
            ibag.le(UInt16(imod.count / 10))
            igen.append(Data(count: 4))
            imod.append(Data(count: 10))

            var out = Data()
            for (id, body) in [("phdr", phdr), ("pbag", pbag), ("pmod", pmod), ("pgen", pgen), ("inst", inst),
                               ("ibag", ibag), ("imod", imod), ("igen", igen), ("shdr", chunks["shdr"]!)] {
                out.append(Data(id.utf8))
                out.le(UInt32(body.count))
                out.append(body)
                if body.count % 2 == 1 { out.append(0) }
            }
            return (out, parts.map(\.keys))
        }
    }
}

nonisolated private extension Data {
    func u16(_ at: Int) -> UInt16 { UInt16(self[startIndex + at]) | UInt16(self[startIndex + at + 1]) << 8 }
    func u32(_ at: Int) -> UInt32 { UInt32(u16(at)) | UInt32(u16(at + 2)) << 16 }
    mutating func le<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    /// A 20-byte name field.
    mutating func name(_ s: String) {
        var b = Array(s.utf8.prefix(19))
        b += [UInt8](repeating: 0, count: 20 - b.count)
        append(contentsOf: b)
    }
}
