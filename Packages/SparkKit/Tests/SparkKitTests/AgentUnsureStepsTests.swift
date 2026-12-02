import Foundation
import Testing
@testable import SparkKit

/// Block agentready, the three unsure points, each decided by a deterministic test rather than a
/// guess (6 and the editQueue point):
/// - (a) `mode.set canvas` and then `zoomToFit` at once, before the canvas view has its size: NOT
///   a fault. The fit is made with the size the canvas had, and the view's first layout fits it
///   again (`CanvasModel.viewSize` refits a canvas a fit left), so it ends fitted to the real
///   size; an agent reads no viewport anyway. Kept as a regression test.
/// - (b) the sheet commands: NOT a fault for the agent API. Each sets the window's state in the
///   same call, before `commands.run` answers, and no answer of the agent API depends on a sheet
///   being on screen. Kept as a regression test.
/// - (c) `shots.update`, `shots.move`, `shots.delete` and `scenes.reorder` went round the
///   project's `EditQueue`: a REAL ordering fault, fixed here. With an edit of the user's still on
///   its way in the queue, the agent's change of the same shot reached the server first and its
///   answer was then overwritten by the user's older answer: the window showed the user's name
///   while the server had the agent's.
@MainActor
@Suite(.serialized) struct AgentUnsureStepsTests {
    // MARK: (a) mode.set canvas, then zoomToFit

    static func nodes() -> [CanvasNode] {
        [CanvasNode(id: "a", type: .stickyNote, x: 0, y: 0, width: 300, height: 200, zIndex: 1, data: [:]),
         CanvasNode(id: "b", type: .stickyNote, x: 2400, y: 1600, width: 300, height: 200, zIndex: 2, data: [:])]
    }

    @Test func aFitBeforeTheCanvasHasItsSizeEndsFittedToTheRealSize() throws {
        let canvas = CanvasModel(nodes: Self.nodes())
        // The canvas was shown last in a smaller window (or never: the model's default size).
        canvas.viewSize = CGSize(width: 800, height: 600)
        // mode.set canvas and commands.run zoomToFit at once: the canvas view is not laid out yet.
        canvas.zoomToFit()
        let early = (zoom: canvas.zoom, origin: canvas.viewportOrigin)
        // The canvas view's first layout (`CanvasNSView.layout`) gives the model its real size.
        let real = CGSize(width: 1600, height: 1000)
        canvas.viewSize = real
        let bounds = try #require(canvas.contentBounds)
        let expected = try #require(CanvasFit.viewport(content: bounds, viewSize: real, insets: canvas.contentInsets, padding: 48))
        #expect(canvas.zoom == expected.zoom && canvas.viewportOrigin == expected.origin, "fitted to the real size")
        #expect(canvas.zoom != early.zoom, "the size changed the fit: the test sees the refit")
    }

    @Test @concurrent nonisolated func theCommandIsTheOneFitAndTheViewGivesItsSize() async throws {
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let run = try #require(AppSource.body(of: "private func run(_ command: WorkflowCommand", in: screen))
        #expect(run.contains("session.canvas.zoomToFit()"))
        let view = try AppSource.read("App/Sources/Canvas/CanvasNSView.swift")
        let layout = try #require(AppSource.body(of: "override func layout()", in: view))
        #expect(layout.contains("model?.viewSize = bounds.size"))
    }

    // MARK: (b) the sheet commands

    /// The registry's commands that an agent may run and that open a sheet, a tool or a panel.
    nonisolated static let sheetCommands: Set<CommandID> = [
        .assetSearch, .history, .lookDev, .voiceover, .radioPlay, .animatic, .scriptToAnimatic, .projectCost, .scouts, .time,
        .exportPresets, .promptHistory, .suggestions, .changes, .chainOfTitle, .comfyUI, .world3D, .members,
        .projectSettings, .unreturnedEdits, .projectTrash, .workspaceSettings, .analytics, .workspaceAssets, .newProject,
        .newProjectFromTemplate,
    ]

