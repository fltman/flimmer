import Foundation
import Testing
@testable import SparkKit

/// Who gets "Lägg till API-nyckel…" and who is told to ask the owner (Local/WorkspaceAccess.swift).
///
/// The live pass: the workspace's OWNER got the member's text and no button. The answers here
/// are the server's own shapes: `GET /api/workspaces` is each workspace row with the caller's
/// `role` (routes/projects.ts), `GET /api/workspaces/:id/settings` has `ownerId` and `members`.
@MainActor
@Suite struct WorkspaceAccessTests {
    static let me = "7d1f3c7e-0b0e-4b53-9d0a-52a1f5f0c001"
    static let other = "7d1f3c7e-0b0e-4b53-9d0a-52a1f5f0c002"

    /// One row of `GET /api/workspaces` as the server sends it.
    static func workspace(role: String?, ownerId: String) throws -> Workspace {
        let roleField = role.map { #","role":"\#($0)""# } ?? ""
        let json = #"{"id":"w","name":"Livepass Tests arbetsyta","slug":"livepass","ownerId":"\#(ownerId)","createdAt":"2026-11-16T11:20:00.000Z","updatedAt":"2026-11-16T11:20:00.000Z"\#(roleField)}"#
        return try APIClient.decoder.decode(Workspace.self, from: Data(json.utf8))
    }

    static func settings(ownerId: String, myRole: String?) throws -> WorkspaceSettings {
        let member = myRole.map { #"{"id":"m1","userId":"\#(me)","role":"\#($0)","userName":"Livepass","userEmail":"a@b.test","userAvatar":null}"# } ?? ""
        let json = #"{"name":"W","slug":"w","ownerId":"\#(ownerId)","apiKeys":{"fal":null},"creditBalance":0,"members":[\#(member)]}"#
        return try APIClient.decoder.decode(WorkspaceSettings.self, from: Data(json.utf8))
    }

    /// What the user is shown for a paid action whose key is missing, given the access answer.
    func shown(_ canManage: Bool?) -> MissingProviderKey? {
        let gate = ProviderKeyGate(stored: nil)
        gate.recordServerReport(workspaceId: "w", providers: [], canManageKeys: canManage)
        let action = PaidAction.upscale(scale: 2, workspaceId: "w")
        return gate.missing(for: action.needs, workspaceId: "w")
    }

    /// The pass's account: `role: owner`, and `ownerId` is the user.
    @Test(.swedish) func theOwnerGetsTheOwnersTextAndTheButton() throws {
        let owner = try Self.workspace(role: "owner", ownerId: Self.me)
        // With the user id, and before the app knows it (the fault: that fell to "no").
        for userId in [Self.me, nil] {
            let access = WorkspaceAccess.canManage(workspace: owner, userId: userId)
            #expect(access == true)
            let missing = try #require(shown(access))
            #expect(missing.place == .workspace(canManage: true))
            #expect(missing.actionTitle == MissingProviderKey.workspaceButtonTitle)
            #expect(missing.detail.contains("Lägg till den under"))
            #expect(!missing.detail.contains(MissingProviderKey.askOwner))
        }
    }

    @Test func anAdministratorToo() throws {
        let admin = try Self.workspace(role: "admin", ownerId: Self.other)
        let access = WorkspaceAccess.canManage(workspace: admin, userId: Self.me)
        #expect(access == true)
        #expect(shown(access)?.actionTitle == MissingProviderKey.workspaceButtonTitle)
    }

    @Test func anEditorOrViewerGetsTheMembersText() throws {
        for role in ["editor", "viewer"] {
            let member = try Self.workspace(role: role, ownerId: Self.other)
            let access = WorkspaceAccess.canManage(workspace: member, userId: Self.me)
            #expect(access == false)
            let missing = try #require(shown(access))
            #expect(missing.actionTitle == nil)
            #expect(missing.detail.contains(MissingProviderKey.askOwner))
        }
    }

    /// A workspace answer without a role (an older server): the owner id, then the settings.
    @Test func withoutARoleTheOwnerIdAndTheSettingsDecide() throws {
        let mine = try Self.workspace(role: nil, ownerId: Self.me)
        let theirs = try Self.workspace(role: nil, ownerId: Self.other)
        #expect(WorkspaceAccess.canManage(workspace: mine, userId: Self.me) == true)
        #expect(WorkspaceAccess.canManage(workspace: theirs, userId: Self.me) == nil)
        #expect(WorkspaceAccess.canManage(workspace: theirs, settings: try Self.settings(ownerId: Self.other, myRole: "admin"), userId: Self.me) == true)
        #expect(WorkspaceAccess.canManage(workspace: theirs, settings: try Self.settings(ownerId: Self.other, myRole: "editor"), userId: Self.me) == false)
        #expect(WorkspaceAccess.canManage(workspace: nil, settings: try Self.settings(ownerId: Self.me, myRole: nil), userId: Self.me) == true)
    }

    /// Nothing says: not known, and what is shown is as before (the member's text, no button).
    @Test func unknownIsNotAnAnswerAndShowsAsBefore() throws {
        #expect(WorkspaceAccess.canManage(workspace: nil, userId: Self.me) == nil)
        #expect(WorkspaceAccess.canManage(workspace: nil, settings: try Self.settings(ownerId: Self.other, myRole: "owner"), userId: nil) == nil)
        #expect(WorkspaceAccess.canManage(workspace: nil, settings: try Self.settings(ownerId: Self.other, myRole: nil), userId: Self.me) == nil)
        let missing = try #require(shown(nil))
        #expect(missing.place == .workspace(canManage: false))
        #expect(missing.actionTitle == nil)
    }

    /// A later report that does not say who may add a key (the paid question's refresh), or a
    /// report forgotten in between, does not turn the owner into a member.
    @Test func whatIsKnownAboutTheOwnerSurvivesReportsThatDoNotSay() {
        let gate = ProviderKeyGate(stored: nil)
        let action = PaidAction.upscale(scale: 2, workspaceId: "w")
        func place() -> MissingProviderKey.Place? { gate.missing(for: action.needs, workspaceId: "w")?.place }
        #expect(!gate.knowsKeyManager(workspaceId: "w"))
        gate.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        gate.recordServerReport(workspaceId: "w", providers: [])
        #expect(place() == .workspace(canManage: true))
        gate.recordServerReport(workspaceId: "w", providers: nil)
        gate.recordServerReport(workspaceId: "w", providers: [])
        #expect(place() == .workspace(canManage: true))
        #expect(gate.knowsKeyManager(workspaceId: "w"))
        // Told before the first report (the order the requests happened to come back in).
        gate.recordServerReport(workspaceId: "v", providers: nil, canManageKeys: true)
        gate.recordServerReport(workspaceId: "v", providers: [])
        #expect(gate.missing(for: action.needs, workspaceId: "v")?.place == .workspace(canManage: true))
    }

    /// The AI-skribent panel says a missing key BEFORE the user sends, with the gate and the
    /// text of the question at "Skicka" (it said nothing until then).
    @Test(.swedish) func theScriptChatSaysAMissingKeyBeforeAnythingIsSent() async throws {
        let action = PaidAction.scriptChatMessage(characters: 1, historyCharacters: 0, workspaceId: "w")
        let gate = ProviderKeyGate(stored: nil)
        // Nothing known: nothing said (an older server, or before the first report).
        #expect(gate.missing(forAction: action) == nil)
        gate.recordServerReport(workspaceId: "w", providers: [], canManageKeys: true)
        let missing = try #require(gate.missing(forAction: action))
        #expect(missing == gate.missing(for: action.needs, workspaceId: "w"))
        #expect(missing.place == .workspace(canManage: true), "text runs on the workspace's key, else the server's")
        #expect(MissingProviderKey.message(missing.providers, subject: "AI-skribenten") == "AI-skribenten behöver en nyckel från OpenRouter eller OpenAI.")
        // A key for either provider: nothing to say.
        gate.recordServerReport(workspaceId: "w", providers: [.openrouter])
        #expect(gate.missing(forAction: action) == nil)
        // On this Mac: the keys in the keychain decide.
        #expect(ProviderKeyGate(stored: []).missing(forAction: action)?.place == .thisMac)
        if let panel = try? await AppSource.load("App/Sources/ScreenplayTools/ScriptChatPanel.swift") {
            #expect(panel.contains("ProviderKeyGate.shared.missing(forAction: .scriptChatMessage(") && panel.contains("scriptChat.keyNotice"))
        }
    }

    // MARK: - What a reader is given (block B: videoproducer `lib/member-email.ts`, `routes/custom-models.ts`)

    /// The server leaves other members' addresses out for everyone but an administrator, and a
    /// custom model's address out for a reader: the answers still decode, and a row has a name.
    @Test(.swedish) func answersWithoutAddressesDecodeAndStillHaveAName() throws {
        let members = try APIClient.decoder.decode([WorkspaceSettings.Member].self, from: Data(#"[{"id":"m1","userId":"u1","role":"owner","userName":"Namn Ett"},{"id":"m2","userId":"u2","role":"viewer","userName":null,"userEmail":"me@b.test"},{"id":"m3","userId":"u3","role":"editor","userName":null}]"#.utf8))
        #expect(members.map(\.userEmail) == [nil, "me@b.test", nil])
        #expect(members.map(\.displayName) == ["Namn Ett", "me@b.test", L("billing.unknownUser")])
        #expect(People.filter(members, query: "namn").map(\.id) == ["m1"])

        let project = try APIClient.decoder.decode([ProjectMember].self, from: Data(#"[{"id":"p1","role":"owner","user":{"id":"u1","name":"Namn Ett","avatarUrl":null}},{"id":"p2","role":"viewer","user":{"id":"u2","email":"me@b.test","name":""}}]"#.utf8))
        #expect(project.map(\.user.email) == [nil, "me@b.test"])
        #expect(project.map(\.user.displayName) == ["Namn Ett", "me@b.test"])

        let models = try APIClient.decoder.decode([CustomModel].self, from: Data(#"[{"id":"c1","workspaceId":"w","name":"Egen","modelId":"made-up","apiKeyMasked":"****","type":"image","createdAt":"2026-11-17T08:00:00.000Z"}]"#.utf8))
        #expect(models[0].baseUrl == nil)
        #expect(models[0].apiKeyMasked == "****")

        let usage = try APIClient.decoder.decode([UserUsage].self, from: Data(#"[{"userId":"u1","name":"Namn Ett","avatarUrl":null,"count":2,"totalCost":1,"unpricedGenerations":0}]"#.utf8))
        #expect(usage[0].email == nil)
    }

    /// The numbers per person are not asked for, and not shown, for a reader.
    @Test func aReaderIsNotShownTheNumbersPerPerson() {
        #expect(!WorkspaceAccess.seesPerPersonNumbers(role: .viewer))
        for role in [WorkspaceRole.owner, .admin, .editor, nil] { #expect(WorkspaceAccess.seesPerPersonNumbers(role: role)) }
    }
}
