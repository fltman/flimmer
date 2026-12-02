import Foundation
import Testing
@testable import SparkKit

/// Block sjsheets: the two sheets for screenplay text that waits on this Mac ("Din text och
/// serverns", "Manuset finns inte längre"), and the agent's `scripts.saveAsBranch` and
/// `scripts.saveAsNewScript`. Every way that keeps the text saves it, reads it back, and only
/// then lets the journal go; a failed save or read-back leaves the journal byte for byte. The
/// server is a URLProtocol stub, the frames are handed to the session, the journal's 250 ms is a
/// gate; no clock, no sleep. Each journal has a folder of its own under TestTemp.
@MainActor
@Suite(.swedish) struct ScriptJournalSheetsTests {
    let key = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p1", scriptId: "s1")
    var owner: DraftOwner { key.project }
    let start = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Anna väntar."), sb(.dialogue, "Hej."), sb(.action, "Bo går.")]
    var mine: [ScreenplayBlock] { start + [sb(.action, "Min osparade rad – ”bara här”.")] }

    // MARK: Setup

    struct Live {
        let folder: JournalFolder
        let journals: ScriptJournals
        let wire: ScriptJournalSessionTests.Wire
        let session: ScreenplaySession
        let journal: ScriptJournal
    }

    func snapshot(_ blocks: [ScreenplayBlock], fp: String = "fp-0", replaced: String? = nil) -> Data {
        struct Snap: Encodable { let type = "snapshot"; let blocks: [ScreenplayBlock]; let ack = 0; let role = "editor"; let fp: String; let replaced: String? }
        return (try? JSONEncoder().encode(Snap(blocks: blocks, fp: fp, replaced: replaced))) ?? Data()
    }

    /// An open session on `start`.
    func live() throws -> Live {
        let folder = try JournalFolder()
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let journal = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        let wire = ScriptJournalSessionTests.Wire()
        let session = ScreenplaySession(transport: wire, journal: journal)
        session.flushDelay = .seconds(3600)
        session.stopTimer = GateTimer()
        session.handle(snapshot(start))
        return Live(folder: folder, journals: journals, wire: wire, session: session, journal: journal)
    }

    /// A session whose text met a replaced document: held, nothing merged.
    func replaced() throws -> Live {
        let s = try live()
        s.session.edit(mine)
        s.session.reconnected()
        s.session.handle(snapshot([sb(.sceneHeading, "EXT. HAMNEN - NATT"), sb(.action, "Båten.")], replaced: "restore"))
        return s
    }

