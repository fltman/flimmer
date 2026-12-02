import Foundation
import Testing
@testable import SparkKit

/// Block reopen: a project opened again in this run waits, before it reads the server's canvas,
/// for the last save of a window of it that closed with that save still on its way
/// (`PreviousCanvasSaveWait`). Before, the new window read the canvas at once; the old save came
/// back confirmed afterwards and emptied the shared journal (`CanvasJournals.shared`), so the new
/// window showed the canvas from before the change while the server had it.
///
/// Two sessions as the app has them (`CanvasJournalTests.Opened`: the GET, the canvas, its saver,
/// the replay), on ONE `CanvasJournals`, as in one process. The closed window's save is held on
/// its way by a gate (`SendGate`), never by a time.
@MainActor
@Suite(.swedish, .temporaryFolders) struct ReopenWaitsForPreviousSaveTests {
    typealias JournalServer = CanvasJournalTests.JournalServer
    typealias Opened = CanvasJournalTests.Opened
    typealias SendGate = CanvasJournalTests.SendGate
    nonisolated static let anna = CanvasJournalTests.anna
    static func note(_ id: String, x: Double = 0) -> CanvasNode { CanvasJournalTests.note(id, x: x) }

    /// The project opened again, as `ProjectScreen.open` does it: the closed window's saves first
    /// (the project's live journal in this run), then the GET and the session; after Stopp, what
    /// those saves bring to the server later is shown (`CanvasModel.adoptLanded`).
    static func reopen(_ server: JournalServer, _ journals: CanvasJournals, wait: PreviousCanvasSaveWait,
                       done: Flag? = nil) async throws -> (project: Opened, waited: PreviousCanvasSaveWait.Outcome) {
        let waited = await wait.wait(for: journals.liveJournal(for: anna))
        let project = try await Opened.open(server, journals)
        if waited == .stopped {
            wait.afterStop { [weak canvas = project.canvas] taken in
                canvas?.adoptLanded(upserts: taken.upserts, removals: taken.removals)
            }
        }
        done?.isSet = true
        return (project, waited)
    }

    @MainActor final class Flag { var isSet = false }

    /// The window closes: its last save goes in a task of its own (the teardown's), and is on its
    /// way, held at the gate, before the project is opened again.
    static func close(_ project: Opened) async throws -> Task<CanvasSaver.Outcome, Never> {
        let journal = project.journal
        let closing = Task { await project.saver.save() }
        try #require(await TestWait.until { !journal.savesOnTheirWay.isEmpty }, "the closed window's save is on its way")
        return closing
    }

    /// The first window: n1 moved to x 40 and n2 added, its saves held at `gate`.
    static func firstWindow(_ server: JournalServer, _ journals: CanvasJournals, gate: SendGate) async throws -> Opened {
        server.put(note("n1"))
        let first = try await Opened.open(server, journals, onItsWay: gate)
        first.canvas.move(["n1"], by: CGSize(width: 40, height: 0))
        first.canvas.add(note("n2"))
        return first
    }

    // MARK: The wait

    /// 1. The old session's save is held at a gate; 2. the reopen waits (no GET), and past 0.3 s
    /// says so; 3. the save is released; 4. the GET comes after it, and the canvas has the change.
    @Test func aReopenWaitsForTheClosedWindowsSaveAndReadsTheCanvasAfterIt() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        let journals = CanvasJournalTests.journals(root)
        let onItsWay = SendGate()
        defer { onItsWay.open() }
        let first = try await Self.firstWindow(server, journals, gate: onItsWay)
        let closing = try await Self.close(first)
        let before = server.order

        let wait = PreviousCanvasSaveWait()
        let done = Flag()
        let reopening = Task { try await Self.reopen(server, journals, wait: wait, done: done) }
        _ = await TestWait.until { wait.isWaiting || done.isSet }
        #expect(wait.isWaiting, "the reopen waits for the closed window's save")
        #expect(server.order == before, "no GET while that save is on its way: \(server.order)")
        #expect(await TestWait.until { wait.isShown || done.isSet } && wait.isShown, "past 0.3 s the window says so, with Stopp")

