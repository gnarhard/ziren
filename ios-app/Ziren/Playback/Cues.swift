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
        // The best English voice installed: premium, then enhanced, then default.
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        let preferred = Locale.current.language.languageCode?.identifier == "en" ? Locale.current.identifier.replacingOccurrences(of: "_", with: "-") : "en-US"
        return english.filter { $0.language == preferred }.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "en-US")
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
