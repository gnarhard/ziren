import AppIntents
import SwiftUI

@main
struct ZirenApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase
    @State private var store = LibraryStore.shared
    @State private var player = Player.shared
    @State private var sync = SyncService.shared
    @State private var api = API.shared

    init() {
        ZirenShortcuts.updateAppShortcutParameters()
        Theme.applyAppearance()
        // Reconnects to sound bank downloads that ran while the app was closed.
        _ = SoundBankStore.shared
        #if DEBUG
        if let id = UserDefaults.standard.string(forKey: "ZirenFinish"), let r = LibraryStore.shared.routine(id) {
            Player.shared.pretendCompleted(r)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(player)
                .environment(sync)
                .environment(api)
                .tint(Theme.onGround)
                .foregroundStyle(Theme.onGround)
                .preferredColorScheme(.light)
                .onOpenURL { url in handle(url) }
                #if DEBUG
                .task { await debugLaunch() }
                #endif
        }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await sync.sync() } }
        }
    }

    #if DEBUG
    /// Launch arguments for simulator testing:
    ///   -ZirenDevSync YES        sign in to the local server's test singer and sync
    ///   -ZirenAutoplay <id>      start a routine
    ///   -ZirenFinish <id>        show a routine's finish (with -ZirenFinishAt <seconds>, one moment of it)
    ///   -ZirenDownloadBank <id>  download a catalog sound bank
    ///   -ZirenEmailSignIn <address>|ask  ask for a sign-in email, or only for the address
    private func debugLaunch() async {
        let d = UserDefaults.standard
        if d.bool(forKey: "ZirenDevSync") {
            if !api.isSignedIn { try? await api.signInDev() }
            // A new local database is a new account; nothing here is worth asking about.
            if sync.mustSwitch { await sync.switchAccount() } else { await sync.sync() }
        }
        if let address = d.string(forKey: "ZirenEmailSignIn"), address != "ask", !api.isSignedIn { await EmailSignIn.shared.send(to: address) }
        if let id = d.string(forKey: "ZirenDownloadBank"), let b = SoundBankStore.shared.bank(id) {
            SoundBankStore.shared.download(b)
        }
        if let id = d.string(forKey: "ZirenAutoplay"), let r = store.routine(id) {
            try? await player.start(r)
        }
    }
    #endif

    /// A sign-in link from an email, or ziren://play/<routine id>, from the
    /// widget's tap on a routine name.
    private func handle(_ url: URL) {
        if EmailSignIn.shared.open(url) { return }
        guard url.scheme == "ziren", url.host == "play", let id = url.pathComponents.dropFirst().first,
              let r = store.routine(id) else { return }
        Task { try? await player.start(r) }
    }
}

/// Phrases Siri knows without setup.
struct ZirenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRoutineIntent(), phrases: [
            "Warm up with \(.applicationName)",
            "Start my \(.applicationName) warm-up",
            "Start \(\.$routine) in \(.applicationName)",
            "Warm up with \(\.$routine) in \(.applicationName)",
        ], shortTitle: "Warm Up", systemImageName: "music.mic")
        AppShortcut(intent: StopWarmupIntent(), phrases: [
            "Stop \(.applicationName)",
            "Stop my \(.applicationName) warm-up",
        ], shortTitle: "Stop", systemImageName: "stop.fill")
    }
}
