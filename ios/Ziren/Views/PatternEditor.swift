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
    /// The octave the keyboard shows, as MIDI octave numbers (C4 is 60).
    @State private var octave: Int
    private let exercise: Exercise
    private let onSave: (Pattern) -> Void

    init(exercise: Exercise, onSave: @escaping (Pattern) -> Void) {
        self.exercise = exercise
        self.onSave = onSave
        _pattern = State(initialValue: exercise.pattern)
        _octave = State(initialValue: Self.octave(of: exercise.pattern.ladder.start))
    }

    static func octave(of midi: Int) -> Int { Int((Double(midi) / 12).rounded(.down)) - 1 }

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
                FigureToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.buttonStyle(NavChipStyle()) }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(exercise.name).font(Theme.body(15, .heavy)).lineLimit(1)
                        Text(Self.summary(pattern)).font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary).lineLimit(1)
                    }
                    .foregroundStyle(Theme.onGround)
                }
                FigureToolbarItem(placement: .topBarTrailing) {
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
                if previewing {
                    // Playing: the ridges follow the sound, siren and all.
                    ExerciseRidges(pattern: pattern, category: exercise.category, style: .editor, live: true)
                } else {
                    RidgeCanvas(rows: ridges.rows, style: .editor, current: ridges.rows.isEmpty ? nil : 0,
                                playhead: nil, highlight: range)
                }
                if pattern.notes.isEmpty {
                    Text("Tap the keys below to add notes").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard !previewing, let contour, !ridges.rows.isEmpty else { return }
                let l = RidgeStyle.editor.layout(ridges.rows, in: g.size)
                // Only the top ridge is tappable, as on the boards.
                guard tap.location.y <= l.baseY(0) + 12 else { return }
                let t = (Double(tap.location.x) - l.x0(0)) / l.ridgeWidth * contour.beats
                select(beat: t)
            })
        }
        .frame(height: 180)
        .overlay(alignment: .topLeading) {
            if previewing { PreviewStatus().padding(8) }
        }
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
                Text("Tap a key to add a note").font(Theme.body(13, .bold)).foregroundStyle(Theme.onGround)
                Spacer()
                Text("root \(Music.noteName(root))")
                    .font(Theme.mono(11, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Keyboard

    /// Notes the pattern may use, as offsets from the root.
    private static let offsets = -24...36
    private var lowest: Int { root + Self.offsets.lowerBound }
    private var highest: Int { root + Self.offsets.upperBound }

    private var keyPad: some View {
        let lit = Set(pattern.notes.compactMap { $0.offset.map { root + $0 } })
        let selectedMidi = selected.flatMap { pattern.notes.indices.contains($0) ? pattern.notes[$0].offset.map { root + $0 } : nil }
        let c = (octave + 1) * 12
        let below = lit.contains { $0 < c }, above = lit.contains { $0 >= c + 12 }
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                octaveButton(down: true, marked: below)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text("Octave \(octave)").font(Theme.body(14, .heavy))
                    Text("\(Music.noteName(c))–\(Music.noteName(c + 11))").font(Theme.mono(11)).foregroundStyle(Theme.groundSecondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                octaveButton(down: false, marked: above)
            }
            PianoOctave(start: c, root: root, lit: lit, selected: selectedMidi, allowed: lowest...highest,
                        degree: { Self.degrees[(($0 - root) % 12 + 12) % 12] },
                        label: { m in selected != nil ? "Change note to \(Music.noteName(m))" : "Add \(Music.noteName(m))" }) { m in
                tapKey(m - root)
            }
            .frame(height: 160)
        }
        .onChange(of: selected) { _, s in
            // Show the octave of the note being changed.
            if let s, pattern.notes.indices.contains(s), let o = pattern.notes[s].offset {
                withAnimation(.snappy) { octave = Self.octave(of: root + o) }
            }
        }
    }

    /// A dot on the button says the pattern has notes that way.
    private func octaveButton(down: Bool, marked: Bool) -> some View {
        let next = octave + (down ? -1 : 1)
        let ok = down ? (next + 2) * 12 - 1 >= lowest : (next + 1) * 12 <= highest
        return Button { withAnimation(.snappy) { octave = next } } label: {
            HStack(spacing: 6) {
                if down { Image(systemName: "chevron.left") }
                Text(down ? "Lower" : "Higher")
                if !down { Image(systemName: "chevron.right") }
            }
            .font(Theme.body(14, .bold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Theme.control, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border))
            .overlay(alignment: down ? .topLeading : .topTrailing) {
                if marked {
                    Circle().fill(Theme.gold).frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Theme.ink, lineWidth: 1.5))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!ok)
        .opacity(ok ? 1 : 0.4)
        .accessibilityLabel(down ? "Octave down" : "Octave up")
        .accessibilityValue(marked ? "Has notes" : "")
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
        VStack(spacing: 12) {
            HStack(spacing: 22) {
                transportButton("backward.fill", "Previous key") { player.previousKey() }
                playButton
                transportButton("forward.fill", "Next key") { player.nextKey() }
            }
            HStack(spacing: 12) {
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
        }
        .padding(.top, 6)
    }

    /// Play, or Stop while this pattern plays; a ring pulses out while it does.
    private var playButton: some View {
        Button {
            if previewing { player.stop(); return }
            var e = exercise
            e.pattern = pattern
            selected = nil
            Task { try? await player.preview(e) }
        } label: {
            ZStack {
                if previewing {
                    Circle().stroke(Theme.gold, lineWidth: 3)
                        .phaseAnimator([false, true]) { v, out in
                            v.scaleEffect(out ? 1.45 : 1).opacity(out ? 0 : 0.9)
                        } animation: { out in out ? .easeOut(duration: 1.1) : .linear(duration: 0.01) }
                }
                Circle().fill(previewing ? Theme.text : Theme.gold)
                    .overlay(Circle().stroke(Theme.ink, lineWidth: 3))
                Image(systemName: previewing ? "stop.fill" : "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 68, height: 68)
        }
        .buttonStyle(.plain)
        .disabled(!previewing && pattern.notes.allSatisfy { $0.offset == nil })
        .accessibilityLabel(previewing ? "Stop" : "Play the pattern")
    }

    private func transportButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 50, height: 50)
                .background(Theme.control, in: Circle())
                .overlay(Circle().strokeBorder(Theme.border))
        }
        .buttonStyle(.plain)
        .disabled(!previewing)
        .opacity(previewing ? 1 : 0.4)
        .accessibilityLabel(label)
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

/// "Cue", or "Key 3 of 12", over the ridges while the pattern plays.
private struct PreviewStatus: View {
    @Environment(Player.self) private var player

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            Text(text(player.position(at: player.playhead())))
                .font(Theme.mono(11, .semibold))
                .foregroundStyle(Theme.lightGold)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Theme.ink.opacity(0.8), in: Capsule())
        }
    }

    private func text(_ pos: StepPosition?) -> String {
        guard let pos else { return "Getting ready" }
        guard pos.pass != nil || pos.beat > 0 else { return "Cue" }
        return "Key \(pos.keyIndex + 1) of \(pos.keyCount)"
    }
}

