import AVFoundation

/// Plays note events through one SoundFont bank, offline, into mono samples
/// at Synth.sampleRate. Nothing here touches the network: the bank is a file
/// on the phone. Returns nil when the bank or the preset won't load, so the
/// caller can fall back.
///
/// One engine per bank, built on first use. The preset is reloaded only when
/// it changes. The actor runs one render at a time.
///
/// Most presets play through one sampler. One with more zones than Apple's
/// sampler keeps is cut by key into parts (SoundFontSplit), each in its own
/// sampler, and a note goes to the part that holds its key.
///
/// The sampler reads long samples from the file as it plays them. A render
/// here runs hundreds of times faster than the clock, and when that part of
/// the file isn't in memory yet it gets ahead of the reading: a note drops
/// out for a moment, or one voice of a chord does. Nothing reports it, so
/// every render is run again until two passes in a row agree (`settled`).
actor SampleBank {
    let url: URL?
    private var engine: AVAudioEngine?
    private var parts: [Part] = []
    private var loaded: SoundBankPreset?
    private var broken = false
    /// Per preset: what brings its reference chord to `level`.
    private var gains: [SoundBankPreset: Float] = [:]

    /// Banks differ by more than 10× in loudness, so each preset is measured
    /// once, on a C major chord at velocity 100, and scaled so that chord
    /// peaks here: about the synth's level.
    static let level: Float = 0.4
    /// Frames per render call.
    static let block: AVAudioFrameCount = 512
    /// Sampled releases ring longer than the synth's, so keep a second.
    static let tail = 1.0
    /// The most times one render is run while its passes still differ.
    static let passes = 4

    init(url: URL?) { self.url = url }

    /// A sampler and the keys it plays.
    private struct Part {
        var sampler: AVAudioUnitSampler
        var keys: ClosedRange<Int>
    }

    private struct MIDI {
        var frame: Int
        var bytes: [UInt8]
        var isOff: Bool { bytes[0] & 0xF0 == 0x80 }
    }

    /// One pass of an exercise. Clicks are left out: Sound adds them.
    func render(_ x: Expansion, preset: SoundBankPreset) -> [Float]? {
        let rate = Synth.sampleRate
        var events: [MIDI] = []
        for e in x.events where e.kind == .note {
            let on = Int((x.seconds(beats: e.start) * rate).rounded())
            let off = Int((x.seconds(beats: e.start + e.beats) * rate).rounded())
            let note = UInt8(clamping: e.midi)
            events.append(MIDI(frame: on, bytes: [0x90, note, UInt8(clamping: max(1, min(127, e.velocity)))]))
            events.append(MIDI(frame: max(on + 1, off), bytes: [0x80, note, 0]))
        }
        return run(events, seconds: x.seconds + Self.tail, preset: preset)
    }

    /// One held note.
    func tone(_ midi: Int, seconds: Double, preset: SoundBankPreset) -> [Float]? {
        let note = UInt8(clamping: midi)
        let off = max(1, Int((seconds * Synth.sampleRate).rounded()))
        return run([MIDI(frame: 0, bytes: [0x90, note, 100]), MIDI(frame: off, bytes: [0x80, note, 0])],
                   seconds: seconds + Self.tail, preset: preset)
    }

    /// Lets go of the engine and the loaded samples.
    func unload() {
        engine?.stop()
        engine = nil
        parts = []
        loaded = nil
    }

    private func run(_ events: [MIDI], seconds: Double, preset: SoundBankPreset) -> [Float]? {
        guard var out = raw(events, seconds: seconds, preset: preset) else { return nil }
        let gain: Float
        if let g = gains[preset] {
            gain = g
        } else {
            let chord: [MIDI] = [60, 64, 67].flatMap { n -> [MIDI] in
                [MIDI(frame: 0, bytes: [0x90, n, 100]), MIDI(frame: Int(Synth.sampleRate), bytes: [0x80, n, 0])]
            }
            let peak = raw(chord, seconds: 1.5, preset: preset)?.reduce(0) { max($0, abs($1)) } ?? 0
            gain = peak > 0.001 ? min(8, max(0.25, Self.level / peak)) : 1
            gains[preset] = gain
        }
        for i in out.indices { out[i] *= gain }
        return out
    }

    /// Runs `pass` until two runs in a row give the same samples, and returns
    /// them. A pass that dropped part of a note differs from the next one,
    /// which finds that part of the file read. After `limit` passes the last
    /// one stands.
    nonisolated static func settled(limit: Int = passes, _ pass: () -> [Float]?) -> [Float]? {
        guard var last = pass() else { return nil }
        for _ in 1..<max(1, limit) {
            guard let again = pass() else { return last }
            if again == last { return again }
            last = again
        }
        return last
    }

    private func raw(_ events: [MIDI], seconds: Double, preset: SoundBankPreset) -> [Float]? {
        Self.settled { once(events, seconds: seconds, preset: preset) }
    }

    /// One pass through the samplers.
    private func once(_ events: [MIDI], seconds: Double, preset: SoundBankPreset) -> [Float]? {
        guard let engine = prepare(preset),
              let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: Self.block)
        else { return nil }
        let sends = parts.compactMap { $0.sampler.auAudioUnit.scheduleMIDIEventBlock }
        guard sends.count == parts.count, !sends.isEmpty else { return nil }
        // Ordered by frame; at the same frame a note-off goes first, so a
        // repeated note is let go before it strikes again.
        let events = events.sorted { $0.frame != $1.frame ? $0.frame < $1.frame : ($0.isOff && !$1.isOff) }

        // Start clean: nothing held or ringing from the last render.
        for (part, send) in zip(parts, sends) {
            for cc: UInt8 in [123, 120] {
                var b: [UInt8] = [0xB0, cc, 0]
                send(AUEventSampleTimeImmediate, 0, 3, &b)
            }
            part.sampler.reset()
        }
        engine.reset()

        let frames = Int((seconds * Synth.sampleRate).rounded(.up))
        var out = [Float]()
        out.reserveCapacity(frames)
        var next = 0
        var pos = 0
        while pos < frames {
            let n = min(Int(Self.block), frames - pos)
            while next < events.count, events[next].frame < pos + n {
                var b = events[next].bytes
                // A note goes to the part that holds its key.
                let key = Int(b[1])
                let part = parts.firstIndex { $0.keys.contains(key) } ?? 0
                sends[part](AUEventSampleTimeImmediate + AUEventSampleTime(max(0, events[next].frame - pos)), 0, b.count, &b)
                next += 1
            }
            do {
                guard try engine.renderOffline(AVAudioFrameCount(n), to: buffer) == .success,
                      let ch = buffer.floatChannelData?[0] else { return nil }
                let got = Int(buffer.frameLength)
                out.append(contentsOf: UnsafeBufferPointer(start: ch, count: got))
                pos += got
                if got == 0 { return nil }
            } catch {
                return nil
            }
        }
        return out
    }

    /// The engine with `preset` loaded into `parts`.
    private func prepare(_ preset: SoundBankPreset) -> AVAudioEngine? {
        guard let url, !broken else { return nil }
        if loaded == preset, let engine { return engine }
        loaded = nil

        let plan = SoundFontSplit.plan(for: url, bank: preset.bank, preset: preset.preset, in: SoundBankFiles.splits)
        let keys = plan?.keys ?? [0...127]
        // A new engine when the number of samplers changes, which also lets
        // go of the samples the old ones held.
        if engine == nil || parts.count != keys.count {
            engine?.stop()
            engine = nil
            parts = []
            let e = AVAudioEngine()
            let samplers = keys.map { _ in AVAudioUnitSampler() }
            do {
                try e.enableManualRenderingMode(.offline, format: Cues.format, maximumFrameCount: Self.block)
                for s in samplers {
                    e.attach(s)
                    e.connect(s, to: e.mainMixerNode, format: nil)
                }
                try e.start()
            } catch {
                broken = true
                return nil
            }
            engine = e
            parts = zip(samplers, keys).map { Part(sampler: $0, keys: $1) }
        }
        do {
            for (i, range) in keys.enumerated() {
                parts[i].keys = range
                if let plan {
                    // The copy holds the parts as presets 0, 1, 2… of bank 0.
                    try parts[i].sampler.loadSoundBankInstrument(at: plan.url, program: UInt8(clamping: i), bankMSB: 0x79, bankLSB: 0)
                } else {
                    let msb: UInt8 = preset.bank == 128 ? 0x78 : 0x79 // kAUSampleBankPercussionMSB, kAUSampleBankMSB
                    let lsb = UInt8(clamping: preset.bank == 128 ? 0 : preset.bank)
                    try parts[i].sampler.loadSoundBankInstrument(at: url, program: UInt8(clamping: preset.preset), bankMSB: msb, bankLSB: lsb)
                }
            }
        } catch {
            return nil
        }
        loaded = preset
        return engine
    }
}
