import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SparkKit

/// A file-event source that never fires: the tests call `fileSaved()` themselves.
private final class SilentEvents: FileEventSource, @unchecked Sendable {
    func start(_ handler: @escaping @Sendable () -> Void) throws {}
    func stop() {}
}

/// Writes in place like a linked app's save: same inode, truncated, then the bytes.
private func saveInPlace(_ data: Data, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: data)
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

// MARK: - The rule

@Suite struct LinkedCopyDecisionTests {
    @Test func theRuleAsATable() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let week = TemporaryLeftovers.keepEditsFor
        let recent = now.addingTimeInterval(-3600), old = now.addingTimeInterval(-week - 1), ancient = now.addingTimeInterval(-400 * 24 * 3600)
        let table: [(LinkedCopyState, Date, LinkedCopyDecision, String)] = [
            (.returned, old, .remove, "equal to the last upload and untouched for a week"),
            (.returned, recent, .keep, "equal to the last upload, but recent: the other app may still save"),
            (.unreturned, recent, .keep, "differs from the last upload"),
            (.unreturned, old, .keep, "differs from the last upload, a week old"),
            (.unreturned, ancient, .keep, "differs from the last upload, a year old"),
            (.untouched, old, .remove, "never uploaded and equal to the original: the week rule"),
            (.untouched, recent, .keep, "never uploaded and equal to the original, recent"),
            (.noRecord, old, .remove, "no record (an older build): the week rule"),
            (.noRecord, recent, .keep, "no record, recent"),
            (.unreadable, ancient, .keep, "the file or the record cannot be read"),
            (.unreadable, recent, .keep, "unreadable, recent"),
            (.missing, old, .remove, "a record whose file is gone: nothing left to keep"),
            (.missing, recent, .keep, "a record whose file is gone, recent (a save in progress)"),
            // An entry whose dates cannot be read counts as changed in the future.
            (.returned, .distantFuture, .keep, "dates unreadable"),
        ]
        for (state, changed, expected, why) in table {
            #expect(LinkedEditStore.decision(for: state, lastChange: changed, now: now) == expected, "\(state): \(why)")
        }
        #expect(Set(table.map(\.0)) == Set(LinkedCopyState.allCases), "every state is in the table")
        // Exactly a week is still kept.
        #expect(LinkedEditStore.decision(for: .returned, lastChange: now.addingTimeInterval(-week), now: now) == .keep)
    }

    /// An uploaded picture's file on the server is named by an id; the list shows the name it came with.
    @Test func aPictureIsCalledByItsLabelOrTheNameItCameWith() {
        let copy = URL(fileURLWithPath: "/x/LinkedEdits/FlimmerGlimmer/n/d10825e8-68d7-4f8a-9568-2dc3e02d0fc0.png")
        func node(_ data: [String: JSONValue]) -> CanvasNode { CanvasNode(id: "n", type: .image, x: 0, y: 0, width: 10, height: 10, data: data) }
        #expect(node(["label": "Hamnen i skymning", "originalName": "IMG_0042.png"]).linkedEditName(workingCopy: copy) == "Hamnen i skymning")
        #expect(node(["label": "  ", "originalName": "Hamnen.png"]).linkedEditName(workingCopy: copy) == "Hamnen")
        #expect(node(["filename": "v1.2 slutlig.jpeg"]).linkedEditName(workingCopy: copy) == "v1.2 slutlig")
        #expect(node(["originalName": ".png"]).linkedEditName(workingCopy: copy) == ".png")
        #expect(node(["url": "/uploads/user/d10825e8.png"]).linkedEditName(workingCopy: copy) == "d10825e8-68d7-4f8a-9568-2dc3e02d0fc0")
    }

    /// The notice never grows with the number of edits: one is shown with its actions, more as a count.
    @Test func theNoticeIsOneLineWhateverTheNumberOfEdits() {
        func edit(_ name: String) -> UnreturnedEdit {
            let record = LinkedEditRecord(projectId: "p", editor: .glimmer, kind: .image, nodeId: name, originalName: name, path: "/x/\(name)/a.png",
                                          startedAt: Date(timeIntervalSince1970: 0), original: FileFingerprint(sha256: "a", size: 1, modified: Date(timeIntervalSince1970: 0)))
            return UnreturnedEdit(record: record, file: URL(fileURLWithPath: record.path), changedAt: Date(timeIntervalSince1970: 0))
        }
        let a = edit("a"), b = edit("b")
        #expect(UnreturnedEdit.noticeContent([], message: nil, hidden: false) == .nothing)
        #expect(UnreturnedEdit.noticeContent([a], message: nil, hidden: false) == .row(a))
        #expect(UnreturnedEdit.noticeContent([a, b], message: "x", hidden: false) == .summary(count: 2))
        #expect(UnreturnedEdit.noticeContent([a, b, a], message: nil, hidden: false) == .summary(count: 3))
        #expect(UnreturnedEdit.noticeContent([], message: "”a” hämtades in.", hidden: false) == .message)
        #expect(UnreturnedEdit.noticeContent([a], message: "x", hidden: true) == .nothing, "Dölj")
    }

    @Test func whatTheListOffers() {
        typealias A = UnreturnedEdit.Action
        #expect(UnreturnedEdit.actions(targetExists: true, canEdit: true) == [A.fetch, .reveal, .discard])
        #expect(UnreturnedEdit.actions(targetExists: false, canEdit: true) == [A.saveAs, .reveal, .discard], "a missing asset offers save-as")
        #expect(UnreturnedEdit.actions(targetExists: true, canEdit: false) == [A.saveAs, .reveal, .discard], "a viewer cannot fetch")
        #expect(UnreturnedEdit.actions(targetExists: false, canEdit: false) == [A.saveAs, .reveal, .discard])
    }
}

