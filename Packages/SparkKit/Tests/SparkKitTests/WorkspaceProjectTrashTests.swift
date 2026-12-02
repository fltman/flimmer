import Foundation
import Testing
@testable import SparkKit

/// A whole project in the arbetsyta's trash, as the app asks for it and says it: who is offered
/// it, what the question says (what goes with it, how long it stays, the share links that are
/// revoked for good), the trash list, and the agent API, which only lists.
/// (The server: videoproducer `test/project-trash-db.test.ts`.)
@MainActor
struct WorkspaceProjectTrashTests {
    private func api(_ host: String, _ handler: @escaping StubProtocol.Handler) -> APIClient {
        StubProtocol.setHandler(handler, host: host)
        return APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                         session: StubProtocol.session)
    }

    nonisolated static let previewJSON = #"{"data":{"id":"p1","name":"Filmen","contents":{"stories":3,"scenes":12,"shots":41,"assets":214,"shareLinks":2,"members":3},"revokesShareLinks":2,"trash":{"automaticEmptying":false,"emptiedBy":"server_operator"}}}"#
    nonisolated static let trashedJSON = #"{"id":"p1","name":"Filmen","workspaceId":"w1","deletedAt":"2026-11-16T20:04:00.000Z","deletedById":"u2","deletedByName":"Anna","contents":{"stories":3,"scenes":12,"shots":41,"assets":214,"shareLinks":0,"members":3}}"#

    @Test func onlyTheProjectsOwnerAndTheWorkspacesAdministratorAreOfferedItAndOnlyWhereTheServerHasIt() {
        #expect(ProjectTrashQuestion.offered(projectRole: .owner, workspaceRole: .editor, serverHasProjectTrash: true))
        #expect(ProjectTrashQuestion.offered(projectRole: nil, workspaceRole: .admin, serverHasProjectTrash: true))
        #expect(ProjectTrashQuestion.offered(projectRole: .viewer, workspaceRole: .owner, serverHasProjectTrash: true))
        #expect(!ProjectTrashQuestion.offered(projectRole: .editor, workspaceRole: .editor, serverHasProjectTrash: true))
        #expect(!ProjectTrashQuestion.offered(projectRole: .viewer, workspaceRole: .viewer, serverHasProjectTrash: true))
        #expect(!ProjectTrashQuestion.offered(projectRole: nil, workspaceRole: nil, serverHasProjectTrash: true))
        // An older server answers 404 to the delete: not offered to anyone.
        #expect(!ProjectTrashQuestion.offered(projectRole: .owner, workspaceRole: .owner, serverHasProjectTrash: false))
    }

    @Test(.swedish) func theQuestionSaysWhatGoesWithItHowLongItStaysAndThatTheLinksDoNotComeBack() async throws {
        let client = api("project-trash-preview") { request in
            request.url?.path == "/api/projects/p1/delete-preview" && request.httpMethod == "GET" ? (200, Self.previewJSON) : (404, #"{"error":"Not found"}"#)
        }
        let preview = try await client.projectDeletePreview("p1")
        #expect(ProjectTrashQuestion.title(preview.name) == "Lägg projektet ”Filmen” i papperskorgen?")
        #expect(ProjectTrashQuestion.contents(preview).hasPrefix("Med projektet följer 3 berättelser, 12 scener, 41 shots och 214 tillgångar."))
        #expect(ProjectTrashQuestion.retention(preview).contains("Det ligger kvar tills den som kör servern tömmer papperskorgen: inget raderas automatiskt."))
        let links = try #require(ProjectTrashQuestion.shareLinks(preview))
        #expect(links.hasPrefix("2 delningslänkar dras tillbaka och slutar fungera direkt"))
        #expect(links.contains("De börjar INTE fungera igen när projektet återställs"))

        // One of each, and none: every count is said, the links only when there are any.
        var one = preview
        one.contents = ProjectTrashContents(stories: 1, scenes: 1, shots: 1, assets: 1, shareLinks: 1)
        one.revokesShareLinks = 1
        #expect(one.contents.summary == "1 berättelse, 1 scen, 1 shot och 1 tillgång")
        #expect(ProjectTrashQuestion.shareLinks(one)?.hasPrefix("1 delningslänk dras tillbaka") == true)
        #expect(ProjectTrashQuestion.shareLinks(one)?.contains("Den börjar INTE fungera igen") == true)
        one.revokesShareLinks = 0
        #expect(ProjectTrashQuestion.shareLinks(one) == nil)
        #expect(ProjectTrashContents().summary == "0 berättelser, 0 scener, 0 shots och 0 tillgångar")

        // A server from before the links were revoked and before it said how long: nothing is
        // claimed that it did not say.
        let old = try APIClient.decoder.decode(ProjectDeletePreview.self, from: Data(#"{"id":"p1","name":"Filmen","contents":{"stories":0,"scenes":0,"shots":0,"assets":0,"shareLinks":1,"members":1}}"#.utf8))
        #expect(old.revokesShareLinks == nil && old.trash == nil)
        #expect(ProjectTrashQuestion.shareLinks(old) == "1 delningslänk slutar fungera medan projektet ligger i papperskorgen.")
        #expect(!ProjectTrashQuestion.retention(old).contains("automatiskt"))
        // A server that does empty its trash by itself is not told otherwise.
        var emptied = preview
        emptied.trash = .init(automaticEmptying: true)
        #expect(ProjectTrashQuestion.retention(emptied).contains("tömmer papperskorgen automatiskt"))
        #expect(ProjectTrashQuestion.trashFooter.contains("Inget här raderas automatiskt") && ProjectTrashQuestion.trashFooter.contains("delningslänkarna"))
    }

    @Test(.swedish) func puttingItThereListingTheTrashAndRestoringAreTheServersRoutes() async throws {
        let calls = Calls()
        let client = api("project-trash-routes") { request in
            let call = "\(request.httpMethod ?? "") \(request.url?.path ?? "")"
            calls.add(call)
            switch call {
            case "DELETE /api/projects/p1": return (200, #"{"data":\#(Self.trashedJSON.dropLast()),"revokedShareLinks":2}}"#)
            case "GET /api/workspaces/w1/trash/projects": return (200, #"{"data":[\#(Self.trashedJSON)]}"#)
            case "POST /api/projects/p1/restore": return (200, #"{"data":{"id":"p1","name":"Filmen","contents":{"stories":3,"scenes":12,"shots":41,"assets":214,"shareLinks":0,"members":3}}}"#)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }
        let trashed = try await client.trashProject("p1")
        #expect(trashed.revokedShareLinks == 2 && trashed.deletedByName == "Anna" && trashed.contents.shareLinks == 0)
        let list = try await client.trashedProjects(workspaceId: "w1")
        #expect(list.map(\.id) == ["p1"] && list[0].revokedShareLinks == nil)
        let detail = list[0].detail(timeZone: TimeZone(identifier: "Europe/Stockholm")!)
        #expect(detail.hasPrefix("Anna · 16 nov. 2026 21:04 · 3 berättelser, 12 scener, 41 shots och 214 tillgångar"), "\(detail)")
        var nameless = list[0]
        nameless.deletedByName = nil
        #expect(nameless.detail().hasPrefix("okänt vem · "))
        try await client.restoreProject("p1")
        #expect(calls.all == ["DELETE /api/projects/p1", "GET /api/workspaces/w1/trash/projects", "POST /api/projects/p1/restore"])
    }

    @Test func theAgentAPIListsTheProjectsInTheTrashAndHasNoOperationThatPutsOneThereOrTakesOneOut() async throws {
        let client = api("project-trash-agent") { request in
            switch request.url?.path {
            case "/api/projects/p1/trash": return (200, #"{"data":{"stories":[],"scenes":[],"shots":[]}}"#)
            case "/api/workspaces/w1/trash/projects": return (200, #"{"data":[\#(Self.trashedJSON)]}"#)
            default: return (404, #"{"error":"Not found"}"#)
            }
        }
        let listed = try await AgentTrashOperations.list(projectId: "p1", workspaceId: "w1", api: client)
        guard case .array(let projects)? = listed["projects"], let project = projects.first else { Issue.record("no projects"); return }
        #expect(project["id"]?.stringValue == "p1" && project["name"]?.stringValue == "Filmen" && project["deletedByName"]?.stringValue == "Anna")
        #expect(project["contents"]?["shots"] == .number(41))
        // Who by id, and the workspace's id, are not passed on: what is listed is what is said.
        guard case .object(let fields) = project else { Issue.record("not an object"); return }
        #expect(Set(fields.keys) == ["id", "name", "deletedAt", "deletedByName", "contents"])
        // A server without that trash (404), or one that refuses: the rest of the list still answers.
        let without = try await AgentTrashOperations.list(projectId: "p1", workspaceId: "other", api: client)
        #expect(without["projects"] == .array([]))
        #expect(AgentOperations.projectRemovals().isEmpty)
    }

    // The app has no unit-test target: these read its sources.
    @Test @concurrent nonisolated func theAppOffersItInTheListsMenuAndTheProjectsMenuAsksFirstAndHasTheTrashSheet() async throws {
        let browser = try HitTargetTests.source("Projects/ProjectBrowserView.swift")
        #expect(browser.contains("if nav.offersTrash(project) {"))
        #expect(browser.contains(".accessibilityIdentifier(\"project.trash.\\(project.id)\")"))
        #expect(browser.contains(".accessibilityIdentifier(\"browser.workspaceTrash\")"))
        #expect(browser.contains(".appSheet(item: $nav.trashRequest) { project in"))
        let screen = try HitTargetTests.source("Projects/ProjectScreen.swift")
        #expect(screen.contains("if let nav, nav.offersTrash(project) {"))
        #expect(screen.contains(".accessibilityIdentifier(\"project.toolsMenu.trash\")"))
        let views = try HitTargetTests.source("Projects/WorkspaceTrashViews.swift")
        for id in ["projectTrash.title", "projectTrash.contents", "projectTrash.shareLinks", "projectTrash.retention", "projectTrash.loading",
                   "projectTrash.error", "projectTrash.cancel", "projectTrash.confirm", "workspaceTrash.footer"] {
            #expect(views.contains("\"\(id)\""), "\(id)")
        }
        #expect(views.contains("workspaceTrash.restore.\\(project.id)") && views.contains("workspaceTrash.row.\\(project.id)"))
        // Nothing is confirmed before the server's count is read, and Return never confirms.
        #expect(views.contains(".disabled(preview == nil || working)"))
        let question = try HitTargetTests.part(of: views, from: "struct ProjectTrashQuestionSheet", to: "struct WorkspaceTrashSheet")
        #expect(!question.contains(".keyboardShortcut(.defaultAction)"))
        // The app's trash has no way to empty it.
        let trash = try HitTargetTests.part(of: views, from: "struct WorkspaceTrashSheet", to: "private func load()")
        #expect(!trash.contains("Töm") && !trash.contains("role: .destructive"))
        #expect(IdentifierContainerRule.findings(in: views).isEmpty, "\(IdentifierContainerRule.findings(in: views))")
    }

    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ call: String) { lock.withLock { list.append(call) } }
        var all: [String] { lock.withLock { list } }
    }
}
