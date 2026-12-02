import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

/// Changes that are not user events (agent requests, sibling round trips, finished jobs) are
/// undo steps of their own (the series' shared rules). Glimmer and Jämmer found the bug: with
/// `groupsByEvent`, several such changes in quick succession landed in one automatic group,
/// and one ⌘Z took them all back. These tests use a real `UndoManager` with its default
/// settings, outside the event loop (nothing closes an automatic group here), which is the
/// worst case of that timing.
@MainActor @Suite struct UndoStepTests {
    /// A value with a history, like a take or a canvas edit.
    @MainActor final class Doc {
        var items: [String] = []
        func set(_ new: [String], _ undo: UndoManager) {
            let old = items
            items = new
            undo.registerUndo(withTarget: self) { doc in MainActor.assumeIsolated { doc.set(old, undo) } }
        }
        func add(_ item: String, _ undo: UndoManager) { set(items + [item], undo) }
    }

    @Test func withoutSeparateStepsChangesWithoutEventsMerge() {
        // The bug, as it was: no run loop turns between the changes, like back-to-back API calls.
        let undo = UndoManager(), doc = Doc()
        #expect(undo.groupsByEvent)
        for item in ["a", "b", "c"] { doc.add(item, undo) }
        undo.undo()
        #expect(doc.items.isEmpty, "one undo took all three back")
    }

    @Test func threeSeparateStepsUndoOneAtATime() {
        let undo = UndoManager(), doc = Doc()
        for item in ["a", "b", "c"] { undo.separateStep { doc.add(item, undo) } }
        undo.undo()
        undo.undo()
        #expect(doc.items == ["a"])
        undo.redo()
        #expect(doc.items == ["a", "b"])
        #expect(undo.groupsByEvent, "automatic grouping is back on for the user's own edits")
        #expect(undo.groupingLevel == 0, "no group is left open")
    }

    @Test func aMultiPartImportIsOneStep() {
        // Like the take import (upload, new track, muting the original) right after another
        // programmatic change: the import is one step, and the change before it stays.
        let undo = UndoManager(), doc = Doc()
        undo.separateStep { doc.add("note", undo) }
        undo.separateStep {
            doc.add("upload", undo)
            doc.add("track", undo)
            doc.add("mute original", undo)
            undo.setActionName("Jämmer-take")
        }
        #expect(undo.undoActionName == "Jämmer-take")
        undo.undo()
        #expect(doc.items == ["note"])
        undo.redo()
        #expect(doc.items == ["note", "upload", "track", "mute original"])
        undo.undo()
        undo.undo()
        #expect(doc.items.isEmpty)
    }

    @Test func stepsStaySeparateAcrossUndoAndRedoWithoutAnException() {
        // An exception (NSInternalInconsistencyException from a group closed twice) would end
        // the test process; many undo/redo rounds outside the event loop must simply work.
        let undo = UndoManager(), doc = Doc()
        undo.separateStep { doc.add("a", undo) }
        undo.separateStep { doc.add("b", undo) }
        undo.undo()
        undo.separateStep { doc.add("c", undo) }   // a new step after an undo drops the redo
        #expect(doc.items == ["a", "c"] && !undo.canRedo)
        for _ in 0..<5 {
            undo.undo(); undo.undo()
            #expect(doc.items.isEmpty)
            undo.redo(); undo.redo()
            #expect(doc.items == ["a", "c"])
        }
        #expect(undo.groupingLevel == 0)
    }

    @Test func insideAnOpenGroupItJoinsIt() {
        // Called inside an explicit group (a user's step that does several things), the step
        // is part of that group, and nothing is closed twice.
        let undo = UndoManager(), doc = Doc()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        doc.add("a", undo)
        undo.separateStep { doc.add("b", undo) }
        undo.endUndoGrouping()
        undo.groupsByEvent = true
        undo.undo()
        #expect(doc.items.isEmpty && undo.groupingLevel == 0)
    }

    // MARK: The timeline (EditHistory)

    @Test func editHistoryStepsFromNonEventsUndoOneAtATime() async {
        // EditHistory with the window's real UndoManager, as in the app: three edits recorded
        // after their server calls returned (no event), then ⌘Z twice.
        let undo = UndoManager(), history = EditHistory()
        var value = 0
        for n in 1...3 {
            value = n
            history.record("Lägg till ljud", undoManager: undo, undo: { value = n - 1 }, redo: { value = n })
        }
        undo.undo()
        await history.idle()
        undo.undo()
        await history.idle()
        #expect(value == 1)
        undo.redo()
        await history.idle()
        #expect(value == 2)
        #expect(undo.groupingLevel == 0)
    }

    // MARK: The canvas (its own undo stack)

    @Test func threeAgentNotesAreThreeCanvasSteps() {
        let canvas = CanvasModel()
        for n in 1...3 {
            canvas.separateStep { canvas.add(CanvasNode(id: "note-\(n)", type: .stickyNote, x: 0, y: 0, width: 200, height: 150, data: [:])) }
        }
        canvas.undo()
        canvas.undo()
        #expect(canvas.nodesByID.keys.sorted() == ["note-1"])
    }

    @Test func aChangeArrivingMidDragIsItsOwnStep() {
        let a = CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 200, height: 150, data: [:])
        let canvas = CanvasModel(nodes: [a])
        canvas.beginGesture()
        canvas.update("a") { $0.x = 50 }
        // An agent request (or a finished generation) between two mouse events of the drag.
        canvas.separateStep { canvas.add(CanvasNode(id: "agent", type: .stickyNote, x: 500, y: 0, width: 200, height: 150, data: [:])) }
        #expect(canvas.isInGesture, "the drag goes on")
        canvas.update("a") { $0.x = 100 }
        canvas.endGesture()