// MARK: - The app's side (read from its sources: the app target has no unit tests)

@Suite struct UnreturnedEditsInTheAppTests {
    @Test func theProjectShowsTheNoticeArkivHasTheListAndEveryLinkWritesARecord() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Sources")
        func source(_ path: String) -> String? { try? String(contentsOf: app.appendingPathComponent(path), encoding: .utf8) }
        guard let catalogue = source("Workflow/WorkflowCommands.swift"), let menus = source("Workflow/SparkCommands.swift"),
              let screen = source("Projects/ProjectScreen.swift"), let views = source("ProductionTools/UnreturnedEdits.swift"),
              let glimmer = source("ProductionTools/SiblingEditController.swift"), let photoshop = source("ProductionTools/PhotoshopLinkController.swift"),
              let jammer = source("Timeline/JammerEditController.swift"), let start = source("SparkApp.swift"),
              let agent = source("Agent/AgentController.swift") else { return }   // the package on its own

        // Arkiv, after Exportera; the palette finds it.
        #expect(catalogue.contains(#"case .unreturnedEdits: L("command.unreturnedEdits")"#))
        let export = try #require(menus.range(of: "CommandGroup(replacing: .importExport)"))
        let item = try #require(menus.range(of: "projectItem(.unreturnedEdits)"))
        let view = try #require(menus.range(of: "// Visa\n"))
        #expect(export.lowerBound < item.lowerBound && item.lowerBound < view.lowerBound, "in the Arkiv group")
        let palette = PaletteItem(id: "command.unreturnedEdits", kind: .action, title: "Redigeringar som inte kom tillbaka…", subtitle: "Projekt",
                                  keywords: ["glimmer", "jämmer", "photoshop", "arbetskopia", "hämta in"], shortcut: nil, icon: "")
        for query in ["glimmer", "kom tillbaka", "redigeringar", "hämta in"] {
            #expect(CommandPalette.score(query, item: palette) != nil, "the palette finds the list by \"\(query)\"")
            #expect(query == "kom tillbaka" || query == "redigeringar" || catalogue.contains("\"\(query)\""), "\(query) is a keyword")
        }
        // The project: a notice above the content (no alert), read when it opens; the command opens the list.
        // Both notices sit in the one container (`noticeArea`, SparkKit: a safe-area inset whose
        // height is bounded; `NoticeAreaLayoutTests` lays it out).
        #expect(screen.contains("UnreturnedEditsNotice(session: session") && screen.contains(".noticeArea(active:"))
        let area = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SparkKit/Projects/NoticeArea.swift"), encoding: .utf8)) ?? ""
        #expect(area.contains(".safeAreaInset(edge: .top"))
        // The notice takes its room from the content, never from the window.
        // (The same holds for the notice of a failed upload, which sits above it.)
        #expect(screen.contains("unreturned.noticeContent != .nothing || !session.uploadFailures.isEmpty"))
        #expect(area.contains(".frame(minHeight: active ? 0 : nil, maxHeight: .infinity, alignment: .top)"))
        #expect(views.contains("case .row(let item):") && views.contains("case .summary(let count):") && !views.contains("ForEach(model.items.prefix("))
        #expect(views.contains("giveTheCanvasTheKeyboard()"), "⌘Z after a picture came back goes to the canvas")
        #expect(screen.contains(".task { await ProductionToolsState.of(session).unreturned.refresh() }"))
        #expect(screen.contains("case .unreturnedEdits: productionTool = .unreturnedEdits"))
        #expect(!views.contains(".alert("), "never a blocking alert")
        // The actions, with labels for VoiceOver, and a confirmation before anything is thrown away.
        for wording in [#"Button(L("unreturned.fetch"))"#, #"Button(L("unreturned.reveal"))"#, #"Button(L("unreturned.discard"), role: .destructive) { confirmDiscard = true }"#,
                        #"Button(L("unreturned.saveAs"))"#, ".confirmDestructive(", #".accessibilityLabel(L("unreturned.fetch.spoken", name))"#, ".accessibilityValue(detail)"] {
            #expect(views.contains(wording), "\(wording)")
        }
        #expect(views.contains("UnreturnedEdit.actions(targetExists: targetExists(item), canEdit: session?.canEdit == true)"),
                "a viewer and a missing picture or clip get \"Spara som…\"")
        // Every link writes its record when it starts, and says when its copy was kept.
        for controller in [glimmer, photoshop, jammer] {
            #expect(controller.contains("try LinkedEditStore.begin(file: file, projectId: projectId"))
            #expect(controller.contains("unlink() { onCopyKept?() }"))
        }
        // A save on its way when the link ends is finished by the upload itself, not by the
        // controller: the versions and the canvas are the upload's own, and a closed project
        // gets no undo step. An upload that was cut off is settled with the server before the list.
        #expect(glimmer.contains("try await Self.uploadVersion(copy, versions: versions, canvas: canvas"))
        #expect(photoshop.contains("try await SiblingEditController.uploadVersion(copy, versions: versions, canvas: canvas"))
        #expect(glimmer.contains("versions.save(copy, workspaceId: workspaceId, detached: { !isLinked() })"))
        #expect(jammer.contains("takes.undoManager = nil"))
        #expect(views.contains("found = await LinkedEditArrival.settle(found)") && views.contains("if item.fetchNeedsConfirmation { confirmFetch = true }"))
        // At start: the clean-up that follows the record; status.get shows the list.
        #expect(start.contains("TemporaryLeftovers.removeLinkedEdits()") && start.contains("LinkedEditStore.useStandardRoot(in:"))
        #expect(agent.contains(#""unreturnedEdits": signedIn ? unreturnedEdits() ?? .null : .null"#))
    }
}

