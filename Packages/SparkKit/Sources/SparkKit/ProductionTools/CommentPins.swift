import Foundation
import CoreGraphics

// MARK: - Canvas comment pins (§20)

/// What a pin's comments are attached to on the server (`asset`, `shot` or `scene`).
public struct CommentTarget: Sendable, Hashable {
    public var type: String
    public var id: String
    public init(type: String, id: String) { self.type = type; self.id = id }
    public static func asset(_ id: String) -> CommentTarget { .init(type: "asset", id: id) }
    public static func scene(_ id: String) -> CommentTarget { .init(type: "scene", id: id) }
    public static func shot(_ id: String) -> CommentTarget { .init(type: "shot", id: id) }
}

/// One pin on the canvas: a thread whose root comment has `pinX`/`pinY` in canvas world
/// coordinates (the same space as node `x`/`y`, so pins survive pan and zoom).
public struct CommentPin: Sendable, Identifiable, Hashable {
    public var target: CommentTarget
    public var thread: CommentThread
    public var id: String { thread.id }
    public var position: CGPoint { CGPoint(x: thread.root.pinX ?? 0, y: thread.root.pinY ?? 0) }
    public var resolved: Bool { thread.root.resolved }
    /// Root plus replies.
    public var count: Int { 1 + thread.replies.count }

    public init(target: CommentTarget, thread: CommentThread) { self.target = target; self.thread = thread }

    /// Threads of `comments` whose root has a pin position.
    public static func pins(from comments: [CommentEntry], target: CommentTarget) -> [CommentPin] {
        CommentThread.build(comments)
            .filter { $0.root.pinX != nil && $0.root.pinY != nil }
            .map { CommentPin(target: target, thread: $0) }
    }
}

/// A `comment:*` event from `/ws/events`.
public enum CommentEvent: Sendable, Equatable {
    case created(CommentEntry)
    case updated(CommentEntry)
    /// Resolved or re-opened; see `resolved` on the entry.
    case resolved(CommentEntry)
    /// The comment and, for a thread root, its replies.
    case deleted(ids: [String], target: CommentTarget)

    /// What the comment is attached to.
    public var target: CommentTarget {
        switch self {
        case .created(let c), .updated(let c), .resolved(let c): CommentTarget(type: c.targetType, id: c.targetId)
        case .deleted(_, let target): target
        }
    }

    static func decode(type: String, data: Data) -> CommentEvent? {
        struct Envelope<T: Decodable>: Decodable { let payload: T }
        struct Changed: Decodable { let comment: CommentEntry }
        struct Deleted: Decodable { let id: String; let targetType: String; let targetId: String; let deletedIds: [String]? }
        if type == "comment:deleted" {
            guard let p = (try? APIClient.decoder.decode(Envelope<Deleted>.self, from: data))?.payload else { return nil }
            return .deleted(ids: p.deletedIds ?? [p.id], target: CommentTarget(type: p.targetType, id: p.targetId))
        }
        guard let comment = (try? APIClient.decoder.decode(Envelope<Changed>.self, from: data))?.payload.comment else { return nil }
        switch type {
        case "comment:created": return .created(comment)
        case "comment:updated": return .updated(comment)
        case "comment:resolved": return .resolved(comment)
        default: return nil
        }
    }
}

public extension CommentPin {
    /// `pins` (newest first) after a live event. Only threads on `targets` are added;
    /// comments without a pin position, and replies to threads that aren't shown, are ignored.
    static func applying(_ event: CommentEvent, to pins: [CommentPin], targets: Set<CommentTarget>) -> [CommentPin] {
        var pins = pins
        switch event {
        case .created(let comment):
            if let parentId = comment.parentId {
                guard let i = pins.firstIndex(where: { $0.id == parentId }),
                      !pins[i].thread.replies.contains(where: { $0.id == comment.id }) else { return pins }
                pins[i].thread.replies.append(comment)
                pins[i].thread.replies.sort { $0.createdAt < $1.createdAt }
            } else {
                guard comment.pinX != nil, comment.pinY != nil, targets.contains(event.target),
                      !pins.contains(where: { $0.id == comment.id }) else { return pins }
                pins.append(CommentPin(target: event.target, thread: CommentThread(root: comment, replies: [])))
                pins.sort { $0.thread.root.createdAt > $1.thread.root.createdAt }
            }
        case .updated(let comment), .resolved(let comment):
            for i in pins.indices {
                if pins[i].thread.root.id == comment.id {
                    pins[i].thread.root = merged(comment, over: pins[i].thread.root)
                } else if let r = pins[i].thread.replies.firstIndex(where: { $0.id == comment.id }) {
                    pins[i].thread.replies[r] = merged(comment, over: pins[i].thread.replies[r])
                }
            }
        case .deleted(let ids, _):
            let gone = Set(ids)
            pins.removeAll { gone.contains($0.id) }
            for i in pins.indices { pins[i].thread.replies.removeAll { gone.contains($0.id) } }
        }
        return pins
    }