        canvas.undo()
        #expect(canvas.nodesByID["a"]?.x == 0, "the whole drag")
        #expect(canvas.nodesByID["agent"] != nil, "but not the agent's note")
        canvas.undo()
        #expect(canvas.nodesByID["agent"] == nil)
        #expect(!canvas.canUndo)
    }

    @Test func withoutSeparateStepAMidDragChangeJoinsTheDrag() {
        // What happened before: the note became part of the drag's step.
        let a = CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 200, height: 150, data: [:])
        let canvas = CanvasModel(nodes: [a])
        canvas.beginGesture()
        canvas.update("a") { $0.x = 50 }
        canvas.add(CanvasNode(id: "agent", type: .stickyNote, x: 500, y: 0, width: 200, height: 150, data: [:]))
        canvas.endGesture()
        canvas.undo()
        #expect(canvas.nodesByID["agent"] == nil && canvas.nodesByID["a"]?.x == 0)
    }

    @Test func aCoverImportedMidDragIsOneStepOfItsOwn() async throws {
        // Before, `add(_:undoHook:)` refused the cover during a gesture and the import failed.
        let a = CanvasNode(id: "a", type: .stickyNote, x: 2000, y: 0, width: 200, height: 150, data: [:])
        let canvas = CanvasModel(nodes: [a])
        canvas.separateStep { canvas.update("a") { $0.data["text"] = "agent" } }   // another programmatic change just before
        canvas.beginGesture()
        canvas.update("a") { $0.y = 40 }
        let history = try await CoverImporter.importCover(CoverImage(data: coverJPEG(side: 400), format: "jpeg", width: 400, height: 400),
                                                          fileName: "Avsnitt 1 (Glimmer).jpg", editing: FakeCoverAssets(), canvas: canvas,
                                                          workspaceId: "w1", projectId: "p1")
        canvas.endGesture()
        #expect(canvas.nodesByID[history.nodeId] != nil)
        canvas.undo()   // the drag
        #expect(canvas.nodesByID["a"]?.y == 0 && canvas.nodesByID[history.nodeId] != nil)
        #expect(canvas.undoHookName == CoverHistory.actionName)
        canvas.undo()   // the cover, one step
        await history.idle()
        #expect(canvas.nodesByID[history.nodeId] == nil && canvas.nodesByID["a"]?.data["text"] == "agent")
        canvas.undo()   // the change before it
        #expect(canvas.nodesByID["a"]?.data["text"] == nil)
    }

    // MARK: Through the agent API's dispatcher

    @Test func threeAgentRequestsInARowAreThreeSteps() async throws {
        // The dispatcher with a handler that does what the app's does: a canvas edit and an
        // undo registration on a test UndoManager, each as its own step. The three requests
        // are sent at once, so they arrive in whatever order and timing the dispatcher gives.
        let canvas = CanvasModel(), undo = UndoManager(), doc = Doc()
        let api = AgentAPI(port: 9002) { op, params in
            await MainActor.run {
                let text = params["text"]?.stringValue ?? ""
                canvas.separateStep { canvas.add(CanvasNode(id: text, type: .stickyNote, x: 0, y: 0, width: 200, height: 150, data: ["text": .string(text)])) }
                undo.separateStep { doc.add(text, undo) }
            }
            return .object(["ok": true, "op": .string(op.name)])
        }
        try await withThrowingTaskGroup(of: Int.self) { group in
            for n in 1...3 {
                group.addTask {
                    let request = AgentHTTPRequest(method: "POST", target: "/api/v1/canvas/notes", path: "/api/v1/canvas/notes", query: [:],
                                                   headers: ["Host": "127.0.0.1:9002", "X-Flimmer-Agent": "1", "Content-Type": "application/json"],
                                                   body: Data("{\"text\":\"n\(n)\"}".utf8))
                    return await api.handle(request).status
                }
            }
            for try await status in group { #expect(status == 200) }
        }
        #expect(canvas.nodesByID.count == 3 && doc.items.count == 3)
        canvas.undo(); canvas.undo()
        undo.undo(); undo.undo()
        #expect(canvas.nodesByID.count == 1)
        #expect(doc.items.count == 1)
        #expect(canvas.nodesByID.keys.first == doc.items.first, "the first request's note is the one left")
    }

    @Test func everySeparateStepAndItsUndoAndRedoRevalidateTheEditMenu() async {
        // ⇧⌘Z was reported disabled after ⌘Z: the steps come outside events, so the menu is
        // told after each registration, including the redo registered while undoing.
        var calls = 0
        UndoMenu.revalidate = { calls += 1 }
        defer { UndoMenu.revalidate = {} }
        let undo = UndoManager(), doc = Doc()
        undo.separateStep { doc.add("a", undo) }
        await TestWait.until { calls >= 1 }
        #expect(calls >= 1)
        let before = calls
        let history = EditHistory()
        history.record("Ändra shotens längd", undoManager: undo, undo: {}, redo: {})
        undo.undo()   // registers the redo
        await TestWait.until { calls >= before + 2 }
        #expect(calls >= before + 2, "the step and the redo registered by its undo")
        #expect(undo.canRedo && undo.redoActionName == "Ändra shotens längd")
        undo.redo()
        await TestWait.until { calls >= before + 3 }
        #expect(calls >= before + 3 && undo.canUndo)
    }
}