// MARK: - The record and the state of a copy

@Suite(.temporaryFolders, .swedish) struct LinkedEditRecordTests {
    /// A working copy with a record, as a link makes it.
    static func copy(in store: LinkedEditStore, id: String = "node-1", editor: LinkedEditRecord.Editor = .glimmer,
                     project: String = "p1", bytes: Data = Data("original".utf8)) throws -> URL {
        let file = try ExternalEditLink.workingCopyLocation(nodeId: id, source: URL(fileURLWithPath: "/x/bild.png"), fileExtension: "png",
                                                            base: store.baseDirectory(for: editor))
        try bytes.write(to: file)
        try LinkedEditStore.begin(file: file, projectId: project, editor: editor, kind: .image, nodeId: id, assetId: "A",
                                  originalName: "Hamnen", originalPixelSize: CGSize(width: 24, height: 16),
                                  now: Date(timeIntervalSince1970: 1_800_000_000))
        return file
    }

    private func uploaded(_ file: URL) throws {
        let snapshot = TestTemp.folder("snapshot").appendingPathComponent(file.lastPathComponent)
        try FileManager.default.createDirectory(at: snapshot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: snapshot)
        LinkedEditStore.markUploaded(workingCopy: file, from: snapshot, now: Date(timeIntervalSince1970: 1_800_000_500))
    }

