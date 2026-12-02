import Foundation
import Testing
@testable import SparkKit

/// The script journal in `ScreenplaySession`: every path where
/// text used to be lost. Deterministic: the frames are handed to the session (`handle`) and the
/// sends awaited (`flushNow`), the 3 s of `stop` is a gate; no clock, no sleep. Each journal has a
/// folder of its own. Every test checks byte for byte that the user's text is still somewhere.
@MainActor
@Suite struct ScriptJournalSessionTests {
    /// The channel: what was sent, in order, and for each ops frame whether the journal on disk
    /// had that frame's text when it left.
    final class Wire: ScreenplayTransport, @unchecked Sendable {
        let incoming: AsyncStream<Data?>
        private let continuation: AsyncStream<Data?>.Continuation
        private let lock = NSLock()
        private var frames: [[String: Any]] = []
        private var onDisk: [Bool] = []
        var check: (@Sendable () -> Bool)?
        private(set) var stopped = false
        init() { (incoming, continuation) = AsyncStream.makeStream() }
        func start() async {}
        func stop() async { lock.withLock { stopped = true } }
        func send(_ data: Data) async {
            let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let ok = check?() ?? true
            lock.withLock { frames.append(msg); if msg["type"] as? String == "ops" { onDisk.append(ok) } }
        }
        var sent: [[String: Any]] { lock.withLock { frames } }
        var ops: [[String: Any]] { sent.filter { $0["type"] as? String == "ops" } }
        var writtenBeforeEachSend: [Bool] { lock.withLock { onDisk } }
        /// Every text the ops frames carried.
        var texts: [String] { ops.flatMap { ($0["ops"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String } } }
    }

    let key = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p1", scriptId: "s1")
    let start = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Anna väntar."), sb(.dialogue, "Hej."), sb(.action, "Bo går.")]

    func snapshot(_ blocks: [ScreenplayBlock], fp: String = "fp-0", replaced: String? = nil, role: String = "editor") -> Data {
        struct Snap: Encodable { let type = "snapshot"; let blocks: [ScreenplayBlock]; let ack = 0; let role: String; let fp: String; let replaced: String? }
        return (try? JSONEncoder().encode(Snap(blocks: blocks, role: role, fp: fp, replaced: replaced))) ?? Data()
    }
    func frame(_ json: String) -> Data { Data(json.utf8) }
    func bytes(_ blocks: [ScreenplayBlock]) -> Data { Data(blocks.map(\.text).joined(separator: "\n").utf8) }

    struct Setup {
        let folder: JournalFolder
        let journals: ScriptJournals
        let gate: GateTimer
        /// The 3 s of stop and the quit's wait (apart from the journal's cap).
        let stopGate: GateTimer
        let wire: Wire
        let session: ScreenplaySession
        let journal: ScriptJournal
    }

    func make(_ server: [ScreenplayBlock]? = nil, linger: Duration? = nil, folder given: JournalFolder? = nil) throws -> Setup {
        let folder = try given ?? JournalFolder()
        let gate = GateTimer()
        let journals = ScriptJournals(store: folder.store, timer: gate, linger: linger)
        let journal = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        let wire = Wire()
        let session = ScreenplaySession(transport: wire, journal: journal)
        session.flushDelay = .seconds(3600)   // only the test's flushNow sends
        let stopGate = GateTimer()
        session.stopTimer = stopGate
        session.handle(snapshot(server ?? start))
        return Setup(folder: folder, journals: journals, gate: gate, stopGate: stopGate, wire: wire, session: session, journal: journal)
    }

