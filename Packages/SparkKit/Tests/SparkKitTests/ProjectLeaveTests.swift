import Foundation
import Observation
import Testing
@testable import SparkKit

/// Every way that ends an open project under the user goes through its canvas
/// question (`ProjectCloseGuard`): the sidebar and every other switch of project
/// (`ProjectSelectionGate`), the start page, another workspace and an invite that opens its
/// workspace (`ProjectSelectionGate.leave`), signing out and a switch of mode (all open projects,
/// one question at a time: `ProjectCloseGuard.leave(_:then:stay:)` and `mayLeave`). A project
/// the server no longer has is closed at once (`force`): nothing to save to, no wait. The canvas
/// saves go to a fake server (a URLProtocol: nothing leaves the Mac, nothing is paid).
@MainActor
@Suite(.swedish) struct ProjectLeaveTests {
    typealias Server = QuitCanvasSaveTests.CanvasServer
    typealias Project = QuitCanvasSaveTests.OpenProject

    /// A window showing project "a", whose canvas has an edit the server will refuse (or take).
    static func window(refusing: Bool = true) -> (ProjectSelectionGate, ProjectCloseGuard, Project, Server) {
        let server = Server()
        if refusing { server.status = 500 }
        let project = Project(api: server.api)
        let closeGuard = ProjectCloseGuard(projectName: "Roswell", within: 20)
        closeGuard.session = project
        project.leaveGuard = closeGuard
        project.canvas.add(QuitCanvasSaveTests.note("n1"))
        let gate = ProjectSelectionGate("a")
        gate.openGuard = closeGuard
        return (gate, closeGuard, project, server)
    }

    final class Fired: @unchecked Sendable {
        private let lock = NSLock()
        private var _value = false
        var value: Bool { lock.withLock { _value } }
        func fire() { lock.withLock { _value = true } }
    }

    /// What the sidebar reads (`WorkflowNavigation.selection`: the shown project and the marks).
    static func watch(_ gate: ProjectSelectionGate) -> Fired {
        let fired = Fired()
        withObservationTracking { _ = gate.shown; _ = gate.remarks } onChange: { fired.fire() }
        return fired
    }

    // MARK: The sidebar and every other switch of project

    @Test func aSwitchWithNothingUnsavedHappensAtOnce() async {
        let server = Server()
        let project = Project(api: server.api)
        let closeGuard = ProjectCloseGuard(within: 20)
        closeGuard.session = project
        let gate = ProjectSelectionGate("a")
        gate.openGuard = closeGuard
        gate.request("b")
        #expect(gate.shown == "b" && !closeGuard.asking && server.started == 0)
        // No project open (the start page): nothing to ask either.
        let start = ProjectSelectionGate()
        start.request("a")
        #expect(start.shown == "a")
    }

    /// The edit not sent yet is saved first, and the switch follows: no question.
    @Test func aPendingChangeIsSavedAndTheSwitchFollows() async {
        let (gate, closeGuard, project, server) = Self.window(refusing: false)
        gate.request("b")
        #expect(gate.shown == "a", "the old project stays while it saves")
        await closeGuard.settled()
        #expect(gate.shown == "b" && !closeGuard.asking)
        #expect(server.upserts == [["n1"]] && !project.canvas.isDirty)
    }

    /// The sidebar: Avbryt stays in the old project, and the sidebar marks it again.
    @Test func avbrytStaysInTheOldProjectAndTheSidebarMarksItAgain() async {
        let (gate, closeGuard, project, _) = Self.window()
        let marksBefore = gate.remarks
        gate.request("b")
        await closeGuard.settled()
        #expect(closeGuard.asking && gate.shown == "a")
        let redraw = Self.watch(gate)
        await closeGuard.answer(ProjectCloseGuard.escapeAnswer)
        #expect(gate.shown == "a", "still the old project")
        #expect(gate.remarks > marksBefore + 1, "marked again when the click came and after Avbryt")
        #expect(redraw.value, "the sidebar is drawn again with the old project")
        #expect(project.canvas.isDirty, "and its changes are still there")
    }

