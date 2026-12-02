import Foundation
import Testing
@testable import SparkKit

/// Block discard (D2): Släng at sign-out (`SignOutCanvasJournals`, `CanvasJournals.discardAll`)
/// with a canvas save already on its way. Before, the journals were let go at once, and the save on
/// its way, the saves that waited behind it, the window's loop and its teardown could all still
/// reach the server: a write after Släng that nothing told of.
/// - Not sent yet: never sent (the server's PATCH count says so).
/// - On its way: waited for (`CanvasDiscardWait`), the same line as block reopen past 0.3 s.
/// - Taken: "N ändringar hann sparas innan du slängde", with Visa, which selects them.
/// - Refused: nothing written, nothing told.
///
/// One open project as the app has it (`CanvasJournalTests.Opened`), its save held on its way by
/// a gate (`SendGate`), never by a time.
@MainActor
@Suite(.swedish, .temporaryFolders) struct DiscardWaitsForSaveOnItsWayTests {
    typealias JournalServer = CanvasJournalTests.JournalServer
    typealias Opened = CanvasJournalTests.Opened
    typealias SendGate = CanvasJournalTests.SendGate
    static let anna = CanvasJournalTests.anna
    static func note(_ id: String, x: Double = 0) -> CanvasNode { CanvasJournalTests.note(id, x: x) }

    @MainActor final class Flag { var isSet = false }

    /// The saver returned without a request.
    static func sentNothing(_ outcome: CanvasSaver.Outcome) -> Bool {
        if case .nothingToSave = outcome { true } else { false }
    }

    /// The window: n1 moved to x 40 and n3 removed, in a save held at `gate` (on its way); then n2
    /// added, and a save and the replay's send that wait behind it (not sent yet).
    struct Held {
        let window: Opened
        let onItsWay: Task<CanvasSaver.Outcome, Never>
        let queued: Task<CanvasSaver.Outcome, Never>
        let queuedReplay: Task<CanvasSaver.Outcome, Never>
    }

    static func hold(_ server: JournalServer, _ journals: CanvasJournals, root: URL, gate: SendGate) async throws -> Held {
        server.put(note("n1"))
        server.put(note("n3"))
        let window = try await Opened.open(server, journals, onItsWay: gate)
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        window.canvas.remove(["n3"])
        let onItsWay = Task { await window.saver.save() }
        try #require(await TestWait.until { !window.journal.savesOnTheirWay.isEmpty }, "the save is on its way")
        window.canvas.add(note("n2"))
        // Each waits behind the one on its way from the moment its flag is set: nothing suspends
        // between the flag and the saver's wait.
        let saveWaits = Flag(), replayWaits = Flag()
        let queued = Task { saveWaits.isSet = true; return await window.saver.save() }
        let queuedReplay = Task { replayWaits.isSet = true; return await window.saver.sendJournal { ([Self.note("n5")], []) } }
        try #require(await TestWait.until { saveWaits.isSet && replayWaits.isSet }, "two saves wait behind it")
        window.journal.flush()
        try #require(CanvasJournalTests.onDisk(root)?.entries.map(\.nodeId) == ["n1", "n2", "n3"])
        return Held(window: window, onItsWay: onItsWay, queued: queued, queuedReplay: queuedReplay)
    }

    // MARK: Taken

    /// Släng while a save is held: the line past 0.3 s, no request meanwhile; the gate opens and
    /// the save lands. The notice says N (n1 changed, n3 removed: 2), and Visa selects what was
    /// saved in the project opened again. The saves that waited, and any save asked for after
    /// Släng, are never sent: one PATCH in all.
    @Test func slangWhileASaveIsOnItsWayToldWhatLandedAndVisaSelectsIt() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        let journals = CanvasJournalTests.journals(root)
        let gate = SendGate()
        defer { gate.open() }
        let held = try await Self.hold(server, journals, root: root, gate: gate)
        let window = held.window

        SignOutCanvasJournals.answer(.discard, journals: journals, userId: "user-anna")
        let wait = journals.discardWait
        #expect(wait.isWaiting, "Släng waits for the save on its way")
        #expect(CanvasJournalTests.onDisk(root) == nil && window.journal.discarded && journals.liveJournal(for: Self.anna) == nil, "let go at once")
        #expect(await TestWait.until { wait.isShown } && wait.isShown, "past 0.3 s the window says so")
        #expect(PreviousCanvasSaveWait.message == "Väntar på att förra sparningen blir klar…", "the same line as block reopen")
        #expect(server.started == 0, "held: the server has seen nothing")

