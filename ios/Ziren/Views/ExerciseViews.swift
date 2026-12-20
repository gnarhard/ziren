import AVFoundation
import CryptoKit
import SwiftUI

struct ExerciseListView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @State private var filter: String?
    @State private var path = NavigationPath()
    @State private var deleting: Exercise?

    var body: some View {
        NavigationStack(path: $path) { list }
    }

    private var list: some View {
        List {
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
                .clayRow(top: 8, bottom: 0)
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
                .clayRow(top: 0, bottom: 6, horizontal: 0)
                ForEach(shown) { e in
                    ExerciseRow(exercise: e)
                        .padding(.leading, 10)
                        .padding(.trailing, 12)
                        .figure(radius: 14, incised: false)
                        .askingToDelete(deleting?.id == e.id, "Delete \(e.name)?", detail: store.deleteExerciseDetail(e),
                                        cancel: { deleting = nil },
                                        delete: { store.deleteExercise(e.id); deleting = nil })
                        .clayRow()
                        .deletable { deleting = e }
                }
        }
        .clayList()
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
                Text("\(n)").font(Theme.body(13, .semibold, relativeTo: .footnote)).foregroundStyle(on ? Theme.inkSecondary : Theme.secondary)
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
                choice(name: "Video or audio", detail: "Play a file from Photos or Files.") { icon("film") } action: {
                    var e = blank()
                    e.pattern = nil
                    e.category = "other"
                    create(e)
                }
                choice(name: "Text", detail: "Words to read, such as a stretch. Waits for you.") { icon("text.alignleft") } action: {
                    var e = blank()
                    e.pattern = nil
                    e.instructions = Instructions(text: "")
                    create(e)
                }
                Eyebrow(text: "From a template").padding(.top, 16).padding(.bottom, 2)
                ForEach(templates) { t in
                    let e = exercise(from: t)
                    choice(name: t.name, detail: ExerciseRow.meta(e)) {
                        ExerciseThumbnail(exercise: e)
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

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Theme.lightGold)
            .frame(width: 64, height: 48)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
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
        let p = Pattern.blank(low: store.settings.vocalLow)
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

/// One exercise: tap its frieze to hear one pass, the rest to open it.
struct ExerciseRow: View {
    @Environment(Player.self) private var player
    var exercise: Exercise

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Task { try? await player.preview(exercise) }
            } label: {
                ExerciseThumbnail(exercise: exercise)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(previewing ? Theme.gold : .clear, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(exercise.name)")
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
                .hiddenLink(exercise)
        }
    }

    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    /// "Scale · C3–G4 · 1:05", "Video · 1:20", "Text", or a mix.
    nonisolated static func meta(_ e: Exercise) -> String {
        var out: [String] = []
        if let p = e.pattern {
            let range = p.sungRange().map { "\(Music.noteName($0.lowerBound))–\(Music.noteName($0.upperBound))" }
            out += [Wire.categoryName(e.category), range, Estimate.label((try? p.expand().seconds) ?? 0)].compactMap { $0 }
        }
        if let m = e.media { out += [m.isVideo ? "Video" : "Audio", clock(m.durationMS)] }
        if e.isTextOnly { out.append("Text") }
        return out.joined(separator: " · ")
    }
}

struct ExerciseEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise
    /// Told after each write, so a routine can take a new exercise once it has something in it.
    var saved: ((Exercise) -> Void)? = nil
    @State private var recorder = CueRecorder()
    @State private var editingPattern = false

    /// The frieze is never squeezed to make the screen fit: it scrolls.
    private static let friezeHeight: CGFloat = 260

    private var instruments: [Instrument] { LibraryStore.bundledCatalog()?.instruments ?? [] }
    private var keys: [Int] { (try? exercise.pattern?.ladder.keys()) ?? [] }
    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    /// The settings below the run, one group at a time so the run stays in
    /// sight above them on most phones.
    @State private var part: ExercisePart = .pattern
    @State private var askingDelete = false
    @FocusState private var editingText: Bool
    @Environment(\.tabBarInset) private var tabBarInset

    var body: some View {
        // The header stays put. The rest scrolls when it is taller than the
        // screen, so the frieze keeps its full height.
        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let problem = exercise.pattern?.rangeProblem(low: store.settings.vocalLow, high: store.settings.vocalHigh) {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.body(13, .semibold)).foregroundStyle(Theme.coralOnGround).lineLimit(2)
                    }
                    if let pattern = exercise.pattern { wholeRun(pattern) } else { overview }
                    PartPicker(selection: $part)
                    Group {
                        switch part {
                        case .pattern: patternSection
                        case .media: MediaPartSection(exercise: $exercise)
                        case .text: TextPartSection(exercise: $exercise, focused: $editingText)
                        case .sound: soundSection
                        case .cue: cueSection
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // Just clear of the tab bar, not the wider gap lists keep.
            .contentMargins(.bottom, tabBarInset + 8, for: .scrollContent)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            // Return adds a line in the text, so it needs its own way out.
            ToolbarItemGroup(placement: .keyboard) {
                if editingText {
                    Spacer()
                    Button("Done") { editingText = false }.fontWeight(.semibold)
                }
            }
        }
        .onDisappear { save() }
        .task {
            // A new video or text exercise opens on the part it's made of.
            if exercise.pattern == nil { part = exercise.instructions != nil && exercise.media == nil ? .text : .media }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "ZirenPatternEditor") { editingPattern = true }
            if let p = UserDefaults.standard.string(forKey: "ZirenExercisePart").flatMap(ExercisePart.init(rawValue:)) { part = p }
            #endif
        }
        // Full screen: the keyboard and the pattern get the whole height.
        .fullScreenCover(isPresented: $editingPattern) {
            PatternEditor(exercise: exercise) { p in
                exercise.pattern = p
                save()
            }
            .noTabBarMargin()
        }
    }

    /// Back, the name and the trash in one row, where a navigation bar
    /// would be, so the run below gets the height. The trash asks right
    /// here, over the row. One line of details follows.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { dismiss() } label: { NavCircle(systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                TextField("Name", text: $exercise.name)
                    .font(Theme.title(26, relativeTo: .title))
                    .foregroundStyle(Theme.onGround)
                    .submitLabel(.done)
                    .padding(.bottom, 2)
                    .overlay(alignment: .bottom) { DashedLine() }
                    .accessibilityLabel("Name")
                Button { askingDelete = true } label: {
                    Image(systemName: "trash").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .background(Theme.control, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.border))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete exercise")
            }
            .frame(minHeight: askingDelete ? 64 : 44)
            .askingToDelete(askingDelete, "Delete \(exercise.name)?", detail: store.deleteExerciseDetail(exercise),
                            cancel: { askingDelete = false },
                            delete: { store.deleteExercise(exercise.id); dismiss() })
            Text(details)
                .font(Theme.mono(12, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// "Scale · piano · 17 keys · made by Claude · updated 1 day ago"
    private var details: String {
        var parts = [Wire.categoryName(exercise.category)]
        if exercise.pattern != nil { parts += [instrumentName, "\(keys.count) keys"] }
        if let m = exercise.media { parts.append("\(m.isVideo ? "video" : "audio") \(clock(m.durationMS))") }
        if exercise.origin == "claude" { parts.append("made by Claude") }
        if let saved = store.exercisesByID[exercise.id] {
            parts.append("updated " + saved.updatedAt.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    private var instrumentName: String { instruments.first { $0.id == exercise.instrumentID }?.name.lowercased() ?? exercise.instrumentID }

    /// The run's frieze at its full height, then Play once and Edit
    /// pattern side by side.
    private func wholeRun(_ pattern: Pattern) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(PatternEditor.summary(pattern)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(Estimate.label((try? pattern.expand().seconds) ?? 0))
                    .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            ExerciseFrieze(pattern: pattern, category: exercise.category, style: .overview, live: previewing)
                .frame(height: Self.friezeHeight)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 10) {
                Button {
                    if previewing { player.stop(); return }
                    save()
                    Task { try? await player.preview(exercise) }
                } label: {
                    Label(previewing ? "Stop" : "Play once", systemImage: previewing ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(GoldButtonStyle(radius: 14, height: 48))
                Button { editingPattern = true } label: {
                    Label("Edit pattern", systemImage: "slider.horizontal.3").frame(minHeight: 48)
                }
                .buttonStyle(QuietButtonStyle(radius: 14))
                .accessibilityLabel("Edit pattern, \(PatternEditor.summary(pattern))")
            }
        }
        .card(radius: 18, padding: 14)
    }

    /// With no pattern: the video's first frame, or the text, and Play once.
    @ViewBuilder private var overview: some View {
        let video = exercise.media.flatMap { $0.isVideo && MediaStore.has($0) ? MediaStore.file(for: $0) : nil }
        if video != nil || exercise.instructions?.text.isEmpty == false || exercise.media != nil {
            VStack(spacing: 10) {
                if let video {
                    StepVideo(url: video, time: nil, playing: false)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else if let m = exercise.media {
                    MediaPicture(media: m, progress: 1, bars: 64)
                        .frame(height: 140)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else if let text = exercise.instructions?.text, !text.isEmpty {
                    Text(text).font(Theme.body(16)).foregroundStyle(Theme.text).lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if exercise.savable != nil {
                    Button {
                        if previewing { player.stop(); return }
                        save()
                        Task { try? await player.preview(exercise) }
                    } label: {
                        Label(previewing ? "Stop" : "Play once", systemImage: previewing ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GoldButtonStyle(radius: 14, height: 48))
                }
            }
            .card(radius: 18, padding: 14)
        }
    }

    /// Whether the exercise plays notes, and the keys it climbs.
    private var patternSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Play a pattern", isOn: Binding(get: { exercise.pattern != nil }, set: { on in
                    if on, exercise.pattern == nil {
                        exercise.pattern = Pattern.blank(low: store.settings.vocalLow)
                    } else if !on, exercise.canRemove(.pattern) {
                        exercise.pattern = nil
                    }
                }))
                .toggleStyle(FigureToggleStyle())
                .font(Theme.body(16, .semibold))
                .foregroundStyle(Theme.text)
                if exercise.pattern != nil, !exercise.canRemove(.pattern) { needsAPart }
            }
            .card(radius: 18, padding: 14)
            // Not Binding($exercise.pattern): its getter force-unwraps, and
            // the steppers below read it once more as the switch turns the
            // pattern off, which crashed. This one falls back to the last
            // pattern for that read.
            if let current = exercise.pattern {
                keysSection(Binding(get: { exercise.pattern ?? current }, set: { exercise.pattern = $0 }))
            }
        }
    }

    private var soundSection: some View {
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

    /// Start, End, Step and Tempo two to a row, then the two choices.
    private func keysSection(_ p: Binding<Pattern>) -> some View {
        VStack(spacing: 0) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    CompactStepper(label: "Start", value: Music.noteName(p.wrappedValue.ladder.start),
                                   down: { p.wrappedValue.ladder.start = max(28, p.wrappedValue.ladder.start - 1) },
                                   up: { p.wrappedValue.ladder.start = min(84, p.wrappedValue.ladder.start + 1) })
                    CompactStepper(label: "End", value: Music.noteName(p.wrappedValue.ladder.end),
                                   down: { p.wrappedValue.ladder.end = max(28, p.wrappedValue.ladder.end - 1) },
                                   up: { p.wrappedValue.ladder.end = min(84, p.wrappedValue.ladder.end + 1) })
                }
                GridRow {
                    CompactStepper(label: "Step", value: "\(p.wrappedValue.ladder.step) st",
                                   down: { p.wrappedValue.ladder.step = max(1, p.wrappedValue.ladder.step - 1) },
                                   up: { p.wrappedValue.ladder.step = min(12, p.wrappedValue.ladder.step + 1) })
                    CompactStepper(label: "Tempo", value: "\(Int(p.wrappedValue.tempoBPM)) bpm",
                                   down: { p.wrappedValue.tempoBPM = max(40, p.wrappedValue.tempoBPM - 5) },
                                   up: { p.wrappedValue.tempoBPM = min(200, p.wrappedValue.tempoBPM + 5) })
                }
            }
            Divider().overlay(Theme.tabBorder)
            Segmented(label: "Direction", options: [("up", "Up"), ("down", "Down"), ("up_down", "Up & back")],
                      selection: p.ladder.direction)
            Segmented(label: "Before each key", options: [("none", "None"), ("root", "Root"), ("fifth", "Fifth"), ("triad", "Chord")],
                      selection: Binding(get: { p.wrappedValue.prelude ?? "none" }, set: { p.wrappedValue.prelude = $0 }), last: true)
        }
        .figure(radius: 18, incised: false)
    }

    private var cueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Spoken before the exercise").font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
                TextField("What to say before it", text: $exercise.cue.text,
                          prompt: Text("What to say before it").foregroundStyle(Theme.secondary))
                    .font(Theme.body(16))
                    .submitLabel(.done)
                    .padding(.vertical, 8)
                if let sha = exercise.cue.audioSHA256, !recorder.isRecording {
                    // Your recording: see it, hear it, or remove it to record another.
                    RecordedCue(sha: sha, ms: exercise.cue.audioMS) {
                        exercise.cue.audioSHA256 = nil
                        exercise.cue.audioMS = nil
                    }
                } else if recorder.isRecording {
                    Button("Stop recording", systemImage: "stop.circle.fill") { finishRecording() }
                        .buttonStyle(QuietButtonStyle()).foregroundStyle(Theme.coral)
                } else {
                    Button("Record your own", systemImage: "mic") {
                        Task { await recorder.start() }
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                if let err = recorder.error { Text(err).font(Theme.body(12)).foregroundStyle(Theme.coral) }
            }
            .card(radius: 18, padding: 14)
            Text("Ziren says this before the exercise. If you record your own, Ziren plays your recording instead.")
                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).padding(.horizontal, 4)
        }
    }

    private func finishRecording() {
        if let (sha, ms) = recorder.stop() {
            exercise.cue.audioSHA256 = sha
            exercise.cue.audioMS = ms
        }
    }

    /// Writes the exercise if it changed. One with no parts yet (a new video
    /// or text exercise before anything is added) isn't written.
    private func save() {
        guard let e = exercise.savable,
              store.exercisesByID[e.id] != e, store.exercisesByID[e.id]?.deletedAt == nil else { return }
        store.save(e)
        SyncService.shared.soon()
        saved?(e)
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

private extension Text {
    func stepperFace() -> some View {
        self.font(Theme.body(20, .bold))
            .foregroundStyle(Theme.text)
            .frame(width: 44, height: 44)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Sound, Keys, Cue: black tabs on the clay, the chosen one bright clay.
private struct PartPicker<Part: RawRepresentable & CaseIterable & Hashable>: View where Part.RawValue == String, Part.AllCases: RandomAccessCollection {
    @Binding var selection: Part

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Part.allCases, id: \.self) { p in
                let on = selection == p
                Button { selection = p } label: {
                    Text(p.rawValue).font(Theme.body(14, .bold)).lineLimit(1)
                        .foregroundStyle(on ? Theme.ink : Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? Theme.gold : .clear, in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected, .isHeader] : [])
            }
        }
        .padding(3)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }
}

