import SwiftUI

/// Draw a pattern by tapping keys. A pattern moves from key to key, so it has
/// no fixed notes: everything here is counted from the note it starts on, 1,
/// and the keyboard always begins there. Only the pattern is edited here: one
/// panel shows it once on the root, and Play plays just that. The ladder,
/// tempo, prelude and cue belong to the exercise screen.
struct PatternEditor: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var pattern: Pattern
    @State private var selected: Int?
    @State private var length = 0.5
    @State private var history: [Pattern] = []
    /// The keyboard's first key, in half steps from the starting note: 0, or
    /// whole octaves either way.
    @State private var base = 0
    /// Room beside and under the grid for its steps and beat numbers.
    @ScaledMetric(relativeTo: .caption2) private var gridGutter: CGFloat = 34
    @ScaledMetric(relativeTo: .caption2) private var gridFooter: CGFloat = 18
    private let exercise: Exercise
    private let onSave: (Pattern) -> Void

    init(exercise: Exercise, onSave: @escaping (Pattern) -> Void) {
        self.exercise = exercise
        self.onSave = onSave
        let p = exercise.pattern ?? Pattern.blank(low: LibraryStore.shared.settings.vocalLow)
        _pattern = State(initialValue: p)
    }

    static let lengths: [Double] = [0.5, 1, 2]

    private var root: Int { pattern.ladder.start }

    /// The pattern alone, as the editor shows and plays it: once, on the
    /// root, with no count-in, prelude or rest.
    private var alone: Pattern {
        var p = pattern
        p.ladder = Ladder(start: root, end: root, step: 1, direction: "up")
        p.countIn = nil
        p.prelude = nil
        p.preludeBeats = nil
        p.restBeats = nil
        return p
    }
    private var previewing: Bool { player.routine?.id == "preview" && player.current?.exercise.id == exercise.id }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                patternPanel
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
                playButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 12)
            .frame(maxHeight: .infinity, alignment: .top)
            .fitsWithoutScrolling()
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

    // MARK: Pattern

    /// The pattern's line on a grid of beats and half steps. Tap a note's
    /// stretch to select it.
    private var patternPanel: some View {
        let frieze = Frieze.exercise(alone, category: exercise.category)
        let contour = frieze.figures.first?.contour ?? Contour(segments: [])
        let range = selectedBeats
        return GeometryReader { g in
            let grid = PatternGrid(contour, in: g.size, gutter: gridGutter, footer: gridFooter)
            let style = grid.friezeStyle(contour)
            ZStack {
                PatternGridLines(grid: grid, used: Set(pattern.notes.compactMap(\.offset)),
                                 starts: contour.segments.map(\.start), selected: previewing ? nil : range)
                Group {
                    if previewing {
                        // Playing: the line follows the sound.
                        ExerciseFrieze(pattern: alone, category: exercise.category, style: style, live: true)
                    } else {
                        FriezeCanvas(figures: frieze.figures, style: style, current: frieze.figures.isEmpty ? nil : 0,
                                     playhead: nil, highlight: range)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard !previewing, !pattern.notes.isEmpty else { return }
                select(beat: grid.beat(at: tap.location.x))
            })
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(minHeight: 110, maxHeight: .infinity)
        .background(Theme.ridge, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(10)
        .figure(radius: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The pattern")
        .accessibilityValue(Self.summary(pattern))
    }

    /// The beats the selected note covers in the pattern.
    private var selectedBeats: ClosedRange<Double>? {
        guard let selected, pattern.notes.indices.contains(selected) else { return nil }
        let start = pattern.notes[..<selected].reduce(0) { $0 + $1.beats }
        return start...(start + pattern.notes[selected].beats)
    }

    private func select(beat t: Double) {
        var s = 0.0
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
                                Text(n.offset.map(Music.step) ?? "rest").font(Theme.mono(15, .semibold))
                                Text(Self.lengthLabel(n.beats)).font(Theme.mono(11)).foregroundStyle(on ? Theme.inkSecondary : Theme.secondary)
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
                        .accessibilityLabel("Note \(i + 1), \(n.offset.map(Music.spokenStep) ?? "rest"), \(Self.lengthLabel(n.beats)) beat")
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
            // Takes what the other buttons leave, down to a narrow phone.
            lengthButtons(current: length) { length = $0 }.layoutPriority(1)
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
                        .frame(minWidth: 34, maxWidth: 44, minHeight: 40, maxHeight: 40)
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
                     + Text(pattern.notes[selected].offset.map(Music.step) ?? "rest").foregroundStyle(Theme.finishedRidge))
                        .font(Theme.body(14, .bold))
                    Text("Tap a key to change it").font(Theme.body(12)).foregroundStyle(Theme.groundSecondary)
                }
                Spacer()
                Button("Done") { self.selected = nil }
                    .buttonStyle(QuietButtonStyle())
            } else {
                Text("Tap a key to add a note").font(Theme.body(13, .bold)).foregroundStyle(Theme.onGround)
                Spacer()
                Text("1 is the starting note")
                    .font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Keyboard

    /// Notes the pattern may use, as offsets from the starting note.
    private static let offsets = -24...36

    private var keyPad: some View {
        let lit = Set(pattern.notes.compactMap(\.offset))
        let below = lit.contains { $0 < base }, above = lit.contains { $0 > base + 12 }
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                octaveButton(down: true, marked: below)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text("\(Music.step(base)) to \(Music.step(base + 12))").font(Theme.body(14, .heavy))
                    if base != 0 {
                        let n = abs(base) / 12
                        Text("\(n) octave\(n == 1 ? "" : "s") \(base > 0 ? "up" : "down")").font(Theme.mono(11)).foregroundStyle(Theme.groundSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                octaveButton(down: false, marked: above)
            }
            StepKeyboard(base: base, lit: lit, selected: selected.flatMap { pattern.notes.indices.contains($0) ? pattern.notes[$0].offset : nil },
                         label: { (selected != nil ? "Change note to " : "Add ") + Music.spokenStep($0) }, tap: tapKey)
                // Shorter on a small phone, so Play stays on the screen.
                .frame(minHeight: 116, idealHeight: 116, maxHeight: 160)
        }
        .onChange(of: selected) { _, s in
            // Show the keys around the note being changed.
            if let s, pattern.notes.indices.contains(s), let o = pattern.notes[s].offset, !(base...base + 12).contains(o) {
                withAnimation(.snappy) { base = min(24, Int((Double(o) / 12).rounded(.down)) * 12) }
            }
        }
    }

    /// A dot on the button says the pattern has notes that way.
    private func octaveButton(down: Bool, marked: Bool) -> some View {
        let next = base + (down ? -12 : 12)
        let ok = Self.offsets.contains(next) && Self.offsets.contains(next + 12)
        return Button { withAnimation(.snappy) { base = next } } label: {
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
                        // Onto the capsule's rounded edge, not the empty corner.
                        .offset(x: down ? 3 : -3, y: 3)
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

    // MARK: Play

    /// Play, or Stop while this pattern plays; a ring pulses out while it does.
    private var playButton: some View {
        Button {
            if previewing { player.stop(); return }
            // Just the pattern: no spoken cue, and one pass on the root.
            var e = exercise
            e.pattern = alone
            e.cue = Cue(text: "")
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

    /// "7 notes · 4 beats · 1 3 5 8 5 3 1"
    static func summary(_ p: Pattern) -> String {
        let beats = p.notes.reduce(0) { $0 + $1.beats }
        let beatsText = beats == beats.rounded() ? "\(Int(beats))" : String(format: "%.1f", beats)
        let steps = p.notes.prefix(12).map { $0.offset.map(Music.step) ?? "·" }.joined(separator: " ")
        return "\(p.notes.count) notes · \(beatsText) beats · \(steps)"
    }
}

/// An octave of keys from the starting note to its octave, 1 to 8. The keys
/// always stand like C to C, whatever key the pattern is in, so the same step
/// is always in the same place. Keys in the pattern are bright clay and the
/// one being changed is ringed.
private struct StepKeyboard: View {
    /// The first key, in half steps from the starting note.
    var base: Int
    var lit: Set<Int>
    var selected: Int?
    var label: (Int) -> String
    var tap: (Int) -> Void

    private static let whites = [0, 2, 4, 5, 7, 9, 11, 12]
    /// Black keys and the white key each sits after.
    private static let blacks: [(step: Int, after: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / CGFloat(Self.whites.count)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Self.whites, id: \.self) { s in
                        key(base + s, black: false).frame(width: w, height: g.size.height)
                    }
                }
                ForEach(Self.blacks, id: \.step) { b in
                    key(base + b.step, black: true)
                        .frame(width: w * 0.66, height: g.size.height * 0.6)
                        .offset(x: w * CGFloat(b.after + 1) - w * 0.33)
                }
            }
        }
        .padding(6)
        .figure(radius: 16, incised: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard, \(Music.spokenStep(base)) to \(Music.spokenStep(base + 12))")
    }

    private func key(_ o: Int, black: Bool) -> some View {
        let on = lit.contains(o), isSel = selected == o
        let fill: Color = on ? Theme.gold : black ? Theme.ink : Theme.text
        let ink: Color = on || !black ? Theme.ink : Theme.text
        let shape = RoundedRectangle(cornerRadius: black ? 6 : 8)
        return Button { tap(o) } label: {
            shape.fill(fill)
                .overlay(shape.strokeBorder(isSel ? Theme.coral : Theme.ink, lineWidth: isSel ? 3 : 1.5))
                .overlay(alignment: .bottom) {
                    VStack(spacing: 3) {
                        // The starting note, and only that one, carries a dot.
                        if o == 0 { Circle().fill(on ? Theme.ink : Theme.finishedRidge).frame(width: 7, height: 7) }
                        Text(Music.step(o)).font(black ? Theme.mono(11, .semibold) : Theme.body(18, .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(ink)
                    .padding(.bottom, black ? 6 : 10)
                }
                .padding(.horizontal, black ? 0 : 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(o))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
