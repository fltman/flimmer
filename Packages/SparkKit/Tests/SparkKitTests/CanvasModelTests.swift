import Foundation
import Testing
@testable import SparkKit

@MainActor
@Suite struct CanvasModelTests {
    @Test func zoomKeepsAnchorFixed() {
        let model = CanvasModel()
        model.viewportOrigin = CGPoint(x: 100, y: 50)
        let anchor = CGPoint(x: 400, y: 300)
        let before = model.worldPoint(fromView: anchor)
        model.zoom(by: 2.5, anchor: anchor)
        let after = model.worldPoint(fromView: anchor)
        #expect(abs(before.x - after.x) < 0.0001 && abs(before.y - after.y) < 0.0001)
        #expect(model.zoom == 2.5)
    }

    @Test func zoomIsClamped() {
        let model = CanvasModel()
        model.zoom = 100
        #expect(model.zoom == 5)
        model.zoom = 0.001
        #expect(model.zoom == 0.05)
    }

    @Test func moveSkipsLockedNodes() {
        let a = CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 10, height: 10)
        let b = CanvasNode(id: "b", type: .stickyNote, x: 0, y: 0, width: 10, height: 10, locked: true)
        let model = CanvasModel(nodes: [a, b])
        model.move(["a", "b"], by: CGSize(width: 5, height: 7))
        #expect(model.nodesByID["a"]?.x == 5 && model.nodesByID["a"]?.y == 7)
        #expect(model.nodesByID["b"]?.x == 0)
        #expect(model.isDirty)
    }

    @Test func visibleNodesFilterByWormholeAndSortByZ() {
        let root1 = CanvasNode(id: "r1", type: .image, x: 0, y: 0, width: 1, height: 1, zIndex: 2)
        let root2 = CanvasNode(id: "r2", type: .image, x: 0, y: 0, width: 1, height: 1, zIndex: 1)
        let sub = CanvasNode(id: "s", type: .image, x: 0, y: 0, width: 1, height: 1, data: ["canvasId": "w1"])
        let model = CanvasModel(nodes: [root1, root2, sub])
        #expect(model.visibleNodes.map(\.id) == ["r2", "r1"])
        model.currentCanvasId = "w1"
        #expect(model.visibleNodes.map(\.id) == ["s"])
    }

    @Test func remoteEventsUpdateState() {
        let model = CanvasModel(nodes: [CanvasNode(id: "a", type: .image, x: 0, y: 0, width: 1, height: 1)])
        model.selection = ["a"]
        model.apply(.upserted([CanvasNode(id: "b", type: .textLabel, x: 1, y: 1, width: 1, height: 1)]))
        model.apply(.removed(["a"]))
        #expect(Set(model.nodesByID.keys) == ["b"])
        #expect(model.selection.isEmpty)
        #expect(!model.isDirty, "remote changes must not trigger a local save")
    }
}

@MainActor
@Suite struct CanvasUndoTests {
    func note(_ id: String, x: Double = 0) -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: x, y: 0, width: 10, height: 10, zIndex: 1, data: ["text": "a"])
    }

    @Test func undoRedoAddUpdateRemove() {
        let model = CanvasModel()
        model.add(note("a"))
        model.update("a") { $0.data["text"] = "b" }
        model.remove(["a"])
        #expect(model.nodesByID["a"] == nil)
        model.undo()
        #expect(model.nodesByID["a"]?.text == "b")
        model.undo()
        #expect(model.nodesByID["a"]?.text == "a")
        model.undo()
        #expect(model.nodesByID["a"] == nil && !model.canUndo)
        model.redo(); model.redo()
        #expect(model.nodesByID["a"]?.text == "b")
        #expect(model.canRedo)
        model.update("a") { $0.x = 99 }
        #expect(!model.canRedo, "a new edit clears redo")
    }

    @Test func gestureIsOneStepAndUndoIsSaved() {
        let model = CanvasModel(nodes: [note("a")])
        model.beginGesture()
        for _ in 0..<10 { model.move(["a"], by: CGSize(width: 1, height: 0)) }
        model.endGesture()
        #expect(model.nodesByID["a"]?.x == 10)
        _ = model.takePendingChanges()
        model.undo()
        #expect(model.nodesByID["a"]?.x == 0)
        #expect(!model.canUndo)
        #expect(model.takePendingChanges().upserts.map(\.x) == [0], "undo is persisted like any edit")
    }

    @Test func remoteChangesAreNotUndoable() {
        let model = CanvasModel()
        model.apply(.upserted([note("r")]))
        #expect(!model.canUndo)
        model.undo()
        #expect(model.nodesByID["r"] != nil)
    }

    @Test func undoingRemovalRestoresLockedNodeToo() {
        let model = CanvasModel(nodes: [note("a")])
        model.remove(["a"])
        model.undo()
        #expect(model.nodesByID["a"] != nil)
        model.undo()   // nothing more
        #expect(model.nodesByID["a"] != nil)
    }
}

@MainActor
@Suite struct CancelGestureTests {
    @Test func cancelRestoresWithoutHistory() {
        let model = CanvasModel(nodes: [CanvasNode(id: "a", type: .image, x: 0, y: 0, width: 1, height: 1)])
        model.beginGesture()
        model.move(["a"], by: CGSize(width: 50, height: 50))
        model.cancelGesture()
        #expect(model.nodesByID["a"]?.x == 0)
        #expect(!model.canUndo && !model.canRedo)
        model.endGesture()   // no-op after cancel
        #expect(!model.canUndo)
    }
}
