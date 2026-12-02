import Foundation
import Testing
@testable import SparkKit

/// Closing a project window (⌘W, the red button) with canvas changes the server has
/// not taken saves them first, and asks "Ändringarna kunde inte sparas" only when that does not go
/// through (Support/ProjectCloseGuard.swift), as the quit asks:
/// Försök igen (the default) saves once more and closes when it goes through, Avbryt (Esc) leaves
/// the window and its changes, Stäng ändå (destructive) closes. The canvas saves go to a fake
/// server (a URLProtocol: nothing leaves the Mac, nothing is paid).
///
/// Block export: when the journal could not keep the changes on this Mac either, the question has
/// Exportera ändringarna…, and the window closes only when the file was written and read back
/// whole. The panel is the test's own (a file in its own temporary folder), never NSSavePanel.
@MainActor
@Suite(.swedish, .temporaryFolders) struct ProjectCloseGuardTests {
    typealias Server = QuitCanvasSaveTests.CanvasServer
    typealias Project = QuitCanvasSaveTests.OpenProject

    static func window(_ server: Server, within: TimeInterval = 20) -> (ProjectCloseGuard, Project) {
        let project = Project(api: server.api)
        let closeGuard = ProjectCloseGuard(projectName: "Roswell", within: within)
        closeGuard.session = project
        return (closeGuard, project)
    }

    /// An open project with its journal, as the app's `ProjectSession` has it:
    /// `saveBeforeQuit`, `keepsCanvasOnThisMac`, `retryKeepingCanvasOnThisMac` and `canvasExport`
    /// are its lines.
    @MainActor final class JournalProject: QuitSaving {
        nonisolated static let owner = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p1")
        let canvas = CanvasModel(nodes: [])
        let journal: CanvasJournal
        let saver: CanvasSaver
        var leaveGuard: ProjectCloseGuard?
        init(api: APIClient, journals: CanvasJournals) {
            journal = journals.journal(for: Self.owner, projectName: "Roswell")
            canvas.journal = journal
            saver = CanvasSaver(canvas: canvas, journal: journal) { upserts, removals in
                try await api.saveCanvasChanges(projectId: "p1", upsert: upserts, remove: removals)
            }
        }
        var hasUnsavedCanvas: Bool { canvas.isDirty || saver.isSaving }
        func saveBeforeQuit() async -> Bool {
            journal.flush()
            _ = await saver.save()
            return !canvas.isDirty
        }
        var keepsCanvasOnThisMac: Bool { journal.isKeptOnThisMac }
        func retryKeepingCanvasOnThisMac() -> Bool { journal.writeAgain() }
        var canvasExport: CanvasJournalOrphan? {
            CanvasJournalRescue.waiting(in: journal, owner: Self.owner, projectName: "Roswell", canvas: canvas.allNodes)
        }
    }

    /// Journals whose folder cannot be written: its root is a file (as a full disk or wrong
    /// rights would have it). Removing the file lets the next write through.
    static func blockedJournals() throws -> (journals: CanvasJournals, blocker: URL) {
        let root = TestTemp.folder("journal-blocked")
        try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a folder".utf8).write(to: root)
        return (CanvasJournalTests.journals(root), root)
    }

    static func journalWindow(_ server: Server, journals: CanvasJournals) -> (ProjectCloseGuard, JournalProject) {
        let project = JournalProject(api: server.api, journals: journals)
        let closeGuard = ProjectCloseGuard(projectName: "Roswell", within: 20)
        closeGuard.session = project
        project.leaveGuard = closeGuard
        return (closeGuard, project)
    }

    /// The test's own panel: a file in a folder of its own.
    static func exportFile() throws -> URL {
        let folder = TestTemp.folder("canvas-export")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("Roswell.json")
    }

