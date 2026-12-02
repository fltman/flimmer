import Foundation
import Testing
@testable import SparkKit

/// Skapa 3D-värld costs nothing: the server, or the helper on this Mac, builds the point cloud
/// from the picture itself and sends nothing anywhere (videoproducer routes/world3d.ts:
/// `provider: 'local'`, "nothing is sent anywhere, so nothing can have been charged"). So the
/// canvas menu shows no cost badge on it ("Kostar"), it asks no price question, and it is not
/// a kind of paid action.
@Suite struct World3DCostTests {
    @Test @concurrent nonisolated func theThreeDWorldHasNoCostBadgeAndNoPriceQuestion() async throws {
        let menu = try HitTargetTests.source("Canvas/CanvasMenu.swift")
        let lines = menu.components(separatedBy: "\n")
        let at = try #require(lines.firstIndex { $0.contains("L(\"canvas.menu.world3D\")") }, "the menu has the item")
        let item = lines[at...].prefix { !$0.contains("})") }.joined(separator: "\n")
        #expect(!lines[at].contains("cost:"), "no cost badge: \(lines[at])")
        #expect(!item.contains("paid.ask"), "no price question")
        #expect(item.contains("session.generateWorld(from: source)"), "it runs at once")
        #expect(menu.components(separatedBy: "session.generateWorld(").count == 2, "started from that one place")
        // Not a paid kind, and the price question's texts are gone from the catalogue.
        #expect(!PaidActionKind.allCases.map(\.rawValue).contains("world3D"))
        let catalog = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/SparkKit/Resources/Localizable.xcstrings"), encoding: .utf8)
        #expect(!catalog.contains("\"paid.world3D."))
    }
}
