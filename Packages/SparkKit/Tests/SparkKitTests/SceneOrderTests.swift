import Foundation
import Testing
@testable import SparkKit

@Suite struct SceneOrderTests {
    private func scene(_ id: String, _ name: String, order: Int, created: TimeInterval? = nil) -> ProjectScene {
        ProjectScene(id: id, storyId: "st", name: name, description: nil, sortOrder: order,
                     createdAt: created.map(Date.init(timeIntervalSince1970:)))
    }

    @Test func tiesFallBackToCreationOrderNotAlphabetical() {
        // Same sortOrder, no dates: the server's order is kept (INT. KÖK was created first).
        var story = Story(id: "st", projectId: "p", name: "S", description: nil, sortOrder: 0,
                          scenes: [scene("a", "INT. KÖK", order: 0), scene("b", "EXT. GATA", order: 0),
                                   scene("c", "EXT. HAMNEN", order: 0)])
        #expect(story.sortedScenes.map(\.id) == ["a", "b", "c"])
        // With dates, creation time decides; an explicit sortOrder always wins.
        story.scenes = [scene("b", "EXT. GATA", order: 0, created: 20), scene("a", "INT. KÖK", order: 0, created: 10),
                        scene("z", "ÖPPNING", order: -1, created: 30)]
        #expect(story.sortedScenes.map(\.id) == ["z", "a", "b"])
    }
}
