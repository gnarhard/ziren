import Foundation

/// One step rendered: its samples and where its parts fall.
nonisolated struct Rendered: Sendable {
    var samples: [Float]
    var timing: StepTiming
}

/// Where the parts of a rendered step fall, in seconds from its start.
nonisolated struct StepTiming: Equatable, Sendable {
    var cueSeconds: Double
    /// The instructions read aloud, after the cue; 0 when they aren't.
    var readAloudSeconds: Double = 0
    /// When the media starts in each pass; empty when the step plays none.
    var mediaStarts: [Double] = []
    var mediaSeconds: Double = 0
    /// When each pass of the pattern starts; empty when there is no pattern.
    var passStarts: [Double]
    /// How long one pass's notes last, leaving out the instrument's tail.
    var passSeconds: Double
    var seconds: Double
    var expansion: Expansion?
    /// A text-only step: the player waits on it once its sound ends.
    var holds = false

    /// Seconds into the media at a time in the step, or nil outside it.
    func mediaTime(at t: Double) -> Double? {
        guard let s = mediaStarts.last(where: { $0 <= t }), t < s + mediaSeconds else { return nil }
        return t - s
    }

    /// When each key of each pass starts, in order.
    var keyTimes: [Double] {
        guard let x = expansion else { return [] }
        return passStarts.flatMap { p in x.keyStarts.map { p + x.seconds(beats: $0) } }
    }

    /// Where the step is at a time: in the cue, in a pass, or after it.
    func position(at t: Double) -> StepPosition? {
        guard let x = expansion, !x.keys.isEmpty else { return nil }
        guard let first = passStarts.first, t >= first else {
            return StepPosition(pass: nil, keyIndex: 0, keyCount: x.keys.count, beat: 0, beatInKey: 0, midi: nil)
        }
        let p = passStarts.lastIndex(where: { $0 <= t }) ?? 0
        let beats = x.totalBeats
        let b = min(beats, (t - passStarts[p]) * x.tempoBPM / 60)
        let starts = x.keyStarts
        let k = max(0, (starts.lastIndex(where: { $0 <= b }) ?? 0))
        let inPass = b < beats
        let midi = inPass ? x.events.last(where: { $0.kind == .note && $0.start <= b && b < $0.start + $0.beats && $0.velocity >= 96 })?.midi : nil
        return StepPosition(pass: inPass ? p : nil, keyIndex: k, keyCount: x.keys.count, beat: b,
                            beatInKey: b - starts[k], midi: midi)
    }
}

/// Where a step is while it plays.
nonisolated struct StepPosition: Equatable, Sendable {
    /// Which pass is playing, from 0; nil in the cue, between passes or after.
    var pass: Int?
    var keyIndex: Int
    var keyCount: Int
    /// Beats into the pass.
    var beat: Double
    /// Beats into the key's own figure.
    var beatInKey: Double
    /// The sung note sounding now, if any.
    var midi: Int?
}
