import AVFoundation
import MediaPlayer
import Observation

/// Plays a routine hands-free: for each step, the spoken cue, then the
/// exercise as many times as the step says, then the next step. Each step is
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

    nonisolated struct Completed: Equatable, Sendable {
        var routine: Routine
        var items: [Item]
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
    /// A text-only step has played its sound and waits for Next.
    private(set) var isHolding = false
    /// A routine that played to its end, until the singer has seen it marked
    /// as done. Stopping part way doesn't set it, and neither does a preview.
    private(set) var completed: Completed?
    var errorMessage: String?

    var current: Item? { items.indices.contains(index) ? items[index] : nil }
    /// The playing step has media that isn't on this phone yet, so it plays without it.
    var mediaMissing: Bool { current?.exercise.media.map { !MediaStore.has($0) } ?? false }
    /// Seconds into the playing step's media, or nil outside it.
    func mediaTime() -> Double? { timing?.mediaTime(at: playhead()) }
    var isActive: Bool { routine != nil }

    @ObservationIgnored let engine = AVAudioEngine()
    @ObservationIgnored let node = AVAudioPlayerNode()
    @ObservationIgnored private var wired = false
    /// Bumped on every jump, so callbacks from buffers that were cut off do nothing.
    @ObservationIgnored private var generation = 0
    /// A step scheduled on the node since it last started.
    private struct Queued {
        var index: Int
        /// The player frame where the step's first frame plays, or would have
        /// played when it was started part way in.
        var start: AVAudioFramePosition
        var frames: AVAudioFramePosition
        /// The frame of the step it was started from: 0, or a key when skipping.
        var from: AVAudioFramePosition
        var timing: StepTiming
    }
    @ObservationIgnored private var queue: [Queued] = []
    /// Rendered steps near the playing one, so skipping within a step or back
    /// to the one before doesn't render it again.
    @ObservationIgnored private var rendered: [Int: (buffer: AVAudioPCMBuffer, timing: StepTiming)] = [:]
    /// How far the output (AirPods, the car) runs behind the frames rendered.
    @ObservationIgnored private var latencyFrames: AVAudioFramePosition = 0
    @ObservationIgnored private var nextToSchedule = 0
    /// The step being rendered now, if any. One at a time, soonest first.
    @ObservationIgnored private var renderingIndex: Int?
    /// Bumped when the list of steps changes, so a render for the old list is thrown away.
    @ObservationIgnored private var itemsEpoch = 0
    /// Steps kept rendered past the playing one. Rendering a step can take
    /// longer than the step before it plays (a slow phone, a big piano bank),
    /// so the player works two ahead and the next one is ready in time.
    nonisolated static let lookahead = 2
    /// Bumped when a sound moves to another bank, so a step rendered with
    /// the old bank is thrown away.
    @ObservationIgnored private var soundEpoch = 0
    /// An interruption stopped a routine that was playing, and the singer hasn't paused it since.
    @ObservationIgnored private var resumesAfterInterruption = false
    /// When iOS last stopped the sound, until the singer pauses or it plays again.
    @ObservationIgnored private var haltedAt: ContinuousClock.Instant?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var store: LibraryStore { LibraryStore.shared }

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                if type == .began { self?.interrupted() }
                if type == .ended { self?.interruptionEnded(mayResume: options.contains(.shouldResume)) }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // Headphones out or the car turned off: stop singing into the void.
                if reason == .oldDeviceUnavailable { self?.pause() }
                self?.measureLatency()
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.halt() }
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
        try play(r, items)
    }

    /// Plays these steps from the first.
    func play(_ r: Routine, _ items: [Item]) throws {
        try activateSession()
        routine = r
        self.items = items
        completed = nil
        resetRenders()
        errorMessage = nil
        try jump(to: 0)
    }

    /// Plays one pass of an exercise, from its editor.
    func preview(_ e: Exercise) async throws {
        let step = Step(exerciseID: e.id)
        try play(Routine(id: "preview", name: e.name, steps: [step]), [Item(step: step, exercise: e)])
    }

    /// Plays a short phrase in a sound, from the sound pickers.
    func previewSound(_ instrumentID: String) async throws {
        let e = Exercise(id: "sound-preview", updatedAt: .distantPast, name: "Sound preview", category: "other", tags: [],
                         instrumentID: instrumentID, origin: "user", pattern: Self.previewPhrase(), cue: Cue(text: ""))
        try await preview(e)
    }

    /// Root, third, fifth, octave: enough to hear what a sound is like.
    nonisolated static func previewPhrase() -> Pattern {
        Pattern(notes: [Note(offset: 0, beats: 0.5), Note(offset: 4, beats: 0.5), Note(offset: 7, beats: 0.5), Note(offset: 12, beats: 1.5)],
                tempoBPM: 120, ladder: Ladder(start: 60, end: 60, step: 1, direction: "up"),
                countIn: nil, prelude: nil, preludeBeats: nil, restBeats: nil, gate: nil)
    }

    func togglePlayPause() {
        if isHolding { next(); return }
        isPlaying ? pause() : resume()
    }

    /// The singer pauses, or their headphones come out. It stays paused until
    /// they press Play, whatever iOS interrupts in the meantime.
    func pause() {
        halt()
        forgetInterruption()
    }

    /// Stops the sound where it is. iOS did it, so it may come back: see `interrupted`.
    private func halt() {
        guard isActive, isPlaying else { return }
        haltedAt = .now
        elapsed = playhead()
        node.pause()
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    /// Dictation, a call or another app took the sound.
    private func interrupted() {
        // iOS can stop the engine a moment before it says why. That paused the
        // routine already, but the singer didn't.
        let justHalted = haltedAt.map { .now - $0 < .seconds(2) } ?? false
        if isPlaying || justHalted { resumesAfterInterruption = true }
        halt()
    }

    /// iOS says to resume even when the singer had paused, so only a routine
    /// that the interruption itself stopped plays on.
    private func interruptionEnded(mayResume: Bool) {
        let resumes = resumesAfterInterruption && mayResume
        forgetInterruption()
        if resumes { resume() }
    }

    private func forgetInterruption() {
        resumesAfterInterruption = false
        haltedAt = nil
    }

    func resume() {
        // Play on a held step (the lock screen, AirPods) means done: move on.
        if isHolding { next(); return }
        guard isActive, !isPlaying else { return }
        do {
            // iOS stopped the engine, as it can in the background, and that
            // dropped the queued audio: queue it again from the same place.
            if !engine.isRunning { try jump(to: index, at: elapsed); return }
            try activateSession()
            // Still rendering the step: enqueue starts the node once it's ready.
            if !queue.isEmpty { node.play() }
            isPlaying = true
            forgetInterruption()
            startTicker()
            updateNowPlaying()
        } catch {
            errorMessage = "Couldn't resume: \(error.localizedDescription)"
        }
    }

    func next() {
        guard isActive else { return }
        isHolding = false
        if index + 1 < items.count { try? jump(to: index + 1) } else { complete() }
    }

    /// On to the next key of the playing exercise; after its last key, on to
    /// the next exercise.
    func nextKey() {
        guard isActive, rendered[index] != nil, let keys = timing?.keyTimes else { return }
        let t = playhead()
        if let k = keys.first(where: { $0 > t + 0.05 }) { try? jump(to: index, at: k) } else { next() }
    }

    /// Back to the start of this key, or to the key before if this one only
    /// just began. Before the first key, back to the cue.
    func previousKey() {
        guard isActive, rendered[index] != nil, let keys = timing?.keyTimes else { return }
        let t = playhead()
        guard let k = keys.lastIndex(where: { $0 <= t + 0.05 }) else { try? jump(to: index, at: 0); return }
        if t - keys[k] > 1.5 { try? jump(to: index, at: keys[k]) }
        else if k > 0 { try? jump(to: index, at: keys[k - 1]) }
        else { try? jump(to: index, at: 0) }
    }

    func previous() {
        guard isActive else { return }
        try? jump(to: elapsed > 3 || index == 0 ? index : index - 1)
    }

    /// The last step is over: stop, and keep the routine to mark it as done.
    private func complete() {
        let done = routine.flatMap { $0.id == "preview" ? nil : Completed(routine: $0, items: items) }
        stop()
        completed = done
    }

    /// The singer has seen that the routine is done, or wasn't looking at the player.
    func clearCompleted() { completed = nil }

    #if DEBUG
    /// Marks a routine as done without playing it, for screenshots.
    func pretendCompleted(_ r: Routine) {
        completed = Completed(routine: r, items: r.steps.compactMap { s in store.exercise(s.exerciseID).map { Item(step: s, exercise: $0) } })
    }
    #endif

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
        isHolding = false
        forgetInterruption()
        queue = []
        resetRenders()
        timing = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// These sounds now play from another bank. Whatever is playing or queued
    /// in one of them is rendered again and carries on from the same place,
    /// so the singer hears the new bank at once.
    func soundChanged(_ instruments: Set<String>) {
        guard isActive, !instruments.isEmpty else { return }
        let stale = { (i: Int) in self.items.indices.contains(i) && instruments.contains(self.items[i].exercise.instrumentID) }
        soundEpoch += 1
        rendered = rendered.filter { !stale($0.key) }
        let i = index
        if stale(i), queue.contains(where: { $0.index == i }) {
            // The old bank plays on while the new one renders.
            let gen = generation
            let epoch = soundEpoch
            let item = items[i]
            let settings = store.settings
            Task {
                let out = await Self.render(item, settings: settings)
                guard gen == self.generation, epoch == self.soundEpoch, let buf = Self.buffer(out.samples) else { return }
                self.rendered[i] = (buf, out.timing)
                try? self.jump(to: i, at: min(self.playhead(), out.timing.seconds), playing: self.isPlaying)
            }
        } else if queue.contains(where: { $0.index > i && stale($0.index) }) {
            // Only the step queued behind this one: queue it again.
            try? jump(to: i, at: playhead(), playing: isPlaying)
        }
        // A step still rendering starts over when it finds the epoch moved.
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
        measureLatency()
    }

    private func measureLatency() {
        let s = AVAudioSession.sharedInstance()
        latencyFrames = AVAudioFramePosition(((s.outputLatency + s.ioBufferDuration) * Synth.sampleRate).rounded())
    }

    /// Plays step i from `seconds` into it. The node starts only once the
    /// step's audio is scheduled, so the clock and the sound start together.
    /// With `playing` false it is queued and waits for resume.
    private func jump(to i: Int, at seconds: Double = 0, playing: Bool = true) throws {
        generation += 1
        isHolding = false
        node.stop()
        queue = []
        index = i
        elapsed = seconds
        let cached = rendered[i]
        timing = cached?.timing
        stepSeconds = cached.map { Double($0.buffer.frameLength) / Synth.sampleRate }
            ?? (items.indices.contains(i) ? (Estimate.stepSeconds(items[i].step, items[i].exercise) ?? 0) : 0)
        nextToSchedule = i
        keepRenders(around: i)
        if playing {
            if !engine.isRunning { try activateSession() }
            isPlaying = true
            forgetInterruption()
            startTicker()
        }
        updateNowPlaying()
        if let cached { enqueue(i, cached.buffer, cached.timing, from: AVAudioFramePosition(seconds * Synth.sampleRate)) }
        scheduleAhead()
    }

    /// Keep the playing step and one more queued, but nothing after a
    /// text-only step: that waits for Next. Steps not rendered yet are
    /// rendered first; renderAhead calls back here when one is ready.
    private func scheduleAhead() {
        let i = nextToSchedule
        if i < items.count, i <= index + 1, !(i > index && items[index].exercise.isTextOnly), let r = rendered[i] {
            enqueue(i, r.buffer, r.timing)
            return
        }
        renderAhead()
    }

    /// The first step from `index` to `index + lookahead` that isn't rendered yet.
    nonisolated static func nextToRender(index: Int, count: Int, ready: Set<Int>) -> Int? {
        let last = min(count - 1, index + lookahead)
        guard index <= last else { return nil }
        return (index...last).first { !ready.contains($0) }
    }

    /// Renders the soonest step that isn't ready, then the next, until two
    /// past the playing one are ready. A render isn't thrown away by Next or
    /// a key skip; only a new list of steps or a change of bank undoes it.
    private func renderAhead() {
        guard renderingIndex == nil, isActive,
              let i = Self.nextToRender(index: index, count: items.count, ready: Set(rendered.keys)) else { return }
        renderingIndex = i
        if queue.isEmpty { isPreparing = true }
        let epoch = soundEpoch, list = itemsEpoch
        let item = items[i]
        let settings = store.settings
        Task {
            let out = await Self.render(item, settings: settings)
            guard list == self.itemsEpoch else { return }
            self.renderingIndex = nil
            if epoch == self.soundEpoch, let buf = Self.buffer(out.samples) {
                self.rendered[i] = (buf, out.timing)
            } else if epoch == self.soundEpoch {
                // It can't be played; stop trying rather than render it forever.
                self.isPreparing = false
                return
            }
            self.scheduleAhead()
            if self.renderingIndex == nil { self.renderAhead() }
        }
    }

    private func resetRenders() {
        rendered = [:]
        renderingIndex = nil
        itemsEpoch += 1
    }

    /// Lets go of steps the singer has left behind, keeping the one before
    /// (for Previous) and those ahead.
    private func keepRenders(around i: Int) {
        rendered = rendered.filter { $0.key >= i - 1 && $0.key <= i + Self.lookahead }
    }

    /// Schedules step i, from frame `from` of it, after whatever is queued.
    private func enqueue(_ i: Int, _ buffer: AVAudioPCMBuffer, _ timing: StepTiming, from offset: AVAudioFramePosition = 0) {
        let gen = generation
        let frames = AVAudioFramePosition(buffer.frameLength)
        let from = max(0, min(offset, frames - 1))
        guard let play = from > 0 ? Self.tail(of: buffer, from: from) : buffer else { return }
        var at = queue.last.map { $0.start + $0.frames } ?? 0
        // If the step before already ran out, start now, a moment ahead so none of it is cut.
        if node.isPlaying, let now = renderedFrame() { at = max(at, now + AVAudioFramePosition(0.05 * Synth.sampleRate)) }
        queue.append(Queued(index: i, start: at - from, frames: frames, from: from, timing: timing))
        isPreparing = false
        if i == index {
            self.timing = timing
            stepSeconds = Double(frames) / Synth.sampleRate
        }
        nextToSchedule = i + 1
        // A stopped node starts its clock at 0 when it plays: schedule at its start.
        let when = node.isPlaying ? AVAudioTime(sampleTime: at, atRate: Synth.sampleRate) : nil
        // Called on an audio thread, so it must not inherit the main actor.
        node.scheduleBuffer(play, at: when, options: [], completionCallbackType: .dataPlayedBack) { @Sendable _ in
            Task { @MainActor in Player.shared.finished(i, gen) }
        }
        if isPlaying, !node.isPlaying { node.play() }
        scheduleAhead()
    }

    /// The end of a step from a frame on, faded in over 5 ms so it starts without a click.
    nonisolated static func tail(of buf: AVAudioPCMBuffer, from: AVAudioFramePosition) -> AVAudioPCMBuffer? {
        let n = Int(AVAudioFramePosition(buf.frameLength) - from)
        guard n > 0, let out = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: AVAudioFrameCount(n)),
              let src = buf.floatChannelData?[0], let dst = out.floatChannelData?[0] else { return nil }
        out.frameLength = AVAudioFrameCount(n)
        dst.update(from: src + Int(from), count: n)
        let fade = min(n, Int(0.005 * Synth.sampleRate))
        for k in 0..<fade { dst[k] *= Float(k) / Float(fade) }
        return out
    }

    private func finished(_ i: Int, _ gen: Int) {
        guard gen == generation else { return }
        // An engine that stops reports what it dropped as played. The step
        // isn't over: wait, paused, for resume to queue it again.
        guard engine.isRunning else { halt(); return }
        // A preview from the editor just ends.
        let holds = routine?.id != "preview" && items.indices.contains(i) && items[i].exercise.isTextOnly
        switch Self.afterFinish(index: i, count: items.count, holds: holds) {
        case .stop: complete()
        case .continue: scheduleAhead()
        case .hold:
            // The step's sound is done; wait here until the singer moves on.
            index = i
            elapsed = stepSeconds
            isHolding = true
            isPlaying = false
            // Resuming here would mean Next, and a call ending mustn't move the singer on.
            forgetInterruption()
            node.pause()
            stopTicker()
            updateNowPlaying()
        }
    }

    /// One step: cue, the instructions read aloud, the media and pattern
    /// repeat_count times, then 0.6 s. Media not on the phone is left out.
    /// Each part is brought to the same loudness (Loudness) on its own.
    /// Runs off the main actor: speech, sound banks and media can take seconds.
    @concurrent nonisolated static func render(_ item: Item, settings: Settings) async -> Rendered {
        let e = item.exercise
        let silent = e.cue.text.trimmingCharacters(in: .whitespaces).isEmpty && e.cue.audioSHA256 == nil
        let cue = silent ? [] : await Cues.samples(for: e.cue, settings: settings)
        let readAloud: [Float] = if let i = e.instructions, i.readAloud, !i.text.isEmpty {
            Loudness.normalized(await Cues.spoken(i.text, settings: settings))
        } else { [] }
        let media = e.media.flatMap { MediaStore.samples($0) }.map { Loudness.normalized($0) }
        let pattern = e.pattern?.withOverrides(item.step)
        let x = try? pattern?.expand()
        let pass: [Float] = if let x { Loudness.normalized(await Sound.render(x, instrument: e.instrumentID)) } else { [] }
        return layout(cue: cue, readAloud: readAloud, media: media, pass: pass, step: item.step, expansion: x, holds: e.isTextOnly)
    }

    /// Lays a step out: cue and 0.4 s; the instructions read aloud and 0.4 s;
    /// then each pass (media, 0.6 s, pattern) with 0.6 s between passes;
    /// then 0.6 s. A step's rest_seconds isn't played: steps run back to
    /// back. Returns the samples and where each part starts.
    nonisolated static func layout(cue: [Float], readAloud: [Float], media: [Float]?, pass: [Float], step: Step,
                                   expansion: Expansion?, holds: Bool) -> Rendered {
        let rate = Synth.sampleRate
        let now = { (out: [Float]) in Double(out.count) / rate }
        var out = cue
        out += Synth.silence(0.4)
        var readAloudSeconds = 0.0
        if !readAloud.isEmpty {
            out += readAloud
            readAloudSeconds = Double(readAloud.count) / rate
            out += Synth.silence(0.4)
        }
        var mediaStarts: [Double] = [], passStarts: [Double] = []
        let hasMedia = !(media ?? []).isEmpty, hasPass = !pass.isEmpty
        if hasMedia || hasPass {
            for r in 0..<step.repeats {
                if r > 0 { out += Synth.silence(0.6) }
                if let media, hasMedia {
                    mediaStarts.append(now(out))
                    out += media
                    if hasPass { out += Synth.silence(0.6) }
                }
                if hasPass {
                    passStarts.append(now(out))
                    out += pass
                }
            }
        } else if !readAloud.isEmpty {
            out.removeLast(Int(0.4 * rate)) // no body follows the reading
        }
        out += Synth.silence(0.6)
        let timing = StepTiming(cueSeconds: Double(cue.count) / rate, readAloudSeconds: readAloudSeconds,
                                mediaStarts: mediaStarts, mediaSeconds: hasMedia ? Double(media?.count ?? 0) / rate : 0,
                                passStarts: passStarts, passSeconds: hasPass ? (expansion?.seconds ?? 0) : 0,
                                seconds: now(out), expansion: hasPass ? expansion : nil, holds: holds)
        return Rendered(samples: out, timing: timing)
    }

    nonisolated enum FinishAction: Equatable { case stop, hold, `continue` }

    /// What happens when step `index` of `count` has played out: a
    /// text-only step waits for Next, the last step ends the routine, any
    /// other runs on into the one queued behind it.
    nonisolated static func afterFinish(index: Int, count: Int, holds: Bool) -> FinishAction {
        if holds { return .hold }
        return index >= count - 1 ? .stop : .continue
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
        guard isPlaying, let f = heardFrame(),
              let q = queue.last(where: { f >= $0.start + $0.from }) ?? queue.first, q.index == index
        else { return elapsed }
        return Double(max(q.from, f - q.start)) / Synth.sampleRate
    }

    private func renderedFrame() -> AVAudioFramePosition? {
        guard let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t) else { return nil }
        return p.sampleTime
    }

    /// The frame reaching the singer's ears now. Frames are rendered ahead of
    /// that by the output's latency, a lot of it over Bluetooth, so drawing
    /// from the rendered frame runs ahead of the sound.
    private func heardFrame() -> AVAudioFramePosition? { renderedFrame().map { $0 - latencyFrames } }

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
        guard let frame = heardFrame(), let playing = queue.last(where: { frame >= $0.start + $0.from }) else { return }
        if playing.index != index {
            index = playing.index
            timing = playing.timing
            keepRenders(around: index)
            stepSeconds = Double(playing.frames) / Synth.sampleRate
            updateNowPlaying()
            scheduleAhead()
        } else if stepSeconds == 0 || abs(stepSeconds - Double(playing.frames) / Synth.sampleRate) > 0.01 {
            stepSeconds = Double(playing.frames) / Synth.sampleRate
            updateNowPlaying()
        }
        elapsed = min(stepSeconds, Double(max(playing.from, frame - playing.start)) / Synth.sampleRate)
    }

    // MARK: Now Playing and remote commands

    private func updateNowPlaying() {
        guard let routine, let item = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: isHolding ? "Tap next when you're done." : item.exercise.name,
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
