import Foundation
import Testing
@testable import SparkKit

/// What the fifth pass on screen found (2026-11-17), as rules that can be tested without a window.
@Suite struct PassFiveFixesTests {
    // MARK: (a) An injected Debug catalog's models count as available

    @Test func modelsOfAnInjectedCatalogCountAsAvailableWhateverTheWorkspacesKeysSay() {
        let noKeys: [String: String?] = ["fal": nil, "openai": nil]
        // The trial server has no keys: the ordinary answer blocks the send button…
        #expect(GenerationAvailability.evaluate(modelProvider: "fal", hasModels: true, apiKeys: noKeys) == .noKeys)
        #expect(GenerationAvailability.evaluate(modelProvider: "fal", hasModels: true, apiKeys: ["openai": "sk-…"]) == .missingKey(.fal))
        // …but an injected catalog's models are not the workspace's: they are available.
        #expect(GenerationAvailability.evaluate(modelProvider: "fal", hasModels: true, apiKeys: noKeys, catalogInjected: true) == .ready)
        #expect(GenerationAvailability.evaluate(modelProvider: "fal-video", hasModels: true, apiKeys: [:], catalogInjected: true) == .ready)
        // An injected catalog that is EMPTY (a file that could not be read) still offers nothing.
        #expect(GenerationAvailability.evaluate(modelProvider: nil, hasModels: false, apiKeys: noKeys, catalogInjected: true) == .noModels)
        // Under `swift test` no catalog is injected.
        #expect(!GenerationAvailability.catalogIsInjected)
    }

    @Test @concurrent nonisolated func thePromptBarAsksTheRuleWithTheSwitchAndNothingCanBeSentAllTheSame() async throws {
        let model = try HitTargetTests.source("Generation/PromptBarModel.swift")
        #expect(model.components(separatedBy: "catalogInjected: GenerationAvailability.catalogIsInjected").count - 1 == 2, "image and video")
        let bar = try HitTargetTests.source("Generation/PromptBar.swift")
        #expect(bar.contains("catalogInjected: GenerationAvailability.catalogIsInjected).isReady"))
        #if DEBUG
        // The stop that makes this safe is unchanged: every request that starts paid work is stopped before it is built.
        #expect(DebugModelCatalog.stops(method: "POST", path: "/api/ai/generate", on: true))
        #expect(DebugModelCatalog.stops(method: "POST", path: "/api/ai/generate-video", on: true))
        #endif
    }

    // MARK: (b) Sentences that were cut off

    @Test @concurrent nonisolated func theFailedGenerationsRowAndTheLinkedEditorsSentenceMayWrap() async throws {
        let bar = try HitTargetTests.source("Generation/PromptBar.swift")
        #expect(bar.contains(".lineLimit(job.status.isFailure ? 4 : 1)"))
        #expect(bar.contains(".frame(maxWidth: job.status.isFailure ? 520 : 260, alignment: .leading)"))
        let screen = try HitTargetTests.source("Projects/ProjectScreen.swift")
        // The window's subtitle is one line: the linked editors' sentences are no longer in it…
        let subtitle = try HitTargetTests.part(of: screen, from: ".navigationSubtitle(", to: ".alert(GLTFFile.refusalTitle")
        #expect(!subtitle.contains("glimmer.message") && !subtitle.contains("jammer.message"))
        // …they are a notice, whole.
        #expect(screen.contains("LinkedEditMessageNotice(message: Self.linkMessage(session), kind: Self.linkMessageKind(session), closed: $closedLinkMessage)"))
        let notice = try HitTargetTests.source("ProductionTools/LinkedEditMessageNotice.swift")
        #expect(notice.contains(".fixedSize(horizontal: false, vertical: true)") && !notice.contains(".lineLimit("))
        #expect(notice.contains("identifier: \"project.linkedEdit.dismiss\""))
    }

    // MARK: (c) Inställningar › Arbetssätt shows the mode the app is in

    @Test @concurrent nonisolated func aLaunchThatNamesAServerIsInServerModeAndNoModeShowsNeitherAsChosen() async throws {
        let session = try HitTargetTests.source("Session/AppSession.swift")
        let withAccount = try HitTargetTests.part(of: session, from: "if let uiTest = UITestLaunch.current {", to: "// `-uiTestServer <url>` WITHOUT an account")
        #expect(withAccount.contains("mode = .server") && withAccount.contains("Self.current = self"))
        let withoutAccount = try HitTargetTests.part(of: session, from: "if let server = UITestLaunch.server {", to: "let stored = UserDefaults.standard.string(forKey: Self.serverKey)")
        #expect(withoutAccount.contains("mode = .server") && withoutAccount.contains("Self.current = self"))
        let pane = try HitTargetTests.source("Settings/ModeSettingsPane.swift")
        #expect(!pane.contains("session.mode ?? .local"), "no mode is not \"this Mac\"")
        #expect(pane.contains("Binding<AppMode?>(get: { session.mode }"))
        // What the agent API says for the same states.
        #expect(AppMode.statusField(.server) == "server" && AppMode.statusField(nil) == .null)
    }