        let landing = Task { await wait.landed() }
        gate.open()
        let landed = await landing.value
        #expect(!(await held.onItsWay.value).isFailure, "the save on its way was taken")
        #expect(Self.sentNothing(await held.queued.value), "the save that waited behind it is not sent")
        #expect(Self.sentNothing(await held.queuedReplay.value), "nor the replay's")
        // The window's loop and its teardown after Släng: nothing, and nothing left to ask about.
        window.canvas.add(Self.note("n4"))
        #expect(Self.sentNothing(await window.saver.save()) && !window.canvas.isDirty)
        #expect(server.started == 1 && server.answered == 1, "one PATCH in all: \(server.order)")
        #expect(server.patches.count == 1 && server.patches.first?.upserts == ["n1"] && server.patches.first?.removals == ["n3"])
        #expect(server.node("n2") == nil && server.node("n4") == nil && server.node("n5") == nil, "nothing that waited reached the server")
        #expect(!wait.isWaiting && !wait.isShown)

        // The notice: N, where, and Visa.
        #expect(landed == [CanvasDiscardLanded(owner: Self.anna, projectName: "Filmen", changed: ["n1"], removed: ["n3"])])
        #expect(CanvasDiscardLanded.title(landed) == "2 ändringar hann sparas innan du slängde")
        let told = bothLanguages { CanvasDiscardLanded.message(landed) }
        #expect(told.sv == "Servern hade redan tagit emot de 2 ändringarna, så de finns kvar i ”Filmen”. Resten slängdes.")
        #expect(told.en == "The server had already received those 2 changes, so they are still in “Filmen”. The rest was discarded.")
        let one = [CanvasDiscardLanded(owner: Self.anna, projectName: "Filmen", changed: ["n1"], removed: [])]
        let words = bothLanguages { CanvasDiscardLanded.title(one) }
        #expect(words.sv == "1 ändring hann sparas innan du slängde" && words.en == "1 change was saved before you discarded")
        // One change is "den" / "it", never "dem" / "them".
        let oneWhere = bothLanguages { CanvasDiscardLanded.message(one) }
        #expect(oneWhere.sv == "Servern hade redan tagit emot den, så den finns kvar i ”Filmen”. Resten slängdes.")
        #expect(oneWhere.en == "The server had already received it, so it is still in “Filmen”. The rest was discarded.")
        #expect(bothLanguages { CanvasDiscardLanded.title(landed) }.en == "2 changes were saved before you discarded")
        #expect(CanvasDiscardLanded.showTitle == "Visa" && CanvasDiscardLanded.signOutTitle == "Logga ut")
        #expect(await wait.landed().isEmpty, "told once")

