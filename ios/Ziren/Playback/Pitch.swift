import Accelerate
import AVFoundation
import Observation

/// Finding the pitch a singer is holding, for setting their range by ear.
nonisolated enum Pitch {
    /// The fundamental frequency of a voiced sound, by the YIN method, or nil
    /// for silence and noise. Needs at least sampleRate / minHz * 1.5 samples.
    static func detect(_ x: [Float], sampleRate: Double, minHz: Double = 50, maxHz: Double = 1_400) -> Double? {
        let tauMin = max(2, Int(sampleRate / maxHz))
        let tauMax = Int(sampleRate / minHz)
        let w = min(x.count - tauMax - 1, 2_048)
        guard w >= tauMax / 2, tauMax > tauMin else { return nil }

        var energy: Float = 0
        x.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress!, 1, &energy, vDSP_Length(w)) }
        guard sqrt(energy / Float(w)) > 0.005 else { return nil }

        // Squared difference at each lag: e(0) + e(tau) - 2·r(tau), with a running sum of squares.
        var prefix = [Float](repeating: 0, count: x.count + 1)
        for i in x.indices { prefix[i + 1] = prefix[i] + x[i] * x[i] }
        var d = [Float](repeating: 0, count: tauMax + 2)
        x.withUnsafeBufferPointer { p in
            let base = p.baseAddress!
            for tau in 1...(tauMax + 1) {
                var r: Float = 0
                vDSP_dotpr(base, 1, base + tau, 1, &r, vDSP_Length(w))
                d[tau] = energy + (prefix[tau + w] - prefix[tau]) - 2 * r
            }
        }
        // Cumulative mean normalized difference.
        var cmnd = [Float](repeating: 1, count: tauMax + 2)
        var running: Float = 0
        for tau in 1...(tauMax + 1) {
            running += d[tau]
            cmnd[tau] = running > 0 ? d[tau] * Float(tau) / running : 1
        }

        var best: Int?
        var tau = tauMin
        while tau <= tauMax {
            if cmnd[tau] < 0.15 {
                while tau + 1 <= tauMax, cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        if best == nil, let m = (tauMin...tauMax).min(by: { cmnd[$0] < cmnd[$1] }), cmnd[m] < 0.3 { best = m }
        guard let t = best else { return nil }

        // Parabolic interpolation between neighbouring lags.
        let a = cmnd[t - 1], b = cmnd[t], c = cmnd[t + 1]
        let denom = a - 2 * b + c
        let shift = denom != 0 ? Double((a - c) / (2 * denom)) : 0
        return sampleRate / (Double(t) + max(-1, min(1, shift)))
    }

    /// Reports a note only once the last `needed` readings agree on it.
    struct Tracker {
        var needed: Int
        private var last: Int?
        private var count = 0

        init(needed: Int) { self.needed = needed }

        mutating func add(_ note: Int?) -> Int? {
            if let note, note == last {
                count += 1
            } else {
                last = note
                count = note == nil ? 0 : 1
            }
            return count >= needed ? last : nil
        }
    }

    /// The last few hundred milliseconds of microphone input. Touched only on the audio thread.
    final class Window: @unchecked Sendable {
        private var samples: [Float] = []
        private let size: Int

        init(size: Int) { self.size = size }

        func add(_ buf: AVAudioPCMBuffer) -> [Float]? {
            guard let ch = buf.floatChannelData else { return nil }
            samples += UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength))
            if samples.count > size { samples.removeFirst(samples.count - size) }
            return samples.count == size ? samples : nil
        }
    }
}

/// Listens to the microphone and reports the note being held, plus the
/// lowest and highest notes held steadily since it started.
@Observable
final class PitchListener {
    private(set) var isListening = false
    /// The note being held right now, once it has been steady for a moment.
    private(set) var note: Int?
    private(set) var cents = 0.0
    private(set) var lowest: Int?
    private(set) var highest: Int?
    var error: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var tracker = Pitch.Tracker(needed: 5)

    func start() async {
        guard !isListening else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Ziren needs the microphone to hear your pitch. Turn it on in Settings."
            return
        }
        Player.shared.pause()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                error = "No microphone is available."
                return
            }
            let rate = format.sampleRate
            let window = Pitch.Window(size: Int(rate * 0.06) + 2_048)
            // Runs on an audio thread, so it must not inherit the main actor.
            input.installTap(onBus: 0, bufferSize: 2_048, format: format) { @Sendable [weak self] buf, _ in
                guard let samples = window.add(buf) else { return }
                let hz = Pitch.detect(samples, sampleRate: rate)
                Task { @MainActor in self?.heard(hz) }
            }
            try engine.start()
            isListening = true
            error = nil
        } catch {
            self.error = "Couldn't listen: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isListening else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isListening = false
        note = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func reset() {
        lowest = nil
        highest = nil
    }

    private func heard(_ hz: Double?) {
        guard isListening else { return }
        let reading = hz.map(Music.midi(frequency:))
        guard let steady = tracker.add(reading?.note) else {
            if reading == nil { note = nil }
            return
        }
        note = steady
        cents = reading?.cents ?? 0
        lowest = min(lowest ?? steady, steady)
        highest = max(highest ?? steady, steady)
    }
}

/// Plays one note on the piano voice, so the singer can hear a pitch.
@Observable
final class TonePlayer {
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private var wired = false

    func play(_ midi: Int) {
        Player.shared.pause()
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord { try session.setCategory(.playback) }
            try session.setActive(true)
            if !wired {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: Cues.format)
                wired = true
            }
            if !engine.isRunning { try engine.start() }
            Task { @MainActor in
                let samples = Loudness.normalized(await Sound.tone(midi, seconds: 1.2))
                guard let buf = Player.buffer(samples) else { return }
                node.stop()
                node.scheduleBuffer(buf, completionHandler: nil)
                node.play()
            }
        } catch {
            // A tone that won't play isn't worth an alert; the note name is still on screen.
        }
    }

    func stop() {
        node.stop()
        engine.stop()
    }
}
