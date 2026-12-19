import AVFoundation
import CryptoKit
import Foundation

/// The audio and video files exercises play, kept on the phone so a routine
/// plays with no signal. Each is stored once, named by its SHA-256, in
/// Application Support/media and left out of backups: sync can fetch it again.
nonisolated enum MediaStore {
    static let maxAudioBytes: Int64 = 25 << 20
    static let maxVideoBytes: Int64 = 200 << 20
    /// The player holds a step's sound in memory, so files stay short.
    static let maxSeconds: Double = 5 * 60

    static var directory: URL {
        var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("media")
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? dir.setResourceValues(v)
        }
        return dir
    }

    static func file(for m: Media) -> URL {
        directory.appendingPathComponent(m.sha256 + (m.isVideo ? ".mp4" : ".m4a"))
    }

    static func has(_ m: Media) -> Bool { FileManager.default.fileExists(atPath: file(for: m).path) }

    enum ImportError: LocalizedError, Equatable {
        case tooBig(video: Bool)
        case tooLong(video: Bool)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .tooBig(let video): video ? "That file is too big. Pick one under 200 MB." : "That file is too big. Pick one under 25 MB."
            case .tooLong(let video): video ? "That video is too long. Pick one under 5 minutes." : "That recording is too long. Pick one under 5 minutes."
            case .unreadable: "That file can't be played. Pick another."
            }
        }
    }

    /// Converts a picked file to the wire's format (AAC .m4a for audio,
    /// H.264 .mp4 at most 960×540 for video), checks its size, and stores it.
    /// Runs off the main actor: converting and hashing a video takes seconds.
    @concurrent static func importFile(_ url: URL, kind: String, maxSeconds: Double = maxSeconds) async throws -> Media {
        let video = kind == "video"
        let asset = AVURLAsset(url: url)
        // Refuse a long file before spending time converting it.
        if let d = try? await asset.load(.duration).seconds, d.isFinite, d > maxSeconds { throw ImportError.tooLong(video: video) }
        let preset = video ? AVAssetExportPreset960x540 : AVAssetExportPresetAppleM4A
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw ImportError.unreadable }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + (video ? ".mp4" : ".m4a"))
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try await session.export(to: tmp, as: video ? .mp4 : .m4a)
        } catch {
            throw ImportError.unreadable
        }
        let size = (try FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw ImportError.unreadable }
        guard size <= (video ? maxVideoBytes : maxAudioBytes) else { throw ImportError.tooBig(video: video) }
        let duration = try await AVURLAsset(url: tmp).load(.duration).seconds
        let data = try Data(contentsOf: tmp, options: .mappedIfSafe)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let m = Media(sha256: sha, kind: video ? "video" : "audio", contentType: video ? "video/mp4" : "audio/mp4", sizeBytes: size,
                      durationMS: max(1, min(1_800_000, Int((duration * 1000).rounded()))), name: String(url.lastPathComponent.prefix(120)))
        let dest = file(for: m)
        if !FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.moveItem(at: tmp, to: dest)
        }
        return m
    }

    /// The file's sound at Synth.sampleRate, or nil if it isn't on the phone.
    /// A video with no sound track gives silence as long as the video, so
    /// its picture still has time to play.
    static func samples(_ m: Media) -> [Float]? {
        let url = file(for: m)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let s = try? Cues.recorded(url), !s.isEmpty { return s }
        return Synth.silence(m.seconds)
    }
}