    // 1
    @Test func everyBatchIsOnDiskBeforeItIsSent() async throws {
        let s = try make(); defer { s.folder.remove() }
        let store = s.folder.store, key = key, sessionId = s.journal.sessionId
        let session = s.session
        nonisolated(unsafe) var expected: [ScreenplayBlock] = []
        s.wire.check = { store.read(key, session: sessionId)?.wanted == expected }
        var text = start
        for line in ["Anna öppnar.", "Bo kommer in – ”äntligen”."] {
            text.append(sb(.action, line))
            expected = text
            session.edit(text)
            await session.flushNow()
            session.handle(frame(#"{"type":"ack","seq":\#(s.wire.ops.count),"stored":true}"#))
        }
        #expect(s.wire.writtenBeforeEachSend == [true, true], "the journal's text was on disk before each frame left")
    }

    // 5
    @Test func aHeldChannelAtCloseKeepsTheTextAndTheNextOpenSendsIt() async throws {
        let s = try make(); defer { s.folder.remove() }
        let typed = start + [sb(.action, "Skriven medan kanalen hölls.")]
        s.session.edit(typed)
        await s.session.flushNow()
        #expect(s.wire.ops.count == 1)
        // The ack never comes: stop waits for it, at most 3 s (the gate), then closes.
        let stopping = Task { await s.session.stop() }
        await s.stopGate.untilAsked(1)
        #expect(s.stopGate.requested.contains(.seconds(3)))
        s.stopGate.open()
        await stopping.value
        #expect(s.wire.stopped)
        // The next open (a new process): the journal is there, and a session sends it.
        let next = ScriptJournals(store: s.folder.store, timer: GateTimer())
        let found = try #require(next.recoverable(in: key.project).first)
        #expect(bytes(found.contents.wanted) == bytes(typed))
        let adopted = try #require(await next.adopt(found))
        let wire = Wire()
        let session = ScreenplaySession(transport: wire, journal: adopted)
        session.flushDelay = .seconds(3600)
        session.handle(snapshot(start, fp: "fp-server"))   // the server never got it
        await session.flushNow()
        #expect(wire.texts.contains("Skriven medan kanalen hölls."))
        #expect(wire.ops.first?["ifBlocks"] as? String == "fp-server", "the replay is conditioned on the snapshot it was made against")
        #expect(session.journalNotice == .sent(block: 4))
        session.handle(frame(#"{"type":"ack","seq":1,"stored":true}"#))
        await adopted.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: adopted.logURL.path), "confirmed: the journal goes")
    }

    @Test func stopWaitsForTheAckAndAConfirmedJournalGoes() async throws {
        let s = try make(); defer { s.folder.remove() }
        let typed = start + [sb(.action, "Kvitteras.")]
        s.session.edit(typed)
        await s.session.flushNow()
        let stopping = Task { await s.session.stop() }
        await s.stopGate.untilAsked(1)
        s.session.handle(frame(#"{"type":"ack","seq":1,"stored":true}"#))
        await stopping.value
        s.stopGate.open()
        #expect(!FileManager.default.fileExists(atPath: s.journal.logURL.path))
    }

    // stored:false never retires
    @Test func anAckWithStoredFalseKeepsTheJournal() async throws {
        let s = try make(); defer { s.folder.remove() }
        let typed = start + [sb(.action, "Lagras inte.")]
        s.session.edit(typed)
        await s.session.flushNow()
        s.session.handle(frame(#"{"type":"ack","seq":1,"stored":false}"#))
        await s.journal.waitForDisk()
        #expect(FileManager.default.fileExists(atPath: s.journal.logURL.path), "stored:false never retires anything")
        #expect(s.session.hasUnsentText)
        let back = try #require(s.folder.store.read(key, session: s.journal.sessionId))
        #expect(bytes(back.wanted) == bytes(typed))
        // The next stored batch covers it.
        let more = typed + [sb(.action, "Lagras.")]
        s.session.edit(more)
        await s.session.flushNow()
        s.session.handle(frame(#"{"type":"ack","seq":2,"stored":true}"#))
        await s.journal.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: s.journal.logURL.path))
    }

    // 6
    @Test func aWindowClosedOfflineAndAQuitKeepTheText() async throws {
        let s = try make(); defer { s.folder.remove() }
        s.session.reconnected()   // the connection went
        let typed = start + [sb(.action, "Skriven offline.")]
        s.session.edit(typed)
        await s.session.stop()   // L3: before, nothing was kept
        #expect(s.wire.ops.isEmpty)
        let found = try #require(ScriptJournals(store: s.folder.store).recoverable(in: key.project).first)
        #expect(bytes(found.contents.wanted) == bytes(typed))

        // L2: the quit sends the last batch and waits for its ack.
        let q = try make(); defer { q.folder.remove() }
        let last = start + [sb(.action, "Sista innan avslut.")]
        q.session.edit(last)
        let quitting = Task { await q.session.sendAndWait() }
        await q.stopGate.untilAsked(1)
        q.session.handle(frame(#"{"type":"ack","seq":1,"stored":true}"#))
        #expect(await quitting.value)
        #expect(q.wire.texts.contains("Sista innan avslut."))
        q.stopGate.open()
    }

    // 7: L4
    @Test func theConflictFrameMergesInsteadOfTakingTheServersText() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = [start[0], sb(.action, "Anna väntar länge."), start[2], start[3]]
        s.session.edit(mine)
        await s.session.flushNow()
        // Someone changed another block meanwhile: conflict, then their snapshot.
        let theirs = [start[0], start[1], start[2], sb(.action, "Bo springer.")]
        s.session.handle(frame(#"{"type":"conflict","seq":1,"error":"changed"}"#))
        s.session.handle(snapshot(theirs, fp: "fp-1"))
        #expect(s.session.blocks == [start[0], sb(.action, "Anna väntar länge."), start[2], sb(.action, "Bo springer.")], "both: different blocks merge")
        await s.session.flushNow()
        #expect(s.wire.texts.contains("Anna väntar länge."))

        // The same block both ways: a collision, held; mine is kept whole.
        let c = try make(); defer { c.folder.remove() }
        c.session.edit(mine)
        await c.session.flushNow()
        c.session.handle(frame(#"{"type":"conflict","seq":1,"error":"changed"}"#))
        let theirsSame = [start[0], sb(.action, "Anna sover."), start[2], start[3]]
        c.session.handle(snapshot(theirsSame))
        #expect(c.session.held?.reason == .conflict)
        #expect(c.session.held.map { bytes($0.mine) } == bytes(mine))
        #expect(c.session.journalNotice == .conflict(count: 1))
        await c.journal.waitForDisk()
        let back = try #require(c.folder.store.read(key, session: c.journal.sessionId))
        #expect(back.checkpoint.held.map { bytes($0.mine) } == bytes(mine), "on disk too")
        // Behåll min.
        let conflict = try #require(c.session.held?.conflicts.first)
        c.session.keepMine(conflict)
        #expect(c.session.blocks == mine)
        #expect(c.session.held == nil)
        // The choice's send, done before the folder goes (the task it starts then sends nothing).
        await c.session.flushNow()
        await c.journal.waitForDisk()
    }

    // 7: L5
    @Test func aReconnectAfterTheServerMovedMergesInsteadOfReplacing() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = [start[0], sb(.action, "Anna väntar länge."), start[2], start[3]]
        s.session.edit(mine)
        await s.session.flushNow()
        s.session.reconnected()
        let theirs = [start[0], start[1], start[2], sb(.action, "Bo springer.")]
        s.session.handle(snapshot(theirs, fp: "fp-2"))
        #expect(s.session.blocks.contains(sb(.action, "Anna väntar länge.")), "the text that waited is not replaced")
        #expect(s.session.blocks.contains(sb(.action, "Bo springer.")))
        await s.session.flushNow()
        #expect(s.wire.ops.last?["ifBlocks"] as? String == "fp-2")
    }

    // 8
    @Test func aReplacedDocumentIsNeverMergedAndTheBranchIsReadBackFirst() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "Min osparade rad.")]
        s.session.edit(mine)
        // A version restored elsewhere: the snapshot says so.
        let restored = [sb(.sceneHeading, "EXT. HAMNEN - NATT"), sb(.action, "Båten.")]
        s.session.reconnected()
        s.session.handle(snapshot(restored, replaced: "restore"))
        #expect(s.session.held?.reason == .replaced)
        #expect(s.session.blocks == restored)
        await s.session.flushNow()
        #expect(s.wire.ops.isEmpty, "nothing is merged into a replaced document")
        // Spara min text som gren…: a read-back that differs keeps the text held.
        let host = "sj-branch-\(UUID().uuidString.prefix(8))".lowercased()
        let good = try String(decoding: JSONEncoder().encode(ScreenplayJSON.document(from: mine)), as: UTF8.self)
        let bad = try String(decoding: JSONEncoder().encode(ScreenplayJSON.document(from: restored)), as: UTF8.self)
        nonisolated(unsafe) var readBack = bad
        AudioStubProtocol.setHandler({ r in
            let branch = { (json: String) in #"{"data":{"id":"b1","scriptId":"s1","name":"Min text","content":"","screenplayJson":\#(json),"parentBranchId":null,"createdAt":"2026-11-28T08:00:00.000Z","updatedAt":"2026-11-28T08:00:00.000Z"}}"# }
            return .json(200, branch(r.httpMethod == "GET" ? readBack : good))
        }, host: host)
        let api = AudioStubProtocol.api(host)
        await #expect(throws: (any Error).self) { try await s.session.saveMineAsBranch(api: api, scriptId: "s1", name: "Min text") }
        #expect(s.session.held != nil, "not read back: the text stays")
        await s.journal.waitForDisk()
        #expect(FileManager.default.fileExists(atPath: s.journal.logURL.path))
        readBack = good
        try await s.session.saveMineAsBranch(api: api, scriptId: "s1", name: "Min text")
        #expect(s.session.held == nil)
        await s.journal.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: s.journal.logURL.path), "read back: then the journal goes")
    }

    @Test func theRuleOfThumbFindsAReplacedDocumentWhenTheServerDoesNotSay() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "Väntar.")]
        s.session.edit(mine)
        s.session.reconnected()
        s.session.handle(snapshot([sb(.action, "Helt"), sb(.action, "annan"), sb(.action, "text")]))
        #expect(s.session.held?.reason == .replaced)
        #expect(s.session.held.map { bytes($0.mine) } == bytes(mine))
        // Lägg in min text igen: one step, and nothing is held.
        s.session.putMineBack(name: "Återställ osparad text")
        #expect(s.session.blocks == mine)
        #expect(s.session.replacement?.name == "Återställ osparad text")
        // The choice's send, done before the folder goes (the task it starts then sends nothing).
        await s.session.flushNow()
        #expect(s.wire.texts.contains("Väntar."), "mine is sent again")
        await s.journal.waitForDisk()
    }

    // 9
    @Test func aGoneScriptHoldsTheTextAndSendsNothingMore() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "Till ett raderat manus.")]
        s.session.edit(mine)
        s.session.handle(frame(#"{"type":"deleted","by":{"userId":"u2","name":"Bo"}}"#))
        #expect(s.session.scriptGone)
        #expect(s.session.deletedBy == "Bo")
        #expect(s.session.held?.reason == .scriptGone)
        await s.session.flushNow()
        #expect(s.wire.ops.isEmpty)
        await s.journal.waitForDisk()
        let back = try #require(s.folder.store.read(key, session: s.journal.sessionId))
        #expect(back.checkpoint.held.map { bytes($0.mine) } == bytes(mine))
        #expect(WebSocketScreenplayTransport.endsTheConnection(frame(#"{"type":"gone"}"#)))
        #expect(WebSocketScreenplayTransport.endsTheConnection(frame(#"{"type":"deleted"}"#)))
    }

    // 10 (the session's part: the notice and the export are the app's, RemovedWhileOpenTests)
    @Test func removedWhileABatchIsHeldKeepsTheTextInTheJournal() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "Skickad, aldrig kvitterad.")]
        s.session.edit(mine)
        await s.session.flushNow()
        s.session.handle(frame(#"{"type":"removed"}"#))
        #expect(s.session.hasUnsentText)
        #expect(await s.journal.writeAgain())
        let back = try #require(s.folder.store.read(key, session: s.journal.sessionId))
        #expect(bytes(back.wanted) == bytes(mine))
    }

    // 14
    @Test func afterSlängNothingIsSent() async throws {
        let s = try make(); defer { s.folder.remove() }
        s.session.edit(start + [sb(.action, "Slängd.")])
        s.journals.discardAll(userId: "anna")
        await s.session.flushNow()
        #expect(s.wire.ops.isEmpty, "a discarded journal's session sends nothing")
    }

    // 15
    @Test func aReplayRefusedByIfBlocksIsNotSentTwice() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "En gång.")]
        s.session.edit(mine)
        s.session.reconnected()
        s.session.handle(snapshot(start, fp: "fp-a"))
        await s.session.flushNow()
        #expect(s.wire.ops.count == 1)
        // Another replay got there first: refused, and the new snapshot has the text.
        s.session.handle(frame(#"{"type":"conflict","seq":1,"error":"changed","reason":"ifBlocks"}"#))
        s.session.handle(snapshot(mine, fp: "fp-b"))
        await s.session.flushNow()
        #expect(s.wire.ops.count == 1, "the server has it: nothing is sent again")
        #expect(s.session.blocks.filter { $0.text == "En gång." }.count == 1)
    }

    // 16
    @Test func aFrameOver35MBIsNotSentAndStaysOnThisMac() async throws {
        let s = try make(); defer { s.folder.remove() }
        let huge = start + [sb(.action, String(repeating: "a", count: 3_600_000))]
        s.session.edit(huge)
        await s.session.flushNow()
        #expect(s.wire.ops.isEmpty)
        #expect(s.session.journalNotice == .tooLarge)
        let back = try #require(s.folder.store.read(key, session: s.journal.sessionId))
        #expect(back.wanted.last?.text.count == 3_600_000)
    }

    // 5.6
    @Test func aViewerNowKeepsWhatWaits() async throws {
        let s = try make(); defer { s.folder.remove() }
        let mine = start + [sb(.action, "Innan rollen ändrades.")]
        s.session.edit(mine)
        s.session.reconnected()
        s.session.handle(snapshot(start, role: "viewer"))
        #expect(s.session.journalNotice == .readOnly)
        #expect(s.session.hasUnsentText)
        // The 250 ms cap's gate is never opened here: the window's close writes it.
        #expect(await s.journal.writeAgain())
        let back = try #require(s.folder.store.read(key, session: s.journal.sessionId))
        #expect(bytes(back.wanted) == bytes(mine))
    }

    // 19
    @Test @concurrent nonisolated func noAdoptOverTextThatWaits() async throws {
        let source = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Screenplay/ScreenplaySession.swift")
        #expect(!source.contains("rebased"))
        let conflictCase = try #require(source.range(of: "case \"conflict\":"))
        let nextCase = try #require(source.range(of: "case \"gone\"", range: conflictCase.upperBound..<source.endIndex))
        #expect(!source[conflictCase.upperBound..<nextCase.lowerBound].contains("adopt("))
        #expect(!source.contains("acceptNextSnapshot"))
    }
}
