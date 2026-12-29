import SwiftUI

/// Signing in by email, in place in Settings: first the button, then the
/// address, then the code while the email is out.
struct EmailSignInRows: View {
    /// Called when a field takes the keyboard, which can cover it.
    var onFocus: () -> Void
    private let email = EmailSignIn.shared
    #if DEBUG
    /// -ZirenEmailSignIn ask, for screenshots.
    @State private var asking = UserDefaults.standard.string(forKey: "ZirenEmailSignIn") == "ask"
    #else
    @State private var asking = false
    #endif
    @State private var address = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let w = email.waiting {
                code(w)
            } else if asking {
                ask
            } else {
                Button { asking = true; email.error = nil; focused = true } label: {
                    Label("Continue with email", systemImage: "envelope.fill").frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(QuietButtonStyle(radius: 8))
            }
            if let error = email.error {
                Text(error).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.coral)
            }
        }
        .onChange(of: focused) { _, f in if f { onFocus() } }
        // Once the email is out, whatever comes next starts from the button.
        .onChange(of: email.waiting) { _, w in if w != nil { asking = false; address = "" } }
        .animation(.snappy(duration: 0.2), value: asking)
        .animation(.snappy(duration: 0.2), value: email.waiting)
    }

    private var ask: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your email").font(Theme.body(13, .bold, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
            TextField("Your email", text: $address, prompt: Text("you@example.com").foregroundStyle(Theme.secondary))
                .font(Theme.body(17))
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
                .onSubmit(send)
                .onAppear { focused = true }
            Text("We'll send you a link to sign in. There's no password.")
                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            HStack(spacing: 10) {
                Button("Cancel") { asking = false; email.error = nil }.buttonStyle(QuietButtonStyle())
                Button(action: send) { Text(email.isWorking ? "Sending" : "Send email").frame(maxWidth: .infinity) }
                    .buttonStyle(GoldButtonStyle(height: 44))
                    .disabled(email.isWorking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.vertical, 4)
    }

    private func code(_ w: EmailSignIn.Waiting) -> some View {
        @Bindable var email = email
        return VStack(alignment: .leading, spacing: 10) {
            Text("Check your email").font(Theme.body(16, .bold)).foregroundStyle(Theme.text)
            Text("Tap the link we sent to \(w.email) on this phone, or type its six-digit code.")
                .font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.secondary)
            TextField("Code", text: $email.code, prompt: Text("Code").foregroundStyle(Theme.secondary))
                .font(Theme.mono(24, relativeTo: .title2))
                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                .submitLabel(.done)
                .focused($focused)
                .onChange(of: email.code) { old, new in
                    let clean = EmailSignIn.digits(new)
                    if clean != new { email.code = clean; return }
                    if clean.count == 6, old != clean { Task { await email.verify() } }
                }
            // Six digits go off on their own. This is for when that didn't work, without signal, say.
            if email.code.count == 6 {
                Button { Task { await email.verify() } } label: { Text(email.isWorking ? "Signing in" : "Sign in").frame(maxWidth: .infinity) }
                    .buttonStyle(GoldButtonStyle(height: 44))
                    .disabled(email.isWorking)
            }
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let left = Int((EmailSignIn.again - t.date.timeIntervalSince(w.sentAt)).rounded(.up))
                HStack(spacing: 10) {
                    Button("Use another email") { email.cancel(); asking = true }.buttonStyle(QuietButtonStyle())
                    Button { Task { await email.send(to: w.email) } } label: {
                        Text(email.isWorking ? "Wait" : left > 0 ? "Send again in \(left)" : "Send again").monospacedDigit().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(email.isWorking || left > 0)
                    .opacity(email.isWorking || left > 0 ? 0.45 : 1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func send() {
        guard !email.isWorking else { return }
        Task { await email.send(to: address) }
    }
}

/// Signed in, but this phone holds another account's library. Nothing is
/// synced until the singer picks.
struct DifferentAccountRow: View {
    @Environment(SyncService.self) private var sync
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This is a different account").font(Theme.body(16, .bold)).foregroundStyle(Theme.text)
            Text("Its routines will replace the ones on this phone. What you synced stays in your other account. Changes you never synced, and anything from an account you deleted, will be gone.")
                .font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.secondary)
            HStack(spacing: 10) {
                Button("Cancel") { act { await sync.keepAccount() } }.buttonStyle(QuietButtonStyle())
                Button { act { await sync.switchAccount() } } label: { Text("Use this account").frame(maxWidth: .infinity) }
                    .buttonStyle(GoldButtonStyle(height: 44))
            }
            .disabled(working)
        }
        .padding(.vertical, 4)
    }

    private func act(_ what: @escaping () async -> Void) {
        working = true
        Task { await what(); working = false }
    }
}