    /// A session with one collision (the same block changed both ways).
    func collided() async throws -> Live {
        let s = try live()
        s.session.edit([start[0], sb(.action, "Anna väntar länge."), start[2], start[3]])
        await s.session.flushNow()
        s.session.handle(Data(#"{"type":"conflict","seq":1,"error":"changed"}"#.utf8))
        s.session.handle(snapshot([start[0], sb(.action, "Anna sover."), start[2], start[3]], fp: "fp-1"))
        return s
    }

    /// A session whose screenplay was deleted while text waited.
    func gone() throws -> Live {
        let s = try live()
        s.session.edit(mine)
        s.session.handle(Data(#"{"type":"deleted","by":{"userId":"u2","name":"Bo"}}"#.utf8))
        return s
    }

    /// A journal left on disk, held for `reason` (a replay or a closed window held it), as a crash
    /// leaves it: no live journal, the lock free.
    func leftOnDisk(_ folder: JournalFolder, reason: ScriptJournalHeld.Reason) async -> ScriptJournals {
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let j = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        j.changed(mine)
        _ = await j.writeBeforeSend(mine)
        j.hold(ScriptJournalHeld(reason: reason, mine: mine, theirs: start))
        // The merge took the server's text as the base, as a replay does (what remains is the hold).
        if reason != .scriptGone { j.takeTheirs(base: start, mine: start) }
        await j.waitForDisk()
        await j.simulateCrash()
        return ScriptJournals(store: folder.store, timer: GateTimer())
    }

    /// The journal's two files, byte for byte (nil: gone).
    func files(_ store: ScriptJournalStore, session: String) -> [Data?] {
        [try? Data(contentsOf: store.logURL(key, session: session)), try? Data(contentsOf: store.checkpointURL(key, session: session))]
    }

    func json(_ blocks: [ScreenplayBlock]) throws -> String {
        try String(decoding: JSONEncoder().encode(ScreenplayJSON.document(from: blocks)), as: UTF8.self)
    }

    /// Whether the journal's log was still on disk when each read-back was asked for.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Bool] = []
        func add(_ value: Bool) { lock.withLock { values.append(value) } }
        var atReadBack: [Bool] { lock.withLock { values } }
    }

    /// A server for branches of s1: the read-back gives `readBack()`; `failCreate` refuses the branch.
    func branchServer(readBack: @escaping @Sendable () -> String, log: URL?, seen: Seen, failCreate: Bool = false) throws -> (APIClient, String) {
        let host = "sj-sheets-\(UUID().uuidString.prefix(8))".lowercased()
        let good = try json(mine)
        AudioStubProtocol.setHandler({ r in
            let branch = { (json: String) in #"{"data":{"id":"b1","scriptId":"s1","name":"Min text","content":"","screenplayJson":\#(json),"parentBranchId":null,"createdAt":"2026-11-30T08:00:00.000Z","updatedAt":"2026-11-30T08:00:00.000Z"}}"# }
            switch (r.httpMethod ?? "", r.url?.path() ?? "") {
            case ("POST", "/api/scripts/s1/branches"): return failCreate ? .json(500, #"{"error":"store failed"}"#) : .json(200, branch(good))
            case ("PATCH", "/api/scripts/s1/branches/b1"): return .json(200, branch(good))
            case ("GET", "/api/scripts/s1/branches/b1"):
                seen.add(log.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
                return .json(200, branch(readBack()))
            default: return .json(404, #"{"error":"no"}"#)
            }
        }, host: host)
        return (AudioStubProtocol.api(host), host)
    }

    /// A server for a new script in p1 whose listing (the read-back) gives `readBack()`.
    func newScriptServer(readBack: @escaping @Sendable () -> String, log: URL?, seen: Seen) throws -> (APIClient, String) {
        let host = "sj-sheets-\(UUID().uuidString.prefix(8))".lowercased()
        let doc: @Sendable (String) -> String = { json in #"{"id":"s-new","projectId":"p1","storyId":null,"name":"Filmen (återställt)","content":"","format":"fountain","screenplayJson":\#(json),"createdAt":"2026-11-30T08:00:00.000Z","updatedAt":"2026-11-30T08:00:00.000Z"}"# }
        let good = try json(mine)
        AudioStubProtocol.setHandler({ r in
            switch (r.httpMethod ?? "", r.url?.path() ?? "") {
            case ("POST", "/api/projects/p1/scripts"), ("PATCH", "/api/scripts/s-new"): return .json(200, #"{"data":\#(doc(good))}"#)
            case ("GET", "/api/projects/p1/scripts"):
                seen.add(log.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
                return .json(200, #"{"data":[\#(doc(readBack()))]}"#)
            default: return .json(404, #"{"error":"no"}"#)
            }
        }, host: host)
        return (AudioStubProtocol.api(host), host)
    }

    final class Text: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String
        init(_ value: String) { self.value = value }
        func set(_ new: String) { lock.withLock { value = new } }
        func get() -> String { lock.withLock { value } }
    }

    func reason(_ body: () async throws -> JSONValue) async -> String? {
        do { _ = try await body(); return nil } catch let error as AgentAPIError { return error.reason ?? error.code.rawValue } catch { return "other" }
    }

    // MARK: scripts.saveAsBranch

    @Test func saveAsBranchSavesReadsBackThenLetsGoAndAFailureLeavesTheJournalByteForByte() async throws {
        let s = try replaced(); defer { s.folder.remove() }
        await s.journal.waitForDisk()
        let before = files(s.folder.store, session: s.journal.sessionId)
        #expect(before.allSatisfy { $0 != nil })
        let readBack = Text(try json([sb(.action, "Något annat.")]))
        let seen = Seen()
        let (api, host) = try branchServer(readBack: { readBack.get() }, log: s.journal.logURL, seen: seen)
        // The read-back differs: 422 read_back_failed, the journal as it was.
        #expect(await reason { try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: s.session, journals: s.journals, api: api) }
                == "read_back_failed")
        await s.journal.waitForDisk()
        #expect(files(s.folder.store, session: s.journal.sessionId) == before, "byte for byte")
        #expect(s.session.held?.reason == .replaced)
        // The same: saved, read back while the journal still was there, then let go.
        readBack.set(try json(mine))
        let answer = try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: "Annas rader", owner: owner, open: s.session, journals: s.journals, api: api)
        #expect(answer["readBack"] == .bool(true))
        #expect(answer["branch"]?["id"] == "b1")
        #expect(AudioStubProtocol.log(host).suffix(3) == ["POST /api/scripts/s1/branches", "PATCH /api/scripts/s1/branches/b1", "GET /api/scripts/s1/branches/b1"])
        #expect(seen.atReadBack == [true, true], "the journal was on disk at both read-backs")
        #expect(s.session.held == nil)
        #expect(s.session.journalNotice == nil)
        await s.session.flushNow()
        await s.journal.waitForDisk()
        #expect(!FileManager.default.fileExists(atPath: s.journal.logURL.path), "read back: then the journal goes")
    }

    @Test func aRefusedBranchLeavesTheJournalByteForByte() async throws {
        let s = try replaced(); defer { s.folder.remove() }
        await s.journal.waitForDisk()
        let before = files(s.folder.store, session: s.journal.sessionId)
        let (api, host) = try branchServer(readBack: { "" }, log: nil, seen: Seen(), failCreate: true)
        #expect(await reason { try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: s.session, journals: s.journals, api: api) }
                == "internal")
        #expect(AudioStubProtocol.log(host) == ["POST /api/scripts/s1/branches"], "nothing after the refusal")
        await s.journal.waitForDisk()
        #expect(files(s.folder.store, session: s.journal.sessionId) == before)
        #expect(s.session.held?.mine == mine)
    }

    @Test func saveAsBranchOfAJournalOnDiskReadsBackBeforeItIsEvenOpened() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftOnDisk(folder, reason: .replaced)
        let left = try #require(journals.recoverable(in: owner).first)
        let before = files(folder.store, session: left.contents.sessionId)
        let readBack = Text(try json(start))
        let seen = Seen()
        let (api, _) = try branchServer(readBack: { readBack.get() }, log: folder.store.logURL(key, session: left.contents.sessionId), seen: seen)
        #expect(await reason { try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: nil, journals: journals, api: api) }
                == "read_back_failed")
        #expect(files(folder.store, session: left.contents.sessionId) == before, "byte for byte: not opened, not compacted")
        #expect(journals.liveJournals(key).isEmpty, "its lock was never taken")
        readBack.set(try json(mine))
        _ = try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: nil, journals: journals, api: api)
        #expect(seen.atReadBack == [true, true])
        #expect(files(folder.store, session: left.contents.sessionId) == [nil, nil], "read back: the hold went, and nothing else waited")
        #expect(ScriptJournalWaiting.find(scriptId: "s1", owner: owner, open: nil, journals: journals) == nil)
    }

    // MARK: scripts.saveAsNewScript

    @Test func saveAsNewScriptOfAGoneScreenplayReadsBackThenRetiresTheJournal() async throws {
        let s = try gone(); defer { s.folder.remove() }
        #expect(s.session.held?.reason == .scriptGone)
        await s.journal.waitForDisk()
        let before = files(s.folder.store, session: s.journal.sessionId)
        let readBack = Text(try json([sb(.action, "Något annat.")]))
        let seen = Seen()
        let (api, host) = try newScriptServer(readBack: { readBack.get() }, log: s.journal.logURL, seen: seen)
        #expect(await reason { try await ScriptJournalAgent.saveAsNewScript(scriptId: "s1", name: nil, projectId: "p1", owner: owner, open: s.session, journals: s.journals, api: api) }
                == "read_back_failed")
        await s.journal.waitForDisk()
        #expect(files(s.folder.store, session: s.journal.sessionId) == before, "a failed read-back leaves the journal byte for byte")
        #expect(!s.journal.retired)
        #expect(s.session.held?.mine == mine)
        readBack.set(try json(mine))
        let answer = try await ScriptJournalAgent.saveAsNewScript(scriptId: "s1", name: nil, projectId: "p1", owner: owner, open: s.session, journals: s.journals, api: api)
        #expect(answer["script"]?["id"] == "s-new")
        #expect(answer["readBack"] == .bool(true))
        #expect(AudioStubProtocol.log(host).suffix(3) == ["POST /api/projects/p1/scripts", "PATCH /api/scripts/s-new", "GET /api/projects/p1/scripts"])
        #expect(seen.atReadBack == [true, true], "saved, read back, then retired")
        #expect(s.journal.retired)
        #expect(!s.session.hasUnsentText, "it is in the new script now")
        await s.journal.waitForDisk()
        #expect(files(s.folder.store, session: s.journal.sessionId) == [nil, nil])
    }

    @Test func saveAsNewScriptOfAJournalOnDiskLeavesItByteForByteUntilTheReadBack() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftOnDisk(folder, reason: .scriptGone)
        let left = try #require(journals.recoverable(in: owner).first)
        let before = files(folder.store, session: left.contents.sessionId)
        let readBack = Text(try json(start))
        let seen = Seen()
        let (api, _) = try newScriptServer(readBack: { readBack.get() }, log: folder.store.logURL(key, session: left.contents.sessionId), seen: seen)
        #expect(await reason { try await ScriptJournalAgent.saveAsNewScript(scriptId: "s1", name: "Räddat", projectId: "p1", owner: owner, open: nil, journals: journals, api: api) }
                == "read_back_failed")
        #expect(files(folder.store, session: left.contents.sessionId) == before)
        readBack.set(try json(mine))
        _ = try await ScriptJournalAgent.saveAsNewScript(scriptId: "s1", name: "Räddat", projectId: "p1", owner: owner, open: nil, journals: journals, api: api)
        #expect(seen.atReadBack == [true, true])
        #expect(files(folder.store, session: left.contents.sessionId) == [nil, nil], "a screenplay that is gone: the journal goes whole")
    }

    // the agent API's check order: after the schema, the requirement and the price, the journal's check, and only
    // then the server. Nothing is asked of the server when nothing waits.
    @Test func nothingWaitingAndAGoneBranchAreRefusedBeforeTheServerIsAsked() async throws {
        let s = try live(); defer { s.folder.remove() }
        let (api, host) = try branchServer(readBack: { "" }, log: nil, seen: Seen())
        #expect(await reason { try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: s.session, journals: s.journals, api: api) }
                == "nothing_waiting")
        #expect(await reason { try await ScriptJournalAgent.saveAsNewScript(scriptId: "s1", name: nil, projectId: "p1", owner: owner, open: s.session, journals: s.journals, api: api) }
                == "nothing_waiting")
        let g = try gone(); defer { g.folder.remove() }
        #expect(await reason { try await ScriptJournalAgent.saveAsBranch(scriptId: "s1", name: nil, owner: owner, open: g.session, journals: g.journals, api: api) }
                == "script_gone")
        #expect(AudioStubProtocol.log(host).isEmpty)
        #expect(g.session.held?.mine == mine)
        await g.journal.waitForDisk()
        await s.journal.waitForDisk()
        // In the registry: an open project, editable, batches never; the app asks `editable` first.
        let branch = try #require(AgentOperations.named("scripts.saveAsBranch"))
        let new = try #require(AgentOperations.named("scripts.saveAsNewScript"))
        for op in [branch, new] {
            #expect(op.requires == .openProject && op.method == .POST && !op.paid && !op.batchable && op.param("id")?.location == .path)
        }
        let controller = try await AppSource.load("App/Sources/Agent/AgentController.swift")
        let body = try #require(AppSource.body(of: "private func keepJournaledText(", in: controller))
        let editable = try #require(body.range(of: "try editable(session)"))
        let save = try #require(body.range(of: "ScriptJournalAgent.saveAsBranch("))
        #expect(editable.upperBound < save.lowerBound, "409 read-only comes before the journal's 422")
        #expect(controller.contains(#"case "scripts.saveAsBranch", "scripts.saveAsNewScript": return try await keepJournaledText(op.name, params)"#))
    }

    // MARK: The sheets

    @Test func theConflictSheetsChoicesAreTheSessionsChoices() async throws {
        // Behåll min: this Mac's side into the text, and nothing held.
        let a = try await collided(); defer { a.folder.remove() }
        let sheet = ScriptJournalSheet(.session(a.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: AudioStubProtocol.api("sj-none"), journals: a.journals)
        let conflict = try #require(sheet.conflicts.first)
        #expect(sheet.kind == .yourTextAndTheServers)
        #expect(sheet.offers == [.keepMine(conflict), .keepTheirs(conflict), .saveAsBranch, .later])
        #expect(sheet.suggested == nil, "collisions: nothing is suggested, each place is the user's")
        #expect(sheet.name == "Min text från den här Macen")
        let expected = ScriptJournalMerge.keepMine(conflict, in: a.session.blocks)
        await sheet.choose(.keepMine(conflict))
        #expect(a.session.blocks == expected)
        #expect(a.session.held == nil && sheet.isFinished)
        await a.session.flushNow()
        await a.journal.waitForDisk()

        // Behåll serverns: the server's side stays, this Mac's goes (the user's choice).
        let b = try await collided(); defer { b.folder.remove() }
        let theirs = b.session.blocks
        let sheetB = ScriptJournalSheet(.session(b.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: AudioStubProtocol.api("sj-none"), journals: b.journals)
        await sheetB.choose(.keepTheirs(try #require(sheetB.conflicts.first)))
        #expect(b.session.blocks == theirs && b.session.held == nil && sheetB.isFinished)
        #expect(ScriptJournalSheet.discardsMine(.keepTheirs(conflict)) && ScriptJournalSheet.discardsMine(.discardMine) && !ScriptJournalSheet.discardsMine(.keepMine(conflict))
                && !ScriptJournalSheet.discardsMine(.saveAsBranch) && !ScriptJournalSheet.discardsMine(.saveAsNewScript))
        await b.session.flushNow()
        await b.journal.waitForDisk()

        // Senare: nothing changes.
        let c = try await collided(); defer { c.folder.remove() }
        let sheetC = ScriptJournalSheet(.session(c.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: AudioStubProtocol.api("sj-none"), journals: c.journals)
        let held = c.session.held
        await sheetC.choose(.later)
        #expect(sheetC.isFinished && c.session.held == held && held != nil)
        await c.journal.waitForDisk()
    }

    @Test func aReplacedDocumentSuggestsTheBranchAndPutsBackOrDiscardsOnlyByChoice() async throws {
        let a = try replaced(); defer { a.folder.remove() }
        let sheet = ScriptJournalSheet(.session(a.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: AudioStubProtocol.api("sj-none"), journals: a.journals)
        #expect(sheet.isReplaced && sheet.conflicts.isEmpty)
        #expect(sheet.suggested == .saveAsBranch, "a design decision")
        #expect(sheet.offers == [.saveAsBranch, .putMineBack, .discardMine, .later])
        #expect(sheet.mine == mine, "Exportera… writes this Mac's text")
        await sheet.choose(.putMineBack)
        #expect(a.session.blocks == mine)
        #expect(a.session.replacement?.name == "Återställ osparad text")
        #expect(sheet.isFinished)
        await a.session.flushNow()
        await a.journal.waitForDisk()

        let b = try replaced(); defer { b.folder.remove() }
        let shown = b.session.blocks
        let sheetB = ScriptJournalSheet(.session(b.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: AudioStubProtocol.api("sj-none"), journals: b.journals)
        await sheetB.choose(.discardMine)
        #expect(b.session.held == nil && b.session.blocks == shown && sheetB.isFinished)
        await b.session.flushNow()
        await b.journal.waitForDisk()

        // Spara min text som gren… through the sheet: the same read-back first.
        let c = try replaced(); defer { c.folder.remove() }
        let readBack = Text(try json(start))
        let (api, _) = try branchServer(readBack: { readBack.get() }, log: c.journal.logURL, seen: Seen())
        let sheetC = ScriptJournalSheet(.session(c.session), scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: api, journals: c.journals)
        sheetC.name = "  "
        await sheetC.choose(.saveAsBranch)
        #expect(sheetC.failure is ScriptJournalReadBack.Mismatch)
        #expect(!sheetC.isFinished && c.session.held != nil)
        readBack.set(try json(mine))
        await sheetC.choose(.saveAsBranch)
        #expect(sheetC.failure == nil && sheetC.isFinished && c.session.held == nil)
        await c.session.flushNow()
        await c.journal.waitForDisk()
    }

    @Test func theDeletedScriptSheetSavesANewScriptReadBackOrLeavesTheText() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftOnDisk(folder, reason: .scriptGone)
        let waiting = try #require(ScriptJournalWaiting.find(scriptId: "s1", owner: owner, open: nil, journals: journals))
        let readBack = Text(try json(start))
        let (api, _) = try newScriptServer(readBack: { readBack.get() }, log: nil, seen: Seen())
        let sheet = ScriptJournalSheet(waiting, scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: api, journals: journals)
        #expect(sheet.kind == .scriptGone)
        #expect(sheet.offers == [.saveAsNewScript, .later])
        #expect(sheet.suggested == .saveAsNewScript)
        #expect(sheet.name == "Filmen (återställt)")
        #expect(sheet.mine == mine)
        await sheet.choose(.later)
        #expect(sheet.isFinished && ScriptJournalWaiting.find(scriptId: "s1", owner: owner, open: nil, journals: journals) != nil, "Avbryt leaves it")
        let again = ScriptJournalSheet(waiting, scriptId: "s1", scriptName: "Filmen", projectId: "p1", api: api, journals: journals)
        await again.choose(.saveAsNewScript)
        #expect(again.failure != nil && !again.isFinished)
        #expect(ScriptJournalWaiting.find(scriptId: "s1", owner: owner, open: nil, journals: journals) != nil)
        readBack.set(try json(mine))
        await again.choose(.saveAsNewScript)
        #expect(again.failure == nil && again.isFinished && again.held == nil)
        #expect(ScriptJournalWaiting.find(scriptId: "s1", owner: owner, open: nil, journals: journals) == nil)
        #expect(folder.store.sessions(in: owner).isEmpty)
    }

    @Test func theBandOpensTheRightSheet() async throws {
        #expect(ScreenplaySession.JournalNotice.conflict(count: 2).sheet == .yourTextAndTheServers)
        #expect(ScreenplaySession.JournalNotice.replaced.sheet == .yourTextAndTheServers)
        #expect(ScreenplaySession.JournalNotice.scriptGone.sheet == .scriptGone)
        for note: ScreenplaySession.JournalNotice in [.sent(block: 0), .readOnly, .tooLarge] { #expect(note.sheet == nil, "\(note)") }
        let views = try await AppSource.load("App/Sources/Screenplay/ScriptJournalViews.swift")
        // Visa… only when the line has a sheet and the text is held; it opens the open session's.
        #expect(views.contains("note.sheet != nil && held != nil"))
        #expect(views.contains("if Self.offersSheet(note, held: session.held) {"))
        #expect(views.contains("sheet = ScriptJournalSheet(.session(session), scriptId: scriptId, scriptName: scriptName, projectId: project.project.id, api: project.api)"))
        #expect(views.contains(".appSheet(item: $sheet) { model in ScriptJournalSheetView(model: model) }"))
        #expect(views.contains("case .yourTextAndTheServers: ScriptJournalConflictSheet(model: model)"))
        #expect(views.contains("case .scriptGone: ScriptJournalGoneSheet(model: model)"))
        // The project window's line for a screenplay that is gone opens its sheet too, from disk.
        #expect(views.contains("ScriptJournalWaiting.find(scriptId: line.scriptId, owner: owner, open: session.openScreenplay, journals: .shared)"))
        let screen = try await AppSource.load("App/Sources/Screenplay/ScreenplayScreen.swift")
        #expect(screen.contains("ScriptJournalBand(session: session, note: note, scriptName: script.name, scriptId: scriptId, project: project)"))
    }

    /// Every button does the SparkKit choice of its name, and Return confirms none of them: no
    /// default button in either sheet, Esc is Senare / Avbryt, and the one default (Avbryt) is in
    /// the question before Släng.
    @Test @concurrent nonisolated func theButtonsAreTheChoicesAndReturnConfirmsNone() async throws {
        let views = try AppSource.read("App/Sources/Screenplay/ScriptJournalViews.swift")
        let conflict = try #require(AppSource.body(of: "struct ScriptJournalConflictSheet: View", in: views))
        let gone = try #require(AppSource.body(of: "struct ScriptJournalGoneSheet: View", in: views))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.keepMine")) { choose(.keepMine(conflict)) }"#))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.saveAsBranch")) { choose(.saveAsBranch) }"#))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.putMineBack")) { choose(.putMineBack) }"#))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.later"), role: .cancel) { choose(.later) }"#))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.keepTheirs"), role: .destructive) { choose(.keepTheirs(conflict)) }"#))
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.discard"), role: .destructive) { confirmDiscard = true }"#), "Släng asks first")
        #expect(conflict.contains(#"Button(L("scriptJournal.sheet.discard.confirm"), role: .destructive) { choose(.discardMine) }"#))
        #expect(gone.contains(#"Button(L("scriptJournal.gone.saveAsNew")) { choose(.saveAsNewScript) }"#))
        #expect(gone.contains(#"Button(L("common.cancel"), role: .cancel) { choose(.later) }"#))
        // Esc is Senare / Avbryt.
        #expect(conflict.contains("choose(.later) }\n                    .keyboardShortcut(.cancelAction)"))
        #expect(gone.contains("choose(.later) }\n                    .keyboardShortcut(.cancelAction)"))
        // Return: no default in the sheets; in the question before Släng it is Avbryt.
        #expect(!gone.contains(".defaultAction"))
        #expect(conflict.components(separatedBy: ".defaultAction").count - 1 == 1)
        #expect(conflict.contains("Button(L(\"common.cancel\"), role: .cancel) {}\n                .keyboardShortcut(.defaultAction)"))
        // The suggested choice is marked, never made the default.
        #expect(conflict.contains("if model.suggested == .saveAsBranch {"))
    }

    @Test func theNewButtonsHaveRowsAndTheKeepingOnesAreOperations() {
        let rows = Dictionary(uniqueKeysWithValues: WindowAction.all.map { ($0.id, $0.agent) })
        #expect(rows["sheets.manustextSparaSomGren"] == .operation("scripts.saveAsBranch"))
        #expect(rows["sheets.manusetBorttagetSparaSomNyttManus"] == .operation("scripts.saveAsNewScript"))
        for id in ["sheets.manustextBehallMin", "sheets.manustextBehallServerns", "sheets.manustextLaggInMinTextIgen", "sheets.manustextSlangMinText"] {
            #expect(rows[id] == .none(.discardsChanges), "\(id): choosing between the two texts is the user's")
        }
        #expect(rows["sheets.manusjournalenExportera"] == .none(.panelFiles))
        #expect(!WindowAction.knownGaps.values.contains { !$0.isDisjoint(with: rows.keys.filter { $0.hasPrefix("sheets.manustext") || $0.hasPrefix("sheets.manusetBorttaget") }) })
    }
}
