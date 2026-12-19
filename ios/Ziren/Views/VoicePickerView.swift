import AVFoundation
import SwiftUI

/// Picks the voice that reads cues aloud, from the English voices on this
/// phone. Tapping one chooses it and plays a sample.
struct VoicePickerView: View {
    @Environment(LibraryStore.self) private var store
    @State private var voices: [VoiceInfo] = []
    @State private var speaker = AVSpeechSynthesizer()

    static let sample = "Lip trills next. Keep it light, and slide all the way up."


    /// Voices grouped by language, the phone's own first; best quality first in each.
    private var groups: [(language: String, voices: [VoiceInfo])] {
        let preferred = VoiceInfo.preferredLanguage
        return Dictionary(grouping: voices, by: \.language)
            .map { ($0.key, $0.value.sorted { ($0.rank, $1.name) > ($1.rank, $0.name) }) }
            .sorted { a, b in
                if (a.0 == preferred) != (b.0 == preferred) { return a.0 == preferred }
                return Self.languageName(a.0) < Self.languageName(b.0)
            }
    }

    var body: some View {
        List {
            Section {
                row(title: "Automatic", detail: Cues.automaticVoice().map { "Now \($0.name)" }, selected: store.settings.voiceID == nil) {
                    choose(nil)
                }
            } footer: {
                GroundFooter("Uses the best voice on this phone: a Siri voice if there is one, then Premium, then Enhanced.")
            }
            .listRowBackground(Theme.surface)
            ForEach(groups, id: \.language) { group in
                Section {
                    ForEach(group.voices) { v in
                        row(title: v.name, detail: v.qualityLabel, selected: store.settings.voiceID == v.id) { choose(v.id) }
                    }
                } header: {
                    Eyebrow(text: Self.languageName(group.language))
                }
                .listRowBackground(Theme.surface)
            }
            Section {
                Text("Get more voices in iOS Settings → Accessibility → Read & Speak → Voices. Premium and Siri voices sound most natural. New downloads show up here.")
                    .font(Theme.body(13, relativeTo: .footnote))
                    .foregroundStyle(Theme.secondary)
            }
            .listRowBackground(Theme.surface)
        }
        .figureList()
        .font(Theme.body(16))
        .navigationTitle("Voice")
        .figureBackButton()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { voices = VoiceInfo.installed().filter { $0.language.hasPrefix("en") } }
        .onDisappear { speaker.stopSpeaking(at: .immediate) }
    }

    private func row(title: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.secondary) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.gold) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ id: String?) {
        var s = store.settings
        s.voiceID = id
        store.save(s)
        SyncService.shared.soon()
        speak(with: s)
    }

    private func speak(with settings: Settings) {
        Player.shared.pause()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        speaker.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: Self.sample)
        u.voice = Cues.voice(settings)
        u.rate = Float(min(max(settings.speechRate ?? 0.5, 0.2), 0.7))
        speaker.speak(u)
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    /// The chosen voice's name, for the Settings row.
    static func currentName(_ settings: Settings) -> String {
        if let id = settings.voiceID, let v = AVSpeechSynthesisVoice(identifier: id) { return v.name }
        return Cues.automaticVoice().map { "Automatic (\($0.name))" } ?? "Automatic"
    }
}
