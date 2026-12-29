import Foundation
import Observation

/// Signing in by email, as contract/README.md describes it. The server gives
/// this phone a secret and mails a code; both are needed. The link in the
/// email only brings the code here.
@Observable
final class EmailSignIn {
    static let shared = EmailSignIn()

    /// An email is on its way, or in the inbox.
    nonisolated struct Waiting: Codable, Equatable {
        var email: String
        var request: String
        var sentAt: Date
        var expiresAt: Date
    }

    nonisolated enum Link: Equatable {
        case code(String)
        /// A sign-in link without its code.
        case broken
    }

    /// Seconds before another email can be asked for.
    nonisolated static let again = 30.0

    private(set) var waiting: Waiting?
    private(set) var isWorking = false
    /// What is in the code field, typed or brought by the link.
    var code = ""
    var error: String?
    /// Counts links opened, so the app can turn to Settings.
    private(set) var opened = 0

    @ObservationIgnored private let api: API
    @ObservationIgnored private let sync: SyncService
    /// The secret stays in the Keychain: iOS may close the app while the
    /// singer reads their mail.
    @ObservationIgnored private let keychain: String
    @ObservationIgnored private let now: () -> Date

    init(api: API = .shared, sync: SyncService = .shared, keychain: String = "email-sign-in", now: @escaping () -> Date = Date.init) {
        self.api = api
        self.sync = sync
        self.keychain = keychain
        self.now = now
        if let w: Waiting = Keychain.load(keychain) {
            if w.expiresAt > now() { waiting = w } else { Keychain.save(Waiting?.none, keychain) }
        }
    }

    /// The code in a link from a sign-in email, or nil for any other link.
    nonisolated static func link(_ url: URL) -> Link? {
        let found: String
        if url.scheme == "https", url.host == "ziren.gnarhard.com", url.path == "/signin" {
            found = url.fragment ?? ""
        } else if url.scheme == "ziren", url.host == "signin" {
            found = String(url.path.dropFirst())
        } else {
            return nil
        }
        return found.count == 6 && digits(found) == found ? .code(found) : .broken
    }

    /// The first six digits of what was typed or pasted.
    nonisolated static func digits(_ s: String) -> String {
        String(s.filter { ("0"..."9").contains($0) }.prefix(6))
    }

    func send(to address: String) async {
        let email = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWorking, !email.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let r = try await api.emailCode(to: email)
            error = nil
            code = ""
            wait(email: email, request: r.request, seconds: Double(r.expiresIn))
        } catch {
            self.error = error.localizedDescription
        }
    }

    func wait(email: String, request: String, seconds: Double) {
        waiting = Waiting(email: email, request: request, sentAt: now(), expiresAt: now().addingTimeInterval(seconds))
        Keychain.save(waiting, keychain)
    }

    /// Signs in with the code in the field.
    func verify() async {
        guard !isWorking else { return }
        guard let w = waiting, w.expiresAt > now() else {
            cancel()
            error = "That code is too old. Send a new email."
            return
        }
        guard code.count == 6 else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await api.signInWithEmail(request: w.request, code: code)
            cancel()
            Task { await sync.sync() }
        } catch let f as API.Failure where f.code == "code_expired" {
            cancel()
            error = f.message
        } catch let f as API.Failure where f.code == "bad_code" {
            code = ""
            error = f.message
        } catch {
            // No signal, say: the code is still good and still in the field.
            self.error = error.localizedDescription
        }
    }

    /// Forgets the email that was asked for.
    func cancel() {
        waiting = nil
        code = ""
        error = nil
        Keychain.save(Waiting?.none, keychain)
    }

    /// Takes a link from a sign-in email. False if it isn't one.
    func open(_ url: URL) -> Bool {
        guard let link = Self.link(url) else { return false }
        opened += 1
        if api.isSignedIn { return true }
        guard waiting != nil else {
            error = "That link is old, or was asked for on another phone. Send a new email."
            return true
        }
        switch link {
        case .broken: error = "That link is missing its code. Type the code from the email."
        case .code(let c):
            code = c
            Task { await verify() }
        }
        return true
    }
}
