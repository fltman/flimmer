import Foundation
import Testing
@testable import SparkKit

/// A project that goes to the trash while it is open: the events, what the notice says, and
/// what is counted as not saved. (The server side: videoproducer `test/structure-live-db.test.ts`.)
@MainActor
struct ProjectTrashCloseTests {
    @Test func theEventsAreReadFromTheSocket() {
        let frame = Data(#"{"type":"project:trashed","payload":{"projectId":"p1","name":"Filmen","by":{"userId":"u2","name":"Anna"}},"timestamp":"2026-11-16T10:00:00.000Z"}"#.utf8)
        guard case .projectTrash(let change)? = EventSocket.decode(frame) else { Issue.record("project:trashed"); return }
        #expect(change == ProjectTrashChange(projectId: "p1", restored: false, name: "Filmen", byUserId: "u2", byName: "Anna"))
        let back = Data(#"{"type":"project:restored","payload":{"projectId":"p1","name":"Filmen","by":{"userId":"u2","name":"Anna"}}}"#.utf8)
        guard case .projectTrash(let restored)? = EventSocket.decode(back) else { Issue.record("project:restored"); return }
        #expect(restored.restored && restored.projectId == "p1")
        // Who did it and the name may be missing; without the project's id it is not an event.
        guard case .projectTrash(let bare)? = EventSocket.decode(Data(#"{"type":"project:trashed","payload":{"projectId":"p1"}}"#.utf8)) else { Issue.record("bare"); return }
        #expect(bare.name.isEmpty && bare.byName.isEmpty)
        #expect(EventSocket.decode(Data(#"{"type":"project:trashed","payload":{"name":"x"}}"#.utf8)) == nil)
    }

    @Test func theServerSaysWhetherItHasTheProjectTrash() throws {
        let has = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"autoAnalyze":false,"structureTrash":true,"projectTrash":true}"#.utf8))
        #expect(has.projectTrash == true)
        let old = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"autoAnalyze":false,"structureTrash":true}"#.utf8))
        #expect(old.projectTrash == nil)
        #expect(try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"projectTrash":"yes"}"#.utf8)).projectTrash == nil)
    }

    @Test(.swedish) func theNoticeSaysWhoDidItAndWhatWasNotSaved() {
        let change = ProjectTrashChange(projectId: "p1", name: "Filmen", byUserId: "u2", byName: " Anna ")
        let others = ProjectTrashedNotice(change, fallbackName: "Gammalt namn", myUserId: "u1",
                                          unsaved: UnsavedWork(canvasChanged: 3, canvasRemoved: 1, uploads: 2))
        #expect(others.headline == "Projektet ”Filmen” lades i papperskorgen av Anna.")
        #expect(others.unsavedHeading == "Det här hann inte sparas och finns inte på servern:")
        #expect(others.unsaved.lines == [
            "3 nya eller ändrade objekt på canvasen",
            "1 borttaget objekt på canvasen (det finns kvar på servern)",
            "2 filer som höll på att laddas upp",
        ])
        #expect(others.whereItIs.contains("ligger kvar tills den som kör servern tömmer papperskorgen"))
        #expect(others.spoken.hasPrefix("Projektet ”Filmen” lades i papperskorgen av Anna. Det här hann inte sparas"))

        let mine = ProjectTrashedNotice(change, fallbackName: "x", myUserId: "u2", unsaved: .none)
        #expect(mine.headline == "Du lade projektet ”Filmen” i papperskorgen.")
        #expect(mine.unsavedHeading == nil && mine.unsaved.lines.isEmpty)
        #expect(mine.spoken.contains(ProjectTrashedNotice.allSaved))

        // The event carried neither the name nor who: the list's name, and "någon annan".
        let bare = ProjectTrashedNotice(ProjectTrashChange(projectId: "p1"), fallbackName: "Listans namn", myUserId: "u1", unsaved: .none)
        #expect(bare.headline == "Projektet ”Listans namn” lades i papperskorgen av någon annan.")
        // An empty id on both sides is not "me".
        #expect(!ProjectTrashedNotice(ProjectTrashChange(projectId: "p1"), fallbackName: "x", myUserId: "", unsaved: .none).byMe)

        // All that is known is that the server no longer has it for this user: not called trashed.
        let unknown = ProjectTrashedNotice(projectId: "p1", projectName: "Filmen", knownTrashed: false, unsaved: UnsavedWork(canvasChanged: 1))
        // (Block 403→404: the same words begin every way of losing it.)
        #expect(unknown.headline == "Du har inte längre tillgång till projektet ”Filmen”: det ligger i papperskorgen, eller så har du tagits bort ur det.")
        #expect(!unknown.whereItIs.contains("återställa"))
        #expect(unknown.unsaved.lines == ["1 nytt eller ändrat objekt på canvasen"])
        #expect(UnsavedWork(uploads: 1, other: ["Shot 3: ny längd"]).lines == ["1 fil som höll på att laddas upp", "Shot 3: ny längd"])
        #expect(UnsavedWork.none.isEmpty && !UnsavedWork(other: ["x"]).isEmpty)
    }