    @Test func theStatesOfACopy() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits"))
        let file = try Self.copy(in: store)
        let entry = LinkedEditStore.entry(of: file)
        #expect(LinkedEditStore.recordURL(forEntry: entry).deletingLastPathComponent() == entry.deletingLastPathComponent(),
                "the record is beside the folder, not in it")
        #expect(try FileManager.default.contentsOfDirectory(atPath: entry.path) == [file.lastPathComponent])
        #expect(LinkedEditStore.state(ofEntry: entry).state == .untouched)

        // Saved in the other app, never uploaded.
        try saveInPlace(Data("first save".utf8), to: file)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .unreturned)
        try uploaded(file)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .returned)

        // The same bytes written again (a new modification time): still returned. By hash, not by date.
        try saveInPlace(Data("first save".utf8), to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_900_000_000)], ofItemAtPath: file.path)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .returned)
        // Other bytes of the same length with the old date put back: not returned.
        let before = try FileFingerprint.of(file)
        try saveInPlace(Data("FIRST SAVE".utf8), to: file)
        try FileManager.default.setAttributes([.modificationDate: before.modified], ofItemAtPath: file.path)
        #expect(try FileFingerprint.of(file).modified == before.modified && FileFingerprint.of(file).size == before.size)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .unreturned)

        // A record that cannot be read, a file that is gone, no record at all.
        let record = LinkedEditStore.recordURL(forEntry: entry)
        let good = try Data(contentsOf: record)
        try Data("{ not json".utf8).write(to: record)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .unreadable)
        try good.write(to: record)
        try FileManager.default.removeItem(at: file)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .missing)
        try FileManager.default.removeItem(at: record)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .noRecord)
    }

    @Test func aFileThatCannotBeReadIsUnreadable() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits-locked"))
        let file = try Self.copy(in: store)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(LinkedEditStore.state(ofEntry: LinkedEditStore.entry(of: file)).state == .unreadable)
        // Kept by the clean-up at any age, and by the end of a link.
        store.removeFinished(now: Date().addingTimeInterval(400 * 24 * 3600))
        #expect(exists(file))
        #expect(LinkedEditStore.finish(workingCopy: file))
        #expect(exists(file))
    }

    /// Write, drop everything in memory, read back: another store value on the same folder
    /// knows what the first one wrote.
    @Test func theRecordSurvivesAQuit() throws {
        let root = TestTemp.folder("edits-quit")
        let written: LinkedEditRecord
        let path: String
        do {
            let store = LinkedEditStore(root: root)
            let file = try Self.copy(in: store)
            try saveInPlace(Data("first save".utf8), to: file)
            try uploaded(file)
            written = try #require(try LinkedEditStore.record(forEntry: LinkedEditStore.entry(of: file)))
            path = file.path
        }
        // "After the restart": nothing but the folder.
        let again = LinkedEditStore(root: root)
        let entry = again.baseDirectory(for: .glimmer).appendingPathComponent("node-1")
        let read = try #require(try LinkedEditStore.record(forEntry: entry))
        #expect(read == written)
        #expect(read.projectId == "p1" && read.editor == .glimmer && read.kind == .image && read.nodeId == "node-1" && read.assetId == "A")
        #expect(read.originalName == "Hamnen" && read.path == path && read.originalPixelSize == CGSize(width: 24, height: 16))
        #expect(read.original.size == 8 && read.lastUpload?.size == 10 && read.lastUpload?.sha256.count == 64)
        #expect(read.lastUploadAt == Date(timeIntervalSince1970: 1_800_000_500))
        #expect(LinkedEditStore.state(ofEntry: entry).state == .returned)
        #expect(again.unreturned(projectId: "p1").isEmpty, "everything came back")
    }

    /// The file is saved, and Flimmer dies before the upload has finished: the record still
    /// says what the last upload was, so the copy is found as unreturned afterwards.
    @Test func aCrashBetweenTheSaveAndTheUploadLeavesTheCopyUnreturned() throws {
        let root = TestTemp.folder("edits-crash")
        var file: URL
        do {
            let store = LinkedEditStore(root: root)
            file = try Self.copy(in: store)
            try saveInPlace(Data("first save".utf8), to: file)
            try uploaded(file)
            try saveInPlace(Data("second save, never uploaded".utf8), to: file)
            // No markUploaded: the process is gone.
        }
        let again = LinkedEditStore(root: root)
        let found = again.unreturned(projectId: "p1")
        #expect(found.map(\.file.path) == [file.path])
        #expect(found.first?.record.lastUpload?.size == 10, "the record is the one from the first upload")
        #expect(found.first?.title == "En redigering från Glimmer kom aldrig tillbaka")
        #expect(again.unreturned(projectId: "other").isEmpty, "another project's list is empty")
        #expect(again.unreturned().count == 1)
        // A year later it is still there.
        TemporaryLeftovers.removeLinkedEdits(in: again, now: Date().addingTimeInterval(365 * 24 * 3600))
        #expect(exists(file) && again.unreturned(projectId: "p1").count == 1)
        // The same before the first upload: a save that never came back at all.
        file = try Self.copy(in: again, id: "node-2")
        try saveInPlace(Data("never uploaded".utf8), to: file)
        #expect(again.unreturned(projectId: "p1").count == 2)
    }

    /// Ids, a name, a path and fingerprints: nothing of the server.
    @Test func theRecordHoldsNoSecretsAndNoURLs() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits-private"))
        let file = try Self.copy(in: store)
        try uploaded(file)
        let data = try Data(contentsOf: LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: file)))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["version", "projectId", "editor", "kind", "nodeId", "assetId", "originalName", "path", "startedAt",
                                     "original", "originalPixelWidth", "originalPixelHeight", "lastUpload", "lastUploadAt"])
        let text = String(decoding: data, as: UTF8.self).lowercased()
        for word in ["http", "secret", "token", "cookie", "127.0.0.1", "localhost", "/uploads/"] {
            #expect(!text.contains(word), "the record must not hold \(word)")
        }
    }

    /// What `status.get` shows of an unreturned edit is what the record holds, without the path,
    /// and the documented example has the same fields.
    @Test func theAgentAPIShowsTheListReadOnly() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits-agent"))
        let file = try Self.copy(in: store)
        try saveInPlace(Data("saved".utf8), to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_794_687_240)], ofItemAtPath: file.path)
        let json = UnreturnedEdit.agentJSON(store.unreturned(projectId: "p1")) { _ in true }
        #expect(json["count"] == 1)
        guard case .array(let items)? = json["items"], case .object(let item)? = items.first else { Issue.record("items"); return }
        #expect(item == ["app": "glimmer", "kind": "image", "name": "Hamnen", "nodeId": "node-1", "clipId": .null,
                         "changedAt": .string(Date(timeIntervalSince1970: 1_794_687_240).formatted(.iso8601)), "targetExists": true])
        let statusGet = try #require(AgentOperations.named("status.get"))
        let example = try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(statusGet.example.response).utf8))
        guard case .array(let documented)? = example["unreturnedEdits"]?["items"], case .object(let first)? = documented.first else {
            Issue.record("the example has no unreturnedEdits"); return
        }
        #expect(Set(first.keys) == Set(item.keys) && example["unreturnedEdits"]?["count"] == 1)
        // Nothing that changes them: reading only.
        #expect(!AgentOperations.all.contains { $0.name.lowercased().contains("unreturned") })
    }

    @Test func theCleanUpFollowsTheRecord() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits-clean"))
        let returned = try Self.copy(in: store, id: "returned")
        try saveInPlace(Data("saved".utf8), to: returned)
        try uploaded(returned)
        let unreturned = try Self.copy(in: store, id: "unreturned", editor: .jammer)
        try saveInPlace(Data("saved".utf8), to: unreturned)
        try uploaded(unreturned)
        try saveInPlace(Data("saved again".utf8), to: unreturned)
        let neverUploaded = try Self.copy(in: store, id: "never-uploaded", editor: .photoshop)
        try saveInPlace(Data("saved".utf8), to: neverUploaded)
        let untouched = try Self.copy(in: store, id: "untouched")
        // From an older build: a folder without a record.
        let old = store.baseDirectory(for: .jammer).appendingPathComponent("old-build/take.wav")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: old)
        // A record that cannot be read, and one whose folder is gone.
        let broken = try Self.copy(in: store, id: "broken")
        try Data("?".utf8).write(to: LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: broken)))
        let orphan = store.baseDirectory(for: .glimmer).appendingPathComponent("gone.json")
        try Data("{}".utf8).write(to: orphan)

        // Today: everything is recent, nothing goes.
        TemporaryLeftovers.removeLinkedEdits(in: store, now: Date())
        for file in [returned, unreturned, neverUploaded, untouched, old, broken, orphan] { #expect(exists(file), "\(file.lastPathComponent) is recent") }

        // A week and a minute later, untouched: only work that never came back and what cannot be read stay.
        TemporaryLeftovers.removeLinkedEdits(in: store, now: Date().addingTimeInterval(TemporaryLeftovers.keepEditsFor + 60))
        #expect(!exists(returned) && !exists(LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: returned))), "came back: gone with its record")
        #expect(!exists(untouched) && !exists(old) && !exists(orphan))
        #expect(exists(unreturned) && exists(neverUploaded) && exists(broken))
        #expect(exists(LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: unreturned))))
        #expect(store.unreturned().map(\.record.editor).sorted { $0.rawValue < $1.rawValue } == [.jammer, .photoshop])
        // Ten years on.
        TemporaryLeftovers.removeLinkedEdits(in: store, now: Date().addingTimeInterval(3650 * 24 * 3600))
        #expect(exists(unreturned) && exists(neverUploaded) && exists(broken))

        // "Kasta": the copy and its record.
        for file in [unreturned, neverUploaded, broken] { LinkedEditStore.remove(entry: LinkedEditStore.entry(of: file)) }
        #expect(store.unreturned().isEmpty)
        store.removeFinished(now: Date())
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.root.path).isEmpty, "empty folders go")
    }

    /// The old folders in the temporary directory: no record there, so the week rule as before.
    @Test func aCopyInTheOldPlaceWithARecordIsKeptTooWhenItNeverCameBack() throws {
        let directory = TestTemp.folder("edits-old-place")
        let store = LinkedEditStore(root: directory)   // the same names as the folders in the temporary directory
        let file = try Self.copy(in: store)
        try saveInPlace(Data("saved".utf8), to: file)
        let later = Date().addingTimeInterval(TemporaryLeftovers.keepEditsFor + 60)
        #expect(TemporaryLeftovers.remove(in: directory, now: later).isEmpty)
        #expect(exists(file))
    }

    /// A new link to the same picture never takes away a copy with work that did not come back.
    @Test func aNewLinkLeavesAnUnreturnedCopyAlone() throws {
        let store = LinkedEditStore(root: TestTemp.folder("edits-relink"))
        let first = try Self.copy(in: store)
        // Untouched: replaced, in the same folder, and its old record goes.
        let second = try Self.copy(in: store)
        #expect(second == first)
        try saveInPlace(Data("work".utf8), to: second)
        let third = try Self.copy(in: store)
        #expect(third.deletingLastPathComponent().lastPathComponent == "node-1-2")
        #expect(try Data(contentsOf: second) == Data("work".utf8), "the unreturned copy is as it was")
        try saveInPlace(Data("more work".utf8), to: third)
        let fourth = try Self.copy(in: store)
        #expect(fourth.deletingLastPathComponent().lastPathComponent == "node-1-3")
        #expect(store.unreturned(projectId: "p1").count == 2)
    }
}

