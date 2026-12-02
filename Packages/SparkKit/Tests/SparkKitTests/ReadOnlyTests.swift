import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

@Suite struct PermissionTextTests {
    @Test func aViewersWriteReadsAsReadOnly() {
        #expect(PermissionText.readOnly == L("permission.readOnly"))
        #expect(PermissionText.isDenial("Read-only access", status: 403))
        #expect(PermissionText.message(for: "Read-only access") == PermissionText.readOnly)
        #expect(PermissionText.message(for: "Insufficient permissions") == PermissionText.readOnly)
        #expect(PermissionText.message(for: "") == PermissionText.readOnly)
        #expect(PermissionText.isDenial("", status: 403))
    }

    @Test func otherRefusalsKeepTheirOwnWords() {
        #expect(PermissionText.message(for: "Admin access required") == PermissionText.adminOnly)
        #expect(PermissionText.message(for: "Admin or owner access required") == PermissionText.adminOnly)
        #expect(PermissionText.message(for: "Only the project owner can remove members") == PermissionText.ownerOnly)
        #expect(PermissionText.message(for: "Not a project member") == PermissionText.notMember)
        #expect(PermissionText.message(for: "Not a workspace member") == PermissionText.notMember)
        #expect(!PermissionText.isDenial("Validation failed", status: 400))
    }
}

@MainActor
@Suite struct ReadOnlyCanvasTests {
    private func note(_ id: String) -> CanvasNode { CanvasNode(id: id, type: .stickyNote, x: 0, y: 0, width: 10, height: 10) }

    @Test func refusesEveryLocalEdit() {
        let model = CanvasModel(nodes: [note("a"), note("b")])
        model.isReadOnly = true
        model.add(note("c"))
        model.move(["a"], by: CGSize(width: 5, height: 5))
        model.update("a") { $0.width = 99 }
        model.remove(["b"])
        model.bringToFront(["a"])
        #expect(model.nodesByID["c"] == nil)
        #expect(model.nodesByID["a"]?.x == 0)
        #expect(model.nodesByID["a"]?.width == 10)
        #expect(model.nodesByID["b"] != nil)
        #expect(!model.isDirty)
        #expect(model.takePendingChanges().upserts.isEmpty)
    }

    @Test func undoIsOffAndDrawingToolsAreDropped() {
        let model = CanvasModel(nodes: [note("a")])
        model.move(["a"], by: CGSize(width: 5, height: 0))
        #expect(model.canUndo)
        model.tool = .pen
        model.isReadOnly = true
        #expect(model.tool == .select)
        #expect(!model.canUndo)
        model.undo()
        #expect(model.nodesByID["a"]?.x == 5)
        // Allowed again (e.g. back online): undo works as before.
        model.isReadOnly = false
        #expect(model.canUndo)
        model.undo()
        #expect(model.nodesByID["a"]?.x == 0)
    }

    @Test func remoteChangesStillArrive() {
        let model = CanvasModel(nodes: [note("a")])
        model.isReadOnly = true
        var moved = note("a")
        moved.x = 40
        model.apply(.upserted([moved, note("z")]))
        model.apply(.removed(["z"]))
        #expect(model.nodesByID["a"]?.x == 40)
        #expect(model.nodesByID["z"] == nil)
        // Selecting to look closer is not an edit.
        model.selection = ["a"]
        #expect(model.selection == ["a"])
    }
}
