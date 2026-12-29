import Foundation
import Testing
@testable import Ziren

@Suite(.serialized) @MainActor struct EmailSignInTests {
    private func url(_ s: String) -> URL { URL(string: s)! }

    @Test func readsTheCodeFromEitherLink() {
        #expect(EmailSignIn.link(url("https://ziren.gnarhard.com/signin#123456")) == .code("123456"))
        #expect(EmailSignIn.link(url("ziren://signin/123456")) == .code("123456"))
        // Ours, but cut short: say so rather than do nothing.
        #expect(EmailSignIn.link(url("https://ziren.gnarhard.com/signin")) == .broken)
        #expect(EmailSignIn.link(url("https://ziren.gnarhard.com/signin#12345")) == .broken)
        #expect(EmailSignIn.link(url("ziren://signin/12345a")) == .broken)
        // Not sign-in links.
        #expect(EmailSignIn.link(url("ziren://play/123456")) == nil)
        #expect(EmailSignIn.link(url("https://example.com/signin#123456")) == nil)
        #expect(EmailSignIn.link(url("https://ziren.gnarhard.com/support#123456")) == nil)
    }

    @Test func cleansATypedCode() {
        #expect(EmailSignIn.digits(" 123 456\n") == "123456")
        #expect(EmailSignIn.digits("123-4567") == "123456")
        #expect(EmailSignIn.digits("٣٤") == "")
        #expect(EmailSignIn.digits("") == "")
    }

    /// iOS can close the app while the singer is in Mail.
    @Test func aWaitingRequestOutlivesTheApp() {
        let keychain = "test-email-\(UUID().uuidString)"
        let api = API(keychain: "\(keychain)-tokens", server: url("http://127.0.0.1:9"))
        let sync = SyncService(api: api, store: LibraryStore(url: nil), defaults: scratch())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = EmailSignIn(api: api, sync: sync, keychain: keychain, now: { now })
        first.wait(email: "a@example.com", request: "secret", seconds: 600)
        let second = EmailSignIn(api: api, sync: sync, keychain: keychain, now: { now.addingTimeInterval(599) })
        #expect(second.waiting?.email == "a@example.com" && second.waiting?.request == "secret")
        let late = EmailSignIn(api: api, sync: sync, keychain: keychain, now: { now.addingTimeInterval(600) })
        #expect(late.waiting == nil)
        first.cancel()
        #expect(EmailSignIn(api: api, sync: sync, keychain: keychain, now: { now }).waiting == nil)
    }

    @Test func aLinkWithNothingWaitingSaysWhatToDo() async {
        let api = API(keychain: "test-\(UUID().uuidString)", server: url("http://127.0.0.1:9"))
        let sync = SyncService(api: api, store: LibraryStore(url: nil), defaults: scratch())
        let e = EmailSignIn(api: api, sync: sync, keychain: "test-email-\(UUID().uuidString)")
        #expect(!e.open(url("ziren://play/x")))
        #expect(e.opened == 0)
        #expect(e.open(url("ziren://signin/123456")))
        #expect(e.opened == 1)
        #expect(e.error?.contains("Send a new email") == true)
        // Signed in already, such as by tapping the link twice: nothing to say.
        api.setTokens(.init(accessToken: "a", refreshToken: "r", userID: "me"))
        e.error = nil
        #expect(e.open(url("ziren://signin/123456")))
        #expect(e.error == nil)
        api.setTokens(nil)
    }

    /// A different account's library replaces this phone's, so nothing may
    /// happen until the singer says so.
    @Test func aDifferentAccountWaitsForAYes() async throws {
        let api = API(keychain: "test-\(UUID().uuidString)", server: url("http://127.0.0.1:9"))
        let store = LibraryStore(url: nil), defaults = scratch()
        let sync = SyncService(api: api, store: store, defaults: defaults)
        let mine = Routine(name: "Only on this phone")

        // The first account on a phone keeps what is there.
        store.save(mine)
        api.setTokens(.init(accessToken: "a", refreshToken: "r", userID: "first"))
        await sync.sync()
        #expect(!sync.mustSwitch)
        #expect(store.routine(mine.id) != nil)

        api.setTokens(.init(accessToken: "b", refreshToken: "r", userID: "second"))
        #expect(sync.mustSwitch)
        await sync.sync()
        #expect(sync.mustSwitch)
        #expect(store.routine(mine.id) != nil && !store.dirty.isEmpty)
        // The app closed and opened again asks again.
        #expect(SyncService(api: api, store: store, defaults: defaults).mustSwitch)

        await sync.keepAccount()
        #expect(!api.isSignedIn && !sync.mustSwitch)
        #expect(store.routine(mine.id) != nil && !store.dirty.isEmpty)

        api.setTokens(.init(accessToken: "b", refreshToken: "r", userID: "second"))
        await sync.switchAccount()
        #expect(!sync.mustSwitch)
        #expect(store.routine(mine.id) == nil && store.dirty.isEmpty)
        #expect(!store.routines.isEmpty)
        api.setTokens(nil)
    }

