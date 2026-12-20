import Foundation
import Testing
@testable import Ziren

@Suite @MainActor struct PlayerTimingTests {
    // 120 bpm, so a beat is 0.5 s. Each key: C, E, G of a half beat each, then
    // a beat's rest. Keys 48, 49, 50.
    private let pattern = Pattern(notes: [Note(offset: 0, beats: 0.5), Note(offset: 4, beats: 0.5), Note(offset: 7, beats: 0.5)],
                                  tempoBPM: 120, ladder: Ladder(start: 48, end: 50, step: 1, direction: "up"),
                                  countIn: nil, prelude: nil, preludeBeats: nil, restBeats: 1, gate: 1)

    @Test func keyStarts() throws {
        let x = try pattern.expand()
        #expect(x.keyStarts == [0, 2.5, 5])
    }

    @Test func layoutWithAFakeCue() throws {
        let x = try pattern.expand()
        let rate = Synth.sampleRate
        let cue = [Float](repeating: 0.1, count: Int(rate * 1.5))
        let pass = [Float](repeating: 0.2, count: Int(rate * 4))
        var step = Step(exerciseID: "e", repeatCount: 2, restSeconds: 3)
        step.tempoBPM = nil
        let r = Player.layout(cue: cue, readAloud: [], media: nil, pass: pass, step: step, expansion: x, holds: false)
        #expect(abs(r.timing.cueSeconds - 1.5) < 1e-6)
        #expect(r.timing.passStarts.count == 2)
        #expect(abs(r.timing.passStarts[0] - 1.9) < 1e-4)
        #expect(abs(r.timing.passStarts[1] - (1.9 + 4 + 0.6)) < 1e-4)
        // The step's 3 s rest isn't played.
        #expect(abs(r.timing.seconds - (1.5 + 0.4 + 4 + 0.6 + 4 + 0.6)) < 1e-4)
        #expect(r.samples.count == Int((r.timing.seconds * rate).rounded()))
    }

    private func secs(_ s: Double) -> [Float] { [Float](repeating: 0.1, count: Int((s * Synth.sampleRate).rounded())) }

    @Test func layoutOrder() throws {
        let x = try pattern.expand()
        var step = Step(exerciseID: "e", repeatCount: 2, restSeconds: 5)
        step.tempoBPM = nil
        let r = Player.layout(cue: secs(1), readAloud: secs(2), media: secs(3), pass: secs(4), step: step, expansion: x, holds: false)
        let t = r.timing
        #expect(abs(t.readAloudSeconds - 2) < 1e-4)
        #expect(t.mediaStarts.count == 2 && t.passStarts.count == 2)
        #expect(abs(t.mediaStarts[0] - 3.8) < 1e-4 && abs(t.mediaStarts[1] - 12.0) < 1e-4)
        #expect(abs(t.passStarts[0] - 7.4) < 1e-4 && abs(t.passStarts[1] - 15.6) < 1e-4)
        #expect(abs(t.mediaSeconds - 3) < 1e-4)
        #expect(abs(t.seconds - 20.2) < 1e-4)
        #expect(!t.holds)
    }

    @Test func textOnlyLayout() {
        let r = Player.layout(cue: secs(1), readAloud: secs(2), media: nil, pass: [], step: Step(exerciseID: "e"), expansion: nil, holds: true)
        #expect(r.timing.holds)
        #expect(r.timing.passStarts.isEmpty && r.timing.mediaStarts.isEmpty)
        #expect(abs(r.timing.seconds - 4.0) < 1e-4)
    }

    @Test func missingMediaIsSkipped() throws {
        let x = try pattern.expand()
        let step = Step(exerciseID: "e", repeatCount: 1, restSeconds: 0)
        let a = Player.layout(cue: secs(1), readAloud: [], media: nil, pass: secs(4), step: step, expansion: x, holds: false)
        #expect(a.timing.mediaStarts.isEmpty)
        #expect(abs(a.timing.passStarts[0] - 1.4) < 1e-4)
        #expect(abs(a.timing.seconds - (1 + 0.4 + 4 + 0.6)) < 1e-4)
    }

    /// The player keeps two steps rendered past the playing one, soonest first,
    /// so a slow render never leaves a gap between exercises.
    @Test func rendersTwoStepsAhead() {
        #expect(Player.nextToRender(index: 0, count: 5, ready: []) == 0)
        #expect(Player.nextToRender(index: 0, count: 5, ready: [0, 1]) == 2)
        #expect(Player.nextToRender(index: 0, count: 5, ready: [0, 1, 2]) == nil)
        #expect(Player.nextToRender(index: 3, count: 5, ready: [3]) == 4)
        #expect(Player.nextToRender(index: 4, count: 5, ready: [4]) == nil)
        #expect(Player.nextToRender(index: 1, count: 5, ready: [2, 3]) == 1)
    }

    @Test func holdOnLastStepWaitsForNext() {
        #expect(Player.afterFinish(index: 2, count: 3, holds: true) == .hold)
        #expect(Player.afterFinish(index: 2, count: 3, holds: false) == .stop)
        #expect(Player.afterFinish(index: 0, count: 3, holds: true) == .hold)
        #expect(Player.afterFinish(index: 0, count: 3, holds: false) == .continue)
    }

