import Foundation
import Testing
@testable import SparkKit

/// A CANVAS SAVE THE SERVER REFUSES FOR A FILE THE USER CANNOT REACH (the server's
/// `lib/canvas-media.ts`: 404 `not_found`, `what: "media"`, `nodeId`, `nodeIds`, `field`).
///
/// Through the real APIClient against a fake server that refuses every PATCH with a node whose
/// `data.url` is another workspace's file, and stores everything else:
///  - the change stays in the canvas journal (not confirmed, retired or discarded), on disk;
///  - the refused node is not sent again by the next saves (no retry loop: the PATCHes are
///    counted), while the rest of the save goes with the next one;
///  - the line names the node, and Välj noden selects it;
///  - the replay of a journal sends the rest once more without the refused node, and the
///    refusal is not "the project is gone".
@MainActor
@Suite(.swedish, .temporaryFolders) struct CanvasMediaRefusalTests {
    nonisolated static let owner = DraftOwner(userId: "user-anna", workspaceId: "ws-1", projectId: "p1")
    nonisolated static let foreign = "/uploads/user/someone-elses.png"

    /// Refuses a PATCH that names `foreign` in a node's `data.url`, as the server does; stores the rest.
    final class RefusingServer: @unchecked Sendable {
        let host = "refusing-\(UUID().uuidString.prefix(8).lowercased())"
        private let lock = NSLock()
        private var _patches: [[String]] = []
        private var _refused = 0
        private var _canvas: [String: CanvasNode] = [:]

        init(nodes: [CanvasNode]) {
            for n in nodes { _canvas[n.id] = n }
            CanvasStubProtocol.setHandler({ [self] request in handle(request) }, host: host)
        }

        var patches: [[String]] { lock.withLock { _patches } }
        var refused: Int { lock.withLock { _refused } }
        func node(_ id: String) -> CanvasNode? { lock.withLock { _canvas[id] } }

