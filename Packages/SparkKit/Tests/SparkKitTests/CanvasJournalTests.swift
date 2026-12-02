import Foundation
import Testing
@testable import SparkKit

/// Canvas changes the server has not confirmed are kept on this Mac,
/// per user, workspace and project (`CanvasJournal`), written before every save is sent, emptied
/// only by a confirmed save or the user's choice, and replayed when the project opens again
/// (`CanvasJournalReplay`): one PATCH for what the server still has as it was, a conflict (and no
/// PATCH) for what the server changed or deleted meanwhile. Before, the changes lived only in
/// `CanvasModel`'s memory and went with a quit, a crash or Stäng ändå.
@MainActor
@Suite(.swedish, .temporaryFolders) struct CanvasJournalTests {
    nonisolated static let anna = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p1")

    /// A fake Flimmer server (a URLProtocol: nothing leaves the Mac, nothing is paid) with a
    /// canvas per project that GET reads and PATCH changes. It stores positions as 32-bit floats
    /// and the stacking as an integer, as the real one (`real`, `integer` columns), counts the
    /// PATCHes, can hold the first one unanswered, refuse them, answer 401 to everything (a
    /// session that ended), or 404 for a project it no longer has.
    final class JournalServer: @unchecked Sendable {
        let host = "journal-\(UUID().uuidString.prefix(8).lowercased())"
        private let lock = NSLock()
        private var _canvas: [String: [String: CanvasNode]] = [:]
        private var _patches: [(project: String, upserts: [String], removals: [String])] = []
        private var _started = 0
        private var _answered = 0
        private var _holdNext = false
        private var _held: Int?
        private var _patchStatus = 200
        private var _expired = false
        private var _gone: Set<String> = []
        private var _created: [String] = []
        private var _onPatch: (@Sendable () -> Void)?
        private var _order: [String] = []

        init() {
            CanvasStubProtocol.setHandler({ [self] request in handle(request) }, host: host)
        }

        func locked<T>(_ body: () -> T) -> T { lock.withLock(body) }
        /// The next PATCH that arrives is held, unanswered, until `release()`: a save "on its way"
        /// for as long as a test needs.
        func holdNext() { locked { _holdNext = true } }
        func release() { locked { _held = nil; _holdNext = false } }
        var patchStatus: Int { get { locked { _patchStatus } } set { locked { _patchStatus = newValue } } }
        /// Every request is answered 401, the refresh too: the session has ended.
        var expired: Bool { get { locked { _expired } } set { locked { _expired = newValue } } }
        /// Called when a PATCH arrives, before it is answered.
        var onPatch: (@Sendable () -> Void)? { get { locked { _onPatch } } set { locked { _onPatch = newValue } } }
        /// PATCHes that arrived.
        var started: Int { locked { _started } }
        /// PATCHes answered, whatever the answer.
        var answered: Int { locked { _answered } }
        /// PATCHes the server took (200), with what they carried.
        var patches: [(project: String, upserts: [String], removals: [String])] { locked { _patches } }
        var created: [String] { locked { _created } }
        /// What the server did, in order: "GET" for a canvas read, "PATCH 200" (or the refusal's
        /// status) for a save answered.
        var order: [String] { locked { _order } }
        func gone(_ project: String) { locked { _ = _gone.insert(project) } }
        func node(_ id: String, in project: String = "p1") -> CanvasNode? { locked { _canvas[project]?[id] } }
        func nodes(in project: String) -> [CanvasNode] { locked { Array((_canvas[project] ?? [:]).values) } }
        /// Someone else's change, straight in the database.
        func put(_ node: CanvasNode, in project: String = "p1") { locked { _canvas[project, default: [:]][node.id] = Self.stored(node) } }
        func delete(_ id: String, in project: String = "p1") { locked { _canvas[project]?[id] = nil } }

        /// As the server stores it: x, y, size and rotation as `real`, the stacking as `integer`.
        static func stored(_ node: CanvasNode) -> CanvasNode {
            var n = node
            n.x = Double(Float(node.x)); n.y = Double(Float(node.y))
            n.width = Double(Float(node.width)); n.height = Double(Float(node.height))
            n.rotation = Double(Float(node.rotation)); n.zIndex = node.zIndex.rounded()
            return n
        }

