import Foundation
import Testing
@testable import SparkKit

@Suite struct ProductionDecodingTests {
    @Test func shootDaysWithNestedScenes() throws {
        let json = ##"""
        [{"id":"d1","projectId":"p","date":"2026-12-01T00:00:00.000Z","dayNumber":1,"unit":"main","callTime":"06:00","wrapTime":null,
          "locationId":null,"locationAddress":"Stortorget","weather":null,"notes":null,"status":"confirmed","sortOrder":0,
          "createdAt":"2026-11-13T10:00:00.000Z","updatedAt":"2026-11-13T10:00:00.000Z",
          "shootDayScenes":[{"id":"x2","shootDayId":"d1","sceneId":"s2","estimatedMinutes":null,"sortOrder":1,"notes":null,"createdAt":"2026-11-13T10:00:00.000Z",
                             "scene":{"id":"s2","storyId":"st","name":"Scen 2","description":null,"sortOrder":1,"intExt":"EXT","timeOfDay":"NATT"}},
                            {"id":"x1","shootDayId":"d1","sceneId":"s1","estimatedMinutes":45,"sortOrder":0,"notes":null,"createdAt":"2026-11-13T10:00:00.000Z",
                             "scene":{"id":"s1","storyId":"st","name":"Scen 1","sortOrder":0}}]}]
        """##
        let days = try APIClient.decoder.decode([ShootDay].self, from: Data(json.utf8))
        #expect(days[0].status == .confirmed && days[0].date != nil)
        #expect(days[0].scenes.map(\.scene?.name) == ["Scen 1", "Scen 2"])
        #expect(days[0].scenes[1].scene?.intExt == "EXT")
    }

    @Test func dayOutOfDaysColumnsAndTotals() throws {
        let json = ##"{"characters":[{"id":"c1","name":"Anna","days":[{"shootDayId":"a","dayNumber":1,"status":"SW"},{"shootDayId":"b","dayNumber":2,"status":"H"},{"shootDayId":"c","dayNumber":4,"status":"WF"}]},{"id":"c2","name":"Pip","days":[{"shootDayId":"b","dayNumber":2,"status":"W"}]}]}"##
        let dood = try JSONDecoder().decode(DayOutOfDays.self, from: Data(json.utf8))
        #expect(dood.dayNumbers == [1, 2, 4])
        #expect(DayOutOfDays.workDays(dood.characters[0]) == 2 && DayOutOfDays.workDays(dood.characters[1]) == 1)
    }

    @Test(.swedish) func callSheetEntriesMixCrewAndCast() throws {
        let json = ##"""
        {"id":"cs","shootDayId":"d1","projectId":"p","status":"draft","generalNotes":null,"crewCall":"06:00","publishedAt":null,
         "entries":[{"id":"e1","callSheetId":"cs","crewMemberId":null,"characterId":"c1","callTime":"06:00","onSetTime":null,"wrapTime":null,"notes":null,"status":"expected","sortOrder":0,
                     "crewMember":null,"character":{"id":"c1","projectId":"p","name":"Anna","referenceAssetIds":[]}},
                    {"id":"e2","callSheetId":"cs","crewMemberId":"m1","characterId":null,"callTime":"06:00","status":"in","sortOrder":1,
                     "crewMember":{"id":"m1","projectId":"p","name":"Bo","email":null,"phone":null,"department":"camera","role":"ad_1st","customRoleTitle":null,"dailyRate":5000,"notes":null}}]}
        """##
        let sheet = try APIClient.decoder.decode(CallSheet.self, from: Data(json.utf8))
        #expect(!sheet.isPublished)
        #expect(sheet.entries?[0].displayName == "Anna" && sheet.entries?[0].isCast == true)
        #expect(sheet.entries?[1].subtitle == "Foto · 1st AD" && sheet.entries?[1].status == .in)
    }

    @Test func autoScheduleToleratesGarbage() throws {
        let ok = try JSONDecoder().decode(AutoScheduleSuggestion.self, from: Data(##"{"suggestedOrder":[{"sceneId":"s2","sceneName":"B","reason":"exteriör först"}],"notes":"Tidigt ljus"}"##.utf8))
        #expect(ok.suggestedOrder.map(\.sceneId) == ["s2"] && ok.notes == "Tidigt ljus")
        let bad = try JSONDecoder().decode(AutoScheduleSuggestion.self, from: Data(##"{"suggestedOrder":"oops"}"##.utf8))
        #expect(bad.suggestedOrder.isEmpty)
    }

    @Test func crewDraftOmitsEmptyOptionals() throws {
        let data = try JSONEncoder().encode(CrewDraft(name: "Bo", department: .camera, role: .dp, email: "", phone: " ", dailyRate: 4500))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["email"] == nil && obj["phone"] == nil, "empty email would fail the server's email validation")
        #expect(obj["role"] as? String == "dp" && obj["dailyRate"] as? Double == 4500)
    }
}
