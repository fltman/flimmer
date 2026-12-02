import Foundation
import Testing
@testable import SparkKit

/// The app's side of the script journal: the rescue of a project or a
/// screenplay the server no longer has, the one sign-out question, the close when the access
/// goes, and the app's wiring (source). A journal folder per test, a fake server as a URLProtocol.
@MainActor
@Suite(.swedish) struct ScriptJournalAppTests {
    let key = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p-gone", scriptId: "s1")
    let mine = [sb(.sceneHeading, "INT. KÖK - DAG"), sb(.action, "Text som bara finns på Macen – ”räddad”.")]
    func bytes(_ blocks: [ScreenplayBlock]) -> Data { Data(blocks.map(\.text).joined(separator: "\n").utf8) }

    /// A journal with text that waits, left as a crash leaves it.
    func leftJournal(_ folder: JournalFolder, key: ScriptJournalKey? = nil) async -> ScriptJournals {
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let j = journals.open(key ?? self.key, scriptName: "Manus", projectName: "Filmen", serverHost: "test.invalid")
        j.changed(mine)
        _ = await j.writeBeforeSend(mine)
        await j.simulateCrash()
        return ScriptJournals(store: folder.store, timer: GateTimer())
    }

    func document(_ id: String, _ blocks: [ScreenplayBlock]) throws -> String {
        let json = try String(decoding: JSONEncoder().encode(ScreenplayJSON.document(from: blocks)), as: UTF8.self)
        return #"{"id":"\#(id)","projectId":"p-new","storyId":null,"name":"Manus","content":"","format":"fountain","screenplayJson":\#(json),"createdAt":"2026-11-28T08:00:00.000Z","updatedAt":"2026-11-28T08:00:00.000Z"}"#
    }

    @Test func aRescuedProjectsScreenplayGoesIntoTheNewProjectAndIsReadBackBeforeItsJournalGoes() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftJournal(folder)
        let orphans = await journals.orphans(userId: "anna", workspaceId: "ws", listed: [])
        let orphan = try #require(orphans.first)
        #expect(bytes(orphan.blocks) == bytes(mine))
        let host = "sj-rescue-\(UUID().uuidString.prefix(8))".lowercased()
        let good = try document("s-new", mine), bad = try document("s-new", [sb(.action, "Något annat.")])
        nonisolated(unsafe) var listed = bad
        AudioStubProtocol.setHandler({ r in
            switch (r.httpMethod ?? "", r.url?.path() ?? "") {
            case ("POST", "/api/projects/p-new/scripts"), ("PATCH", "/api/scripts/s-new"): return .json(200, #"{"data":\#(good)}"#)
            case ("GET", "/api/projects/p-new/scripts"): return .json(200, #"{"data":[\#(listed)]}"#)
            default: return .json(404, #"{"error":"no"}"#)
            }
        }, host: host)
        let api = AudioStubProtocol.api(host)
        // Read back different: the journal stays.
        await #expect(throws: (any Error).self) { try await ScriptJournalRescue.saveOrphans(orphans, into: "p-new", api: api, journals: journals) }
        #expect(FileManager.default.fileExists(atPath: orphan.files[0].path))
        listed = good
        try await ScriptJournalRescue.saveOrphans(orphans, into: "p-new", api: api, journals: journals)
        #expect(!FileManager.default.fileExists(atPath: orphan.files[0].path), "read back the same: then the journal goes")
        #expect(await journals.orphans(userId: "anna", workspaceId: "ws", listed: []).isEmpty)
    }

    @Test func theExportIsFountainReadBackAndTakesNothingAway() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftJournal(folder)
        let orphan = try #require(await journals.orphans(userId: "anna", workspaceId: "ws", listed: []).first)
        let url = folder.url.appendingPathComponent(ScriptJournalRescue.fileName("Manus: utkast"))
        #expect(url.lastPathComponent == "Manus- utkast.fountain")
        _ = try ScriptJournalRescue.export(orphan.blocks, name: orphan.scriptName, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("Text som bara finns på Macen – ”räddad”."))
        #expect(FileManager.default.fileExists(atPath: orphan.files[0].path), "Exportera takes nothing away")
        #expect(ScriptJournalRescue.projectsWithoutCanvas([orphan], canvas: []).map(\.owner) == [key.project])
    }

    @Test func oneSignOutQuestionCountsTheScreenplaysAndSlängLetsThemGo() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = await leftJournal(folder)
        let other = ScriptJournalKey(userId: "anna", workspaceId: "ws", projectId: "p-two", scriptId: "s2")
        _ = await leftJournal(folder, key: other)
        let canvasRoot = folder.url.appendingPathComponent("Journal", isDirectory: true)
        let canvas = CanvasJournals(store: CanvasJournalStore(root: canvasRoot))
        #expect(await SignOutJournals.question(canvas: canvas, scripts: journals, userId: "anna") == 2, "two projects with screenplay text")
        #expect(await SignOutJournals.question(canvas: canvas, scripts: journals, userId: "bo") == nil, "another user sees none")
        #expect(SignOutJournals.title(count: 2) == "Ändringar i 2 projekt har inte sparats på servern.")
        // Behåll keeps them.
        SignOutJournals.answerScripts(.keep, scripts: journals, userId: "anna")
        #expect(await SignOutJournals.question(canvas: canvas, scripts: journals, userId: "anna") == 2)
        SignOutJournals.answerScripts(.discard, scripts: journals, userId: "anna")
        #expect(await SignOutJournals.question(canvas: canvas, scripts: journals, userId: "anna") == nil)
        #expect(SignOutCanvasJournals.escapeAnswer == .keep, "Esc keeps")
    }

