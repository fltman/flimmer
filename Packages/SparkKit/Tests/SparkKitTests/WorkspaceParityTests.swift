import Foundation
import Testing
@testable import SparkKit

// Everything here runs against `AudioStubProtocol`: no request leaves the process.

@MainActor
@Suite struct SceneAndStoryDeletionTests {
    nonisolated private static let project = #"{"data":{"id":"p1","workspaceId":"w","name":"P","myRole":"owner","stories":[{"id":"st1","projectId":"p1","name":"Akt 1","sortOrder":0,"scenes":[{"id":"sc1","storyId":"st1","name":"Ett","sortOrder":0},{"id":"sc2","storyId":"st1","name":"Två","sortOrder":1}]},{"id":"st2","projectId":"p1","name":"Tom","sortOrder":1,"scenes":[]}]}}"#

    private func store(_ host: String, deleteStatus: Int = 200) -> ProjectStore {
        AudioStubProtocol.setHandler({ r in
            switch (r.httpMethod ?? "", r.url!.path) {
            case ("GET", "/api/projects/p1"): return .json(200, Self.project)
            case ("GET", let p) where p.hasPrefix("/api/scenes/"): return .json(200, #"{"data":{"id":"x","shots":[]}}"#)
            case ("DELETE", _):
                return deleteStatus == 200 ? .json(200, #"{"data":{"success":true}}"#)
                                           : .json(deleteStatus, #"{"error":"Cannot delete story with 2 scene(s). Delete or move scenes first."}"#)
            default: return .json(404, "{}")
            }
        }, host: host)
        return ProjectStore(api: AudioStubProtocol.api(host), projectId: "p1")
    }

    @Test func deletingTheSelectedSceneSelectsAnother() async {
        let store = store("del-scene")
        await store.load()
        #expect(store.selectedSceneId == "sc1")
        #expect(await store.deleteScene("sc1"))
        #expect(AudioStubProtocol.log("del-scene").contains("DELETE /api/scenes/sc1"))
        #expect(store.selectedSceneId != "sc1" && store.selectedSceneId != nil)
        #expect(store.lastError == nil)
    }

    @Test func refusedSceneDeleteKeepsTheScene() async {
        let store = store("del-scene-fail", deleteStatus: 500)
        await store.load()
        #expect(await store.deleteScene("sc1") == false)
        #expect(store.scenes.map(\.id) == ["sc1", "sc2"])
        #expect(store.lastError != nil)
    }

    @Test(.swedish) func onlyEmptyStoriesCanBeDeleted() async {
        let store = store("del-story")
        await store.load()
        #expect(store.canDeleteStory("st2") && !store.canDeleteStory("st1"))
        #expect(await store.deleteStory("st1") == false)
        // Refused locally: no request was made for the story with scenes.
        #expect(!AudioStubProtocol.log("del-story").contains("DELETE /api/stories/st1"))
        #expect(store.lastError?.contains("scener") == true)
        #expect(await store.deleteStory("st2"))
        #expect(AudioStubProtocol.log("del-story").contains("DELETE /api/stories/st2"))
    }
}

@MainActor
@Suite struct EntityStateTests {
    /// A tiny library server: one character with one reference and one state.
    final class Server: @unchecked Sendable {
        let lock = NSLock()
        var refs = ["a1", "a2"]
        var states: [[String: Any]] = [["id": "s1", "label": "Regnjacka", "description": "Blöt", "referenceAssetIds": ["a3"], "sortOrder": 0]]
        var bodies: [String: [String: Any]] = [:]

        func handle(_ r: URLRequest) -> AudioStubProtocol.Reply {
            lock.lock(); defer { lock.unlock() }
            func json(_ o: Any) -> AudioStubProtocol.Reply {
                .json(200, String(decoding: try! JSONSerialization.data(withJSONObject: ["data": o]), as: UTF8.self))
            }
            let path = r.url!.path, method = r.httpMethod ?? ""
            let body = AudioStubProtocol.body(r)
            bodies["\(method) \(path)"] = body
            switch (method, path) {
            case ("GET", "/api/projects/p/characters"):
                return json([["id": "c1", "name": "Anna", "referenceAssetIds": refs, "states": states]])
            case ("GET", "/api/projects/p/locations"), ("GET", "/api/projects/p/props"): return json([Any]())
            case ("GET", let p) where p.hasPrefix("/api/assets/") && p != "/api/assets/lookup":
                let id = String(p.dropFirst("/api/assets/".count))
                return json(["id": id, "type": "image", "url": "/uploads/\(id).png"])
            case ("GET", "/api/assets/lookup"): return json(["id": "a9", "type": "image", "url": "/uploads/a9.png"])
            case ("PATCH", "/api/characters/c1"):
                refs = body["referenceAssetIds"] as? [String] ?? refs
                // Like the real server: the bare row, without `states`.
                return json(["id": "c1", "name": "Anna", "referenceAssetIds": refs])
            case ("POST", "/api/characters/c1/states"):
                let state: [String: Any] = ["id": "s2", "label": body["label"]!, "referenceAssetIds": body["referenceAssetIds"] ?? [], "sortOrder": states.count]
                states.append(state)
                return json(state)
            case ("PATCH", "/api/entity-states/s1"):
                var s = states[0]
                for (k, v) in body { s[k] = v }
                states[0] = s
                return json(s)
            case ("DELETE", "/api/entity-states/s1"):
                return .json(200, #"{"message":"Deleted"}"#)
            default: return .json(404, #"{"error":"nope"}"#)
            }
        }
    }

    private func make(_ host: String) async -> (LibraryStore, Server) {
        let server = Server()
        AudioStubProtocol.setHandler({ server.handle($0) }, host: host)
        let store = LibraryStore(api: AudioStubProtocol.api(host), projectId: "p")
        await store.load()
        return (store, server)
    }

    @Test func removingAReferenceKeepsTheOthersAndTheStates() async {
        let (store, server) = await make("state-ref")
        await store.removeReference(assetId: "a1", from: "c1")
        #expect(server.bodies["PATCH /api/characters/c1"]?["referenceAssetIds"] as? [String] == ["a2"])
        let anna = store.entities[0]
        #expect(anna.referenceAssetIds == ["a2"])
        #expect(anna.states?.map(\.label) == ["Regnjacka"])   // the PATCH reply has no states; ours are kept
    }

    @Test func addEditAndDeleteAState() async {
        let (store, server) = await make("state-crud")
        let created = await store.addState(to: "c1", label: "Natt", referenceURL: "/uploads/a9.png")
        #expect(created?.id == "s2")
        #expect(server.bodies["POST /api/characters/c1/states"]?["referenceAssetIds"] as? [String] == ["a9"])
        #expect(store.entities[0].sortedStates.map(\.label) == ["Regnjacka", "Natt"])

        await store.updateState("s1", label: "Regnrock")
        #expect(store.entities[0].sortedStates.first?.label == "Regnrock")

        await store.removeStateReference(assetId: "a3", from: "s1")
        #expect(server.bodies["PATCH /api/entity-states/s1"]?["referenceAssetIds"] as? [String] == [])
        await store.addStateReference(url: "/uploads/a9.png", to: "s1")
        #expect(store.entities[0].sortedStates.first?.referenceAssetIds == ["a9"])

        await store.deleteState("s1")
        #expect(store.entities[0].states?.map(\.id) == ["s2"])
        #expect(store.lastError == nil)
    }

    @Test func resolvesReferenceURLsOfEntityAndStates() async {
        let (store, _) = await make("state-urls")
        await store.resolveReferences(of: "c1")
        #expect(store.assetURLs["a2"] == "/uploads/a2.png" && store.assetURLs["a3"] == "/uploads/a3.png")
    }

    @Test func stateDecodesWithoutOptionalFields() throws {
        let s = try JSONDecoder().decode(LibraryEntity.State.self, from: Data(#"{"id":"s","label":"Natt"}"#.utf8))
        #expect(s.referenceAssetIds.isEmpty && s.sortOrder == nil)
    }
}

@Suite(.swedish) struct CopilotActionMappingTests {
    @Test func webOnlyActionsAreHiddenAndPanelsMapToCommands() throws {
        let json = #"[{"type":"open_panel","panel":"voiceover"},{"type":"open_panel","panel":"shortcuts"},{"type":"analyze_storyboard"},{"type":"navigate","path":"/billing"},{"type":"auto_layout","layout":"grid"},{"type":"brand_new"},{"type":"open_panel","panel":"search"}]"#
        let actions = try JSONDecoder().decode([CopilotAction].self, from: Data(json.utf8))
        #expect(actions.map(\.isSupported) == [true, false, true, false, false, false, true])
        #expect(actions[0].commandName == "voiceover" && actions[2].commandName == "suggestions" && actions[6].commandName == "assetSearch")
        #expect(actions[0].title == "Öppna voice-over")
        // Opening a panel is free; nothing here may be flagged as (or start) a paid call.
        #expect(actions.allSatisfy { !$0.isPaid })
        let panels = ["script_writer", "voiceover", "palette", "suggestions", "search", "export"]
        #expect(panels.allSatisfy { CopilotAction.openPanel($0).commandName != nil })
    }
}

@Suite struct AccountTests {
    @Test func passwordAndEmailRules() {
        #expect(AccountRules.passwordProblem("kort") != nil)
        #expect(AccountRules.passwordProblem("långtnog1", confirmation: "annat") == L("account.password.mismatch"))
        #expect(AccountRules.passwordProblem("långtnog1", confirmation: "långtnog1") == nil)
        #expect(AccountRules.looksLikeEmail("a@b.se") && !AccountRules.looksLikeEmail("a@b") && !AccountRules.looksLikeEmail("@b.se"))
        #expect(!AccountRules.looksLikeEmail("a b@c.se"))
    }

    @Test func resetTokenFromLinkOrBareToken() {
        #expect(AccountRules.resetToken(from: " http://localhost:5173/reset-password?token=abc123 ") == "abc123")
        #expect(AccountRules.resetToken(from: "abc123") == "abc123")
        #expect(AccountRules.resetToken(from: "http://x/reset-password") == nil)
        #expect(AccountRules.resetToken(from: "  ") == nil)
    }

    @Test(.swedish) func registerSignsInAndSendsNoAuthorizationHeader() async throws {
        AudioStubProtocol.setHandler({ r in
            #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(AudioStubProtocol.body(r)["name"] as? String == "Ny")
            // The first arbetsyta gets a Swedish name ("Nys arbetsyta", not "Ny's Workspace").
            #expect(r.url?.query == "lang=sv")
            return .json(201, #"{"user":{"id":"u","email":"ny@x.se","name":"Ny"},"tokens":{"accessToken":"A","refreshToken":"R"}}"#)
        }, host: "acct-register")
        let store = MemoryTokenStore(nil)
        let api = APIClient(baseURL: URL(string: "http://acct-register")!, tokenStore: store, session: AudioStubProtocol.session)
        let user = try await api.register(email: "ny@x.se", password: "hemligt123", name: "Ny")
        #expect(user.name == "Ny")
        #expect(await api.isAuthenticated && store.load()?.accessToken == "A")
    }

    @Test func accountErrorsAreTranslated() async {
        AudioStubProtocol.setHandler({ r in
            switch r.url!.path {
            case "/api/auth/register": .json(409, #"{"error":"Email already registered"}"#)
            case "/api/auth/password": .json(400, #"{"error":"Current password is incorrect"}"#)
            case "/api/auth/reset-password": .json(400, #"{"error":"Invalid or expired reset token"}"#)
            default: .json(200, #"{"message":"If an account with that email exists, a password reset link has been sent."}"#)
            }
        }, host: "acct-errors")
        let api = AudioStubProtocol.api("acct-errors")
        await #expect(throws: AccountError.emailTaken) { _ = try await api.register(email: "a@b.se", password: "12345678", name: "A") }
        await #expect(throws: AccountError.wrongCurrentPassword) { try await api.changePassword(current: "x", new: "12345678") }
        await #expect(throws: AccountError.invalidResetToken) { try await api.resetPassword(token: "t", newPassword: "12345678") }
        await #expect(throws: Never.self) { try await api.forgotPassword(email: "a@b.se") }
    }

    @Test func profileAndAvatarUseTheAccountEndpoints() async throws {
        AudioStubProtocol.setHandler({ r in
            if r.url!.path == "/api/auth/avatar" {
                #expect(r.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
                return .json(200, #"{"data":{"id":"u","email":"a@b.se","name":"Anna","avatarUrl":"/uploads/avatars/x.png"}}"#)
            }
            #expect(r.httpMethod == "PUT" && AudioStubProtocol.body(r)["name"] as? String == "Anna B")
            return .json(200, #"{"data":{"id":"u","email":"a@b.se","name":"Anna B","avatarUrl":null}}"#)
        }, host: "acct-profile")
        let api = AudioStubProtocol.api("acct-profile")
        #expect(try await api.updateProfile(name: "Anna B").name == "Anna B")

        let dir = TestTemp.root.appending(path: "avatar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appending(path: "me.png"), tiff = dir.appending(path: "me.tiff"), big = dir.appending(path: "big.jpg")
        try Data([0x89, 0x50]).write(to: png)
        try Data([0]).write(to: tiff)
        try Data(count: AccountRules.avatarMaxBytes + 1).write(to: big)
        #expect(try await api.uploadAvatar(png).avatarUrl == "/uploads/avatars/x.png")
        await #expect(throws: AccountError.avatarType) { _ = try await api.uploadAvatar(tiff) }
        await #expect(throws: AccountError.avatarTooLarge) { _ = try await api.uploadAvatar(big) }
        // The avatar never goes through the asset upload (which triggers paid image analysis).
        #expect(!AudioStubProtocol.log("acct-profile").contains("POST /api/assets/upload"))
        #expect(AudioStubProtocol.log("acct-profile").filter { $0 == "POST /api/auth/avatar" }.count == 1)
    }
}

@Suite struct BillingTests {
    @Test func weekIsAlwaysSevenDaysWithGapsFilled() throws {
        let json = #"{"balance":50,"used":12.5,"dailyUsage":[{"date":"2026-11-10","cost":2,"count":4},{"date":"2026-11-13","cost":1.5,"count":1}],"history":[]}"#
        let credits = try APIClient.decoder.decode(WorkspaceCredits.self, from: Data(json.utf8))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 12))!
        let week = credits.week(endingAt: today, calendar: calendar)
        #expect(week.map(\.date) == ["2026-11-08", "2026-11-09", "2026-11-10", "2026-11-11", "2026-11-12", "2026-11-13", "2026-11-14"])
        #expect(week.map(\.cost) == [0, 0, 2, 0, 0, 1.5, 0])
        #expect(credits.remaining == 37.5)
    }

    @Test func perUserBreakdownDecodes() throws {
        let json = #"{"users":[{"userId":"u1","userName":"Anna","userEmail":"a@x.se","totalCost":3.5,"totalGenerations":7,"models":[{"model":"flux","provider":"fal","cost":3,"count":6},{"model":"veo","provider":null,"cost":0.5,"count":1}]},{"userId":"u2","userName":null,"userEmail":"b@x.se","totalCost":1,"totalGenerations":1,"models":[]}],"dailyByUser":[]}"#
        let costs = try APIClient.decoder.decode(UserCostBreakdown.self, from: Data(json.utf8))
        #expect(costs.total == 4.5)
        #expect(costs.users[0].models.map(\.id) == ["fal/flux", "/veo"])
        #expect(costs.users[1].displayName == "b@x.se")
    }
}

@Suite struct WorkspaceAssetTests {
    private func page(_ ids: [String], next: String?, more: Bool) throws -> WorkspaceAssetPage {
        let rows = ids.map { #"{"id":"\#($0)","type":"image","url":"/uploads/\#($0).png","createdAt":"2026-11-13T10:00:00.000Z","projectId":"p1","projectName":"Film","width":1920,"height":1080,"metadata":{"prompt":"en dörr"}}"# }
        let json = #"{"data":[\#(rows.joined(separator: ","))],"nextCursor":\#(next.map { "\"\($0)\"" } ?? "null"),"hasMore":\#(more)}"#
        return try APIClient.decoder.decode(WorkspaceAssetPage.self, from: Data(json.utf8))
    }

    @Test func pagesAppendWithoutDuplicatesAndStopAtTheEnd() throws {
        var list = WorkspaceAssetList()
        list.apply(try page(["a", "b"], next: "2026-11-13T10:00:00.000Z", more: true), reset: true)
        #expect(list.hasMore && list.nextCursor != nil)
        list.apply(try page(["b", "c"], next: nil, more: false), reset: false)
        #expect(list.assets.map(\.id) == ["a", "b", "c"] && !list.hasMore)
        list.apply(try page(["z"], next: nil, more: false), reset: true)
        #expect(list.assets.map(\.id) == ["z"])
        #expect(list.assets[0].dimensions == "1920 × 1080" && list.assets[0].prompt == "en dörr")
    }

    @Test func movingUpdatesOrRemovesTheRow() throws {
        var list = WorkspaceAssetList()
        list.apply(try page(["a", "b"], next: nil, more: false), reset: true)
        list.moved("a", to: (id: "p2", name: "Annan"), filter: nil)
        #expect(list.assets[0].projectName == "Annan")
        list.moved("b", to: (id: "p2", name: "Annan"), filter: "p1")   // filtered to p1: the row leaves
        #expect(list.assets.map(\.id) == ["a"])
    }

    @Test func queryAndMoveRequests() async throws {
        AudioStubProtocol.setHandler({ r in
            if r.httpMethod == "PATCH" {
                #expect(AudioStubProtocol.body(r)["projectId"] as? String == "p2")
                return .json(200, #"{"data":{"id":"a"}}"#)
            }
            let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            #expect(q == ["limit": "60", "q": "dörr", "type": "video", "projectId": "p1", "cursor": "C"])
            return .json(200, #"{"data":[],"nextCursor":null,"hasMore":false}"#)
        }, host: "ws-assets")
        let api = AudioStubProtocol.api("ws-assets")
        _ = try await api.workspaceAssets(workspaceId: "w", .init(text: " dörr ", type: "video", projectId: "p1"), cursor: "C")
        try await api.moveAsset("a", toProject: "p2")
        #expect(AudioStubProtocol.log("ws-assets") == ["GET /api/workspaces/w/assets", "PATCH /api/assets/a/project"])
    }

    @Test func searchQueryCarriesPageAndDateRange() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let from = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let to = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        let q = AssetSearchQuery(text: "x", tags: ["natt", "regn"], page: 3, from: from, to: to).items
        #expect(q["page"] == "3" && q["dateFrom"] == "2026-03-01" && q["dateTo"] == "2026-03-09" && q["tags"] == "natt,regn")
        #expect(AssetSearchQuery().items["dateFrom"] == nil)
    }
}

@MainActor
@Suite struct InboxTests {
    nonisolated private static func note(_ id: String, read: Bool, extra: String = "") -> String {
        #"{"id":"\#(id)","workspaceId":"w","type":"mention","title":"T \#(id)","message":"m","read":\#(read),"createdAt":"2026-11-13T10:00:00.000Z"\#(extra)}"#
    }

    private func inbox(_ host: String, deleteStatus: Int = 200) -> NotificationInbox {
        AudioStubProtocol.setHandler({ r in
            switch r.httpMethod ?? "" {
            case "GET": .json(200, #"{"data":[\#(Self.note("n1", read: false)),\#(Self.note("n2", read: true))],"unreadCount":1}"#)
            case "DELETE": .json(deleteStatus, deleteStatus == 200 ? #"{"data":{"success":true}}"# : #"{"error":"nope"}"#)
            default: .json(200, #"{"data":{"marked":1}}"#)
            }
        }, host: host)
        return NotificationInbox(api: AudioStubProtocol.api(host), workspaceId: "w")
    }

    @Test func deleteRemovesAndAdjustsTheUnreadCount() async {
        let inbox = inbox("inbox-delete")
        await inbox.load()
        #expect(inbox.unread == 1)
        await inbox.delete("n1")
        #expect(inbox.notifications.map(\.id) == ["n2"] && inbox.unread == 0)
        #expect(AudioStubProtocol.log("inbox-delete").contains("DELETE /api/notifications/n1"))
    }

    @Test func refusedDeletePutsTheNotificationBack() async {
        let inbox = inbox("inbox-delete-fail", deleteStatus: 500)
        await inbox.load()
        await inbox.delete("n1")
        #expect(inbox.notifications.map(\.id) == ["n1", "n2"] && inbox.unread == 1 && inbox.lastError != nil)
    }

    @Test func liveNotificationsAreCountedOnceAndOnlyForThisWorkspace() async throws {
        let inbox = inbox("inbox-live")
        await inbox.load()
        let fresh = try APIClient.decoder.decode(AppNotification.self, from: Data(Self.note("n3", read: false).utf8))
        inbox.receive(fresh); inbox.receive(fresh)
        #expect(inbox.unread == 2 && inbox.notifications.first?.id == "n3")
        let other = try APIClient.decoder.decode(AppNotification.self,
                                                 from: Data(Self.note("n4", read: false).replacingOccurrences(of: #""workspaceId":"w""#, with: #""workspaceId":"other""#).utf8))
        inbox.receive(other)
        #expect(inbox.notifications.count == 3)
        await inbox.markRead("n3")
        #expect(inbox.unread == 1)
        await inbox.markAllRead()
        #expect(inbox.unread == 0 && inbox.notifications.allSatisfy(\.read))
    }

    @Test func notificationLinkLeadsToItsProject() throws {
        let linked = try APIClient.decoder.decode(AppNotification.self,
                                                  from: Data(Self.note("n", read: false, extra: #","link":"/project/3f2a-b1?shot=9""#).utf8))
        #expect(linked.linkedProjectId == "3f2a-b1")
        let meta = try APIClient.decoder.decode(AppNotification.self,
                                                from: Data(Self.note("n", read: false, extra: #","metadata":{"projectId":"p7"}"#).utf8))
        #expect(meta.linkedProjectId == "p7")
        #expect(ProjectLink.projectId(in: "project:abc-1") == "abc-1" && ProjectLink.projectId(in: "/billing") == nil)
    }
}

@Suite struct ChatHelperTests {
    private func message(_ id: String, project: String = "p", user: String = "u2") throws -> TeamChatMessage {
        try APIClient.decoder.decode(TeamChatMessage.self, from: Data(#"{"id":"\#(id)","projectId":"\#(project)","userId":"\#(user)","content":"hej","createdAt":"2026-11-13T10:00:00.000Z","userName":"B"}"#.utf8))
    }

    @Test func mentionQueryAndCompletion() {
        #expect(ChatMentions.query(in: "hej @an") == "an")
        #expect(ChatMentions.query(in: "@") == "")
        #expect(ChatMentions.query(in: "hej @anna ") == nil)       // finished mention
        #expect(ChatMentions.query(in: "mejl a@b") == nil)          // an address, not a mention
        #expect(ChatMentions.suggestions(for: "an", names: ["Johan", "Anna Berg", "Anna Berg", "Sven"]) == ["Anna Berg", "Johan"])
        #expect(ChatMentions.complete("hej @an", with: "Anna Berg") == "hej @Anna Berg ")
        #expect(ChatMentions.complete("ingen mention", with: "Anna") == "ingen mention")
    }

    @Test func mentionRangesPreferTheLongestName() {
        let text = "@Anna Berg och @anna kom"
        let ranges = ChatMentions.mentionRanges(in: text, names: ["Anna", "Anna Berg"])
        #expect(ranges.map { String(text[$0]) } == ["@Anna Berg", "@anna"])
        #expect(ChatMentions.mentions("Anna", in: text) && !ChatMentions.mentions("Sven", in: text) && !ChatMentions.mentions(nil, in: text))
    }

    @Test func unreadCountsSkipOwnAndVisibleChat() throws {
        var unread = UnreadChat()
        unread.receive(try message("1"), myUserId: "me")
        unread.receive(try message("2", user: "me"), myUserId: "me")
        unread.receive(try message("3", project: "q"), myUserId: "me")
        #expect(unread.count(for: "p") == 1 && unread.total == 2)
        unread.visibleProjectId = "p"
        #expect(unread.count(for: "p") == 0)
        unread.receive(try message("4"), myUserId: "me")
        #expect(unread.total == 1)
        unread.markRead("q")
        #expect(unread.total == 0)
    }

    @Test func olderPagesGoInFrontAndTheBeforeCursorIsSent() async throws {
        let current = [try message("3"), try message("4")]
        let merged = ChatHistory.prepend([try message("1"), try message("2"), try message("3")], to: current)
        #expect(merged.messages.map(\.id) == ["1", "2", "3", "4"] && merged.reachedStart)

        AudioStubProtocol.setHandler({ r in
            let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(q.first { $0.name == "before" }?.value == "2026-11-13T10:00:00.000Z")
            return .json(200, #"{"data":[]}"#)
        }, host: "chat-before")
        _ = try await AudioStubProtocol.api("chat-before").teamChat(projectId: "p", before: current[0].createdAt)
    }
}

@Suite struct LookDevParityTests {
    @Test func hexColoursAreNormalised() {
        #expect(PaletteHex.normalized(" #a1b2c3 ") == "#A1B2C3" && PaletteHex.normalized("fff") == "#FFFFFF")
        #expect(PaletteHex.normalized("#12345") == nil && PaletteHex.normalized("röd") == nil)
        #expect(PaletteHex.list(from: "#111111, 222 ; nope #111111") == ["#111111", "#222222"])
        #expect(PaletteHex.tags(from: "natt, regn,, natt ,neon") == ["natt", "regn", "neon"])
    }

    @Test func pinUpdateSendsOnlyChangedFields() async throws {
        AudioStubProtocol.setHandler({ r in
            let body = AudioStubProtocol.body(r)
            #expect(r.httpMethod == "PUT" && body.keys.sorted() == ["tags", "title"])
            return .json(200, #"{"data":{"id":"r1","shotId":"s1","type":"note","title":"Ny","tags":["natt"],"position":{"column":0,"order":0},"createdAt":"2026-11-13T10:00:00.000Z"}}"#)
        }, host: "pin-update")
        let pin = try await AudioStubProtocol.api("pin-update").updateReferencePin(shotId: "s1", id: "r1", title: "Ny", tags: ["natt"])
        #expect(pin.title == "Ny" && pin.tags == ["natt"])
        #expect(AudioStubProtocol.log("pin-update") == ["PUT /api/shots/s1/references/r1"])
    }

    @Test func scriptMoodBoardDecodesAndClearUnfavoritedHitsTheRightRoute() async throws {
        AudioStubProtocol.setHandler({ r in
            if r.httpMethod == "DELETE" { return .json(200, #"{"data":{"success":true}}"#) }
            #expect((AudioStubProtocol.body(r)["content"] as? String)?.count == 100_000)
            return .json(200, #"{"data":{"moodBoard":{"id":"m","name":"Script Tonality","imageAssetIds":[],"visualDescription":"Kallt","analysisStatus":"pending","createdAt":"2026-11-13T10:00:00.000Z"},"prompts":["a","b","c","d"],"tonality":"Kallt","colorPalette":"blått"}}"#)
        }, host: "mood-script")
        let api = AudioStubProtocol.api("mood-script")
        let result = try await api.moodBoardFromScript(projectId: "p", content: String(repeating: "x", count: 120_000), name: nil)
        #expect(result.prompts.count == 4 && result.moodBoard.description == "Kallt")
        try await api.clearUnfavoritedPrompts(workspaceId: "w")
        #expect(AudioStubProtocol.log("mood-script").last == "DELETE /api/workspaces/w/prompt-history/unfavorited")
    }
}

@Suite struct ActivityFilterTests {
    @Test func actionFilterIsSentOnlyWhenSet() async throws {
        AudioStubProtocol.setHandler({ r in
            let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let action = q.first { $0.name == "action" }?.value
            #expect(action == nil || action == "upload")
            return .json(200, #"{"data":[],"pagination":{"page":1,"totalPages":1,"total":0}}"#)
        }, host: "activity-filter")
        let api = AudioStubProtocol.api("activity-filter")
        _ = try await api.activity(workspaceId: "w", action: "upload")
        _ = try await api.activity(workspaceId: "w")
        _ = try await api.activity(workspaceId: "w", action: "")
    }
}

@Suite struct PeopleTests {
    @Test func searchAndOnlineState() throws {
        let members = try JSONDecoder().decode([WorkspaceSettings.Member].self, from: Data(#"[{"id":"m1","userId":"u1","role":"owner","userName":"Åsa Ek","userEmail":"asa@x.se"},{"id":"m2","userId":"u2","role":"editor","userName":null,"userEmail":"bo@film.se"}]"#.utf8))
        #expect(People.filter(members, query: "asa").map(\.id) == ["m1"])     // diacritics ignored
        #expect(People.filter(members, query: "FILM").map(\.id) == ["m2"])
        #expect(People.filter(members, query: " ").count == 2)
        let presence = try JSONDecoder().decode([PresenceUser].self, from: Data(#"[{"userId":"u1","userName":"Åsa","status":"idle"},{"userId":"u2","userName":"Bo","status":"offline"}]"#.utf8))
        #expect(People.status(of: "u1", in: presence) == "idle")
        #expect(People.status(of: "u2", in: presence) == nil && People.status(of: "u3", in: presence) == nil)
    }

    @Test func providersAreDistinctAndSorted() throws {
        let models = try JSONDecoder().decode([DiscoveredModel].self, from: Data(#"[{"id":"a","name":"A","provider":"openrouter","type":"image"},{"id":"b","name":"B","provider":"fal","type":"image"},{"id":"c","name":"C","provider":"fal","type":"video"}]"#.utf8))
        #expect(People.providers(of: models) == ["fal", "openrouter"])
    }
}

@Suite struct World3DViewingTests {
    @Test func formatsMapToHowTheyCanBeShown() {
        #expect(World3DViewing.of(format: "ply", hasSceneData: true) == .pointCloud)
        #expect(World3DViewing.of(format: "USDZ", hasSceneData: false) == .sceneFile)
        #expect(World3DViewing.of(format: ".obj", hasSceneData: nil) == .sceneFile)
        #expect(World3DViewing.of(format: "glb", hasSceneData: nil) == .gltf, "read by GLTFLoader")
        #expect(World3DViewing.of(format: "splat", hasSceneData: false) == .unsupported)
    }
}