// MARK: - A link and its record

@Suite(.temporaryFolders) struct LinkedEditLinkRecordTests {
    final class Uploads: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes: [Data] = []
        private var failing = false
        var all: [Data] { lock.withLock { bytes } }
        func fail(_ on: Bool) { lock.withLock { failing = on } }
        func upload(_ copy: URL) throws -> String {
            let data = try Data(contentsOf: copy)
            return try lock.withLock {
                if failing { throw APIError.server(status: 500, message: "disk full") }
                bytes.append(data)
                return "/x/\(bytes.count)"
            }
        }
    }

    private func link(_ store: LinkedEditStore, uploads: Uploads) async throws -> (ExternalEditLink, URL) {
        let file = try LinkedEditRecordTests.copy(in: store)
        let link = ExternalEditLink(nodeId: "node-1", file: file, checks: .none, events: { _ in SilentEvents() },
                                    upload: { try uploads.upload($0) }, onEvent: { _ in })
        try await link.start()
        return (link, file)
    }

    @Test func eachUploadIsRecordedAndANormalEndRemovesCopyAndRecord() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("link-normal"))
        let uploads = Uploads()
        let (link, file) = try await link(store, uploads: uploads)
        let entry = LinkedEditStore.entry(of: file)
        #expect(LinkedEditStore.isLive(file))

        try saveInPlace(Data("save one".utf8), to: file)
        // Live: not in the list, whatever its state, and never cleaned away.
        #expect(LinkedEditStore.state(ofEntry: entry).state == .unreturned && store.unreturned().isEmpty)
        store.removeFinished(now: Date().addingTimeInterval(400 * 24 * 3600))
        #expect(exists(file))
        await link.fileSaved()
        #expect(uploads.all == [Data("save one".utf8)])
        let record = try #require(try LinkedEditStore.record(forEntry: entry))
        #expect(record.lastUpload?.sameContent(as: try FileFingerprint.of(file)) == true)
        #expect(LinkedEditStore.state(ofEntry: entry).state == .returned)

        // The link ends: as before, the copy goes, and the record with it.
        #expect(await link.unlink() == false)
        #expect(!LinkedEditStore.isLive(file))
        #expect(!exists(entry) && !exists(LinkedEditStore.recordURL(forEntry: entry)))
    }

    @Test func aLinkThatEndsWithoutASaveRemovesItsCopy() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("link-untouched"))
        let (link, file) = try await link(store, uploads: Uploads())
        #expect(await link.unlink() == false)
        #expect(!exists(LinkedEditStore.entry(of: file)) && !exists(LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: file))))
    }

    /// The upload fails, then the link ends (the project closes): the copy holds work Flimmer
    /// does not have, so it stays, with the record of the last upload that did succeed.
    @Test func aLinkThatEndsAfterAFailedUploadKeepsTheCopy() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("link-failed"))
        let uploads = Uploads()
        let (link, file) = try await link(store, uploads: uploads)
        try saveInPlace(Data("save one".utf8), to: file)
        await link.fileSaved()
        uploads.fail(true)
        try saveInPlace(Data("save two".utf8), to: file)
        await link.fileSaved()
        #expect(uploads.all.count == 1)
        #expect(await link.unlink() == true, "kept")
        #expect(try Data(contentsOf: file) == Data("save two".utf8))
        let found = store.unreturned(projectId: "p1")
        #expect(found.count == 1 && found.first?.file.path == file.path)
        #expect(found.first?.record.lastUpload?.size == 8)
        // A copy without a record (a link made by code that writes none) goes as it always did.
        let bare = try ExternalEditLink.workingCopyLocation(nodeId: "bare", source: URL(fileURLWithPath: "/x/b.png"), fileExtension: "png",
                                                            base: store.baseDirectory(for: .photoshop))
        try Data("x".utf8).write(to: bare)
        #expect(LinkedEditStore.finish(workingCopy: bare) == false && !exists(bare))
    }
}

