import AVFoundation

/// Turns a cue into samples at Synth.sampleRate: the singer's own recording if
/// the phone has it, otherwise on-device speech. Speech never leaves the phone.
nonisolated enum Cues {
    static var directory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("cues")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func file(for sha: String) -> URL { directory.appendingPathComponent("\(sha).m4a") }

    static var format: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Synth.sampleRate, channels: 1, interleaved: false)!
    }

    /// A cue ready to play: a short lead-in, so an output that is waking up
    /// (Bluetooth, the car) doesn't swallow its first word, at the loudness
    /// everything else plays at.
    static func samples(for cue: Cue, settings: Settings) async -> [Float] {
        var s: [Float]
        if let sha = cue.audioSHA256, let r = try? recorded(file(for: sha)) {
            s = r
        } else {
            s = await spoken(cue.text, settings: settings)
        }
        guard !s.isEmpty else { return s }
        return Synth.silence(0.15) + Loudness.normalized(s)
    }

    static func recorded(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buf)
        return convert(buf)
    }

    static func voice(_ settings: Settings) -> AVSpeechSynthesisVoice? {
        if let id = settings.voiceID, let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        return automaticVoice()
    }

    /// The chosen voice's name, for the Settings row.
    static func voiceName(_ id: String?) async -> String {
        await ask {
            if let id, let v = AVSpeechSynthesisVoice(identifier: id) { return v.name }
            return automaticVoice().map { "Automatic (\($0.name))" } ?? "Automatic"
        }
    }

    /// The best English voice installed: a Siri voice, then premium, then enhanced, then default.
    static func automaticVoice() -> AVSpeechSynthesisVoice? {
        let english = VoiceInfo.installed().filter { $0.language.hasPrefix("en") }
        let preferred = VoiceInfo.preferredLanguage
        // With nothing better than the built-in voices, iOS's own pick for the language beats the alphabet.
        if let best = VoiceInfo.best(english, preferring: preferred), best.rank > 1,
           let v = AVSpeechSynthesisVoice(identifier: best.id) {
            return v
        }
        return AVSpeechSynthesisVoice(language: preferred) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    /// Collects the speech as it comes and hands it back exactly once: when
    /// the synthesizer says it's done, when it lets go of the callback without
    /// saying so, or after a timeout. Otherwise the step would never render.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var rate = 0.0
        private var cont: CheckedContinuation<[Float], Never>?
        private var synth: AVSpeechSynthesizer?
        private var started = false

        init(_ cont: CheckedContinuation<[Float], Never>) { self.cont = cont }

        var isStarted: Bool { lock.withLock { started } }
        var isFinished: Bool { lock.withLock { cont == nil } }

        /// Keeps the synthesizer while it speaks. False if time already ran out.
        func start(_ s: AVSpeechSynthesizer) -> Bool {
            lock.withLock {
                guard cont != nil else { return false }
                started = true
                synth = s
                return true
            }
        }

        func add(_ pcm: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            guard cont != nil else { return }
            // Keep the voice's own rate and resample the whole cue once at the
            // end: resampling each chunk on its own left a click at every
            // seam, which sounded like clipping.
            if rate == 0 { rate = pcm.format.sampleRate }
            samples += convert(pcm, rate: rate)
        }

        func finish() {
            lock.lock()
            let c = cont
            cont = nil
            let s = samples, r = rate
            synth = nil
            lock.unlock()
            c?.resume(returning: resample(s, from: r))
        }
    }

    /// Held only by the synthesizer's callback: if the synthesizer drops the
    /// callback without a last empty buffer, this finishes the cue.
    private final class Release: @unchecked Sendable {
        let box: Box
        init(_ box: Box) { self.box = box }
        deinit { box.finish() }
    }

    /// Finding a voice asks iOS, which can stall for minutes. One queue, so a
    /// stall holds up one thread and not the ones Swift runs its tasks on.
    private static let speaking = DispatchQueue(label: "com.gnarhard.ziren.cues", qos: .userInitiated)

    /// Asks about voices away from the main thread, so a stall can't freeze a screen.
    static func ask<T: Sendable>(_ question: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in speaking.async { c.resume(returning: question()) } }
    }

    /// The text as speech, or nothing if iOS doesn't start on it within a few
    /// seconds: a routine without its spoken cue beats one that never starts.
    static func spoken(_ text: String, settings: Settings) async -> [Float] {
        await withCheckedContinuation { (cont: CheckedContinuation<[Float], Never>) in
            let box = Box(cont)
            speaking.async {
                guard !box.isFinished else { return }
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = voice(settings)
                utterance.rate = Float(min(max(settings.speechRate ?? 0.5, 0.2), 0.7))
                let synth = AVSpeechSynthesizer()
                guard box.start(synth) else { return }
                let release = Release(box)
                synth.write(utterance) { buffer in
                    guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                        release.box.finish()
                        return
                    }
                    release.box.add(pcm)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(4))
                if !box.isStarted { box.finish() }
                try? await Task.sleep(for: .seconds(16))
                box.finish()
            }
        }
    }

    /// Mono Float32 samples at one rate to Synth.sampleRate.
    static func resample(_ s: [Float], from rate: Double) -> [Float] {
        guard rate > 0, rate != Synth.sampleRate, !s.isEmpty,
              let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(s.count)) else { return s }
        buf.frameLength = AVAudioFrameCount(s.count)
        s.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
        return convert(buf)
    }

    /// Any PCM buffer to mono Float32, at Synth.sampleRate unless `rate` says otherwise.
    static func convert(_ buf: AVAudioPCMBuffer, rate: Double = Synth.sampleRate) -> [Float] {
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { return [] }
        if buf.format == target, let ch = buf.floatChannelData {
            return Array(UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength)))
        }
        guard let conv = AVAudioConverter(from: buf.format, to: target) else { return [] }
        let ratio = target.sampleRate / buf.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buf.frameLength) * ratio + 1024)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var fed = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .endOfStream
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard error == nil, let ch = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
    }
}

