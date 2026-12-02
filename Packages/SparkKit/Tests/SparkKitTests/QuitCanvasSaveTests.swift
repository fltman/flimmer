import Foundation
import Testing
@testable import SparkKit

/// At quit no window closes, so the
/// window's own last canvas save never ran, and the edits of the last two seconds (all of them,
/// when the server had refused a save) went with the process. Now the quit's cleanup has the step
/// `saveCanvases` (Support/QuitCleanup.swift): every open project (`OpenProjectSessions`) sends
/// its pending changes now, BEFORE the local helper stops (in Work on This Mac the save goes to
/// the helper), waited for at most `QuitCleanup.saveCanvasesWithin`; one save at a time per
/// canvas (`CanvasSaver`), so a save on its way when the quit comes is waited for.
@MainActor
@Suite struct QuitCanvasSaveTests {
    /// A fake Flimmer server for the canvas's PATCH (a URLProtocol: nothing leaves the Mac, and
    /// it costs nothing). It counts the saves that started and the ones it answered, keeps the
    /// node ids each one carried, and can be slow or fail.
    final class CanvasServer: @unchecked Sendable {
        let host = "quit-canvas-\(UUID().uuidString.prefix(8).lowercased())"
        private let lock = NSLock()
        private var _started = 0
        private var _answered = 0
        private var _upserts: [[String]] = []
        private var _holdFirst = false
        private var _status = 200

        /// The first PATCH is held, unanswered, until `releaseFirst()`: a save "on its way" for as
        /// long as a test needs, whatever the load of the run (a fixed delay was not enough when
        /// the whole suite ran at once).
        var holdFirst: Bool {
            get { lock.withLock { _holdFirst } }
            set { lock.withLock { _holdFirst = newValue } }
        }
        func releaseFirst() { holdFirst = false }
        /// The status every PATCH from now on is answered with (read when it arrives).
        var status: Int {
            get { lock.withLock { _status } }
            set { lock.withLock { _status = newValue } }
        }
        var started: Int { lock.withLock { _started } }
        var answered: Int { lock.withLock { _answered } }
        var upserts: [[String]] { lock.withLock { _upserts } }

        init() {
            CanvasStubProtocol.setHandler({ [self] request in handle(request) }, host: host)
        }

