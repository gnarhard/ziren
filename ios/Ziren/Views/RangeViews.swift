import SwiftUI

/// One end of the singer's range: the note, nudged by semitones or picked
/// from a list, with a button to hear it and one to find it by singing.
struct RangeNoteRow: View {
    enum End { case low, high }

    var title: String
    var end: End
    @Binding var midi: Int
    /// Where this end may go without crossing the other one.
    var allowed: ClosedRange<Int>
    var tone: TonePlayer
    @State private var finding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                Spacer()
                Button { set(midi - 1) } label: { Image(systemName: "minus").frame(width: 20, height: 20) }
                    .disabled(midi <= allowed.lowerBound)
                    .accessibilityLabel("Down a semitone")
                Menu {
                    Picker(title, selection: Binding(get: { midi }, set: set)) {
                        ForEach(allowed.reversed(), id: \.self) { n in Text(Music.noteName(n)).tag(n) }
                    }
                } label: {
                    Text(Music.noteName(midi))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .frame(minWidth: 52)
                }
                .accessibilityLabel("\(title), \(Music.noteName(midi))")
                Button { set(midi + 1) } label: { Image(systemName: "plus").frame(width: 20, height: 20) }
                    .disabled(midi >= allowed.upperBound)
                    .accessibilityLabel("Up a semitone")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(Theme.secondary)
            HStack(spacing: 8) {
                Button { tone.play(midi) } label: { Label("Hear it", systemImage: "speaker.wave.2.fill") }
                Button { finding = true } label: { Label("Sing to find it", systemImage: "mic.fill") }
            }
            .font(.subheadline)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(Theme.secondary)
            .foregroundStyle(Theme.text)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $finding) {
            PitchFinderSheet(title: title, end: end, allowed: allowed, tone: tone) { set($0) }
                .noTabBarMargin()
        }
    }

    private func set(_ n: Int) {
        guard allowed.contains(n) else { return }
        midi = n
        tone.play(n)
    }
}

/// Listens while the singer slides to the edge of their range, and offers
/// the lowest (or highest) note they held steadily.
struct PitchFinderSheet: View {
    var title: String
    var end: RangeNoteRow.End
    var allowed: ClosedRange<Int>
    var tone: TonePlayer
    var use: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var listener = PitchListener()

    private var found: Int? { end == .low ? listener.lowest : listener.highest }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(end == .low
                     ? "Slide down to the lowest note you can sing clearly, and hold it for a moment."
                     : "Slide up to the highest note you can sing clearly, and hold it for a moment.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 6) {
                    Text(listener.note.map(Music.noteName) ?? "–")
                        .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(.snappy, value: listener.note)
                    TuningBar(cents: listener.note == nil ? nil : listener.cents)
                        .frame(width: 180, height: 6)
                    Text(listener.isListening ? "Listening" : " ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                VStack(spacing: 10) {
                    Button {
                        if let found { use(found) }
                        dismiss()
                    } label: {
                        Text(found.map { "Use \(Music.noteName($0))" } ?? "Use this note")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(found.map { !allowed.contains($0) } ?? true)

                    HStack(spacing: 16) {
                        Text(found.map { "\(end == .low ? "Lowest" : "Highest") so far: \(Music.noteName($0))" } ?? "Nothing heard yet")
                        if found != nil {
                            Button("Hear it") { if let found { tone.play(found) } }
                            Button("Start over") { listener.reset() }
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 20)

                    if let found, !allowed.contains(found) {
                        Text(end == .low ? "That's at or above your highest note." : "That's at or below your lowest note.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if let e = listener.error { Text(e).font(.footnote).foregroundStyle(.red) }
                }
            }
            .padding()
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .task { await listener.start() }
        .onDisappear { listener.stop() }
    }
}

/// How far the held note is from dead on: a dot that slides left when flat and right when sharp.
struct TuningBar: View {
    var cents: Double?

    var body: some View {
        GeometryReader { g in
            ZStack {
                Capsule().fill(Color(.tertiarySystemFill))
                Rectangle().fill(Color.secondary).frame(width: 1.5, height: g.size.height + 6)
                if let cents {
                    Circle()
                        .fill(abs(cents) < 15 ? Color.green : Color.orange)
                        .frame(width: 12, height: 12)
                        .offset(x: CGFloat(max(-50, min(50, cents)) / 50) * (g.size.width / 2 - 6))
                        .animation(.snappy, value: cents)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
