import AVFoundation
import CryptoKit
import SwiftUI

struct ExerciseListView: View {
    @Environment(LibraryStore.self) private var store
    @State private var search = ""
    @State private var creating: Exercise?

    var body: some View {
        List {
            ForEach(Wire.categories, id: \.self) { cat in
                let items = store.exercises.filter { $0.category == cat && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
                if !items.isEmpty {
                    Section(cat.replacingOccurrences(of: "_", with: " ").capitalized) {
                        ForEach(items) { e in
                            NavigationLink(e.name) { ExerciseEditor(exercise: e) }
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Exercises")
        .toolbar {
            Menu {
                ForEach(LibraryStore.bundledCatalog()?.templates ?? []) { t in
                    Button(t.name) { creating = newExercise(from: t) }
                }
            } label: {
                Label("New exercise", systemImage: "plus")
            }
        }
        .navigationDestination(item: $creating) { e in ExerciseEditor(exercise: e) }
    }

    private func newExercise(from t: Template) -> Exercise {
        var p = t.pattern
        // Fit the template's ladder to the singer: start a third above their low note.
        let s = store.settings
        let span = (p.sungRange()?.count ?? 8) - 1 - (p.ladder.end - p.ladder.start)
        p.ladder.start = s.vocalLow + 3
        p.ladder.end = max(p.ladder.start, min(p.ladder.start + 7, s.vocalHigh - max(0, span)))
        return Exercise(id: UUID().uuidString.lowercased(), updatedAt: Wire.now(), name: t.name, category: t.category, tags: [],
                        instrumentID: "piano", origin: "user", pattern: p, cue: Cue(text: t.cue))
    }
}

struct ExerciseEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise
    @State private var recorder = CueRecorder()
    @State private var confirmDelete = false

    private var instruments: [Instrument] { LibraryStore.bundledCatalog()?.instruments ?? [] }

    var body: some View {
        Form {
            Section {
                Button {
                    save()
                    Task { try? await player.preview(exercise) }
                } label: {
                    Label("Play once · \(Estimate.label((try? exercise.pattern.expand().seconds) ?? 0))", systemImage: "play.fill")
                }
                if let problem = exercise.pattern.rangeProblem(low: store.settings.vocalLow, high: store.settings.vocalHigh) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            Section {
                TextField("Name", text: $exercise.name)
                Picker("Kind", selection: $exercise.category) {
                    ForEach(Wire.categories, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ").capitalized).tag($0) }
                }
                Picker("Sound", selection: $exercise.instrumentID) {
                    ForEach(instruments) { Text($0.name).tag($0.id) }
                }
            }
            Section("Keys") {
                NotePicker(title: "Start", midi: $exercise.pattern.ladder.start)
                NotePicker(title: "End", midi: $exercise.pattern.ladder.end)
                Picker("Direction", selection: $exercise.pattern.ladder.direction) {
                    Text("Up").tag("up")
                    Text("Down").tag("down")
                    Text("Up and back").tag("up_down")
                }
                Stepper("Step: \(exercise.pattern.ladder.step) semitone\(exercise.pattern.ladder.step == 1 ? "" : "s")",
                        value: $exercise.pattern.ladder.step, in: 1...12)
                Stepper("Tempo: \(Int(exercise.pattern.tempoBPM)) bpm", value: $exercise.pattern.tempoBPM, in: 40...200, step: 5)
                Picker("Before each key", selection: Binding(get: { exercise.pattern.prelude ?? "none" }, set: { exercise.pattern.prelude = $0 })) {
                    Text("Nothing").tag("none")
                    Text("Root").tag("root")
                    Text("Open fifth").tag("fifth")
                    Text("Chord").tag("triad")
                }
            }
            Section {
                TextField("What to say before it", text: $exercise.cue.text, axis: .vertical)
                if recorder.isRecording {
                    Button("Stop recording", systemImage: "stop.circle.fill") { finishRecording() }.foregroundStyle(.red)
                } else {
                    Button(exercise.cue.audioSHA256 == nil ? "Record it in your voice" : "Record again", systemImage: "mic") {
                        Task { await recorder.start() }
                    }
                }
                if exercise.cue.audioSHA256 != nil {
                    Button("Use spoken text instead", systemImage: "text.bubble", role: .destructive) {
                        exercise.cue.audioSHA256 = nil
                        exercise.cue.audioMS = nil
                    }
                }
                if let err = recorder.error { Text(err).font(.caption).foregroundStyle(.red) }
            } header: {
                Text("Cue")
            } footer: {
                Text("Siren says this before the exercise. A recording of your own voice is used instead if you make one.")
            }
            Section {
                LabeledContent("Notes", value: exercise.pattern.notes.map { $0.offset.map(String.init) ?? "rest" }.joined(separator: " "))
                if exercise.origin == "claude" { Label("Made by Claude", systemImage: "sparkles").foregroundStyle(.secondary) }
            } footer: {
                Text("Semitones above each key's root. Ask Claude to change the pattern itself.")
            }
            Section {
                Button("Delete exercise", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { save() }
        .confirmationDialog(deleteMessage, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(exercise: exercise.id)
                for var r in store.routines(using: exercise.id) {
                    r.steps.removeAll { $0.exerciseID == exercise.id }
                    store.save(r)
                }
                SyncService.shared.soon()
                dismiss()
            }
        }
    }

    private var deleteMessage: String {
        let users = store.routines(using: exercise.id).map(\.name)
        return users.isEmpty ? "Delete \(exercise.name)?" : "Delete \(exercise.name)? It will also come out of \(users.joined(separator: ", "))."
    }

    private func finishRecording() {
        if let (sha, ms) = recorder.stop() {
            exercise.cue.audioSHA256 = sha
            exercise.cue.audioMS = ms
        }
    }

    private func save() {
        guard store.exercisesByID[exercise.id] != exercise, store.exercisesByID[exercise.id]?.deletedAt == nil else { return }
        store.save(exercise)
        SyncService.shared.soon()
    }
}

struct NotePicker: View {
    var title: String
    @Binding var midi: Int

    var body: some View {
        Picker(title, selection: $midi) {
            ForEach((28...84).reversed(), id: \.self) { n in Text(Music.noteName(n)).tag(n) }
        }
    }
}

/// Records a spoken cue as AAC, named by its SHA-256 the way the contract addresses audio.
@Observable
final class CueRecorder {
    private(set) var isRecording = false
    var error: String?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cue.m4a")

    func start() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Siren needs the microphone to record cues. Turn it on in Settings."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
            try session.setActive(true)
            let r = try AVAudioRecorder(url: temp, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            r.record(forDuration: 15)
            recorder = r
            isRecording = true
            error = nil
        } catch {
            self.error = "Couldn't record: \(error.localizedDescription)"
        }
    }

    /// Stops and files the recording; returns its hash and length.
    func stop() -> (String, Int)? {
        recorder?.stop()
        isRecording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        guard let data = try? Data(contentsOf: temp), data.count > 0, data.count <= 5 << 20 else { return nil }
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let dest = Cues.file(for: sha)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: temp, to: dest)
        guard let file = try? AVAudioFile(forReading: dest) else { return nil }
        let ms = Int(Double(file.length) / file.processingFormat.sampleRate * 1000)
        return (sha, ms)
    }
}
