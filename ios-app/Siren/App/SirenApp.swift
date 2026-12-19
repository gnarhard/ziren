import AppIntents
import SwiftUI

@main
struct SirenApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var store = LibraryStore.shared
    @State private var player = Player.shared
    @State private var sync = SyncService.shared
    @State private var api = API.shared

    init() {
        SirenShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(store)
                .environment(player)
                .environment(sync)
                .environment(api)
                .tint(.siren)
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
    ///   -SirenDevSync YES        sign in to the local server's test singer and sync
    ///   -SirenAutoplay <id>      start a routine
    private func debugLaunch() async {
        let d = UserDefaults.standard
        if d.bool(forKey: "SirenDevSync") {
            if !api.isSignedIn { try? await api.signInDev() }
            await sync.sync()
        }
        if let id = d.string(forKey: "SirenAutoplay"), let r = store.routine(id) {
            try? await player.start(r)
        }
    }
    #endif

    /// siren://play/<routine id>, from the widget's tap on a routine name.
    private func handle(_ url: URL) {
        guard url.scheme == "siren", url.host == "play", let id = url.pathComponents.dropFirst().first,
              let r = store.routine(id) else { return }
        Task { try? await player.start(r) }
    }
}

extension Color {
    static let siren = Color(red: 0xE0 / 255, green: 0x45 / 255, blue: 0x7B / 255)
}

/// Phrases Siri knows without setup.
struct SirenShortcuts: AppShortcutsProvider {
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