        // Visa: the project opens again (a fresh session, with a journal of its own) and selects it.
        let reveal = CanvasDiscardReveal()
        let shown = try #require(CanvasDiscardLanded.shown(landed))
        reveal.show(shown)
        #expect(reveal.reopens == 1, "every project window of the user is made again")
        let again = try await Opened.open(server, journals)
        #expect(again.journal !== window.journal && !again.journal.discarded && again.journal.isEmpty)
        #expect(!reveal.take(projectId: "p2", in: again.canvas), "another project selects nothing")
        #expect(reveal.take(projectId: "p1", in: again.canvas))
        #expect(again.canvas.selection == ["n1"], "Visa selects what was saved")
        #expect(again.canvas.nodesByID["n1"]?.x == 40 && again.canvas.nodesByID["n3"] == nil && again.canvas.nodesByID["n2"] == nil,
                "the server's canvas: what landed, nothing of what was thrown away")
        #expect(reveal.request == nil && !reveal.take(projectId: "p1", in: again.canvas), "once")
    }

    // MARK: Refused

    /// Släng while a save is held, and the server refuses it (503): the wait ends, nothing was
    /// written and nothing is told; the saves that waited are not sent either.
    @Test func slangWhileASaveIsOnItsWayAndTheServerRefusesItTellsNothing() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        let journals = CanvasJournalTests.journals(root)
        let gate = SendGate()
        defer { gate.open() }
        let held = try await Self.hold(server, journals, root: root, gate: gate)
        server.patchStatus = 503

        SignOutCanvasJournals.answer(.discard, journals: journals, userId: "user-anna")
        let wait = journals.discardWait
        #expect(wait.isWaiting)
        let landing = Task { await wait.landed() }
        gate.open()
        #expect(await landing.value.isEmpty, "nothing taken: no notice")
        #expect((await held.onItsWay.value).isFailure, "refused")
        #expect(Self.sentNothing(await held.queued.value), "the save that waited is not sent")
        #expect(Self.sentNothing(await held.queuedReplay.value), "nor the replay's")
        #expect(server.started == 1 && server.patches.isEmpty, "nothing written: \(server.order)")
        #expect(server.node("n1")?.x == 0 && server.node("n3") != nil)
        // The refusal put the changes back in the canvas; the next save of the window lets them go.
        #expect(Self.sentNothing(await held.window.saver.save()) && !held.window.canvas.isDirty && server.started == 1)
        #expect(!wait.isWaiting && !wait.isShown)
        #expect(CanvasJournalTests.onDisk(root) == nil, "the journal went with Släng, and nothing wrote it back")
    }

    // MARK: Nothing on its way

    /// Släng with nothing on its way: at once, as before. Without a user id there is no journal
    /// and nothing to discard.
    @Test func slangWithNothingOnItsWayIsAtOnce() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let journals = CanvasJournalTests.journals(root)
        let window = try await Opened.open(server, journals)
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        window.journal.flush()
        server.patchStatus = 503
        #expect(await window.saver.save().isFailure, "refused before Släng: kept on this Mac")

        SignOutCanvasJournals.answer(.discard, journals: journals, userId: nil)
        #expect(CanvasJournalTests.onDisk(root)?.entries.map(\.nodeId) == ["n1"], "without a user id: nothing happens")

        SignOutCanvasJournals.answer(.discard, journals: journals, userId: "user-anna")
        let wait = journals.discardWait
        #expect(!wait.isWaiting && !wait.isShown, "nothing on its way: no wait")
        #expect(await wait.landed().isEmpty)
        #expect(CanvasJournalTests.onDisk(root) == nil && SignOutCanvasJournals.question(journals, userId: "user-anna") == nil, "gone at once")
        server.patchStatus = 200
        #expect(Self.sentNothing(await window.saver.save()) && server.started == 1, "and never sent after it")
    }

    // MARK: Spara som nytt projekt

    /// Spara som nytt projekt is not Släng: a save on its way still goes to the old project, as
    /// before, and nothing is waited for or told.
    @Test func sparaSomNyttSendsASaveOnItsWayToTheOldProject() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        server.put(Self.note("n1"))
        let journals = CanvasJournalTests.journals(root)
        let gate = SendGate()
        defer { gate.open() }
        let window = try await Opened.open(server, journals, onItsWay: gate)
        window.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        let onItsWay = Task { await window.saver.save() }
        try #require(await TestWait.until { !window.journal.savesOnTheirWay.isEmpty })

        // The workspace's list no longer has p1 (in the trash, say): Spara som nytt projekt.
        let orphan = try #require(journals.orphans(userId: "user-anna", workspaceId: "ws-1", listed: []).first)
        let made = try await CanvasJournalRescue.saveAsNewProject(orphan, api: server.api(), journals: journals)
        #expect(window.journal.retired && !window.journal.discarded, "retired, not discarded")
        #expect(!journals.discardWait.isWaiting, "nothing is waited for")
        let rescued = server.nodes(in: made.id)
        #expect(rescued.count == 1 && rescued.first?.x == 40)

        gate.open()
        #expect(!(await onItsWay.value).isFailure, "the save on its way went through")
        #expect(server.patches.map(\.project) == [made.id, "p1"], "to the old project, as before: \(server.patches.map(\.project))")
        #expect(server.node("n1")?.x == 40 && server.nodes(in: made.id) == rescued, "the new project is not touched by it")
        #expect(CanvasJournalTests.onDisk(root) == nil)
    }

    // MARK: The code

    /// Every Släng goes through the wait, by the source: `discardAll` follows the saves on their
    /// way before it lets anything go, and is called only from Släng; the saver sends nothing for a
    /// discarded journal; the app's sign-out waits for what landed before it signs out, shows the
    /// line with no Stopp, and the notice with Visa (no destructive default); Visa makes the project
    /// screens again and selects what was saved.
    @Test @concurrent nonisolated func everySlangGoesThroughTheWait() async throws {
        let kit = "Packages/SparkKit/Sources/SparkKit"
        let journal = try AppSource.read("\(kit)/Sync/CanvasJournal.swift")
        let code = journal.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        func count(_ text: String, in source: String) -> Int { source.components(separatedBy: text).count - 1 }

        let discardAll = try #require(AppSource.body(of: "func discardAll(userId: String)", in: code))
        let follow = try #require(discardAll.range(of: "discardWait.follow(open.filter { $0.key.userId == userId }.map(\\.value))"))
        let letGo = try #require(discardAll.range(of: "journal.discard()"))
        let removed = try #require(discardAll.range(of: "store.removeAllJournals(userId: userId)"))
        #expect(follow.upperBound < letGo.lowerBound && letGo.upperBound < removed.lowerBound, "followed before anything is let go")
        #expect(count("discardWait.follow(", in: code) == 1 && count(".discard()", in: code) == 1, "only Släng discards")
        #expect(count("discardAll(userId:", in: code) == 2, "its declaration and Släng")
        let discard = try #require(AppSource.body(of: "func discard()", in: code))
        #expect(discard.contains("discarded = true") && discard.contains("retire()"))
        let answer = try #require(AppSource.body(of: "public static func answer(_ answer: Answer, journals: CanvasJournals", in: code))
        #expect(answer.contains("guard let userId, !userId.isEmpty else { return }"), "without a user id: as before")
        let saveAsNew = try AppSource.read("\(kit)/Sync/CanvasJournalReplay.swift")
        #expect(!saveAsNew.contains(".discard()") && saveAsNew.contains("try journals.retire(orphan.owner)"), "Spara som nytt projekt retires, as before")

        let saver = try AppSource.read("\(kit)/Sync/CanvasSaver.swift")
        let save = try #require(AppSource.body(of: "public func save() async -> Outcome", in: saver))
        let waits = try #require(save.range(of: "while let running { _ = await running.value }"))
        let cancel = try #require(save.range(of: "if journal?.discarded == true { _ = canvas.takePendingChanges(); return .nothingToSave }"))
        let sets = try #require(save.range(of: "journal?.saveSetsOff()"))
        #expect(waits.upperBound < cancel.lowerBound && cancel.upperBound < sets.lowerBound, "after the wait, before it sets off")
        let send = try #require(AppSource.body(of: "public func sendJournal(", in: saver))
        let sendWaits = try #require(send.range(of: "while let running { _ = await running.value }"))
        let sendCancel = try #require(send.range(of: "guard journal?.discarded != true else { return .nothingToSave }"))
        let reads = try #require(send.range(of: "let (upserts, removals) = changes()"))
        #expect(sendWaits.upperBound < sendCancel.lowerBound && sendCancel.upperBound < reads.lowerBound)

        // The app: the one Släng, then the wait, then the sign-out or the notice.
        let question = try AppSource.read("App/Sources/Support/SignOutQuestion.swift")
        let answerCanvas = try HitTargetTests.part(of: question, from: "func answerCanvas(_ answer: SignOutCanvasJournals.Answer, session: AppSession) {",
                                                   to: "/// Visa: the sign-out stops here")
        let asked = try #require(answerCanvas.range(of: "SignOutCanvasJournals.answer(answer, journals: .shared, userId: session.user?.id)"))
        let landed = try #require(answerCanvas.range(of: "let landed = await wait.landed()"))
        let empty = try #require(answerCanvas.range(of: "guard !landed.isEmpty else { finish(session); return }"))
        #expect(asked.upperBound < landed.lowerBound && landed.upperBound < empty.lowerBound, "the sign-out after the wait")
        #expect(answerCanvas.contains("guard answer == .discard, wait.isWaiting else { finish(session); return }"), "nothing on its way: at once")
        #expect(answerCanvas.contains("discardLanded = landed"))
        let wait = try HitTargetTests.part(of: question, from: ".appSheet(isPresented: Binding(get: { flow.waitsForDiscard && CanvasJournals.shared.discardWait.isShown }",
                                           to: "// The server took it")
        #expect(wait.contains("Text(PreviousCanvasSaveWait.message)") && !wait.contains("Button("), "the same line, no Stopp")
        let notice = try HitTargetTests.part(of: question, from: ".alert(CanvasDiscardLanded.title(flow.discardLanded ?? [])", to: "} message: {")
        #expect(notice.contains("Button(CanvasDiscardLanded.showTitle) { flow.showDiscardLanded() }\n                .keyboardShortcut(.defaultAction)"))
        #expect(notice.contains("Button(CanvasDiscardLanded.signOutTitle, role: .cancel) { flow.signOutAfterDiscardLanded(session) }"))
        #expect(!notice.contains("role: .destructive"))
        for file in AppSource.swiftFiles(under: "App/Sources") where !file.hasSuffix("Support/SignOutQuestion.swift") {
            let source = try AppSource.read(file)
            #expect(!source.contains("SignOutCanvasJournals.answer("), "\(file): Släng only from the sign-out's question")
        }
        let browser = try AppSource.read("App/Sources/Projects/ProjectBrowserView.swift")
        #expect(browser.contains("ProjectScreen(project: project)") && browser.contains(".id(\"\\(project.id)\\n\\(CanvasDiscardReveal.shared.reopens)\")"))
        #expect(browser.contains(".onChange(of: CanvasDiscardReveal.shared.request?.id) { revealDiscardLanded() }"))
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let open = try HitTargetTests.part(of: screen, from: "private func open() async {", to: "await session.run()")
        let made = try #require(open.range(of: "self.session = session"))
        let selects = try #require(open.range(of: "if CanvasDiscardReveal.shared.take(projectId: project.id, in: session.canvas) { mode = .canvas }"))
        #expect(made.upperBound < selects.lowerBound)
    }
}
