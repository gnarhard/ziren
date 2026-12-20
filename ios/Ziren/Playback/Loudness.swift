import Foundation

/// Brings every sound the player makes (spoken and recorded cues, media,
/// patterns, single tones) to one loudness, so a voice, a piano and a
/// recording all sit at the level of mastered music.
///
/// Loudness is measured the way ITU-R BS.1770-4 says (K-weighted, gated,
/// in LUFS). The player's mixer spreads a mono buffer over both speakers at
/// -3 dB each, so the mono measure here is what the singer hears.
nonisolated enum Loudness {
    /// What streaming services play mastered music at.
    static let target = -14.0
    /// No sample louder than this after the gain, so loud attacks don't clip.
    static let ceiling: Float = 0.95
    /// A near-silent recording isn't raised by more than this, so its hiss stays quiet.
    static let maxGainDB = 30.0

    /// The integrated loudness of mono samples, in LUFS, or nil for silence.
    static func lufs(_ s: [Float], rate: Double = Synth.sampleRate) -> Double? {
        guard !s.isEmpty else { return nil }
        let w = kWeighted(s, rate: rate)
        let block = Int(0.4 * rate), hop = Int(0.1 * rate)
        // Mean square of each 400 ms block, 75% overlap. A sound shorter
        // than one block is measured whole.
        var squares: [Double] = []
        if w.count < block {
            squares.append(meanSquare(w, 0, w.count))
        } else {
            var a = 0
            while a + block <= w.count {
                squares.append(meanSquare(w, a, a + block))
                a += hop
            }
        }
        let loud = { (z: Double) in -0.691 + 10 * log10(z) }
        let absolute = squares.filter { $0 > 0 && loud($0) > -70 }
        guard !absolute.isEmpty else { return nil }
        let relative = loud(absolute.reduce(0, +) / Double(absolute.count)) - 10
        let gated = absolute.filter { loud($0) > relative }
        guard !gated.isEmpty else { return nil }
        return loud(gated.reduce(0, +) / Double(gated.count))
    }

    /// The samples at `target` LUFS, with peaks held under `ceiling`.
    /// Silence comes back as it went in.
    static func normalized(_ s: [Float], to target: Double = target, rate: Double = Synth.sampleRate) -> [Float] {
        guard let l = lufs(s, rate: rate) else { return s }
        let gain = Float(pow(10, min(maxGainDB, target - l) / 20))
        return limited(s.map { $0 * gain }, rate: rate)
    }

    /// A look-ahead peak limiter: the gain comes down over 5 ms before a
    /// sample that would pass `ceiling` and goes back up over about 100 ms,
    /// so loud attacks are turned down rather than clipped.
    static func limited(_ s: [Float], ceiling: Float = ceiling, rate: Double = Synth.sampleRate) -> [Float] {
        let n = s.count
        guard n > 0, s.contains(where: { abs($0) > ceiling }) else { return s }
        let look = max(1, Int(0.005 * rate))
        // The gain each sample needs on its own.
        let need = s.map { abs($0) > ceiling ? ceiling / abs($0) : 1 }
        // The least gain needed from here to `look` samples ahead (a running minimum).
        var ahead = [Float](repeating: 1, count: n)
        var dq: [Int] = []
        dq.reserveCapacity(look + 2)
        var head = 0
        var j = 0
        for i in 0..<n {
            while j < n && j <= i + look {
                while dq.count > head && need[dq[dq.count - 1]] >= need[j] { dq.removeLast() }
                dq.append(j)
                j += 1
            }
            while dq[head] < i { head += 1 }
            ahead[i] = need[dq[head]]
            if head > 4096 { dq.removeFirst(head); head = 0 }
        }
        // Back up slowly after a peak.
        let rise = Float(1 - exp(-1 / (0.1 * rate)))
        var g: Float = 1
        for i in 0..<n {
            g = min(ahead[i], g + (1 - g) * rise)
            ahead[i] = g
        }
        // Smooth the drop over the look-ahead. Each average covers only
        // gains at or under what the peak inside it needs.
        var out = [Float](repeating: 0, count: n)
        var sum: Float = 0
        for i in 0..<n {
            sum += ahead[i]
            if i >= look { sum -= ahead[i - look] }
            let smooth = sum / Float(min(i + 1, look))
            out[i] = max(-ceiling, min(ceiling, s[i] * smooth))
        }
        return out
    }

    private static func meanSquare(_ w: [Double], _ a: Int, _ b: Int) -> Double {
        guard b > a else { return 0 }
        var sum = 0.0
        for i in a..<b { sum += w[i] * w[i] }
        return sum / Double(b - a)
    }

    /// BS.1770's two filters: a high shelf for the head, then a high-pass.
    /// Coefficients for any rate, as libebur128 works them out.
    static func kWeighted(_ s: [Float], rate: Double) -> [Double] {
        var f0 = 1681.974450955533, q = 0.7071752369554196
        let g = 3.999843853973347
        var k = tan(Double.pi * f0 / rate)
        let vh = pow(10, g / 20), vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let shelf = Biquad(b0: (vh + vb * k / q + k * k) / a0, b1: 2 * (k * k - vh) / a0, b2: (vh - vb * k / q + k * k) / a0,
                           a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / rate)
        a0 = 1 + k / q + k * k
        let highPass = Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        return highPass.run(shelf.run(s.map(Double.init)))
    }

    private struct Biquad {
        var b0, b1, b2, a1, a2: Double

        func run(_ x: [Double]) -> [Double] {
            var y = [Double](repeating: 0, count: x.count)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in x.indices {
                let v = b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x[i]
                y2 = y1; y1 = v
                y[i] = v
            }
            return y
        }
    }
}
