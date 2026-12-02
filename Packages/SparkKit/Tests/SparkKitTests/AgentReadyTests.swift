import Foundation
import Testing
@testable import SparkKit

/// Block agentready, fixes 1–3: an agent step answers when its work has landed, so the next step
/// sees it. Each test sends the step and, at once, the next one, with the server's answers held
/// on gates (HeldStubProtocol), never a time: the next step sees the landed state. The app has
/// no unit-test target, so each fix is its SparkKit half, run here against a fake server, and a
/// source check that the app goes through it (as CanvasMediaRefusalTests does).
@MainActor
@Suite(.serialized) struct AgentReadyTests {
    nonisolated static let iso = "2026-11-28T10:00:00.000Z"

    nonisolated static func projectRow(_ id: String, _ name: String) -> String {
        #"{"id":"\#(id)","workspaceId":"w1","name":"\#(name)","createdById":"u1","createdAt":"\#(iso)","updatedAt":"\#(iso)","myRole":"owner"}"#
    }

    static func packageFile(_ name: String) throws -> URL {
        let dir = TestTemp.folder(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("p.flimmerproject")
        try Data("PK not really a package".utf8).write(to: file)
        return file
    }

    /// The import's server: the package is taken and the job is done at once with the new
    /// project `p-new`; the project list has it, and its answer waits for the gate `"list"`.
    static func importServer(_ host: String) -> HeldStubProtocol.Server {
        HeldStubProtocol.serve(host) { request, _ in
            let path = request.url?.path() ?? ""
            let own = request.value(forHTTPHeaderField: "X-Flimmer-Package-Job") ?? "pkg_server"
            if request.httpMethod == "POST", path == "/api/projects/import-package" {
                return .init(202, #"{"data":{"job":{"id":"\#(own)","kind":"package_import","status":"done","progress":1,"result":{"projectId":"p-new","name":"Ny","ignoredFields":[]}}}}"#)
            }
            if request.httpMethod == "GET", path == "/api/workspaces/w1/projects" {
                return .init(200, #"{"data":[\#(projectRow("p-old", "Gammal")),\#(projectRow("p-new", "Ny"))]}"#, hold: "list")
            }
            return .init(404, #"{"error":"no","code":"not_found"}"#)
        }
    }

    // MARK: Fix 1: project.importPackage, then projects.list / projects.open

    @Test func anImportIsDoneOnlyWhenTheListHasTheNewProject() async throws {
        let file = try Self.packageFile("agentready-import")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let server = Self.importServer("agentready-import")
        let api = server.api
        // The browser's list, read from the server side before the import.
        let list = SideProjectList()
        list.follow(side: .server, selection: nil, serverReachable: true, serverSignedIn: true)
        list.received([], readFor: .server, fromCache: false)
        let jobs = AgentJobRegistry()

        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        let listing = ImportedProjectListing()
        // As `AgentController.importPackage`: the browser's reload, then whether the list has it.
        listing.follow(transfer, reload: {
            if let read = try? await api.projects(in: "w1") { list.received(read, readFor: .server, fromCache: false) }
        }, listed: { id in list.projects.contains { $0.id == id } })
        transfer.importPackage(api: api, file: file, workspaceId: "w1", summary: nil, local: false)
        let job = jobs.startPackageTransfer(transfer, kind: "projectImport", listing: listing)

        // The server has made the project, and the list is being read again (its answer held).
        await TestWait.until { transfer.state == .imported(projectId: "p-new", name: "Ny", ignoredFields: []) }
        await TestWait.until { server.calls.contains("GET /api/workspaces/w1/projects") }
        // The agent asks: the job is not done, because projects.list would not have it yet.
        #expect(jobs.job(job.id)?.status == .running, "done before the list has the project")
        #expect(!list.projects.contains { $0.id == "p-new" })

        server.release("list")
        await TestWait.until { jobs.job(job.id)?.status == .done }
        // The next step, at once: projects.list has it, so projects.open finds it.
        #expect(list.projects.contains { $0.id == "p-new" }, "projects.list right after done: \(list.projects.map(\.id))")
        #expect(jobs.job(job.id)?.result?["listed"] == .bool(true))
        #expect(jobs.job(job.id)?.result?["projectId"] == .string("p-new"))
    }

    /// What main did (the job followed the transfer alone): done while the list lacked the project.
    @Test func withoutTheListingTheJobWasDoneBeforeTheList() async throws {
        let file = try Self.packageFile("agentready-import-before")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let server = Self.importServer("agentready-import-before")
        let list = SideProjectList()
        let jobs = AgentJobRegistry()
        let transfer = ProjectPackageTransfer()
        transfer.pollInterval = .milliseconds(1)
        transfer.importPackage(api: server.api, file: file, workspaceId: "w1", summary: nil, local: false)
        let job = jobs.startPackageTransfer(transfer, kind: "projectImport")
        await TestWait.until { jobs.job(job.id)?.status == .done }
        #expect(!list.projects.contains { $0.id == "p-new" }, "the old way: done, and the list does not have it")
        #expect(jobs.job(job.id)?.result?["listed"] == nil)
    }

    /// A list that could not be read again ends the wait, said in the result: never a job that waits for ever.
    @Test func aListThatCannotBeReadIsSaidInTheResult() async throws {
        let listing = ImportedProjectListing()
        #expect(AgentJobRegistry.update(for: .imported(projectId: "p", name: "N", ignoredFields: []), overall: nil, listing: listing.state).status == .running)
        listing.begin()
        #expect(AgentJobRegistry.update(for: .imported(projectId: "p", name: "N", ignoredFields: []), overall: nil, listing: listing.state).status == .running)
        listing.end(listed: false)
        let done = AgentJobRegistry.update(for: .imported(projectId: "p", name: "N", ignoredFields: []), overall: nil, listing: listing.state)
        #expect(done.status == .done && done.result?["listed"] == .bool(false))
    }

    @Test @concurrent nonisolated func theAppsImportWaitsForTheBrowsersReload() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let body = try #require(AppSource.body(of: "private func importPackage(", in: controller))
        #expect(body.contains("ImportedProjectListing()") && body.contains("listing.follow(transfer, reload:"))
        #expect(body.contains("startPackageTransfer(transfer, kind: \"projectImport\", listing: listing)"))
        #expect(!body.contains("projectListChanged"), "the counter the browser watched is not the import's signal")
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        #expect(browser.contains("reload: { await loadProjects(reopenLast: false) }"))
    }

    // MARK: Fix 2: projects.open, then shots.*, generate.queue, canvas.get

    static func structureServer(_ host: String, fake: FakeShotServer) -> HeldStubProtocol.Server {
        HeldStubProtocol.serve(host) { request, _ in
            let (status, body) = fake.handle(request)
            let path = request.url?.path() ?? ""
            return .init(status, body, hold: path.hasPrefix("/api/scenes/") ? "shots" : nil)
        }
    }

    @Test func theOpenWaitsForTheShotsNotOnlyTheProject() async throws {
        let fake = FakeShotServer()
        fake.seed("s1", scene: "sc1", order: 0)
        let server = Self.structureServer("agentready-open", fake: fake)
        let store = ProjectStore(api: server.api, projectId: "p1")
        let readiness = SessionReadiness()
        for load in SessionReadiness.Load.allCases where load != .structure { readiness.done(load) }
        // As `ProjectSession.run`: the structure is one of the tracked loads.
        let loading = Task { await readiness.track(.structure) { await store.load() } }
        var answered = false
        // As `projects.open` (`readySession`), followed at once by shots.list.
        let open = Task { () throws -> [String] in
            try await readiness.wait()
            answered = true
            return store.scenes.flatMap { store.shots(in: $0.id) }.map(\.id)
        }
        // The project is there, its shots are not: the old wait (`store.project != nil`) answered here.
        await TestWait.until { store.project != nil }
        await TestWait.until { server.calls.contains { $0.hasPrefix("GET /api/scenes/") } }
        #expect(store.shots(in: "sc1").isEmpty)
        #expect(!answered, "projects.open answered before the shots were read")
        server.release("shots")
        let next = try await open.value
        #expect(next == ["s1"], "the next step sees the shots: \(next)")
        await loading.value
    }

    @Test func atTheLimitTheOpenFailsLoudlyWithWhatIsLoading() async {
        let readiness = SessionReadiness()
        readiness.done(.canvas)
        readiness.done(.library)
        do {
            try await readiness.wait(limit: .zero)
            Issue.record("a quiet success while it loads")
        } catch {
            #expect(error.code == .notAvailable && error.status == 409 && error.reason == "not_ready")
            guard case .array(let names)? = error.extra["notReady"] else { Issue.record("no notReady"); return }
            #expect(names.first == .string("structure") && names.contains(.string("journalReplay")) && !names.contains(.string("canvas")))
        }
        // A wait with a limit ends at the limit too (never a wait without end).
        do { try await readiness.wait(limit: .milliseconds(1)); Issue.record("ready") } catch { #expect(error.reason == "not_ready") }
    }

    @Test func aLoadThatFailsIsDoneToo() async {
        let server = HeldStubProtocol.serve("agentready-open-fails") { _, _ in .init(500, #"{"error":"boom"}"#) }
        let store = ProjectStore(api: server.api, projectId: "p1")
        let readiness = SessionReadiness([.structure])
        await readiness.track(.structure) { await store.load() }
        #expect(readiness.isReady && store.lastError != nil)
        do { try await readiness.wait(limit: .zero) } catch { Issue.record("not ready after a failed load: \(error.message)") }
    }

    @Test @concurrent nonisolated func everyOperationOnTheOpenProjectWaitsForTheWholeSignal() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let open = try #require(AppSource.body(of: "private func openProject(", in: controller))
        #expect(open.contains("try await readySession()"))
        #expect(!controller.contains("waitForStructure"), "a wait for one property of the session")
        let ready = try #require(AppSource.body(of: "func readySession(", in: controller))
        #expect(ready.contains("session.readiness.wait()"))
        // Only `readySession` itself and the preflight's look (which waits for the readiness too) take the session as it is.
        var plain: [String] = []
        for file in ["App/Sources/Agent/AgentController.swift", "App/Sources/Agent/AgentSiblingPlan.swift", "App/Sources/Agent/AgentTranscripts.swift"] {
            let lines = try AppSource.read(file).components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains("try openSession()") || line.contains("try? openSession()") { plain.append("\(file):\(i + 1)") }
        }
        #expect(plain.count == 3, "openSession outside readySession and the preflight: \(plain)")
        let preflight = try #require(AppSource.body(of: "func preflight(", in: controller))
        #expect(preflight.contains("session.readiness.wait()"))
    }

    // MARK: Fix 3: commands.run refreshComments

    @Test func refreshCommentsAnswersAfterThePinsHaveLoaded() async throws {
        let comment = #"{"id":"c1","targetType":"scene","targetId":"sc1","userId":"u1","content":"Här","pinX":10,"pinY":20,"resolved":false,"createdAt":"\#(Self.iso)"}"#
        let server = HeldStubProtocol.serve("agentready-pins") { request, _ in
            request.url?.path() == "/api/comments" ? .init(200, #"{"data":[\#(comment)]}"#, hold: "pins") : .init(404, #"{"error":"no"}"#)
        }
        var pins: [CommentPin] = []
        // As `ProjectScreen.run`: the command's work is returned, not started in a task of its own.
        let run: (CommandID) -> CommandWork? = { command in
            guard command == .refreshComments else { return nil }
            return { pins = await CommentPin.read([.scene("sc1")], api: server.api).pins }
        }
        // As `commands.run` (`ProjectHandle.run`: `await run($0, session)?()`), and the next step at once.
        let answered = Task { () -> [String] in
            await run(.refreshComments)?()
            return pins.map(\.id)
        }
        await TestWait.until { server.calls.contains("GET /api/comments") }
        #expect(pins.isEmpty)
        server.release("pins")
        #expect(await answered.value == ["c1"], "the pins are there when commands.run answers")
    }

    @Test @concurrent nonisolated func theWindowsRunReturnsTheWorkAndTheAgentAwaitsIt() async throws {
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let run = try #require(AppSource.body(of: "private func run(_ command: WorkflowCommand", in: screen))
        #expect(run.contains("-> CommandWork?"))
        #expect(run.contains("return { await pins.load() }"), "refreshComments returns its work")
        #expect(run.contains("return { await session.newShotCommand(in: subject.scene) }"), "newShot returns its work")
        #expect(screen.contains("run: { await run($0, session)?() }"), "the agent's handle awaits the work")
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let runCommand = try #require(AppSource.body(of: "private func runCommand(", in: controller))
        #expect(runCommand.contains("await project.run(command)"))
        let overlay = try AppSource.read("App/Sources/ProductionTools/CommentPinsOverlay.swift")
        #expect(overlay.contains("await CommentPin.read(targets, api: api)"))
    }
}
