import AuthenticationServices
import SwiftUI

struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(API.self) private var api
    @Environment(SyncService.self) private var sync
    @State private var nonce = API.makeNonce()
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var signInError: String?
    @State private var tone = TonePlayer()
    #if DEBUG
    @AppStorage("serverURL") private var serverURL = ""
    @State private var openSounds = UserDefaults.standard.bool(forKey: "ZirenOpenSounds")
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RangeNoteRow(title: "Lowest note", end: .low, midi: setting(\.vocalLow),
                                 allowed: 28...max(28, min(84, store.settings.vocalHigh - 1)), tone: tone)
                    RangeNoteRow(title: "Highest note", end: .high, midi: setting(\.vocalHigh),
                                 allowed: min(84, max(28, store.settings.vocalLow + 1))...84, tone: tone)
                } header: {
                    Eyebrow(text: "Your range")
                } footer: {
                    GroundFooter("Claude keeps every exercise it writes inside this range, and Ziren warns you when one leaves it.")
                }
                .listRowBackground(Theme.surface)
                Section {
                    NavigationLink {
                        VoicePickerView()
                    } label: {
                        LabeledContent("Voice", value: VoicePickerView.currentName(store.settings))
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Speaking speed")
                            Spacer()
                            Text(Self.speedLabel(store.settings.speechRate ?? 0.5))
                                .font(Theme.mono(15, relativeTo: .body))
                                .foregroundStyle(Theme.secondary)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        Slider(value: Binding(get: { store.settings.speechRate ?? 0.5 }, set: { v in
                            var s = store.settings
                            s.speechRate = v
                            store.save(s)
                        }), in: 0.3...0.65)
                    }
                } header: {
                    Eyebrow(text: "Spoken cues")
                }
                .listRowBackground(Theme.surface)
                Section {
                    NavigationLink {
                        SoundsView()
                    } label: {
                        LabeledContent("Sounds", value: "Banks and credits")
                    }
                } header: {
                    Eyebrow(text: "Sounds")
                }
                .listRowBackground(Theme.surface)
                Section {
                    if api.isSignedIn {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your name").font(Theme.body(13, .bold, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                            TextField("How other singers see you", text: $name,
                                      prompt: Text("How other singers see you").foregroundStyle(Theme.secondary))
                                .font(Theme.body(17))
                                .textContentType(.name)
                                .submitLabel(.done)
                                .focused($nameFocused)
                                .onChange(of: name) { _, v in if v.count > 40 { name = String(v.prefix(40)) } }
                                .onSubmit { sync.setDisplayName(name) }
                            Text("Shown on packs you share, as “by \(nameShown)”.")
                                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 4)
                        .onChange(of: nameFocused) { _, f in if !f { sync.setDisplayName(name) } }
                        NavigationLink("Connect Claude") { ConnectClaudeView() }
                        LabeledContent("Synced", value: sync.lastSynced?.formatted(.relative(presentation: .named)) ?? "Not yet")
                        if let e = sync.lastError { Text(e).font(.caption).foregroundStyle(Theme.coral) }
                        Button("Sync now") { Task { await sync.sync() } }.disabled(sync.isSyncing)
                        Button("Sign out", role: .destructive) { Task { await api.signOut() } }
                    } else {
                        SignInWithAppleButton(.signIn) { req in
                            nonce = API.makeNonce()
                            req.requestedScopes = []
                            req.nonce = nonce.hashed
                        } onCompletion: { result in
                            Task { await finishSignIn(result) }
                        }
                        .signInWithAppleButtonStyle(.white)
                        .frame(height: 48)
                        #if DEBUG
                        Button("Dev sign-in (local server)") {
                            Task {
                                do { try await api.signInDev(); await sync.sync() } catch { signInError = error.localizedDescription }
                            }
                        }
                        #endif
                        if let signInError { Text(signInError).font(.caption).foregroundStyle(Theme.coral) }
                    }
                } header: {
                    Eyebrow(text: "Account")
                } footer: {
                    GroundFooter("Signing in backs up your warm-ups, keeps your devices in step, and lets Claude build routines for you. Ziren works fully without it.")
                }
                .listRowBackground(Theme.surface)
                #if DEBUG
                Section {
                    TextField("Server URL (blank for default)", text: $serverURL,
                              prompt: Text("Server URL (blank for default)").foregroundStyle(Theme.secondary))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    LabeledContent("Using", value: api.baseURL.absoluteString)
                } header: {
                    Eyebrow(text: "Developer")
                }
                .listRowBackground(Theme.surface)
                #endif
            }
            .figureList()
            .font(Theme.body(16))
            .safeAreaInset(edge: .top, spacing: 0) {
                Text("Settings").font(Theme.title(34)).foregroundStyle(Theme.onGround).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 4)
                    .background(Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            #if DEBUG
            .navigationDestination(isPresented: $openSounds) { SoundsView() }
            #endif
        }
        .onAppear { name = sync.displayName ?? "" }
        .onChange(of: sync.displayName) { _, n in if !nameFocused { name = n ?? "" } }
        .onDisappear { tone.stop() }
    }

    /// The speech rate as a multiple of the normal rate (0.5): 0.6× to 1.3×.
    static func speedLabel(_ rate: Double) -> String {
        let x = (rate / 0.5 * 10).rounded() / 10
        return x == 1 ? "1.0× (normal)" : String(format: "%.1f×", x)
    }

    private var nameShown: String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "you" : t
    }

    private func setting(_ path: WritableKeyPath<Settings, Int>) -> Binding<Int> {
        Binding(get: { store.settings[keyPath: path] }, set: { v in
            var s = store.settings
            s[keyPath: path] = v
            if s.vocalLow >= s.vocalHigh { return }
            store.save(s)
            SyncService.shared.soon()
        })
    }

    private func finishSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else {
                signInError = "Apple didn't send a sign-in token. Try again."
                return
            }
            do {
                try await api.signInWithApple(identityToken: token, nonce: nonce.raw)
                signInError = nil
                await sync.sync()
            } catch {
                signInError = error.localizedDescription
            }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { signInError = error.localizedDescription }
        }
    }
}