    /// Events may come without the author (the server only joins it when it has to).
    private static func merged(_ new: CommentEntry, over old: CommentEntry) -> CommentEntry {
        var result = new
        if result.user == nil { result.user = old.user }
        return result
    }
}

/// Pins drawn as one marker because they are close together at the current zoom.
public struct CommentPinCluster: Sendable, Identifiable, Hashable {
    public var pins: [CommentPin]
    /// World position of the first (newest) pin, where the marker is drawn.
    public var position: CGPoint
    public var id: String { pins.map(\.id).joined(separator: "+") }
    /// Comments in all threads (the badge, shown as "9+" above nine).
    public var count: Int { pins.reduce(0) { $0 + $1.count } }
    public var allResolved: Bool { pins.allSatisfy(\.resolved) }

    public var badge: String { count > 9 ? "9+" : "\(count)" }

    /// Greedy grouping: a pin joins the first cluster whose anchor is within `radius` view
    /// points (`radius / zoom` in world units). Input order is kept, so pass newest first.
    public static func group(_ pins: [CommentPin], radius: CGFloat, zoom: CGFloat) -> [CommentPinCluster] {
        let r = radius / max(zoom, 0.0001)
        var clusters: [CommentPinCluster] = []
        for pin in pins {
            let p = pin.position
            if let i = clusters.firstIndex(where: { hypot($0.position.x - p.x, $0.position.y - p.y) <= r }) {
                clusters[i].pins.append(pin)
            } else {
                clusters.append(CommentPinCluster(pins: [pin], position: p))
            }
        }
        return clusters
    }
}

public extension APIClient {
    /// A top-level comment with a canvas position (or a reply when `parentId` is set).
    /// Send `workspaceId` so replies and @mentions create notifications.
    func addPinnedComment(target: CommentTarget, content: String, pinX: Double?, pinY: Double?,
                          parentId: String? = nil, workspaceId: String?) async throws -> CommentEntry {
        struct Body: Encodable {
            let targetType: String; let targetId: String; let content: String
            let parentId: String?; let pinX: Double?; let pinY: Double?; let workspaceId: String?
        }
        return try await post("/api/comments", Body(targetType: target.type, targetId: target.id,
                                                    content: String(content.prefix(5000)), parentId: parentId,
                                                    pinX: pinX, pinY: pinY, workspaceId: workspaceId))
    }

    /// Author only.
    func editComment(_ id: String, content: String) async throws {
        struct Body: Encodable { let content: String }
        let _: JSONValue = try await patch("/api/comments/\(id)", Body(content: String(content.prefix(5000))))
    }

    func commentPins(for target: CommentTarget) async throws -> [CommentPin] {
        CommentPin.pins(from: try await comments(targetType: target.type, targetId: target.id), target: target)
    }
}

public extension CommentPin {
    /// What one reading of the pins found: the pins, newest first, and how many targets the
    /// server did not answer for.
    struct Reading: Sendable, Equatable {
        public var pins: [CommentPin]
        public var failures: Int
    }

    /// Every pin of `targets`, read at once and returned when all have answered: what the
    /// overlay's Uppdatera kommentarer shows, and what an agent's `commands.run refreshComments`
    /// waits for before it answers.
    static func read(_ targets: [CommentTarget], api: APIClient) async -> Reading {
        var all: [CommentPin] = []
        var failures = 0
        await withTaskGroup(of: [CommentPin]?.self) { group in
            for target in targets {
                group.addTask { try? await api.commentPins(for: target) }
            }
            for await result in group {
                if let result { all += result } else { failures += 1 }
            }
        }
        return Reading(pins: all.sorted { $0.thread.root.createdAt > $1.thread.root.createdAt }, failures: failures)
    }
}