    @Test func tryAgainSavesAndSwitchesAndStängÄndåSwitches() async {
        let (gate, closeGuard, project, server) = Self.window()
        gate.request("b")
        await closeGuard.settled()
        server.status = 200
        await closeGuard.answer(.retry)
        #expect(gate.shown == "b" && server.upserts == [["n1"]] && !project.canvas.isDirty)

        let (other, otherGuard, otherProject, _) = Self.window()
        other.request("c")
        await otherGuard.settled()
        await otherGuard.answer(.closeAnyway)
        #expect(other.shown == "c" && otherProject.canvas.isDirty, "closed with its change unsent")
    }

    /// The start row in the sidebar (and every way back to the start page) is a switch to nil.
    @Test func backToTheStartPageAsksTheSame() async {
        let (gate, closeGuard, project, _) = Self.window()
        gate.request(nil)
        await closeGuard.settled()
        #expect(closeGuard.asking && gate.shown == "a")
        await closeGuard.answer(.closeAnyway)
        #expect(gate.shown == nil && project.canvas.isDirty)
    }

    /// The project went to the trash or is gone from the server: nothing to save to. It is closed
    /// at once, with no save, no wait and no question (its notice says what was not saved).
    @Test func aProjectGoneFromTheServerClosesAtOnce() async {
        let (gate, closeGuard, project, server) = Self.window()
        gate.force(nil)
        #expect(gate.shown == nil && !closeGuard.asking && !closeGuard.saving && server.started == 0)
        #expect(project.canvas.unsavedChanges.changed == 1, "counted for the notice, not sent")
    }

    // MARK: Another workspace, an invite that opens its workspace

    @Test func anotherWorkspaceWaitsForTheQuestionAndAvbrytKeepsTheOldOne() async {
        let (gate, closeGuard, project, server) = Self.window()
        var workspace = "w1", pickerRedrawn = 0
        gate.leave(then: { workspace = "w2" }, stay: { pickerRedrawn += 1 })
        await closeGuard.settled()
        #expect(closeGuard.asking && workspace == "w1")
        await closeGuard.answer(.cancel)
        #expect(workspace == "w1" && pickerRedrawn == 1 && gate.shown == "a")
        // Försök igen once the server takes it: the workspace switches.
        gate.leave(then: { workspace = "w2" }, stay: { pickerRedrawn += 1 })
        await closeGuard.settled()
        server.status = 200
        await closeGuard.answer(.retry)
        #expect(workspace == "w2" && pickerRedrawn == 1 && !project.canvas.isDirty)
    }

    // MARK: Signing out and a switch of mode: every open project, one question at a time

    @Test func signingOutAsksEachProjectOneAtATimeBeforeTheDraftsQuestion() async {
        // The projects are held here, as their windows hold them (the guards hold them weakly).
        let (_, first, firstProject, firstServer) = Self.window()
        let (_, second, secondProject, _) = Self.window()
        var steps: [String] = []
        ProjectCloseGuard.leave([first, second], then: { steps.append("drafts question, then sign out") }, stay: { steps.append("stayed") })
        await first.settled()
        #expect(first.asking && !second.asking && !second.saving, "one question at a time")
        firstServer.status = 200
        await first.answer(.retry)
        await second.settled()
        #expect(second.asking && steps.isEmpty)
        await second.answer(.closeAnyway)
        #expect(steps == ["drafts question, then sign out"])
        #expect(!firstProject.canvas.isDirty && secondProject.canvas.isDirty)
    }

    @Test func avbrytAtAProjectStopsTheSignOutAndAsksNoMore() async {
        let (_, first, firstProject, _) = Self.window()
        let (_, second, secondProject, secondServer) = Self.window()
        var steps: [String] = []
        ProjectCloseGuard.leave([first, second], then: { steps.append("signed out") }, stay: { steps.append("stayed") })
        await first.settled()
        await first.answer(.cancel)
        #expect(steps == ["stayed"] && !second.asking && secondServer.started == 0)
        #expect(firstProject.canvas.isDirty && secondProject.canvas.isDirty)
    }

