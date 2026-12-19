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

    static func samples(for cue: Cue, settings: Settings) async -> [Float] {
        if let sha = cue.audioSHA256, let s = try? recorded(file(for: sha)) {
            return s
        }
        return await spoken(cue.text, settings: settings)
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

    private final class Box: @unchecked Sendable {
        var samples: [Float] = []
        var synth: AVSpeechSynthesizer?
        var done = false
    }

    static func spoken(_ text: String, settings: Settings) async -> [Float] {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice(settings)
        utterance.rate = Float(min(max(settings.speechRate ?? 0.5, 0.2), 0.7))
        let box = Box()
        let synth = AVSpeechSynthesizer()
        box.synth = synth
        return await withCheckedContinuation { (cont: CheckedContinuation<[Float], Never>) in
            synth.write(utterance) { buffer in
                guard !box.done else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                    box.done = true
                    box.synth = nil
                    cont.resume(returning: box.samples)
                    return
                }
                box.samples += convert(pcm)
            }
        }
    }

    /// Any PCM buffer to mono Float32 at Synth.sampleRate.
    static func convert(_ buf: AVAudioPCMBuffer) -> [Float] {
        let target = format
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
