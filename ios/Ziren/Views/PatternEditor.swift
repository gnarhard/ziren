import SwiftUI

/// Draw a pattern by tapping keys. The ridges show it on every key of the
/// ladder; tap a note on the top ridge, or its chip, to change it.
struct PatternEditor: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var pattern: Pattern
    @State private var selected: Int?
    @State private var length = 0.5
    @State private var history: [Pattern] = []
    private let exercise: Exercise
    private let onSave: (Pattern) -> Void

    init(exercise: Exercise, onSave: @escaping (Pattern) -> Void) {
        self.exercise = exercise
        self.onSave = onSave
        _pattern = State(initialValue: exercise.pattern)
    }

    static let lengths: [Double] = [0.5, 1, 2]
    private static let degrees = ["R", "♭2", "2", "♭3", "3", "4", "♭5", "5", "♭6", "6", "♭7", "7"]

    private var root: Int { pattern.ladder.start }
    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ridgePanel
                    Group {
                        chips
                        if let selected, pattern.notes.indices.contains(selected) { editBar(selected) } else { addBar }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    Group {
                        hint
                        keyPad
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    bottomBar
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .foregroundStyle(Theme.onGround)
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                FigureToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.buttonStyle(NavChipStyle()) }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(exercise.name).font(Theme.body(15, .heavy)).lineLimit(1)
                        Text(Self.summary(pattern)).font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).lineLimit(1)
                    }
                    .foregroundStyle(Theme.onGround)
                }
                FigureToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(pattern)
                        dismiss()
                    }
                    .buttonStyle(NavChipStyle(prominent: true))
                    .disabled(pattern.notes.allSatisfy { $0.offset == nil })
                }
            }
        }
        .presentationBackground(Theme.background)
    }

    // MARK: Ridges

    private var ridgePanel: some View {
        let ridges = Ridges.exercise(pattern, category: exercise.category)
        let contour = ridges.rows.first?.contour
        let range = selectedBeats
        return GeometryReader { g in
            ZStack {
                RidgeCanvas(rows: ridges.rows, style: .editor, current: ridges.rows.isEmpty ? nil : 0,
                            playhead: nil, highlight: range)
                if pattern.notes.isEmpty {
                    Text("Tap the keys below to add notes").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard let contour, !ridges.rows.isEmpty else { return }
                let l = RidgeStyle.editor.layout(ridges.rows, in: g.size)
                // Only the top ridge is tappable, as on the boards.
                guard tap.location.y <= l.baseY(0) + 12 else { return }
                let t = (Double(tap.location.x) - l.x0(0)) / l.ridgeWidth * contour.beats
                select(beat: t)
            })
        }
        .frame(height: 180)
        .background(Theme.ridge, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(10)
        .figure(radius: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The pattern on every key of the ladder")
        .accessibilityValue(Self.summary(pattern))
    }

    /// The beats the selected note covers in the top ridge, prelude included.
    private var selectedBeats: ClosedRange<Double>? {
        guard let selected, pattern.notes.indices.contains(selected) else { return nil }
        let pre = (pattern.prelude ?? "none") != "none" ? (pattern.preludeBeats ?? 0) : 0
        let start = pre + pattern.notes[..<selected].reduce(0) { $0 + $1.beats }
        return start...(start + pattern.notes[selected].beats)
    }

    private func select(beat t: Double) {
        let pre = (pattern.prelude ?? "none") != "none" ? (pattern.preludeBeats ?? 0) : 0
        var s = pre
        for (i, n) in pattern.notes.enumerated() {
            if t < s + n.beats { selected = i; return }
            s += n.beats
        }
        selected = pattern.notes.indices.last
    }

    // MARK: Notes

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(pattern.notes.enumerated()), id: \.offset) { i, n in
                        let on = selected == i
                        Button { selected = on ? nil : i } label: {
                            HStack(spacing: 4) {
                                Text(n.offset.map { Music.noteName(root + $0) } ?? "rest").font(Theme.mono(13, .semibold))
                                Text(Self.lengthLabel(n.beats)).font(Theme.mono(11)).foregroundStyle(on ? Color(hex: 0x5A4632) : Theme.secondary)
                            }
                            .foregroundStyle(on ? Theme.ink : Theme.text)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .background(on ? Theme.text : Theme.control, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.ink))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .accessibilityLabel("Note \(i + 1), \(n.offset.map { Music.noteName(root + $0) } ?? "rest"), \(Self.lengthLabel(n.beats)) beat")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .onChange(of: pattern.notes.count) { _, n in withAnimation { proxy.scrollTo(n - 1, anchor: .trailing) } }
            .onChange(of: selected) { _, s in if let s { withAnimation { proxy.scrollTo(s, anchor: .center) } } }
        }
        .accessibilityLabel("Notes in order")
    }

    private var addBar: some View {
        HStack(spacing: 8) {
            lengthButtons(current: length) { length = $0 }
            Button { change { $0.notes.append(Note(offset: nil, beats: length)) } } label: { Text("Rest").lineLimit(1).fixedSize() }
                .buttonStyle(QuietButtonStyle())
            Spacer(minLength: 0)
            iconButton("delete.left", "Remove last note") { change { _ = $0.notes.popLast() } }
                .disabled(pattern.notes.isEmpty)
            iconButton("arrow.uturn.backward", "Undo") { if let p = history.popLast() { pattern = p } }
                .disabled(history.isEmpty)
            iconButton("trash", "Clear pattern") { change { $0.notes.removeAll() } }
                .disabled(pattern.notes.isEmpty)
        }
    }

    private func editBar(_ i: Int) -> some View {
        HStack(spacing: 8) {
            lengthButtons(current: pattern.notes[i].beats) { v in change { $0.notes[i].beats = v } }
            iconButton("chevron.down", "Down a half step") { shift(i, -1) }
                .disabled(pattern.notes[i].offset == nil)
            iconButton("chevron.up", "Up a half step") { shift(i, 1) }
                .disabled(pattern.notes[i].offset == nil)
            Spacer(minLength: 0)
            iconButton("trash", "Delete this note") {
                change { $0.notes.remove(at: i) }
                selected = nil
            }
        }
    }

    private func shift(_ i: Int, _ by: Int) {
        guard let o = pattern.notes[i].offset else { return }
        change { $0.notes[i].offset = min(36, max(-24, o + by)) }
    }

    private func lengthButtons(current: Double, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(Self.lengths, id: \.self) { v in
                let on = abs(current - v) < 1e-6
                Button { set(v) } label: {
                    Text(Self.lengthLabel(v)).font(Theme.mono(14, .semibold))
                        .foregroundStyle(on ? Theme.ink : Theme.text)
                        .frame(width: 44, height: 40)
                        .background(on ? Theme.gold : .clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(v == 0.5 ? "Half beat" : v == 1 ? "1 beat" : "2 beats")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.control, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text)
        .accessibilityLabel(label)
    }

    private var hint: some View {
        HStack {
            if let selected, pattern.notes.indices.contains(selected) {
                VStack(alignment: .leading, spacing: 0) {
                    (Text("Note \(selected + 1) of \(pattern.notes.count) · ")
                     + Text(pattern.notes[selected].offset.map { Music.noteName(root + $0) } ?? "rest").foregroundStyle(Theme.finishedRidge))
                        .font(Theme.body(14, .bold))
                    Text("Tap a key to change it").font(Theme.body(12)).foregroundStyle(Theme.groundSecondary)
                }
                Spacer()
                Button("Done") { self.selected = nil }
                    .buttonStyle(QuietButtonStyle())
            } else {
                Text("Tap to add").font(Theme.body(13, .bold)).foregroundStyle(Theme.onGround)
                Spacer()
                Text("30 notes · \(Music.noteName(root))–\(Music.noteName(root + 29)) · root \(Music.noteName(root))")
                    .font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Key pad

    private var keyPad: some View {
        let lit = Set(pattern.notes.compactMap(\.offset))
        let selectedOffset = selected.flatMap { pattern.notes.indices.contains($0) ? pattern.notes[$0].offset : nil }
        return VStack(spacing: 6) {
            ForEach((0..<5).reversed(), id: \.self) { r in
                HStack(spacing: 6) {
                    ForEach(0..<6, id: \.self) { c in
                        let o = r * 6 + c
                        padKey(o, lit: lit.contains(o), selected: selectedOffset == o)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note keys, 30 notes from \(Music.noteName(root)) to \(Music.noteName(root + 29))")
    }

    private func padKey(_ o: Int, lit: Bool, selected isSelected: Bool) -> some View {
        let m = root + o
        let black = [1, 3, 6, 8, 10].contains(((m % 12) + 12) % 12)
        let isRoot = o % 12 == 0
        return Button { tapKey(o) } label: {
            VStack(spacing: 1) {
                Text(Music.noteName(m)).font(Theme.mono(13, .semibold))
                Text(Self.degrees[o % 12]).font(Theme.mono(10)).opacity(0.75)
            }
            .foregroundStyle(lit || black ? Theme.ink : Theme.text)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(lit ? Theme.gold : black ? Theme.padBlackKey : Theme.padKey, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? (black || lit ? Theme.ink : Theme.text) : isRoot ? Theme.gold : Theme.ink,
                                                                   lineWidth: isSelected ? 2.5 : isRoot ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected != nil ? "Change note to \(Music.noteName(m))" : "Add \(Music.noteName(m))")
    }

    private func tapKey(_ o: Int) {
        if let i = selected, pattern.notes.indices.contains(i) {
            change { $0.notes[i].offset = o }
        } else {
            change { $0.notes.append(Note(offset: o, beats: length)) }
        }
    }

    // MARK: Play, tempo, ladder

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                if previewing { player.stop(); return }
                var e = exercise
                e.pattern = pattern
                Task { try? await player.preview(e) }
            } label: {
                Image(systemName: previewing ? "stop.fill" : "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 64, height: 64)
                    .background(Theme.gold, in: Circle())
                    .overlay(Circle().stroke(Theme.ink, lineWidth: 3))
                    .scaleEffect(previewing ? 1.06 : 1)
                    .animation(.easeInOut(duration: 0.6).repeat(while: previewing), value: previewing)
            }
            .buttonStyle(.plain)
            .disabled(pattern.notes.allSatisfy { $0.offset == nil })
            .accessibilityLabel(previewing ? "Stop" : "Play the pattern")
            HStack(spacing: 4) {
                Button { change { $0.tempoBPM = max(40, $0.tempoBPM - 4) } } label: { Text("−").stepperText() }
                    .accessibilityLabel("Slower")
                VStack(spacing: 0) {
                    Text("\(Int(pattern.tempoBPM))").font(Theme.mono(16, .semibold))
                    Text("bpm").font(Theme.mono(10)).foregroundStyle(Theme.secondary)
                }
                .frame(minWidth: 44)
                .accessibilityElement(children: .combine)
                Button { change { $0.tempoBPM = min(200, $0.tempoBPM + 4) } } label: { Text("+").stepperText() }
                    .accessibilityLabel("Faster")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .padding(4)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text("Ladder").font(Theme.body(11, .bold, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                Text(ladderLabel).font(Theme.mono(13, .semibold))
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.top, 6)
    }

    private var ladderLabel: String {
        let l = pattern.ladder
        let arrow = l.direction == "up_down" ? "↑↓" : l.direction == "down" ? "↓" : "↑"
        return "\(Music.noteName(l.start))→\(Music.noteName(l.end)) \(arrow)"
    }

    private func change(_ f: (inout Pattern) -> Void) {
        history.append(pattern)
        if history.count > 50 { history.removeFirst() }
        f(&pattern)
    }

    static func lengthLabel(_ b: Double) -> String {
        switch b {
        case 0.5: "½"
        case 0.25: "¼"
        case 1.5: "1½"
        default: b == b.rounded() ? "\(Int(b))" : String(format: "%.2g", b)
        }
    }

    /// "7 notes · 4 beats · R 3 5 8 5 3 R"
    static func summary(_ p: Pattern) -> String {
        let beats = p.notes.reduce(0) { $0 + $1.beats }
        let beatsText = beats == beats.rounded() ? "\(Int(beats))" : String(format: "%.1f", beats)
        let degs = p.notes.prefix(12).map { n -> String in
            guard let o = n.offset else { return "·" }
            if o == 0 { return "R" }
            if o == 12 { return "8" }
            return Self.scaleDegree(o)
        }.joined(separator: " ")
        return "\(p.notes.count) notes · \(beatsText) beats · \(degs)"
    }

    private static func scaleDegree(_ o: Int) -> String {
        let names = ["R", "♭2", "2", "♭3", "3", "4", "♭5", "5", "♭6", "6", "♭7", "7"]
        let pc = ((o % 12) + 12) % 12
        if o > 12, pc == 2 { return "9" }
        return names[pc]
    }
}

private extension Text {
    func stepperText() -> some View {
        self.font(Theme.body(20, .bold)).foregroundStyle(Theme.text).frame(width: 44, height: 44)
    }
}

private extension Animation {
    func `repeat`(while on: Bool) -> Animation { on ? repeatForever(autoreverses: true) : self }
}