        /// Counted when it arrives; answered when it may be, without holding a thread meanwhile
        /// (a blocking handler stalled the other suites' requests in the same run).
        private func handle(_ request: URLRequest) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String)) {
            guard request.httpMethod == "PATCH", request.url?.path() == "/api/projects/p1/canvas" else { return ({ true }, { (404, #"{"error":"nope"}"#) }) }
            let body = FakeShotServer.bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let ids = ((body["upsert"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }.sorted()
            let (index, status) = lock.withLock { () -> (Int, Int) in
                _started += 1
                return (_started, _status)
            }
            let first = index == 1
            let ready: @Sendable () -> Bool = { [self] in !(first && holdFirst) }
            return (ready, { [self] in
                lock.withLock {
                    _answered += 1
                    if status == 200 { _upserts.append(ids) }
                }
                return status == 200 ? (200, #"{"data":{"ok":true}}"#) : (status, #"{"error":"boom"}"#)
            })
        }

        var api: APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: CanvasStubProtocol.session)
        }
    }

    /// An open project as the quit sees it: its canvas and its saver, the app's `ProjectSession`
    /// in small (`saveBeforeQuit` is the same two lines).
    @MainActor final class OpenProject: QuitSaving {
        let canvas = CanvasModel(nodes: [])
        let saver: CanvasSaver
        init(api: APIClient) {
            saver = CanvasSaver(canvas: canvas) { upserts, removals in
                try await api.saveCanvasChanges(projectId: "p1", upsert: upserts, remove: removals)
            }
        }
        var hasUnsavedCanvas: Bool { canvas.isDirty || saver.isSaving }
        /// Its window's question (as `ProjectSession.closeGuard`), set by the tests that need one.
        var leaveGuard: ProjectCloseGuard?
        func saveBeforeQuit() async -> Bool {
            _ = await saver.save()
            return !canvas.isDirty
        }
    }

    /// A project whose save does not answer until the test releases it (or after `seconds`, so
    /// that a missing limit fails the test instead of hanging it), and says whether its task was
    /// cancelled.
    @MainActor final class HangingProject: QuitSaving {
        let seconds: Double
        var released = false
        var wasCancelled = false
        var ended = false
        init(seconds: Double) { self.seconds = seconds }
        var hasUnsavedCanvas: Bool { !ended }
        var leaveGuard: ProjectCloseGuard? { nil }
        func saveBeforeQuit() async -> Bool {
            let start = Date()
            while !released, Date().timeIntervalSince(start) < seconds { try? await Task.sleep(for: .milliseconds(20)) }
            wasCancelled = Task.isCancelled
            ended = true
            return true
        }
    }

    /// Waits until `condition` holds, at most `seconds`: false when it never did, so that a
    /// mutation that takes the awaited thing away fails the test instead of hanging it.
    static func until(_ seconds: Double = 15, _ condition: @MainActor () -> Bool) async -> Bool {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > seconds { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    static func note(_ id: String) -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: 0, y: 0, width: 10, height: 10)
    }

    /// The quit's cleanup with the real register, and a helper stop that notes what the server
    /// had answered by then.
    @MainActor final class Quit {
        var calls: [String] = []
        var answeredAtHelperStop: Int?
        func cleanup(_ register: OpenProjectSessions, server: CanvasServer?, within: TimeInterval = QuitCleanup.saveCanvasesWithin) -> QuitCleanup {
            QuitCleanup(.init(
                markUploads: { self.calls.append("markUploads") },
                saveWindowState: { self.calls.append("saveWindowState") },
                flush: { self.calls.append("flush") },
                removeTemporaryFiles: { self.calls.append("removeTemporaryFiles") },
                saveCanvases: { await register.saveAll() },
                stopLocalHelper: {
                    self.calls.append("stopLocalHelper")
                    self.answeredAtHelperStop = server?.answered
                },
                dropHelperSecret: { self.calls.append("dropHelperSecret") }), saveCanvasesWithin: within)
        }
    }

    @Test func theCanvasIsSavedAfterTheDraftsAndBeforeTheHelperStops() throws {
        let stages = QuitCleanupStage.allCases
        let save = try #require(stages.firstIndex(of: .saveCanvases))
        let flush = try #require(stages.firstIndex(of: .flush))
        let stopHelper = try #require(stages.firstIndex(of: .stopLocalHelper))
        #expect(flush < save, "after the saved drafts")
        #expect(save < stopHelper, "in Work on This Mac the save goes to the helper")
        #expect(QuitCleanup.saveCanvasesWithin == 8)
    }

    /// The edit made a moment before ⌘Q (the window's loop would have sent it within two seconds)
    /// reaches the server, and has been answered when the helper is asked to stop.
    @Test func aPendingChangeIsSentAtQuitBeforeTheHelperStops() async {
        let server = CanvasServer()
        let register = OpenProjectSessions()
        let project = OpenProject(api: server.api)
        register.opened(project)
        project.canvas.add(Self.note("n1"))
        #expect(project.canvas.isDirty)
        let quit = Quit()
        let cleanup = quit.cleanup(register, server: server)
        await cleanup.run()
        #expect(server.started == 1 && server.upserts == [["n1"]])
        #expect(quit.answeredAtHelperStop == 1, "the PATCH was answered before the helper was stopped")
        #expect(quit.calls == ["markUploads", "saveWindowState", "flush", "removeTemporaryFiles", "stopLocalHelper", "dropHelperSecret"])
        #expect(!project.canvas.isDirty && cleanup.isComplete)
    }

    /// The window's loop had a save on its way when the quit came: the quit's save waits for it
    /// and then sends the edit made since, so both are answered before the helper stops. (Before,
    /// the second save found nothing pending and returned at once.)
    @Test func aSaveOnItsWayIsWaitedForAndTheRestIsSentAfterIt() async throws {
        let server = CanvasServer()
        server.holdFirst = true
        let register = OpenProjectSessions()
        let project = OpenProject(api: server.api)
        register.opened(project)
        project.canvas.add(Self.note("n1"))
        let loop = Task { await project.saver.save() }
        try #require(await QuitCanvasSaveTests.until { server.started > 0 }, "the save reached the server")
        #expect(project.saver.isSaving && !project.canvas.isDirty, "the loop's save took n1")
        project.canvas.add(Self.note("n2"))
        let quit = Quit()
        let quitting = Task { await quit.cleanup(register, server: server).run() }
        // The quit is on its way while n1 is still unanswered; then the server answers it.
        try? await Task.sleep(for: .milliseconds(200))
        server.releaseFirst()
        await quitting.value
        #expect(quit.answeredAtHelperStop == 2, "both saves were answered before the helper stopped")
        #expect(server.upserts == [["n1"], ["n2"]], "one at a time, in order")
        #expect(await loop.value.isFailure == false)
    }

    /// Several open projects are saved together, and nothing is sent for one without changes.
    @Test func everyOpenProjectIsSavedAndOneWithoutChangesSendsNothing() async {
        let server = CanvasServer()
        let register = OpenProjectSessions()
        let edited = OpenProject(api: server.api), untouched = OpenProject(api: server.api), alsoEdited = OpenProject(api: server.api)
        for project in [edited, untouched, alsoEdited] { register.opened(project) }
        edited.canvas.add(Self.note("a"))
        alsoEdited.canvas.add(Self.note("b"))
        #expect(await register.saveAll())
        #expect(server.started == 2 && Set(server.upserts.flatMap { $0 }) == ["a", "b"])
    }

    /// A save that does not answer does not hold the quit: the helper is stopped when the limit
    /// has passed, the step stays pending, and the save itself was never cancelled (the Stop rule).
    @Test func aSaveThatHangsDoesNotHoldTheQuitPastItsLimit() async throws {
        let register = OpenProjectSessions()
        let hanging = HangingProject(seconds: 30)
        register.opened(hanging)
        let quit = Quit()
        let cleanup = quit.cleanup(register, server: nil, within: 0.2)
        let start = Date()
        await cleanup.run()
        let elapsed = Date().timeIntervalSince(start)
        // Far below the 30 s the save would hang (a loaded run makes the 0.2 s longer, not 30 s).
        #expect(elapsed < 10, "the quit went on after the limit (it took \(elapsed) s)")
        #expect(quit.calls.suffix(2) == ["stopLocalHelper", "dropHelperSecret"])
        #expect(cleanup.pending == [.saveCanvases] && !cleanup.isComplete)
        #expect(!hanging.ended, "the save was still hanging when the quit went on")
        hanging.released = true
        try #require(await QuitCanvasSaveTests.until { hanging.ended }, "the hanging save ended by itself")
        #expect(!hanging.wasCancelled, "the save was not cancelled at the limit, only no longer waited for")
    }

    /// The limit's own helper: the answer when it comes first, nil when the limit does.
    @Test func theLimitGivesTheAnswerOrNil() async {
        let yes = await QuitCleanup.answer(within: 20) { true }
        let no = await QuitCleanup.answer(within: 20) { false }
        #expect(yes == true && no == false)
        let start = Date()
        let late = await QuitCleanup.answer(within: 0.1) {
            try? await Task.sleep(for: .seconds(8))
            return true
        }
        #expect(late == nil && Date().timeIntervalSince(start) < 6)
    }

    /// The server refuses the save: the change stays in the window (the only place Flimmer keeps
    /// unsaved canvas changes), the helper is stopped all the same, and the last resort's record
    /// says the step was not done.
    @Test func aFailedSaveIsPendingInTheLastResortsRecord() async {
        let (defaults, remove) = QuitCleanupTests.defaults()
        defer { remove() }
        let server = CanvasServer()
        server.status = 500
        let register = OpenProjectSessions()
        let project = OpenProject(api: server.api)
        register.opened(project)
        project.canvas.add(Self.note("n1"))
        let quit = Quit()
        let cleanup = quit.cleanup(register, server: server)
        // The last resort: recorded first with everything pending, then the cleanup, then the
        // record replaced with what the run could not do (`QuitController.finishWithoutAppKit`).
        let log = QuitLastResortLog(defaults: defaults)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        log.record(QuitLastResort(at: at, reason: .delegateNotReached, elapsed: 1.5, pendingBefore: cleanup.pending, holds: ["canvas.p1"], openSheets: 0))
        await cleanup.run()
        #expect(server.started >= 1 && quit.calls.contains("stopLocalHelper") && quit.calls.last == "dropHelperSecret")
        #expect(cleanup.pending == [.saveCanvases] && !cleanup.finished.contains(.saveCanvases))
        #expect(project.canvas.isDirty && project.canvas.unsavedChanges.changed == 1, "the change is still in the window")
        let line = log.record(QuitLastResort(at: at, reason: .delegateNotReached, elapsed: 1.6, pendingBefore: QuitCleanupStage.allCases,
                                             pendingAtExit: cleanup.pending, holds: ["canvas.p1"], openSheets: 0), replacingLatest: true)
        #expect(line.contains("not done at exit: saveCanvases;"))
        #expect(log.count == 1 && log.entries.last?.pendingAtExit == ["saveCanvases"])
    }

    /// The register never keeps a window alive, and a closed window is not saved by the quit.
    @Test func theRegisterHoldsTheSessionsWeakly() async {
        let register = OpenProjectSessions()
        let server = CanvasServer()
        var gone: OpenProject? = OpenProject(api: server.api)
        weak var weakGone = gone
        register.opened(gone!)
        let closed = OpenProject(api: server.api)
        register.opened(closed)
        register.closed(closed)
        closed.canvas.add(Self.note("closed"))
        #expect(register.sessions.count == 1)
        gone = nil
        #expect(weakGone == nil && register.sessions.isEmpty)
        #expect(await register.saveAll(), "nothing open: nothing to save")
        #expect(server.started == 0)
    }

    /// One save at a time: a failed save's changes are back in the canvas, and the save that
    /// waited for it sends them again with its own.
    @Test func aSaverThatWaitedSendsAFailedSavesChangesAgain() async throws {
        let server = CanvasServer()
        server.status = 500
        server.holdFirst = true
        let project = OpenProject(api: server.api)
        project.canvas.add(Self.note("n1"))
        let first = Task { await project.saver.save() }
        try #require(await QuitCanvasSaveTests.until { server.started > 0 }, "the save reached the server")
        project.canvas.add(Self.note("n2"))
        server.status = 200
        let waiting = Task { await project.saver.save() }
        try? await Task.sleep(for: .milliseconds(100))
        server.releaseFirst()
        let second = await waiting.value
        #expect(await first.value.isFailure)
        if case .saved = second {} else { Issue.record("the second save should have gone through: \(second)") }
        #expect(server.upserts == [["n1", "n2"]] && !project.canvas.isDirty && !project.saver.isSaving)
    }

    /// The app's side, by the source (the app target has no unit tests): the step is wired to the
    /// register between the drafts' flush and the helper's stop, the project window joins and leaves the
    /// register and saves through its saver, and the last resort records a step it could not do.
    @Test @concurrent nonisolated func theAppWiresTheSaveBetweenTheDraftsAndTheHelper() async throws {
        let quit = try AppSource.read("App/Sources/Support/QuitController.swift")
        let flush = try #require(quit.range(of: "ProjectDraftStore.shared.flushAll()"))
        let step = try #require(quit.range(of: "saveCanvases: {"))
        let saveAll = try #require(quit.range(of: "await OpenProjectSessions.shared.saveAll()"))
        let helper = try #require(quit.range(of: "stopLocalHelper: {"))
        #expect(flush.lowerBound < step.lowerBound && step.lowerBound < saveAll.lowerBound && saveAll.lowerBound < helper.lowerBound)
        let lastResort = try #require(quit.range(of: "private static func finishWithoutAppKit("))
        let body = String(quit[lastResort.lowerBound...])
        let ran = try #require(body.range(of: "await cleanup.run()"))
        let rerecord = try #require(body.range(of: "if !cleanup.isComplete { recordLastResort(reason, pendingBefore: pending, replacingLatest: true) }"))
        let exited = try #require(body.range(of: "exit(0)", range: ran.upperBound..<body.endIndex))
        #expect(ran.upperBound < rerecord.lowerBound && rerecord.upperBound < exited.lowerBound)

        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("final class ProjectSession: QuitSaving, CanvasExportSaving, AccessLosingSession {"))
        let run = try HitTargetTests.part(of: session, from: "func run() async {", to: "// MARK: Offline cache and reconnects")
        let opened = try #require(run.range(of: "OpenProjectSessions.shared.opened(self)"))
        let loop = try #require(run.range(of: "while !Task.isCancelled"))
        #expect(opened.lowerBound < loop.lowerBound)
        #expect(run.contains("Task { @MainActor in\n            await saveCanvas()\n            // Saved: a quit from here on has nothing of this window's to send.\n            OpenProjectSessions.shared.closed(self)"))
        let save = try HitTargetTests.part(of: session, from: "func saveCanvas() async {", to: "func submitPrompt()")
        #expect(save.contains("await canvasSaver.save()") && save.contains("func saveBeforeQuit() async -> Bool {\n        // On this Mac first, whatever the save does.\n        journal?.flush()\n        await saveCanvas()\n")
                && save.contains("_ = await openScreenplay?.sendAndWait()\n        return !canvas.isDirty"))
        #expect(!save.contains("takePendingChanges") && !save.contains("api.saveCanvasChanges"), "every save goes through the saver")
        #expect(session.components(separatedBy: "api.saveCanvasChanges(").count == 2, "only the saver's own closure calls it")
    }
}

/// A URLProtocol stub for the canvas server above: handlers by host, and an answer that may come
/// after a delay without blocking the loading thread (StubProtocol answers at once, on it).
final class CanvasStubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String))
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    static func setHandler(_ handler: @escaping Handler, host: String) { lock.withLock { handlers[host] = handler } }
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CanvasStubProtocol.self]
        return URLSession(configuration: config)
    }()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let request = self.request
        let handler = Self.lock.withLock { Self.handlers[request.url?.host() ?? ""] }
        guard let handler else {
            deliver(request, ready: { true }, answer: { (500, "") })
            return
        }
        let (ready, answer) = handler(request)
        deliver(request, ready: ready, answer: answer)
    }
    /// A serial queue of its own: it gets a thread even when every core
    /// is busy, where `DispatchQueue.global()` got none for 4 s at the start of the full run.
    private static let answers = DispatchQueue(label: "QuitCanvasSave.answers")
    /// Answers when `ready` says so, looking again every 10 ms on a queue of its own.
    private func deliver(_ request: URLRequest, ready: @escaping @Sendable () -> Bool, answer: @escaping @Sendable () -> (Int, String)) {
        Self.answers.asyncAfter(deadline: .now() + 0.01) { [self] in
            guard ready() else { deliver(request, ready: ready, answer: answer); return }
            let (status, body) = answer()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
