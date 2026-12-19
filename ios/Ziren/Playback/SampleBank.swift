import AVFoundation

/// Plays note events through one SoundFont bank, offline, into mono samples
/// at Synth.sampleRate. Nothing here touches the network: the bank is a file
/// on the phone. Returns nil when the bank or the preset won't load, so the
/// caller can fall back.
///
/// One engine and one sampler per bank, built on first use. The preset is
/// reloaded only when it changes. The actor runs one render at a time.
actor SampleBank {
    let url: URL?
    private var engine: AVAudioEngine?
    private var sampler: AVAudioUnitSampler?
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

    init(url: URL?) { self.url = url }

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
        sampler = nil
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

    private func raw(_ events: [MIDI], seconds: Double, preset: SoundBankPreset) -> [Float]? {
        guard let (engine, sampler) = prepare(preset), let send = sampler.auAudioUnit.scheduleMIDIEventBlock,
              let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: Self.block)
        else { return nil }
        // Ordered by frame; at the same frame a note-off goes first, so a
        // repeated note is let go before it strikes again.
        let events = events.sorted { $0.frame != $1.frame ? $0.frame < $1.frame : ($0.isOff && !$1.isOff) }

        // Start clean: nothing held or ringing from the last render.
        for cc: UInt8 in [123, 120] {
            var b: [UInt8] = [0xB0, cc, 0]
            send(AUEventSampleTimeImmediate, 0, 3, &b)
        }
        sampler.reset()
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
                send(AUEventSampleTimeImmediate + AUEventSampleTime(max(0, events[next].frame - pos)), 0, b.count, &b)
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

    private func prepare(_ preset: SoundBankPreset) -> (AVAudioEngine, AVAudioUnitSampler)? {
        guard let url, !broken else { return nil }
        if engine == nil {
            let e = AVAudioEngine()
            let s = AVAudioUnitSampler()
            do {
                try e.enableManualRenderingMode(.offline, format: Cues.format, maximumFrameCount: Self.block)
                e.attach(s)
                e.connect(s, to: e.mainMixerNode, format: nil)
                try e.start()
            } catch {
                broken = true
                return nil
            }
            engine = e
            sampler = s
        }
        guard let engine, let sampler else { return nil }
        if loaded != preset {
            loaded = nil
            do {
                let msb: UInt8 = preset.bank == 128 ? 0x78 : 0x79 // kAUSampleBankPercussionMSB, kAUSampleBankMSB
                let lsb = UInt8(clamping: preset.bank == 128 ? 0 : preset.bank)
                try sampler.loadSoundBankInstrument(at: url, program: UInt8(clamping: preset.preset), bankMSB: msb, bankLSB: lsb)
            } catch {
                return nil
            }
            loaded = preset
        }
        return (engine, sampler)
    }
}
