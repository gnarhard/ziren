import SwiftUI

/// Settings → Sounds: download banks, and pick which bank plays each sound.
struct SoundsView: View {
    @State private var banks = SoundBankStore.shared
    /// Bumped when a choice changes, since the choices live in UserDefaults.
    @State private var choices = 0
    @State private var removing: SoundBank?

    private var instruments: [Instrument] { Sound.catalog?.instruments ?? [] }

    var body: some View {
        Form {
            Section {
                ForEach(instruments) { inst in
                    HStack(spacing: 8) {
                        let options = [(Sound.builtinID, Sound.builtinURL == nil ? "Built-in" : "Built-in bank")]
                            + banks.banks.filter { banks.state($0.id) == .ready && $0.preset(for: inst.gmProgram) != nil }.map { ($0.id, $0.name) }
                        let picked = choice(inst.id)
                        FigureMenu(selection: picked, options: options) {
                            HStack(spacing: 6) {
                                Text(inst.name).foregroundStyle(Theme.text)
                                Spacer(minLength: 8)
                                Text(options.first { $0.0 == picked.wrappedValue }?.1 ?? "Built-in").foregroundStyle(Theme.gold)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.gold)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(inst.name), plays from \(options.first { $0.0 == picked.wrappedValue }?.1 ?? "Built-in")")
                        SoundPreviewButton(instrumentID: inst.id)
                    }
                }
            } header: {
                Eyebrow(text: "Each sound plays from")
            } footer: {
                GroundFooter("Download a bank below to pick it here. A sound plays from the built-in voice whenever its bank isn't on this phone.")
            }
            .listRowBackground(Theme.surface)

            Section {
                ForEach(banks.banks) { b in BankRow(bank: b, state: banks.state(b.id), remove: { banks.remove(b); choices += 1 }) }
            } header: {
                Eyebrow(text: "Sound banks")
            } footer: {
                GroundFooter("Banks are big. Download them on Wi-Fi. Once one is on your phone, it plays with no signal.")
            }
            .listRowBackground(Theme.surface)

            Section {
                FigureLink("Credits and licenses") { CreditsView() }
            }
            .listRowBackground(Theme.surface)
        }
        .figureList()
        .font(Theme.body(16))
        .navigationTitle("Sounds")
        .figureBackButton()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ instrument: String) -> Binding<String> {
        Binding(get: {
            _ = choices
            let c = SoundChoices.bank(for: instrument)
            return c == Sound.builtinID || banks.state(c) == .ready ? c : Sound.builtinID
        }, set: { v in
            SoundChoices.set(v, for: instrument)
            choices += 1
            Player.shared.soundChanged([instrument])
        })
    }
}

private struct BankRow: View {
    var bank: SoundBank
    var state: SoundBankStore.State
    var remove: () -> Void
    /// Remove asks in the row itself, where the button was.
    @State private var asking = false

    var body: some View {
        if asking {
            DeleteQuestion(question: "Remove \(bank.name)?",
                           detail: "Its sounds go back to the built-in voice. You can download it again.",
                           confirm: "Remove", cancel: { asking = false }, delete: { asking = false; remove() })
                .padding(.vertical, 4)
        } else {
            details
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bank.name).font(Theme.body(16, .bold))
                    Text("\(SoundBankStore.megabytes(bank.sizeBytes)) · \(bank.license)")
                        .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                action
            }
            if let about = bank.about {
                Text(about)
                    .font(Theme.body(13, relativeTo: .footnote))
                    .foregroundStyle(Theme.text.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch state {
            case let .downloading(p):
                ProgressView(value: p).tint(Theme.gold)
                    .accessibilityLabel("Downloading \(bank.name)")
                    .accessibilityValue("\(Int(p * 100)) percent")
            case .checking:
                Text("Checking the download…").font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            case let .failed(message):
                Text(message).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.coral)
            default:
                EmptyView()
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var action: some View {
        switch state {
        case .absent:
            Button("Download") { SoundBankStore.shared.download(bank) }.buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Download \(bank.name), \(SoundBankStore.megabytes(bank.sizeBytes))")
        case .failed:
            Button("Retry") { SoundBankStore.shared.download(bank) }.buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Retry downloading \(bank.name)")
        case .starting, .downloading, .checking:
            Button("Cancel", role: .cancel) { remove() }.buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Cancel downloading \(bank.name)")
        case .ready:
            Button("Remove", role: .destructive) { asking = true }.buttonStyle(QuietButtonStyle())
                .accessibilityLabel("Remove \(bank.name)")
        }
    }
}

/// "License", which opens to the full text. Drawn here because a
/// DisclosureGroup's chevron is the system's grey.
private struct LicenseText: View {
    var text: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text("License").font(Theme.body(14, .bold)).foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Shown" : "Hidden")
            if open {
                Text(text).font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}

/// Every bank's and font's attribution and license, in full.
struct CreditsView: View {
    private struct Credit: Identifiable {
        var id: String
        var name: String
        var attribution: String
        var license: String?
    }

    private var credits: [Credit] {
        var out: [Credit] = []
        if Sound.builtinURL != nil {
            out.append(Credit(id: "builtin", name: "Built-in sounds", attribution: "Cut down from MuseScore General.",
                              license: Self.text("musescore_general")))
        }
        for b in Sound.catalog?.soundBanks ?? [] {
            out.append(Credit(id: b.id, name: b.name, attribution: b.attribution, license: Self.text(b.id)))
        }
        for (file, name) in [("OFL-CormorantGaramond", "Cormorant Garamond"), ("OFL-Manrope", "Manrope"), ("OFL-IBMPlexMono", "IBM Plex Mono")] {
            out.append(Credit(id: file, name: name, attribution: "Font by its authors, under the SIL Open Font License 1.1.",
                              license: Self.text(file)))
        }
        return out
    }

    private static func text(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    var body: some View {
        List(credits) { c in
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(c.attribution).font(Theme.body(15))
                    if let l = c.license { LicenseText(text: l) }
                }
                .padding(.vertical, 4)
            } header: {
                Eyebrow(text: c.name)
            }
            .listRowBackground(Theme.surface)
        }
        .figureList()
        .navigationTitle("Credits")
        .figureBackButton()
        .navigationBarTitleDisplayMode(.inline)
    }
}
