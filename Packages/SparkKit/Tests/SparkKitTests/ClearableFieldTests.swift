import Foundation
import Testing
@testable import SparkKit

/// PATCH bodies that can clear a value with an explicit `null` (shots, settings, reference pins).
@Suite struct ClearableFieldTests {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try APIClient.encoder.encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func shotPatchSendsNullToClearAndLeavesOutUntouchedFields() throws {
        let cleared = try json(ShotPatch(assigneeId: .clear, dueDate: .clear))
        #expect(cleared.keys.sorted() == ["assigneeId", "dueDate"])
        #expect(cleared["assigneeId"] is NSNull && cleared["dueDate"] is NSNull)

        let set = try json(ShotPatch(name: "A", assigneeId: .set("u1"), dueDate: .set("2026-11-20")))
        #expect(set["assigneeId"] as? String == "u1" && set["dueDate"] as? String == "2026-11-20" && set["name"] as? String == "A")

        #expect(try json(ShotPatch(name: "A")).keys.sorted() == ["name"])
    }

    @Test func dueDayIsTheCalendarDayPicked() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        // 00:30 on 20 Nov in Stockholm is still 19 Nov in UTC: the picked day wins.
        let picked = stockholm.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 0, minute: 30))!
        #expect(ShotPatch.dueDay(picked, calendar: stockholm) == .set("2026-11-20"))
        #expect(ShotPatch.dueDay(nil) == .clear)
    }

    @Test func storedDueDateReadsAsTheSameDayEverywhere() {
        let stored = ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z")!
        for zone in ["Pacific/Honolulu", "Europe/Stockholm", "Pacific/Kiritimati"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            let local = ShotDueDate.localDate(fromStored: stored, calendar: cal)
            #expect(cal.dateComponents([.year, .month, .day], from: local) == DateComponents(year: 2026, month: 11, day: 20), "\(zone)")
            #expect(ShotDueDate.dayString(local, calendar: cal) == "2026-11-20")
        }
    }

    @Test func overdueOnlyAfterTheDayAndNotWhenFinished() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let due = ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z")!
        let sameDayLate = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 23, minute: 59))!
        let nextDay = cal.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 0, minute: 1))!
        #expect(!ShotDueDate.isOverdue(due, status: .inProgress, now: sameDayLate, calendar: cal))
        #expect(ShotDueDate.isOverdue(due, status: .inProgress, now: nextDay, calendar: cal))
        #expect(ShotDueDate.isOverdue(due, status: .needsReview, now: nextDay, calendar: cal))
        #expect(!ShotDueDate.isOverdue(due, status: .done, now: nextDay, calendar: cal))
        #expect(!ShotDueDate.isOverdue(due, status: .approved, now: nextDay, calendar: cal))
        #expect(!ShotDueDate.isOverdue(nil, status: .none, now: nextDay, calendar: cal))
    }

    @Test(.swedish) func dueLabelShowsTheYearOnlyWhenItDiffers() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let due = ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z")!
        let thisYear = ShotDueDate.label(due, now: cal.date(from: DateComponents(year: 2026, month: 1, day: 2))!, calendar: cal)
        let otherYear = ShotDueDate.label(due, now: cal.date(from: DateComponents(year: 2027, month: 1, day: 2))!, calendar: cal)
        #expect(thisYear.contains("20") && thisYear.contains("nov") && !thisYear.contains("2026"))
        #expect(otherYear.contains("2026"))
    }

    @Test func shotDecodesItsDueDate() throws {
        let row = #"{"id":"s","sceneId":"sc","name":"S","status":"none","sortOrder":0,"dueDate":"2026-11-20T12:00:00.000Z","assigneeId":null}"#
        let shot = try APIClient.decoder.decode(Shot.self, from: Data(row.utf8))
        #expect(shot.dueDate == ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z"))
        #expect(shot.assigneeId == nil)
    }

    @Test func settingsPatchClearsAnEmptiedModelAndSkipsUnchangedOnes() throws {
        #expect(WorkspaceSettingsPatch.change(from: "fal-ai/x", to: "") == .clear)
        #expect(WorkspaceSettingsPatch.change(from: "fal-ai/x", to: " fal-ai/x ") == nil)
        #expect(WorkspaceSettingsPatch.change(from: nil, to: "") == nil)
        #expect(WorkspaceSettingsPatch.change(from: "", to: "fal-ai/y") == .set("fal-ai/y"))
        let body = try json(WorkspaceSettingsPatch(name: "WS", defaultModel: .clear, defaultChatModel: "google/gemini-2.5-flash"))
        #expect(body.keys.sorted() == ["defaultChatModel", "defaultModel", "name"])
        #expect(body["defaultModel"] is NSNull && body["defaultChatModel"] as? String == "google/gemini-2.5-flash")
    }

    @Test func pinUpdateCanClearTheMoodColour() async throws {
        AudioStubProtocol.setHandler({ r in
            let body = AudioStubProtocol.body(r)
            #expect(body.keys.sorted() == ["color", "description"])
            #expect(body["color"] is NSNull && body["description"] is NSNull)
            return .json(200, #"{"data":{"id":"r1","shotId":"s1","type":"note","title":"Ny","tags":[],"position":{"column":0,"order":0},"createdAt":"2026-11-13T10:00:00.000Z"}}"#)
        }, host: "pin-clear")
        let pin = try await AudioStubProtocol.api("pin-clear").updateReferencePin(shotId: "s1", id: "r1", description: .clear, color: .clear)
        #expect(pin.color == nil && pin.description == nil)
    }
}

@MainActor
@Suite struct ShotAssigneeAndDueDateStoreTests {
    @Test func clearingAssigneeAndDueDateUpdatesTheStoreAndSendsNull() async {
        let server = FakeShotServer()
        server.seed("a", scene: "sc1", order: 0)
        StubProtocol.setHandler({ server.handle($0) }, host: "ps-clear")
        let api = APIClient(baseURL: URL(string: "http://ps-clear")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        await store.update("a", ShotPatch(assigneeId: .set("u1"), dueDate: .set("2026-11-20")))
        #expect(store.shot("a")?.assigneeId == "u1")
        #expect(server.patches.last?.1["dueDate"] as? String == "2026-11-20")
        await store.update("a", ShotPatch(assigneeId: .clear, dueDate: .clear))
        #expect(server.patches.last?.1["assigneeId"] is NSNull && server.patches.last?.1["dueDate"] is NSNull)
        #expect(store.shot("a")?.assigneeId == nil && store.shot("a")?.dueDate == nil)
    }
}
