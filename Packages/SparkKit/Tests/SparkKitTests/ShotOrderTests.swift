import Foundation
import Testing
@testable import SparkKit

/// One shot order, the same in the app and on the server. `Fixtures/shot-order.json` is the
/// same file as the server's `test/fixtures/shot-order.json`: the server's render, exports,
/// track planning, shot list and moves are tested against its `expected`, and so is every
/// place the app sorts shots.
@MainActor
@Suite struct ShotOrderTests {
    struct Fixture: Decodable {
        struct Row: Decodable { let id: String; let name: String; let sortOrder: Int }
        let shots: [Row]
        let expected: [String]
    }

    static func fixture() throws -> Fixture {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/shot-order", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func shots(_ rows: [Fixture.Row], scene: String = "sc1") -> [Shot] {
        rows.map { Shot(id: $0.id, sceneId: scene, name: $0.name, sortOrder: $0.sortOrder) }
    }

    @Test func theRule() throws {
        let fixture = try Self.fixture()
        #expect(Self.shots(fixture.shots).sorted(by: Shot.timelineOrder).map(\.id) == fixture.expected)
        #expect(Self.shots(fixture.shots.reversed()).sorted(by: Shot.timelineOrder).map(\.id) == fixture.expected)
        func before(_ a: String, _ b: String) -> Bool {
            ShotOrder.precedes(sortOrder: 0, name: a, id: "x", sortOrder: 0, name: b, id: "x")
        }
        #expect(before("Shot 10", "Shot 2"), "no natural number order")
        #expect(before("B", "a") && before("Z", "Å"), "no locale")
        #expect(!before("\u{C9}", "E\u{301}") && !before("E\u{301}", "\u{C9}"), "composed and decomposed are the same name")
        #expect(before("\u{FB01}", "\u{1F600}"), "code points")
        #expect(ShotOrder.precedes(sortOrder: 0, name: "z", id: "a", sortOrder: 1, name: "a", id: "b"), "sortOrder first")
        #expect(ShotOrder.precedes(sortOrder: 0, name: "n", id: "a", sortOrder: 0, name: "n", id: "b"), "the id last")
        #expect(!ShotOrder.precedes(sortOrder: 0, name: "n", id: "a", sortOrder: 0, name: "n", id: "a"), "a strict order")
    }

    @Test func theStoreTheTimelineAndTheAnimaticPlanAgree() async throws {
        let fixture = try Self.fixture()
        // The store (what the shot list, the storyboard and the timeline read), from a server
        // that hands the shots over in another order.
        let server = FakeShotServer()
        for row in fixture.shots.reversed() { server.seed(row.id, scene: "sc1", order: row.sortOrder, name: row.name) }
        StubProtocol.setHandler({ server.handle($0) }, host: "shot-order")
        let api = APIClient(baseURL: URL(string: "http://shot-order")!, tokenStore: MemoryTokenStore(AuthTokens(accessToken: "t", refreshToken: "r")),
                            session: StubProtocol.session)
        let store = ProjectStore(api: api, projectId: "p1")
        await store.load()
        #expect(store.shots(in: "sc1").map(\.id) == fixture.expected, "the shot list")
        #expect(store.allShots.map(\.id) == fixture.expected)

        // The timeline's layout keeps the store's order.
        let layout = TimelineLayout(shots: store.shots(in: "sc1"), tracks: [])
        #expect(layout.shots.map(\.shot.id) == fixture.expected, "the timeline")

        // An event that changes a shot puts it back in the same order.
        var renamed = try #require(store.shot(fixture.expected[0]))
        renamed.description = "ändrad"
        store.apply(.shotUpdated(renamed))
        #expect(store.shots(in: "sc1").map(\.id) == fixture.expected, "after shot:updated")

        // The animatic and radio play plan (the server's orderShotsByScene).
        let planned = RadioPlayPreview.orderedShots(Self.shots(fixture.shots.shuffled()), scenes: [(id: "sc1", sortOrder: 0)], requestedSceneIds: ["sc1"])
        #expect(planned.map(\.id) == fixture.expected, "the animatic plan")
    }
}