// MARK: - "Hämta in"

@MainActor
@Suite(.serialized, .temporaryFolders, .swedish) struct UnreturnedEditReturnTests {
    let original = "/uploads/generated/original.png"

    /// A picture that was saved in Glimmer after Flimmer had quit.
    private func imageEdit(_ store: LinkedEditStore, editor: LinkedEditRecord.Editor = .glimmer, saved: Data? = nil) throws -> UnreturnedEdit {
        let file = try ExternalEditLink.workingCopyLocation(nodeId: "img", source: URL(fileURLWithPath: "/x/original.png"), fileExtension: "png",
                                                            base: store.baseDirectory(for: editor))
        try encodedImage(.png, width: 40, height: 20, red: 0.2).write(to: file)
        try LinkedEditStore.begin(file: file, projectId: "p", editor: editor, kind: .image, nodeId: "img", assetId: "A",
                                  originalName: "original", originalPixelSize: CGSize(width: 40, height: 20))
        try saveInPlace(try saved ?? encodedImage(.png, width: 40, height: 20, red: 0.9), to: file)
        return try #require(store.unreturned(projectId: "p").first)
    }

    private func canvas() -> CanvasModel {
        CanvasModel(nodes: [CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 300, height: 300,
                                       data: ["url": .string(original), "assetId": .string("A")])])
    }

    @Test func aPictureComesBackAsANewVersionInOneUndoStep() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("return-image"))
        let edit = try imageEdit(store)
        let server = FakeAssetServer()
        server.addAsset("A", url: original)
        let api = server.api("unreturned-image")
        let canvas = canvas()

        let versions = try await UnreturnedEditReturn.image(edit, api: api, canvas: canvas, workspaceId: "w", projectId: "p")
        // The same path as a save from the linked app: one upload, a version on the original asset.
        #expect(server.requests.filter { $0 == "POST /api/assets/upload" }.count == 1)
        // A version of a picture that is already there: the server is told not to analyse it.
        #expect(server.uploadAutoAnalyze == ["0"])
        #expect(server.versions(of: "A").map(\.url) == [original, "/uploads/user/upload-1.png"], "the original first, never overwritten")
        #expect(server.versions(of: "A").last?.metadata["editedIn"] == "glimmer")
        #expect(versions.versions == 1 && versions.assetId == "A")
        #expect(canvas.nodesByID["img"]?.url == "/uploads/user/upload-1.png")
        // One undo step.
        #expect(canvas.canUndo && canvas.undoHookName == LinkedVersionHistory.actionName)
        canvas.undo()
        await versions.histories.last?.idle()
        #expect(canvas.nodesByID["img"]?.url == original && !canvas.canUndo)
        // The working copy and its record are gone.
        let entry = LinkedEditStore.entry(of: edit.file)
        #expect(!exists(entry) && !exists(LinkedEditStore.recordURL(forEntry: entry)))
        #expect(store.unreturned(projectId: "p").isEmpty)
    }

    @Test func aFailedUploadKeepsTheCopyAndTheRecord() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("return-image-fail"))
        let edit = try imageEdit(store)
        StubProtocol.setHandler({ _ in (500, #"{"error":"disk full"}"#) }, host: "unreturned-image-fail")
        let api = APIClient(baseURL: URL(string: "http://unreturned-image-fail")!,
                            tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")), session: StubProtocol.session)
        let canvas = canvas()
        let before = try Data(contentsOf: LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: edit.file)))
        await #expect(throws: (any Error).self) {
            try await UnreturnedEditReturn.image(edit, api: api, canvas: canvas, workspaceId: "w", projectId: "p")
        }
        #expect(canvas.nodesByID["img"]?.url == original && !canvas.canUndo)
        #expect(exists(edit.file))
        #expect(try Data(contentsOf: LinkedEditStore.recordURL(forEntry: LinkedEditStore.entry(of: edit.file))) == before)
        #expect(store.unreturned(projectId: "p") == [edit])
    }

    /// The picture left the canvas: nothing is uploaded, the copy stays, and the list offers
    /// "Spara som…" where "Hämta in" would have been.
    @Test func aMissingPictureIsNotUploadedAndOffersSaveAs() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("return-image-gone"))
        let edit = try imageEdit(store)
        let server = FakeAssetServer()
        let api = server.api("unreturned-image-gone")
        let canvas = CanvasModel(nodes: [])
        await #expect(throws: UnreturnedEditReturn.Failure.targetGone) {
            try await UnreturnedEditReturn.image(edit, api: api, canvas: canvas, workspaceId: "w", projectId: "p")
        }
        #expect(server.requests.isEmpty && exists(edit.file))
        let there = edit.targetExists(hasNode: { canvas.nodesByID[$0] != nil }, hasClip: { _ in true })
        #expect(!there)
        #expect(UnreturnedEdit.actions(targetExists: there, canEdit: true).first == .saveAs)
        #expect(edit.missingTargetText == "Bilden finns inte kvar på canvasen.")
        #expect(edit.targetExists(hasNode: { $0 == "img" }, hasClip: { _ in false }))
    }

    /// Half a file (the other app was still writing when it was killed) is not uploaded from Glimmer.
    @Test func aPartialImageIsRefused() async throws {
        let store = LinkedEditStore(root: TestTemp.folder("return-image-partial"))
        let whole = try encodedImage(.png, width: 40, height: 20, red: 0.9)
        let edit = try imageEdit(store, saved: whole.prefix(whole.count / 2))
        let server = FakeAssetServer()
        let api = server.api("unreturned-image-partial")
        await #expect(throws: UnreturnedEditReturn.Failure.notWholeImage) {
            try await UnreturnedEditReturn.image(edit, api: api, canvas: canvas(), workspaceId: "w", projectId: "p")
        }
        #expect(server.requests.isEmpty && exists(edit.file))
    }

    // MARK: Sound

    private func audioSetUp(_ name: String) async throws -> (store: LinkedEditStore, edit: UnreturnedEdit, server: FakeAudioServer, api: APIClient, saved: Data) {
        let root = TestTemp.folder(name)
        let store = LinkedEditStore(root: root)
        let server = FakeAudioServer()
        StubProtocol.setHandler({ server.handle($0) }, host: name)
        let api = APIClient(baseURL: URL(string: "http://\(name)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let sources = root.appendingPathComponent("sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let file = try await JammerEdit.prepareWorkingCopy(clipId: "orig", from: try toneFile("wav", seconds: 0.4, in: sources), name: "Repliken",
                                                           baseDirectory: store.baseDirectory(for: .jammer))
        try LinkedEditStore.begin(file: file, projectId: "p1", editor: .jammer, kind: .audio, clipId: "orig", originalName: "Repliken")
        let saved = try Data(contentsOf: try toneFile("wav", seconds: 0.4, level: 0.9, in: sources))
        try saveInPlace(saved, to: file)
        return (store, try #require(store.unreturned(projectId: "p1").first), server, api, saved)
    }

    @Test func aSoundComesBackAsANewTakeInOneUndoStep() async throws {
        let s = try await audioSetUp("unreturned-audio")
        let undo = UndoManager()
        var updates: [LinkedAudioTakes.Update] = []
        let takes = try await UnreturnedEditReturn.audio(s.edit, clip: s.server.original, projectId: "p1", editing: s.api, undoManager: undo) { takes in
            takes.currentOriginal = { s.server.original }
            takes.onUpdate = { updates.append($0) }
        }
        // The same path as a save from Jämmer: the free audio upload, placed like the original, which is muted.
        #expect(s.server.requests.filter { $0.hasPrefix("upload") } == ["upload take-1 Repliken (Jämmer).wav source=orig"])
        let take = try #require(s.server.take("take-1"))
        #expect(take.bytes == s.saved && take.timelineOffset == 2.5 && take.volume == 0.8)
        #expect(s.server.take("orig")?.volume == 0 && s.server.take("orig")?.bytes == Data(), "the original is muted, not replaced")
        #expect(updates.count == 1 && updates.first?.added?.id == "take-1")
        // The copy and the record are gone.
        let entry = LinkedEditStore.entry(of: s.edit.file)
        #expect(!exists(entry) && !exists(LinkedEditStore.recordURL(forEntry: entry)))
        // One undo step: the take off, the original's volume back.
        #expect(undo.canUndo && undo.undoActionName == LinkedAudioTakes.actionName)
        undo.undo()
        await takes.idle()
        #expect(s.server.snapshot.keys.sorted() == ["orig"] && s.server.take("orig")?.volume == 0.8)
        #expect(!undo.canUndo)
        takes.forgetUndo()
    }

    @Test func aFailedTakeUploadKeepsTheCopyAndLeavesNoStep() async throws {
        let s = try await audioSetUp("unreturned-audio-fail")
        let undo = UndoManager()
        s.server.failNextUpload = true
        await #expect(throws: (any Error).self) {
            try await UnreturnedEditReturn.audio(s.edit, clip: s.server.original, projectId: "p1", editing: s.api, undoManager: undo)
        }
        #expect(s.server.snapshot.keys.sorted() == ["orig"] && s.server.take("orig")?.volume == 0.8)
        #expect(!undo.canUndo)
        #expect(exists(s.edit.file) && s.store.unreturned(projectId: "p1") == [s.edit])

        // The clip left the timeline: "Spara som…", and a take for another clip is refused.
        #expect(!s.edit.targetExists(hasNode: { _ in true }, hasClip: { _ in false }))
        #expect(s.edit.missingTargetText == "Ljudklippet finns inte kvar på tidslinjen.")
        var other = s.server.original
        other.id = "other"
        await #expect(throws: UnreturnedEditReturn.Failure.wrongKind) {
            try await UnreturnedEditReturn.audio(s.edit, clip: other, projectId: "p1", editing: s.api, undoManager: undo)
        }
        // "Kasta".
        LinkedEditStore.remove(entry: LinkedEditStore.entry(of: s.edit.file))
        #expect(!exists(s.edit.file) && s.store.unreturned().isEmpty)
    }
}
