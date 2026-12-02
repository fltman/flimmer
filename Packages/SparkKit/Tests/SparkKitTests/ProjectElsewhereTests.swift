import Foundation
import Observation
import Testing
@testable import SparkKit

/// Block export B3: when the account comes after the switch to Work on This Mac and the project is
/// from the server's list, the window opens nothing (no generic "Projektet kunde inte öppnas"):
/// the project closes and the list says "Projektet finns på servern, inte på den här Macen." with
/// "Byt tillbaka till servern" when the app knows that can work. The account comes when the test
/// gives it (B2's `SignedInAccountWait`), never after a delay.
@MainActor
@Suite(.swedish, .temporaryFolders) struct ProjectElsewhereTests {
    /// The app as the project screen reads it: the account, and the side its API works on. The
    /// helper's coming sets both at once (`AppSession.apply(.running)`: the API, then the user).
    @MainActor @Observable final class App {
        var userId: String?
        var workingOn: AppMode
        init(userId: String?, workingOn: AppMode) {
            self.userId = userId
            self.workingOn = workingOn
        }
    }

    enum Opened { case nothing, elsewhere(ProjectElsewhere), journal(CanvasJournal) }

    /// The project screen's opening, in small (`ProjectScreen.open`): the account, then the side,
    /// then the journal as `ProjectSession` makes it.
    static func open(_ wait: SignedInAccountWait, _ app: App, listedOn: AppMode?, serverReachable: Bool = true,
                     serverSignedIn: Bool = true, journals: CanvasJournals) async -> Opened {
        guard let userId = await wait.userId({ app.userId }) else { return .nothing }
        if let elsewhere = ProjectElsewhere.check(projectId: "p1", projectName: "Roswell", listedOn: listedOn, workingOn: app.workingOn,
                                                  serverReachable: serverReachable, serverSignedIn: serverSignedIn) {
            return .elsewhere(elsewhere)
        }
        return .journal(journals.journal(for: DraftOwner(userId: userId, workspaceId: "ws-1", projectId: "p1"), projectName: "Roswell"))
    }

    static let local = DraftOwner(userId: "user-local", workspaceId: "ws-1", projectId: "p1")

    /// Opened from the server's list in the switch's window of time: it waits; the helper signs
    /// the user in; the project is on the server, so nothing opens and the line says where it is,
    /// with the way back.
    @Test func aServerProjectOpensNothingOnceTheAccountOnThisMacHasCome() async throws {
        let app = App(userId: nil, workingOn: .server)   // the switch has cleared the user; the API is still the server's
        let wait = SignedInAccountWait(showAfter: .milliseconds(1))
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let opening = Task { await Self.open(wait, app, listedOn: .server, journals: journals) }
        try #require(await TestWait.until { wait.isShown })
        // The gate: the helper is up, and has signed the user in.
        app.workingOn = .local
        app.userId = "user-local"
        guard case .elsewhere(let notice) = await opening.value else {
            Issue.record("the window opened the server's project on this Mac")
            return
        }
        #expect(notice == ProjectElsewhere(projectId: "p1", projectName: "Roswell", side: .server, offersSwitchBack: true))
        #expect(notice.message == "Projektet finns på servern, inte på den här Macen." && notice.switchBackTitle == "Byt tillbaka till servern")
        #expect(journals.liveJournal(for: Self.local) == nil, "nothing was opened: no session, no journal")
    }

    /// A project from the list of the side the app works on opens as before, with its journal.
    @Test func aProjectFromThisSidesListOpens() async throws {
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        guard case .journal(let journal) = await Self.open(SignedInAccountWait(), App(userId: "user-local", workingOn: .local),
                                                          listedOn: .local, journals: journals) else {
            Issue.record("not opened")
            return
        }
        #expect(journal.owner == Self.local)
        // Where it was listed is not known (no list yet): opened as before.
        #expect(ProjectElsewhere.check(projectId: "p1", projectName: "R", listedOn: nil, workingOn: .local, serverReachable: true, serverSignedIn: true) == nil)
    }

    /// The button only when the app knows the server can take the user back.
    @Test func theWayBackOnlyWhenTheServerIsKnownReachableAndSignedIn() {
        func back(_ reachable: Bool, _ signedIn: Bool) -> Bool? {
            ProjectElsewhere.check(projectId: "p1", projectName: "Roswell", listedOn: .server, workingOn: .local,
                                   serverReachable: reachable, serverSignedIn: signedIn)?.offersSwitchBack
        }
        #expect(back(true, true) == true)
        #expect(back(false, true) == false, "the server did not answer the list, or had a problem: the line alone")
        #expect(back(true, false) == false, "not signed in there: the line alone")
        #expect(back(false, false) == false)
        // The reverse (not reached today: the switch to a server leaves the signed-in phase at once).
        let reverse = ProjectElsewhere.check(projectId: "p1", projectName: "Roswell", listedOn: .local, workingOn: .server,
                                             serverReachable: false, serverSignedIn: false)
        #expect(reverse?.side == .local && reverse?.offersSwitchBack == true)
        #expect(reverse?.message == "Projektet finns på den här Macen, inte på servern." && reverse?.switchBackTitle == "Byt tillbaka till den här Macen")
    }

