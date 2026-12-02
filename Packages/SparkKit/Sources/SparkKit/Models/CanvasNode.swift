import Foundation
import CoreGraphics

/// A node on the infinite canvas.
///
/// Mirrors `CanvasNode` in the web client (`client/src/stores/canvasStore.ts`). The node is
/// stored in the shared Yjs document as a JSON string under `Y.Map("nodes")[id]`, so the
/// encoding must stay byte-compatible in field names with the web client. Unknown keys in
/// `data` are preserved via `JSONValue`.
public struct CanvasNode: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case image
        case video
        case stickyNote = "sticky_note"
        case textLabel = "text_label"
        case group
        case freehand
        case arrow
        case shape
        case line
        case wormhole
        case audio
    }

    public var id: String
    public var type: Kind
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var rotation: Double
    public var zIndex: Double
    public var locked: Bool
    public var groupId: String?
    public var data: [String: JSONValue]

    public init(
        id: String = UUID().uuidString.lowercased(),
        type: Kind,
        x: Double, y: Double, width: Double, height: Double,
        rotation: Double = 0, zIndex: Double = 0, locked: Bool = false,
        groupId: String? = nil,
        data: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.type = type
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotation = rotation
        self.zIndex = zIndex
        self.locked = locked
        self.groupId = groupId
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(Kind.self, forKey: .type)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        zIndex = try c.decodeIfPresent(Double.self, forKey: .zIndex) ?? 0
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        groupId = try c.decodeIfPresent(String.self, forKey: .groupId)
        data = try c.decodeIfPresent([String: JSONValue].self, forKey: .data) ?? [:]
    }

    // MARK: Common data accessors

    /// Wormhole sub-canvas this node lives on; `nil` = root canvas.
    public var canvasId: String? { data["canvasId"]?.stringValue }
    public var url: String? { data["url"]?.stringValue }
    public var thumbnailUrl: String? { data["thumbnailUrl"]?.stringValue }
    public var text: String? { data["text"]?.stringValue }
    public var label: String? { data["label"]?.stringValue }
    public var prompt: String? { data["prompt"]?.stringValue }
    public var color: String? { data["color"]?.stringValue }
    public var isCollapsed: Bool { data["collapsed"]?.boolValue ?? false }

    /// Sub-canvas a wormhole leads to.
    public var targetCanvasId: String? { data["targetCanvasId"]?.stringValue }

    public var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// Size of a collapsed group's card (`CanvasGroup.tsx` in the web client).
    public static let collapsedGroupSize = CGSize(width: 220, height: 64)

    /// Points of a drawn node (pen, line, arrow), relative to the node's origin.
    public var relativePoints: [CGPoint] {
        guard case .array(let raw)? = data["points"] else { return [] }
        let nums = raw.compactMap(\.doubleValue)
        return stride(from: 0, to: nums.count - 1, by: 2).map { CGPoint(x: nums[$0], y: nums[$0 + 1]) }
    }

    /// The area the node really covers, in world coordinates. The web client stores pen strokes
    /// with width and height 0, and lines and arrows with points that may run up or left of the
    /// origin, so `frame` is not enough for hit-testing, selection or fitting; a collapsed
    /// group is its small card.
    public var bounds: CGRect {
        if type == .group, isCollapsed {
            return CGRect(origin: CGPoint(x: x, y: y), size: Self.collapsedGroupSize)
        }
        guard [.freehand, .line, .arrow].contains(type) else { return frame }
        let points = relativePoints
        guard let first = points.first else { return frame }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: x + minX, y: y + minY, width: maxX - minX, height: maxY - minY)
    }

    /// Whether the node passes the canvas filters, like `nodeMatchesFilter` in the web client:
    /// groups and wormholes always pass; the text is matched against what the node says.
    public func matches(type filter: Kind?, query: String) -> Bool {
        if type == .group || type == .wormhole { return true }
        if let filter, type != filter { return false }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let keys = ["text", "label", "prompt", "url", "filename", "originalName", "description"]
        let haystack = (keys.compactMap { data[$0]?.stringValue } + [type.rawValue]).joined(separator: " ").lowercased()
        return haystack.contains(q)
    }
}