struct ConnectClaudeView: View {
    @Environment(API.self) private var api
    @State private var code: API.ConnectCode?
    @State private var error: String?
    @State private var disconnected = false

    var body: some View {
        Form {
            Section {
                Text("Claude can build and change your warm-ups: ask it for “a 10-minute routine for a rock gig” and it shows up here.")
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. In Claude, open Settings → Connectors → Add custom connector.")
                    Text("2. Paste this address:")
                    Text(api.baseURL.appending(path: "mcp").absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                    Text("3. When Claude asks for a code, type the one below.")
                }
                .font(.callout)
            }
            .listRowBackground(Theme.surface)
            Section {
                if let code {
                    Text(code.code.map(String.init).joined(separator: " "))
                        .font(.system(size: 40, weight: .bold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                        .accessibilityLabel("Code \(code.code.map(String.init).joined(separator: " "))")
                    Text("Works once, until \(code.expiresAt.formatted(date: .omitted, time: .shortened)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(code == nil ? "Get a code" : "Get a new code") {
                    Task {
                        do { code = try await api.connectCode(); error = nil } catch { self.error = error.localizedDescription }
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(Theme.coral) }
            }
            .listRowBackground(Theme.surface)
            Section {
                Button("Disconnect Claude", role: .destructive) {
                    Task {
                        do { try await api.disconnectClaude(); disconnected = true } catch { self.error = error.localizedDescription }
                    }
                }
                if disconnected { Text("Claude can't reach your warm-ups any more.").font(.caption) }
            }
            .listRowBackground(Theme.surface)
        }
        .figureList()
        .navigationTitle("Connect Claude")
        .figureBackButton()
    }
}
