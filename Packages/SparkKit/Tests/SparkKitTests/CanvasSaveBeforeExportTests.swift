import Foundation
import Testing
@testable import SparkKit

/// Block agentready, fix 4 and the missing media after `assets.delete`/`assets.restore`.
///
/// Fix 4: a project package is made from what the server has, so the canvas is saved first, on
/// both paths (Arkiv › Exportera projekt… and `project.exportPackage`), through the real
/// CanvasSaver and APIClient against a fake server whose canvas PATCH is held on a gate: the
/// package is not asked for until the save has landed, a node the server refused stops the
/// export with the reason, and a closed window's save on its way is waited for. No timer.
@MainActor
@Suite(.serialized, .temporaryFolders) struct CanvasSaveBeforeExportTests {
    /// A project window as the export sees it, as `ProjectSession.saveBeforeExport` does it: the
    /// real saver, and the refusal the window shows until the node is saved.
    @MainActor final class Window: CanvasExportSaving {
        let exportProjectId = "p1"
        let canvas: CanvasModel
        let saver: CanvasSaver
        var refusal: CanvasMediaRefusal?
        var saveError: String?

        init(api: APIClient, nodes: [CanvasNode]) {
            canvas = CanvasModel(nodes: nodes)
            saver = CanvasSaver(canvas: canvas) { upserts, removals in
                try await api.saveCanvasChanges(projectId: "p1", upsert: upserts, remove: removals)
            }
        }

        func saveBeforeExport() async -> CanvasSaveBeforeExport.Outcome {
            switch await saver.save() {
            case .refused(let refused): refusal = refused
            case .failed(let error): saveError = error.localizedDescription
            case .saved, .nothingToSave: break
            }
            return CanvasSaveBeforeExport.standing(refusal: refusal, nodeName: { [canvas] in canvas.nodesByID[$0]?.spokenLabel },
                                                   unsent: canvas.isDirty, saveError: saveError)
        }
    }

    nonisolated static let patch = "PATCH /api/projects/p1/canvas"
    nonisolated static let package = "POST /api/projects/p1/package"

