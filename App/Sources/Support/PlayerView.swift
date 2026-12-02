import SwiftUI
import AVKit
import SparkKit

/// A player's picture for SwiftUI: an `AVPlayerView` with controls, or a plain layer when
/// there are none. Used instead of SwiftUI's `VideoPlayer`, whose generic view aborts the app
/// on macOS 27 the first time it is shown ("failed to demangle superclass of VideoPlayerView
/// from mangled name 'So12AVPlayerViewC'"): the timeline crashed as soon as the playhead
/// reached a video take, and so did the lightbox and the shot inspector.
struct PlayerView: View {
    let player: AVPlayer?
    /// The film of the next cut, when one is loaded and waiting (the timeline's preview): it
    /// gets a layer under the picture so that its first frame is there at the cut.
    var next: AVPlayer? = nil
    /// `.none` for a picture without controls (the timeline drives playback itself).
    var controls: AVPlayerViewControlsStyle = .inline

    var body: some View {
        if controls == .none {
            // The picture only, in a layer: an `AVPlayerView` would act on keys and keep the
            // main thread waiting for its player (see `PicturePlayerView`).
            Picture(player: player, next: next)
        } else {
            Controlled(player: player, controls: controls)
        }
    }

    private struct Picture: NSViewRepresentable {
        let player: AVPlayer?
        let next: AVPlayer?

        func makeNSView(context: Context) -> PicturePlayerView {
            let view = PicturePlayerView()
            view.player = player
            view.nextPlayer = next
            return view
        }

        func updateNSView(_ view: PicturePlayerView, context: Context) {
            // The picture first: at a cut it is the film that was waiting, with its layer.
            view.player = player
            view.nextPlayer = next
        }
    }

    private struct Controlled: NSViewRepresentable {
        let player: AVPlayer?
        let controls: AVPlayerViewControlsStyle

        func makeNSView(context: Context) -> AVPlayerView {
            let view = AVPlayerView()
            view.controlsStyle = controls
            view.videoGravity = .resizeAspect
            view.player = player
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) {
            if view.player !== player { view.player = player }
            if view.controlsStyle != controls { view.controlsStyle = controls }
        }
    }
}