        onItsWay.open()
        let (again, waited) = try await reopening.value
        #expect(!(await closing.value).isFailure, "taken")
        #expect(waited == .landed)
        #expect(Array(server.order.dropFirst(before.count)) == ["PATCH 200", "GET"], "the GET after the save: \(server.order)")
        #expect(again.canvas.nodesByID["n1"]?.x == 40 && again.canvas.nodesByID["n2"] != nil, "the canvas has the change")
        #expect(again.journal === first.journal, "one journal per project in the process")
        #expect(again.journal.isEmpty && CanvasJournalTests.onDisk(root) == nil)
        #expect(!wait.isWaiting && !wait.isShown)
    }

    /// The closed window's save is refused: the reopen still waits for it, its entries stay in
    /// the journal, and the new window's replay sends them.
    @Test func aRefusedSaveOfTheClosedWindowIsReplayedInTheNewWindow() async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        let journals = CanvasJournalTests.journals(root)
        let onItsWay = SendGate()
        defer { onItsWay.open() }
        let first = try await Self.firstWindow(server, journals, gate: onItsWay)
        server.patchStatus = 503
        let closing = try await Self.close(first)

        let wait = PreviousCanvasSaveWait()
        let reopening = Task { try await Self.reopen(server, journals, wait: wait) }
        try #require(await TestWait.until { wait.isWaiting }, "the reopen waits")
        onItsWay.open()
        let (again, waited) = try await reopening.value
        #expect((await closing.value).isFailure, "refused")
        #expect(waited == .landed, "a refusal ends the wait too")
        #expect(Array(server.order.suffix(2)) == ["PATCH 503", "GET"], "\(server.order)")
        #expect(server.patches.isEmpty && again.canvas.nodesByID["n1"]?.x == 0, "the server did not take it")
        #expect(again.journal.pending.map(\.nodeId) == ["n1", "n2"], "its entries stay in the journal")
        #expect(CanvasJournalTests.onDisk(root)?.entries.map(\.nodeId) == ["n1", "n2"], "and on this Mac")

        server.patchStatus = 200
        await again.replay.run()
        #expect(again.replay.status == .done && again.replay.sentSaves == 1, "the new window replays them")
        #expect(server.patches.count == 1 && server.patches.first?.upserts == ["n1", "n2"])
        #expect(again.canvas.nodesByID["n1"]?.x == 40 && again.canvas.nodesByID["n2"] != nil)
        #expect(server.node("n1")?.x == 40 && server.node("n2") != nil)
        #expect(again.journal.isEmpty && CanvasJournalTests.onDisk(root) == nil)
    }

    // MARK: Stopp

    /// What comes first after Stopp: the new window's replay, or the closed window's save.
    enum AfterStop: String, CaseIterable, Sendable { case replayFirst, closedSaveFirst }

    /// Stopp opens the project at once (the GET before the held save), and nothing is thrown
    /// away: the entries are in the journal and on disk, the replay sends them as usual, and what
    /// the closed window's save brings later is shown in the new window. Both orders.
    @Test(arguments: AfterStop.allCases)
    func stoppOpensTheProjectAndTheJournalIsReplayedWithNothingThrownAway(_ after: AfterStop) async throws {
        let root = TestTemp.folder("journal")
        let server = JournalServer()
        let journals = CanvasJournalTests.journals(root)
        let onItsWay = SendGate()
        defer { onItsWay.open() }
        let first = try await Self.firstWindow(server, journals, gate: onItsWay)
        let closing = try await Self.close(first)

        let wait = PreviousCanvasSaveWait()
        let reopening = Task { try await Self.reopen(server, journals, wait: wait) }
        try #require(await TestWait.until { wait.isShown }, "the line and Stopp")
        wait.stop()
        let (again, waited) = try await reopening.value
        #expect(waited == .stopped)
        #expect(again.canvas.nodesByID["n1"]?.x == 0, "opened at once: its GET came before the held save")
        #expect(again.journal.pending.map(\.nodeId) == ["n1", "n2"], "nothing thrown away: in the journal")
        #expect(CanvasJournalTests.onDisk(root)?.entries.map(\.nodeId) == ["n1", "n2"], "and on this Mac")
        #expect(!again.journal.savesOnTheirWay.isEmpty, "the closed window's save goes on (the Stop rule)")

        switch after {
        case .replayFirst:
            await again.replay.run()
            #expect(again.replay.status == .done && again.replay.sentSaves == 1, "replayed as usual")
            #expect(again.canvas.nodesByID["n1"]?.x == 40)
            onItsWay.open()
            #expect(!(await closing.value).isFailure, "the closed window's save is taken too: the same content")
        case .closedSaveFirst:
            onItsWay.open()
            #expect(!(await closing.value).isFailure)
            #expect(again.canvas.nodesByID["n1"]?.x == 40 && again.canvas.nodesByID["n2"] != nil,
                    "what the closed window's save brought is shown in the new window")
            await again.replay.run()
            #expect(again.replay.status == .idle, "the server took it all: nothing left to send")
        }
        #expect(server.node("n1")?.x == 40 && server.node("n2") != nil, "the server has every change")
        #expect(again.canvas.nodesByID["n1"]?.x == 40 && again.canvas.nodesByID["n2"] != nil)
        #expect(again.journal.isEmpty && again.journal.savesOnTheirWay.isEmpty && CanvasJournalTests.onDisk(root) == nil)
    }

    /// A save that lands between Stopp and the new window (its GET) is kept for it, and a node the
    /// new window has changed since keeps its own, newer change.
    @Test func whatLandsAfterStoppIsHandedOnAndANewerChangeHereWins() async throws {
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let journal = journals.journal(for: Self.anna, projectName: "Filmen")
        let save = journal.saveSetsOff()
        let wait = PreviousCanvasSaveWait()
        let waiting = Task { await wait.wait(for: journals.liveJournal(for: Self.anna)) }
        try #require(await TestWait.until { wait.isWaiting })
        wait.stop()
        #expect(await waiting.value == .stopped)
        journal.saveLanded(save, taken: .init(upserts: [Self.note("n1", x: 40), Self.note("n2", x: 5)], removals: []))

        let canvas = CanvasModel(nodes: [Self.note("n1"), Self.note("n2")])
        canvas.move(["n2"], by: CGSize(width: 100, height: 0))             // changed here since
        var handed: [CanvasSaveLanding.Taken] = []
        wait.afterStop { taken in
            handed.append(taken)
            canvas.adoptLanded(upserts: taken.upserts, removals: taken.removals)
        }
        #expect(handed.count == 1, "kept until the new window asked for it")
        #expect(canvas.nodesByID["n1"]?.x == 40, "shown")
        #expect(canvas.nodesByID["n2"]?.x == 100, "the change made here is newer and stays")
        #expect(journal.savesOnTheirWay.isEmpty)
    }

    /// Nothing on its way: no wait, nothing shown, and the agent is told nothing.
    @Test func nothingOnItsWayOpensAtOnce() async {
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let wait = PreviousCanvasSaveWait()
        #expect(await wait.wait(for: journals.liveJournal(for: Self.anna)) == .nothingOnItsWay, "never opened in this run")
        _ = journals.journal(for: Self.anna, projectName: "Filmen")
        #expect(await wait.wait(for: journals.liveJournal(for: Self.anna)) == .nothingOnItsWay, "open, nothing on its way")
        #expect(!wait.isWaiting && !wait.isShown && wait.agentStatus(projectId: "p1") == nil)
    }

    // MARK: An agent's projects.open

    /// `projects.open` waits through the window's wait for the closed window's save (not counted
    /// in its 20 s), `status.get` says why meanwhile, and past 60 s of it the agent is told
    /// (409 `previous_save`). The app's open goes through it.
    @Test func anAgentsOpenWaitsForTheClosedWindowsSaveAndItsStatusSaysWhy() async throws {
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let journal = journals.journal(for: Self.anna, projectName: "Filmen")
        let save = journal.saveSetsOff()
        let wait = PreviousCanvasSaveWait()
        #expect(wait.agentStatus(projectId: "p1") == nil, "nothing to say before it waits")
        let waiting = Task { await wait.wait(for: journals.liveJournal(for: Self.anna)) }
        try #require(await TestWait.until { wait.isWaiting })
        let status = try #require(wait.agentStatus(projectId: "p1"), "status.get's opening")
        #expect(status["projectId"]?.stringValue == "p1" && status["waitingFor"]?.stringValue == "previous_save")
        #expect(status["since"]?.stringValue.flatMap { ISO8601DateFormatter().date(from: $0) } != nil)

        // The time the window waits for the save is not counted in the usual 20 s.
        let start = Date(timeIntervalSince1970: 1_000_000)
        var limits = AgentProjectOpening(start: start)
        try limits.check(now: start + 5, waitingForPreviousSave: false)
        try limits.check(now: start + 45, waitingForPreviousSave: true)
        #expect(limits.waitedForPreviousSave)
        journal.saveLanded(save)
        #expect(await waiting.value == .landed)
        #expect(wait.agentStatus(projectId: "p1") == nil, "said no more once the save came back")
        try limits.check(now: start + 55, waitingForPreviousSave: false)
        #expect(throws: AgentAPIError(.internal, "The project did not finish opening in 20 seconds.")) {
            try limits.check(now: start + 61, waitingForPreviousSave: false)
        }
        // A save the server does not answer for 60 s: the agent is told why.
        var long = AgentProjectOpening(start: start)
        try long.check(now: start + 59, waitingForPreviousSave: true)
        #expect(throws: AgentAPIError.previousSave) { try long.check(now: start + 60, waitingForPreviousSave: true) }
        #expect(AgentAPIError.previousSave.reason == "previous_save" && AgentAPIError.previousSave.status == 409)

        // The app: projects.open checks it on every look, status.get has `opening`, and the guide says so.
        let agent = try await AppSource.load("App/Sources/Agent/AgentController.swift")
        let open = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {",
                                           to: "private func setMode(_ raw: String)")
        #expect(open.contains("var limits = AgentProjectOpening(start: .now)"))
        #expect(open.contains("try limits.check(now: .now, waitingForPreviousSave: waitsForPreviousSave(id))"))
        #expect(!open.contains("Date.now.addingTimeInterval(20)"), "the old deadline counted the wait")
        #expect(agent.contains("\"opening\": signedIn ? opening.flatMap { $0.wait.agentStatus(projectId: $0.projectId) } ?? .null : .null,"))
        let screen = try await AppSource.load("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("AgentController.shared.projectOpening(project.id, waits: previousSave)"))
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("reason `previous_save`") && guide.contains("`opening`"))
        #expect(guide.contains("**`projects.open` waits for a closed window's last canvas save.**"), "AgentGuide › Changes")
    }

    // MARK: The app's own code

    /// The project screen waits before its GET, hands Stopp's late landings to the canvas, and
    /// shows the line with Stopp; the window's teardown has its last save on its way before the
    /// task that sends it has begun.
    @Test func theScreenWaitsBeforeItsGetAndTheTeardownsSaveIsOnItsWayAtOnce() async throws {
        let screen = try await AppSource.load("App/Sources/Projects/ProjectScreen.swift")
        let open = try HitTargetTests.part(of: screen, from: "private func open() async {", to: "await session.run()")
        let wait = try #require(open.range(of: "let waited = await previousSave.wait(for: CanvasJournals.shared.liveJournal(for: owner))"))
        let get = try #require(open.range(of: "api.canvasNodesOrCached("))
        #expect(wait.upperBound <= get.lowerBound, "the wait before the GET")
        #expect(open.contains("if waited == .stopped {\n            previousSave.afterStop {"))
        #expect(open.contains("canvas?.adoptLanded(upserts: taken.upserts, removals: taken.removals)"))
        #expect(screen.contains("} else if previousSave.isShown {"))
        #expect(screen.contains("Button(PreviousCanvasSaveWait.stopTitle) { previousSave.stop() }"))
        #expect(!screen.contains("previousSave.stop() }\n                        .keyboardShortcut"), "Stopp is no default button")

        let session = try await AppSource.load("App/Sources/Projects/ProjectSession.swift")
        let run = try HitTargetTests.part(of: session, from: "func run() async {", to: "// MARK: Offline cache and reconnects")
        let mark = try #require(run.range(of: "let lastSave = journal?.saveSetsOff()"))
        let task = try #require(run.range(of: "Task { @MainActor in\n            await saveCanvas()"))
        let landed = try #require(run.range(of: "if let lastSave { journal?.saveLanded(lastSave) }"))
        #expect(mark.upperBound <= task.lowerBound && task.upperBound <= landed.lowerBound, "on its way before the task, back after its save")
        #expect(PreviousCanvasSaveWait.message == "Väntar på att förra sparningen blir klar…" && PreviousCanvasSaveWait.stopTitle == "Stopp")
    }
}