    /// The canvas PATCH is held on `"save"` (refused for a node with `refuse`); the package's start
    /// is answered with an error, so that each test ends where the export would begin its work.
    static func server(_ host: String, refuse: Bool = false) -> HeldStubProtocol.Server {
        HeldStubProtocol.serve(host) { request, _ in
            let call = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
            if call == patch {
                if refuse {
                    return .init(404, #"{"error":"data.url: no such media file.","code":"not_found","what":"media","nodeId":"n1","nodeIds":["n1"],"field":"data.url"}"#, hold: "save")
                }
                return .init(200, #"{"data":{"upserted":1,"removed":0}}"#, hold: "save")
            }
            if call == package { return .init(500, #"{"error":"the test ends here","code":"internal_error"}"#) }
            return .init(404, #"{"error":"no","code":"not_found"}"#)
        }
    }

    static func node() -> CanvasNode {
        CanvasNode(id: "n1", type: .image, x: 0, y: 0, width: 200, height: 120, zIndex: 1, data: ["url": .string("/uploads/own.png"), "label": .string("Bilden")])
    }

    static func destination(_ name: String) throws -> URL {
        let dir = TestTemp.folder(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("p.flimmerproject")
    }

    @Test func theExportSavesTheCanvasBeforeThePackageIsAskedFor() async throws {
        let server = Self.server("agentready-export")
        let window = Window(api: server.api, nodes: [Self.node()])
        // The agent's canvas.updateNode a moment ago: pending, the window's two seconds have not come.
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        #expect(window.canvas.isDirty)
        let transfer = ProjectPackageTransfer()
        transfer.export(api: server.api, projectId: "p1", to: try Self.destination("agentready-export"), overwrite: false,
                        saveCanvasFirst: { await CanvasSaveBeforeExport.save(projectId: "p1", windows: [window], journal: nil) })
        // The save is on its way at once (not after the loop's two seconds), and the package waits for it.
        await TestWait.until { server.calls.contains(Self.patch) }
        #expect(!server.calls.contains(Self.package), "the package was asked for before the canvas was saved: \(server.calls)")
        server.release("save")
        await TestWait.until { server.calls.contains(Self.package) }
        let calls = server.calls
        #expect((calls.firstIndex(of: Self.patch) ?? .max) < (calls.firstIndex(of: Self.package) ?? -1), "\(calls)")
        #expect(!window.canvas.isDirty)
    }

    /// What main did: the package was asked for with the change still pending, and never saved first.
    @Test func withoutTheSaveThePackageWasAskedForWithTheChangePending() async throws {
        let server = Self.server("agentready-export-before")
        let window = Window(api: server.api, nodes: [Self.node()])
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        let transfer = ProjectPackageTransfer()
        transfer.export(api: server.api, projectId: "p1", to: try Self.destination("agentready-export-before"), overwrite: false)
        await TestWait.until { server.calls.contains(Self.package) }
        #expect(!server.calls.contains(Self.patch) && window.canvas.isDirty, "the old way: exported without the change")
    }

    @Test func aNodeTheServerRefusedStopsTheExportAndSaysWhich() async throws {
        let server = Self.server("agentready-export-refused", refuse: true)
        server.release("save")
        let window = Window(api: server.api, nodes: [Self.node()])
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        let transfer = ProjectPackageTransfer()
        transfer.export(api: server.api, projectId: "p1", to: try Self.destination("agentready-export-refused"), overwrite: false,
                        saveCanvasFirst: { await CanvasSaveBeforeExport.save(projectId: "p1", windows: [window], journal: nil) })
        await TestWait.until { if case .failed = transfer.state { true } else { false } }
        guard case .failed(.export, let failure) = transfer.state else { Issue.record("\(transfer.state)"); return }
        #expect(failure.reason == "canvas_refused" && failure.agentCode == .notAvailable)
        #expect(failure.agentMessage.contains("n1"), "\(failure.agentMessage)")
        // The window's sentence names the node as the window does (its spoken label).
        let name = try #require(window.canvas.nodesByID["n1"]?.spokenLabel)
        #expect(failure.message == L("projectPackage.canvasRefused", name))
        #expect(!server.calls.contains(Self.package), "a package without the refused change: \(server.calls)")
        // The window that refused already (the node not changed since): the next export says it too.
        let again = ProjectPackageTransfer()
        again.export(api: server.api, projectId: "p1", to: try Self.destination("agentready-export-refused-2"), overwrite: false,
                     saveCanvasFirst: { await CanvasSaveBeforeExport.save(projectId: "p1", windows: [window], journal: nil) })
        await TestWait.until { if case .failed = again.state { true } else { false } }
        guard case .failed(_, let second) = again.state else { return }
        #expect(second.reason == "canvas_refused" && !server.calls.contains(Self.package))
    }

    @Test func aClosedWindowsSaveOnItsWayIsWaitedFor() async throws {
        let journals = CanvasJournals(store: CanvasJournalStore(root: TestTemp.folder("agentready-export-journal")), coalesce: .seconds(30), basePace: .seconds(30))
        let journal = journals.journal(for: DraftOwner(userId: "u1", workspaceId: "w1", projectId: "p1"), projectName: "Filmen")
        // The closed window's last save is on its way (its teardown, block reopen).
        let number = journal.saveSetsOff()
        let wait = PreviousCanvasSaveWait()
        var outcome: CanvasSaveBeforeExport.Outcome?
        let saving = Task { outcome = await CanvasSaveBeforeExport.save(projectId: "p1", windows: [], journal: journal, wait: wait) }
        // It waits for that save (a watcher and a continuation): the export has not been let go.
        await TestWait.until { wait.isWaiting }
        #expect(outcome == nil)
        journal.saveLanded(number, taken: nil)
        await saving.value
        #expect(outcome == .saved)
    }

    @Test @concurrent nonisolated func bothPathsSaveFirst() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let export = try #require(AppSource.body(of: "private func exportPackage(", in: controller))
        #expect(export.contains("saveCanvasFirst: CanvasSaveBeforeExport.openWindows(of: project.id, owner: owner)"))
        let views = try AppSource.read("App/Sources/Projects/ProjectPackageViews.swift")
        #expect(views.contains("saveCanvasFirst: CanvasSaveBeforeExport.openWindows(of: project.id, owner: owner(project))"))
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("final class ProjectSession: QuitSaving, CanvasExportSaving"))
        let save = try #require(AppSource.body(of: "func saveBeforeExport()", in: session))
        #expect(save.contains("await saveCanvas()") && save.contains("refusal: mediaRefusal"))
    }

    // MARK: The missing media after assets.delete / assets.restore

    @Test func aRefreshWhileAReadIsOnItsWayReturnsOnlyWhenAReadAfterItHasLanded() async {
        let count = Counter()
        let server = HeldStubProtocol.serve("agentready-missing") { request, _ in
            guard request.url?.path() == "/api/projects/p1/media/missing" else { return .init(404, #"{"error":"no"}"#) }
            let n = count.next()
            // The first read is from before the asset went to the trash; the second from after.
            return .init(200, #"{"data":{"missing":\#(n - 1),"files":[]}}"#, hold: n == 1 ? "first" : "second")
        }
        let api = server.api
        var marks: [Int] = []
        let reads = MissingMediaReads()
        let read: @MainActor () async -> Void = { if let report = try? await api.projectMissingMedia("p1") { marks.append(report.missing) } }
        // A read on its way (the app became active, an upload finished …).
        let earlier = Task { await reads.refresh(.uploadFinished, read: read) }
        await TestWait.until { server.calls.count == 1 }
        // The agent's assets.delete has been answered by the server; the marks are asked to follow.
        var answered = false
        let agent = Task { () -> [Int] in
            await reads.refresh(.assetsChanged, read: read)
            answered = true
            return marks
        }
        server.release("first")
        await TestWait.until { server.calls.count == 2 }
        #expect(marks == [0] && !answered, "assets.delete answered with the marks from before it")
        server.release("second")
        #expect(await agent.value == [0, 1], "the next step sees the file missing")
        await earlier.value
    }

    @Test @concurrent nonisolated func theAgentsAssetOperationsWaitForTheMarks() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let lines = controller.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.contains("case \"assets.delete\", \"assets.restore\":") })
        let body = lines[start..<min(start + 6, lines.count)].joined(separator: "\n")
        #expect(body.contains("await session.refreshMissingMedia(.assetsChanged)") && body.contains("return answer"))
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("await missingReads.refresh(trigger)"))
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
}
