import AVFoundation
import SwiftUI

/// An exercise's video, muted: its sound is already in the step's audio, so
/// the picture just follows the player's clock. With no time it shows the
/// first frame.
struct StepVideo: UIViewRepresentable {
    let url: URL
    /// Seconds into the video now, or nil outside it.
    let time: Double?
    let playing: Bool

    func makeUIView(context: Context) -> VideoLayerView {
        let v = VideoLayerView()
        v.load(url)
        return v
    }

    func updateUIView(_ v: VideoLayerView, context: Context) {
        if v.url != url { v.load(url) }
        v.follow(time: time, playing: playing)
    }

    final class VideoLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private let player = AVPlayer()
        private(set) var url: URL?

        override init(frame: CGRect) {
            super.init(frame: frame)
            player.isMuted = true
            player.automaticallyWaitsToMinimizeStalling = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspect
            backgroundColor = .black
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func load(_ url: URL) {
            self.url = url
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        }

        /// Seeks when the picture drifts more than 0.15 s from the sound.
        func follow(time: Double?, playing: Bool) {
            let target = time ?? 0
            let now = player.currentTime().seconds
            if !now.isFinite || abs(now - target) > 0.15 {
                player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            let run = playing && time != nil
            if run, player.rate == 0 { player.play() }
            if !run, player.rate != 0 { player.pause() }
        }
    }
}
