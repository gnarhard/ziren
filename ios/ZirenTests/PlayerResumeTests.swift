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

    /// One key of long notes, and no cue, so there is sound throughout.
    private func long() -> Exercise {
        let pattern = Pattern(notes: [Note(offset: 0, beats: 2), Note(offset: 4, beats: 2), Note(offset: 7, beats: 2), Note(offset: 12, beats: 2)],
                              tempoBPM: 60, ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"),
                              countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
        return Exercise(id: "resume-test", updatedAt: .distantPast, name: "Resume", category: "other", tags: [],
                        instrumentID: "piano", origin: "user", pattern: pattern, cue: Cue(text: ""))
    }

    @Test(arguments: [true, false]) func playsOnAfterTheEngineStops(whilePlaying: Bool) async throws {
        let player = Player.shared, meter = Meter()
        try await player.preview(long())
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

    /// What iOS posts when dictation, a call or another app takes the sound, and when it gives it back.
    private func interruption(_ type: AVAudioSession.InterruptionType, _ options: AVAudioSession.InterruptionOptions = []) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue, AVAudioSessionInterruptionOptionKey: options.rawValue])
    }

    /// Who stopped the sound, and when, around an interruption.
    enum Story: CaseIterable {
        /// Playing when dictation takes the sound: it plays on afterwards.
        case playing
        /// The same, but iOS stops the engine before it says why.
        case engineStopsFirst
        /// The singer had paused it.
        case singerPausedBefore
        /// The singer presses Pause, on the lock screen say, while it is interrupted.
        case singerPausesDuring
        /// The headphones come out while it is interrupted.
        case headphonesOutDuring
        /// A change of output paused it a while ago, and the singer left it so.
        case stoppedLongBefore
        /// iOS says not to resume.
        case toldNotToResume

        var playsOn: Bool { self == .playing || self == .engineStopsFirst }
    }

    @Test(arguments: Story.allCases) func resumesAfterAnInterruptionOnlyIfItWasPlaying(_ story: Story) async throws {
        let player = Player.shared, meter = Meter()
        try await player.preview(long())
        player.node.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable b, _ in meter.add(b) }
        defer { player.node.removeTap(onBus: 0); player.stop() }
        try await until { player.playhead() > 1 }

        switch story {
        case .singerPausedBefore: player.pause()
        case .engineStopsFirst:
            player.engine.stop()
            try await until { !player.isPlaying }
        case .stoppedLongBefore:
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: player.engine)
            try await until { !player.isPlaying }
            try await Task.sleep(for: .seconds(2.2))
        default: break
        }
        interruption(.began)
        try await until { !player.isPlaying }
        let left = player.playhead()
        if story == .singerPausesDuring { player.pause() }
        if story == .headphonesOutDuring {
            NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                                            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        }
        try await Task.sleep(for: .milliseconds(200))
        _ = meter.take()
        interruption(.ended, story == .toldNotToResume ? [] : .shouldResume)
        try await Task.sleep(for: .milliseconds(700))

        #expect(player.isActive)
        #expect(player.isPlaying == story.playsOn)
        if !story.playsOn {
            #expect(meter.take() < 0.001, "made a sound with nobody pressing Play")
            #expect(player.playhead() == left)
            player.resume()
            try await Task.sleep(for: .milliseconds(700))
            #expect(player.isPlaying)
        }
        #expect(meter.take() > 0.01, "no sound")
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
