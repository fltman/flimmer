import Foundation
import Testing
@testable import SparkKit

@Suite struct CanvasNodeTests {
    /// The web client writes nodes as JSON strings into Y.Map("nodes"); unknown `data`
    /// keys must survive a decode/encode round trip.
    @Test func roundTripPreservesUnknownDataKeys() throws {
        let json = ##"{"id":"n1","type":"sticky_note","x":10,"y":20,"width":200,"height":150,"rotation":0,"zIndex":3,"locked":false,"data":{"text":"Hej","color":"#FFEAA7","futureKey":{"a":[1,true,null]}}}"##
        let node = try JSONDecoder().decode(CanvasNode.self, from: Data(json.utf8))
        #expect(node.type == .stickyNote)
        #expect(node.text == "Hej")
        let back = try JSONDecoder().decode(CanvasNode.self, from: JSONEncoder().encode(node))
        #expect(back == node)
        #expect(back.data["futureKey"]?["a"] == .array([1, true, nil]))
    }

    @Test func missingGeometryDefaultsToZero() throws {
        let node = try JSONDecoder().decode(CanvasNode.self, from: Data(#"{"id":"g","type":"group"}"#.utf8))
        #expect(node.frame == .zero)
        #expect(node.data.isEmpty)
    }
}
