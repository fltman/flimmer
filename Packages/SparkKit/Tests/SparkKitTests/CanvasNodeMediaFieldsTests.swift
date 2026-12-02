import Foundation
import Testing
@testable import SparkKit

/// `canvas.get`: a node with a file says where the file is and whether the server still has
/// it, in the same form as an entry of a job's `media` list (`AgentMedia.canvasNodeFields`).
@Suite struct CanvasNodeMediaFieldsTests {
    static let server = URL(string: "http://localhost:3001")
    static func fields(_ url: String?, missing: MediaAvailability? = nil, port: Int? = 9002) -> [String: JSONValue] {
        AgentMedia.canvasNodeFields(url: url, missing: missing, server: server, port: port)
    }

    @Test func aNodeWithAFileHasItsAddressesAndIsNotMissing() {
        let fields = Self.fields("/uploads/user/a.png")
        #expect(fields == [
            "url": "/uploads/user/a.png", "mediaPath": "/uploads/user/a.png",
            "mediaUrl": .string(AgentMedia.mediaURL(path: "/uploads/user/a.png", port: 9002)), "fileMissing": false,
        ])
        // The same three address fields as an entry of a job's `media` list.
        let job = AgentMedia.addingMedia(to: ["urls": .array(["/uploads/user/a.png"])], server: Self.server, port: 9002)
        guard case .array(let media)? = job["media"], case .object(let entry)? = media.first else { Issue.record("no media list"); return }
        for key in ["url", "mediaPath", "mediaUrl"] { #expect(fields[key] == entry[key], "\(key)") }
        // An older library's absolute address of the same server: stored as it is, the path beside it.
        let old = Self.fields("http://localhost:3001/uploads/user/a.png")
        #expect(old["url"] == "http://localhost:3001/uploads/user/a.png" && old["mediaPath"] == "/uploads/user/a.png")
    }

    @Test func aMissingFileSaysWhichStateAndKeepsItsAddress() {
        let left = Self.fields("/uploads/user/a.png", missing: .originalMissing(thumbnail: "/uploads/thumbs/a.webp"))
        #expect(left["fileMissing"] == true && left["state"] == "thumbnailOnly")
        let gone = Self.fields("/uploads/generated/b.mp4", missing: .missing)
        #expect(gone["fileMissing"] == true && gone["state"] == "gone")
        #expect(gone["mediaPath"] == "/uploads/generated/b.mp4" && gone["mediaUrl"] != .null)
        #expect(Self.fields("/uploads/user/a.png")["state"] == nil)
    }

    @Test func aNodeWithoutAFileHasNoneOfTheFields() {
        #expect(Self.fields(nil).isEmpty)
        #expect(Self.fields("").isEmpty)
        #expect(Self.fields(nil, missing: .missing).isEmpty)
    }

    @Test func anAddressThatIsNotTheServersOwnHasNoPathToFetch() {
        let other = Self.fields("https://cdn.example.org/a.png")
        #expect(other["url"] == "https://cdn.example.org/a.png" && other["mediaPath"] == .null && other["mediaUrl"] == .null)
        #expect(other["fileMissing"] == false)
        // No agent server yet: nothing to fetch from.
        #expect(Self.fields("/uploads/user/a.png", port: nil)["mediaUrl"] == .null)
    }

    /// The app answers `canvas.get` with them (read from the source: the app has no unit-test
    /// target), and the guide's example shows them.
    @Test func canvasGetCarriesThem() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let controller = try String(contentsOf: root.appendingPathComponent("App/Sources/Agent/AgentController.swift"), encoding: .utf8)
        #expect(controller.contains("Self.nodeJSON(node, media: AgentMedia.canvasNodeFields("))
        let op = try #require(AgentOperations.named("canvas.get"))
        let example = try JSONDecoder().decode(JSONValue.self, from: Data(AgentGuide.compact(op.example.response).utf8))
        guard case .array(let nodes)? = example["nodes"] else { Issue.record("no nodes"); return }
        #expect(nodes.contains { $0["mediaUrl"] != nil && $0["fileMissing"] == false })
        #expect(nodes.contains { $0["fileMissing"] == true && $0["state"] == "gone" })
        #expect(nodes.contains { $0["url"] == nil && $0["fileMissing"] == nil })
    }
}
