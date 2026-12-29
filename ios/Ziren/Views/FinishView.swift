import SwiftUI

/// A routine played to its end: a jar is thrown and painted with the figures
/// just sung. It stays until the singer closes it or starts another routine.
struct FinishView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var completed: Player.Completed
    /// Another screen is over this one, so there is no one to see it yet.
    var covered = false
    var close: () -> Void
    /// When the animation began, once the singer is looking.
    @State private var began: Date?
    @State private var over = false
    @State private var waveforms: [String: [Float]] = [:]

    var body: some View {
        page.fitsWithoutScrolling()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onAppear {
                look()
                AccessibilityNotification.Announcement("Routine complete").post()
            }
            .onChange(of: phase) { look() }
            .onChange(of: covered) { look() }
            .task(id: began) {
                guard began != nil, (try? await Task.sleep(for: .seconds(VaseShow.end))) != nil else { return }
                over = true
            }
            .task {
                for m in completed.items.compactMap(\.exercise.media) where waveforms[m.sha256] == nil {
                    if let w = await MediaStore.waveform(m, count: 12, rms: true) { waveforms[m.sha256] = w }
                }
            }
    }

    private var page: some View {
        let figures = VaseShow.around(completed.items.map { FriezeFigure(step: $0.step, exercise: $0.exercise, waveforms: waveforms) })
        return VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Routine complete").font(Theme.title(38)).accessibilityAddTraits(.isHeader)
                Text(detail).font(Theme.body(15, .semibold)).foregroundStyle(Theme.groundSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            TimelineView(.animation(paused: began == nil || still != nil)) { now in
                VaseCanvas(figures: figures, t: still ?? began.map { now.date.timeIntervalSince($0) } ?? 0)
            }
            // The jar and its branches just fill this shape.
            .aspectRatio(0.88, contentMode: .fit)
            .frame(minHeight: 240, idealHeight: 420, maxHeight: .infinity)
            Button(action: close) { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(GoldButtonStyle(radius: 14, height: 56))
                .padding(.horizontal, 16)
        }
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private var detail: String {
        let n = completed.items.count
        return "\(completed.routine.name) · \(n == 1 ? "1 exercise" : "\(n) exercises") · \(Estimate.label(store.seconds(completed.routine)))"
    }

    /// The one moment to show, when nothing moves.
    private var still: Double? {
        #if DEBUG
        if let at = UserDefaults.standard.string(forKey: "ZirenFinishAt").flatMap(Double.init) { return at }
        #endif
        return over || reduceMotion ? VaseShow.end : nil
    }

    /// Begins once the screen can be seen. If the singer leaves part way
    /// through, it begins again when they are back.
    private func look() {
        if phase == .active, !covered { began = began ?? .now }
        else if phase == .background || covered { began = nil }
    }
}
