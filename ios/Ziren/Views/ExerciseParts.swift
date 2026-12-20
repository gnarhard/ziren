import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The groups of settings under an exercise's run, one at a time.
nonisolated enum ExercisePart: String, CaseIterable, Sendable {
    case pattern = "Pattern", media = "Media", text = "Text", sound = "Sound", cue = "Cue"
}

nonisolated extension Exercise {
    /// Which of pattern, media and instructions the exercise has.
    var parts: [ExercisePart] {
        var p: [ExercisePart] = []
        if pattern != nil { p.append(.pattern) }
        if media != nil { p.append(.media) }
        if instructions != nil { p.append(.text) }
        return p
    }

    /// False when `part` is the only one left: an exercise needs at least one.
    /// Sound and cue aren't parts in this sense and can always change.
    func canRemove(_ part: ExercisePart) -> Bool {
        guard [.pattern, .media, .text].contains(part), parts.contains(part) else { return true }
        return parts.count > 1
    }

    /// A row's second line: the sung range, or what the exercise is when it
    /// has no pattern, then how long it takes.
    func stepDetail(range: String?, seconds: Double) -> String {
        let what = range ?? media.map { $0.isVideo ? "Video" : "Audio" } ?? (instructions != nil ? "Text" : nil)
        return [what, Estimate.label(seconds)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The exercise as it can be saved: empty instructions dropped, or nil
    /// when nothing is left to play or read.
    var savable: Exercise? {
        var e = self
        if e.instructions?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { e.instructions = nil }
        return e.parts.isEmpty ? nil : e
    }
}

/// Minutes and seconds, "1:20".
nonisolated func clock(_ ms: Int) -> String {
    let s = Int((Double(ms) / 1000).rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// A video picked from Photos, copied out of the picker's temporary file.
nonisolated struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

/// One audio or video file: pick it from Photos or Files, see what it is,
/// replace it or take it off.
struct MediaPartSection: View {
    @Binding var exercise: Exercise
    @State private var photo: PhotosPickerItem?
    @State private var choosingFile = false
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 12) {
                if let m = exercise.media {
                    HStack(spacing: 10) {
                        Image(systemName: m.isVideo ? "film" : "waveform").font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.lightGold).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name ?? (m.isVideo ? "Video" : "Recording")).font(Theme.body(16, .bold)).lineLimit(1)
                            Text("\(m.isVideo ? "Video" : "Audio") · \(clock(m.durationMS))")
                                .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.text)
                    .accessibilityElement(children: .combine)
                    if !MediaStore.has(m) {
                        Text(m.isVideo ? "This video isn't on this phone yet." : "This recording isn't on this phone yet.")
                            .font(Theme.body(12)).foregroundStyle(Theme.coral)
                    }
                }
                if importing {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.text)
                        Text("Getting it ready…").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                    }
                    .frame(minHeight: 44)
                } else {
                    pickers
                }
                if exercise.media != nil, !importing, exercise.canRemove(.media) {
                    ConfirmingDeleteButton(title: "Remove", question: "Remove this file?", confirm: "Remove") {
                        exercise.media = nil
                    }
                } else if exercise.media != nil, !importing {
                    needsAPart
                }
                if let error { Text(error).font(Theme.body(12)).foregroundStyle(Theme.coral) }
            }
            .card(radius: 18, padding: 14)
            Text("Pick a video or recording to play with this exercise. Its sound plays through Ziren; a video plays on the player.")
                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).padding(.horizontal, 4)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            run {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw MediaStore.ImportError.unreadable }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                return try await MediaStore.importFile(movie.url, kind: "video")
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.audio, .movie]) { result in
            guard case .success(let url) = result else { return }
            run {
                // Copy it out while we may read it, then convert the copy.
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(url.lastPathComponent)
                try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: copy)
                defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                let video = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
                return try await MediaStore.importFile(copy, kind: video ? "video" : "audio")
            }
        }
    }

    private var pickers: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $photo, matching: .any(of: [.videos]), preferredItemEncoding: .compatible) {
                Label(exercise.media == nil ? "From Photos" : "Replace from Photos", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            Button { choosingFile = true } label: {
                Label(exercise.media == nil ? "From Files" : "Replace from Files", systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .buttonStyle(QuietButtonStyle(radius: 14))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func run(_ work: @escaping () async throws -> Media) {
        importing = true
        error = nil
        Task {
            do {
                exercise.media = try await work()
            } catch let e as MediaStore.ImportError {
                error = e.errorDescription
            } catch {
                self.error = "That file can't be played. Pick another."
            }
            importing = false
        }
    }
}

/// Text for the singer: shown on the player and, if they want, read aloud.
struct TextPartSection: View {
    @Binding var exercise: Exercise
    var focused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                Text("What to do").font(Theme.body(12, .bold, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
                TextField("What to do", text: text, prompt: Text("Roll your shoulders back, then breathe in for four.").foregroundStyle(Theme.secondary),
                          axis: .vertical)
                    .font(Theme.body(16))
                    .lineLimit(4...12)
                    .focused(focused)
                    .padding(.vertical, 4)
                if exercise.instructions != nil {
                    Toggle("Read it aloud", isOn: readAloud)
                        .toggleStyle(FigureToggleStyle())
                        .font(Theme.body(16, .semibold))
                }
                if !exercise.canRemove(.text) { needsAPart }
            }
            .foregroundStyle(Theme.text)
            .card(radius: 18, padding: 14)
            Text(exercise.isTextOnly || exercise.parts.isEmpty
                 ? "The player shows this and waits until you tap Next."
                 : "The player shows this while the exercise plays.")
                .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).padding(.horizontal, 4)
        }
    }

    /// Emptying the text takes the instructions off, unless they're the last part.
    private var text: Binding<String> {
        Binding(get: { exercise.instructions?.text ?? "" }, set: { new in
            let cut = String(new.prefix(Instructions.maxText))
            if cut.isEmpty, exercise.instructions != nil, exercise.canRemove(.text) {
                exercise.instructions = nil
            } else if exercise.instructions == nil {
                exercise.instructions = Instructions(text: cut)
            } else {
                exercise.instructions?.text = cut
            }
        })
    }

    private var readAloud: Binding<Bool> {
        Binding(get: { exercise.instructions?.readAloud ?? false }, set: { exercise.instructions?.readAloud = $0 })
    }
}

/// Said under a control that can't take off the last part.
@MainActor var needsAPart: some View {
    Text("An exercise needs at least one part.").font(Theme.body(12)).foregroundStyle(Theme.secondary)
}

/// What stands where a pattern's frieze would: the video's first frame or
/// the recording's waveform, as black figures on clay.
struct MediaPicture: View {
    var media: Media
    /// How much has played, 0 to 1; the rest is drawn faint.
    var progress: Double = 1
    var bars = 48
    @State private var poster: UIImage?
    @State private var peaks: [Float]?

    var body: some View {
        ZStack {
            Theme.background
            if media.isVideo {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink.opacity(0.6))
                }
            } else if let peaks, !peaks.isEmpty {
                Waveform(peaks: peaks, progress: progress, played: Theme.ink, resting: Theme.ink.opacity(0.3))
                    .padding(.horizontal, 6).padding(.vertical, 4)
            } else {
                Image(systemName: "waveform").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink.opacity(0.6))
            }
        }
        .clipped()
        .task(id: media.sha256) {
            if media.isVideo { poster = await MediaStore.poster(media) } else { peaks = await MediaStore.waveform(media, count: bars) }
        }
        .accessibilityHidden(true)
    }
}

/// An exercise's small picture in lists: its pattern's frieze, else its
/// video's first frame or recording's waveform, else a mark for text.
struct ExerciseThumbnail: View {
    var exercise: Exercise
    var size = CGSize(width: 64, height: 48)

    var body: some View {
        if exercise.pattern != nil {
            FriezeThumbnail(exercise: exercise, size: size)
        } else {
            Group {
                if let m = exercise.media {
                    MediaPicture(media: m, bars: max(8, Int(size.width / 4)))
                } else {
                    ZStack {
                        Theme.background
                        Image(systemName: "text.alignleft").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink.opacity(0.7))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
            .accessibilityHidden(true)
        }
    }
}