/// A label over a value, with − and + either side: half a row.
struct CompactStepper: View {
    var label: String
    var value: String
    var down: () -> Void
    var up: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Text(label).font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
            HStack(spacing: 4) {
                Button(action: down) { Text("−").stepperFace() }.accessibilityLabel("Lower \(label.lowercased())")
                Text(value).font(Theme.mono(15, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Button(action: up) { Text("+").stepperFace() }.accessibilityLabel("Raise \(label.lowercased())")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label), \(value)")
    }
}

struct Segmented: View {
    var label: String
    var options: [(id: String, label: String)]
    @Binding var selection: String
    var last = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
            HStack(spacing: 2) {
                ForEach(options, id: \.id) { o in
                    let on = selection == o.id
                    Button { selection = o.id } label: {
                        Text(o.label).font(Theme.body(14, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Theme.ink : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 38)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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

/// A recorded cue: its waveform, filling in as it plays, with play and
/// remove. Remove asks in place, then the Record button comes back.
private struct RecordedCue: View {
    var sha: String
    var ms: Int?
    var remove: () -> Void
    @State private var peaks: [Float] = []
    @State private var audio: AVAudioPlayer?
    @State private var playing = false
    @State private var asking = false

    var body: some View {
        if asking {
            DeleteQuestion(question: "Remove your recording?", detail: "Ziren speaks the text again until you record another.",
                           confirm: "Remove", cancel: { asking = false }, delete: { stop(); remove() })
        } else {
            HStack(spacing: 10) {
                Button { playing ? stop() : play() } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .background(Theme.gold, in: Circle())
                        .overlay(Circle().stroke(Theme.ink, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Stop your recording" : "Hear your recording")
                TimelineView(.animation(paused: !playing)) { _ in
                    let done = playing ? (audio.map { $0.duration > 0 ? $0.currentTime / $0.duration : 0 } ?? 0) : 0
                    Waveform(peaks: peaks, progress: done)
                }
                .frame(height: 36)
                .accessibilityHidden(true)
                Text(Self.length(ms)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                Button { asking = true } label: {
                    Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .background(Theme.control, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.border))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove your recording")
            }
            .task(id: sha) { peaks = await Self.peaks(Cues.file(for: sha), count: 48) }
            .onDisappear { stop() }
        }
    }

    private func play() {
        guard let a = try? AVAudioPlayer(contentsOf: Cues.file(for: sha)) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        a.play()
        audio = a
        playing = true
        Task {
            try? await Task.sleep(for: .seconds(a.duration))
            if audio === a { playing = false }
        }
    }

    private func stop() {
        audio?.stop()
        audio = nil
        playing = false
    }

    static func length(_ ms: Int?) -> String {
        guard let ms else { return "" }
        return String(format: "%.1fs", Double(ms) / 1000)
    }

    /// The loudest sample in each of `count` slices, from 0 to 1.
    nonisolated static func peaks(_ url: URL, count: Int) async -> [Float] {
        await Task.detached {
            guard let f = try? AVAudioFile(forReading: url),
                  let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
                  (try? f.read(into: buf)) != nil, let ch = buf.floatChannelData?[0] else { return [] }
            return MediaStore.peaks(Array(UnsafeBufferPointer(start: ch, count: Int(buf.frameLength))), count: count)
        }.value
    }
}

/// Bars for a recording, bright clay up to `progress` and incised after.
struct Waveform: View {
    var peaks: [Float]
    var progress: Double
    var played = Theme.lightGold
    var resting = Theme.restingRidge

    var body: some View {
        Canvas { ctx, size in
            guard !peaks.isEmpty else { return }
            let step = size.width / CGFloat(peaks.count)
            let w = max(1.5, step * 0.55)
            for (i, p) in peaks.enumerated() {
                let h = max(3, CGFloat(p) * size.height)
                let r = CGRect(x: CGFloat(i) * step + (step - w) / 2, y: (size.height - h) / 2, width: w, height: h)
                let played = Double(i) / Double(peaks.count) < progress
                ctx.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(played ? self.played : resting))
            }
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
