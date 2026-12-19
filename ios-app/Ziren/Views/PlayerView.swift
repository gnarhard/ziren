import SwiftUI

/// The routine playing: where you are in it, the ridges with the siren on
/// the current key, the note sounding on a piano strip, and big controls.
/// Used with one hand, often at a red light, so every target is 44 points
/// or more.
struct PlayerView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let item = player.current, let routine = player.routine {
                content(item, routine)
            } else {
                VStack {
                    Spacer()
                    Text("Nothing playing").font(Theme.body(16)).foregroundStyle(Theme.groundSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Theme.onGround)
        .background(Theme.background)
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
    }

    private func content(_ item: Player.Item, _ routine: Routine) -> some View {
        let pattern = item.exercise.pattern.withOverrides(item.step)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(routine).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                progress
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.exercise.name).font(Theme.title(34)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(item.exercise.cue.text).font(Theme.body(14)).foregroundStyle(Theme.groundSecondary).lineLimit(2)
                    WaveBand().padding(.top, 8)
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1.0 / 30, paused: !player.isPlaying)) { _ in
                    let pos = player.position(at: player.playhead())
                    VStack(spacing: 12) {
                        NowCard(position: pos, keys: (try? pattern.ladder.keys()) ?? [], pattern: pattern)
                        ZStack(alignment: .bottomTrailing) {
                            ExerciseRidges(pattern: pattern, category: item.exercise.category, style: .player, live: true)
                                .frame(height: 276)
                                .background(Theme.ridge, in: RoundedRectangle(cornerRadius: 8))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            if let pos {
                                Text("key \(pos.keyIndex + 1) of \(pos.keyCount)")
                                    .font(Theme.mono(12, relativeTo: .caption))
                                    .foregroundStyle(Theme.secondary)
                                    .padding(8)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(10)
                        .figure(radius: 16)
                        PianoStrip(pattern: pattern, position: pos)
                    }
                }
                if player.isPreparing {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.onGround)
                        Text("Getting the next exercise ready…").font(Theme.body(13)).foregroundStyle(Theme.groundSecondary)
                    }
                }
                transport
                Button("Stop warm-up", role: .destructive) {
                    player.stop()
                    dismiss()
                }
                .buttonStyle(DestructiveButtonStyle())
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 22)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func header(_ routine: Routine) -> some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.onGround)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .padding(.leading, -10)
            .accessibilityLabel("Close player")
            Spacer(minLength: 0)
            (Text(routine.name).font(Theme.body(14, .bold))
             + Text(routine.id == "preview" ? "" : " · step \(player.index + 1) of \(player.items.count)")
                .font(Theme.body(14, .semibold)).foregroundStyle(Theme.groundSecondary))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(remaining)
                .font(Theme.mono(13, relativeTo: .footnote))
                .foregroundStyle(Theme.groundSecondary)
                .frame(width: 54, alignment: .trailing)
                .accessibilityLabel("\(remaining) left in this exercise")
        }
        .frame(height: 44)
    }

    private var progress: some View {
        HStack(spacing: 4) {
            ForEach(player.items.indices, id: \.self) { i in
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.onGround.opacity(0.22))
                        Capsule().fill(Theme.onGround).frame(width: g.size.width * fill(i))
                    }
                }
                .frame(height: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Exercise \(player.index + 1) of \(player.items.count)")
    }

    private func fill(_ i: Int) -> Double {
        if i < player.index { return 1 }
        if i > player.index { return 0 }
        return player.stepSeconds > 0 ? min(1, player.elapsed / player.stepSeconds) : 0
    }

    private var transport: some View {
        HStack(spacing: 28) {
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 20)).foregroundStyle(Theme.text)
                    .frame(width: 52, height: 52)
                    .background(Theme.control, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.border))
            }
            .accessibilityLabel("Previous exercise")
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 72, height: 72)
                    .background(Theme.gold, in: Circle())
                    .overlay(Circle().stroke(Theme.ink, lineWidth: 3))
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 20)).foregroundStyle(Theme.text)
                    .frame(width: 52, height: 52)
                    .background(Theme.control, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.border))
            }
            .accessibilityLabel("Next exercise")
            Spacer()
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private var remaining: String {
        let s = max(0, Int((player.stepSeconds - player.elapsed).rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The note sounding now, its degree in the key, and where the ladder is going.
struct NowCard: View {
    var position: StepPosition?
    var keys: [Int]
    var pattern: Pattern

    private static let degrees = ["root", "♭2", "2nd", "♭3", "3rd", "4th", "♭5", "5th", "♭6", "6th", "♭7", "7th"]

    var body: some View {
        let key = position.flatMap { keys.indices.contains($0.keyIndex) ? keys[$0.keyIndex] : nil } ?? keys.first
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Now", onFigure: true)
                Text(position?.midi.map(Music.noteName) ?? key.map(Music.noteName) ?? "–")
                    .font(Theme.body(38, .heavy, relativeTo: .largeTitle))
                    .foregroundStyle(position?.midi != nil ? Theme.lightGold : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 112, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(degree(key)).font(Theme.mono(14, .semibold))
                if let key {
                    (Text("Key ") + Text(Music.noteName(key)).foregroundStyle(Theme.text).bold() + Text(" · \(direction)"))
                        .font(Theme.body(13, relativeTo: .footnote))
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 80)
        .figure(radius: 18)
        .accessibilityElement(children: .combine)
    }

    private func degree(_ key: Int?) -> String {
        guard let key, let m = position?.midi else {
            return position?.pass == nil ? "Listen" : "Breathe"
        }
        let d = m - key
        if d == 12 { return "octave of \(Music.noteName(key))" }
        return "\(Self.degrees[((d % 12) + 12) % 12]) of \(Music.noteName(key))"
    }

    private var direction: String {
        guard let p = position, let peak = keys.indices.max(by: { keys[$0] < keys[$1] }) else { return "" }
        if pattern.ladder.direction == "down" { return p.keyIndex == keys.count - 1 ? "last key" : "coming down" }
        if p.keyIndex < peak { return "going up" }
        if p.keyIndex == peak { return "top of the ladder" }
        return "coming down"
    }
}

/// A two-and-a-half octave keyboard that lights the note sounding and tints
/// the current key's root.
struct PianoStrip: View {
    var pattern: Pattern
    var position: StepPosition?

    private static let black: Set<Int> = [1, 3, 6, 8, 10]

    var body: some View {
        let keys = (try? pattern.ladder.keys()) ?? []
        let root = position.flatMap { keys.indices.contains($0.keyIndex) ? keys[$0.keyIndex] : nil } ?? keys.first ?? 48
        let base = baseNote(keys)
        let lit = position?.midi
        Canvas { ctx, size in
            let whites = (0..<30).filter { !Self.black.contains((base + $0) % 12) }
            let ww = size.width / CGFloat(whites.count)
            var wi = 0
            var blacks: [(x: CGFloat, on: Bool)] = []
            for o in 0..<30 {
                let m = base + o
                if Self.black.contains(m % 12) {
                    blacks.append((CGFloat(wi) * ww - 6, m == lit))
                } else {
                    let r = CGRect(x: CGFloat(wi) * ww + 0.5, y: 0, width: ww - 1, height: size.height)
                    let color = m == lit ? Theme.gold : (m == root || m == root + 12) ? Theme.keyTint : Theme.whiteKey
                    ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(color))
                    if m == lit {
                        // Bright clay is close to the keys' own clay, so the note sounding also gets a black dot.
                        ctx.fill(Path(ellipseIn: CGRect(x: r.midX - 4, y: r.maxY - 16, width: 8, height: 8)), with: .color(Theme.ink))
                    }
                    wi += 1
                }
            }
            for b in blacks {
                let r = CGRect(x: b.x, y: 0, width: 12, height: 50)
                if b.on {
                    ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.gold))
                } else {
                    ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.blackKey))
                }
            }
        }
        .frame(height: 84)
        .padding(4)
        .background(Theme.pianoBackground, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement()
        .accessibilityLabel(lit.map { "Sounding \(Music.noteName($0))" } ?? "Piano")
    }

    /// The C at or below the lowest sung note, moved up if the top would fall off.
    private func baseNote(_ keys: [Int]) -> Int {
        guard let r = pattern.sungRange() else { return 48 }
        var base = r.lowerBound - ((r.lowerBound % 12) + 12) % 12
        while r.upperBound >= base + 30, base + 12 <= r.lowerBound { base += 12 }
        return base
    }
}

/// A wave band under the exercise title, like the bands painted round a vase.
struct WaveBand: View {
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            p.move(to: CGPoint(x: 0, y: size.height / 2))
            var x: CGFloat = 0
            while x < size.width {
                p.addQuadCurve(to: CGPoint(x: x + 8, y: size.height / 2), control: CGPoint(x: x + 4, y: 0))
                p.addQuadCurve(to: CGPoint(x: x + 16, y: size.height / 2), control: CGPoint(x: x + 12, y: size.height))
                x += 16
            }
            ctx.stroke(p, with: .color(Theme.onGround), lineWidth: 1.2)
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
