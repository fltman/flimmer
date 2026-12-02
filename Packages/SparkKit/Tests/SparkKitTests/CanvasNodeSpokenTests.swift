import Foundation
import Testing
@testable import SparkKit

@Suite(.swedish) struct CanvasNodeSpokenTests {
    private func node(_ type: CanvasNode.Kind, _ data: [String: JSONValue] = [:], locked: Bool = false) -> CanvasNode {
        CanvasNode(type: type, x: 0, y: 0, width: 100, height: 100, locked: locked, data: data)
    }

    @Test func kindAndContent() {
        #expect(node(.stickyNote, ["text": "Ring Anna"]).spokenLabel == "Lapp: Ring Anna")
        #expect(node(.image, ["prompt": "Ett torg"]).spokenLabel == "Bild: Ett torg")
        #expect(node(.image).spokenLabel == "Bild")
        #expect(node(.textLabel, ["text": "  "]).spokenLabel == "Text")
        #expect(node(.audio, ["originalName": "replik.wav"]).spokenLabel == "Ljud: replik.wav")
    }

    /// An uploaded film is an `image` node whose address is a film file (the type is `image`
    /// for every upload): it was read "Bild: rotated.mov". The kind is what the node shows.
    @Test func aFilmIsSaidAsAFilmWhateverTypeItsNodeHas() {
        #expect(node(.image, ["url": "/uploads/user/5f0c.mov", "filename": "rotated.mov"]).spokenLabel == "Film: rotated.mov")
        #expect(node(.image, ["url": "http://localhost:3001/uploads/user/a.MP4?v=2", "filename": "a.mp4"]).spokenLabel == "Film: a.mp4")
        #expect(node(.image, ["url": "/uploads/generated/x.webm"]).spokenLabel == "Film")
        #expect(node(.video, ["prompt": "En båt lägger ut"]).spokenLabel == "Film: En båt lägger ut")
        #expect(node(.image, ["url": "/uploads/user/a.png", "filename": "a.png"]).spokenLabel == "Bild: a.png")
        #expect(node(.image, ["url": "/uploads/user/anim.gif"]).spokenKind == "Bild")
        #expect(node(.image, ["url": "/uploads/models/stol.glb", "filename": "stol.glb", "model3d": true]).spokenLabel == "3D-modell: stol.glb")
        for film in [node(.image, ["url": "/uploads/a.mov"]), node(.video)] { #expect(film.isFilm) }
        // Sound in an .mp4 is sound: only a picture node's address is asked.
        for other in [node(.image, ["url": "/uploads/a.png"]), node(.image), node(.audio, ["url": "/uploads/audio/a.mp4"])] { #expect(!other.isFilm) }
        #expect(node(.audio, ["url": "/uploads/audio/a.m4a", "originalName": "tone.m4a"]).spokenLabel == "Ljud: tone.m4a")
    }

    @Test func aShotIsNamedOnce() {
        #expect(SpokenValue.shot(named: "Shot 5") == "Shot 5")
        #expect(SpokenValue.shot(named: "shot 5") == "shot 5")
        #expect(SpokenValue.shot(named: "Shot5") == "Shot5")
        #expect(SpokenValue.shot(named: "1A") == "Shot 1A")
        #expect(SpokenValue.shot(named: "Hamnen") == "Shot Hamnen")
        #expect(SpokenValue.shot(named: "Shotgun") == "Shot Shotgun")
        #expect(SpokenValue.shot(named: "  ") == "Shot")
        #expect(SpokenValue.shot(number: 5, name: "Shot 5") == "Shot 5")
        #expect(SpokenValue.shot(number: 5, name: "Hamnen") == "Shot 5: Hamnen")
        #expect(SpokenValue.shot(number: 2, name: "Shot 5") == "Shot 2: Shot 5")
        #expect(SpokenValue.shot(number: 1, name: "") == "Shot 1")
    }

    /// The labels are built in the app's views: the source is read for the old doubled form,
    /// and for the canvas elements being enabled (an element made by hand is disabled until it
    /// says otherwise, and every node was read as dimmed).
    @Test func theViewsUseTheseLabels() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let timeline = try String(contentsOf: root.appendingPathComponent("App/Sources/Timeline/TimelineScreen.swift"), encoding: .utf8)
        #expect(timeline.contains("SpokenValue.shot(named: entry.shot.name)"))
        #expect(!timeline.contains(#"accessibilityLabel("Shot \(entry.shot.name)"#))
        let canvas = try String(contentsOf: root.appendingPathComponent("App/Sources/Canvas/CanvasAccessibility.swift"), encoding: .utf8)
        #expect(canvas.components(separatedBy: "setAccessibilityEnabled(true)").count - 1 == 3, "the node element, its button and the mark of a missing file")
        // The node's own label, with an HDR film's notice after it (`HDRVideo.notice`).
        #expect(canvas.contains("let spoken = hdrKind(of: node) != nil ? \"\\(node.spokenLabel), \\(HDRVideo.notice(serverToneMaps: serverToneMaps))\" : node.spokenLabel"))
        #expect(canvas.contains("element.setAccessibilityLabel(spoken)"))
        #expect(canvas.contains("setAccessibilityCustomActions"))
    }

    @Test func shapesAreNamedByTheirForm() {
        #expect(node(.shape, ["shapeType": "ellipse"]).spokenKind == "Ellips")
        #expect(node(.shape, ["shape": "circle"]).spokenKind == "Ellips")
        #expect(node(.shape).spokenKind == "Rektangel")
        #expect(node(.freehand).spokenKind == "Teckning")
    }

    @Test func collapsedAndLockedAreSaid() {
        #expect(node(.group, ["label": "Akt 1", "collapsed": true]).spokenLabel == "Ram: Akt 1, hopfälld")
        #expect(node(.shape, locked: true).spokenLabel == "Rektangel, låst")
    }

    @Test func longTextIsShortened() {
        let label = node(.stickyNote, ["text": .string(String(repeating: "a", count: 300))]).spokenLabel
        #expect(label.count == "Lapp: ".count + 120)
        #expect(label.hasSuffix("…"))
    }

    @Test func buttonsOnGroupsAndAudio() {
        #expect(node(.group, ["label": "Akt 1"]).spokenButtonLabel() == "Fäll ihop Akt 1")
        #expect(node(.group, ["label": "Akt 1", "collapsed": true]).spokenButtonLabel() == "Fäll ut Akt 1")
        #expect(node(.audio, ["originalName": "a.wav"]).spokenButtonLabel(playing: true) == "Pausa a.wav")
        #expect(node(.group).spokenButtonLabel() == "Fäll ihop")
        #expect(node(.image).spokenButtonLabel() == nil)
    }
}