        private func handle(_ request: URLRequest) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String)) {
            let now: (Int, String) -> (ready: @Sendable () -> Bool, answer: @Sendable () -> (Int, String)) = { status, body in ({ true }, { (status, body) }) }
            if request.httpMethod == "GET" {
                let nodes = lock.withLock { Array(_canvas.values) }.sorted { $0.id < $1.id }
                let data = (try? JSONEncoder().encode(nodes)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
                return now(200, #"{"data":\#(data)}"#)
            }
            struct Delta: Decodable { var upsert: [CanvasNode]; var remove: [String] }
            let delta = FakeShotServer.bodyData(request).flatMap { try? JSONDecoder().decode(Delta.self, from: $0) } ?? Delta(upsert: [], remove: [])
            let bad = delta.upsert.filter { $0.data["url"]?.stringValue == RefusingServer.foreignPath }.map(\.id)
            lock.withLock { _patches.append(delta.upsert.map(\.id).sorted()) }
            if let first = bad.first {
                lock.withLock { _refused += 1 }
                let ids = bad.map { "\"\($0)\"" }.joined(separator: ",")
                return now(404, #"{"error":"data.url: no such media file.","code":"not_found","what":"media","nodeId":"\#(first)","nodeIds":[\#(ids)],"field":"data.url"}"#)
            }
            lock.withLock {
                for id in delta.remove { _canvas[id] = nil }
                for n in delta.upsert { _canvas[n.id] = n }
            }
            return now(200, #"{"data":{"upserted":\#(delta.upsert.count),"removed":\#(delta.remove.count)}}"#)
        }

        static let foreignPath = CanvasMediaRefusalTests.foreign

        func api() -> APIClient {
            APIClient(baseURL: URL(string: "http://\(host)")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                      session: CanvasStubProtocol.session)
        }
    }

    static func image(_ id: String, url: String = "/uploads/user/own.png") -> CanvasNode {
        CanvasNode(id: id, type: .image, x: 0, y: 0, width: 200, height: 120, zIndex: 1, data: ["url": .string(url), "label": .string("Bild \(id)")])
    }

    struct Window {
        let canvas: CanvasModel
        let journal: CanvasJournal
        let saver: CanvasSaver
        let replay: CanvasJournalReplay
    }

    static func open(_ server: RefusingServer, nodes: [CanvasNode], root: URL) -> Window {
        let api = server.api()
        let journals = CanvasJournals(store: CanvasJournalStore(root: root), coalesce: .seconds(30), basePace: .seconds(30))
        let canvas = CanvasModel(nodes: nodes)
        let journal = journals.journal(for: owner, projectName: "Filmen")
        canvas.journal = journal
        let saver = CanvasSaver(canvas: canvas, journal: journal) { upserts, removals in
            try await api.saveCanvasChanges(projectId: owner.projectId, upsert: upserts, remove: removals)
        }
        let replay = CanvasJournalReplay(journal: journal, saver: saver, canvas: canvas) { try await api.canvasNodes(projectId: owner.projectId) }
        return Window(canvas: canvas, journal: journal, saver: saver, replay: replay)
    }

    @Test func theServersAnswerIsReadAsARefusalNamingTheNodeAndNotAsAGoneProject() throws {
        let body = Data(#"{"error":"x","code":"not_found","what":"media","nodeId":"n2","nodeIds":["n2","n7","n2"],"field":"data.takes[1].url"}"#.utf8)
        let refusal = try #require(CanvasMediaRefusal(APIClient.serverError(body, status: 404)))
        #expect(refusal.nodeIds == ["n2", "n7"])
        #expect(refusal.field == "data.takes[1].url")
        // The other 404s of a canvas save are not this one.
        #expect(CanvasMediaRefusal(APIClient.serverError(Data(#"{"error":"Project not found","code":"not_found","what":"project"}"#.utf8), status: 404)) == nil)
        #expect(CanvasMediaRefusal(APIClient.serverError(Data(#"{"error":"x","code":"not_found","what":"media","field":"url"}"#.utf8), status: 404)) == nil)
        #expect(CanvasMediaRefusal(APIClient.serverError(body, status: 400)) == nil)
    }

    @Test func aRefusedSaveStaysInTheJournalIsNotSentAgainAndTheRestGoesNext() async throws {
        let root = TestTemp.folder("media-refusal")
        let nodes = [Self.image("n1"), Self.image("n2")]
        let server = RefusingServer(nodes: nodes)
        let w = Self.open(server, nodes: nodes, root: root)
        // n2 now points at another workspace's file, and n1 is moved: one save.
        w.canvas.update("n2") { $0.data["url"] = .string(Self.foreign) }
        w.canvas.move(["n1"], by: CGSize(width: 40, height: 0))

        guard case .refused(let refusal) = await w.saver.save() else { Issue.record("the save was not refused"); return }
        #expect(refusal.nodeIds == ["n2"])
        #expect(server.patches == [["n1", "n2"]])
        // Kept in the journal on this Mac: not confirmed, not retired, not discarded; on disk.
        let kept = try #require(w.journal.entries["n2"], "the refused change is still in the journal")
        #expect(kept.node?.data["url"]?.stringValue == Self.foreign)
        #expect(!w.journal.retired && !w.journal.discarded && w.journal.isKeptOnThisMac)
        #expect(CanvasJournalTests.onDisk(root, Self.owner)?.entries.contains { $0.nodeId == "n2" } == true)
        // The rest (n1) goes with the next save, without n2.
        #expect(await w.saver.save().isFailure == false)
        #expect(server.patches == [["n1", "n2"], ["n1"]])
        #expect(server.node("n1")?.x == 40)
        // And then nothing: the refused save is not sent again, however often the loop comes.
        for _ in 0..<5 { _ = await w.saver.save() }
        #expect(server.patches.count == 2, "no retry loop: \(server.patches)")
        #expect(server.refused == 1)
        #expect(w.journal.entries["n2"] != nil, "still kept")
        #expect(w.journal.entries["n1"] == nil, "n1 confirmed")
        // A later change of the node sends it once more (and the server answers again).
        w.canvas.move(["n2"], by: CGSize(width: 5, height: 0))
        guard case .refused = await w.saver.save() else { Issue.record("the changed node was not sent once more"); return }
        #expect(server.patches.count == 3)
    }

    @Test func theLineNamesTheNodeAndSelectsIt() {
        let canvas = CanvasModel(nodes: [Self.image("n1"), Self.image("n2")])
        let refusal = CanvasMediaRefusal(nodeIds: "n2")
        let line = refusal.message(nodeName: canvas.nodesByID["n2"]?.spokenLabel)
        #expect(line.contains("Bild n2"), "the node by its name: \(line)")
        #expect(line.contains("ligger kvar på den här Macen"))
        #expect(refusal.select(in: canvas))
        #expect(canvas.selection == ["n2"])
        let many = CanvasMediaRefusal(nodeIds: "n1", ["n2"])
        #expect(many.message(nodeName: "Bild n1").hasPrefix("2 noder"))
        #expect(!CanvasMediaRefusal(nodeIds: "gone").select(in: canvas))
    }

    @Test func theReplaySendsTheRestWithoutTheRefusedNodeAndTheProjectIsNotGone() async throws {
        let root = TestTemp.folder("media-refusal-replay")
        let nodes = [Self.image("n1"), Self.image("n2"), Self.image("n3")]
        let server = RefusingServer(nodes: nodes)
        // The journal of an earlier window: n2 changed to the foreign file, n3 moved.
        let first = Self.open(server, nodes: nodes, root: root)
        first.canvas.update("n2") { $0.data["url"] = .string(Self.foreign) }
        first.canvas.move(["n3"], by: CGSize(width: 9, height: 0))
        first.journal.flush()
        // The project opens again: the replay.
        let w = Self.open(server, nodes: nodes, root: root)
        #expect(w.journal.entries.keys.sorted() == ["n2", "n3"])
        await w.replay.run()
        #expect(server.patches == [["n2", "n3"], ["n3"]], "once with both, once without the refused node")
        #expect(w.replay.status != .projectGone)
        #expect(w.replay.mediaRefusal?.nodeIds == ["n2"])
        #expect(w.journal.entries.keys.sorted() == ["n2"], "n3 confirmed, n2 kept")
        #expect(server.node("n3")?.x == 9)
    }

    /// The window: the refusal is not "the project is gone", sets the line, and is shown.
    @Test @concurrent nonisolated func theWindowShowsTheLineAndDoesNotCloseTheProject() async throws {
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        let save = try #require(AppSource.body(of: "func saveCanvas() async", in: session))
        let refused = try #require(save.range(of: "case .refused(let refusal):"))
        let failed = try #require(save.range(of: "case .failed(let error):"))
        let branch = String(save[refused.upperBound..<failed.lowerBound])
        #expect(branch.contains("mediaRefusal = refusal") && !branch.contains("goneFromServer"))
        let replay = try #require(AppSource.body(of: "private func replayJournal() async", in: session))
        #expect(replay.contains("if let refusal = journalReplay.mediaRefusal { mediaRefusal = refusal }"))
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("CanvasMediaRefusalNotice(session: session)"))
        let views = try AppSource.read("App/Sources/Projects/CanvasJournalViews.swift")
        #expect(views.contains("refusal.select(in: session.canvas)"))
    }
}
