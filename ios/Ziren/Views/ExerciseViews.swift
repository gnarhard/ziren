import AVFoundation
import CryptoKit
import SwiftUI

struct ExerciseListView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @State private var filter: String?
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) { list }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Exercises").font(Theme.title(34)).accessibilityAddTraits(.isHeader)
                        Text("\(store.exercises.count) exercises").font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                    }
                    Spacer()
                    Button { path.append(NewExerciseRoute()) } label: {
                        AddButtonFace()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New exercise")
                }
                .frame(minHeight: 56)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip(nil, "All", store.exercises.count)
                        ForEach(Wire.categories, id: \.self) { c in
                            let n = store.exercises.filter { $0.category == c }.count
                            if n > 0 { chip(c, Wire.categoryName(c), n) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .padding(.horizontal, -16)
                LazyVStack(spacing: 8) {
                    ForEach(shown) { e in
                        ExerciseRow(exercise: e)
                            .padding(.leading, 10)
                            .padding(.trailing, 12)
                            .figure(radius: 14, incised: false)
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: Exercise.self) { e in ExerciseEditor(exercise: e) }
        .navigationDestination(for: NewExerciseRoute.self) { _ in
            // Picking swaps the picker for the new exercise, so Back returns to the list.
            NewExerciseView { e in
                var p = NavigationPath()
                p.append(e)
                path = p
            }
        }
        #if DEBUG
        .task { if let id = UserDefaults.standard.string(forKey: "ZirenOpenExercise"), path.isEmpty, let e = store.exercise(id) { path.append(e) } }
        #endif
    }

    private var shown: [Exercise] {
        let all = store.exercises
        guard let filter else {
            return Wire.categories.flatMap { c in all.filter { $0.category == c } }
        }
        return all.filter { $0.category == filter }
    }

    private func chip(_ c: String?, _ label: String, _ n: Int) -> some View {
        let on = filter == c
        return Button { filter = c } label: {
            HStack(spacing: 5) {
                Text(label).font(Theme.body(13, .bold, relativeTo: .footnote))
                Text("\(n)").font(Theme.body(13, .semibold, relativeTo: .footnote)).foregroundStyle(on ? Color(hex: 0x5A4632) : Theme.secondary)
            }
            .foregroundStyle(on ? Theme.ink : Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(on ? Theme.text : Theme.control, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ink))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct NewExerciseRoute: Hashable {}

/// The plus on Exercises: start from a blank exercise or from a template.
struct NewExerciseView: View {
    @Environment(LibraryStore.self) private var store
    var create: (Exercise) -> Void

    private var templates: [Template] { LibraryStore.bundledCatalog()?.templates ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("New exercise").font(Theme.title(34)).accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                choice(name: "Blank exercise", detail: "One note. Build the pattern yourself.") {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.lightGold)
                        .frame(width: 64, height: 48)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
                } action: { create(blank()) }
                Eyebrow(text: "From a template").padding(.top, 16).padding(.bottom, 2)
                ForEach(templates) { t in
                    let e = exercise(from: t)
                    choice(name: t.name, detail: ExerciseRow.meta(e)) {
                        RidgeThumbnail(exercise: e)
                    } action: {
                        var made = e
                        made.id = UUID().uuidString.lowercased()
                        create(made)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .foregroundStyle(Theme.onGround)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .figureBackButton()
    }

    private func choice(name: String, detail: String, @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(2)
                    Text(detail).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .foregroundStyle(Theme.text)
            .frame(minHeight: 76)
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .figure(radius: 14, incised: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// One held note on one key, a third above the singer's low note.
    private func blank() -> Exercise {
        let key = store.settings.vocalLow + 3
        let p = Pattern(notes: [Note(offset: 0, beats: 2)], tempoBPM: 90,
                        ladder: Ladder(start: key, end: key, step: 1, direction: "up"),
                        countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
        return Exercise(id: UUID().uuidString.lowercased(), updatedAt: Wire.now(), name: "New exercise", category: "other", tags: [],
                        instrumentID: "piano", origin: "user", pattern: p, cue: Cue(text: ""))
    }

    private func exercise(from t: Template) -> Exercise {
        var p = t.pattern
        // Fit the template's ladder to the singer: start a third above their low note.
        let s = store.settings
        let span = (p.sungRange()?.count ?? 8) - 1 - (p.ladder.end - p.ladder.start)
        p.ladder.start = s.vocalLow + 3
        p.ladder.end = max(p.ladder.start, min(p.ladder.start + 7, s.vocalHigh - max(0, span)))
        // A stand-in id for the preview; picking it gets a real one.
        return Exercise(id: "template-\(t.id)", updatedAt: Wire.now(), name: t.name, category: t.category, tags: [],
                        instrumentID: "piano", origin: "user", pattern: p, cue: Cue(text: t.cue))
    }
}

/// One exercise: tap its ridges to hear one pass, the rest to open it.
struct ExerciseRow: View {
    @Environment(Player.self) private var player
    var exercise: Exercise

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { try? await player.preview(exercise) }
            } label: {
                RidgeThumbnail(exercise: exercise)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(previewing ? Theme.gold : .clear, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(exercise.name)")
            NavigationLink(value: exercise) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(exercise.name).font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(1)
                        Text(ExerciseRow.meta(exercise)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
                .frame(minHeight: 76)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    static func meta(_ e: Exercise) -> String {
        let range = e.pattern.sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" }
        let time = Estimate.label((try? e.pattern.expand().seconds) ?? 0)
        return [Wire.categoryName(e.category), range, time].compactMap { $0 }.joined(separator: " · ")
    }
}

struct ExerciseEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise
    @State private var recorder = CueRecorder()
    @State private var confirmDelete = false
    @State private var editingPattern = false

    private var instruments: [Instrument] { LibraryStore.bundledCatalog()?.instruments ?? [] }
    private var keys: [Int] { (try? exercise.pattern.ladder.keys()) ?? [] }
    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Name", text: $exercise.name)
                        .font(Theme.title(34))
                        .padding(.bottom, 2)
                        .overlay(alignment: .bottom) { DashedLine() }
                        .accessibilityLabel("Name")
                    Text("\(Wire.categoryName(exercise.category)) · \(instrumentName) · \(keys.count) keys")
                        .font(Theme.mono(13, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary)
                }
                if let problem = exercise.pattern.rangeProblem(low: store.settings.vocalLow, high: store.settings.vocalHigh) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.body(14, .semibold)).foregroundStyle(Theme.coralOnGround)
                }
                wholeRun
                patternCard
                soundSection
                keysSection
                cueSection
                if exercise.origin == "claude" {
                    Label("Made by Claude", systemImage: "sparkles").font(Theme.body(13)).foregroundStyle(Theme.groundSecondary)
                }
                Button("Delete exercise", role: .destructive) { confirmDelete = true }
                    .buttonStyle(DestructiveButtonStyle())
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .figureBackButton()
        .onDisappear { save() }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "ZirenPatternEditor") { editingPattern = true } }
        #endif
        .sheet(isPresented: $editingPattern) {
            PatternEditor(exercise: exercise) { p in
                exercise.pattern = p
                save()
            }
            .noTabBarMargin()
        }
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

    private var instrumentName: String { instruments.first { $0.id == exercise.instrumentID }?.name.lowercased() ?? exercise.instrumentID }

    private var wholeRun: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Whole run").font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
                Spacer()
                Text("\(keys.count) keys · \(Estimate.label((try? exercise.pattern.expand().seconds) ?? 0))")
                    .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            ExerciseRidges(pattern: exercise.pattern, category: exercise.category, style: .overview, live: previewing)
                .frame(height: 150)
                .background(Theme.ridge, in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Button {
                if previewing { player.stop(); return }
                save()
                Task { try? await player.preview(exercise) }
            } label: {
                Label(previewing ? "Stop" : "Play once", systemImage: previewing ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(GoldButtonStyle(radius: 14, height: 52))
        }
        .card(radius: 18, padding: 14)
    }

    private var patternCard: some View {
        Button { editingPattern = true } label: {
            HStack(spacing: 12) {
                RidgeThumbnail(exercise: exercise)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Pattern").font(Theme.body(16, .bold))
                    Text(PatternEditor.summary(exercise.pattern)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Edit").font(Theme.body(14, .heavy)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).frame(minHeight: 36).background(Theme.text, in: Capsule())
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 76)
            .figure(radius: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit pattern, \(PatternEditor.summary(exercise.pattern))")
    }

    private var soundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Sound").padding(.leading, 4)
            VStack(spacing: 0) {
                FigureMenu(selection: $exercise.category, options: Wire.categories.map { ($0, Wire.categoryName($0)) }) {
                    FormRow(label: "Kind", value: Wire.categoryName(exercise.category), menu: true)
                }
                Divider().overlay(Theme.tabBorder)
                HStack(spacing: 0) {
                    FigureMenu(selection: $exercise.instrumentID, options: instruments.map { ($0.id, $0.name) }) {
                        FormRow(label: "Sound", value: instruments.first { $0.id == exercise.instrumentID }?.name ?? exercise.instrumentID, menu: true)
                    }
                    SoundPreviewButton(instrumentID: exercise.instrumentID).padding(.trailing, 6)
                }
            }
            .figure(radius: 18, incised: false)
        }
    }

    private var keysSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Keys").padding(.leading, 4)
            VStack(spacing: 0) {
                StepperRow(label: "Start", value: Music.noteName(exercise.pattern.ladder.start),
                           down: { exercise.pattern.ladder.start = max(28, exercise.pattern.ladder.start - 1) },
                           up: { exercise.pattern.ladder.start = min(84, exercise.pattern.ladder.start + 1) })
                StepperRow(label: "End", value: Music.noteName(exercise.pattern.ladder.end),
                           down: { exercise.pattern.ladder.end = max(28, exercise.pattern.ladder.end - 1) },
                           up: { exercise.pattern.ladder.end = min(84, exercise.pattern.ladder.end + 1) })
                Segmented(label: "Direction", options: [("up", "Up"), ("down", "Down"), ("up_down", "Up & back")],
                          selection: $exercise.pattern.ladder.direction)
                StepperRow(label: "Step", value: "\(exercise.pattern.ladder.step) st",
                           down: { exercise.pattern.ladder.step = max(1, exercise.pattern.ladder.step - 1) },
                           up: { exercise.pattern.ladder.step = min(12, exercise.pattern.ladder.step + 1) })
                StepperRow(label: "Tempo", value: "\(Int(exercise.pattern.tempoBPM)) bpm",
                           down: { exercise.pattern.tempoBPM = max(40, exercise.pattern.tempoBPM - 5) },
                           up: { exercise.pattern.tempoBPM = min(200, exercise.pattern.tempoBPM + 5) })
                Segmented(label: "Before each key", options: [("none", "None"), ("root", "Root"), ("fifth", "Fifth"), ("triad", "Chord")],
                          selection: Binding(get: { exercise.pattern.prelude ?? "none" }, set: { exercise.pattern.prelude = $0 }), last: true)
            }
            .figure(radius: 18, incised: false)
        }
    }

    private var cueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Cue").padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                Text("Spoken before the exercise").font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
                TextField("What to say before it", text: $exercise.cue.text,
                          prompt: Text("What to say before it").foregroundStyle(Theme.secondary), axis: .vertical)
                    .font(Theme.body(16))
                    .lineLimit(1...4)
                if recorder.isRecording {
                    Button("Stop recording", systemImage: "stop.circle.fill") { finishRecording() }
                        .buttonStyle(QuietButtonStyle()).foregroundStyle(Theme.coral)
                } else {
                    Button(exercise.cue.audioSHA256 == nil ? "Record your own" : "Record again", systemImage: "mic") {
                        Task { await recorder.start() }
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                if exercise.cue.audioSHA256 != nil {
                    Button("Use spoken text instead", systemImage: "text.bubble", role: .destructive) {
                        exercise.cue.audioSHA256 = nil
                        exercise.cue.audioMS = nil
                    }
                    .font(Theme.body(14, .semibold))
                    .foregroundStyle(Theme.coral)
                    .frame(minHeight: 44)
                }
                if let err = recorder.error { Text(err).font(Theme.body(12)).foregroundStyle(Theme.coral) }
            }
            .card(radius: 18, padding: 14)
            Text("Ziren says this before the exercise. If you record your own, Ziren plays your recording instead.")
                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).padding(.horizontal, 4)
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

/// "Label            value ⌄" in a card.
struct FormRow: View {
    var label: String
    var value: String
    var menu = false

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.body(16, .semibold)).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Text(value).font(Theme.body(16)).foregroundStyle(Theme.secondary).lineLimit(1)
            if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary) }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct StepperRow: View {
    var label: String
    var value: String
    var down: () -> Void
    var up: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(label).font(Theme.body(16, .semibold))
                Spacer()
                Text(value).font(Theme.mono(15, .semibold)).frame(minWidth: 64, alignment: .trailing)
                    .accessibilityHidden(true)
                Button(action: down) { Text("−").stepperFace() }.accessibilityLabel("Lower \(label.lowercased())")
                Button(action: up) { Text("+").stepperFace() }.accessibilityLabel("Raise \(label.lowercased())")
            }
            .buttonStyle(.plain)
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(minHeight: 56)
            Divider().overlay(Theme.tabBorder)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label), \(value)")
    }
}

private extension Text {
    func stepperFace() -> some View {
        self.font(Theme.body(20, .bold))
            .foregroundStyle(Theme.text)
            .frame(width: 44, height: 44)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct Segmented: View {
    var label: String
    var options: [(id: String, label: String)]
    @Binding var selection: String
    var last = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(Theme.body(16, .semibold))
            HStack(spacing: 2) {
                ForEach(options, id: \.id) { o in
                    let on = selection == o.id
                    Button { selection = o.id } label: {
                        Text(o.label).font(Theme.body(14, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Theme.ink : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(on ? Theme.gold : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { if !last { Divider().overlay(Theme.tabBorder) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Plays a short phrase in a sound.
struct SoundPreviewButton: View {
    @Environment(Player.self) private var player
    var instrumentID: String

    var body: some View {
        Button {
            Task { try? await player.previewSound(instrumentID) }
        } label: {
            Image(systemName: "speaker.wave.2.fill").font(.system(size: 15)).foregroundStyle(Theme.lightGold)
                .frame(width: 44, height: 44)
                .overlay(Circle().strokeBorder(Theme.controlBorder))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hear this sound")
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
            error = "Ziren needs the microphone to record cues. Turn it on in Settings."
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
