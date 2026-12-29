import AVFoundation
import Testing
@testable import Ziren

/// iOS can stop the audio engine while the app is in the background. That
/// drops everything queued on the node and reports it as played.
@Suite(.serialized) @MainActor struct PlayerResumeTests {
    /// The loudest sample the player's node put out since it was last asked.
    nonisolated final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var peak: Float = 0
        func add(_ b: AVAudioPCMBuffer) {
            guard let d = b.floatChannelData?[0] else { return }
            let p = (0..<Int(b.frameLength)).reduce(Float(0)) { max($0, abs(d[$1])) }
            lock.withLock { peak = max(peak, p) }
        }
        func take() -> Float { lock.withLock { defer { peak = 0 }; return peak } }
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(done())
    }

    @Test(arguments: [true, false]) func playsOnAfterTheEngineStops(whilePlaying: Bool) async throws {
        let player = Player.shared, meter = Meter()
        // One key of long notes, and no cue, so there is sound throughout.
        let pattern = Pattern(notes: [Note(offset: 0, beats: 2), Note(offset: 4, beats: 2), Note(offset: 7, beats: 2), Note(offset: 12, beats: 2)],
                              tempoBPM: 60, ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"),
                              countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
        try await player.preview(Exercise(id: "resume-test", updatedAt: .distantPast, name: "Resume", category: "other", tags: [],
                                          instrumentID: "piano", origin: "user", pattern: pattern, cue: Cue(text: "")))
        player.node.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable b, _ in meter.add(b) }
        defer { player.node.removeTap(onBus: 0); player.stop() }
        try await until { player.playhead() > 1.5 }
        #expect(meter.take() > 0.01)

        if !whilePlaying { player.pause() }
        let left = player.playhead()
        player.engine.stop()
        try await Task.sleep(for: .milliseconds(300))
        // The dropped audio didn't end the step, and the player shows it isn't playing.
        #expect(player.isActive)
        #expect(!player.isPlaying)

        _ = meter.take()
        player.resume()
        try await Task.sleep(for: .milliseconds(700))
        #expect(player.isPlaying)
        #expect(meter.take() > 0.01, "resumed without sound")
        #expect(player.playhead() > left - 0.3 && player.playhead() < left + 1.5)
    }

    // Here, not in a suite of their own: they share the one player.

    private func short(_ id: String = "finish-test") -> (Routine, [Player.Item]) {
        let pattern = Pattern(notes: [Note(offset: 0, beats: 0.5)], tempoBPM: 240,
                              ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"),
                              countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
        let e = Exercise(id: "finish-exercise", updatedAt: .distantPast, name: "Short", category: "other", tags: [],
                         instrumentID: "piano", origin: "user", pattern: pattern, cue: Cue(text: ""))
        let step = Step(exerciseID: e.id)
        return (Routine(id: id, name: "Short", steps: [step, step]), [Player.Item(step: step, exercise: e), Player.Item(step: step, exercise: e)])
    }

    @Test func aRoutinePlayedToTheEndIsCompleted() async throws {
        let player = Player.shared, (routine, items) = short()
        defer { player.stop(); player.clearCompleted() }
        try player.play(routine, items)
        #expect(player.completed == nil)
        try await until { !player.isActive }
        #expect(player.completed == Player.Completed(routine: routine, items: items))
        // Starting another puts it away.
        try player.play(routine, items)
        #expect(player.completed == nil)
    }

    @Test func nextPastTheLastStepCompletesAndStopDoesNot() throws {
        let player = Player.shared, (routine, items) = short()
        defer { player.stop(); player.clearCompleted() }
        try player.play(routine, items)
        player.next()
        #expect(player.isActive && player.completed == nil)
        player.stop()
        #expect(player.completed == nil)

        try player.play(routine, items)
        player.next()
        player.next()
        #expect(!player.isActive)
        #expect(player.completed?.routine.id == routine.id)
        player.clearCompleted()
        #expect(player.completed == nil)
    }

    @Test func aPreviewIsNotCompleted() throws {
        let player = Player.shared, (routine, items) = short("preview")
        defer { player.stop(); player.clearCompleted() }
        try player.play(routine, items)
        player.next()
        player.next()
        #expect(!player.isActive && player.completed == nil)
    }
}
