import AVFoundation
import Foundation
import Testing
@testable import Ziren

@Suite struct MediaTests {
    private func media(_ kind: String, sha: String = String(repeating: "ab", count: 32), ms: Int = 1000) -> Media {
        Media(sha256: sha, kind: kind, contentType: kind == "video" ? "video/mp4" : "audio/mp4", sizeBytes: 10, durationMS: ms, name: nil)
    }

    @Test func fileNamesByKind() {
        let a = MediaStore.file(for: media("audio"))
        let v = MediaStore.file(for: media("video"))
        #expect(a.lastPathComponent == String(repeating: "ab", count: 32) + ".m4a")
        #expect(v.lastPathComponent == String(repeating: "ab", count: 32) + ".mp4")
        #expect(a.deletingLastPathComponent().lastPathComponent == "media")
    }

    @Test func missingMediaHasNoSamples() {
        #expect(MediaStore.samples(media("audio", sha: String(repeating: "0f", count: 32))) == nil)
    }

    @Test func silentVideoGivesSilenceOfItsLength() throws {
        let m = media("video", sha: String(repeating: "1e", count: 32), ms: 1500)
        let file = MediaStore.file(for: m)
        try Data("not a movie with sound".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let s = try #require(MediaStore.samples(m))
        #expect(s.count == Int(1.5 * Synth.sampleRate))
        #expect(s.allSatisfy { $0 == 0 })
    }

    @Test func importAudioRoundTrip() async throws {
        let rate = 44_100.0
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("sine-\(UUID().uuidString).caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        do {
            let out = try AVAudioFile(forWriting: src, settings: format.settings)
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate))!
            buf.frameLength = AVAudioFrameCount(rate)
            for i in 0..<Int(rate) { buf.floatChannelData![0][i] = 0.5 * Float(sin(2 * .pi * 440 * Double(i) / rate)) }
            try out.write(from: buf)
        }
        let m = try await MediaStore.importFile(src, kind: "audio")
        defer { try? FileManager.default.removeItem(at: MediaStore.file(for: m)) }
        #expect(m.contentType == "audio/mp4")
        #expect(m.kind == "audio")
        #expect((950...1100).contains(m.durationMS))
        #expect(m.name == src.lastPathComponent)
        #expect(m.sha256.count == 64)
        #expect(MediaStore.has(m))
        let s = try #require(MediaStore.samples(m))
        #expect(abs(Double(s.count) - Synth.sampleRate) < Synth.sampleRate * 0.1)
    }

    @Test func tooLongIsRefused() async throws {
        let rate = 44_100.0
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("long-\(UUID().uuidString).caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        do {
            let out = try AVAudioFile(forWriting: src, settings: format.settings)
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate))!
            buf.frameLength = AVAudioFrameCount(rate)
            try out.write(from: buf)
        }
        await #expect(throws: MediaStore.ImportError.tooLong(video: false)) {
            try await MediaStore.importFile(src, kind: "audio", maxSeconds: 0.5)
        }
        #expect(MediaStore.ImportError.tooLong(video: true).errorDescription == "That video is too long. Pick one under 5 minutes.")
    }

    @Test func peaksAreLoudestPerSliceScaledToOne() {
        #expect(MediaStore.peaks([0, 0.5, -1, 0.25], count: 2) == [0.5, 1])
        #expect(MediaStore.peaks([], count: 4) == [])
        #expect(MediaStore.peaks([0, 0, 0, 0], count: 2) == [0, 0])
        // Loudness (root mean square) varies where peaks all hit the top.
        let rms = MediaStore.peaks([0.5, -0.5, 1, -1], count: 2, rms: true)
        #expect(rms == [0.5, 1])
    }

    @Test func waveformOfMissingMediaIsNil() async {
        #expect(await MediaStore.waveform(media("audio", sha: String(repeating: "0e", count: 32)), count: 24) == nil)
    }
}
