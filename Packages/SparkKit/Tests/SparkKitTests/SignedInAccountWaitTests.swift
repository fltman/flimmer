import Foundation
import Observation
import Testing
@testable import SparkKit

/// Block export B2: a project is never open without its canvas journal. The switch from a server
/// to Work on This Mac clears the user while the phase stays signed in until the helper has signed
/// the user in again; a project opened then got no journal (no user id). Now its window waits for
/// the account (`SignedInAccountWait`), and an agent's `projects.open` is told at once. The window
/// of time is held open by the test itself (the account comes when the test gives it), never by a
/// delay.
@MainActor
@Suite(.swedish, .temporaryFolders) struct SignedInAccountWaitTests {
    /// The app's signed-in account as the project screen reads it (`AppSession.user`): observable.
    @MainActor @Observable final class Account {
        var userId: String?
        init(_ userId: String?) { self.userId = userId }
    }

    /// The project screen's opening, in small: the account first (`ProjectScreen.open`), then the
    /// journal as `ProjectSession` makes it, for that id. Nil: no journal.
    static func open(_ wait: SignedInAccountWait, _ account: Account, journals: CanvasJournals) async -> CanvasJournal? {
        let userId = await wait.userId({ account.userId })
        return userId.flatMap { $0.isEmpty ? nil : $0 }.map {
            journals.journal(for: DraftOwner(userId: $0, workspaceId: "ws-1", projectId: "p1"), projectName: "Roswell")
        }
    }

    /// Opened inside the switch's window of time: the window waits (and says so past its delay),
    /// nothing is opened, and when the account comes the project opens with that account's journal.
    @Test func aProjectOpenedWhileTheAccountIsComingWaitsThenHasItsJournal() async throws {
        let account = Account(nil)   // the switch has cleared the user; the helper has not answered yet
        let wait = SignedInAccountWait(showAfter: .milliseconds(1))
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let opening = Task { await Self.open(wait, account, journals: journals) }
        try #require(await TestWait.until { wait.isShown }, "it waits, and says so")
        #expect(wait.isWaiting && journals.liveJournal(for: DraftOwner(userId: "user-local", workspaceId: "ws-1", projectId: "p1")) == nil,
                "nothing is opened while there is no account")
        // The gate: the helper has signed the user in.
        account.userId = "user-local"
        let journal = try #require(await opening.value, "a project is never open without its journal")
        #expect(journal.owner == DraftOwner(userId: "user-local", workspaceId: "ws-1", projectId: "p1"))
        #expect(!wait.isWaiting && !wait.isShown)
    }

    /// An account that is there opens at once, with nothing shown; an empty id is no account.
    @Test func anAccountThatIsThereOpensAtOnce() async {
        let wait = SignedInAccountWait()
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let journal = await Self.open(wait, Account("user-anna"), journals: journals)
        #expect(journal?.owner.userId == "user-anna" && !wait.isWaiting && !wait.isShown)
        #expect(SignedInAccountWait.usable("") == nil && SignedInAccountWait.usable(nil) == nil && SignedInAccountWait.usable("u") == "u")
    }

    /// The window goes away while it waits (the phase left signed-in, another project was chosen):
    /// nothing is opened, and the wait ends.
    @Test func aWindowThatGoesAwayWhileItWaitsOpensNothing() async throws {
        let account = Account(nil)
        let wait = SignedInAccountWait()
        let journals = CanvasJournalTests.journals(TestTemp.folder("journal"))
        let opening = Task { await Self.open(wait, account, journals: journals) }
        try #require(await TestWait.until { wait.isWaiting })
        opening.cancel()
        #expect(await opening.value == nil)
        #expect(!wait.isWaiting && !wait.isShown)
    }

    /// An agent's projects.open in that window of time: told at once, nothing selected.
    @Test func theAgentIsToldAtOnce() throws {
        let refusal = try #require(AgentProjectOpening.refusal(userId: nil))
        #expect(refusal.code == .notAvailable && refusal.reason == "switching_mode")
        #expect(AgentProjectOpening.refusal(userId: "") != nil && AgentProjectOpening.refusal(userId: "user-local") == nil)
        let guide = AgentGuide.markdown(baseURL: "http://127.0.0.1:9002")
        #expect(guide.contains("**`projects.open` is refused while Flimmer switches to Work on This Mac.**") && guide.contains("reason\n  `switching_mode`"),
                "AgentGuide › Changes")
    }

    @Test func theLineHasBothLanguages() {
        #expect(SignedInAccountWait.message == "Byter till den här Macen…")
        #expect(Localization.$override.withValue(.english) { SignedInAccountWait.message } == "Switching to this Mac…")
    }

    /// The app's side, by the source: the project screen waits for the account before it reads
    /// anything, keys the journal and the session by that id, opens again when the account changed
    /// while it read, and shows the line; the agent is refused before anything is selected.
    @Test @concurrent nonisolated func theScreenWaitsForTheAccountBeforeAnythingAndTheAgentIsTold() async throws {
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        let open = try HitTargetTests.part(of: screen, from: "private func open() async {", to: "await session.run()")
        let account = try #require(open.range(of: "guard let userId = await account.userId({ app.user?.id }) else { return }"))
        let api = try #require(open.range(of: "let api = app.api"))
        let previous = try #require(open.range(of: "await previousSave.wait("))
        let get = try #require(open.range(of: "api.canvasNodesOrCached(projectId: project.id, userId: userId)"))
        #expect(account.upperBound < api.lowerBound && api.upperBound < previous.lowerBound && previous.upperBound < get.lowerBound,
                "the account before the API, the previous save and the GET")
        let again = try #require(open.range(of: "guard app.user?.id == userId else { return await open() }"))
        let made = try #require(open.range(of: "let session = ProjectSession("))
        #expect(get.upperBound < again.lowerBound && again.upperBound < made.lowerBound)
        #expect(open.contains("userId: userId, openedOffline: openedOffline, offlineSavedAt: offlineSavedAt)") && open.contains("session.userId = userId"))
        #expect(!open.contains("userId: user?.id") && !open.contains("app.user.flatMap"))
        #expect(screen.contains("} else if account.isShown {") && screen.contains("Text(SignedInAccountWait.message)"))
        #expect(!screen.contains("account.stop"), "no Stopp: opening without the journal is what it prevents")

        let agent = try AppSource.read("App/Sources/Agent/AgentController.swift")
        let agentOpen = try HitTargetTests.part(of: agent, from: "private func openProject(_ id: String) async throws -> JSONValue {", to: "private func setMode(_ raw: String)")
        let told = try #require(agentOpen.range(of: "if let refusal = AgentProjectOpening.refusal(userId: app?.user?.id) { throw refusal }"))
        let select = try #require(agentOpen.range(of: "nav.selection = id"))
        #expect(told.upperBound < select.lowerBound, "refused before anything is selected")
        #expect(agentOpen.components(separatedBy: "AgentProjectOpening.refusal(userId: app?.user?.id)").count == 3, "and while it waits")
    }
}