    @Test func positionAtTimes() throws {
        let x = try pattern.expand()
        let rate = Synth.sampleRate
        let r = Player.layout(cue: [Float](repeating: 0, count: Int(rate)), readAloud: [], media: nil, pass: [Float](repeating: 0, count: Int(rate * 4)),
                              step: Step(exerciseID: "e", repeatCount: 1, restSeconds: 0), expansion: x, holds: false)
        let t0 = r.timing.passStarts[0]
        // In the cue: no pass yet.
        let cue = try #require(r.timing.position(at: 0.5))
        #expect(cue.pass == nil && cue.keyIndex == 0 && cue.midi == nil)
        // Second key (49), second note: E above it, 53.
        let p = try #require(r.timing.position(at: t0 + (2.5 + 0.6) * 0.5))
        #expect(p.pass == 0)
        #expect(p.keyIndex == 1)
        #expect(abs(p.beatInKey - 0.6) < 1e-6)
        #expect(p.midi == 53)
        // In the rest after the first key: nothing sounds, still key 0.
        let rest = try #require(r.timing.position(at: t0 + 2 * 0.5))
        #expect(rest.keyIndex == 0 && rest.midi == nil)
        // Last key, last note.
        let last = try #require(r.timing.position(at: t0 + 6.2 * 0.5))
        #expect(last.keyIndex == 2 && last.midi == 57)
    }

    @Test func keyTimesCoverEveryPass() throws {
        let x = try pattern.expand()
        let rate = Synth.sampleRate
        let r = Player.layout(cue: [Float](repeating: 0, count: Int(rate)), readAloud: [], media: nil, pass: [Float](repeating: 0, count: Int(rate * 4)),
                              step: Step(exerciseID: "e", repeatCount: 2, restSeconds: 0), expansion: x, holds: false)
        let p = r.timing.passStarts
        // Keys start 0, 2.5 and 5 beats in: 0, 1.25 and 2.5 s at 120 bpm.
        let want = [p[0], p[0] + 1.25, p[0] + 2.5, p[1], p[1] + 1.25, p[1] + 2.5]
        #expect(r.timing.keyTimes.count == want.count)
        for (a, b) in zip(r.timing.keyTimes, want) { #expect(abs(a - b) < 1e-6) }
    }

    @Test func tailStartsAtTheFrameAndFadesIn() throws {
        let buf = try #require(Player.buffer([Float](repeating: 0.5, count: 1000)))
        let t = try #require(Player.tail(of: buf, from: 400))
        #expect(t.frameLength == 600)
        let d = try #require(t.floatChannelData?[0])
        #expect(d[0] == 0)
        #expect(d[599] == 0.5)
    }

    /// A 1 kHz sine at full scale reads -3.01 LUFS: BS.1770's own check.
    @Test func loudnessMatchesTheStandard() throws {
        let rate = Synth.sampleRate
        let sine = (0..<Int(3 * rate)).map { Float(sin(2 * .pi * 1000 * Double($0) / rate)) }
        let l = try #require(Loudness.lufs(sine))
        #expect(abs(l - -3.01) < 0.05)
        let quieter = try #require(Loudness.lufs(sine.map { $0 * 0.1 }))
        #expect(abs(quieter - -23.01) < 0.05)
        #expect(Loudness.lufs([Float](repeating: 0, count: 44_100)) == nil)
    }

    @Test func soundsAreBroughtToMinus14() throws {
        let rate = Synth.sampleRate
        // A quiet voice-like tone and a loud one both land on the target.
        for amp: Float in [0.02, 0.9] {
            let s = (0..<Int(2 * rate)).map { Float(sin(2 * .pi * 220 * Double($0) / rate)) * amp }
            let out = Loudness.normalized(s)
            let l = try #require(Loudness.lufs(out))
            #expect(abs(l - Loudness.target) < 0.5)
            #expect(out.allSatisfy { abs($0) <= Loudness.ceiling })
        }
        // A piano pass is peaky: its attacks are held under the ceiling.
        let x = try #require(try? Player.previewPhrase().expand())
        let pass = Synth.render(x, instrument: "piano")
        let out = Loudness.normalized(pass)
        let l = try #require(Loudness.lufs(out))
        #expect(abs(l - Loudness.target) < 1)
        #expect(out.allSatisfy { abs($0) <= Loudness.ceiling })
        #expect(Loudness.normalized([Float](repeating: 0, count: 100)) == [Float](repeating: 0, count: 100))
    }

    /// The limiter turns a lone peak down without touching what's far from it.
    @Test func limiterHoldsPeaks() {
        var s = [Float](repeating: 0.5, count: 44_100)
        s[20_000] = 2
        let out = Loudness.limited(s)
        #expect(out.allSatisfy { abs($0) <= Loudness.ceiling })
        #expect(abs(out[20_000]) > 0.9)
        #expect(out[0] == 0.5)
        #expect(abs(out[44_000] - 0.5) < 0.01)
    }

    @Test func speechIsResampledWhole() {
        let n = 22_050
        let s = (0..<n).map { Float(sin(Double($0) * 2 * .pi * 220 / 22_050)) * 0.5 }
        let out = Cues.resample(s, from: 22_050)
        // One second in, about one second out.
        #expect(abs(out.count - Int(Synth.sampleRate)) < 200)
        #expect(out.map(abs).max()! < 0.6)
    }
}
