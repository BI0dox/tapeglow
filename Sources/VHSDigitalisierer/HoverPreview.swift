import AVFoundation
import SwiftUI

/// Plays a silent movie over and over. Transparent until the first frame is there.
struct HoverPreview: NSViewRepresentable {
    let movie: AVAsset

    func makeNSView(context: Context) -> LoopView { LoopView(movie: movie) }
    func updateNSView(_ view: LoopView, context: Context) {}
    static func dismantleNSView(_ view: LoopView, coordinator: ()) { view.stop() }

    final class LoopView: NSView {
        let player = AVQueuePlayer()
        private let looper: AVPlayerLooper

        init(movie: AVAsset) {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: movie))
            super.init(frame: .zero)
            wantsLayer = true
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.play()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func makeBackingLayer() -> CALayer { AVPlayerLayer(player: player) }

        /// Clicks go to the row below.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func stop() {
            looper.disableLooping()
            player.pause()
            player.removeAllItems()
        }
    }
}
