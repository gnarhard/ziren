import AVFoundation
import MediaPlayer
import Observation

/// Plays a routine hands-free: for each step, the spoken cue, then the
/// exercise as many times as the step says, then its rest. Each step is
/// rendered to one buffer just before it is needed, and the next one is
/// queued behind it, so steps run back to back with no gap and keep playing
/// with the screen off.
@Observable
final class Player {
    static let shared = Player()

    nonisolated struct Item: Equatable, Sendable {
        var step: Step
        var exercise: Exercise
    }

    private(set) var routine: Routine?
    private(set) var items: [Item] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isPreparing = false
    private(set) var elapsed = 0.0
    private(set) var stepSeconds = 0.0
    /// Where the parts of the playing step fall, once it has been rendered.
    private(set) var timing: StepTiming?
    var errorMessage: String?

    var current: Item? { items.indices.contains(index) ? items[index] : nil }
    var isActive: Bool { routine != nil }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private var wired = false
    /// Bumped on every jump, so callbacks from buffers that were cut off do nothing.
    @ObservationIgnored private var generation = 0
    /// Steps scheduled on the node since it last started: (item index, first frame, frame count).
    @ObservationIgnored private var queue: [(index: Int, start: AVAudioFramePosition, frames: AVAudioFramePosition, timing: StepTiming)] = []
    @ObservationIgnored private var nextToSchedule = 0
    @ObservationIgnored private var scheduling = false
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var store: LibraryStore { LibraryStore.shared }

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began { self.pause() }
                if type == .ended, options.contains(.shouldResume) { self.resume() }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // Headphones out or the car turned off: stop singing into the void.
                if reason == .oldDeviceUnavailable { self?.pause() }
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
        }
        setUpRemoteCommands()
    }

    // MARK: Control

    func start(_ r: Routine) async throws {
        let items = r.steps.compactMap { s in store.exercise(s.exerciseID).map { Item(step: s, exercise: $0) } }
        guard !items.isEmpty else {
            errorMessage = "\(r.name) has no exercises to play."
            return
        }
        try activateSession()
        routine = r
        self.items = items
        errorMessage = nil
        try jump(to: 0)
    }

    /// Plays one pass of an exercise, from its editor.
    func preview(_ e: Exercise) async throws {
        try activateSession()
        let step = Step(exerciseID: e.id)
        routine = Routine(id: "preview", name: e.name, steps: [step])
        items = [Item(step: step, exercise: e)]
        errorMessage = nil
        try jump(to: 0)
    }

    /// Plays a short phrase in a sound, from the sound pickers.
    func previewSound(_ instrumentID: String) async throws {
        try activateSession()
        let e = Exercise(id: "sound-preview", updatedAt: .distantPast, name: "Sound preview", category: "other", tags: [],
                         instrumentID: instrumentID, origin: "user", pattern: Self.previewPhrase(), cue: Cue(text: ""))
        let step = Step(exerciseID: e.id)
        routine = Routine(id: "preview", name: e.name, steps: [step])
        items = [Item(step: step, exercise: e)]
        errorMessage = nil
        try jump(to: 0)
    }

    /// Root, third, fifth, octave: enough to hear what a sound is like.
    nonisolated static func previewPhrase() -> Pattern {
        Pattern(notes: [Note(offset: 0, beats: 0.5), Note(offset: 4, beats: 0.5), Note(offset: 7, beats: 0.5), Note(offset: 12, beats: 1.5)],
                tempoBPM: 120, ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"),
                countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
    }

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func pause() {
        guard isActive, isPlaying else { return }
        node.pause()
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    func resume() {
        guard isActive, !isPlaying else { return }
        do {
            try activateSession()
            if !engine.isRunning { try engine.start() }
            node.play()
            isPlaying = true
            startTicker()
            updateNowPlaying()
        } catch {
            errorMessage = "Couldn't resume: \(error.localizedDescription)"
        }
    }

    func next() {
        guard isActive else { return }
        if index + 1 < items.count { try? jump(to: index + 1) } else { stop() }
    }

    func previous() {
        guard isActive else { return }
        try? jump(to: elapsed > 3 || index == 0 ? index : index - 1)
    }

    func stop() {
        generation += 1
        node.stop()
        engine.stop()
        stopTicker()
        routine = nil
        items = []
        index = 0
        elapsed = 0
        isPlaying = false
        isPreparing = false
        queue = []
        timing = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Engine

    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        // Not mixable: a warm-up takes over the car stereo, and gets Now Playing.
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try session.setActive(true)
        if !wired {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: Cues.format)
            wired = true
        }
        if !engine.isRunning { try engine.start() }
    }

    private func jump(to i: Int) throws {
        generation += 1
        node.stop()
        queue = []
        index = i
        elapsed = 0
        timing = nil
        stepSeconds = items.indices.contains(i) ? (Estimate.stepSeconds(items[i].step, items[i].exercise) ?? 0) : 0
        nextToSchedule = i
        scheduling = false
        if !engine.isRunning { try engine.start() }
        node.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
        scheduleAhead()
    }

    /// Keep the playing step and one more queued.
    private func scheduleAhead() {
        guard !scheduling, nextToSchedule < items.count, nextToSchedule <= index + 1 else { return }
        scheduling = true
        let gen = generation
        let i = nextToSchedule
        let item = items[i]
        let settings = store.settings
        if queue.isEmpty { isPreparing = true }
        Task {
            let rendered = await Self.render(item, settings: settings)
            guard gen == self.generation else { return }
            self.scheduling = false
            self.isPreparing = false
            guard let buf = Self.buffer(rendered.samples) else { return }
            let start = (self.queue.last.map { $0.start + $0.frames }) ?? 0
            self.queue.append((i, start, AVAudioFramePosition(buf.frameLength), rendered.timing))
            if i == self.index { self.timing = rendered.timing }
            self.nextToSchedule = i + 1
            // Called on an audio thread, so it must not inherit the main actor.
            self.node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { @Sendable _ in
                Task { @MainActor in Player.shared.finished(i, gen) }
            }
            self.scheduleAhead()
        }
    }

    private func finished(_ i: Int, _ gen: Int) {
        guard gen == generation else { return }
        if i >= items.count - 1 {
            stop()
            return
        }
        scheduleAhead()
    }

    /// One step: cue, a breath, the exercise repeat_count times, then the rest.
    nonisolated static func render(_ item: Item, settings: Settings) async -> Rendered {
        let silent = item.exercise.cue.text.trimmingCharacters(in: .whitespaces).isEmpty && item.exercise.cue.audioSHA256 == nil
        let cue = silent ? [] : await Cues.samples(for: item.exercise.cue, settings: settings)
        let pattern = item.exercise.pattern.withOverrides(item.step)
        let instrument = item.exercise.instrumentID
        let pass: [Float] = await Task.detached(priority: .userInitiated) {
            guard let x = try? pattern.expand() else { return [] }
            return Synth.render(x, instrument: instrument)
        }.value
        return layout(cue: cue, pass: pass, step: item.step, expansion: try? pattern.expand())
    }

    /// Lays a step out: cue, 0.4 s of silence, then each pass with 0.6 s
    /// between them, then the step's rest and 0.6 s more. Returns the samples
    /// and where each part starts.
    nonisolated static func layout(cue: [Float], pass: [Float], step: Step, expansion: Expansion?) -> Rendered {
        let rate = Synth.sampleRate
        var out = cue
        out += Synth.silence(0.4)
        var starts: [Double] = []
        for r in 0..<step.repeats {
            if r > 0 { out += Synth.silence(0.6) }
            starts.append(Double(out.count) / rate)
            out += pass
        }
        out += Synth.silence(step.restSeconds ?? 0)
        out += Synth.silence(0.6)
        let timing = StepTiming(cueSeconds: Double(cue.count) / rate, passStarts: starts,
                                passSeconds: expansion?.seconds ?? 0, seconds: Double(out.count) / rate,
                                expansion: expansion)
        return Rendered(samples: out, timing: timing)
    }

    nonisolated static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let buf = AVAudioPCMBuffer(pcmFormat: Cues.format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buf.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        return buf
    }

    // MARK: Progress

    /// Seconds into the playing step, read from the audio clock, so it is
    /// smooth enough to draw from. Falls back to the last tick when paused.
    func playhead() -> Double {
        guard isPlaying, let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t),
              let playing = queue.last(where: { p.sampleTime >= $0.start }), playing.index == index
        else { return elapsed }
        return max(0, Double(p.sampleTime - playing.start) / Synth.sampleRate)
    }

    /// Where the playing step is at a time into it: which key, which beat,
    /// and which note sounds.
    func position(at seconds: Double) -> StepPosition? { timing?.position(at: seconds) }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t) else { return }
        let frame = p.sampleTime
        guard let playing = queue.last(where: { frame >= $0.start }) else { return }
        if playing.index != index {
            index = playing.index
            timing = playing.timing
            stepSeconds = Double(playing.frames) / Synth.sampleRate
            updateNowPlaying()
            scheduleAhead()
        } else if stepSeconds == 0 || abs(stepSeconds - Double(playing.frames) / Synth.sampleRate) > 0.01 {
            stepSeconds = Double(playing.frames) / Synth.sampleRate
            updateNowPlaying()
        }
        elapsed = min(stepSeconds, Double(frame - playing.start) / Synth.sampleRate)
    }

    // MARK: Now Playing and remote commands

    private func updateNowPlaying() {
        guard let routine, let item = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.exercise.name,
            MPMediaItemPropertyArtist: routine.name,
            MPMediaItemPropertyAlbumTitle: "Step \(index + 1) of \(items.count)",
            MPMediaItemPropertyPlaybackDuration: stepSeconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: items.count,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.stopCommand.addTarget { [weak self] _ in self?.stop(); return .success }
        c.changePlaybackPositionCommand.isEnabled = false
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }
}