    @Test func theAgentIsTold409() {
        let server = ProjectElsewhere(projectId: "p1", projectName: "Roswell", side: .server, offersSwitchBack: false).agentError
        #expect(server.code == .notAvailable && server.status == 409 && server.reason == "project_on_server")
        let mac = ProjectElsewhere(projectId: "p1", projectName: "Roswell", side: .local, offersSwitchBack: true).agentError
        #expect(mac.code == .notAvailable && mac.reason == "project_on_this_mac")
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("**`projects.open` says when a project is on the other side after a switch of\n  mode.**") && guide.contains("reason `project_on_server`"))
    }

    @Test func theLineHasBothLanguages() {
        let notice = ProjectElsewhere(projectId: "p1", projectName: "Roswell", side: .server, offersSwitchBack: true)
        let reverse = ProjectElsewhere(projectId: "p1", projectName: "Roswell", side: .local, offersSwitchBack: true)
        let en = Localization.$override.withValue(.english) { (notice.message, notice.switchBackTitle, reverse.message, reverse.switchBackTitle) }
        #expect(en.0 == "The project is on the server, not on this Mac." && en.1 == "Switch Back to the Server")
        #expect(en.2 == "The project is on this Mac, not on the server." && en.3 == "Switch Back to This Mac")
    }

    /// The app's side, by the source.
    @Test @concurrent nonisolated func theAppOpensNothingAndOffersTheWayBack() async throws {
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let open = try HitTargetTests.part(of: screen, from: "private func open() async {", to: "await session.run()")
        let account = try #require(open.range(of: "guard let userId = await account.userId({ app.user?.id }) else { return }"))
        let check = try #require(open.range(of: "if let elsewhere = ProjectElsewhere.check(projectId: project.id, projectName: project.name, listedOn: nav?.projectsListedOn,"))
        let closes = try #require(open.range(of: "nav?.projectIsElsewhere(elsewhere)\n            return\n        }"))
        let api = try #require(open.range(of: "let api = app.api"))
        #expect(account.upperBound < check.lowerBound && closes.upperBound < api.lowerBound, "after the account, before anything is read")
        #expect(open.contains("serverReachable: nav?.projectsFromCache == false && app.serverLeft?.reachable == true,\n                                                  serverSignedIn: app.serverLeft?.signedIn == true)"))

        let nav = try AppSource.read("App/Sources/Workflow/WorkflowCommands.swift")
        #expect(nav.contains("func projectIsElsewhere(_ notice: ProjectElsewhere) {\n        elsewhere = notice\n        gate.force(nil)\n    }"))
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        // The side of the API that reads the list.
        let listed = try #require(browser.range(of: "let (readFor, switched) = followSide()"))
        let read = try #require(browser.range(of: "let result = try await session.api.projectsOrCached(in: workspaceId, userId: session.user?.id)"))
        #expect(listed.upperBound < read.lowerBound, "the side of the API that reads the list")
        #expect(browser.contains("nav.list.received(list, readFor: readFor, fromCache: result.isOffline)"))
        #expect(nav.contains("var projectsListedOn: AppMode? { list.listedOn }\n    var projectsFromCache: Bool { list.fromCache }"))
        #expect(browser.contains("Task { await session.switchMode(to: elsewhere.side) }"), "the app's own switch of mode")
        let views = try AppSource.read("App/Sources/Projects/CanvasJournalViews.swift")
        #expect(views.contains("if notice.offersSwitchBack {\n                // action: sheets.projektlistanBytTillbaka\n                Button(notice.switchBackTitle, action: switchBack)"))

        let session = try AppSource.read("App/Sources/Session/AppSession.swift")
        let switchMode = try HitTargetTests.part(of: session, from: "func switchMode(to new: AppMode) async {", to: "// MARK: - Local mode")
        let known = try #require(switchMode.range(of: "serverLeft = mode == .server ? (signedIn: phase == .signedIn && user != nil, reachable: serverProblem == nil) : nil"))
        let cleared = try #require(switchMode.range(of: "lastError = nil"))
        #expect(known.upperBound < cleared.lowerBound, "read before the switch clears it")

        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let agentOpen = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {", to: "private func setMode(_ raw: String)")
        let told = try #require(agentOpen.range(of: "throw elsewhere.agentError\n            }"))
        let select = try #require(agentOpen.range(of: "nav.selection = id"))
        #expect(told.upperBound < select.lowerBound)
        #expect(agentOpen.contains("if let elsewhere = nav.elsewhere, elsewhere.projectId == id { throw elsewhere.agentError }"))
    }
}
