import Foundation

// Pattern expansion and duration estimates, exactly as contract/README.md
// says. ZirenTests checks this against contract/fixtures/expansion.

nonisolated struct NoteEvent: Equatable, Sendable {
    enum Kind: String, Sendable { case note, click }
    var kind: Kind
    var midi: Int
    /// In beats.
    var start: Double
    var beats: Double
    var velocity: Int
    /// Played before a key to give its pitch, not sung. Not on the wire.
    var prelude = false
}

nonisolated struct Expansion: Equatable, Sendable {
    var keys: [Int]
    /// The beat each key starts at, with its prelude.
    var keyStarts: [Double] = []
    var events: [NoteEvent]
    var totalBeats: Double
    var seconds: Double
    var tempoBPM: Double

    func seconds(beats: Double) -> Double { beats * 60 / tempoBPM }
}

nonisolated enum ExpansionError: Error, Equatable, LocalizedError {
    case noKeys, badStep, badDirection(String), badTempo

    var code: String {
        switch self {
        case .noKeys: "no_keys"
        case .badStep: "bad_step"
        case .badDirection: "bad_direction"
        case .badTempo: "bad_tempo"
        }
    }

    var errorDescription: String? {
        switch self {
        case .noKeys: "The ladder has no keys: check its start, end, and direction."
        case .badStep: "The ladder step must be at least 1 semitone."
        case .badDirection(let d): "Ladder direction \(d) is not up, down or up and down."
        case .badTempo: "The tempo must be above 0."
        }
    }
}

nonisolated enum Music {
    static let preludeChords: [String: [Int]] = ["root": [0], "fifth": [0, 7], "triad": [0, 4, 7]]
    static let clickMIDI = 76
    static let defaultGate = 0.95

    static func round6(_ x: Double) -> Double { (x * 1e6).rounded() / 1e6 }

    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// 60 is C4, middle C.
    static func noteName(_ midi: Int) -> String {
        "\(names[((midi % 12) + 12) % 12])\(midi / 12 - 1)"
    }

    private static let steps = ["1", "♭2", "2", "♭3", "3", "4", "♭5", "5", "♭6", "6", "♭7", "7"]

    /// How singers count a pattern: 1 is the note each key starts on, 8 the
    /// octave above it, 9 on past that. Below 1 the count repeats with an
    /// arrow per octave: 5↓ is the 5 under it.
    static func step(_ offset: Int) -> String {
        let octave = Int((Double(offset) / 12).rounded(.down))
        let name = steps[offset - octave * 12]
        if octave < 0 { return name + String(repeating: "↓", count: -octave) }
        let flat = name.hasPrefix("♭")
        return (flat ? "♭" : "") + "\((Int(name.drop { $0 == "♭" }) ?? 1) + 7 * octave)"
    }

    /// A step for VoiceOver: "flat 3", "5, 1 octave below".
    static func spokenStep(_ offset: Int) -> String {
        let s = step(offset), below = s.count { $0 == "↓" }
        let name = s.replacingOccurrences(of: "♭", with: "flat ").replacingOccurrences(of: "↓", with: "")
        return below == 0 ? name : "\(name), \(below == 1 ? "1 octave" : "\(below) octaves") below"
    }

    /// The nearest note to a frequency, and how far off it is in cents.
    static func midi(frequency hz: Double) -> (note: Int, cents: Double) {
        let exact = 69 + 12 * log2(hz / 440)
        let note = Int(exact.rounded())
        return (note, (exact - Double(note)) * 100)
    }
}

nonisolated extension Ladder {
    func keys() throws(ExpansionError) -> [Int] {
        guard step >= 1 else { throw .badStep }
        var up: [Int] = []
        switch direction {
        case "up", "up_down":
            var k = start
            while k <= end { up.append(k); k += step }
        case "down":
            var k = start
            while k >= end { up.append(k); k -= step }
        default:
            throw .badDirection(direction)
        }
        guard !up.isEmpty else { throw .noKeys }
        if direction == "up_down" {
            up += up.dropLast().reversed()
        }
        return up
    }
}