    @Test func theCanvasCountsWhatIsNotSavedAndTakesNothingAfterTheProjectWentToTheTrash() {
        let a = CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 10, height: 10)
        let b = CanvasNode(id: "b", type: .stickyNote, x: 0, y: 0, width: 10, height: 10)
        let model = CanvasModel(nodes: [a, b])
        #expect(model.unsavedChanges == (0, 0))
        model.add(CanvasNode(id: "c", type: .stickyNote, x: 5, y: 5, width: 10, height: 10))
        model.remove(["a"])
        #expect(model.unsavedChanges.changed == 1 && model.unsavedChanges.removed == 1)
        // Counting takes nothing: the save still has it all.
        #expect(model.isDirty)
        // A failed save puts it back, and it is still counted.
        let taken = model.takePendingChanges()
        #expect(model.unsavedChanges == (0, 0))
        model.requeue(upserts: taken.upserts, removals: taken.removals)
        #expect(model.unsavedChanges.changed == 1 && model.unsavedChanges.removed == 1)

        model.apply(.projectTrashed)
        #expect(model.projectInTrash && model.isReadOnly)
        // Nothing more can be changed here; what was unsaved is still counted for the notice.
        model.add(CanvasNode(id: "d", type: .stickyNote, x: 0, y: 0, width: 10, height: 10))
        #expect(model.nodesByID["d"] == nil)
        #expect(model.unsavedChanges.changed == 1 && model.unsavedChanges.removed == 1)
    }

    // The app has no unit-test target: these read its sources.
    @Test @concurrent nonisolated func theOpenProjectIsClosedWithANoticeNeverSilently() async throws {
        let nav = try HitTargetTests.source("Workflow/WorkflowCommands.swift")
        let trashed = try HitTargetTests.part(of: nav, from: "func projectTrashed(", to: "func openProjectGone(")
        // The unsaved work is read BEFORE the project is closed and taken out of the list.
        let read = try #require(trashed.range(of: "openProjectUnsaved?()"))
        // Closed at once, past the canvas question: a trashed project has nothing to save to.
        let close = try #require(trashed.range(of: "gate.force(nil)"))
        let remove = try #require(trashed.range(of: "projects.remove(at: index)"))
        #expect(read.lowerBound < close.lowerBound && close.lowerBound < remove.lowerBound)
        #expect(trashed.contains("trashedNotice = ProjectTrashedNotice("))

        // The channel's `trashed` and a save's "not found" go through the session's ProjectAccess
        // (block 403→404), which closes after the saves on their way have landed.
        let screen = try HitTargetTests.source("Projects/ProjectScreen.swift")
        #expect(screen.contains("session.access.onLost = {") && screen.contains("let loss = await ProjectAccessClose.close(session, reason: reason)"))
        #expect(screen.contains("nav?.projectAccessLost(loss)"))
        #expect(screen.contains("nav?.openProjectUnsaved = { [weak session] in session?.unsavedWork ?? .none }"))

        let browser = try HitTargetTests.source("Projects/ProjectBrowserView.swift")
        #expect(browser.contains(".appSheet(item: $nav.trashedNotice) { ProjectTrashedSheet(notice: $0) }"))
        #expect(browser.contains("nav.projectTrashed(change, myUserId: session.user?.id)"))
        for id in ["projectTrashed.notice", "projectTrashed.headline", "projectTrashed.unsaved", "projectTrashed.where", "projectTrashed.dismiss", "projectTrashed.allSaved"] {
            #expect(browser.contains("\"\(id)\""), "\(id)")
        }

        // A save that is answered "not found" closes the project; a trashed project is sent nothing.
        let session = try HitTargetTests.source("Projects/ProjectSession.swift")
        let save = try HitTargetTests.part(of: session, from: "func saveCanvas() async {", to: "func submitPrompt()")
        #expect(save.contains("!goneFromServer, !canvas.projectInTrash"))
        #expect(save.contains("await access.report(error: error, projectRoute: true)"))
        // The canvas channel says "trashed" before it closes, and is then not opened again.
        let sync = try String(contentsOf: HitTargetTests.root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Sync/BridgeCanvasSync.swift"), encoding: .utf8)
        #expect(sync.contains("case \"trashed\":") && sync.contains("emit.yield(.projectTrashed)"))
        let model = try String(contentsOf: HitTargetTests.root.appendingPathComponent("Packages/SparkKit/Sources/SparkKit/Sync/CanvasModel.swift"), encoding: .utf8)
        #expect(model.contains("onAccess?(.trashed(byName: \"\"))"))
    }
}