    @Test @concurrent nonisolated func eachSheetCommandSetsTheWindowsStateBeforeTheAnswer() async throws {
        for command in Self.sheetCommands { #expect(command.spec.agent == .command, "\(command) is offered to agents") }
        let screen = SwiftSource(try AppSource.read("App/Sources/Projects/ProjectScreen.swift"))
        let cases = try #require(screen.switchCases(inFunction: "run", firstParameter: "command"))
        var seen: Set<CommandID> = []
        for (labels, body) in cases {
            let commands = labels.compactMap(CommandID.init(rawValue:)).filter(Self.sheetCommands.contains)
            guard !commands.isEmpty else { continue }
            seen.formUnion(commands)
            let code = body.filter(\.isCode).map(\.text)
            // One assignment of the window's state, in the same call: no task, no later turn of the run loop.
            #expect(code.contains("="), "\(commands): sets no state")
            #expect(!code.contains("Task") && !code.contains("async") && !code.contains("asyncAfter") && !code.contains("await"),
                    "\(commands): its state is set later than the answer: \(code.joined(separator: " "))")
        }
        let browserCommands: Set<CommandID> = [.workspaceSettings, .analytics, .workspaceAssets, .newProject, .newProjectFromTemplate]
        #expect(seen == Self.sheetCommands, "not found in ProjectScreen.run: \(Self.sheetCommands.subtracting(seen).map(\.rawValue).sorted())")
        // The browser runs the workspace's commands in the same way.
        let browser = SwiftSource(try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift"))
        let browserCases = try #require(browser.switchCases(inFunction: "run", firstParameter: "command"))
        var inBrowser: Set<CommandID> = []
        for (labels, body) in browserCases {
            let commands = labels.compactMap(CommandID.init(rawValue:)).filter(browserCommands.contains)
            guard !commands.isEmpty else { continue }
            inBrowser.formUnion(commands)
            let code = body.filter(\.isCode).map(\.text)
            #expect(!code.contains("Task") && !code.contains("async") && !code.contains("await"), "\(commands) in the browser: \(code.joined(separator: " "))")
        }
        #expect(inBrowser == browserCommands, "\(browserCommands.subtracting(inBrowser))")
    }

    @Test @concurrent nonisolated func noAgentAnswerDependsOnASheetBeingOnScreen() async throws {
        var files = AppSource.swiftFiles(under: "App/Sources/Agent")
        files += AppSource.swiftFiles(under: "Packages/SparkKit/Sources/SparkKit/Agent")
        #expect(files.count >= 20)
        for file in files {
            let code = SwiftSource(try AppSource.read(file)).tokens.filter(\.isCode).map(\.text)
            for word in ["OpenSheetRegistry", "isPresented", "QuitClosableSheet"] where code.contains(word) {
                Issue.record("\(file): reads \(word): an answer that would depend on a sheet on screen")
            }
        }
    }

    // MARK: (c) shots.update, shots.move, shots.delete, scenes.reorder and the project's EditQueue

    static func shotServer(_ host: String, _ fake: FakeShotServer) -> (HeldStubProtocol.Server, Counter) {
        let patches = Counter()
        let server = HeldStubProtocol.serve(host) { request, _ in
            let (status, body) = fake.handle(request)
            // The first PATCH of a shot is the user's edit: its answer is held.
            let held = request.httpMethod == "PATCH" && (request.url?.path() ?? "").hasPrefix("/api/shots/") && patches.next() == 1
            return .init(status, body, hold: held ? "user" : nil)
        }
        return (server, patches)
    }

    /// The fault as main had it: the agent's change outside the queue overtakes the user's.
    @Test func outsideTheQueueTheAgentsChangeIsUndoneByTheUsersOlderAnswer() async throws {
        let fake = FakeShotServer()
        fake.seed("s1", scene: "sc1", order: 0, name: "Förr")
        let (server, _) = Self.shotServer("agentready-queue-before", fake)
        let store = ProjectStore(api: server.api, projectId: "p1")
        await store.load()
        let queue = EditQueue()
        let editor = ShotEditor(store: store, api: server.api, history: EditHistory(queue: queue))
        var name = ShotPatch(); name.name = "Användarens"
        let user = Task { await editor.update(["s1"], name, undoManager: nil) }
        await TestWait.until { server.calls.contains("PATCH /api/shots/s1") }
        // What AgentController did: the store at once, round the queue.
        var agents = ShotPatch(); agents.name = "Agentens"
        #expect(await store.update("s1", agents))
        server.release("user")
        _ = await user.value
        await queue.idle()
        #expect(fake.shots["s1"]?["name"] as? String == "Agentens")
        #expect(store.shot("s1")?.name == "Användarens", "the window shows the user's older answer over the agent's change")
    }

    @Test func onTheQueueTheAgentsChangeComesAfterTheUsersAndBothAgree() async throws {
        let fake = FakeShotServer()
        fake.seed("s1", scene: "sc1", order: 0, name: "Förr")
        let (server, _) = Self.shotServer("agentready-queue", fake)
        let store = ProjectStore(api: server.api, projectId: "p1")
        await store.load()
        let queue = EditQueue()
        let editor = ShotEditor(store: store, api: server.api, history: EditHistory(queue: queue))
        var name = ShotPatch(); name.name = "Användarens"
        let user = Task { await editor.update(["s1"], name, undoManager: nil) }
        await TestWait.until { server.calls.contains("PATCH /api/shots/s1") }
        // As AgentController does now (`AgentShotEdits`): on the project's queue, awaited.
        var agents = ShotPatch(); agents.name = "Agentens"
        let agent = Task { try await AgentShotEdits.update("s1", agents, store: store, queue: queue) }
        // The agent's change is in the queue behind the user's, and has not been sent.
        await TestWait.until { queue.pending == 2 }
        #expect(server.calls.filter { $0 == "PATCH /api/shots/s1" }.count == 1, "\(server.calls)")
        server.release("user")
        _ = await user.value
        try await agent.value
        // The next step: the window and the server agree, with the agent's change last.
        #expect(fake.shots["s1"]?["name"] as? String == "Agentens")
        #expect(store.shot("s1")?.name == "Agentens")
        #expect(fake.patches.map { $0.1["name"] as? String } == ["Användarens", "Agentens"])
    }

    @Test func theQueueRunsInOrderAndHandsBackTheResult() async throws {
        let queue = EditQueue()
        var order: [String] = []
        let gate = Gate()
        queue.enqueue { await gate.wait(); order.append("user") }
        let agent = Task { try await queue.run { () async throws -> Int in order.append("agent"); return 7 } }
        await TestWait.until { gate.isWaiting }
        #expect(order.isEmpty)
        gate.open()
        #expect(try await agent.value == 7)
        #expect(order == ["user", "agent"])
        struct Refused: Error {}
        await #expect(throws: Refused.self) { try await queue.run { () async throws -> Int in throw Refused() } }
    }

    @Test @concurrent nonisolated func theAgentsShotAndSceneEditsGoThroughTheQueue() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        for (function, call) in [("private func updateShot(", "AgentShotEdits.update("), ("private func moveShot(", "AgentShotEdits.move("),
                                 ("private func deleteShot(", "AgentShotEdits.delete("), ("private func reorderScenes(", "AgentShotEdits.reorder(")] {
            let body = try #require(AppSource.body(of: function, in: controller), "\(function)")
            #expect(body.contains(call) && body.contains("queue: session.editQueue"), "\(function) goes round the project's EditQueue")
            for direct in ["store.update(", "store.moveShotWithAudio(", "store.deleteShot(", "store.setSceneOrderWithAudio(", "store.agentSetDuration("] {
                #expect(!body.contains(direct), "\(function): \(direct) round the queue")
            }
        }
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }

    /// A gate the test opens (no time).
    @MainActor final class Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var isWaiting = false
        private var opened = false
        func wait() async {
            guard !opened else { return }
            isWaiting = true
            await withCheckedContinuation { continuation = $0 }
        }
        func open() { opened = true; continuation?.resume(); continuation = nil }
    }
}