nonisolated extension Pattern {
    var gateOrDefault: Double { (gate ?? 0) > 0 ? gate! : Music.defaultGate }

    func withOverrides(_ s: Step) -> Pattern {
        var p = self
        if let t = s.tempoBPM { p.tempoBPM = t }
        if let a = s.ladderStart { p.ladder.start = a }
        if let b = s.ladderEnd { p.ladder.end = b }
        return p
    }

    func expand() throws(ExpansionError) -> Expansion {
        let keys = try ladder.keys()
        guard tempoBPM > 0 else { throw .badTempo }
        let gate = gateOrDefault
        let countIn = countIn ?? 0
        let preludeBeats = preludeBeats ?? 0
        let restBeats = restBeats ?? 0
        let chord = Music.preludeChords[prelude ?? "none"]
        var ev: [NoteEvent] = []
        for i in 0..<max(0, countIn) {
            ev.append(NoteEvent(kind: .click, midi: Music.clickMIDI, start: Double(i), beats: 0.5, velocity: 80))
        }
        var t = Double(max(0, countIn))
        var keyStarts: [Double] = []
        for (ki, k) in keys.enumerated() {
            keyStarts.append(Music.round6(t))
            if let chord {
                for iv in chord {
                    ev.append(NoteEvent(kind: .note, midi: k + iv, start: t, beats: preludeBeats * gate, velocity: 96, prelude: true))
                }
                t += preludeBeats
            }
            for n in notes {
                if let o = n.offset {
                    ev.append(NoteEvent(kind: .note, midi: k + o, start: t, beats: n.beats * gate, velocity: 96))
                }
                t += n.beats
            }
            if ki < keys.count - 1 { t += restBeats }
        }
        for i in ev.indices {
            ev[i].start = Music.round6(ev[i].start)
            ev[i].beats = Music.round6(ev[i].beats)
        }
        // Stable sort by start, then pitch.
        let sorted = ev.enumerated().sorted { a, b in
            if a.element.start != b.element.start { return a.element.start < b.element.start }
            if a.element.midi != b.element.midi { return a.element.midi < b.element.midi }
            return a.offset < b.offset
        }.map(\.element)
        return Expansion(keys: keys, keyStarts: keyStarts, events: sorted, totalBeats: Music.round6(t),
                         seconds: Music.round6(t * 60 / tempoBPM), tempoBPM: tempoBPM)
    }

    /// The lowest and highest sung notes, leaving out preludes and clicks.
    func sungRange() -> ClosedRange<Int>? {
        guard let x = try? expand() else { return nil }
        let sung = x.events.filter { $0.kind == .note && !$0.prelude }.map(\.midi)
        guard let lo = sung.min(), let hi = sung.max() else { return nil }
        return lo...hi
    }

    /// Why this pattern leaves the singer's range, or nil if it doesn't.
    func rangeProblem(low: Int, high: Int) -> String? {
        guard let r = sungRange() else { return nil }
        if r.lowerBound < low {
            return "It goes down to \(Music.noteName(r.lowerBound)), below your low note \(Music.noteName(low))."
        }
        if r.upperBound > high {
            return "It goes up to \(Music.noteName(r.upperBound)), above your high note \(Music.noteName(high))."
        }
        return nil
    }
}

extension Pattern {
    /// One held note on one key, a third above the singer's low note.
    static func blank(low: Int) -> Pattern {
        let key = low + 3
        return Pattern(notes: [Note(offset: 0, beats: 2)], tempoBPM: 90,
                       ladder: Ladder(start: key, end: key, step: 1, direction: "up"),
                       countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
    }
}

nonisolated enum Estimate {
    static func cueSeconds(_ c: Cue) -> Double {
        if c.audioSHA256 != nil, let ms = c.audioMS { return Double(ms) / 1000 }
        let words = c.text.split(whereSeparator: \.isWhitespace).count
        return 0.6 + 0.35 * Double(words)
    }

    /// The instructions read aloud: 0 unless read_aloud is on.
    static func readAloudSeconds(_ i: Instructions?) -> Double {
        guard let i, i.readAloud else { return 0 }
        return 0.6 + 0.35 * Double(i.text.split(whereSeparator: \.isWhitespace).count)
    }

    /// Cue, read-aloud, media and pattern times repeats; a step's rest isn't played. Nil only
    /// when the pattern can't expand.
    static func stepSeconds(_ s: Step, _ e: Exercise) -> Double? {
        var body = e.media?.seconds ?? 0
        if let p = e.pattern {
            guard let x = try? p.withOverrides(s).expand() else { return nil }
            body += x.seconds
        }
        return Music.round6(cueSeconds(e.cue) + readAloudSeconds(e.instructions) + body * Double(s.repeats))
    }

    static func routineSeconds(_ r: Routine, exercises: [String: Exercise]) -> Double {
        var total = 0.0
        for s in r.steps {
            guard let e = exercises[s.exerciseID], e.deletedAt == nil, let sec = stepSeconds(s, e) else { continue }
            total += sec
        }
        return Music.round6(total)
    }

    /// "4 min", "45 sec".
    static func label(_ seconds: Double) -> String {
        if seconds < 60 { return "\(Int(seconds.rounded())) sec" }
        return "\(Int((seconds / 60).rounded())) min"
    }
}
