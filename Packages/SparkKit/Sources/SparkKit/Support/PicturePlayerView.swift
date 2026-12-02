import AppKit
import AVFoundation

/// The timeline preview's picture: a player's video in a layer, and nothing else.
///
/// Not an `AVPlayerView`. That view is a player of its own around the `AVPlayer` it is given,
/// also with `controlsStyle = .none`, and the preview's player belongs to `TimelinePlayback`.
/// Seen in the running app 2026-11-15, with an `AVPlayerView` here:
///
/// - **Space started the film on its own.** A paused `AVPlayerView` analyses the frame it
///   shows for Live Text, and the text-selection view it puts over the picture makes itself
///   the window's first responder. Space then went to AVKit (`-[AVPlayerController
///   setPlaying:]`): the film ran, with its sound, while the playhead and the audio clips
///   stood still, and the key never reached the timeline's play button. (Paused on a film,
///   click in the ruler, Space: 13 of 14 times.)
/// - **AVKit kept the main thread waiting at a cut.** A film that starts when no other sound
///   is playing is busy until its sound is going (about a second with a Bluetooth output).
///   AVKit's observers ask the player for its time on the main thread meanwhile
///   (`-[AVNowPlayingInfoController observeValueForKeyPath:…]`, `-[AVPlayerController
///   updateTiming]` → `-[AVPlayerItem currentTime]`) and wait for it, with the timecode and
///   everything else in the window. (AVFoundation itself still waits for the player in a
/// notification on the main queue)
///
/// A layer shows the picture and has no player logic of its own. The view never takes the
/// keyboard or the pointer.
///
/// **Two layers.** A film that is loaded before its cut (`TimelinePlayback` prepares the next
/// one) decodes no picture until a layer asks for it, so a layer that is given the film only
/// at the cut is black until the film's first frame has been made: a frame or two of black,
/// and a later first frame. The film that waits for its cut is therefore given to a second
/// layer (`nextPlayer`) that lies under the picture, covered by it, with the film's first
/// frame in it; at the cut that layer comes to the front as it is.
@MainActor
public final class PicturePlayerView: NSView {
    /// The layer that shows the picture, and the one under it for the film that comes next.
    private var picture = AVPlayerLayer()
    private var waiting = AVPlayerLayer()

    /// The player whose picture is shown.
    public var player: AVPlayer? {
        get { picture.player }
        set {
            guard picture.player !== newValue else { return }
            if let newValue, waiting.player === newValue {
                // The film that waited under the picture: its layer comes to the front, and
                // the layer of the film before it lets that film go.
                swap(&picture, &waiting)
                arrange()
                waiting.player = nil
            } else {
                picture.player = newValue
            }
        }
    }

    /// The film of the next cut, loaded and standing on its first frame: it is given a layer
    /// under the picture, so that its first frame is there at the cut. Nil when none waits.
    public var nextPlayer: AVPlayer? {
        get { waiting.player }
        set {
            guard waiting.player !== newValue, newValue == nil || newValue !== picture.player else { return }
            waiting.player = newValue
        }
    }

    /// The layer that shows the picture now (the two change places at a cut).
    var pictureLayer: AVPlayerLayer { picture }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        // The view hosts the layer (set before `wantsLayer`), so it follows the view's size.
        layer = root
        wantsLayer = true
        for layer in [waiting, picture] {
            layer.videoGravity = .resizeAspect
            layer.backgroundColor = NSColor.black.cgColor
            layer.frame = root.bounds
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            root.addSublayer(layer)
        }
        arrange()
    }

    public override func layout() {
        super.layout()
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = root.bounds
        waiting.frame = root.bounds
        CATransaction.commit()
    }

    /// The picture in front, without an animation between the two.
    private func arrange() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.zPosition = 1
        waiting.zPosition = 0
        CATransaction.commit()
    }

    public override var acceptsFirstResponder: Bool { false }
    public override func becomeFirstResponder() -> Bool { false }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
