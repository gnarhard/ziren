import CryptoKit
import Foundation
import UIKit

/// Downloads catalog sound banks in the background, checks each against the
/// catalog's size and sha256, and keeps it in Application Support/SoundBanks.
/// A file that doesn't match is thrown away. Playing never waits on this.
@MainActor @Observable
final class SoundBankStore {
    static let shared = SoundBankStore()

    enum State: Equatable {
        case absent
        case starting
        case downloading(Double)
        case checking
        case ready
        case failed(String)

        var busy: Bool {
            switch self {
            case .starting, .downloading, .checking: true
            default: false
            }
        }
    }

    private(set) var states: [String: State] = [:]
    var banks: [SoundBank] { Sound.catalog?.soundBanks ?? [] }

    /// Set by the app delegate when iOS wakes the app for finished downloads.
    @ObservationIgnored var finishEvents: (() -> Void)?
    @ObservationIgnored private let downloads = Downloads()
    @ObservationIgnored private var session: URLSession!

    static let sessionID = "com.gnarhard.ziren.sound-banks"

    private init() {
        for b in banks { states[b.id] = SoundBankFiles.installed(b.id) != nil ? .ready : .absent }
        downloads.onEvent = { e in Task { @MainActor in SoundBankStore.shared.handle(e) } }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        session = URLSession(configuration: config, delegate: downloads, delegateQueue: nil)
        // Downloads that kept going while the app was closed.
        session.getAllTasks { tasks in
            let running = tasks.compactMap { t -> (String, Double)? in
                guard let id = t.taskDescription, t.state == .running else { return nil }
                return (id, t.progress.fractionCompleted)
            }
            Task { @MainActor in
                for (id, p) in running where SoundBankStore.shared.state(id) == .absent {
                    SoundBankStore.shared.states[id] = .downloading(p)
                }
            }
        }
    }

    func state(_ id: String) -> State { states[id] ?? .absent }

    func bank(_ id: String) -> SoundBank? { banks.first { $0.id == id } }

    func download(_ b: SoundBank) {
        guard !state(b.id).busy, state(b.id) != .ready else { return }
        if let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < b.sizeBytes * 2 {
            states[b.id] = .failed("Not enough space. Free up \(Self.megabytes(b.sizeBytes * 2)) and try again.")
            return
        }
        states[b.id] = .starting
        Task {
            do {
                let link = try await API.shared.soundBankLink(b.id)
                guard link.sha256 == b.sha256, link.sizeBytes == b.sizeBytes else {
                    states[b.id] = .failed("The server offered a different file. Update the app and try again.")
                    return
                }
                let task = session.downloadTask(with: link.url)
                task.taskDescription = b.id
                task.countOfBytesClientExpectsToReceive = b.sizeBytes
                states[b.id] = .downloading(0)
                task.resume()
            } catch let f as API.Failure where f.status == 503 {
                states[b.id] = .failed("Sound banks can't be downloaded right now. Try again later.")
            } catch {
                states[b.id] = .failed("Couldn't reach the server. Check your connection and try again.")
            }
        }
    }

    /// Deletes the bank. Sounds that played from it go back to the built-in bank.
    func remove(_ b: SoundBank) {
        let id = b.id
        session.getAllTasks { tasks in tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() } }
        let played = SoundChoices.instruments(using: id)
        SoundChoices.forget(id)
        states[id] = .absent
        let file = SoundBankFiles.file(for: id)
        Task {
            await BankCache.shared.drop(file)
            SoundBankFiles.delete(id)
            Player.shared.soundChanged(played)
        }
    }

    private func handle(_ e: Downloads.Event) {
        switch e {
        case let .progress(id, p):
            if state(id).busy { states[id] = .downloading(p) }
        case let .failed(id, message):
            if state(id).busy { states[id] = .failed(message) }
        case let .file(id, url):
            guard let b = bank(id) else { try? FileManager.default.removeItem(at: url); return }
            states[id] = .checking
            Task {
                let ok = await Task.detached(priority: .utility) { Self.install(url, as: b) }.value
                states[id] = ok ? .ready : .failed("The download was damaged. Try again.")
            }
        case .finishedEvents:
            finishEvents?()
            finishEvents = nil
        }
    }

    /// Moves a downloaded file into place if its size and sha256 match.
    nonisolated static func install(_ url: URL, as b: SoundBank) -> Bool {
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? check(url, size: b.sizeBytes, sha256: b.sha256)) == true else { return false }
        var dest = SoundBankFiles.file(for: b.id)
        SoundBankFiles.delete(b.id)
        guard (try? FileManager.default.moveItem(at: url, to: dest)) != nil else { return false }
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dest.setResourceValues(v)
        return true
    }

    /// Whether a file has this size and sha256 (lowercase hex).
    nonisolated static func check(_ url: URL, size: Int64, sha256: String) throws -> Bool {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs[.size] as? NSNumber)?.int64Value == size else { return false }
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hash = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }

    nonisolated static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// The background session's delegate. URLSession calls it on its own queue.
nonisolated final class Downloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case progress(String, Double)
        case file(String, URL)
        case failed(String, String)
        case finishedEvents
    }

    /// Set once, before the session exists.
    var onEvent: @Sendable (Event) -> Void = { _ in }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : downloadTask.countOfBytesClientExpectsToReceive
        guard total > 0 else { return }
        onEvent(.progress(id, min(1, Double(totalBytesWritten) / Double(total))))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            onEvent(.failed(id, "The download didn't start. Try again."))
            return
        }
        // The file is gone when this returns, so move it now.
        let keep = SoundBankFiles.directory.appendingPathComponent(".\(id).download")
        try? FileManager.default.removeItem(at: keep)
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            onEvent(.file(id, keep))
        } catch {
            onEvent(.failed(id, "Couldn't save the download. Free up some space and try again."))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription, let error else { return }
        if (error as? URLError)?.code == .cancelled { return }
        onEvent(.failed(id, "The download stopped. Check your connection and try again."))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onEvent(.finishedEvents)
    }
}

/// Hands iOS's "your downloads finished" wake-up to the store.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == SoundBankStore.sessionID else { return completionHandler() }
        SoundBankStore.shared.finishEvents = completionHandler
    }
}