    @Test func aSwitchOfModeWaitsForTheAnswers() async throws {
        #expect(await ProjectCloseGuard.mayLeave([]), "no project open: the switch goes on")
        let (_, closeGuard, project, _) = Self.window()
        let decided = Task { await ProjectCloseGuard.mayLeave([closeGuard]) }
        try #require(await QuitCanvasSaveTests.until { closeGuard.asking }, "the question came")
        await closeGuard.answer(.cancel)
        #expect(await decided.value == false, "Avbryt: no switch")
        let again = Task { await ProjectCloseGuard.mayLeave([closeGuard]) }
        try #require(await QuitCanvasSaveTests.until { closeGuard.asking }, "the question came")
        await closeGuard.answer(.closeAnyway)
        #expect(await again.value == true && project.canvas.isDirty)
    }

    /// The project's session (and its window) goes away while its question shows: the switch of
    /// mode or the sign-out waiting for it is told, as Avbryt, and never hangs.
    @Test func aProjectThatGoesAwayWhileItAsksIsAvbrytAndNothingHangs() async throws {
        let server = Server()
        server.status = 500
        var project: Project? = Project(api: server.api)
        var closeGuard: ProjectCloseGuard? = ProjectCloseGuard(projectName: "Roswell", within: 20)
        closeGuard?.session = project
        project?.leaveGuard = closeGuard
        project?.canvas.add(QuitCanvasSaveTests.note("n1"))
        weak var weakGuard = closeGuard
        // As `switchMode` asks: the list is read inside, and nothing here holds the guard.
        let decided = Task { [weak weakGuard] in await ProjectCloseGuard.mayLeave([weakGuard].compactMap { $0 }) }
        try #require(await QuitCanvasSaveTests.until { weakGuard?.asking == true }, "the question came")
        // The window's question is up; the project and its guard go (the session owns the guard).
        closeGuard = nil
        project = nil
        // Waited for at most 10 s here, so that a hang fails the test instead of holding it.
        let resumed = await QuitCleanup.answer(within: 10) { await decided.value == false }
        #expect(resumed == true, "as Avbryt, at once: the switch or the sign-out stops (nil: it hung)")
        // And a question that goes away unanswered (its view left the window) is Avbryt too.
        let (_, other, otherProject, _) = Self.window()
        let again = Task { await ProjectCloseGuard.mayLeave([other]) }
        try #require(await QuitCanvasSaveTests.until { other.asking }, "the question came")
        other.dismissed()
        #expect(await again.value == false && otherProject.canvas.isDirty)
    }

    @Test func theRegisterGivesEveryOpenProjectsQuestion() {
        let register = OpenProjectSessions()
        let (_, closeGuard, project, _) = Self.window()
        register.opened(project)
        let server = Server()
        let withoutWindow = Project(api: server.api)
        register.opened(withoutWindow)
        #expect(register.leaveGuards.count == 1 && register.leaveGuards.first === closeGuard)
    }

    // MARK: The app's side, by the source (the app target has no unit tests)

