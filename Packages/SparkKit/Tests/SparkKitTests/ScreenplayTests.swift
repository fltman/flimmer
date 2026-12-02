import Foundation
import Testing
@testable import SparkKit

private func b(_ t: ScreenplayElement, _ s: String) -> ScreenplayBlock { ScreenplayBlock(type: t, text: s) }

@Suite struct ScreenplayDiffTests {
    @Test func typingInOneBlockIsOneSet() {
        let old = [b(.sceneHeading, "INT. KÖK"), b(.action, "Anna"), b(.character, "ANNA")]
        var new = old
        new[1].text = "Anna står"
        #expect(ScreenplayDiff.ops(from: old, to: new) == [.set(index: 1, old: "Anna", block: new[1])])
    }

    @Test func returnSplitsIntoSetPlusInsert() {
        // The part that keeps most of the old text is the `set` (so most of its marks survive).
        let old = [b(.action, "Hej där")]
        let new = [b(.action, "Hej"), b(.action, " där")]
        let ops = ScreenplayDiff.ops(from: old, to: new)
        #expect(ops == [.insert(index: 0, block: new[0]), .set(index: 1, old: "Hej där", block: new[1])])
        let atEnd = [b(.action, "Hej där"), b(.action, "")]
        #expect(ScreenplayDiff.ops(from: old, to: atEnd) == [.insert(index: 1, block: atEnd[1])])
    }

    @Test func randomRoundTrips() {
        var rng = SystemRandomNumberGenerator()
        let words = ["a", "b", "c", "INT", "ANNA", "", "x y"]
        func randomList() -> [ScreenplayBlock] {
            (0..<Int.random(in: 0...6, using: &rng)).map { _ in
                b(ScreenplayElement.allCases.randomElement(using: &rng)!, words.randomElement(using: &rng)!)
            }
        }
        for _ in 0..<500 {
            let old = randomList(), new = randomList()
            let ops = ScreenplayDiff.ops(from: old, to: new)
            #expect(ScreenplayDiff.apply(ops, to: old) == new)
            // Every set/delete names the text it expects at that index when applied in order.
            var state = old
            for op in ops {
                switch op {
                case .set(let i, let o, _), .delete(let i, let o): #expect(state[i].text == o)
                case .insert: break
                }
                state = ScreenplayDiff.apply([op], to: state)
            }
        }
    }

    @Test func encodesOpsLikeTheBridgeExpects() throws {
        let data = try JSONEncoder().encode([ScreenplayOp.set(index: 2, old: "a", block: b(.dialogue, "b")),
                                             .delete(index: 0, old: "z")])
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(json[0]["op"] as? String == "set" && json[0]["type"] as? String == "dialogue" && json[0]["text"] as? String == "b")
        #expect(json[1]["op"] as? String == "delete" && json[1]["old"] as? String == "z")
    }
}

/// In-memory stand-in for the bridge, with the same old-text checks and ack/snapshot flow.
final class FakeScreenplayServer: ScreenplayTransport, @unchecked Sendable {
    let incoming: AsyncStream<Data?>
    private let continuation: AsyncStream<Data?>.Continuation
    var doc: [ScreenplayBlock]
    var lastSeq = 0
    var received: [[String: Any]] = []
    var holdAcks = false
    private var held: [Int] = []

    init(_ doc: [ScreenplayBlock]) {
        self.doc = doc
        (incoming, continuation) = AsyncStream.makeStream()
    }

    func start() async { snapshot() }
    func stop() async {}

    func snapshot() {
        let data = try! JSONEncoder().encode(Snap(blocks: doc, ack: lastSeq))
        continuation.yield(data)
    }
    struct Snap: Encodable { let type = "snapshot"; let blocks: [ScreenplayBlock]; let ack: Int; let role = "editor" }

    /// Sends a raw frame as the bridge would (presence lists and the like).
    func push(_ json: String) { continuation.yield(Data(json.utf8)) }

