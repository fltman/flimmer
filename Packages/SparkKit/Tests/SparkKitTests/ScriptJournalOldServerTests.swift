import Foundation
import Testing
@testable import SparkKit

/// Against an older server (its snapshots have no `fp`, its ack no `stored`),
/// an ack retires nothing: that server acks also when its store failed or the screenplay was
/// deleted. The journal stays on disk through the ack and the close, and the next open's merge
/// against the server's snapshot removes it only when the server has the text, without sending.
/// Against a server with S nothing changed. Frames handed to the session, a gate for the 3 s.
@MainActor
@Suite struct ScriptJournalOldServerTests {
    let key = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p1", scriptId: "s1")
    let start = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Anna väntar.")]
    let typed = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Anna väntar."), sb(.action, "Skriven mot en gammal server – ”kvar”.")]
    func bytes(_ blocks: [ScreenplayBlock]) -> Data { Data(blocks.map(\.text).joined(separator: "\n").utf8) }

    /// A snapshot as the bridge sends it: with S it has `fp`, an older server's has none.
    func snapshot(_ blocks: [ScreenplayBlock], fp: String?) -> Data {
        struct Snap: Encodable { let type = "snapshot"; let blocks: [ScreenplayBlock]; let ack = 0; let role = "editor"; let fp: String? }
        return (try? JSONEncoder().encode(Snap(blocks: blocks, fp: fp))) ?? Data()
    }

    func session(_ journal: ScriptJournal, _ wire: ScriptJournalSessionTests.Wire, server: [ScreenplayBlock], fp: String?) -> ScreenplaySession {
        let session = ScreenplaySession(transport: wire, journal: journal)
        session.flushDelay = .seconds(3600)
        session.stopTimer = GateTimer()
        session.handle(snapshot(server, fp: fp))
        return session
    }

    /// Types `typed` against an old server that acks without `stored`, and closes the window.
    func typeAgainstAnOldServer(_ folder: JournalFolder) async throws -> ScriptJournal {
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let journal = journals.open(key, scriptName: "Manus", projectName: "Filmen", serverHost: "old.invalid")
        let wire = ScriptJournalSessionTests.Wire()
        let s = session(journal, wire, server: start, fp: nil)
        s.edit(typed)
        await s.flushNow()
        #expect(wire.ops.count == 1)
        // The old server's ack: the same bytes whether its store went through or failed.
        s.handle(Data(#"{"type":"ack","seq":1}"#.utf8))
        await journal.waitForDisk()
        #expect(journal.keepUntilChecked)
        #expect(FileManager.default.fileExists(atPath: journal.logURL.path), "kept on disk after the ack")
        await s.stop()
        #expect(FileManager.default.fileExists(atPath: journal.logURL.path), "and after the close")
        let back = try #require(folder.store.read(key, session: journal.sessionId))
        #expect(bytes(back.wanted) == bytes(typed))
        #expect(back.base == start, "the base did not move: the next open can still tell a lost batch from a stored one")
        return journal
    }

    @Test func anOldServersAckKeepsTheTextOnDiskAndTheNextOpenRemovesItOnlyWhenTheServerHasIt() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        _ = try await typeAgainstAnOldServer(folder)
        // The next open: the server has the text. Removed, nothing sent.
        let next = ScriptJournals(store: folder.store, timer: GateTimer())
        let left = try #require(next.recoverable(in: key.project).first)
        let adopted = try #require(await next.adopt(left))
        let wire = ScriptJournalSessionTests.Wire()
        let s = session(adopted, wire, server: typed, fp: nil)
        await s.flushNow()
        await adopted.waitForDisk()
        #expect(wire.ops.isEmpty, "nothing is sent")
        #expect(!FileManager.default.fileExists(atPath: adopted.logURL.path), "the check found the text on the server: the journal goes")
    }

    @Test func aFailedStoreOnAnOldServerIsSentAgainAtTheNextOpen() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        _ = try await typeAgainstAnOldServer(folder)
        // The old server acked, but its store failed and it restarted: its snapshot lacks the text.
        let next = ScriptJournals(store: folder.store, timer: GateTimer())
        let left = try #require(next.recoverable(in: key.project).first)
        let adopted = try #require(await next.adopt(left))
        let wire = ScriptJournalSessionTests.Wire()
        let s = session(adopted, wire, server: start, fp: nil)
        await s.flushNow()
        #expect(wire.texts.contains("Skriven mot en gammal server – ”kvar”."), "sent again, not lost")
        #expect(wire.ops.first?["ifBlocks"] == nil, "no fp, no condition")
        s.handle(Data(#"{"type":"ack","seq":1}"#.utf8))
        await s.stop()
        #expect(FileManager.default.fileExists(atPath: adopted.logURL.path), "acked by the old server again: kept for the next check")
    }

    @Test func aScriptTheOldServerNoLongerListsIsHeldAsGoneWithExport() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        _ = try await typeAgainstAnOldServer(folder)
        let next = ScriptJournals(store: folder.store, timer: GateTimer())
        let left = try #require(next.recoverable(in: key.project).first)
        let adopted = try #require(await next.adopt(left))
        let line = await ScriptJournalProjectLine.heldAsGone(adopted, name: "Manus")
        #expect(line.outcome == .scriptGone && line.offersExport)
        #expect(bytes(line.blocks) == bytes(typed))
        let back = try #require(folder.store.read(key, session: adopted.sessionId))
        #expect(back.checkpoint.held?.reason == .scriptGone)
        #expect(back.checkpoint.held.map { bytes($0.mine) } == bytes(typed), "held on disk, byte for byte")
        let url = folder.url.appendingPathComponent(ScriptJournalRescue.fileName("Manus"))
        _ = try ScriptJournalRescue.export(line.blocks, name: line.scriptName, to: url)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("Skriven mot en gammal server – ”kvar”."))
        // The replay's source holds a missing script this way.
        let session = try await AppSource.load("App/Sources/Projects/ProjectSession.swift")
        #expect(session.contains("line = await ScriptJournalProjectLine.heldAsGone(journal, name: name)"))
    }

    @Test func aServerWithSRetiresAtOnceAsBefore() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let journal = journals.open(key, scriptName: "Manus", projectName: "Filmen", serverHost: "new.invalid")
        let wire = ScriptJournalSessionTests.Wire()
        let s = session(journal, wire, server: start, fp: "fp-s")
        s.edit(typed)
        await s.flushNow()
        s.handle(Data(#"{"type":"ack","seq":1,"stored":true}"#.utf8))
        await journal.waitForDisk()
        #expect(!journal.keepUntilChecked)
        #expect(!FileManager.default.fileExists(atPath: journal.logURL.path), "stored: retired at once")
        await s.stop()
    }
}
