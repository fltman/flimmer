import Foundation
import Testing
@testable import SparkKit

/// Block export B4: after a switch of mode the project browser's lists are read again from the
/// new side, the old side's list is never shown in between, and what pointed at the old side
/// closes. The read that was on its way when the side changed is held by the test (a gate), never
/// by a delay.
@MainActor
@Suite(.swedish) struct SideProjectListTests {
    /// A read of the list held until the test lets it come back.
    @MainActor final class HeldRead {
        private var continuation: CheckedContinuation<[Project], Never>?
        var isWaiting: Bool { continuation != nil }
        func wait() async -> [Project] { await withCheckedContinuation { continuation = $0 } }
        func answer(_ projects: [Project]) {
            continuation?.resume(returning: projects)
            continuation = nil
        }
    }

    static func project(_ id: String, _ name: String) -> Project {
        Project(id: id, workspaceId: "ws", name: name, description: nil, thumbnailUrl: nil, createdById: "u",
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0), myRole: .editor)
    }

    static let server = [project("s1", "Roswell"), project("s2", "Gangsta bossa")]
    static let mac = [project("m1", "Hemma")]

    /// The browser's read as `ProjectBrowserView.loadProjects` makes it: the side when it begins,
    /// then the list, kept only if the side is still that.
    static func read(_ list: SideProjectList, _ held: HeldRead) async -> Bool {
        let readFor = list.side
        let projects = await held.wait()
        return list.received(projects, readFor: readFor, fromCache: false)
    }

    @Test func aSwitchForgetsTheOldListAndOnlyTheNewSidesIsShown() async throws {
        let list = SideProjectList()
        #expect(list.follow(side: .server, selection: nil, serverReachable: true, serverSignedIn: true) == nil, "the first side is only noted")
        #expect(list.received(Self.server, readFor: .server, fromCache: false))
        #expect(list.projects.map(\.id) == ["s1", "s2"] && list.loaded && list.listedOn == .server)

        // A read of the server's list is on its way when the switch comes.
        let late = HeldRead()
        let lateRead = Task { await Self.read(list, late) }
        try #require(await TestWait.until { late.isWaiting })

        // The API works on this Mac now: the server's list is gone at once, and the browser is loading.
        let change = try #require(list.follow(side: .local, selection: nil, serverReachable: true, serverSignedIn: true))
        #expect(change.from == .server && change.to == .local && change.closes == nil && change.elsewhere == nil)
        #expect(list.projects.isEmpty && !list.loaded && list.listedOn == nil && list.side == .local)

        // The late server list comes back: dropped, nothing of it is shown.
        late.answer(Self.server)
        #expect(await lateRead.value == false)
        #expect(list.projects.isEmpty && !list.loaded && list.listedOn == nil)

        // The new side's list arrives and is the one shown.
        let fresh = HeldRead()
        let freshRead = Task { await Self.read(list, fresh) }
        try #require(await TestWait.until { fresh.isWaiting })
        fresh.answer(Self.mac)
        #expect(await freshRead.value)
        #expect(list.projects.map(\.id) == ["m1"] && list.loaded && list.listedOn == .local)
    }

    /// A selection from the old side is closed; the project that was opening gets B3's line.
    @Test func theOldSidesSelectionClosesWithTheLine() throws {
        let list = SideProjectList()
        list.follow(side: .server, selection: nil, serverReachable: true, serverSignedIn: true)
        list.received(Self.server, readFor: .server, fromCache: false)
        let change = try #require(list.follow(side: .local, selection: "s1", serverReachable: true, serverSignedIn: true))
        #expect(change.closes == "s1")
        #expect(change.elsewhere == ProjectElsewhere(projectId: "s1", projectName: "Roswell", side: .server, offersSwitchBack: true))
        // The same with an offline list: the line alone.
        let offline = SideProjectList()
        offline.follow(side: .server, selection: nil, serverReachable: true, serverSignedIn: true)
        offline.received(Self.server, readFor: .server, fromCache: true)
        #expect(offline.follow(side: .local, selection: "s2", serverReachable: true, serverSignedIn: true)?.elsewhere?.offersSwitchBack == false)
        // Both directions follow the same way.
        let back = SideProjectList()
        back.follow(side: .local, selection: nil, serverReachable: false, serverSignedIn: false)
        back.received(Self.mac, readFor: .local, fromCache: false)
        let reverse = try #require(back.follow(side: .server, selection: "m1", serverReachable: false, serverSignedIn: false))
        #expect(reverse.elsewhere?.side == .local && back.projects.isEmpty && !back.loaded)
    }

    /// The same side again (the helper started again on another port): nothing is forgotten.
    @Test func theSameSideKeepsTheList() {
        let list = SideProjectList()
        list.follow(side: .local, selection: nil, serverReachable: false, serverSignedIn: false)
        list.received(Self.mac, readFor: .local, fromCache: false)
        #expect(list.follow(side: .local, selection: "m1", serverReachable: false, serverSignedIn: false) == nil)
        #expect(list.projects.map(\.id) == ["m1"] && list.loaded)
    }

    /// The app's side, by the source: the browser follows the API's side (on its change), closes
    /// the old side's selection and sheets, is in its loading state, reads again, keeps B3's line;
    /// the navigation's list and the agent's projects.list are the side's.
    @Test @concurrent nonisolated func theBrowserFollowsTheSideAndTheAgentListsIt() async throws {
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        #expect(browser.contains(".onChange(of: session.api.isLocal) {\n            if followSide().switched { Task { await loadWorkspaces() } }\n        }"))
        let follow = try HitTargetTests.part(of: browser, from: "private func followSide() -> (side: AppMode, switched: Bool) {", to: "/// `reopenLast`:")
        for cleared in ["nav.projectIsElsewhere(elsewhere)", "nav.gate.force(nil)", "nav.closeSheetsOfTheOldSide()", "renaming = nil", "missingMediaProject = nil",
                        "rescuing = nil", "orphanedJournals = []", "workspaces = []", "loaded = false", "workspaceId = nil"] {
            #expect(follow.contains(cleared), "\(cleared)")
        }
        #expect(browser.contains("let read = try await session.api.workspaces()\n            guard nav.list.isCurrent(readFor) else { return }"))
        #expect(browser.contains("guard workspaceId == self.workspaceId, nav.list.isCurrent(readFor) else { return }"))
        #expect(browser.contains("if reopenLast, nav.elsewhere == nil, !list.contains(where: { $0.id == nav.selection }) {"), "B3's line is not covered by a reopen")

        let nav = try AppSource.read("App/Sources/Workflow/WorkflowCommands.swift")
        #expect(nav.contains("let list = SideProjectList()") && nav.contains("get { list.projects }") && nav.contains("get { list.loaded }"))
        let sheets = try HitTargetTests.part(of: nav, from: "func closeSheetsOfTheOldSide() {", to: "/// The project belongs to the other side")
        for sheet in ["trashRequest = nil", "packageExportRequest = nil", "trashedNotice = nil", "showNewProject = false", "showTemplates = false",
                      "showSettings = false", "showAnalytics = false", "showAssets = false", "showWorkspaceTrash = false"] {
            #expect(sheets.contains(sheet), "\(sheet)")
        }
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let list = try HitTargetTests.part(of: agent, from: "private func projects() throws -> JSONValue {", to: "\"isOpen\":")
        #expect(list.contains("\"projects\": .array(nav.projects.map { p in"), "projects.list is the navigation's list, the side's")
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("**`projects.list` follows a switch of mode.**"))
    }
}
