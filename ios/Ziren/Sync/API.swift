import CryptoKit
import Foundation
import Security

/// The server's /api/v1, as contract/openapi.yaml describes it.
@Observable
final class API {
    static let shared = API()

    struct Tokens: Codable {
        var accessToken: String
        var refreshToken: String
        var userID: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", refreshToken = "refresh_token", userID = "user_id"
        }
    }

    struct Failure: LocalizedError {
        static let signedOut = Failure(status: 401, code: "signed_out", message: "Sign in first.")
        var status: Int
        var code: String
        var message: String
        var errorDescription: String? { message }
    }

    private(set) var tokens: Tokens?
    var isSignedIn: Bool { tokens != nil }

    @ObservationIgnored private let keychain: String
    @ObservationIgnored private let server: URL?

    /// Tests pass their own Keychain item and server.
    init(keychain: String = "tokens", server: URL? = nil) {
        self.keychain = keychain
        self.server = server
        tokens = Keychain.load(keychain)
    }

    var baseURL: URL {
        if let server { return server }
        if let s = UserDefaults.standard.string(forKey: "serverURL"), !s.isEmpty, let u = URL(string: s) { return u }
        let s = Bundle.main.object(forInfoDictionaryKey: "ZirenServerURL") as? String ?? "https://ziren.gnarhard.com"
        return URL(string: s) ?? URL(string: "https://ziren.gnarhard.com")!
    }

    // MARK: Sign-in

    /// A random nonce for Sign in with Apple, and its SHA-256 for Apple's request.
    static func makeNonce() -> (raw: String, hashed: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let raw = Data(bytes).base64EncodedString()
        let hashed = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return (raw, hashed)
    }

    func signInWithApple(identityToken: String, nonce: String, authorizationCode: String?) async throws {
        var body = ["identity_token": identityToken, "nonce": nonce]
        // Lets the server end the link with Apple if the account is deleted.
        body["authorization_code"] = authorizationCode
        let t: Tokens = try await send("POST", "/api/v1/auth/apple", body: body, auth: false)
        setTokens(t)
    }

    nonisolated struct EmailRequest: Decodable, Sendable {
        /// The secret that goes back with the code.
        var request: String
        var expiresIn: Int
        enum CodingKeys: String, CodingKey { case request, expiresIn = "expires_in" }
    }

    /// Mails a sign-in link and code to an address.
    func emailCode(to email: String) async throws -> EmailRequest {
        try await send("POST", "/api/v1/auth/email", body: ["email": email], auth: false)
    }

    func signInWithEmail(request: String, code: String) async throws {
        let t: Tokens = try await send("POST", "/api/v1/auth/email/verify", body: ["request": request, "code": code], auth: false)
        setTokens(t)
    }

    #if DEBUG
    func signInDev() async throws {
        let t: Tokens = try await send("POST", "/api/v1/auth/dev", auth: false)
        setTokens(t)
    }
    #endif

    func signOut() async {
        if let r = tokens?.refreshToken {
            let _: Empty? = try? await send("POST", "/api/v1/auth/signout", body: ["refresh_token": r], auth: false)
        }
        setTokens(nil)
    }

    /// Not private, for tests.
    func setTokens(_ t: Tokens?) {
        tokens = t
        Keychain.save(t, keychain)
    }

    private func refresh() async throws {
        guard let r = tokens?.refreshToken else { throw Failure.signedOut }
        do {
            let t: Tokens = try await send("POST", "/api/v1/auth/refresh", body: ["refresh_token": r], auth: false)
            // Signed out, or in as someone else, meanwhile: these are not theirs.
            if tokens?.refreshToken == r { setTokens(t) }
        } catch let f as Failure where f.status == 401 {
            if tokens?.refreshToken == r { setTokens(nil) }
            throw f
        }
    }

    // MARK: Endpoints

    func pull(since: String?) async throws -> PullResponse {
        var path = "/api/v1/sync"
        if let since, let q = since.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "?since=\(q)" }
        return try await send("GET", path)
    }

    func push(_ c: Changes) async throws -> PushResponse {
        try await send("POST", "/api/v1/sync", raw: try Wire.encoder().encode(c))
    }

    struct Me: Decodable {
        var userID: String
        var displayName: String?
        /// Nil for an Apple account.
        var email: String?
        enum CodingKeys: String, CodingKey { case userID = "user_id", displayName = "display_name", email }
    }

    func me() async throws -> Me { try await send("GET", "/api/v1/me") }

    /// Trimmed by the server; must be 1 to 40 characters.
    func setDisplayName(_ name: String) async throws -> Me {
        try await send("PATCH", "/api/v1/me", body: ["display_name": name])
    }

    /// Erases the singer on the server, then forgets the tokens, which no longer work.
    func deleteAccount() async throws {
        let _: Empty? = try await send("DELETE", "/api/v1/me")
        setTokens(nil)
    }

    /// Every shared pack, the same list for everyone. Needs no sign-in.
    func discover() async throws -> [DiscoverPack] {
        let r: DiscoverResponse = try await send("GET", "/api/v1/discover", auth: false)
        return r.packs
    }

    /// Why a shared pack is reported, as the contract names it.
    enum ReportReason: String, CaseIterable {
        case offensive, harmful, spam, copied, blocked
    }

    /// Tells the moderator about a shared pack. Needs no sign-in, and doesn't say who is asking.
    func report(pack id: String, _ reason: ReportReason) async throws {
        let _: Empty? = try await send("POST", "/api/v1/discover/\(id)/reports", body: ["reason": reason.rawValue], auth: false)
    }

    struct ConnectCode: Decodable {
        var code: String
        var expiresAt: Date
        enum CodingKeys: String, CodingKey { case code, expiresAt = "expires_at" }
    }

    func connectCode() async throws -> ConnectCode { try await send("POST", "/api/v1/connect-codes") }

    func disconnectClaude() async throws {
        let _: Empty? = try await send("DELETE", "/api/v1/connections")
    }

    struct Upload: Decodable {
        var exists: Bool
        var uploadURL: URL?
        var headers: [String: String]?
        enum CodingKeys: String, CodingKey { case exists, uploadURL = "upload_url", headers }
    }

    /// Uploads a cue recording or an exercise's audio or video, unless the server has it.
    func uploadBlob(_ file: URL, sha: String, contentType: String) async throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let u: Upload = try await send("POST", "/api/v1/blobs", body: ["sha256": sha, "size": data.count, "content_type": contentType])
        guard !u.exists, let url = u.uploadURL else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        for (k, v) in u.headers ?? [:] { req.setValue(v, forHTTPHeaderField: k) }
        let (_, resp) = try await URLSession.shared.upload(for: req, from: data)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, code: "upload_failed", message: "The file didn't upload.")
        }
    }

    func downloadBlob(sha: String, to file: URL) async throws {
        struct Link: Decodable { var url: URL }
        let link: Link = try await send("GET", "/api/v1/blobs/\(sha)")
        let (tmp, resp) = try await URLSession.shared.download(from: link.url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: tmp, to: file)
    }

    /// Where to download a catalog sound bank. Needs no sign-in.
    nonisolated struct SoundBankLink: Decodable, Sendable {
        var url: URL
        var expiresAt: Date
        var sha256: String
        var sizeBytes: Int64

        enum CodingKeys: String, CodingKey {
            case url, sha256, expiresAt = "expires_at", sizeBytes = "size_bytes"
        }
    }

    func soundBankLink(_ id: String) async throws -> SoundBankLink {
        try await send("GET", "/api/v1/sound-banks/\(id)", auth: false)
    }

    // MARK: Plumbing

    private struct Empty: Decodable {}
    private struct ErrorBody: Decodable {
        struct E: Decodable { var code: String; var message: String }
        var error: E
    }

    private func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, raw: Data? = nil,
                                    auth: Bool = true, retried: Bool = false) async throws -> T {
        var req = URLRequest(url: baseURL.appending(path: path.components(separatedBy: "?")[0]))
        if let q = path.components(separatedBy: "?").dropFirst().first {
            req.url = URL(string: req.url!.absoluteString + "?" + q)
        }
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let raw {
            req.httpBody = raw
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sender = tokens
        if auth {
            guard let t = sender else { throw Failure.signedOut }
            req.setValue("Bearer \(t.accessToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, auth, !retried {
            // Never again as someone else, who may have signed in meanwhile.
            guard tokens?.userID == sender?.userID else { throw Failure.signedOut }
            if tokens?.accessToken == sender?.accessToken { try await refresh() }
            guard tokens?.userID == sender?.userID else { throw Failure.signedOut }
            return try await send(method, path, body: body, raw: raw, auth: auth, retried: true)
        }
        guard (200..<300).contains(status) else {
            let e = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw Failure(status: status, code: e?.error.code ?? "http_\(status)", message: e?.error.message ?? "The server answered \(status).")
        }
        if T.self == Empty?.self || data.isEmpty, let none = Empty?.none as? T { return none }
        return try Wire.decoder().decode(T.self, from: data)
    }
}

/// The sign-in tokens, and the secret of a sign-in under way, in the
/// Keychain, readable after first unlock so a warm-up started from the lock
/// screen can still sync.
enum Keychain {
    private static let service = "com.gnarhard.ziren"

    static func load<T: Decodable>(_ account: String) -> T? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ t: T?, _ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let t, let data = try? JSONEncoder().encode(t) else { return }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
