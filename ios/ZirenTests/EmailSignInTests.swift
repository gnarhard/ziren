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

    private func scratch() -> UserDefaults { UserDefaults(suiteName: "test-\(UUID().uuidString)")! }
}