    // 10: the access goes while a batch is held.
    @Test func removedWhileABatchIsHeldTheNoticeSaysItIsKeptAndItIsInTheBannerAfter() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let journal = journals.open(key, scriptName: "Manus", projectName: "Filmen", serverHost: "test.invalid")
        let wire = ScriptJournalSessionTests.Wire()
        let session = ScreenplaySession(transport: wire, journal: journal)
        session.flushDelay = .seconds(3600)
        session.handle(Data(#"{"type":"snapshot","blocks":[],"ack":0,"role":"editor","fp":"f"}"#.utf8))
        session.edit(mine)
        await session.flushNow()
        #expect(wire.ops.count == 1)
        session.handle(Data(#"{"type":"removed"}"#.utf8))
        await session.stop()   // ProjectAccessClose's stopChannels: the journal is written as it stops
        let unsent = UnsentScreenplay(scriptName: "Manus", blocks: session.unsentBlocks, keptOnThisMac: journal.isKeptOnThisMac)
        #expect(unsent.keptOnThisMac)
        let work = UnsavedWork(screenplay: unsent.scriptName, screenplayKeptOnThisMac: unsent.keptOnThisMac)
        #expect(work.lines == ["Texten i manuset ”Manus” som inte hann skickas finns kvar på den här Macen."])
        #expect(unsent.fountain.contains("Text som bara finns på Macen – ”räddad”."))
        // After Stäng the project is not listed: its text is an orphan, in the banner.
        let orphan = try #require(await journals.orphans(userId: "anna", workspaceId: "ws", listed: []).first)
        #expect(bytes(orphan.blocks) == bytes(mine))
    }

    // The app's wiring, by the source.
    @Test @concurrent nonisolated func theAppWritesTheJournalAtQuitSendsTheLastBatchAndGivesManusItsJournal() async throws {
        let quit = try AppSource.read("App/Sources/Support/QuitController.swift")
        #expect(quit.contains("await ScriptJournals.shared.flushAll()"))
        let session = try AppSource.read("App/Sources/Projects/ProjectSession.swift")
        let saveBeforeQuit = try #require(AppSource.body(of: "func saveBeforeQuit() async -> Bool", in: session))
        #expect(saveBeforeQuit.contains("await openScreenplay?.sendAndWait()"))
        #expect(session.contains("scriptReplayRun = Task { await replayScriptJournals() }"))
        let unsent = try #require(AppSource.body(of: "var unsentScreenplay: UnsentScreenplay?", in: session))
        #expect(unsent.contains("openScreenplay.unsentBlocks") && unsent.contains("isKeptOnThisMac"))
        let manus = try AppSource.read("App/Sources/Screenplay/ScreenplayScreen.swift")
        #expect(manus.contains("await project.screenplayJournal(scriptId: scriptId, scriptName: script.name)"))
        #expect(manus.contains("journal: journal)"))
        let app = try AppSource.read("App/Sources/SparkApp.swift")
        #expect(app.contains("ScriptJournalStore.useStandardRoot("))
        let signOut = try AppSource.read("App/Sources/Support/SignOutQuestion.swift")
        #expect(signOut.contains("SignOutJournals.question(") && signOut.contains("SignOutJournals.answerScripts("))
    }
}