        private func handle(_ request: URLRequest) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String)) {
            let now: (Int, String) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String)) = { status, body in ({ true }, { (status, body) }) }
            let path = request.url?.path() ?? ""
            if expired { return now(401, #"{"error":"expired"}"#) }
            let parts = path.split(separator: "/").map(String.init)   // api projects <id> canvas
            if parts.count == 4, parts[0] == "api", parts[1] == "workspaces", parts[3] == "projects", request.httpMethod == "POST" {
                let body = FakeShotServer.bodyData(request).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let name = body["name"] as? String ?? ""
                let id = locked { () -> String in _created.append(name); return "p-new-\(_created.count)" }
                return now(201, #"{"data":{"id":"\#(id)","workspaceId":"\#(parts[2])","name":"x","createdById":"user-anna","createdAt":"2026-11-26T10:00:00.000Z","updatedAt":"2026-11-26T10:00:00.000Z","myRole":"owner"}}"#)
            }
            guard parts.count == 4, parts[0] == "api", parts[1] == "projects", parts[3] == "canvas" else { return now(404, #"{"error":"nope"}"#) }
            let project = parts[2]
            if locked({ _gone.contains(project) }) { return now(404, #"{"error":"Project not found"}"#) }
            if request.httpMethod == "GET" {
                let nodes = locked { () -> [CanvasNode] in _order.append("GET"); return Array((_canvas[project] ?? [:]).values) }.sorted { $0.id < $1.id }
                let data = (try? JSONEncoder().encode(nodes)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
                return now(200, #"{"data":\#(data)}"#)
            }
            guard request.httpMethod == "PATCH" else { return now(404, #"{"error":"nope"}"#) }
            struct Delta: Decodable { var upsert: [CanvasNode]; var remove: [String] }
            let delta = FakeShotServer.bodyData(request).flatMap { try? JSONDecoder().decode(Delta.self, from: $0) } ?? Delta(upsert: [], remove: [])
            let (index, hook) = locked { () -> (Int, (@Sendable () -> Void)?) in
                _started += 1
                if _holdNext { _held = _started; _holdNext = false }
                return (_started, _onPatch)
            }
            hook?()
            return ({ [self] in locked { _held != index } }, { [self] in
                // The status as it is when the answer goes (a held save can be refused later).
                let status = locked { () -> Int in _answered += 1; _order.append("PATCH \(_patchStatus)"); return _patchStatus }
                guard status == 200 else { return (status, #"{"error":"boom"}"#) }
                locked {
                    for id in delta.remove { _canvas[project]?[id] = nil }
                    for node in delta.upsert { _canvas[project, default: [:]][node.id] = Self.stored(node) }
                    _patches.append((project, delta.upsert.map(\.id).sorted(), delta.remove.sorted()))
                }
                return (200, #"{"data":{"upserted":\#(delta.upsert.count),"removed":\#(delta.remove.count)}}"#)
            })
        }

        func api(token: String = "t") -> APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: token, refreshToken: "r")),
                      session: CanvasStubProtocol.session)
        }
    }

    /// An open project as the app's `ProjectSession` has it, in small: the canvas from the
    /// server's GET, its journal, its saver and the replay.
    @MainActor final class Opened: QuitSaving {
        let canvas: CanvasModel
        let journal: CanvasJournal
        let saver: CanvasSaver
        let replay: CanvasJournalReplay
        /// `onItsWay`: each save waits there before it goes to the server (nil: it goes at once).
        init(api: APIClient, journals: CanvasJournals, owner: DraftOwner = CanvasJournalTests.anna, nodes: [CanvasNode], onItsWay: SendGate? = nil) {
            canvas = CanvasModel(nodes: nodes)
            journal = journals.journal(for: owner, projectName: "Filmen")
            canvas.journal = journal
            saver = CanvasSaver(canvas: canvas, journal: journal) { upserts, removals in
                await onItsWay?.pass()
                try await api.saveCanvasChanges(projectId: owner.projectId, upsert: upserts, remove: removals)
            }
            replay = CanvasJournalReplay(journal: journal, saver: saver, canvas: canvas) {
                try await api.canvasNodes(projectId: owner.projectId)
            }
        }
        /// The project opens: GET, then the canvas.
        static func open(_ server: JournalServer, _ journals: CanvasJournals, owner: DraftOwner = CanvasJournalTests.anna, api: APIClient? = nil,
                         onItsWay: SendGate? = nil) async throws -> Opened {
            let api = api ?? server.api()
            return Opened(api: api, journals: journals, owner: owner, nodes: try await api.canvasNodes(projectId: owner.projectId), onItsWay: onItsWay)
        }
        var hasUnsavedCanvas: Bool { canvas.isDirty || saver.isSaving }
        var leaveGuard: ProjectCloseGuard? { nil }
        func saveBeforeQuit() async -> Bool {
            _ = await saver.save()
            return !canvas.isDirty
        }
    }

    /// A save held on its way to the server, before the server has seen it (the network, a loaded
    /// Mac): `pass` waits until `open`. A gate, not a time: the save reaches the server only when
    /// the test says so.
    @MainActor final class SendGate {
        private var isOpen: Bool
        private var waiting: [CheckedContinuation<Void, Never>] = []
        init(open: Bool = false) { isOpen = open }
        /// Saves held at the gate now: each has been written to the journal and is at the send.
        var held: Int { waiting.count }
        func pass() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func open() {
            isOpen = true
            let all = waiting
            waiting = []
            for continuation in all { continuation.resume() }
        }
    }

    /// Journals on a folder of their own. Only explicit writes (a save, a flush) unless a test
    /// says otherwise: the coalesced write, and the paced write of what the bridge brought to the
    /// base, come 30 s after a change, long after any test.
    static func journals(_ root: URL, coalesce: Duration = .seconds(30), basePace: Duration = .seconds(30)) -> CanvasJournals {
        CanvasJournals(store: CanvasJournalStore(root: root), coalesce: coalesce, basePace: basePace)
    }

    static func note(_ id: String, x: Double = 0, text: String = "Ring Anna") -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: x, y: 0, width: 200, height: 120, zIndex: 1, data: ["text": .string(text)])
    }

    nonisolated static func onDisk(_ root: URL, _ owner: DraftOwner = anna) -> CanvasJournalFile? {
        if case .file(let file) = CanvasJournalStore(root: root).read(owner) { return file }
        return nil
    }

    // MARK: Written before it is sent, emptied when it is confirmed

    /// The change is on disk before the PATCH reaches the server: read by the server itself when
    /// the PATCH arrives.
    @Test func anEntryIsInTheJournalBeforeThePatchIsSent() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let journals = Self.journals(root)
        let project = try await Opened.open(server, journals)
        let seen = Seen()
        server.onPatch = { seen.set(Self.onDisk(root)?.entries.map(\.nodeId)) }
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        #expect(project.journal.entries["n1"]?.base?.x == 0 && project.journal.entries["n1"]?.node?.x == 40, "the first base, the latest change")
        #expect(await project.saver.save().isFailure == false)
        #expect(seen.value == ["n1"], "the journal had the entry when the PATCH arrived")
    }

    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: [String]?
        func set(_ value: [String]?) { lock.withLock { _value = value } }
        var value: [String]? { lock.withLock { _value } }
    }

    /// The write before a save runs off the main actor, and the save is
    /// still sent only once it is on disk (the canvas rule): a gate holds the write on the
    /// journal's own queue, and the send never comes before the gate opens. What the send sees
    /// is taken when it is called, so a send that went first would say so, however short the
    /// moment.
    @Test func theSaveIsSentOnlyAfterItsJournalWriteOffTheMainActorIsOnDisk() async throws {
        let root = TestTemp.folder("journal")
        let journals = Self.journals(root)
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        let journal = journals.journal(for: Self.anna, projectName: "Filmen")
        canvas.journal = journal
        let gate = WriteGate()
        journal.beforeOffMainWrite = { gate.hold() }
        let sent = FirstOfTests.Recorder<SentAt>()
        let saver = CanvasSaver(canvas: canvas, journal: journal) { upserts, _ in
            sent.add(SentAt(gateOpen: gate.isOpen, onDisk: Self.onDisk(root)?.entries.first?.node?.x, upserts: upserts.map(\.id)))
        }
        canvas.move(["n1"], by: CGSize(width: 5, height: 0))
        let saving = Task { await saver.save() }
        #expect(await TestWait.until(60) { gate.arrived }, "the write began")
        #expect(gate.heldOnMainThread == false, "the write runs off the main thread")
        #expect(sent.all.isEmpty && Self.onDisk(root) == nil, "nothing is sent while the write is held, and nothing is on disk yet")
        gate.open()
        #expect(await saving.value.isFailure == false)
        #expect(sent.all == [SentAt(gateOpen: true, onDisk: 5, upserts: ["n1"])], "sent once, after the write, with the change on disk: \(sent.all)")
        #expect(!journal.lastWriteFailed && journal.isEmpty && Self.onDisk(root) == nil, "confirmed: the journal is emptied and its file goes")
    }

    struct SentAt: Sendable, Equatable { let gateOpen: Bool; let onDisk: Double?; let upserts: [String] }

    /// Holds a journal's write on its queue (a thread of GCD's, never the main one) until `open`.
    final class WriteGate: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var _arrived = false, _open = false, _onMain: Bool?
        var arrived: Bool { lock.withLock { _arrived } }
        var isOpen: Bool { lock.withLock { _open } }
        var heldOnMainThread: Bool? { lock.withLock { _onMain } }
        func hold() {
            let main = pthread_main_np() != 0
            lock.withLock { _arrived = true; _onMain = main }
            semaphore.wait()
        }
        func open() {
            lock.withLock { _open = true }
            semaphore.signal()
        }
    }

    /// A confirmed save empties the journal and its file goes; a change made while the save was
    /// on its way stays, with what the server now has as its base.
    @Test func aConfirmedSaveEmptiesTheJournal() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let journals = Self.journals(root)
        let project = try await Opened.open(server, journals)
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        project.canvas.add(Self.note("n2"))
        #expect(await project.saver.save().isFailure == false)
        #expect(project.journal.isEmpty && Self.onDisk(root) == nil)
        #expect(!FileManager.default.fileExists(atPath: CanvasJournalStore(root: root).url(for: Self.anna).path), "an empty journal is not kept")

        // A change while a save is on its way.
        server.holdNext()
        project.canvas.move(["n1"], by: CGSize(width: 10, height: 0))       // x 50, sent
        let saving = Task { await project.saver.save() }
        try #require(await QuitCanvasSaveTests.until { server.started == 2 })
        project.canvas.move(["n1"], by: CGSize(width: 5, height: 0))        // x 55, not yet
        server.release()
        _ = await saving.value
        let entry = try #require(project.journal.entries["n1"])
        #expect(entry.node?.x == 55 && entry.base?.x == 50, "kept, and its base is what the server took")
        #expect(await project.saver.save().isFailure == false)
        #expect(project.journal.isEmpty && server.node("n1")?.x == 55)
    }

    /// A drag is many changes: at most one write per 200 ms, the last change in it; a flush
    /// writes at once.
    @Test func aDragIsWrittenAtMostOncePer200Milliseconds() async throws {
        let root = TestTemp.folder("journal")
        let journals = Self.journals(root, coalesce: .milliseconds(200))
        let project = Opened(api: JournalServer().api(), journals: journals, nodes: [Self.note("n1")])
        for _ in 0..<60 { project.canvas.move(["n1"], by: CGSize(width: 1, height: 0)) }
        #expect(project.journal.writes == 0 && Self.onDisk(root) == nil, "not one write per mouse event")
        // The write comes 200 ms after the first change; the bound is only against a hang (the
        // whole suite at once can keep the main actor busy for seconds).
        #expect(await QuitCanvasSaveTests.until(30) { project.journal.writes >= 1 }, "the coalesced write came")
        #expect(project.journal.writes == 1, "one write for the whole drag (\(project.journal.writes))")
        #expect(Self.onDisk(root)?.entries.first?.node?.x == 60, "the last change is in it")
        project.canvas.move(["n1"], by: CGSize(width: 1, height: 0))
        project.journal.flush()                                             // a close, a quit, a sign-out
        #expect(project.journal.writes == 2 && Self.onDisk(root)?.entries.first?.node?.x == 61)
        #expect(Self.onDisk(root)?.entries.first?.base?.x == 0, "the first base stays")
    }

    // MARK: Quit, and the next open

    /// Where the save at quit hangs: held at the server, unanswered; or still on its way, not yet
    /// at the server (on a loaded Mac it reached the server only after the quit's limit, and after
    /// the test had let the held answer go: flake2, block jreplay).
    enum QuitHang: String, CaseIterable, Sendable { case atTheServer, onItsWay }

    /// The run that quit has nothing more on its way: its one save reached the server and its
    /// answer came back and was handled. Not "as many answers as requests": that holds at once
    /// when the save has not reached the server yet (0 == 0), which is what flake2 waited on.
    static func quitSaveIsOver(_ server: JournalServer, _ project: Opened) -> Bool {
        server.started == 1 && server.answered == 1 && !project.saver.isSaving
    }

    /// The save at quit does not go through (it hangs past the quit's limit; the process is then
    /// gone): the journal is on this Mac, and the next open sends it in ONE PATCH, counted by the
    /// server, after which the journal is empty. Both ways it can hang; the test waits for the
    /// quit's save to be over (refused) before the next open, since in a test the run that quit is
    /// still here and a late 200 would confirm and empty its journal (see the test below).
    @Test(arguments: QuitHang.allCases)
    func aFailedSaveAtQuitLeavesTheJournalAndTheNextOpenReplaysIt(hang: QuitHang) async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let onItsWay = SendGate(open: hang == .atTheServer)
        defer { onItsWay.open() }
        let project = try await Opened.open(server, Self.journals(root), onItsWay: onItsWay)
        let register = OpenProjectSessions()
        register.opened(project)
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        project.canvas.add(Self.note("n2"))
        project.canvas.remove(["n1"])
        project.canvas.add(Self.note("n1", x: 70, text: "Ring Bo"))        // back, changed
        server.holdNext()
        let cleanup = QuitCanvasSaveTests.Quit().cleanup(register, server: nil, within: 0.2)
        await cleanup.run()
        #expect(cleanup.pending == [.saveCanvases], "the save at quit did not go through")
        if hang == .atTheServer {
            try #require(await TestWait.until { server.started == 1 }, "the save at quit is held at the server")
        }
        // The process ends here. Its save is answered later, refused.
        server.patchStatus = 503
        server.release()
        if hang == .onItsWay {
            #expect(!Self.quitSaveIsOver(server, project), "not over: the save has not reached the server")
            onItsWay.open()
        }
        try #require(await TestWait.until { Self.quitSaveIsOver(server, project) }, "the late answer came, and was handled")
        #expect(server.patches.isEmpty, "refused")

        let file = try #require(Self.onDisk(root), "the journal is on this Mac")
        #expect(file.entries.map(\.nodeId) == ["n1", "n2"] && file.projectName == "Filmen")
        #expect(file.entries[0].base?.x == 0 && file.entries[0].node?.x == 70 && file.entries[0].op == .upsert)

        // Flimmer started again: a new process reads the file, the project opens.
        server.patchStatus = 200
        let before = server.started
        let again = try await Opened.open(server, Self.journals(root))
        #expect(again.journal.entries.count == 2)
        await again.replay.run()
        #expect(again.replay.status == .done && again.replay.conflicts.isEmpty)
        #expect(server.started - before == 1 && server.patches.count == 1, "one PATCH for all of it")
        #expect(server.patches.first?.upserts == ["n1", "n2"])
        #expect(server.node("n1")?.text == "Ring Bo" && server.node("n2") != nil)
        #expect(again.canvas.nodesByID["n1"]?.x == 70, "and the canvas shows it")
        #expect(again.journal.isEmpty && Self.onDisk(root) == nil)
    }

    /// flake2's failure, in the order it came, held there by a gate: the save at
    /// quit reached the server only after the test had let the held answer go and checked
    /// "answered == started" (0 == 0), and it was taken (200). The run that quit, still alive in
    /// the test (a real quit ends the process, and with it this journal object), was confirmed by
    /// that answer and removed its file between the reopen's GET and the reopen's read of the
    /// journal: 0 entries, nothing to replay, and the canvas as the GET had it. Nothing is lost:
    /// the server has every change, from that one PATCH.
    @Test func aSaveAtQuitThatReachesTheServerLateIsConfirmedByItsOwnRunAndKeptThere() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let onItsWay = SendGate()
        defer { onItsWay.open() }
        let project = try await Opened.open(server, Self.journals(root), onItsWay: onItsWay)
        let register = OpenProjectSessions()
        register.opened(project)
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        project.canvas.add(Self.note("n2"))
        project.canvas.remove(["n1"])
        project.canvas.add(Self.note("n1", x: 70, text: "Ring Bo"))
        server.holdNext()
        let cleanup = QuitCanvasSaveTests.Quit().cleanup(register, server: nil, within: 0.2)
        await cleanup.run()
        #expect(cleanup.pending == [.saveCanvases])
        server.patchStatus = 503
        server.release()
        #expect(server.started == 0 && server.answered == server.started, "flake2's wait held at once: nothing had reached the server")
        #expect(Self.onDisk(root)?.entries.map(\.nodeId) == ["n1", "n2"], "the journal is on this Mac")
        server.patchStatus = 200
        let before = server.started

        // The reopen in its two steps (`Opened.open`): the GET, then the journal is read. Between
        // them the late save reaches the server, is taken, and the old run confirms it.
        let api = server.api()
        let nodes = try await api.canvasNodes(projectId: Self.anna.projectId)
        onItsWay.open()
        try #require(await TestWait.until { project.journal.isEmpty && !project.saver.isSaving }, "the old run's save was confirmed")
        let again = Opened(api: api, journals: Self.journals(root), nodes: nodes)
        #expect(again.journal.entries.isEmpty, "flake2's 0 entries: the old run removed the file")
        await again.replay.run()
        #expect(again.replay.status == .idle, "nothing to replay (flake2: not .done)")
        #expect(again.canvas.nodesByID["n1"]?.x == 0, "the canvas as the GET had it (flake2: 0.0)")
        #expect(server.started - before == 1 && server.patches.count == 1 && server.patches.first?.upserts == ["n1", "n2"],
                "the one PATCH is the old run's")
        #expect(server.node("n1")?.text == "Ring Bo" && server.node("n1")?.x == 70 && server.node("n2") != nil, "nothing lost: the server has it")
        #expect(Self.onDisk(root) == nil)
    }

    // MARK: Conflicts

    /// The server changed the node meanwhile: a conflict, and NO PATCH. Esc leaves the journal for
    /// the next open; Behåll mina sends it; Ta serverns drops it, and the canvas shows the server's.
    @Test func aNodeTheServerChangedIsAConflictAndNothingIsSent() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        for id in ["n1", "n2", "n3"] { server.put(Self.note(id)) }
        do {
            let project = try await Opened.open(server, Self.journals(root))
            for id in ["n1", "n2", "n3"] { project.canvas.move([id], by: CGSize(width: 40, height: 0)) }
            project.journal.flush()                                         // the window closed, the save refused
        }
        // Someone else meanwhile: n1's text, n2's place. n3 as it was.
        server.put(Self.note("n1", text: "Ring Cilla"))
        server.put(Self.note("n2", x: -30))

        let before = server.started
        let open = try await Opened.open(server, Self.journals(root))
        await open.replay.run()
        #expect(Set(open.replay.conflicts.map(\.id)) == ["n1", "n2"] && open.replay.showsConflicts)
        #expect(open.replay.conflicts.allSatisfy { !$0.deletedOnServer && $0.detail == "Ändrat på servern." })
        #expect(server.patches.count == 1 && server.patches[0].upserts == ["n3"], "only n3, which the server had as it was")
        #expect(server.node("n1")?.text == "Ring Cilla" && server.node("n2")?.x == -30, "nothing of the conflicts was sent")
        #expect(open.journal.entries.keys.sorted() == ["n1", "n2"])
        #expect(CanvasJournalReplay.message(count: 2).hasPrefix("2 objekt ändrades på servern"))

        // Esc: nothing chosen, the journal stays, and the next open asks again.
        open.replay.later()
        #expect(!open.replay.showsConflicts && open.journal.entries.count == 2)
        #expect(Self.onDisk(root)?.entries.map(\.nodeId) == ["n1", "n2"])
        open.replay.showAgain()
        #expect(open.replay.showsConflicts, "opened again from the canvas")
        let next = try await Opened.open(server, Self.journals(root))
        await next.replay.run()
        #expect(next.replay.conflicts.count == 2 && server.patches.count == 1, "asked again, nothing sent")

        // Behåll mina for n1: sent, and gone from the journal.
        await next.replay.keepMine(["n1"])
        #expect(server.patches.count == 2 && server.patches[1].upserts == ["n1"])
        #expect(server.node("n1")?.x == 40 && server.node("n1")?.text == "Ring Anna")
        // Ta serverns for n2: the entry goes, nothing is sent, the canvas has the server's.
        next.replay.takeServers(["n2"])
        #expect(server.patches.count == 2 && server.node("n2")?.x == -30)
        #expect(next.canvas.nodesByID["n2"]?.x == -30)
        #expect(next.replay.conflicts.isEmpty && !next.replay.showsConflicts)
        #expect(next.journal.isEmpty && Self.onDisk(root) == nil)
        #expect(server.started - before == 2)
    }

    /// Behåll mina on a node the server deleted meanwhile makes it again, and the sheet says so.
    @Test func keepMineOnANodeTheServerDeletedMakesItAgain() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        do {
            let project = try await Opened.open(server, Self.journals(root))
            project.canvas.update("n1") { $0.data["text"] = .string("Ring Anna i morgon") }
            project.journal.flush()
        }
        server.delete("n1")
        let open = try await Opened.open(server, Self.journals(root))
        await open.replay.run()
        let conflict = try #require(open.replay.conflicts.first)
        #expect(conflict.deletedOnServer && conflict.detail == "Borttaget på servern. Behåll mina skapar det igen.")
        #expect(server.started == 0 && server.node("n1") == nil)
        await open.replay.keepMine(["n1"])
        #expect(server.node("n1")?.text == "Ring Anna i morgon", "made again")
        #expect(open.canvas.nodesByID["n1"] != nil && open.journal.isEmpty)
    }

    /// A save whose answer was lost: the server has what the entry wants, so it is confirmed by
    /// that and nothing is sent; and a position read back as a 32-bit float is the same.
    @Test func whatTheServerHasAlreadyIsNotSentAgain() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1", x: 0.1))
        do {
            let project = try await Opened.open(server, Self.journals(root))
            project.canvas.move(["n1"], by: CGSize(width: 1.0 / 3.0, height: 0))
            project.journal.flush()
            #expect(project.journal.entries["n1"]?.base?.x == Double(Float(0.1)), "the base as the server gave it")
        }
        let open = try await Opened.open(server, Self.journals(root))
        await open.replay.run()
        #expect(open.replay.conflicts.isEmpty && server.patches.count == 1, "the float base is equal: sent")
        // Sent, and the answer lost: the journal had the entry still.
        let lost = try await Opened.open(server, Self.journals(root))
        lost.canvas.move(["n1"], by: CGSize(width: 1.0 / 7.0, height: 0))
        lost.journal.flush()
        let file = try #require(Self.onDisk(root))
        server.put(try #require(file.entries.first?.node))
        let reopened = try await Opened.open(server, Self.journals(root))
        await reopened.replay.run()
        #expect(server.patches.count == 1 && reopened.journal.isEmpty && reopened.replay.conflicts.isEmpty)
    }

    // MARK: The paths where nothing can be saved

    /// A 401 in the middle of an edit (the server ended the session): the journal stays, the
    /// replay sends nothing while signed out, and after the next sign-in as the same user it is
    /// sent with one PATCH. Another user does not get it.
    @Test func after401TheJournalIsKeptAndSentAfterTheNextSignIn() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let project = try await Opened.open(server, Self.journals(root))
        server.expired = true
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        let outcome = await project.saver.save()
        guard case .failed(let error) = outcome, case APIError.unauthorized = error else { Issue.record("not a 401: \(outcome)"); return }
        #expect(Self.onDisk(root)?.entries.map(\.nodeId) == ["n1"] && server.patches.isEmpty)
        await project.replay.run()
        #expect(project.replay.status == .signedOut && project.journal.entries.count == 1)

        // Signed in again: the same user. A new API client, and the project opens.
        server.expired = false
        let bo = try await Opened.open(server, Self.journals(root), owner: DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p1"))
        #expect(bo.journal.isEmpty, "another user on the same Mac")
        await bo.replay.run()
        #expect(server.patches.isEmpty)
        let anna = try await Opened.open(server, Self.journals(root), api: server.api(token: "new"))
        await anna.replay.run()
        #expect(server.patches.count == 1 && server.node("n1")?.x == 40 && anna.journal.isEmpty)
    }

    /// The project is gone from the server (deleted, emptied from the trash): the journal stays,
    /// the project list finds it, and Spara som nytt projekt makes a project with the whole canvas
    /// (from the journal's base) and takes the journal away once the new canvas is read back;
    /// Exportera writes the canvas to a file and takes nothing away; Avbryt
    /// (doing nothing) leaves it.
    @Test func aProjectGoneFromTheServerOffersSaveAsNewAndExport() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        server.put(CanvasNode(id: "g1", type: .group, x: 0, y: 0, width: 500, height: 500))
        server.put(Self.note("n9"))
        let journals = Self.journals(root)
        let project = try await Opened.open(server, journals)
        project.canvas.update("n1") { $0.groupId = "g1"; $0.data["text"] = .string("I ramen") }
        project.canvas.add(Self.note("n2"))
        project.canvas.remove(["n9"])
        server.gone("p1")
        #expect(await project.saver.save().isFailure, "404")
        await project.replay.run()
        #expect(project.replay.status == .projectGone && project.journal.entries.count == 3)

        // The workspace's list no longer has p1.
        let orphans = journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: ["p-other"])
        let orphan = try #require(orphans.first)
        #expect(orphans.count == 1 && orphan.projectName == "Filmen" && orphan.entries.count == 3)
        #expect(journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: ["p1"]).isEmpty, "a listed project is not gone")
        #expect(CanvasJournalRescue.message(orphan).hasPrefix("3 ändringar på canvasen i ”Filmen” väntar på den här Macen"))
        // Avbryt: nothing happens, it is still there next time.
        #expect(Self.journals(root).orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).count == 1)

        // Spara som nytt projekt, from the base: the canvas as the server had it.
        #expect(Set(orphan.base.map(\.id)) == ["n1", "g1", "n9"], "the base is the whole canvas before the changes")
        let made = try await CanvasJournalRescue.saveAsNewProject(orphan, api: server.api(), journals: journals)
        #expect(server.created == ["Filmen (återställd)"] && made.id == "p-new-1")
        let nodes = server.nodes(in: "p-new-1")
        #expect(nodes.count == 3, "n1 and g1 from the canvas, n2 new; n9 was removed")
        #expect(Set(nodes.map(\.id)).isDisjoint(with: ["n1", "g1", "n2", "n9"]), "new ids: the old ones may still be in the trash")
        let framed = try #require(nodes.first { $0.text == "I ramen" })
        #expect(nodes.first { $0.type == .group }?.id == framed.groupId, "the member follows its frame")
        #expect(Self.onDisk(root) == nil && journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: CanvasJournalStore(root: root).baseURL(for: Self.anna).path), "its base went with it")

        // Another project gone, Exportera.
        let other = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p2")
        server.put(Self.note("m1"), in: "p2")
        let second = try await Opened.open(server, journals, owner: other)
        second.canvas.move(["m1"], by: CGSize(width: 12, height: 0))
        second.journal.flush()
        let lost = try #require(journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).first)
        let file = TestTemp.folder("export").appendingPathExtension("json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(try CanvasJournalRescue.export(lost, to: file) == file.lastPathComponent)
        defer { try? FileManager.default.removeItem(at: file) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exported = try decoder.decode(CanvasJournalRescue.ExportFile.self, from: Data(contentsOf: file))
        #expect(exported.projectId == "p2" && exported.nodes.map(\.id) == ["m1"] && exported.nodes.first?.x == 12)
        #expect(exported.changes.first?.base?.x == 0)
        #expect(Self.onDisk(root, other)?.entries.map(\.nodeId) == ["m1"], "exported: the journal is still on this Mac")
        #expect(lost.files.count == 2 && lost.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "the journal and its base")
        #expect(!second.journal.retired && journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).count == 1,
                "still offered: Spara som nytt projekt can come after the export")
    }

    // MARK: The base

    /// Signing out removes the offline copy; the journal's base stays. A project gone after that
    /// is saved as a new project with ITS WHOLE CANVAS, not only the nodes the journal changed.
    @Test func aRescueAfterSigningOutHasTheWholeCanvas() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        for id in ["n1", "n2", "n3", "n4"] { server.put(Self.note(id, x: 10)) }
        server.put(CanvasNode(id: "g1", type: .group, x: 0, y: 0, width: 500, height: 500))
        do {
            let journals = Self.journals(root)
            let project = try await Opened.open(server, journals)
            project.canvas.update("n1") { $0.data["text"] = .string("Ring Bo") }
            project.journal.flush()                                         // the window closed, the save refused
            SignOutCanvasJournals.answer(.keep, journals: journals, userId: "user-anna")   // signed out, Behåll
        }
        server.gone("p1")
        // Signed in again, the list without p1. Nothing of the old project is in any offline copy.
        let journals = Self.journals(root)
        let orphan = try #require(journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).first)
        #expect(orphan.entries.count == 1 && orphan.base.count == 5, "one change, and the whole canvas beside it")
        let made = try await CanvasJournalRescue.saveAsNewProject(orphan, api: server.api(), journals: journals)
        let nodes = server.nodes(in: made.id)
        #expect(nodes.count == 5, "the whole canvas, not only the journal's node (\(nodes.count))")
        #expect(nodes.filter { $0.text == "Ring Bo" }.count == 1 && nodes.filter { $0.text == "Ring Anna" }.count == 3)
        #expect(nodes.contains { $0.type == .group })
        #expect(Self.onDisk(root) == nil && !FileManager.default.fileExists(atPath: CanvasJournalStore(root: root).baseURL(for: Self.anna).path))
    }

    /// The base is written once, when the first change begins to wait, and again only when the
    /// server confirms a save while changes still wait: a drag writes the journal, never the base.
    @Test func theBaseIsWrittenOnceUntilTheServerConfirms() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        server.put(Self.note("n2", x: 500))
        let project = try await Opened.open(server, Self.journals(root))
        let store = CanvasJournalStore(root: root)
        #expect(store.readBase(Self.anna) == .none && project.journal.baseWrites == 0, "nothing waits: no base")
        for step in 1...60 {
            project.canvas.move(["n1"], by: CGSize(width: 1, height: 0))
            if step % 10 == 0 { project.journal.flush() }                   // six journal writes
        }
        #expect(project.journal.writes == 6)
        #expect(project.journal.baseWrites == 1, "one base for the whole drag (\(project.journal.baseWrites))")
        guard case .file(let base) = store.readBase(Self.anna) else { Issue.record("no base on disk"); return }
        #expect(base.nodes.map(\.id) == ["n1", "n2"] && base.nodes.first?.x == 0, "the canvas as the server had it")

        // A confirmed save while a change still waits: the base follows the server, once.
        server.holdNext()
        let saving = Task { await project.saver.save() }                    // n1 at 60
        try #require(await QuitCanvasSaveTests.until { server.started == 1 })
        project.canvas.move(["n2"], by: CGSize(width: 5, height: 0))        // waits
        server.release()
        #expect(await saving.value.isFailure == false)
        #expect(project.journal.baseWrites == 2 && project.journal.entries.keys.sorted() == ["n2"])
        guard case .file(let next) = store.readBase(Self.anna) else { Issue.record("no base on disk"); return }
        #expect(next.nodes.first { $0.id == "n1" }?.x == 60 && next.nodes.first { $0.id == "n2" }?.x == 500)
        // Everything confirmed: the journal and its base go.
        #expect(await project.saver.save().isFailure == false)
        #expect(project.journal.isEmpty && store.readBase(Self.anna) == .none && project.journal.base == nil)
        // The next change starts a new base, from the canvas as the server now has it.
        project.canvas.move(["n1"], by: CGSize(width: 1, height: 0))
        #expect(project.journal.baseWrites == 3)
        guard case .file(let fresh) = store.readBase(Self.anna) else { Issue.record("no base on disk"); return }
        #expect(fresh.nodes.first { $0.id == "n1" }?.x == 60 && fresh.nodes.first { $0.id == "n2" }?.x == 505)
    }

    // MARK: Collaborators' changes in the base

    /// A collaborator's changes over the bridge (an upsert, a removal, a snapshot after a
    /// reconnect), on nodes this Mac has not touched, are in the base: a project gone after a
    /// sign-out is saved as new with them. Before, the base had those nodes as they were when this
    /// Mac's first change began to wait.
    @Test func aCollaboratorsChangeOnAnUntouchedNodeIsInTheRescuedProject() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        for id in ["n1", "n2", "n3", "n4"] { server.put(Self.note(id, x: 10)) }
        do {
            let journals = Self.journals(root)
            let project = try await Opened.open(server, journals)
            project.canvas.update("n1") { $0.data["text"] = .string("Ring Bo") }   // this Mac's change: the base is made
            // Someone else, over the bridge: n2's text, n3 removed, then a snapshot with n4 moved and n5 new.
            let cilla = Self.note("n2", x: 10, text: "Ring Cilla")
            project.canvas.apply(.upserted([cilla]))
            project.canvas.apply(.removed(["n3"]))
            project.canvas.apply(.snapshot([Self.note("n1", x: 10, text: "Ring Bo"), cilla, Self.note("n4", x: 300), Self.note("n5", text: "Ny")]))
            #expect(project.journal.entries.keys.sorted() == ["n1"], "the bridge adds no entry")
            project.journal.flush()                                         // the window closed, the save refused
            SignOutCanvasJournals.answer(.keep, journals: journals, userId: "user-anna")   // signed out, Behåll
        }
        server.gone("p1")
        let journals = Self.journals(root)
        let orphan = try #require(journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).first)
        let made = try await CanvasJournalRescue.saveAsNewProject(orphan, api: server.api(), journals: journals)
        let nodes = server.nodes(in: made.id)
        #expect(nodes.count == 4, "n1, n2, n4 and n5; n3 was removed (\(nodes.count))")
        #expect(nodes.compactMap(\.text).sorted() == ["Ny", "Ring Anna", "Ring Bo", "Ring Cilla"], "\(nodes.compactMap(\.text).sorted())")
        #expect(nodes.first { $0.text == "Ring Anna" }?.x == 300, "n4 where the snapshot had it")
    }

    /// A collaborator's change over the bridge on a node in the journal leaves its base as it was,
    /// the entry's and the base file's, so the replay still finds the conflict and sends nothing.
    @Test func aCollaboratorsChangeOnAJournalNodeKeepsItsBaseAndIsStillAConflict() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        for id in ["n1", "n2"] { server.put(Self.note(id)) }
        let journals = Self.journals(root)
        let project = try await Opened.open(server, journals)
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))      // this Mac's change, not saved
        // Someone else changes n1, and n2: over the bridge, and on the server.
        let theirs = Self.note("n1", text: "Ring Cilla")
        server.put(theirs)
        project.canvas.apply(.upserted([theirs, Self.note("n2", x: 7)]))
        project.canvas.apply(.snapshot([theirs, Self.note("n2", x: 7)]))
        journals.flushAll()                                                 // the journal and the base on disk
        let entry = try #require(project.journal.entries["n1"])
        #expect(entry.base?.text == "Ring Anna" && entry.base?.x == 0, "the entry's base: n1 as it was when this Mac's change began")
        guard case .file(let base) = CanvasJournalStore(root: root).readBase(Self.anna) else { Issue.record("no base on disk"); return }
        #expect(base.nodes.first { $0.id == "n1" }?.text == "Ring Anna", "the journal node's base is not touched")
        #expect(base.nodes.first { $0.id == "n2" }?.x == 7, "the untouched node's base follows the bridge")
        // The project opens again: the replay.
        let next = try await Opened.open(server, journals)
        await next.replay.run()
        #expect(next.replay.conflicts.map(\.id) == ["n1"] && next.replay.showsConflicts, "still a conflict")
        #expect(server.started == 0 && server.node("n1")?.text == "Ring Cilla", "nothing of the conflict was sent")
    }

    /// What the bridge brings is written to the base at the confirmations' pace: many updates
    /// within one pace give one write, with the last of them; and none while nothing waits.
    @Test func theBridgeWritesTheBaseAtMostOncePerPace() async throws {
        let root = TestTemp.folder("journal")
        let journals = Self.journals(root, basePace: .milliseconds(200))
        let project = Opened(api: JournalServer().api(), journals: journals, nodes: [Self.note("n1"), Self.note("n2")])
        let store = CanvasJournalStore(root: root)
        for x in 1...20 { project.canvas.apply(.upserted([Self.note("n2", x: Double(x))])) }
        #expect(project.journal.baseWrites == 0 && store.readBase(Self.anna) == .none, "nothing waits: no base")
        project.canvas.move(["n1"], by: CGSize(width: 40, height: 0))      // a change waits: the base is made
        #expect(project.journal.baseWrites == 1)
        for x in 21...80 { project.canvas.apply(.upserted([Self.note("n2", x: Double(x))])) }
        #expect(project.journal.baseWrites == 1, "not one write per bridge update (\(project.journal.baseWrites))")
        // The write comes 200 ms after the first update; the bound is only against a hang.
        #expect(await QuitCanvasSaveTests.until(30) { project.journal.baseWrites >= 2 }, "the paced write came")
        #expect(project.journal.baseWrites == 2, "one write for all 60 (\(project.journal.baseWrites))")
        guard case .file(let base) = store.readBase(Self.anna) else { Issue.record("no base on disk"); return }
        #expect(base.nodes.first { $0.id == "n2" }?.x == 80, "the last update is in it")
    }

    /// The base is written atomically too: an interruption before the rename leaves the old base
    /// whole. A base that cannot be read is moved aside and kept, as the journal is.
    @Test func theBaseIsWrittenAtomicallyAndAnUnreadableOneIsMovedAside() throws {
        let root = TestTemp.folder("journal")
        let store = CanvasJournalStore(root: root)
        let old = CanvasBaseFile(nodes: [Self.note("n1")])
        try store.writeBase(old, for: Self.anna)
        let new = CanvasBaseFile(nodes: (0..<2000).map { Self.note("n\($0)", x: 2) })
        struct Crash: Error {}
        var whileWriting: CanvasJournalStore.BaseReadResult?
        #expect(throws: Crash.self) {
            try store.writeBase(new, for: Self.anna) {
                whileWriting = store.readBase(Self.anna)
                throw Crash()
            }
        }
        #expect(whileWriting == .file(old) && store.readBase(Self.anna) == .file(old))
        let url = store.baseURL(for: Self.anna)
        #expect(url.lastPathComponent == "p1.base.json")
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
        #expect(store.projectFiles(userId: "user-anna").isEmpty, "a base is not a journal")

        let garbage = Data("{\"version\":1,\"nodes\":[{".utf8)
        try garbage.write(to: url)
        let journal = Self.journals(root).journal(for: Self.anna, projectName: "Filmen")
        let aside = try #require(journal.baseMovedAside)
        let kept = try Data(contentsOf: aside)
        #expect(aside.lastPathComponent.hasPrefix("p1.base.unreadable-") && kept == garbage, "kept as it was")
        #expect(journal.base == nil && store.projectFiles(userId: "user-anna").isEmpty)
    }

    /// The base on the biggest canvas in these tests (2000 notes, as in the atomic-write test
    /// above): its size and the time of one write (temporary file, F_FULLFSYNC, rename, the
    /// folder's fsync), as the journal does it on the main actor. Measured for block jreplay; the
    /// numbers are printed, and only a generous ceiling is asserted.
    @Test func theBaseOfTheBiggestCanvasIsMeasured() throws {
        let root = TestTemp.folder("journal")
        let store = CanvasJournalStore(root: root)
        let base = CanvasBaseFile(nodes: (0..<2000).map { Self.note("n\($0)", x: Double($0)) })
        let clock = ContinuousClock()
        var times: [Duration] = []
        for _ in 0..<3 { times.append(try clock.measure { try store.writeBase(base, for: Self.anna) }) }
        let size = try FileManager.default.attributesOfItem(atPath: store.baseURL(for: Self.anna).path)[.size] as? Int
        let bytes = try #require(size)
        let ms = times.map { Double($0.components.seconds) * 1000 + Double($0.components.attoseconds) / 1e15 }
        print("jreplay base measurement: 2000 nodes, \(bytes) bytes, writes \(ms.map { String(format: "%.1f", $0) }.joined(separator: ", ")) ms")
        #expect(bytes < 5_000_000, "\(bytes) bytes")
        #expect(times.allSatisfy { $0 < .seconds(5) }, "\(ms) ms")
    }

    // MARK: The file

    /// An interruption between the temporary file and the rename (a crash, a full disk) leaves
    /// the journal that was there whole; the half-done write is not taken for a journal.
    @Test func anInterruptedWriteLeavesThePreviousJournalWhole() throws {
        let root = TestTemp.folder("journal")
        let store = CanvasJournalStore(root: root)
        let old = CanvasJournalFile(projectName: "Filmen", entries: [CanvasJournalEntry(nodeId: "n1", op: .upsert, node: Self.note("n1", x: 1), base: nil)])
        try store.write(old, for: Self.anna)
        let new = CanvasJournalFile(projectName: "Filmen", entries: (0..<500).map {
            CanvasJournalEntry(nodeId: "n\($0)", op: .upsert, node: Self.note("n\($0)", x: 2), base: Self.note("n\($0)"))
        })
        struct Crash: Error {}
        var whileWriting: CanvasJournalStore.ReadResult?
        #expect(throws: Crash.self) {
            try store.write(new, for: Self.anna) {
                whileWriting = store.read(Self.anna)       // the new one is written whole, not yet in place
                throw Crash()
            }
        }
        #expect(whileWriting == .file(old), "in the middle of the write the journal is the old one, whole")
        #expect(store.read(Self.anna) == .file(old), "and after it")
        // A temporary file a crash left behind is not a journal.
        let stray = store.url(for: Self.anna).deletingLastPathComponent().appendingPathComponent(".p1.json.crash.tmp")
        try Data("{\"half".utf8).write(to: stray)
        #expect(store.projectFiles(userId: "user-anna").map(\.lastPathComponent) == ["p1.json"])
        try store.write(new, for: Self.anna)
        #expect(store.read(Self.anna) == .file(new))
    }

    /// A journal that cannot be read is moved aside with a warning, never deleted, and the
    /// project starts a new one beside it.
    @Test func anUnreadableJournalIsMovedAsideAndNotDeleted() throws {
        let root = TestTemp.folder("journal")
        let store = CanvasJournalStore(root: root)
        let url = store.url(for: Self.anna)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let garbage = Data("{\"version\":1,\"entries\":[{\"nodeId\":".utf8)
        try garbage.write(to: url)
        let journal = Self.journals(root).journal(for: Self.anna, projectName: "Filmen")
        #expect(journal.wasUnreadable && journal.isEmpty)
        let aside = try #require(journal.movedAside)
        #expect(aside.lastPathComponent.hasPrefix("p1.unreadable-") && aside.pathExtension == "json")
        #expect(try Data(contentsOf: aside) == garbage, "kept as it was")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        canvas.journal = journal
        canvas.move(["n1"], by: CGSize(width: 3, height: 0))
        journal.flush()
        #expect(Self.onDisk(root)?.entries.count == 1, "a new journal")
        #expect(FileManager.default.fileExists(atPath: aside.path), "the old one is still there")
        #expect(store.projectFiles(userId: "user-anna").map(\.lastPathComponent) == ["p1.json"], "not counted as a project's journal")
        let replay = CanvasJournalReplay(journal: journal, saver: CanvasSaver(canvas: canvas) { _, _ in }, canvas: canvas) { [] }
        #expect(replay.unreadableNotice?.contains(aside.lastPathComponent) == true)
    }

    /// Another user, or another workspace, on the same Mac does not see the journal; an id never
    /// reaches outside the user's folder.
    @Test func anotherUserOrWorkspaceDoesNotSeeTheJournal() throws {
        let root = TestTemp.folder("journal")
        let journals = Self.journals(root)
        let anna = journals.journal(for: Self.anna, projectName: "Filmen")
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        canvas.journal = anna
        canvas.move(["n1"], by: CGSize(width: 3, height: 0))
        anna.flush()

        let again = Self.journals(root)
        #expect(again.journal(for: DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p1"), projectName: "").isEmpty)
        #expect(again.journal(for: DraftOwner(userId: "user-anna", workspaceId: "ws-2", projectId: "p1"), projectName: "").isEmpty)
        #expect(again.journal(for: Self.anna, projectName: "Filmen").entries.count == 1)
        #expect(again.orphans(userId: "user-bo", workspaceId: "ws-1", listed: []).isEmpty)
        #expect(again.orphans(userId: "user-anna", workspaceId: "ws-2", listed: []).isEmpty)
        #expect(SignOutCanvasJournals.question(again, userId: "user-bo") == nil)
        let odd = CanvasJournalStore(root: root).url(for: DraftOwner(userId: "../user-anna", workspaceId: "ws/1", projectId: ".."))
        #expect(odd.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") && !odd.path.contains("/../"))
    }

    /// No key or password is in the file; it is the user's own (0600, folders 0700).
    @Test func noKeyEndsUpInTheFile() throws {
        let root = TestTemp.folder("journal")
        let key = "sk-or-v1-0123456789abcdef0123456789abcdef"
        let settings = WorkspaceSettingsDraft()
        settings.keys[.openrouter] = key
        settings.custom.apiKey = key
        let journal = Self.journals(root).journal(for: Self.anna, projectName: "Filmen")
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        canvas.journal = journal
        canvas.editor = CanvasEditor(userId: "user-anna", name: "Anna")
        canvas.update("n1") { $0.data["text"] = .string("Ring Anna") }
        canvas.add(CanvasNode(id: "img", type: .image, x: 0, y: 0, width: 10, height: 10, data: ["url": .string("/uploads/a.png"), "prompt": .string("Ett torg")]))
        canvas.remove(["n1"])
        journal.flush()

        let url = CanvasJournalStore(root: root).url(for: Self.anna)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains(key) && !text.contains("sk-or-"))
        func names(_ value: JSONValue) -> [String] {
            switch value {
            case .object(let o): o.keys.map { $0.lowercased() } + o.values.flatMap(names)
            case .array(let a): a.flatMap(names)
            default: []
            }
        }
        let fields = names(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
        for secret in ["key", "apikey", "password", "token", "accesstoken", "refreshtoken", "secret", "keys"] {
            #expect(!fields.contains(secret), "a field for secrets: \(secret)")
        }
        let files = FileManager.default
        #expect(try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
        // The base beside it, the same.
        let baseURL = CanvasJournalStore(root: root).baseURL(for: Self.anna)
        let baseText = try String(contentsOf: baseURL, encoding: .utf8)
        #expect(!baseText.contains(key) && !baseText.contains("sk-or-"))
        let baseFields = names(try JSONDecoder().decode(JSONValue.self, from: Data(baseText.utf8)))
        for secret in ["key", "apikey", "password", "token", "secret"] { #expect(!baseFields.contains(secret), "the base: \(secret)") }
        #expect(try files.attributesOfItem(atPath: baseURL.path)[.posixPermissions] as? Int == 0o600)
        for folder in [url.deletingLastPathComponent(), url.deletingLastPathComponent().deletingLastPathComponent(), root] {
            #expect(try files.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700, "\(folder.lastPathComponent)")
        }
    }

    /// Signing out asks as for the drafts: Behåll (the default, and Esc) leaves them for the same
    /// user's next sign-in; Släng removes them, also from an open window, and nothing writes them back.
    @Test func signingOutAsksKeepOrDiscard() throws {
        let root = TestTemp.folder("journal")
        let journals = Self.journals(root)
        #expect(SignOutCanvasJournals.question(journals, userId: "user-anna") == nil, "nothing waiting: no question")
        let journal = journals.journal(for: Self.anna, projectName: "Filmen")
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        canvas.journal = journal
        canvas.move(["n1"], by: CGSize(width: 3, height: 0))                // not written yet: the question flushes first
        let bo = journals.journal(for: DraftOwner(userId: "user-bo", workspaceId: "ws-1", projectId: "p1"), projectName: "")
        let boCanvas = CanvasModel(nodes: [Self.note("n1")])
        boCanvas.journal = bo
        boCanvas.move(["n1"], by: CGSize(width: 3, height: 0))
        #expect(SignOutCanvasJournals.question(journals, userId: "user-anna") == 1)
        #expect(SignOutCanvasJournals.title(count: 2) == "Ändringar på canvasen i 2 projekt har inte sparats på servern.")
        #expect(SignOutCanvasJournals.defaultAnswer == .keep && SignOutCanvasJournals.escapeAnswer == .keep)
        SignOutCanvasJournals.answer(.keep, journals: journals, userId: "user-anna")
        #expect(SignOutCanvasJournals.question(Self.journals(root), userId: "user-anna") == 1, "Behåll: still there")

        SignOutCanvasJournals.answer(.discard, journals: journals, userId: "user-anna")
        canvas.move(["n1"], by: CGSize(width: 3, height: 0))                // the open window after Släng
        journals.flushAll()
        #expect(SignOutCanvasJournals.question(Self.journals(root), userId: "user-anna") == nil, "Släng: gone")
        #expect(SignOutCanvasJournals.question(Self.journals(root), userId: "user-bo") == 1, "another user's are not touched")
    }

    /// The close question says the changes are kept on this Mac when they are (fix1b's
    /// "Ändringarna kunde inte sparas"), and the old words when they are not.
    @Test func theCloseQuestionSaysTheChangesAreKeptOnThisMac() {
        let kept = bothLanguages { ProjectCloseGuard.message(projectName: "Filmen", kept: true) }
        #expect(kept.sv == "Ändringar på canvasen i ”Filmen” har inte sparats på servern. De sparas på den här Macen och skickas när projektet öppnas igen.")
        #expect(kept.en == "Changes on the canvas in “Filmen” have not been saved on the server. They are kept on this Mac and sent when the project opens again.")
        #expect(ProjectCloseGuard.message(projectName: "Filmen").hasSuffix("Stänger du projektet nu går de förlorade."), "without a journal")
        let notice = ProjectTrashedNotice(projectId: "p1", projectName: "Filmen", unsaved: UnsavedWork(canvasChanged: 2, canvasKeptOnThisMac: true))
        #expect(notice.unsaved.lines.contains("Ändringarna på canvasen finns kvar på den här Macen."))
    }

    // MARK: Nothing removes it silently

    /// Nothing removes the journal but a confirmed save or the user's own choice, by the source:
    /// every removal of a file or a folder is in CanvasJournal.swift, and each caller is one of those.
    @Test @concurrent nonisolated func nothingRemovesTheJournalButAConfirmedSaveOrAChoice() async throws {
        let kit = "Packages/SparkKit/Sources/SparkKit"
        let journal = try AppSource.read("\(kit)/Sync/CanvasJournal.swift")
        let code = journal.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        func count(_ text: String, in source: String) -> Int { source.components(separatedBy: text).count - 1 }

        // Files: the project's journal (empty, or the user's choice), the user's folder (Släng); the
        // write's own temporary file is removed by the shared atomic write.
        #expect(count("removeItem(", in: code) == 2)
        #expect(code.contains("try DurableFile.writeAtomically("))
        let durable = try AppSource.read("\(kit)/Support/DurableFile.swift")
        #expect(count("removeItem(", in: durable) == 1)
        #expect(durable.contains("defer { if !renamed { try? files.removeItem(at: temporary) } }"), "only the write's own temporary file")
        let remove = try #require(AppSource.body(of: "func remove(_ owner: DraftOwner) throws", in: code))
        #expect(remove.contains("removeItem(at: url)"))
        #expect(count("store.remove(", in: code) == 2, "writeNow and retire")
        let write = try #require(AppSource.body(of: "private func writeNow()", in: code))
        #expect(write.contains("try writer.sync { if empty { try store.remove(owner) } else { try store.write(file, for: owner) } }")
                && write.contains("let (store, owner, file, empty) = (store, owner, file, entries.isEmpty)") && write.contains("if empty { base = nil }"),
                "the files go only when no entry is left")
        // The off-main write writes, and never removes.
        let offMain = try #require(AppSource.body(of: "public func startFlushOffMain() -> OffMainWrite?", in: code))
        #expect(offMain.contains("do { try store.write(file, for: owner); done.finish(nil) }") && !offMain.contains("store.remove("))
        #expect(offMain.contains("guard !entries.isEmpty else { writeNow(); return nil }"), "an empty journal goes as flush does it")
        #expect(!write.contains("writeBase"), "the base is not written with the journal")
        #expect(remove.contains("for url in [url(for: owner), baseURL(for: owner)]"), "the journal and its base, together")
        let retire = try #require(AppSource.body(of: "func retire(_ owner: DraftOwner) throws", in: code))
        #expect(retire.contains("try store.remove(owner)"))
        #expect(count(".removeAllJournals(userId:", in: code) == 1)
        let discard = try #require(AppSource.body(of: "func discardAll(userId: String)", in: code))
        #expect(discard.contains("store.removeAllJournals(userId: userId)"))
        let answer = try #require(AppSource.body(of: "public static func answer(_ answer: Answer, journals: CanvasJournals", in: code))
        #expect(answer.contains("case .discard: journals.discardAll(userId: userId)") && answer.contains("case .keep: journals.flushAll()"))
        #expect(count("discardAll(userId:", in: code) == 2, "its declaration and Släng")
        #expect(code.contains("do { try FileManager.default.moveItem(at: url, to: target); return target } catch { return nil }"), "an unreadable one is moved, not removed")
        // The journal and its base are read the same way: an unreadable one is moved aside.
        let read = try #require(AppSource.body(of: "private func readFile<T: Decodable>(_ type: T.Type, at url: URL) -> Read<T>", in: code))
        #expect(read.contains("let aside = moveAside(url)") && !read.contains("remove"))
        let reads = try HitTargetTests.part(of: code, from: "public func read(_ owner: DraftOwner) -> ReadResult", to: "private enum Read<T>")
        #expect(reads.contains("readFile(CanvasJournalFile.self, at: url(for: owner))") && reads.contains("readFile(CanvasBaseFile.self, at: baseURL(for: owner))"))

        // Entries: only a confirmed save, Ta serverns, and the user's retirement take them away.
        for (signature, may) in [("public func confirmed(upserts: [CanvasNode], removals: [String])", true),
                                 ("public func takeServers(_ ids: Set<String>, server:", true),
                                 ("func retire() {", true),
                                 ("public func flush()", false), ("private func changed()", false), ("private func writeBase()", false),
                                 ("public func startFlushOffMain()", false), ("public func finish(_ write: OffMainWrite?)", false)] {
            let body = try #require(AppSource.body(of: signature, in: code), "\(signature)")
            let takes = body.contains("] = nil") || body.contains("entries = [:]") || body.contains("removeValue")
            #expect(takes == may, "\(signature)")
        }
        // record's default closure ({ [] }) would end the brace count early: read it to the next declaration.
        let record = try HitTargetTests.part(of: code, from: "public func record(before:", to: "public func confirmed(upserts: [CanvasNode], removals: [String])")
        #expect(!record.contains("] = nil") && !record.contains("entries = [:]") && !record.contains("removeValue"), "a change never takes an entry away")
        #expect(record.contains("if base == nil {"), "the base is made only when there is none")
        #expect(count("] = nil", in: code) == 4, "confirmed (2), takeServers (1), CanvasJournals.retire's own list (1)")
        #expect(count("entries = [:]", in: code) == 1 && count("removeValue", in: code) == 1, "the base's, in confirmed")

        // Their callers. The saver confirms only after the server answered; the replay confirms
        // only what the server has already, and drops only on Ta serverns.
        let saver = try AppSource.read("\(kit)/Sync/CanvasSaver.swift")
        let save = try #require(AppSource.body(of: "public func save() async -> Outcome", in: saver))
        // The write begins when the save is asked for, off the main actor, and the send waits for it:
        // on disk before it is sent.
        let begin = try #require(save.range(of: "let written = journal?.startFlushOffMain()")), task = try #require(save.range(of: "let task = Task"))
        #expect(begin.upperBound < task.lowerBound, "the write begins before the save's task")
        let sent = try #require(save.range(of: "try await send(changes.upserts, changes.removals)"))
        let finished = try #require(save.range(of: "await journal?.finish(written)"))
        #expect(finished.upperBound < sent.lowerBound, "on disk before it is sent")
        let confirmed = try #require(save.range(of: "journal?.confirmed(upserts: changes.upserts, removals: changes.removals)"))
        #expect(sent.upperBound < confirmed.lowerBound, "confirmed only after the server answered")
        #expect(save.components(separatedBy: "} catch {").last?.contains("confirmed") == false, "a failure confirms nothing")
        let replay = try AppSource.read("\(kit)/Sync/CanvasJournalReplay.swift")
        #expect(count("journal.confirmed(", in: replay) == 1 && replay.contains("if !done.isEmpty {"))
        #expect(count("journal.takeServers(", in: replay) == 1)
        let takeServers = try #require(AppSource.body(of: "public func takeServers(_ ids: Set<String>)", in: replay))
        #expect(takeServers.contains("journal.takeServers("))
        let run = try #require(AppSource.body(of: "public func run() async", in: replay))
        #expect(!run.contains("takeServers") && !run.contains("keepMine"), "nothing is chosen automatically")
        #expect(count("journals.retire(orphan.owner)", in: replay) == 1, "Spara som nytt projekt only, after it went through")
        let saveAsNew = try HitTargetTests.part(of: replay, from: "public static func saveAsNewProject(", to: "/// The file Exportera writes.")
        let patched = try #require(saveAsNew.range(of: "try await api.saveCanvasChanges(")), retired = try #require(saveAsNew.range(of: "try journals.retire("))
        let readBack = try #require(saveAsNew.range(of: "guard Set(nodes.map(\\.id)).isSubset(of: Set(back.map(\\.id))) else { throw NotReadBack() }"))
        #expect(patched.upperBound < readBack.lowerBound && readBack.upperBound < retired.lowerBound, "saved, read back, then the journal goes")
        let export = try #require(AppSource.body(of: "public static func export(", in: replay))
        #expect(!export.contains("retire") && !export.contains("remove") && !export.contains("journals"), "Exportera takes nothing away")

        // Nowhere else in SparkKit or the app.
        for file in AppSource.swiftFiles(under: kit) + AppSource.swiftFiles(under: "App/Sources")
        where !file.hasSuffix("Sync/CanvasJournal.swift") && !file.hasSuffix("Sync/CanvasJournalReplay.swift")
            // The script journal's own (its removals: ScriptJournalTests.nothingRemovesAScriptJournalButAConfirmationOrAChoice).
            && !file.hasSuffix("Screenplay/ScriptJournal.swift") && !file.hasSuffix("Screenplay/ScreenplaySession.swift")
            // Its rescue and sign-out (ScriptJournalAppTests: read back before a journal goes).
            && !file.hasSuffix("Screenplay/ScriptJournalRescue.swift") {
            let source = try AppSource.read(file)
            #expect(!source.contains("discardAll(userId:") && !source.contains("removeAllJournals(") && !source.contains(".retire(orphan"), "\(file)")
            #expect(!source.contains("\"Journal\"") && !source.contains("Flimmer/Journal") && !source.contains("CanvasJournalStore(root"), "\(file): touches the Journal folder")
            #expect(!source.contains("journal.confirmed(") && !source.contains("journal?.confirmed(") || file.hasSuffix("Sync/CanvasSaver.swift"), "\(file)")
        }
        // The app: Ta serverns only from the sheet's buttons, Släng only from its destructive button.
        let sheet = try AppSource.read("App/Sources/Projects/CanvasJournalViews.swift")
        #expect(count("replay.takeServers(", in: sheet) == 2)
        #expect(sheet.contains("Button(CanvasJournalReplay.takeAllTitle, role: .destructive) {\n                    replay.takeServers("))
        #expect(sheet.contains("Button(CanvasJournalReplay.takeServersTitle, role: .destructive) { replay.takeServers([conflict.id]) }"))
        #expect(!sheet.contains(".defaultAction"), "Return chooses nothing in these sheets, never Ta serverns")
        #expect(sheet.contains("Button(CanvasJournalReplay.laterTitle, role: .cancel) { replay.later() }\n                    .keyboardShortcut(.cancelAction)"))
        #expect(sheet.contains("Button(L(\"common.cancel\"), role: .cancel) { dismiss() }\n                    .keyboardShortcut(.cancelAction)"))
        let question = try AppSource.read("App/Sources/Support/SignOutQuestion.swift")
        #expect(count("flow.answerCanvas(", in: question) == 2)
        #expect(question.contains("Button(SignOutCanvasJournals.discard, role: .destructive) { flow.answerCanvas(.discard, session: session) }"))
        #expect(question.contains("Button(SignOutCanvasJournals.keep, role: .cancel) { flow.answerCanvas(SignOutCanvasJournals.escapeAnswer, session: session) }\n                .keyboardShortcut(.defaultAction)"))
    }

    /// The app's side, by the source: the project window keeps its canvas's journal (also for an
    /// agent's and a sibling's change, which go through the canvas), writes it at close and quit,
    /// replays it when the project opens and when the server answers again, and the quit and the
    /// sign-out write all of them.
    @Test @concurrent nonisolated func theProjectWindowKeepsAndReplaysItsJournal() async throws {
        let project = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        #expect(project.contains("CanvasJournals.shared.journal(for: DraftOwner(userId: $0, workspaceId: project.workspaceId, projectId: project.id), projectName: project.name)"))
        #expect(project.contains("canvas.journal = journal") && project.contains("CanvasSaver(canvas: canvas, journal: journal)"))
        #expect(project.contains("journal?.flush()\n        savedDrafts?.flush()\n        Task { @MainActor in\n            await saveCanvas()"), "written when the window closes")
        let quit = try #require(AppSource.body(of: "func saveBeforeQuit() async -> Bool", in: project))
        #expect(quit.contains("journal?.flush()\n        await saveCanvas()"), "at quit, first")
        let run = try #require(AppSource.body(of: "func run() async", in: project))
        #expect(run.contains("await syncStructureWithCache() }\n        // What waited") && run.contains("await replayJournal()"))
        let reconnect = try #require(AppSource.body(of: "private func eventsConnectionChanged(_ connected: Bool)", in: project))
        #expect(reconnect.contains("await replayJournal()"))
        let replay = try #require(AppSource.body(of: "private func replayJournal() async", in: project))
        // "Not found" goes to the session's ProjectAccess, which closes it once (block 403→404).
        #expect(replay.contains("canEdit") && replay.contains("await access.report(.projectNotFound)"))
        let quitController = try AppSource.read("App/Sources/Support/QuitController.swift")
        #expect(quitController.contains("ProjectDraftStore.shared.flushAll()\n            // The canvas changes the server has not confirmed, on this Mac now.\n            CanvasJournals.shared.flushAll()"))
        let app = try AppSource.read("App/Sources/SparkApp.swift")
        #expect(app.contains("CanvasJournalStore.useStandardRoot(in: AppSession.localPaths.dataDirectory.deletingLastPathComponent())"))
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("CanvasJournalConflictSheet(replay: replay)") && screen.contains("CanvasJournalNotice(replay: session.journalReplay)"))
        #expect(screen.contains("when: session.canvas.isDirty && session.saveError != nil && !session.keepsCanvasOnThisMac"))
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        #expect(browser.contains("if !result.isOffline { findOrphanedJournals(in: list) }") && browser.contains("CanvasJournalRescueSheet(orphan: orphan"))
        // An agent's canvas edits go through the canvas model (and so the journal), never past it.
        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        #expect(!agent.contains("saveCanvasChanges") && agent.contains("session.canvas.update(id)") && agent.contains("session.canvas.remove([id])"))
        // Every local edit of the canvas records: commit and removeNodes.
        let model = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Sync/CanvasModel.swift")
        let commit = try #require(AppSource.body(of: "func commit(_ nodes: [CanvasNode], step: CanvasStep = .change)", in: model))
        let removeNodes = try #require(AppSource.body(of: "private func removeNodes(_ removable: Set<String>)", in: model))
        #expect(commit.contains("journal?.record(") && removeNodes.contains("journal?.record("))
    }

    /// Undo and redo are local edits too: the journal follows them.
    @Test func undoAndRedoAreRecorded() {
        let journal = Self.journals(TestTemp.folder("journal")).journal(for: Self.anna, projectName: "Filmen")
        let canvas = CanvasModel(nodes: [Self.note("n1")])
        canvas.journal = journal
        canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        canvas.undoManager.undo()
        #expect(journal.entries["n1"]?.node?.x == 0 && journal.entries["n1"]?.base?.x == 0)
        canvas.undoManager.redo()
        #expect(journal.entries["n1"]?.node?.x == 40)
        canvas.remove(["n1"])
        #expect(journal.entries["n1"]?.op == .remove && journal.entries["n1"]?.node == nil)
    }
}
