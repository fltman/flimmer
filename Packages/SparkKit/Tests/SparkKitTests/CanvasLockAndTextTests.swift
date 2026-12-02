import Foundation
import Testing
@testable import SparkKit

/// ⌫ and Redigera › Radera never remove
/// a locked node, on the board, in the context menu or for an agent, and say why when they leave
/// one; a note's text is never dropped in silence when the board becomes read-only, or the node is
/// locked or deleted, while it is typed.
@MainActor
@Suite(.swedish) struct CanvasLockAndTextTests {
    private func note(_ id: String, locked: Bool = false, text: String = "") -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: 0, y: 0, width: 100, height: 100, locked: locked, data: ["text": .string(text)])
    }

    // MARK: Locked nodes

    @Test func aLockedNodeNeverGoes() {
        let model = CanvasModel(nodes: [note("a"), note("b", locked: true), note("c")])
        #expect(model.deletion(of: ["a", "b", "x"]) == CanvasDeletion(removable: ["a"], locked: ["b"]), "an unknown id is neither")
        #expect(model.canDelete(["a", "b"]))
        #expect(!model.canDelete(["b"]), "the menus are off for a selection of locked nodes only")
        #expect(!model.canDelete([]))
        // `remove` itself, the one way nodes leave the board, keeps the rule.
        model.remove(["b"])
        #expect(model.nodesByID["b"] != nil)
        model.isReadOnly = true
        #expect(!model.canDelete(["a"]))
    }

    @Test func onlyLockedNodesSelectedDoesNothingAndSaysWhy() {
        let model = CanvasModel(nodes: [note("a", locked: true), note("b", locked: true)])
        model.selection = ["a", "b"]
        let deletion = model.deleteNodes(model.selection)
        #expect(deletion.removesNothing, "the view sounds the alert")
        #expect(model.nodesByID.count == 2 && !model.isDirty && !model.canUndo, "nothing changed, no step")
        #expect(model.notice?.reason == .lockedNotDeleted(count: 2, nothingDeleted: true))
        #expect(model.notice?.text == "De 2 låsta noderna togs inte bort. Lås upp dem först (högerklicka › Lås upp).")
        #expect(model.notice?.kind == .info && model.notice?.staysUntilClosed == false, "a line that goes by itself, never a dialog")
        model.selection = ["a"]
        model.deleteNodes(model.selection)
        #expect(model.notice?.text == "Den låsta noden togs inte bort. Lås upp den först (högerklicka › Lås upp).")
    }

    @Test func aMixedSelectionDeletesTheRestAsOneStepAndSaysWhatStayed() {
        let model = CanvasModel(nodes: [note("a"), note("b", locked: true), note("c")])
        let deletion = model.deleteNodes(["a", "b", "c"])
        #expect(deletion == CanvasDeletion(removable: ["a", "c"], locked: ["b"]))
        #expect(Set(model.nodesByID.keys) == ["b"])
        #expect(model.notice?.text == "En låst nod togs inte bort. Lås upp den först (högerklicka › Lås upp).")
        model.undo()
        #expect(Set(model.nodesByID.keys) == ["a", "b", "c"], "one step")
    }

    @Test func nothingIsDeletedOnAReadOnlyBoard() {
        let model = CanvasModel(nodes: [note("a")])
        model.isReadOnly = true
        #expect(model.deleteNodes(["a"]).removesNothing)
        #expect(model.nodesByID["a"] != nil && model.notice == nil)
    }

    @Test func englishSaysItToo() {
        Localization.$override.withValue(.english) {
            #expect(CanvasNotice(.lockedNotDeleted(count: 3, nothingDeleted: false)).text
                    == "3 locked nodes weren't deleted. Unlock them first (Control-click › Unlock).")
            #expect(CanvasNotice(.textNotSaved(.readOnly)).text.hasPrefix("The text couldn't be saved: the canvas is read-only now."))
        }
    }

    /// Every way to delete goes through the one rule: ⌫, Redigera › Radera (and its enabled
    /// state), the context menu, and the agent's `canvas.deleteNode`.
    @Test @concurrent nonisolated func everyDeleteGoesThroughTheRule() async throws {
        let view = try HitTargetTests.source("Canvas/CanvasNSView.swift")
        let menu = try HitTargetTests.source("Canvas/CanvasMenu.swift")
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(!view.contains("model.remove("), "⌫ and Radera go through deleteNodes")
        #expect(view.contains("case 51, 117: // delete, forward delete\n            deleteSelection()"))
        #expect(view.contains("@objc func delete(_ sender: Any?) {\n        deleteSelection()"))
        #expect(view.contains("if model.deleteNodes(model.selection).removesNothing { PlaybackMute.alert() }"))
        #expect(view.contains("case #selector(delete(_:)): canEdit && model.canDelete(model.selection)"))
        #expect(!menu.contains("canvas.remove("))
        #expect(menu.contains("enabled: editable && canvas.canDelete(targets), destructive: true) { _ in canvas.deleteNodes(targets) }"))
        // The agent: the node is looked up with the lock check before anything is removed.
        let delete = try #require(agent.range(of: "private func deleteNode(").map { String(agent[$0.lowerBound...].prefix(600)) })
        #expect(delete.contains("try existingNode(id, in: session)"))
        let lookup = try #require(agent.range(of: "private func existingNode(").map { String(agent[$0.lowerBound...].prefix(500)) })
        #expect(lookup.contains(#"guard !node.locked else { throw AgentAPIError.unprocessable("node_locked""#))
        // Nothing else in the app removes nodes past the rule.
        var removers: [String] = []
        for (path, text) in try SourceCorpus.sources(under: "App/Sources") {
            if text.contains("canvas.remove(") || text.contains("model.remove(") { removers.append(URL(fileURLWithPath: path).lastPathComponent) }
        }
        #expect(removers == ["AgentController.swift"], "a new way to remove nodes: go through deleteNodes or the lock check")
    }

    // MARK: Text that cannot be saved

    @Test func textIsSavedWhenItCanBe() {
        let model = CanvasModel(nodes: [note("a", text: "Förr")])
        #expect(model.commitText("Nu", to: "a", key: "text", original: "Förr") == .saved)
        #expect(model.nodesByID["a"]?.data["text"]?.stringValue == "Nu" && model.notice == nil)
        #expect(model.commitText("Nu", to: "a", key: "text", original: "Förr") == .unchanged)
        #expect(model.commitText("Förr", to: "a", key: "text", original: "Förr") == .unchanged)
    }

    @Test func aBoardThatBecameReadOnlyKeepsTheTextToCopy() throws {
        let model = CanvasModel(nodes: [note("a", text: "Förr")])
        model.isReadOnly = true   // the role changed, the server went away, the project went to the trash
        #expect(model.commitText("Min nya replik", to: "a", key: "text", original: "Förr") == .readOnly)
        #expect(model.nodesByID["a"]?.data["text"]?.stringValue == "Förr")
        let notice = try #require(model.notice)
        #expect(notice.unsavedText == "Min nya replik", "the text is kept, never dropped")
        #expect(notice.staysUntilClosed && notice.kind == .warning)
        #expect(notice.text == "Texten kunde inte sparas: canvasen går bara att läsa nu. Kopiera den så att den inte går förlorad.")
    }

    @Test func aNodeLockedOrDeletedMeanwhileKeepsTheTextToCopy() throws {
        let model = CanvasModel(nodes: [note("a", text: "Förr"), note("b")])
        // Someone else locks the note while it is typed.
        model.apply(.upserted([note("a", locked: true, text: "Förr")]))
        #expect(model.commitText("Ny text", to: "a", key: "text", original: "Förr") == .locked)
        #expect(model.nodesByID["a"]?.data["text"]?.stringValue == "Förr", "the lock holds")
        #expect(model.notice?.unsavedText == "Ny text")
        #expect(model.notice?.text == "Texten kunde inte sparas: noden låstes medan du skrev. Kopiera den så att den inte går förlorad.")
        // Someone else deletes it.
        model.notice = nil
        model.apply(.removed(["b"]))
        #expect(model.commitText("Annan text", to: "b", key: "text", original: "") == .gone)
        #expect(model.notice?.unsavedText == "Annan text")
        #expect(model.notice?.text == "Texten kunde inte sparas: noden togs bort medan du skrev. Kopiera den så att den inte går förlorad.")
        // Nothing typed, or only spaces: nothing to keep.
        model.notice = nil
        #expect(model.commitText("", to: "b", key: "text", original: "x") == .gone)
        #expect(model.commitText("Förr", to: "gone", key: "text", original: "Förr") == .unchanged)
        #expect(model.notice == nil)
    }

    /// The editor closes as soon as it may no longer save, and its text goes through
    /// `commitText`; the line offers Kopiera and stays until it is closed.
    @Test @concurrent nonisolated func theEditorNeverDropsTheTextInSilence() async throws {
        let view = try HitTargetTests.source("Canvas/CanvasNSView.swift")
        #expect(view.contains("if editor != nil, let id = editingNodeId, !canEdit || model.nodesByID[id]?.locked != false {\n            endEditing()"))
        #expect(view.contains("if !model.commitText(tv.string, to: id, key: key, original: original).isSaved { PlaybackMute.alert() }"))
        #expect(!view.contains("model.update(id) { $0.data[key]"), "the text is saved only through commitText")
        let chrome = try HitTargetTests.source("Canvas/CanvasChrome.swift")
        #expect(chrome.contains("CanvasNoticeLine(canvas: canvas, notice: notice)"))
        #expect(chrome.contains("NSPasteboard.general.setString(text, forType: .string)"))
        #expect(chrome.contains("guard !notice.staysUntilClosed else { return }"), "the text's line does not go by itself")
    }
}