/// A text-to-speech voice installed on this phone. Singers add more in iOS
/// Settings → Accessibility → Read & Speak → Voices.
nonisolated struct VoiceInfo: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var language: String
    /// AVSpeechSynthesisVoiceQuality's raw value: 1 default, 2 enhanced, 3 premium.
    var quality: Int

    var isSiri: Bool { id.localizedCaseInsensitiveContains("siri") || name.localizedCaseInsensitiveContains("siri") }

    var qualityLabel: String? {
        if isSiri { return "Siri" }
        switch quality {
        case 3...: return "Premium"
        case 2: return "Enhanced"
        default: return nil
        }
    }

    /// Siri voices sound best, then the higher quality downloads.
    var rank: Int { (isSiri ? 10 : 0) + quality }

    init(id: String, name: String, language: String, quality: Int) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }

    init(_ v: AVSpeechSynthesisVoice) {
        self.init(id: v.identifier, name: v.name, language: v.language, quality: v.quality.rawValue)
    }

    /// Every installed voice but the novelty ones (Bells, Bubbles and friends).
    static func installed() -> [VoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) }.map(VoiceInfo.init)
    }

    /// The phone's own English, such as en-GB, or en-US for a phone set to another language.
    static var preferredLanguage: String {
        Locale.current.language.languageCode?.identifier == "en" ? Locale.current.identifier.replacingOccurrences(of: "_", with: "-") : "en-US"
    }

    /// The best voice for a language: an exact match if there is one, then the same language anywhere, then anything.
    static func best(_ voices: [VoiceInfo], preferring language: String) -> VoiceInfo? {
        let exact = voices.filter { $0.language == language }
        let family = voices.filter { $0.language.prefix(2) == language.prefix(2) }
        let pool = !exact.isEmpty ? exact : !family.isEmpty ? family : voices
        return pool.max { ($0.rank, $1.name) < ($1.rank, $0.name) }
    }
}
