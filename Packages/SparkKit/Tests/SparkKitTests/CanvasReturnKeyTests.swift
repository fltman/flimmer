import Foundation
import Testing
@testable import SparkKit

/// Return on the canvas, and the latch for "Space is held: the pointer pans".
///
/// The accessibility pass saw a click on a node followed by Return 0.6 s later move the view
/// and open no lightbox. Nothing between the click and the key waits for a drawing or an
/// animation (the selection and the keyboard are the canvas's inside `mouseDown`), so what is
/// tested here is the decision, and the one state that makes a click move the board instead
/// of selecting: a pan latch that was never released.
@Suite struct CanvasReturnKeyTests {
    static func node(_ id: String, _ type: CanvasNode.Kind, locked: Bool = false) -> CanvasNode {
        CanvasNode(id: id, type: type, x: 0, y: 0, width: 100, height: 100, locked: locked, data: ["url": .string("/uploads/user/a.mp4")])
    }
    static let nodes: [String: CanvasNode] = Dictionary(uniqueKeysWithValues: [
        node("film", .video), node("bild", .image), node("lapp", .stickyNote), node("text", .textLabel),
        node("ram", .group), node("ljud", .audio), node("last", .stickyNote, locked: true),
    ].map { ($0.id, $0) })
    static func action(_ selection: Set<String>, canEdit: Bool = true) -> CanvasReturnKey.Action? {
        CanvasReturnKey.action(selection: selection, node: { nodes[$0] }, canEdit: canEdit)
    }

    @Test func returnOpensTheOneSelectedPictureOrFilm() {
        #expect(Self.action(["film"]) == .open("film"))
        #expect(Self.action(["bild"]) == .open("bild"))
        // A reader may look closer too.
        #expect(Self.action(["film"], canEdit: false) == .open("film"))
    }

    @Test func returnEditsANotesTextWhenItMayBeEdited() {
        #expect(Self.action(["lapp"]) == .edit("lapp"))
        #expect(Self.action(["text"]) == .edit("text"))
        #expect(Self.action(["ram"]) == .edit("ram"))
        #expect(Self.action(["lapp"], canEdit: false) == .nothing)
        #expect(Self.action(["last"]) == .nothing)
        #expect(Self.action(["ljud"]) == .nothing)
    }

    @Test func withNothingOrSeveralSelectedTheKeyIsNotTheCanvass() {
        #expect(Self.action([]) == nil)
        #expect(Self.action(["film", "bild"]) == nil)
        // A node that has just been removed by somebody else: taken, nothing happens.
        #expect(Self.action(["borta"]) == .nothing)
    }

    @Test func thePanLatchIsDroppedWhenTheCanvasLosesTheKeyboard() {
        var latch = SpacePanLatch()
        #expect(!latch.isHeld)
        latch.keyDown()
        #expect(latch.isHeld)
        latch.keyUp()
        #expect(!latch.isHeld)
        // The key comes up where the canvas does not hear it: the latch must not stay on, or
        // every later click pans the board instead of selecting.
        latch.keyDown()
        latch.lostKeyboard()
        #expect(!latch.isHeld)
    }

    /// The canvas view uses both (the app has no unit-test target, so this reads its source),
    /// and sets the selection and takes the keyboard in `mouseDown` itself.
    @Test func theCanvasViewUsesThemAndSelectsInsideTheClick() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/Sources/Canvas/CanvasNSView.swift"), encoding: .utf8)
        #expect(source.contains("CanvasReturnKey.action(selection: model.selection"))
        #expect(source.contains("spacePan.lostKeyboard()") && source.contains("NSWindow.didResignKeyNotification"))
        #expect(!source.contains("spaceHeld = true"))
        let down = try #require(source.range(of: "override func mouseDown(with event: NSEvent)"))
        let up = try #require(source.range(of: "override func mouseDragged(with event: NSEvent)"))
        let mouseDown = String(source[down.lowerBound..<up.lowerBound])
        #expect(mouseDown.contains("window?.makeFirstResponder(self)"))
        #expect(mouseDown.contains("model.selection = [node.id]"))
        // Nothing in the click is put off to a later turn.
        for later in ["Task {", "asyncAfter", "DispatchQueue.main.async", "withAnimation"] { #expect(!mouseDown.contains(later), "\(later)") }
    }
}
