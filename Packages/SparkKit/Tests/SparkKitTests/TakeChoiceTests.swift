import Foundation
import Testing
@testable import SparkKit

/// Which take is shown: the selected one, else the newest. `Fixtures/take-choice.json` is the
/// same file as the server's `test/fixtures/take-choice.json`, where the render's and the
/// exports' picture plan (`planPicture`) is tested against the same `expected`. So the
/// timeline's picture and the rendered film are the same take for the same data.
@Suite struct TakeChoiceTests {
    struct Fixture: Decodable {
        struct Row: Decodable { let id: String; let version: Int; let selected: Bool }
        struct ClipRow: Decodable { let id: String; let sortOrder: Int; let takes: [Row] }
        struct Case: Decodable { let name: String; let takes: [Row]; let clips: [ClipRow]; let expected: [String?] }
        let cases: [Case]
    }

    static func fixture() throws -> Fixture {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/take-choice", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func take(_ row: Fixture.Row, clip: String?) -> Take {
        Take(id: row.id, shotId: "s", clipId: clip, assetId: "a-\(row.id)", version: row.version,
             isSelected: row.selected, notes: nil, asset: nil)
    }

    /// The take id per segment of the app's timeline, with the rows in the given order.
    static func chosen(_ c: Fixture.Case, reversed: Bool, clipTakesOnShot: Bool) -> [String?] {
        func order<T>(_ list: [T]) -> [T] { reversed ? list.reversed() : list }
        var shot = Shot(id: "s", sceneId: "sc", name: "S", duration: 4)
        var takes = order(c.takes).map { take($0, clip: nil) }
        shot.clips = c.clips.map { row in
            let own = order(row.takes).map { take($0, clip: row.id) }
            // The server sends a clip's takes either inside the clip or in the shot's list.
            if clipTakesOnShot { takes += own }
            return Clip(id: row.id, shotId: "s", duration: nil, sortOrder: row.sortOrder, takes: clipTakesOnShot ? nil : own)
        }
        shot.takes = takes
        return ClipLayout.segments(for: shot, shotDuration: 4).map { $0.take?.id }
    }

    @Test func theTimelineShowsTheTakeTheRenderUses() throws {
        for c in try Self.fixture().cases {
            for reversed in [false, true] {
                #expect(Self.chosen(c, reversed: reversed, clipTakesOnShot: false) == c.expected, "\(c.name), reversed \(reversed)")
                #expect(Self.chosen(c, reversed: reversed, clipTakesOnShot: true) == c.expected, "\(c.name), takes on the shot, reversed \(reversed)")
            }
        }
    }

    @Test func theShotsOwnChoice() {
        func t(_ id: String, _ version: Int, _ selected: Bool = false) -> Take {
            Take(id: id, shotId: "s", clipId: nil, assetId: "a", version: version, isSelected: selected, notes: nil, asset: nil)
        }
        #expect(Take.shown(among: [])?.id == nil)
        #expect(Take.shown(among: [t("a", 3), t("b", 1), t("c", 2)])?.id == "a", "the newest")
        #expect(Take.shown(among: [t("a", 3), t("b", 1, true), t("c", 2)])?.id == "b", "the selected one")
        #expect(Take.shown(among: [t("a", 1), t("c", 1), t("b", 1)])?.id == "c", "equal versions: the greatest id")
    }
}