/// One octave of a piano, C to B. Keys in the pattern are gold, the one
/// being changed is ringed, and the root's key carries a dot.
struct PianoOctave: View {
    var start: Int
    var root: Int
    var lit: Set<Int>
    var selected: Int?
    var allowed: ClosedRange<Int>
    var degree: (Int) -> String
    var label: (Int) -> String
    var tap: (Int) -> Void

    private static let whites = [0, 2, 4, 5, 7, 9, 11]
    /// Black keys and the white key each sits after.
    private static let blacks: [(pc: Int, after: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Self.whites, id: \.self) { pc in
                        key(start + pc, black: false).frame(width: w, height: g.size.height)
                    }
                }
                ForEach(Self.blacks, id: \.pc) { b in
                    key(start + b.pc, black: true)
                        .frame(width: w * 0.62, height: g.size.height * 0.6)
                        .offset(x: w * CGFloat(b.after + 1) - w * 0.31)
                }
            }
        }
        .padding(6)
        .figure(radius: 16, incised: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard, \(Music.noteName(start)) to \(Music.noteName(start + 11))")
    }

    private func key(_ m: Int, black: Bool) -> some View {
        let on = lit.contains(m), isSel = selected == m, ok = allowed.contains(m)
        let isRoot = ((m - root) % 12 + 12) % 12 == 0
        let fill: Color = on ? Theme.gold : black ? Theme.ink : Theme.text
        let ink: Color = on || !black ? Theme.ink : Theme.text
        let shape = RoundedRectangle(cornerRadius: black ? 6 : 8)
        return Button { tap(m) } label: {
            shape.fill(fill)
                .overlay(shape.strokeBorder(isSel ? Theme.coral : Theme.ink, lineWidth: isSel ? 3 : 1.5))
                .overlay(alignment: .bottom) {
                    VStack(spacing: 2) {
                        if isRoot { Circle().fill(on ? Theme.ink : Theme.gold).frame(width: 7, height: 7) }
                        if !black { Text(Music.noteName(m)).font(Theme.mono(11, .semibold)) }
                        Text(degree(m)).font(Theme.mono(black ? 9 : 10)).opacity(0.75)
                    }
                    .foregroundStyle(ink)
                    .padding(.bottom, black ? 6 : 10)
                }
                .padding(.horizontal, black ? 0 : 2)
                .opacity(ok ? 1 : 0.35)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ok)
        .accessibilityLabel(label(m))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

