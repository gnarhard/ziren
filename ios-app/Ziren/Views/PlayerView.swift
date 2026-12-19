import SwiftUI

struct MiniPlayer: View {
    @Environment(Player.self) private var player
    var open: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.exercise.name ?? "Getting ready…").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(player.routine?.name ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.next() } label: { Image(systemName: "forward.fill").font(.title2) }
                .accessibilityLabel("Next exercise")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .contentShape(.rect)
        .onTapGesture(perform: open)
    }
}

/// Big targets: this is used with one hand, often at a red light.
struct PlayerView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            Capsule().fill(.secondary).frame(width: 40, height: 5).padding(.top, 8)
            if let item = player.current, let routine = player.routine {
                VStack(spacing: 8) {
                    Text(routine.name).font(.subheadline).foregroundStyle(.secondary)
                    Text(item.exercise.name).font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("“\(item.exercise.cue.text)”").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal)
                Spacer()
                VStack(spacing: 6) {
                    ProgressView(value: player.stepSeconds > 0 ? min(1, player.elapsed / player.stepSeconds) : 0)
                        .tint(Theme.gold)
                    HStack {
                        Text("Exercise \(player.index + 1) of \(player.items.count)")
                        Spacer()
                        Text(remaining)
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 28)
                if player.isPreparing {
                    ProgressView("Getting the next exercise ready…").font(.caption)
                }
                HStack(spacing: 48) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 34)) }
                        .accessibilityLabel("Previous exercise")
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 88))
                            .foregroundStyle(Theme.gold)
                    }
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 34)) }
                        .accessibilityLabel("Next exercise")
                }
                .buttonStyle(.plain)
                Button("Stop warm-up", role: .destructive) {
                    player.stop()
                    dismiss()
                }
                .padding(.bottom, 24)
            } else {
                Spacer()
                Text("Nothing playing").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .presentationDragIndicator(.hidden)
    }

    private var remaining: String {
        let s = max(0, Int((player.stepSeconds - player.elapsed).rounded()))
        return String(format: "-%d:%02d", s / 60, s % 60)
    }
}
