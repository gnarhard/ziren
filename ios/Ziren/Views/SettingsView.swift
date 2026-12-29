import AuthenticationServices
import SwiftUI

struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(API.self) private var api
    @Environment(SyncService.self) private var sync
    private let blocked = BlockedSingers.shared
    private let email = EmailSignIn.shared
    /// The last sign-in link the form scrolled to the account for.
    @State private var linkShown = 0
    @State private var voiceName = "Automatic"
    @State private var nonce = API.makeNonce()
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var signInError: String?
    @State private var askingDeleteAccount = false
    @State private var deletingAccount = false
    @State private var deleteError: String?
    @State private var tone = TonePlayer()
    #if DEBUG
    @AppStorage("serverURL") private var serverURL = ""
    @State private var openSounds = UserDefaults.standard.bool(forKey: "ZirenOpenSounds")
    /// -ZirenOpenSettings voice|connect|credits|account|blocked, for screenshots.
    @State private var openScreen = UserDefaults.standard.string(forKey: "ZirenOpenSettings")
    #endif

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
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
                    FigureLink("Voice", value: voiceName) { VoicePickerView() }
                        .task(id: store.settings.voiceID) { voiceName = await Cues.voiceName(store.settings.voiceID) }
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
                    FigureLink("Sounds", value: "Banks and credits") { SoundsView() }
                } header: {
                    Eyebrow(text: "Sounds")
                }
                .listRowBackground(Theme.surface)
                Section {
                    if api.isSignedIn, sync.mustSwitch {
                        DifferentAccountRow()
                    } else if api.isSignedIn {
                        if let account = sync.account {
                            HStack {
                                Text("Signed in with")
                                Spacer(minLength: 8)
                                Text(account).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            .accessibilityElement(children: .combine)
                        }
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
                        FigureLink("Connect Claude") { ConnectClaudeView() }
                        HStack {
                            Text("Synced")
                            Spacer(minLength: 8)
                            Text(sync.lastSynced?.formatted(.relative(presentation: .named)) ?? "Not yet")
                                .foregroundStyle(Theme.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        if let e = sync.lastError { problem(e) }
                        Button { Task { await sync.sync() } } label: { rowAction("Sync now", Theme.lightGold) }
                            .buttonStyle(.plain)
                            .disabled(sync.isSyncing)
                            .opacity(sync.isSyncing ? 0.45 : 1)
                        Button(role: .destructive) { Task { await api.signOut() } } label: { rowAction("Sign out", Theme.coral) }
                            .buttonStyle(.plain)
                            .disabled(deletingAccount)
                        deleteAccountRow.id("account")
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
                        EmailSignInRows {
                            Task {
                                try? await Task.sleep(for: .milliseconds(350)) // the keyboard comes up first
                                withAnimation { scroll.scrollTo("sign-in", anchor: .top) }
                            }
                        }
                            .listRowSeparator(.hidden)
                        #if DEBUG
                        Button {
                            Task {
                                do { try await api.signInDev(); await sync.sync() } catch { signInError = error.localizedDescription }
                            }
                        } label: { rowAction("Dev sign-in (local server)", Theme.lightGold) }
                            .buttonStyle(.plain)
                        #endif
                        if let signInError { problem(signInError) }
                    }
                } header: {
                    Eyebrow(text: "Account")
                } footer: {
                    GroundFooter("Signing in backs up your routines, keeps your devices in step, and lets Claude build new ones for you. Ziren works fully without it.")
                }
                .listRowBackground(Theme.surface)
                .id("sign-in")
                if !blocked.singers.isEmpty {
                    Section {
                        ForEach(blocked.singers) { s in
                            HStack {
                                Text(s.name ?? "A singer with no name").lineLimit(1)
                                Spacer(minLength: 8)
                                Button("Unblock") { blocked.unblock(s.id) }.buttonStyle(QuietButtonStyle())
                                    .accessibilityLabel("Unblock \(s.name ?? "a singer with no name")")
                            }
                        }
                    } header: {
                        Eyebrow(text: "Blocked singers")
                    } footer: {
                        GroundFooter("Their packs don't show in Discover on this phone.")
                    }
                    .listRowBackground(Theme.surface)
                }
                #if DEBUG
                Section {
                    TextField("Server URL (blank for default)", text: $serverURL,
                              prompt: Text("Server URL (blank for default)").foregroundStyle(Theme.secondary))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .submitLabel(.done)
                    HStack {
                        Text("Using")
                        Spacer(minLength: 8)
                        Text(api.baseURL.absoluteString).font(Theme.mono(13, relativeTo: .footnote))
                            .foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                } header: {
                    Eyebrow(text: "Developer")
                }
                .listRowBackground(Theme.surface)
                #endif
            }
            .figureList()
            .scrollDismissesKeyboard(.interactively)
            .font(Theme.body(16))
            .task {
                guard linkShown != email.opened else { return }
                linkShown = email.opened
                try? await Task.sleep(for: .milliseconds(300)) // the form has to be laid out first
                withAnimation { scroll.scrollTo("sign-in", anchor: .center) }
            }
            #if DEBUG
            .task {
                if openScreen == "blocked" {
                    openScreen = nil
                    try? await Task.sleep(for: .seconds(2))
                    if let id = blocked.singers.first?.id { scroll.scrollTo(id, anchor: .center) }
                }
                guard openScreen == "account" else { return }
                openScreen = nil
                askingDeleteAccount = true
                try? await Task.sleep(for: .seconds(2)) // past the dev sign-in
                scroll.scrollTo(api.isSignedIn && !sync.mustSwitch ? "account" : "sign-in", anchor: .center)
            }
            #endif
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Text("Settings").font(Theme.title(34)).foregroundStyle(Theme.onGround).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 4)
                    .background(Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            #if DEBUG
            .navigationDestination(isPresented: $openSounds) { SoundsView() }
            .navigationDestination(isPresented: Binding(get: { openScreen != nil && openScreen != "account" && openScreen != "blocked" }, set: { if !$0 { openScreen = nil } })) {
                switch openScreen {
                case "voice": VoicePickerView()
                case "connect": ConnectClaudeView()
                default: CreditsView()
                }
            }
            #endif
        }
        // A sign-in link closes any screen open here and starts at the account.
        .id(email.opened)
        .onAppear { name = sync.displayName ?? "" }
        .onChange(of: sync.displayName) { _, n in if !nameFocused { name = n ?? "" } }
        .onDisappear { tone.stop() }
    }

    /// Deleting the account asks in the row itself. The routines on the phone stay.
    @ViewBuilder private var deleteAccountRow: some View {
        if askingDeleteAccount {
            DeleteQuestion(question: "Delete account?", detail: "Erases it from the server for good. Routines on this phone stay.",
                           cancel: { askingDeleteAccount = false; deleteError = nil }, delete: deleteAccount)
                .disabled(deletingAccount)
                .opacity(deletingAccount ? 0.45 : 1)
                .padding(.vertical, 4)
        } else {
            Button(role: .destructive) { askingDeleteAccount = true } label: { rowAction("Delete account", Theme.coral) }
                .buttonStyle(.plain)
        }
        if let deleteError { problem(deleteError) }
    }

    private func deleteAccount() {
        guard !deletingAccount else { return }
        deletingAccount = true
        deleteError = nil
        Task {
            do {
                try await sync.deleteAccount()
                askingDeleteAccount = false
            } catch {
                deleteError = "Your account wasn't deleted. \(error.localizedDescription)"
            }
            deletingAccount = false
        }
    }

    /// The speech rate as a multiple of the normal rate (0.5): 0.6× to 1.3×.
    static func speedLabel(_ rate: Double) -> String {
        let x = (rate / 0.5 * 10).rounded() / 10
        return x == 1 ? "1.0× (normal)" : String(format: "%.1f×", x)
    }

    /// A row that does something when tapped: its words in the figure's
    /// colours, since a form tints a plain button with the system's.
    private func rowAction(_ title: String, _ color: Color) -> some View {
        Text(title).font(Theme.body(16, .semibold)).foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.coral)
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
            let code = cred.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            do {
                try await api.signInWithApple(identityToken: token, nonce: nonce.raw, authorizationCode: code)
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
                Text("Claude can build and change your routines: ask it for “a 10-minute warm-up for a rock gig” and it shows up here.")
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. In Claude, open Settings → Connectors → Add custom connector.")
                    Text("2. Paste this address:")
                    Text(api.baseURL.appending(path: "mcp").absoluteString)
                        .font(Theme.mono(14, relativeTo: .callout)).foregroundStyle(Theme.lightGold).textSelection(.enabled)
                    Text("3. When Claude asks for a code, type the one below.")
                }
                .font(Theme.body(15, relativeTo: .callout))
            }
            .listRowBackground(Theme.surface)
            Section {
                if let code {
                    Text(code.code.map(String.init).joined(separator: " "))
                        .font(Theme.mono(38, .bold, relativeTo: .largeTitle))
                        .foregroundStyle(Theme.lightGold)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                        .accessibilityLabel("Code \(code.code.map(String.init).joined(separator: " "))")
                    Text("Works once, until \(code.expiresAt.formatted(date: .omitted, time: .shortened)).")
                        .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                }
                Button {
                    Task {
                        do { code = try await api.connectCode(); error = nil } catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Text(code == nil ? "Get a code" : "Get a new code").frame(maxWidth: .infinity)
                }
                .buttonStyle(GoldButtonStyle())
                .padding(.vertical, 4)
                if let error { Text(error).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.coral) }
            }
            .listRowBackground(Theme.surface)
            .listRowSeparator(.hidden)
            Section {
                Button(role: .destructive) {
                    Task {
                        do { try await api.disconnectClaude(); disconnected = true } catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Text("Disconnect Claude").font(Theme.body(16, .semibold)).foregroundStyle(Theme.coral)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if disconnected {
                    Text("Claude can't reach your routines any more.")
                        .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                }
            }
            .listRowBackground(Theme.surface)
            .listRowSeparatorTint(Theme.divider)
        }
        .figureList()
        .font(Theme.body(16))
        .navigationTitle("Connect Claude")
        .figureBackButton()
        .navigationBarTitleDisplayMode(.inline)
    }
}