    static func exported(_ file: URL) throws -> CanvasJournalRescue.ExportFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CanvasJournalRescue.ExportFile.self, from: Data(contentsOf: file))
    }

    nonisolated static let exportMessage = "Ändringar på canvasen i ”Roswell” har inte sparats på servern, och de kunde inte heller sparas på den här Macen. Stänger du projektet nu går de förlorade. Exportera ändringarna sparar dem i en fil först."
    nonisolated static let keptMessage = "Ändringar på canvasen i ”Roswell” har inte sparats på servern. De sparas på den här Macen och skickas när projektet öppnas igen."

    @Test func nothingPendingClosesAtOnceWithNoQuestion() async {
        let server = Server()
        let (closeGuard, _) = Self.window(server)
        var closed = 0
        #expect(closeGuard.attempt { closed += 1 }, "nothing unsaved: the window closes now")
        #expect(!closeGuard.asking && server.started == 0)
        // A window whose session is gone has nothing to ask about either.
        let orphan = ProjectCloseGuard()
        #expect(orphan.attempt {})
    }

    /// An edit not sent yet is saved first, and the window closes when it went through: no question.
    @Test func aPendingChangeIsSavedAndTheWindowClosesWithoutAsking() async {
        let server = Server()
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        #expect(!closeGuard.attempt { closed += 1 }, "the window waits for the save")
        await closeGuard.settled()
        #expect(closed == 1 && !closeGuard.asking)
        #expect(server.upserts == [["n1"]] && !project.canvas.isDirty)
    }

    @Test func aFailedSaveAsks() async {
        let server = Server()
        server.status = 500
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        #expect(!closeGuard.attempt { closed += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking && closed == 0)
        #expect(project.canvas.isDirty, "the change is still in the window")
        #expect(ProjectCloseGuard.title == "Ändringarna kunde inte sparas")
        #expect(closeGuard.message == "Ändringar på canvasen i ”Roswell” har inte sparats på servern. Stänger du projektet nu går de förlorade.")
        #expect(!closeGuard.attempt { closed += 1 } && closed == 0, "a second ⌘W while it asks does nothing")
    }

    @Test func escLeavesTheWindowWithItsChanges() async {
        let server = Server()
        server.status = 500
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        closeGuard.attempt { closed += 1 }
        await closeGuard.settled()
        #expect(ProjectCloseGuard.escapeAnswer == .cancel && ProjectCloseGuard.defaultAnswer == .retry)
        let sent = server.started
        await closeGuard.answer(ProjectCloseGuard.escapeAnswer)
        #expect(closed == 0 && !closeGuard.asking && project.canvas.isDirty)
        #expect(server.started == sent, "Avbryt sends nothing")
        // The next ⌘W asks again (the server still refuses).
        #expect(!closeGuard.attempt { closed += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking && closed == 0)
    }

    @Test func tryAgainSavesAndCloses() async {
        let server = Server()
        server.status = 500
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        closeGuard.attempt { closed += 1 }
        await closeGuard.settled()
        // Still refused: the question again, the window stays.
        await closeGuard.answer(.retry)
        #expect(closeGuard.asking && closed == 0)
        // Now the server takes it: saved, and the window closes.
        server.status = 200
        await closeGuard.answer(.retry)
        #expect(closed == 1 && !closeGuard.asking)
        #expect(server.upserts == [["n1"]] && !project.canvas.isDirty)
    }

    @Test func closeAnywayCloses() async {
        let server = Server()
        server.status = 500
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        closeGuard.attempt { closed += 1 }
        await closeGuard.settled()
        let sent = server.started
        await closeGuard.answer(.closeAnyway)
        #expect(closed == 1 && !closeGuard.asking)
        #expect(server.started == sent, "Stäng ändå does not try again")
        await closeGuard.answer(.closeAnyway)
        #expect(closed == 1, "closed once")
    }

    /// A save still on its way is waited for, at most the limit, and the question comes after it.
    @Test func aSaveOnItsWayIsWaitedForUpToTheLimitThenItAsks() async throws {
        let server = Server()
        server.holdFirst = true
        let (closeGuard, project) = Self.window(server, within: 0.2)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        let loop = Task { await project.saver.save() }
        try #require(await QuitCanvasSaveTests.until { server.started > 0 }, "the save reached the server")
        #expect(project.hasUnsavedCanvas && !project.canvas.isDirty, "nothing pending, but a save on its way")
        var closed = 0
        let start = Date()
        #expect(!closeGuard.attempt { closed += 1 })
        #expect(closeGuard.saving)
        await closeGuard.settled()
        // The save is held for as long as the test likes: only the limit can have ended the wait.
        #expect(Date().timeIntervalSince(start) < 10, "it asked when the limit had passed")
        #expect(closeGuard.asking && closed == 0)
        server.releaseFirst()
        _ = await loop.value
        // The slow save went through after all: Försök igen finds nothing left and closes.
        await closeGuard.answer(.retry)
        #expect(closed == 1 && server.upserts == [["n1"]])
    }

    @Test func aSaveOnItsWayThatGoesThroughClosesWithoutAsking() async throws {
        let server = Server()
        server.holdFirst = true
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        let loop = Task { await project.saver.save() }
        try #require(await QuitCanvasSaveTests.until { server.started > 0 }, "the save reached the server")
        var closed = 0
        #expect(!closeGuard.attempt { closed += 1 }, "it waits for the save on its way")
        try? await Task.sleep(for: .milliseconds(100))
        server.releaseFirst()
        await closeGuard.settled()
        #expect(closed == 1 && !closeGuard.asking && server.started == 1)
        _ = await loop.value
    }

    /// The question's buttons go at once, so SwiftUI's own dismissal right after is not taken for
    /// one without an answer; a question that goes away unanswered is Avbryt.
    @Test func aButtonAnswersAndAQuestionGoneUnansweredIsAvbryt() async {
        let server = Server()
        server.status = 500
        let (closeGuard, project) = Self.window(server)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0, stayed = 0
        closeGuard.attempt({ closed += 1 }, stay: { stayed += 1 })
        await closeGuard.settled()
        closeGuard.choose(.closeAnyway)
        #expect(!closeGuard.asking)
        closeGuard.dismissed()
        await closeGuard.settled()
        #expect(closed == 1 && stayed == 0, "the button's answer, not a dismissal")

        closeGuard.attempt({ closed += 1 }, stay: { stayed += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking)
        closeGuard.dismissed()
        #expect(closed == 1 && stayed == 1 && !closeGuard.asking && project.canvas.isDirty)
    }

    @Test func theQuestionHasBothLanguages() {
        let en = Localization.$override.withValue(.english) {
            (ProjectCloseGuard.title, ProjectCloseGuard.retryTitle, ProjectCloseGuard.closeAnywayTitle, ProjectCloseGuard.message(projectName: "Roswell"))
        }
        #expect(en.0 == "The changes could not be saved" && en.1 == "Try Again" && en.2 == "Close Anyway")
        #expect(en.3 == "Changes on the canvas in “Roswell” have not been saved on the server. If you close the project now, they are lost.")
        #expect(ProjectCloseGuard.retryTitle == "Försök igen" && ProjectCloseGuard.closeAnywayTitle == "Stäng ändå")
        // Block export.
        let export = Localization.$override.withValue(.english) {
            (ProjectCloseGuard.exportTitle, ProjectCloseGuard.message(projectName: "Roswell", exported: true), L("projectClose.exportFailed", "Disk full."))
        }
        #expect(export.0 == "Export the Changes…")
        #expect(export.1 == "Changes on the canvas in “Roswell” have not been saved on the server, and they could not be kept on this Mac either. If you close the project now, they are lost. Export the Changes saves them in a file first.")
        #expect(export.2 == "The export did not go through: Disk full. The changes are still in the window.")
        #expect(ProjectCloseGuard.exportTitle == "Exportera ändringarna…" && QuitCanvasExport.exportTitle == ProjectCloseGuard.exportTitle)
        #expect(ProjectCloseGuard.message(projectName: "Roswell", exported: true) == Self.exportMessage)
        #expect(ProjectCloseGuard.message(projectName: "Roswell", kept: true, exported: true) == Self.keptMessage, "kept: nothing to export")
        #expect(L("projectClose.exportFailed", "Disken är full.") == "Exporten gick inte: Disken är full. Ändringarna finns kvar i fönstret.")
    }

    // MARK: Exportera ändringarna…

    /// The journal could not be written (a folder that cannot be made), the save failed: the
    /// question offers Exportera ändringarna…, and the file has the canvas and its change.
    @Test func aJournalThatCannotBeWrittenOffersExportAndTheFileHasTheNodes() async throws {
        let server = Server()
        server.status = 500
        let (journals, _) = try Self.blockedJournals()
        let (closeGuard, project) = Self.journalWindow(server, journals: journals)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        #expect(!closeGuard.attempt { closed += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking && closed == 0)
        #expect(project.journal.lastWriteFailed && !project.keepsCanvasOnThisMac, "the journal could not keep it")
        #expect(closeGuard.offersExport, "not kept on this Mac: Exportera ändringarna…")
        #expect(closeGuard.message == Self.exportMessage)

        let file = try Self.exportFile()
        var offered: [String] = []
        closeGuard.chooseExportFile = { name in
            offered.append(name)
            return file
        }
        let sent = server.started
        closeGuard.choose(.export)
        await closeGuard.settled()
        #expect(closed == 1 && !closeGuard.asking, "written and read back whole: the window closes")
        #expect(offered == ["Roswell.json"], "the panel offers the project's name")
        let back = try Self.exported(file)
        #expect(back.projectName == "Roswell" && back.projectId == "p1")
        #expect(back.nodes.map(\.id) == ["n1"], "the canvas as this Mac has it")
        #expect(back.changes.map(\.nodeId) == ["n1"] && back.changes.first?.op == .upsert && back.changes.first?.node?.id == "n1")
        #expect(server.started == sent, "the export sends nothing")
        await closeGuard.answer(.export)
        #expect(closed == 1, "closed once")
    }

    /// The window goes only when the file was written AND read back whole. A file spoiled between
    /// the write and the read, a write that cannot be made, a cancelled panel: the question stays.
    @Test func aFailedExportLeavesTheWindowOpenWithTheQuestion() async throws {
        let server = Server()
        server.status = 500
        let (journals, _) = try Self.blockedJournals()
        let (closeGuard, project) = Self.journalWindow(server, journals: journals)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0, stayed = 0
        closeGuard.attempt({ closed += 1 }, stay: { stayed += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking && closeGuard.offersExport)

        // Written, then spoiled before it is read back: not whole, so not exported.
        let file = try Self.exportFile()
        let failure = "Exporten gick inte: Filen kunde inte läsas tillbaka. Ändringarna finns kvar i fönstret."
        closeGuard.chooseExportFile = { _ in file }
        closeGuard.writeExport = { changes, url in
            try CanvasJournalRescue.export(changes, to: url, beforeReadBack: { try Data(#"{"version":1,"nodes":["#.utf8).write(to: url) })
        }
        closeGuard.describe = { _ in "Filen kunde inte läsas tillbaka." }
        closeGuard.choose(.export)
        await closeGuard.settled()
        #expect(closed == 0 && stayed == 0 && closeGuard.asking, "the question stays")
        #expect(closeGuard.exportFailure == failure)
        #expect(closeGuard.message == Self.exportMessage + "\n\n" + failure)
        #expect(project.canvas.isDirty && project.journal.pending.map(\.nodeId) == ["n1"], "nothing was taken away")

        // A folder that is not there: the write itself fails.
        closeGuard.writeExport = { try CanvasJournalRescue.export($0, to: $1) }
        closeGuard.chooseExportFile = { _ in file.deletingLastPathComponent().appendingPathComponent("gone/Roswell.json") }
        closeGuard.choose(.export)
        await closeGuard.settled()
        #expect(closed == 0 && closeGuard.asking && closeGuard.exportFailure != nil)

        // The panel cancelled: the question again, with nothing to say.
        closeGuard.chooseExportFile = { _ in nil }
        closeGuard.choose(.export)
        await closeGuard.settled()
        #expect(closed == 0 && closeGuard.asking && closeGuard.exportFailure == nil && closeGuard.message == Self.exportMessage)

        // Then a file that goes through: the window closes.
        closeGuard.chooseExportFile = { _ in file }
        closeGuard.choose(.export)
        await closeGuard.settled()
        #expect(closed == 1 && stayed == 0 && !closeGuard.asking)
        #expect(try Self.exported(file).nodes.map(\.id) == ["n1"])
    }

    /// A journal on this Mac: the question says "kept", and there is no Exportera.
    @Test func aWrittenJournalOffersNoExport() async throws {
        let server = Server()
        server.status = 500
        let root = TestTemp.folder("journal")
        let (closeGuard, project) = Self.journalWindow(server, journals: CanvasJournalTests.journals(root))
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        closeGuard.attempt { closed += 1 }
        await closeGuard.settled()
        #expect(closeGuard.asking && closed == 0)
        #expect(project.keepsCanvasOnThisMac && CanvasJournalTests.onDisk(root, JournalProject.owner)?.entries.map(\.nodeId) == ["n1"])
        #expect(!closeGuard.offersExport, "kept on this Mac: no Exportera")
        #expect(closeGuard.message == Self.keptMessage)
    }

    /// The journal tries once more to write before the question: a write that goes through now
    /// (here the folder came free while the save was on its way) gives the "kept" text, and no
    /// Exportera.
    @Test func theJournalWritesOnceMoreBeforeTheQuestion() async throws {
        let server = Server()
        server.status = 500
        server.holdFirst = true
        let (journals, blocker) = try Self.blockedJournals()
        let (closeGuard, project) = Self.journalWindow(server, journals: journals)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        var closed = 0
        #expect(!closeGuard.attempt { closed += 1 })
        try #require(await TestWait.until { server.started > 0 }, "the save reached the server")
        // The writes before the save (the close's and the saver's) did not go through.
        #expect(project.journal.lastWriteFailed)
        try FileManager.default.removeItem(at: blocker)
        server.releaseFirst()
        await closeGuard.settled()
        #expect(closeGuard.asking && closed == 0)
        #expect(!project.journal.lastWriteFailed && project.keepsCanvasOnThisMac, "written the second time")
        #expect(CanvasJournalTests.onDisk(blocker, JournalProject.owner)?.entries.map(\.nodeId) == ["n1"])
        #expect(!closeGuard.offersExport && closeGuard.message == Self.keptMessage)
    }

    /// Släng let the journal go: nothing to export, and it writes nothing more.
    /// Without a journal at all (no user id), the canvas as it is.
    @Test func aDiscardedJournalOffersNoExport() async throws {
        let root = TestTemp.folder("journal")
        let journals = CanvasJournalTests.journals(root)
        let project = JournalProject(api: Server().api, journals: journals)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        #expect(project.canvasExport?.entries.map(\.nodeId) == ["n1"])
        journals.discardAll(userId: JournalProject.owner.userId)
        #expect(project.canvasExport == nil && !project.retryKeepingCanvasOnThisMac())
        #expect(CanvasJournalTests.onDisk(root, JournalProject.owner) == nil)
        let none = CanvasJournalRescue.waiting(in: nil, owner: JournalProject.owner, projectName: "Roswell", canvas: [QuitCanvasSaveTests.note("n2")])
        #expect(none?.canvas.map(\.id) == ["n2"] && none?.entries == [])
    }

    /// The quit's question (`project.quitHold.canvas`) has the same button, through the project's
    /// own guard; the journal writes once more first.
    @Test func theQuitsQuestionOffersExport() async throws {
        let server = Server()
        server.status = 500
        let (journals, blocker) = try Self.blockedJournals()
        let (closeGuard, project) = Self.journalWindow(server, journals: journals)
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        #expect(await project.saveBeforeQuit() == false, "the server refused it")
        let canvasHold = QuitHold(id: QuitCanvasExport.holdId(projectId: "p1"), summary: "Ändringar på canvasen i ”Roswell” har inte kunnat sparas.")
        let upload = QuitHold(id: "upload.p1", summary: "En uppladdning till ”Roswell” pågår fortfarande.")
        #expect(canvasHold.id == "canvas.p1")
        let file = try Self.exportFile()

        // Exportera ändringarna…, written and read back: Flimmer quits, asked once.
        var asked: [(message: String, export: String?)] = []
        closeGuard.chooseExportFile = { _ in file }
        var quits = QuitCanvasExport.confirm([canvasHold], guards: [closeGuard]) { message, export in
            asked.append((message, export))
            return .export
        }
        #expect(quits && asked.count == 1)
        #expect(asked.first?.export == "Exportera ändringarna…")
        #expect(asked.first?.message == QuitPolicy.message([canvasHold]))
        #expect(try Self.exported(file).nodes.map(\.id) == ["n1"])

        // The panel cancelled: the question again; Avbryt stays.
        asked = []
        var answers: [QuitCanvasExport.Answer] = [.export, .cancel]
        closeGuard.chooseExportFile = { _ in nil }
        quits = QuitCanvasExport.confirm([canvasHold], guards: [closeGuard]) { message, export in
            asked.append((message, export))
            return answers.removeFirst()
        }
        #expect(!quits && asked.count == 2 && asked.allSatisfy { $0.export != nil })

        // A failed export: the question again, with why.
        asked = []
        answers = [.export, .cancel]
        closeGuard.chooseExportFile = { _ in file.deletingLastPathComponent().appendingPathComponent("gone/Roswell.json") }
        closeGuard.describe = { _ in "Mappen finns inte." }
        quits = QuitCanvasExport.confirm([canvasHold], guards: [closeGuard]) { message, export in
            asked.append((message, export))
            return answers.removeFirst()
        }
        #expect(!quits && asked.count == 2)
        #expect(asked.last?.message == QuitPolicy.message([canvasHold]) + "\n\nExporten gick inte: Mappen finns inte. Ändringarna finns kvar i fönstret.")

        // Something else held too: after the export it is asked about alone, without the button.
        asked = []
        answers = [.export, .quitAnyway]
        closeGuard.chooseExportFile = { _ in file }
        quits = QuitCanvasExport.confirm([canvasHold, upload], guards: [closeGuard]) { message, export in
            asked.append((message, export))
            return answers.removeFirst()
        }
        #expect(quits && asked.count == 2)
        #expect(asked.last?.export == nil && asked.last?.message == QuitPolicy.message([upload]))

        // The journal can be written again: it is, before the question, and nothing is asked.
        try FileManager.default.removeItem(at: blocker)
        asked = []
        quits = QuitCanvasExport.confirm([canvasHold], guards: [closeGuard]) { message, export in
            asked.append((message, export))
            return .cancel
        }
        #expect(quits && asked.isEmpty && project.keepsCanvasOnThisMac)
        #expect(CanvasJournalTests.onDisk(blocker, JournalProject.owner)?.entries.map(\.nodeId) == ["n1"])
    }

    /// The app's side, by the source: the project window's close goes through the guard, the
    /// question has its three buttons with Försök igen the default, Stäng ändå destructive and
    /// Avbryt the cancel button, and the session gives the guard itself.
    @Test @concurrent nonisolated func theWindowsCloseGoesThroughTheQuestion() async throws {
        let closer = try AppSource.read("App/Sources/Projects/ProjectWindowCloser.swift")
        let shouldClose = try HitTargetTests.part(of: closer, from: "func windowShouldClose(_ sender: NSWindow) -> Bool {", to: "static func attach(")
        let asked = try #require(shouldClose.range(of: "if let closeGuard, !closeGuard.attempt({ [weak sender] in sender?.close() }) { return false }"))
        let original = try #require(shouldClose.range(of: "return original?.windowShouldClose?(sender) ?? true"))
        #expect(asked.upperBound < original.lowerBound, "the guard answers before SwiftUI's delegate")
        #expect(closer.contains("window.delegate = proxy") && closer.contains("nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any?"))
        #expect(closer.contains("NSWindow.didBecomeKeyNotification"), "attached again when SwiftUI sets its delegate again")

        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains(".background(ProjectWindowHook(closeGuard: session.closeGuard))"))
        let question = try HitTargetTests.part(of: screen, from: ".alert(ProjectCloseGuard.title, isPresented:", to: "} message: {")
        #expect(question.contains("Button(ProjectCloseGuard.retryTitle) { session.closeGuard.choose(.retry) }\n                            .keyboardShortcut(.defaultAction)\n                            .accessibilityIdentifier(\"\(ProjectCloseGuard.questionId).retry\")"))
        #expect(question.contains("Button(ProjectCloseGuard.closeAnywayTitle, role: .destructive) { session.closeGuard.choose(.closeAnyway) }"))
        #expect(question.contains("Button(L(\"common.cancel\"), role: .cancel) { session.closeGuard.choose(ProjectCloseGuard.escapeAnswer) }"))
        // Gone without a button (its window closed for a quit): as Avbryt, so that nothing waits for it.
        #expect(question.contains("set: { if !$0 { session.closeGuard.dismissed() } }"))
        #expect(question.components(separatedBy: ".defaultAction").count == 2, "one default button")
        // Block export: only when the guard offers it, and never the default.
        #expect(question.contains("if session.closeGuard.offersExport {\n                            // action: sheets.stangfraganExporteraAndringarna\n                            Button(ProjectCloseGuard.exportTitle) { session.closeGuard.choose(.export) }\n                                .accessibilityIdentifier(\"\(ProjectCloseGuard.questionId).export\")\n                        }"))
        #expect(screen.contains(".holdsQuit(QuitCanvasExport.holdId(projectId: project.id), L(\"project.quitHold.canvas\", project.name),"))

        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("let closeGuard = ProjectCloseGuard()") && session.contains("closeGuard.session = self"))
        // Block export: the app's panel, the journal's second write and what is exported.
        #expect(session.contains("closeGuard.session = self\n        closeGuard.exportsThroughSavePanel()"))
        #expect(session.contains("func retryKeepingCanvasOnThisMac() -> Bool { journal?.writeAgain() == true }"))
        #expect(session.contains("CanvasJournalRescue.waiting(in: journal, owner: DraftOwner(userId: userId ?? \"\", workspaceId: project.workspaceId, projectId: project.id),"))
        let views = try AppSource.read("App/Sources/Projects/CanvasJournalViews.swift")
        #expect(views.contains("chooseExportFile = { CanvasExportPanel.choose($0) }") && views.contains("describe = { UserFacingError.message(for: $0) }"))
        let quit = try AppSource.read("App/Sources/Support/QuitController.swift")
        #expect(quit.contains("return QuitCanvasExport.confirm(held, guards: OpenProjectSessions.shared.leaveGuards) { message, export in\n                ask(QuitPolicy.question, message, proceed: QuitPolicy.quitAnyway, export: export)"))
        #expect(quit.contains("case .alertThirdButtonReturn: return .export"))
        #expect(session.contains("var hasUnsavedCanvas: Bool {\n        (canvas.isDirty || canvasSaver.isSaving) && !goneFromServer && !canvas.projectInTrash"))
    }
}
