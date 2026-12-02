import AppKit
import AVFoundation
import Testing
@testable import SparkKit

/// The timeline's preview shows the picture only. It must not be a player of its own (AVKit's
/// player view plays and pauses its player on Space, and keeps the main thread waiting for the
/// player), and it must never take the keyboard or the pointer.
///
/// What cannot be tested here is AVKit's behaviour in a window with a film on screen; that was
/// seen, and its absence checked, in the running app.
@Suite @MainActor struct PicturePlayerViewTests {
    final class Recorder: NSView {
        var keysDown: [UInt16] = []
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { keysDown.append(event.keyCode) }
    }

    @Test func itIsALayerAndNotAVKitsPlayerView() {
        let view = PicturePlayerView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        // Player layers and nothing else: the picture, and one under it for the film that comes next.
        #expect(view.layer?.sublayers?.count == 2)
        #expect(view.layer?.sublayers?.allSatisfy { $0 is AVPlayerLayer } == true)
        #expect(view.subviews.isEmpty)
        if let avkit = NSClassFromString("AVPlayerView") { #expect(!view.isKind(of: avkit)) }
        let player = AVPlayer()
        view.player = player
        #expect(view.pictureLayer.player === player && view.player === player)
        #expect(view.pictureLayer.videoGravity == .resizeAspect)
        #expect(view.pictureLayer.frame == view.layer?.bounds)
        // Showing a player does not start it.
        #expect(player.rate == 0)
        view.player = nil
        #expect(view.pictureLayer.player == nil)
    }

    /// The film of the next cut waits in a layer under the picture, and at the cut that layer
    /// is the picture: the film is not handed to a layer that has to start from black.
    @Test func theFilmThatWaitsForItsCutComesToTheFrontWithItsLayer() throws {
        let view = PicturePlayerView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        let (first, second, third) = (AVPlayer(), AVPlayer(), AVPlayer())
        view.player = first
        view.nextPlayer = second
        let front = view.pictureLayer
        let under = try #require(view.layer?.sublayers?.first { $0 !== view.pictureLayer } as? AVPlayerLayer)
        #expect(front.player === first && under.player === second)
        #expect(front.zPosition > under.zPosition, "the film that waits is covered by the picture")
        // The cut: the preview is given the film that waited.
        view.player = second
        view.nextPlayer = nil
        #expect(view.pictureLayer === under, "the layer that already has the film's first frame is the picture now")
        #expect(view.player === second)
        #expect(under.zPosition > front.zPosition)
        #expect(front.player == nil, "the film before the cut is let go by its layer")
        #expect(view.nextPlayer == nil)
        // A film that did not wait (a click somewhere else) is shown by the picture's own layer.
        view.nextPlayer = third
        view.player = AVPlayer()
        #expect(view.pictureLayer === under)
        #expect(view.nextPlayer === third)
        // The film that shows is never also the one that waits.
        view.nextPlayer = view.player
        #expect(view.nextPlayer === third)
        // Nothing here starts a player.
        #expect(first.rate == 0 && second.rate == 0 && third.rate == 0)
    }

    @Test func itNeverTakesTheKeyboardOrThePointer() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let parent = Recorder(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        let view = PicturePlayerView(frame: parent.bounds)
        let player = AVPlayer()
        view.player = player
        parent.addSubview(view)
        window.contentView = parent
        #expect(!view.acceptsFirstResponder)
        #expect(!view.becomeFirstResponder())
        // Asked to give it the keyboard, the window does not.
        _ = window.makeFirstResponder(view)
        #expect(window.firstResponder !== view)
        // A click on the picture goes to what is under it.
        #expect(view.hitTest(NSPoint(x: 100, y: 100)) == nil)
        #expect(parent.hitTest(NSPoint(x: 100, y: 100)) === parent)
        // A key that reaches the view anyway goes on up the chain, and the player stays paused.
        let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                     context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        view.keyDown(with: space)
        #expect(parent.keysDown == [49])
        #expect(player.rate == 0)
    }
}