    /// Every way the app ends a project goes through the gate or the guard, and the ones that
    /// cannot save (the server no longer has the project) are forced past it.
    @Test @concurrent nonisolated func everyWayThatEndsAProjectGoesThroughTheQuestion() async throws {
        let nav = try AppSource.read("App/Sources/Workflow/WorkflowCommands.swift")
        // The sidebar and every `nav.selection = …` in the app (new project, template, palette,
        // notifications, presence, assets, a package, an agent's projects.open).
        #expect(nav.contains("var selection: Project.ID? {\n        get {\n            _ = gate.remarks\n            return gate.shown\n        }\n        set { gate.request(newValue) }\n    }"))
        #expect(nav.contains("let gate = ProjectSelectionGate()"))
        // A trashed or vanished project: at once.
        let trashed = try HitTargetTests.part(of: nav, from: "func projectTrashed(", to: "func openProjectGone(")
        #expect(trashed.contains("gate.force(nil)") && !trashed.contains("selection = nil"))
        let goneStart = try #require(nav.range(of: "func openProjectGone("))
        let gone = String(nav[goneStart.lowerBound...])
        #expect(gone.contains("gate.force(nil)") && !gone.contains("selection = nil"))
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("&& !goneFromServer && !canvas.projectInTrash"), "nothing to save to: never waited for")

        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("nav?.gate.openGuard = session.closeGuard"))

        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        // Another workspace, and the picker drawn again after Avbryt.
        #expect(browser.contains("nav.gate.leave(then: { workspaceId = new }, stay: { workspacePickerEpoch += 1 })"))
        #expect(browser.contains(".id(workspacePickerEpoch)"))
        #expect(!browser.contains("selection: $workspaceId"), "no way to the workspace past the question")
        // An invite that opens its workspace.
        #expect(browser.contains("nav.gate.leave(then: { workspaceId = joined })"))
        // The list of another workspace: the old project's screen has closed already.
        #expect(browser.contains("nav.gate.force(recents.first(in: list.map(\\.id)))"))

        // Signing out: the projects' questions, then the drafts' (one at a time).
        let signOut = try AppSource.read("App/Sources/Support/SignOutQuestion.swift")
        let start = try HitTargetTests.part(of: signOut, from: "func start(_ session: AppSession", to: "private func askAboutDrafts(")
        #expect(start.contains("ProjectCloseGuard.leave(OpenProjectSessions.shared.leaveGuards, then: { [self] in askAboutDrafts(session, then: then) })"))
        #expect(!start.contains("SignOutDrafts.question("), "the drafts' question only after the projects'")

        // A switch of mode: after the paid jobs' question, before anything is stopped or reset.
        let app = try AppSource.read("App/Sources/Session/AppSession.swift")
        let switchMode = try HitTargetTests.part(of: app, from: "func switchMode(to new: AppMode) async {", to: "// MARK: - Local mode")
        let paid = try #require(switchMode.range(of: "QuitController.confirmStoppingHelper("))
        let canvas = try #require(switchMode.range(of: "guard await ProjectCloseGuard.mayLeave(OpenProjectSessions.shared.leaveGuards) else { return }"))
        let reset = try #require(switchMode.range(of: "user = nil"))
        let stop = try #require(switchMode.range(of: "await localServer?.stop()"))
        #expect(paid.lowerBound < canvas.lowerBound && canvas.lowerBound < reset.lowerBound && canvas.lowerBound < stop.lowerBound)

        // An agent's projects.open: told while the user is asked, not kept waiting.
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let open = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {", to: "private func setMode(_ raw: String)")
        let select = try #require(open.range(of: "nav.selection = id"))
        let told = try #require(open.range(of: "if nav.gate.isAsking {\n                    throw AgentAPIError.unprocessable(\"unsaved_canvas\""))
        #expect(select.lowerBound < told.lowerBound)
        #expect(AgentGuide.markdown(baseURL: "http://127.0.0.1:9002").contains("reason `unsaved_canvas`"))

        // The window brings its question forward when another window asked for it.
        let closer = try AppSource.read("App/Sources/Projects/ProjectWindowCloser.swift")
        #expect(closer.contains("closeGuard.present = { [weak window] in\n            window?.makeKeyAndOrderFront(nil)"))
        // The project's view leaves its window while it asks: as Avbryt.
        #expect(closer.contains("ProjectWindowCloser.detach(attached, closeGuard: closeGuard)\n                // The project left its window while its question showed: as Avbryt, so that a\n                // sign-out or a switch of mode waiting for the answer goes on (and stops).\n                closeGuard.dismissed()"))
    }
}