    /// Signing out and in to another account while a sync is under way: what
    /// is left of the first account's sync must not reach the second.
    @Test func aSyncStopsWhenTheAccountChanges() async throws {
        for step in ["GET /api/v1/me", "GET /api/v1/sync", "POST /api/v1/sync"] {
            let api = API(keychain: "test-\(UUID().uuidString)", server: url("http://stub.test"))
            let store = LibraryStore(url: nil), defaults = scratch()
            let sync = SyncService(api: api, store: store, defaults: defaults)
            let mine = Routine(name: "Mine")
            store.save(mine)
            api.setTokens(.init(accessToken: "first", refreshToken: "r1", userID: "first"))
            StubServer.reset()
            StubServer.onRequest = { request, _ in
                if request == step {
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated { api.setTokens(.init(accessToken: "second", refreshToken: "r2", userID: "second")) }
                    }
                }
            }
            URLProtocol.registerClass(StubServer.self)
            defer { URLProtocol.unregisterClass(StubServer.self) }
            await sync.sync()
            #expect(sync.mustSwitch)
            #expect(!StubServer.seen.isEmpty)
            #expect(!StubServer.seen.contains { $0.contains("second") }, "after \(step): \(StubServer.seen)")
            // Pushed to the first account, or still waiting to be.
            let pushed = StubServer.seen.contains("POST /api/v1/sync first")
            #expect(store.dirty.isEmpty == pushed, "after \(step)")
            #expect(sync.lastError == nil)
            api.setTokens(nil)
        }
    }

    /// A request refused as the first account is not sent again as the second.
    @Test func aRefusedRequestIsNotRetriedAsSomeoneElse() async throws {
        let api = API(keychain: "test-\(UUID().uuidString)", server: url("http://stub.test"))
        api.setTokens(.init(accessToken: "first", refreshToken: "r1", userID: "first"))
        StubServer.reset()
        StubServer.onRequest = { request, _ in
            guard request == "GET /api/v1/me" else { return }
            StubServer.status = 401
            DispatchQueue.main.sync {
                MainActor.assumeIsolated { api.setTokens(.init(accessToken: "second", refreshToken: "r2", userID: "second")) }
            }
        }
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        await #expect(throws: API.Failure.self) { _ = try await api.me() }
        #expect(StubServer.seen == ["GET /api/v1/me first"])
        #expect(api.tokens?.userID == "second")
        api.setTokens(nil)
    }

    private func scratch() -> UserDefaults { UserDefaults(suiteName: "test-\(UUID().uuidString)")! }
}

/// Answers for http://stub.test, so a test can act in the middle of a request.
nonisolated final class StubServer: URLProtocol, @unchecked Sendable {
    /// "GET /api/v1/me first": the request, and the token it was sent with.
    nonisolated(unsafe) static var seen: [String] = []
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var onRequest: (@Sendable (_ request: String, _ token: String) -> Void)?

    static func reset() { seen = []; status = 200; onRequest = nil }

    override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "stub.test" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let what = "\(request.httpMethod ?? "") \(request.url?.path ?? "")"
        let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? "-"
        Self.seen.append("\(what) \(token)")
        Self.onRequest?(what, token)
        let body = switch what {
        case "GET /api/v1/me": #"{"user_id":"\#(token)","display_name":null,"email":null}"#
        case "GET /api/v1/sync": #"{"packs":[],"routines":[],"exercises":[],"settings":null,"cursor":"c","has_more":false}"#
        case "POST /api/v1/sync": #"{"accepted":1,"rejected":[]}"#
        default: "{}"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
