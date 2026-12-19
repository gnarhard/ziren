import Foundation

/// Renders an expanded pattern to mono samples with synthesized voices. Sound
/// plays from a SoundFont bank when it can; this is the fallback, and the
/// source of the count-in clicks. Each
/// catalog instrument gets its own timbre; anything unknown sounds like piano.
nonisolated enum Synth {
    static let sampleRate = 44_100.0

    struct Voice {
        /// Amplitude of each harmonic, fundamental first.
        var harmonics: [Double]
        /// Per-second decay of the fundamental; harmonic n decays n^decayTilt times faster.
        var decay: Double
        var decayTilt: Double
        var attack: Double
        var release: Double
        /// Slight stretch of upper partials, as real strings have.
        var inharmonicity: Double = 0
        var pluck = false
        var gain = 1.0
    }

    static func voice(for instrument: String) -> Voice {
        switch instrument {
        case "electric_piano":
            Voice(harmonics: [1, 0.25, 0.08, 0, 0, 0, 0.05], decay: 1.1, decayTilt: 1.4, attack: 0.004, release: 0.25, gain: 1.1)
        case "soft_synth":
            Voice(harmonics: [1, 0.35, 0.15, 0.08, 0.04], decay: 0.05, decayTilt: 1, attack: 0.05, release: 0.3, gain: 0.8)
        case "organ":
            Voice(harmonics: [1, 0.7, 0.35, 0.5, 0, 0.25, 0, 0.2], decay: 0, decayTilt: 1, attack: 0.012, release: 0.06, gain: 0.55)
        case "guitar":
            Voice(harmonics: [], decay: 0, decayTilt: 1, attack: 0, release: 0.08, pluck: true, gain: 0.9)
        default: // piano
            Voice(harmonics: [1, 0.6, 0.35, 0.22, 0.14, 0.09, 0.06, 0.04, 0.025], decay: 0.9, decayTilt: 0.8,
                  attack: 0.003, release: 0.18, inharmonicity: 0.0004)
        }
    }

    static func frequency(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    /// Samples for one pass of an exercise.
    static func render(_ x: Expansion, instrument: String) -> [Float] {
        let tail = 0.5
        let frames = Int(((x.seconds + tail) * sampleRate).rounded(.up))
        var out = [Float](repeating: 0, count: frames)
        let voice = voice(for: instrument)
        out.withUnsafeMutableBufferPointer { buf in
            for e in x.events {
                let start = Int((x.seconds(beats: e.start) * sampleRate).rounded())
                let length = x.seconds(beats: e.beats)
                let amp = pow(Double(e.velocity) / 127, 1.5) * 0.22
                switch e.kind {
                case .click: addClick(into: buf, at: start, amp: amp)
                case .note:
                    if voice.pluck {
                        addPluck(into: buf, at: start, midi: e.midi, seconds: length, amp: amp * voice.gain)
                    } else {
                        addTone(into: buf, at: start, midi: e.midi, seconds: length, amp: amp * voice.gain, voice: voice)
                    }
                }
            }
        }
        softClip(&out)
        return out
    }

    /// Soft clip, so stacked chords never crackle.
    static func softClip(_ out: inout [Float]) {
        for i in out.indices { out[i] = Float(tanh(Double(out[i]) * 1.2) / 1.2) }
    }

    /// Adds the count-in clicks of an expansion to samples rendered elsewhere.
    static func addClicks(_ x: Expansion, into out: inout [Float]) {
        out.withUnsafeMutableBufferPointer { buf in
            for e in x.events where e.kind == .click {
                let start = Int((x.seconds(beats: e.start) * sampleRate).rounded())
                guard start < buf.count else { continue }
                addClick(into: buf, at: start, amp: pow(Double(e.velocity) / 127, 1.5) * 0.22)
            }
        }
    }

    /// One held note, for hearing a pitch on its own.
    static func tone(_ midi: Int, seconds: Double, instrument: String = "piano") -> [Float] {
        let v = voice(for: instrument)
        var out = [Float](repeating: 0, count: Int((seconds + max(v.release, 0.08)) * sampleRate))
        out.withUnsafeMutableBufferPointer { buf in
            if v.pluck {
                addPluck(into: buf, at: 0, midi: midi, seconds: seconds, amp: 0.22 * v.gain)
            } else {
                addTone(into: buf, at: 0, midi: midi, seconds: seconds, amp: 0.22 * v.gain, voice: v)
            }
        }
        return out
    }

    private static func addTone(into buf: UnsafeMutableBufferPointer<Float>, at start: Int, midi: Int, seconds: Double,
                                amp: Double, voice v: Voice) {
        let f0 = frequency(midi)
        let held = Int(seconds * sampleRate)
        let total = min(buf.count - start, held + Int(v.release * sampleRate))
        guard total > 0, start >= 0 else { return }
        let attackFrames = max(1, Int(v.attack * sampleRate))
        let releaseFrames = max(1, Int(v.release * sampleRate))
        let nyquist = sampleRate / 2 * 0.9
        for (h, a) in v.harmonics.enumerated() where a > 0 {
            let n = Double(h + 1)
            let f = f0 * n * sqrt(1 + v.inharmonicity * n * n)
            guard f < nyquist else { break }
            // Rotate a phasor instead of calling sin for every sample.
            let w = 2 * Double.pi * f / sampleRate
            let cw = cos(w), sw = sin(w)
            var re = 1.0, im = 0.0
            let decayPerFrame = exp(-v.decay * pow(n, v.decayTilt) / sampleRate)
            var level = amp * a
            for i in 0..<total {
                var env = 1.0
                if i < attackFrames { env = Double(i) / Double(attackFrames) }
                if i >= held { env *= max(0, 1 - Double(i - held) / Double(releaseFrames)) }
                buf[start + i] += Float(im * level * env)
                let nre = re * cw - im * sw
                im = re * sw + im * cw
                re = nre
                level *= decayPerFrame
                if i & 1023 == 0 { // keep the phasor on the unit circle
                    let mag = sqrt(re * re + im * im)
                    re /= mag; im /= mag
                }
            }
        }
    }

    /// Karplus-Strong plucked string.
    private static func addPluck(into buf: UnsafeMutableBufferPointer<Float>, at start: Int, midi: Int, seconds: Double, amp: Double) {
        let period = max(2, Int((sampleRate / frequency(midi)).rounded()))
        let total = min(buf.count - start, Int((seconds + 0.08) * sampleRate))
        guard total > 0, start >= 0 else { return }
        var rng = SystemRandomNumberGenerator()
        var line = (0..<period).map { _ in Double.random(in: -1...1, using: &rng) }
        var idx = 0
        let held = Int(seconds * sampleRate)
        for i in 0..<total {
            let next = (idx + 1) % period
            let damping = i < held ? 0.996 : 0.9
            let v = (line[idx] + line[next]) * 0.5 * damping
            buf[start + i] += Float(line[idx] * amp)
            line[idx] = v
            idx = next
        }
    }

    /// A short wood-block tick for count-ins.
    private static func addClick(into buf: UnsafeMutableBufferPointer<Float>, at start: Int, amp: Double) {
        let total = min(buf.count - start, Int(0.04 * sampleRate))
        guard total > 0, start >= 0 else { return }
        let w = 2 * Double.pi * 1800 / sampleRate
        for i in 0..<total {
            let env = exp(-Double(i) / (0.008 * sampleRate))
            buf[start + i] += Float(sin(w * Double(i)) * env * amp * 1.5)
        }
    }

    static func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: max(0, Int(seconds * sampleRate)))
    }
}