    // MARK: (d) A reader of the workspace is shown what the role may do

    @Test func aReaderOfTheWorkspaceIsNotOfferedNewProjectOrTheKeyBox() {
        #expect(!WorkspaceAccess.canCreateProjects(role: .viewer))
        for role: WorkspaceRole? in [.owner, .admin, .editor, nil] { #expect(WorkspaceAccess.canCreateProjects(role: role), "\(String(describing: role))") }
        #expect(WorkspaceAccess.startOffer(role: .viewer) == .init(newProject: false, keyNotice: false, readerNote: true))
        #expect(WorkspaceAccess.startOffer(role: .editor) == .init(newProject: true, keyNotice: true, readerNote: false))
        #expect(WorkspaceAccess.startOffer(role: nil) == .init(newProject: true, keyNotice: true, readerNote: false))
        // And a reader may not manage keys, as before.
        let workspace = Workspace(id: "w", name: "W", slug: "w", ownerId: "someone", role: .viewer)
        #expect(WorkspaceAccess.canManage(workspace: workspace, userId: "me") == false)
    }

    @Test @concurrent nonisolated func theStartPageTheToolbarAndTheMenuFollowTheRole() async throws {
        let page = try HitTargetTests.source("Projects/StartPage.swift")
        #expect(page.components(separatedBy: "if offer.newProject {").count - 1 == 2, "with projects and without")
        #expect(page.contains("if offer.keyNotice, hasAPIKey == false { apiKeyNotice(compact: true) }"))
        #expect(page.contains("if offer.keyNotice, hasAPIKey != true { apiKeyNotice(compact: false) }"))
        #expect(page.contains(".accessibilityIdentifier(\"start.readerNote\")"))
        let browser = try HitTargetTests.source("Projects/ProjectBrowserView.swift")
        #expect(browser.contains("offer: WorkspaceAccess.startOffer(role: workspace?.role)"))
        #expect(browser.contains(".disabled(workspaceId == nil || !canCreateProjects)"))
        #expect(browser.contains("case .newProject: if canCreateProjects { nav.showNewProject = true }"))
        // The menu bar's Nytt projekt asks the registry, with the reader's reason.
        let commands = try HitTargetTests.source("Workflow/CommandCenter.swift")
        #expect(commands.contains("canCreateProjects: browser?.canCreateProjects ?? true"))
        #expect(CommandRegistry.availability(.newProject, in: CommandState(hasWorkspace: true, canCreateProjects: false)) == .off(.cannotCreateProjects))
    }

    // MARK: (e) projects.open for a project in another workspace

    @Test func openingAProjectInAnotherWorkspaceIs409WithTheWorkspaceNotA404() {
        let refusal = AgentAPIError.projectInOtherWorkspace(id: "p1", workspaceId: "w2", workspaceName: "Pass5 prov")
        #expect(refusal.status == 409 && refusal.code == .notAvailable && refusal.reason == "other_workspace")
        #expect(refusal.message.contains("Pass5 prov") && refusal.message.contains("does not switch workspace"))
        #expect(refusal.json["error"]?["reason"] == "other_workspace" && refusal.json["error"]?["code"] == "not_available")
        #expect(refusal.json["workspace"] == .object(["id": "w2", "name": "Pass5 prov"]))
        // A workspace whose name is not known is named by its id.
        let unnamed = AgentAPIError.projectInOtherWorkspace(id: "p1", workspaceId: "w2", workspaceName: nil)
        #expect(unnamed.json["workspace"] == .object(["id": "w2", "name": .null]) && unnamed.message.contains("w2"))
        // A project nobody can reach is still 404, and a list that is not read yet still 409 `projects_loading`.
        #expect(AgentAPIError.projectLookup(id: "x", known: ["a"], listLoaded: true)?.status == 404)
        #expect(AgentAPIError.projectLookup(id: "x", known: [], listLoaded: false)?.reason == "projects_loading")
    }

    @Test @concurrent nonisolated func theAppAsksTheServerForTheProjectAndNeverSwitchesWorkspace() async throws {
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        let open = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {", to: "private func setMode(_ raw: String)")
        #expect(open.contains("refusal.code == .notFound, let app, let found = try? await app.api.project(id)"))
        #expect(open.contains("throw AgentAPIError.projectInOtherWorkspace(id: id, workspaceId: found.workspaceId, workspaceName: name)"))
        // The refusal comes before anything is selected, and no workspace is ever set from here.
        let refusal = try #require(open.range(of: "AgentAPIError.projectInOtherWorkspace(")), select = try #require(open.range(of: "nav.selection = id"))
        #expect(refusal.lowerBound < select.lowerBound)
        #expect(!open.contains("selectWorkspace") && !open.contains("workspaceId ="))
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("`other_workspace`") && guide.contains("does not switch workspace for an agent"))
    }

    // MARK: (f) "Begärt av" is carried per project

    @MainActor @Test func theRequestedByNoticeIsShownOnlyInTheProjectTheChangeWasMadeIn() {
        let book = SiblingRequestBook()
        book.add(SiblingRequest(sibling: "jammer", operation: "canvas.addNote", text: "En lapp lades till på canvasen."), project: "p1")
        #expect(!book.notices(for: "p1").isEmpty && book.notices(for: "p1").total == 1)
        #expect(book.notices(for: "p2").isEmpty, "another project says nothing")
        #expect(book.projectsWithNotices == ["p1"])
        book.add(SiblingRequest(sibling: "glimmer", operation: "tracks.add", text: "Ett spår lades till."), project: "p2")
        // Closing one project's notice leaves the other's.
        book.notices(for: "p1").dismiss()
        #expect(book.notices(for: "p1").isEmpty && book.notices(for: "p2").total == 1)
        #expect(book.projectsWithNotices == ["p2"])
    }

    @MainActor @Test func theNoticesAreKeptPerProjectBetweenRuns() throws {
        let folder = TestTemp.folder("sibling-requests-by-project")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("SiblingRequestsByProject.json")
        let legacy = folder.appendingPathComponent("SiblingRequests.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The version before kept ONE notice without a project: it cannot be shown in the right one, so it goes.
        try Data(#"{"requests":[{"id":"6F1B7A0E-0000-4000-8000-000000000001","sibling":"jammer","operation":"canvas.addNote","text":"x"}],"total":1}"#.utf8).write(to: legacy)
        let first = SiblingRequestBook(file: file, legacyFile: legacy)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(first.projectsWithNotices.isEmpty && !FileManager.default.fileExists(atPath: file.path), "nothing is written by looking")
        first.add(SiblingRequest(sibling: "jammer", operation: "canvas.addNote", text: "En lapp lades till på canvasen."), project: "p1")
        first.add(SiblingRequest(sibling: "jammer", operation: "tracks.add", text: "Ett spår lades till."), project: "p1")
        first.add(SiblingRequest(sibling: "glimmer", operation: "canvas.updateNode", text: "En nod ändrades."), project: "p2")

        // Flimmer is started again: each project has its own, and a third has none.
        let second = SiblingRequestBook(file: file)
        #expect(second.notices(for: "p1").total == 2 && second.notices(for: "p1").requests.map(\.operation) == ["canvas.addNote", "tracks.add"])
        #expect(second.notices(for: "p2").total == 1 && second.notices(for: "p2").requests.first?.sibling == "glimmer")
        #expect(second.notices(for: "p3").isEmpty)
        // Closed in p1: p1 leaves the file, p2 stays.
        second.notices(for: "p1").dismiss()
        let third = SiblingRequestBook(file: file)
        #expect(third.projectsWithNotices == ["p2"])
        // The last one closed: the file is gone.
        third.notices(for: "p2").dismiss()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // A broken file is nothing, not a crash.
        try Data("not json".utf8).write(to: file)
        #expect(SiblingRequestBook(file: file).projectsWithNotices.isEmpty)
    }

    @Test @concurrent nonisolated func theAppFilesARequestUnderTheOpenProject() async throws {
        let agent = try HitTargetTests.source("Agent/AgentController.swift")
        #expect(agent.contains("guard let projectId = project?.projectId else { return }"))
        // The one place a notice is filed (`notice(_:operation:sibling:projectId:)`), under the project it is for.
        #expect(agent.contains("siblingRequests.add(SiblingRequest(sibling: sibling, operation: operation, text: text), project: projectId)"))
    }
}