    func remoteEdit(_ change: (inout [ScreenplayBlock]) -> Void) { change(&doc); snapshot() }
    func dropConnection() { lastSeq = 0; continuation.yield(nil); snapshot() }
    func releaseAcks() { held.forEach(ack); held = [] }
    private func ack(_ seq: Int) { continuation.yield(Data(#"{"type":"ack","seq":\#(seq)}"#.utf8)) }

    func send(_ data: Data) async {
        let msg = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        received.append(msg)
        if msg["type"] as? String == "get" { return snapshot() }
        if msg["type"] as? String == "presence" { return }
        let seq = msg["seq"] as! Int
        lastSeq = seq
        var next = doc
        for op in msg["ops"] as! [[String: Any]] {
            let i = op["index"] as! Int
            switch op["op"] as! String {
            case "set", "delete":
                guard i < next.count, next[i].text == op["old"] as! String else {
                    continuation.yield(Data(#"{"type":"conflict","seq":\#(seq),"error":"changed"}"#.utf8))
                    return snapshot()
                }
                if op["op"] as! String == "delete" { next.remove(at: i) }
                else { next[i] = ScreenplayBlock(type: ScreenplayElement(rawValue: op["type"] as! String)!, text: op["text"] as! String) }
            default:
                next.insert(ScreenplayBlock(type: ScreenplayElement(rawValue: op["type"] as! String)!, text: op["text"] as! String), at: i)
            }
        }
        doc = next
        if holdAcks { held.append(seq) } else { ack(seq) }
    }
}

@MainActor
@Suite struct ScreenplaySessionTests {
    // 24
    @Test func verktygetsErsättningÄrEnNamngivenLokalÄndring() async {
        let (session, server) = await make([b(.action, "Före")])
        let revision = session.remoteRevision
        session.replaceAll(with: [b(.action, "Efter")], name: "Återställ version")
        #expect(session.remoteRevision == revision, "ingen omladdning: redigeraren ersätter texten som ett steg")
        #expect(session.replacement?.name == "Återställ version")
        #expect(session.replacement?.blocks.map(\.text) == ["Efter"])
        await settle { server.doc.map(\.text) == ["Efter"] }
        #expect(server.doc.map(\.text) == ["Efter"], "och den synkas som vanligt")
    }

    // 25
    @Test func enFjärrändringTömmerManusetsHistorikMenDetEgnaEkotGörDetInte() async {
        let (session, server) = await make([b(.action, "Ett")])
        let m = session.undoManager
        func typed() { m.separateStep { m.registerUndo(withTarget: session) { _ in }; m.setActionName("Skrivning") } }
        typed()
        server.remoteEdit { $0[0].text = "Annas rad" }
        await settle { session.blocks.first?.text == "Annas rad" }
        #expect(!m.canUndo, "gamla textintervall körs aldrig mot en ny text")
        typed()
        session.edit([b(.action, "Annas rad, och min")])
        await settle { server.doc.first?.text == "Annas rad, och min" }
        #expect(m.canUndo, "den egna ändringen som kommer tillbaka tömmer inget")
    }

    // 26
    @Test @concurrent nonisolated func varjeÄndringIManusredigerarenHarEttNamn() async throws {
        let editor = try AppSource.read("App/Sources/Screenplay/ScreenplayEditor.swift")
        #expect(editor.contains("func replaceDocument(with blocks: [ScreenplayBlock], actionName: String)"))
        #expect(editor.contains("func replaceSelection(with blocks: [ScreenplayBlock], actionName: String)"))
        #expect(editor.contains("override var undoManager: UndoManager?"), "manusets egen historik")
        for signature in ["func acceptSuggestion", "func setElement"] {
            #expect(AppSource.body(of: signature, in: editor)?.contains("setActionName(") == true, "\(signature)")
        }
        let format = try #require(AppSource.body(of: "private func autoFormatCurrentParagraph", in: editor))
        #expect(format.contains("shouldChangeText(in: para"), "INT. blir rubrik i ett eget steg som ⌘Z tar först")
        let update = try #require(AppSource.body(of: "func updateNSView", in: editor))
        #expect(update.contains("session.replacement"))
        let screen = try AppSource.read("App/Sources/Screenplay/ScreenplayScreen.swift")
        #expect(screen.contains("project.undo.screenplay = s.undoManager"), "Manus framme: menyn läser skriptets historik")
        let formatting = try AppSource.read("App/Sources/Screenplay/ScreenplayFormatting.swift")
        #expect(AppSource.body(of: "func toggleInlineFormat", in: formatting)?.contains("setActionName(") == true)
        let structure = try AppSource.read("App/Sources/Screenplay/ScriptStructurePanel.swift")
        #expect(structure.contains("actionName: L(\"screenplay.step.moveScene\")"))
        for file in AppSource.swiftFiles(under: "App/Sources") {
            for line in try AppSource.read(file).split(separator: "\n") where line.contains("session.replaceAll(with:") {
                #expect(line.contains("name:"), "\(file): \(line)")
            }
        }
    }

    func make(_ doc: [ScreenplayBlock]) async -> (ScreenplaySession, FakeScreenplayServer) {
        let server = FakeScreenplayServer(doc)
        let session = ScreenplaySession(transport: server)
        session.flushDelay = .milliseconds(1)
        await session.start()
        await settle { session.hasLoaded }
        return (session, server)
    }

    /// Waits until `condition` holds. It returns the moment it does, so the deadline is only how
    /// long a test that is going to fail waits: 10 s, so a busy machine (the whole suite runs in
    /// parallel) cannot make a passing test fail by being slow.
    /// Waits for `condition`, at most 10 s, and FAILS the test at the caller's line when it does not
    /// hold by then: a wait never returns quietly (it returns as soon as the condition holds).
    func settle(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if condition() { return }
        Issue.record("settle: the condition did not hold within 10 s", sourceLocation: sourceLocation)
    }

    /// A fixed pause, for checks that something did NOT happen.
    func settle(ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    @Test func localEditsReachServer() async {
        let (session, server) = await make([b(.action, "Anna")])
        session.edit([b(.action, "Anna går"), b(.character, "BO")])
        await settle { server.doc.count == 2 }
        #expect(server.doc == [b(.action, "Anna går"), b(.character, "BO")])
    }

    @Test func remoteSnapshotAppliesWhenQuiet() async {
        let (session, server) = await make([b(.action, "x")])
        let rev = session.remoteRevision
        server.remoteEdit { $0.append(b(.transition, "CUT TO:")) }
        await settle { session.blocks.count == 2 }
        #expect(session.blocks.last?.text == "CUT TO:")
        #expect(session.remoteRevision == rev + 1)
    }

    @Test func remoteChangeDuringLocalEditKeepsBoth() async {
        let (session, server) = await make([b(.action, "one"), b(.action, "two")])
        server.holdAcks = true
        session.edit([b(.action, "one!"), b(.action, "two")])
        await settle { server.received.count == 1 }
        server.remoteEdit { $0[1].text = "two?" }      // arrives while our batch is unacked
        await settle(ms: 50)
        #expect(session.blocks[0].text == "one!", "local text not clobbered by the stale snapshot")
        server.holdAcks = false
        server.releaseAcks()
        await settle { session.blocks[1].text == "two?" }
        #expect(session.blocks == [b(.action, "one!"), b(.action, "two?")])
        #expect(server.doc == session.blocks)
    }

    /// Block script journal: the conflict frame no longer takes the server's version over this
    /// Mac's text (L4). The same block changed both ways is a collision: the server's text is
    /// shown, and this Mac's is held whole for the user's choice ("Din text och serverns").
    @Test func conflictHoldsMineForTheUsersChoice() async {
        let (session, server) = await make([b(.action, "same")])
        server.doc[0].text = "theirs"                   // changed on server, snapshot not yet sent
        session.edit([b(.action, "mine")])
        await settle { session.held != nil }
        #expect(session.blocks[0].text == "theirs")
        #expect(session.held?.mine == [b(.action, "mine")], "mine is kept, never written over")
        #expect(session.journalNotice == .conflict(count: 1))
    }

    @Test func reconnectResendsUnackedEditsWhenServerUnchanged() async {
        let (session, server) = await make([b(.action, "a")])
        server.holdAcks = true
        session.edit([b(.action, "ab")])
        await settle { server.received.count == 1 }
        // Pretend the batch was lost with the connection.
        server.doc = [b(.action, "a")]
        server.holdAcks = false
        server.dropConnection()
        await settle { server.doc[0].text == "ab" }
        #expect(server.doc[0].text == "ab")
        #expect(session.blocks[0].text == "ab")
    }
}

@Suite struct LastOpenedScriptTests {
    @Test func reopensTheLastScriptPerProjectAndFallsBackToTheFirst() throws {
        let suite = "spark-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = LastOpenedScript(defaults: defaults)

        #expect(memory.scriptToOpen(projectId: "p1", among: ["a", "b"]) == "a")
        memory.remember("b", projectId: "p1")
        #expect(memory.scriptToOpen(projectId: "p1", among: ["a", "b"]) == "b")
        // Per project.
        #expect(memory.scriptToOpen(projectId: "p2", among: ["a", "b"]) == "a")
        // The remembered script was deleted.
        #expect(memory.scriptToOpen(projectId: "p1", among: ["a", "c"]) == "a")
        #expect(memory.scriptToOpen(projectId: "p1", among: []) == nil)
        memory.remember(nil, projectId: "p1")
        #expect(memory.scriptId(projectId: "p1") == nil)
        // Survives a new instance (a relaunch).
        memory.remember("c", projectId: "p1")
        #expect(LastOpenedScript(defaults: defaults).scriptToOpen(projectId: "p1", among: ["a", "c"]) == "c")
    }
}
