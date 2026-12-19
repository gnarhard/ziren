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
        let r = Player.layout(cue: cue, pass: pass, step: step, expansion: x)
        #expect(abs(r.timing.cueSeconds - 1.5) < 1e-6)
        #expect(r.timing.passStarts.count == 2)
        #expect(abs(r.timing.passStarts[0] - 1.9) < 1e-4)
        #expect(abs(r.timing.passStarts[1] - (1.9 + 4 + 0.6)) < 1e-4)
        #expect(abs(r.timing.seconds - (1.5 + 0.4 + 4 + 0.6 + 4 + 3 + 0.6)) < 1e-4)
        #expect(r.samples.count == Int((r.timing.seconds * rate).rounded()))
    }

    @Test func positionAtTimes() throws {
        let x = try pattern.expand()
        let rate = Synth.sampleRate
        let r = Player.layout(cue: [Float](repeating: 0, count: Int(rate)), pass: [Float](repeating: 0, count: Int(rate * 4)),
                              step: Step(exerciseID: "e", repeatCount: 1, restSeconds: 0), expansion: x)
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
}
