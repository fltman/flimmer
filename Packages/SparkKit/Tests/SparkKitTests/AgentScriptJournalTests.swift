import Foundation
import Testing
@testable import SparkKit

/// The agent's view of screenplay text that waits on this Mac:
/// `status.get`'s `scriptJournal`, `scripts.get`'s `pending`, and `closed.unsaved`'s
/// `screenplayKeptOnThisMac`. Read only: nothing here can choose for the user.
@MainActor
@Suite struct AgentScriptJournalTests {
    let owner = DraftOwner(userId: "anna", workspaceId: "ws", projectId: "p1")
    let start = [sb(.action, "Anna väntar.")]

    @Test func statusSaysWhatWaitsAndScriptsGetSaysItForOneScript() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        #expect(ScriptJournalAgent.status(owner: nil, open: nil, journals: journals) == .null, "null without a project")
        #expect(ScriptJournalAgent.status(owner: owner, open: nil, journals: journals)
                == .object(["waiting": .array([]), "otherProjects": .number(0)]))
        let key = ScriptJournalKey(owner, scriptId: "s1")
        let journal = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        let wire = ScriptJournalSessionTests.Wire()
        let session = ScreenplaySession(transport: wire, journal: journal)
        session.flushDelay = .seconds(3600)
        session.handle(Data(#"{"type":"snapshot","blocks":[{"type":"action","attrs":{},"text":"Anna väntar."}],"ack":0,"role":"editor","fp":"f"}"#.utf8))
        session.edit(start + [sb(.action, "Ny rad.")])
        await session.flushNow()
        guard case .object(let status) = ScriptJournalAgent.status(owner: owner, open: session, journals: journals),
              case .array(let waiting) = status["waiting"] ?? .null, case .object(let first) = waiting.first ?? .null else {
            Issue.record("no waiting entry"); return
        }
        #expect(first["scriptId"] == .string("s1") && first["name"] == .string("Filmen"))
        #expect(first["state"] == .string("sending") && first["blocks"] == .number(1))
        #expect(first["since"]?.stringValue != nil)
        guard case .object(let pending) = ScriptJournalAgent.pending(scriptId: "s1", owner: owner, open: session, journals: journals) else {
            Issue.record("no pending"); return
        }
        #expect(pending["state"] == .string("sending") && pending["scriptId"] == nil)
        #expect(ScriptJournalAgent.pending(scriptId: "s2", owner: owner, open: session, journals: journals) == .null)
        // Offline, then stored: nothing waits.
        session.reconnected()
        #expect(ScriptJournalAgent.state(of: journal, session: session) == "offline")
        #expect(ScriptJournalAgent.state(of: journal, session: session, signedIn: false) == "signedOut")
        session.handle(Data(#"{"type":"snapshot","blocks":[{"type":"action","attrs":{},"text":"Anna väntar."},{"type":"action","attrs":{},"text":"Ny rad."}],"ack":0,"role":"editor","fp":"g"}"#.utf8))
        await journal.waitForDisk()
        #expect(ScriptJournalAgent.pending(scriptId: "s1", owner: owner, open: session, journals: journals) == .null,
                "the server had it (its ack was lost): nothing waits")
    }

    @Test func aCollisionIsWaitingForChoiceAndAJournalLeftOnDiskIsListed() async throws {
        let folder = try JournalFolder(); defer { folder.remove() }
        let journals = ScriptJournals(store: folder.store, timer: GateTimer())
        let key = ScriptJournalKey(owner, scriptId: "s1")
        let journal = journals.open(key, scriptName: "Filmen", projectName: "Projektet", serverHost: "test.invalid")
        journal.serverState(start)
        journal.changed(start + [sb(.action, "Min.")])
        _ = await journal.writeBeforeSend(start + [sb(.action, "Min.")])
        journal.hold(ScriptJournalHeld(reason: .conflict, mine: start + [sb(.action, "Min.")], theirs: start))
        #expect(ScriptJournalAgent.state(of: journal, session: nil) == "waitingForChoice")
        await journal.simulateCrash()
        // Left on disk (a crash): still listed, from the file.
        guard case .object(let status) = ScriptJournalAgent.status(owner: owner, open: nil, journals: journals),
              case .array(let waiting) = status["waiting"] ?? .null, case .object(let first) = waiting.first ?? .null else {
            Issue.record("no waiting entry"); return
        }
        #expect(first["state"] == .string("waitingForChoice") && first["name"] == .string("Filmen"))
        // Another project's journal counts in otherProjects.
        let other = DraftOwner(userId: "anna", workspaceId: "ws", projectId: "p2")
        #expect(ScriptJournalAgent.status(owner: other, open: nil, journals: journals) != .null)
        guard case .object(let otherStatus) = ScriptJournalAgent.status(owner: other, open: nil, journals: journals) else { return }
        #expect(otherStatus["otherProjects"] == .number(1))
    }

    @Test func closedSaysTheScreenplayIsKeptOnThisMac() {
        let loss = ProjectAccessLoss(projectId: "p1", projectName: "Filmen", reason: .removed(byName: "Bo"),
                                     unsaved: UnsavedWork(screenplay: "Manus", screenplayKeptOnThisMac: true), keptOnThisMac: false,
                                     rescue: nil, screenplay: UnsentScreenplay(scriptName: "Manus", blocks: start, keptOnThisMac: true))
        guard case .object(let json) = loss.agentJSON, case .object(let unsaved) = json["unsaved"] ?? .null else {
            Issue.record("no unsaved"); return
        }
        #expect(unsaved["screenplay"] == .bool(true) && unsaved["screenplayKeptOnThisMac"] == .bool(true))
    }

    @Test @concurrent nonisolated func theAgentFieldsAreReadOnlyAndInTheGuide() async throws {
        let controller = try AppSource.read("App/Sources/Agent/AgentController.swift")
        #expect(controller.contains("\"scriptJournal\": signedIn ? project?.session.map { ScriptJournalAgent.status("))
        #expect(controller.contains("result[\"pending\"] = ScriptJournalAgent.pending(scriptId: id"))
        let agent = try AppSource.read("Packages/SparkKit/Sources/SparkKit/Screenplay/ScriptJournalAgent.swift")
        for choice in ["keepTheirs", "discardHeld", "retire(", "discard(", "releaseHold"] {
            #expect(!agent.contains(choice), "the agent never chooses for the user: \(choice)")
        }
        #expect(AgentGuideExportTests.guide.contains("Screenplay text that has not reached the server is kept on this Mac"))
    }
}
