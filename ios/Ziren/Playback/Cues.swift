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
    /// (Bluetooth, the car) doesn't swallow its first word, and no peak
    /// louder than `peak`.
    static func samples(for cue: Cue, settings: Settings) async -> [Float] {
        var s: [Float]
        if let sha = cue.audioSHA256, let r = try? recorded(file(for: sha)) {
            s = r
        } else {
            s = await spoken(cue.text, settings: settings)
        }
        guard !s.isEmpty else { return s }
        return Synth.silence(0.15) + limited(s)
    }

    static let peak: Float = 0.8

    /// Scales samples down so none is louder than `peak`; quieter cues are left alone.
    static func limited(_ s: [Float]) -> [Float] {
        let top = s.reduce(Float(0)) { max($0, abs($1)) }
        guard top > peak else { return s }
        let g = peak / top
        return s.map { $0 * g }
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
        var synth: AVSpeechSynthesizer?

        init(_ cont: CheckedContinuation<[Float], Never>) { self.cont = cont }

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

    static func spoken(_ text: String, settings: Settings) async -> [Float] {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(settings)
        utterance.rate = Float(min(max(settings.speechRate ?? 0.5, 0.2), 0.7))
        return await withCheckedContinuation { (cont: CheckedContinuation<[Float], Never>) in
            let box = Box(cont)
            let synth = AVSpeechSynthesizer()
            box.synth = synth
            let release = Release(box)
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    release.box.finish()
                    return
                }
                release.box.add(pcm)
            }
            Task {
                try? await Task.sleep(for: .seconds(20))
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
