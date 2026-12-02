import Foundation
import CoreGraphics

// Editing commands of the canvas beyond add / move / remove: groups, stacking order,
// wormholes, drawing, snapping and automatic layout. They mirror `canvasStore.ts` and
// `InfiniteCanvas.tsx` in the web client, so both clients read each other's boards.

// MARK: - Groups

public extension CanvasModel {
    /// Direct and indirect children of a group (nodes whose `groupId` leads to it).
    func children(of groupId: String) -> [CanvasNode] {
        var result: [CanvasNode] = []
        var queue = [groupId]
        var seen: Set<String> = [groupId]
        while let parent = queue.popLast() {
            for node in allNodes where node.groupId == parent && !seen.contains(node.id) {
                seen.insert(node.id)
                result.append(node)
                if node.type == .group { queue.append(node.id) }
            }
        }
        return result
    }

    /// `ids` plus the children of every group among them.
    func withGroupChildren(_ ids: Set<String>) -> Set<String> {
        var all = ids
        for id in ids where nodesByID[id]?.type == .group {
            all.formUnion(children(of: id).map(\.id))
        }
        return all
    }

    /// The selected groups, or the groups the selected nodes belong to.
    var selectedGroups: [CanvasNode] {
        let selected = selection.compactMap { nodesByID[$0] }
        let groups = selected.filter { $0.type == .group }
        if !groups.isEmpty { return groups }
        return Set(selected.compactMap(\.groupId)).compactMap { nodesByID[$0] }.filter { $0.type == .group }
    }

    var canGroupSelection: Bool {
        selection.compactMap { nodesByID[$0] }.contains { !$0.locked && $0.type != .wormhole }
    }

    /// Puts the selected nodes in a new group framed around them, and selects the group.
    /// The frame goes behind everything else so it never covers what it surrounds.
    @discardableResult
    func groupSelection(label: String? = nil) -> CanvasNode? {
        let label = label ?? L("canvasNode.default.group")
        let members = selection.compactMap { nodesByID[$0] }.filter { $0.type != .wormhole }
        guard let first = members.first else { return nil }
        let box = members.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }.insetBy(dx: -10, dy: -10)
        let lowest = (visibleNodes.map(\.zIndex).min() ?? 0) - 1
        var group = CanvasNode(id: "group-\(Self.newSuffix())", type: .group,
                               x: box.minX, y: box.minY, width: box.width, height: box.height,
                               zIndex: min(lowest, -1), data: ["collapsed": .bool(false), "label": .string(label)])
        if let currentCanvasId { group.data["canvasId"] = .string(currentCanvasId) }
        let grouped = members.map { node -> CanvasNode in
            var n = node
            n.groupId = group.id
            return n
        }
        beginGesture(.group)
        commit(grouped + [group])
        endGesture()
        selection = [group.id]
        return group
    }

    /// Dissolves the selected groups (their children stay where they are). With no group
    /// selected, takes the selected nodes out of their groups.
    func ungroupSelection() {
        let selected = selection.compactMap { nodesByID[$0] }
        let groups = Set(selected.filter { $0.type == .group && !$0.locked }.map(\.id))
        beginGesture(groups.isEmpty ? .leaveGroup : .ungroup)
        defer { endGesture() }
        if groups.isEmpty {
            commit(selected.filter { $0.groupId != nil }.map { node in
                var n = node
                n.groupId = nil
                return n
            })
            return
        }
        let freed = allNodes.filter { $0.groupId.map(groups.contains) == true }.map { node -> CanvasNode in
            var n = node
            n.groupId = nil
            return n
        }
        commit(freed)
        // `remove` skips locked nodes; these are unlocked.
        remove(groups)
        selection = Set(freed.map(\.id)).filter { nodesByID[$0]?.canvasId == currentCanvasId }
    }

    /// Collapses a group to a card that hides its children, or opens it again. The open size
    /// is remembered the way the web client does (`_expandedWidth` / `_expandedHeight`); on
    /// opening, the frame is fitted around the children again in case they moved.
    func toggleCollapse(_ groupId: String) {
        guard var group = nodesByID[groupId], group.type == .group else { return }
        if !group.isCollapsed {
            group.data["collapsed"] = .bool(true)
            group.data["_expandedWidth"] = .number(group.width)
            group.data["_expandedHeight"] = .number(group.height)
            // Hidden children can't stay selected.
            selection.subtract(children(of: groupId).map(\.id))
        } else {
            let kids = children(of: groupId).filter { $0.groupId == groupId }
            if let first = kids.first {
                let box = kids.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }.insetBy(dx: -10, dy: -10)
                group.x = box.minX
                group.y = box.minY
                group.width = box.width
                group.height = box.height
            } else {
                group.width = group.data["_expandedWidth"]?.doubleValue ?? group.width
                group.height = group.data["_expandedHeight"]?.doubleValue ?? group.height
            }
            group.data["collapsed"] = .bool(false)
            group.data["_expandedWidth"] = nil
            group.data["_expandedHeight"] = nil
        }
        // How the frame is shown, not what it is: saved and shared, but never an undo step
        // (post 20; `viewStateKeys`). Opening it fits the frame around its children,
        // which is not a step either.
        commitWithoutHistory([group])
    }

    /// "3 bilder, 1 lapp" for a collapsed group's card.
    func groupSummary(_ groupId: String) -> String {
        let kids = children(of: groupId)
        guard !kids.isEmpty else { return L("canvasNode.group.empty") }
        // One whole text per kind ("3 bilder"), side by side as on a label, not a sentence.
        return CanvasNode.Kind.allCases.compactMap { kind in
            let n = kids.count { $0.type == kind }
            return n > 0 ? kind.count(n) : nil
        }.joined(separator: ", ")
    }

    /// After a drag: a node dropped inside an open group joins it, one dragged out of its
    /// group leaves it. So a frame keeps what was put in it when the frame is moved.
    func regroupAfterMove(_ ids: Set<String>) {
        let frames = visibleNodes.filter { $0.type == .group && !$0.isCollapsed && !ids.contains($0.id) }
        var changed: [CanvasNode] = []
        for id in ids {
            guard let node = nodesByID[id], node.type != .group, node.type != .wormhole, !node.locked else { continue }
            // Moved along with its own group: nothing to decide.
            if let groupId = node.groupId, ids.contains(groupId) { continue }
            let centre = CGPoint(x: node.bounds.midX, y: node.bounds.midY)
            let home = frames.filter { $0.frame.contains(centre) }
                .min { $0.width * $0.height < $1.width * $1.height }?.id
            // A group on another canvas or one that no longer exists is left alone unless
            // the node landed in a frame here.
            if home == nil, let groupId = node.groupId, !frames.contains(where: { $0.id == groupId }),
               nodesByID[groupId] != nil { continue }
            if home != node.groupId {
                var n = node
                n.groupId = home
                changed.append(n)
            }
        }
        commit(changed, step: .move)
    }

    private static func newSuffix() -> String {
        String(UUID().uuidString.lowercased().prefix(8))
    }
}

public extension CanvasNode.Kind {
    /// The type's name as a filter choice: "Bilder" / "Images".
    var pluralTitle: String {
        switch self {
        case .image: L("canvasKind.plural.image")
        case .video: L("canvasKind.plural.video")
        case .stickyNote: L("canvasKind.plural.stickyNote")
        case .textLabel: L("canvasKind.plural.textLabel")
        case .group: L("canvasKind.plural.group")
        case .freehand: L("canvasKind.plural.freehand")
        case .arrow: L("canvasKind.plural.arrow")
        case .shape: L("canvasKind.plural.shape")
        case .line: L("canvasKind.plural.line")
        case .wormhole: L("canvasKind.plural.wormhole")
        case .audio: L("canvasKind.plural.audio")
        }
    }

    /// A count of the type: "3 bilder" / "3 images", "1 lapp" / "1 sticky note".
    func count(_ n: Int) -> String {
        switch self {
        case .image: L("canvasKind.count.image", count: n)
        case .video: L("canvasKind.count.video", count: n)
        case .stickyNote: L("canvasKind.count.stickyNote", count: n)
        case .textLabel: L("canvasKind.count.textLabel", count: n)
        case .group: L("canvasKind.count.group", count: n)
        case .freehand: L("canvasKind.count.freehand", count: n)
        case .arrow: L("canvasKind.count.arrow", count: n)
        case .shape: L("canvasKind.count.shape", count: n)
        case .line: L("canvasKind.count.line", count: n)
        case .wormhole: L("canvasKind.count.wormhole", count: n)
        case .audio: L("canvasKind.count.audio", count: n)
        }
    }
}

// MARK: - Duplicate and stacking order

public extension CanvasModel {
    /// Copies the given nodes (a group with its children) 20 points down and to the right,
    /// on top of everything, and selects the copies.
    @discardableResult
    func duplicate(_ ids: Set<String>) -> [CanvasNode] {
        let sources = withGroupChildren(ids).compactMap { nodesByID[$0] }.sorted { ($0.zIndex, $0.id) < ($1.zIndex, $1.id) }
        guard !sources.isEmpty else { return [] }
        var newIDs: [String: String] = [:]
        for node in sources {
            newIDs[node.id] = "\(node.type.rawValue)-\(UUID().uuidString.lowercased().prefix(12))"
        }
        var top = allNodes.map(\.zIndex).max() ?? 0
        let copies = sources.map { node -> CanvasNode in
            var copy = node
            copy.id = newIDs[node.id]!
            copy.x += 20
            copy.y += 20
            copy.locked = false
            // Inside the copied group, or still in the original's group.
            copy.groupId = node.groupId.map { newIDs[$0] ?? $0 }
            // (A copied wormhole is a second door to the same sub-canvas.)
            top += 1
            copy.zIndex = top
            return copy
        }
        beginGesture(.duplicate)
        commit(copies)
        endGesture()
        selection = Set(ids.compactMap { newIDs[$0] })
        return copies
    }

    /// One step up in the stacking order: past the nearest thing above.
    func bringForward(_ ids: Set<String>) { step(ids, up: true) }
    /// One step down in the stacking order: behind the nearest thing below.
    func sendBackward(_ ids: Set<String>) { step(ids, up: false) }

    private func step(_ ids: Set<String>, up: Bool) {
        // Wormholes always lie at the bottom; they have no order to change.
        var order = visibleNodes.filter { $0.type != .wormhole }
        let indices = order.indices.filter { ids.contains(order[$0].id) && !order[$0].locked }
        guard !indices.isEmpty else { return }
        var moved = false
        for i in (up ? indices.reversed() : indices) {
            let j = up ? i + 1 : i - 1
            guard order.indices.contains(j), !ids.contains(order[j].id) else { continue }
            order.swapAt(i, j)
            moved = true
        }
        guard moved else { return }
        // Hand the same z values out in the new order, pushed apart where two were equal
        // (equal values would leave the order to the ids, and the step would not show).
        let before = visibleNodes.filter { $0.type != .wormhole }.map(\.zIndex)
        var changed: [CanvasNode] = []
        var last = -Double.infinity
        for (index, var node) in order.enumerated() {
            let z = max(before[index], last + 1)
            last = z
            if node.zIndex != z {
                node.zIndex = z
                changed.append(node)
            }
        }
        beginGesture(up ? .bringForward : .sendBackward)
        commit(changed)
        endGesture()
    }

    /// Behind everything else on the current canvas.
    func sendToBack(_ ids: Set<String>) {
        let targets = ids.compactMap { nodesByID[$0] }.filter { !$0.locked }.sorted { ($0.zIndex, $0.id) < ($1.zIndex, $1.id) }
        guard !targets.isEmpty else { return }
        let others = visibleNodes.filter { !ids.contains($0.id) }.map(\.zIndex).min() ?? 0
        var z = min(others, 0) - Double(targets.count)
        let lowered = targets.map { node -> CanvasNode in
            var n = node
            n.zIndex = z
            z += 1
            return n
        }
        beginGesture(.sendToBack)
        commit(lowered)
        endGesture()
    }

    /// Locks the nodes, or unlocks them if all are locked already (⌘L in the web client).
    func toggleLock(_ ids: Set<String>) {
        let nodes = ids.compactMap { nodesByID[$0] }
        guard !nodes.isEmpty else { return }
        let lock = !nodes.allSatisfy(\.locked)
        beginGesture(lock ? .lock : .unlock)
        commit(nodes.map { node in
            var n = node
            n.locked = lock
            return n
        })
        endGesture()
    }
}

// MARK: - Wormholes

public extension CanvasModel {
    /// The wormhole on the current canvas whose circle contains a world point.
    func wormhole(at world: CGPoint, excluding ids: Set<String> = []) -> CanvasNode? {
        visibleNodes.last { node in
            guard node.type == .wormhole, !ids.contains(node.id), node.targetCanvasId != nil else { return false }
            let dx = world.x - node.frame.midX, dy = world.y - node.frame.midY
            return (dx * dx + dy * dy).squareRoot() <= node.width / 2
        }
    }

    /// A new wormhole to a new, empty sub-canvas, centred on `centre`.
    @discardableResult
    func addWormhole(centredAt centre: CGPoint, label: String? = nil) -> CanvasNode {
        let label = label ?? L("canvasNode.default.portal")
        let stamp = Self.stamp()
        let node = CanvasNode(id: "wormhole-\(stamp)", type: .wormhole,
                              x: centre.x - 60, y: centre.y - 60, width: 120, height: 120,
                              data: ["targetCanvasId": .string("canvas-\(stamp)"), "label": .string(label),
                                     "color": .string(CanvasNode.defaultPortalColor)])
        add(node)
        selection = [node.id]
        return nodesByID[node.id] ?? node
    }

    /// Moves the given nodes into a new sub-canvas and leaves a wormhole to it where they
    /// were ("Create Wormhole from Selection" in the web client).
    @discardableResult
    func createWormhole(from ids: Set<String>) -> CanvasNode? {
        let nodes = ids.compactMap { nodesByID[$0] }.filter { $0.type != .wormhole && !$0.locked }
        guard !nodes.isEmpty else { return nil }
        let cx = nodes.map(\.bounds.midX).reduce(0, +) / Double(nodes.count)
        let cy = nodes.map(\.bounds.midY).reduce(0, +) / Double(nodes.count)
        beginGesture(.portalFromSelection)
        defer { endGesture() }
        let hole = addWormhole(centredAt: CGPoint(x: cx, y: cy),
                               label: L("canvas.portal.label", count: nodes.count))
        if let target = hole.targetCanvasId { moveNodes(Set(nodes.map(\.id)), toCanvas: target) }
        selection = [hole.id]
        return hole
    }

    /// Moves nodes (groups with their children) to another (sub-)canvas, keeping their
    /// positions; `nil` is the root canvas.
    func moveNodes(_ ids: Set<String>, toCanvas canvasId: String?) {
        let moved = withGroupChildren(ids).compactMap { nodesByID[$0] }.filter { !$0.locked && $0.canvasId != canvasId }
            .map { node -> CanvasNode in
                var n = node
                n.data["canvasId"] = canvasId.map { .string($0) }
                // A group that stays behind no longer holds it.
                if let groupId = n.groupId, !ids.contains(groupId), nodesByID[groupId]?.canvasId != canvasId { n.groupId = nil }
                return n
            }
        beginGesture(.moveToCanvas)
        commit(moved)
        endGesture()
        selection.subtract(moved.filter { $0.canvasId != currentCanvasId }.map(\.id))
    }

    /// Nodes released over a wormhole go into its sub-canvas, arranged as they were with
    /// their top-left corner at (100, 100) (the web client's drop position). Returns the
    /// wormhole they went into.
    @discardableResult
    func dropIntoWormhole(_ ids: Set<String>, at world: CGPoint) -> CanvasNode? {
        guard let hole = wormhole(at: world, excluding: ids), let target = hole.targetCanvasId else { return nil }
        let all = withGroupChildren(ids).compactMap { nodesByID[$0] }.filter { $0.type != .wormhole && !$0.locked }
        guard let first = all.first else { return nil }
        let box = all.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
        let moved = all.map { node -> CanvasNode in
            var n = node
            n.x += 100 - box.minX
            n.y += 100 - box.minY
            n.data["canvasId"] = .string(target)
            if let groupId = n.groupId, !all.contains(where: { $0.id == groupId }) { n.groupId = nil }
            return n
        }
        commit(moved, step: .moveToCanvas)
        selection.subtract(moved.map(\.id))
        return hole
    }

    private static func stamp() -> String {
        "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.lowercased().prefix(4))"
    }
}

// MARK: - Snapping, drawing, layout, annotations

public extension CanvasModel {
    /// Snaps the nodes' top-left corners to the grid (groups take their children along), as
    /// ONE undo step "Fäst mot rutnät" (inside a drag: part of the drag's step).
    func snapNodesToGrid(_ ids: Set<String>) {
        let size = Self.gridSize
        beginGesture(.snapToGrid)
        defer { endGesture() }
        for id in ids {
            guard let node = nodesByID[id], !node.locked else { continue }
            if let groupId = node.groupId, ids.contains(groupId) { continue }   // follows its group
            let dx = (node.x / size).rounded() * size - node.x
            let dy = (node.y / size).rounded() * size - node.y
            if dx != 0 || dy != 0 { move([id], by: CGSize(width: dx, height: dy)) }
        }
    }

    /// Adds what a drawing tool made between `start` and `end` (for the pen: along `points`,
    /// which are relative to `start`). Returns nil when it is too small to be anything.
    @discardableResult
    func addDrawing(_ tool: Tool, from start: CGPoint, to end: CGPoint, points: [CGPoint] = []) -> CanvasNode? {
        guard let node = CanvasDrawing.node(tool: tool, from: start, to: end, points: points,
                                            color: drawingColor, strokeWidth: drawingStrokeWidth) else { return nil }
        add(node, step: .draw(tool))
        return nodesByID[node.id]
    }

    /// Nodes an automatic layout would arrange: the selection when two or more are selected,
    /// otherwise everything on the canvas. Groups, wormholes and locked nodes stay put.
    var layoutCandidates: [CanvasNode] {
        let source = selection.count >= 2 ? visibleNodes.filter { selection.contains($0.id) } : visibleNodes
        return source.filter { $0.type != .group && $0.type != .wormhole && !$0.locked }
            .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
    }

    /// Arranges `layoutCandidates` as one undoable step, then fits the open groups around
    /// their children again.
    func applyLayout(_ layout: CanvasLayout) {
        let nodes = layoutCandidates
        guard !nodes.isEmpty else { return }
        // Laid out by what they cover: drawings keep their points relative to (x, y) and have
        // no size of their own, so their frame would say 0 × 0 and they would land on top of
        // their neighbours.
        let targets = layout.positions(for: nodes.map { CanvasLayout.Item(id: $0.id, frame: $0.bounds, type: $0.type.rawValue) })
        var moved: [CanvasNode] = []
        for node in nodes {
            guard let target = targets[node.id] else { continue }
            let p = CGPoint(x: target.x + (node.x - node.bounds.minX), y: target.y + (node.y - node.bounds.minY))
            guard p.x != node.x || p.y != node.y else { continue }
            var n = node
            n.x = p.x
            n.y = p.y
            moved.append(n)
        }
        beginGesture(.arrange)
        commit(moved)
        refitGroups(Set(moved.compactMap(\.groupId)))
        endGesture()
    }

    /// Fits open groups around their direct children.
    func refitGroups(_ groupIds: Set<String>) {
        var refitted: [CanvasNode] = []
        for id in groupIds {
            guard var group = nodesByID[id], group.type == .group, !group.isCollapsed, !group.locked else { continue }
            let kids = allNodes.filter { $0.groupId == id }
            guard let first = kids.first else { continue }
            let box = kids.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }.insetBy(dx: -10, dy: -10)
            group.x = box.minX
            group.y = box.minY
            group.width = box.width
            group.height = box.height
            refitted.append(group)
        }
        commit(refitted)
    }

    /// An AI description arrived for an image (`asset:analyzed`): written to every node that
    /// shows that image, as the web client does. Not an undo step. Returns the nodes changed.
    @discardableResult
    func annotate(imageURL: String, description: String, keywords: [String]) -> Int {
        let words = JSONValue.array(keywords.map { .string($0) })
        let changed = allNodes.filter { $0.url == imageURL }.compactMap { node -> CanvasNode? in
            guard node.data["aiDescription"]?.stringValue != description || node.data["aiKeywords"] != words else { return nil }
            var n = node
            n.data["aiDescription"] = .string(description)
            n.data["aiKeywords"] = words
            return n
        }
        commitWithoutHistory(changed)
        return changed.count
    }
}

/// Builds the nodes the drawing tools make, in the web client's format
/// (`useCanvasDrawing.ts`): pen → `freehand` with points relative to the start and no size,
/// arrow / line → points `[0, 0, dx, dy]`, rectangle / ellipse → `shape` with `shapeType`.
public enum CanvasDrawing {
    public static let defaultColor = "#000000"
    /// The web client's eight drawing colours.
    public static let colors = ["#000000", "#ffffff", "#ef4444", "#3b82f6", "#22c55e", "#eab308", "#a855f7", "#f97316"]
    /// Thin, medium, thick.
    public static let strokeWidths: [Double] = [2, 4, 8]

    public static func node(tool: CanvasModel.Tool, from start: CGPoint, to end: CGPoint, points: [CGPoint] = [],
                            color: String, strokeWidth: Double) -> CanvasNode? {
        let dx = end.x - start.x, dy = end.y - start.y
        let big = abs(dx) > 2 || abs(dy) > 2
        let id = "\(tool.rawValue)-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.lowercased().prefix(4))"
        var data: [String: JSONValue] = ["strokeColor": .string(color), "strokeWidth": .number(strokeWidth)]
        switch tool {
        case .select, .pan:
            return nil
        case .pen:
            guard points.count > 1 else { return nil }
            data["points"] = .array(points.flatMap { [JSONValue.number($0.x), .number($0.y)] })
            return CanvasNode(id: id, type: .freehand, x: start.x, y: start.y, width: 0, height: 0, data: data)
        case .arrow:
            guard big else { return nil }
            data["points"] = .array([0, 0, dx, dy].map { .number($0) })
            data["headSize"] = .number(max(8, strokeWidth * 3))
            return CanvasNode(id: id, type: .arrow, x: start.x, y: start.y, width: abs(dx), height: abs(dy), data: data)
        case .line:
            guard big else { return nil }
            data["points"] = .array([0, 0, dx, dy].map { .number($0) })
            data["dashed"] = .bool(false)
            return CanvasNode(id: id, type: .line, x: start.x, y: start.y, width: abs(dx), height: abs(dy), data: data)
        case .rectangle, .ellipse:
            guard big else { return nil }
            data["shapeType"] = .string(tool.rawValue)
            data["fillColor"] = .string("transparent")
            return CanvasNode(id: id, type: .shape, x: min(start.x, end.x), y: min(start.y, end.y),
                              width: abs(dx), height: abs(dy), data: data)
        }
    }
}

/// The web client's eight automatic layouts (`lib/layoutEngine.ts`), as pure functions: each
/// arranges the items around the centre of where they were.
public enum CanvasLayout: String, CaseIterable, Sendable, Identifiable {
    case grid, row, column, circle, storyboard, cluster, scatter, timeline

    public var id: String { rawValue }

    public struct Item: Sendable, Hashable {
        public var id: String
        public var frame: CGRect
        public var type: String

        public init(id: String, frame: CGRect, type: String = "image") {
            self.id = id
            self.frame = frame
            self.type = type
        }
    }

    public var title: String {
        switch self {
        case .grid: L("canvasLayout.grid")
        case .row: L("canvasLayout.row")
        case .column: L("canvasLayout.column")
        case .circle: L("canvasLayout.circle")
        case .storyboard: L("canvasLayout.storyboard")
        case .cluster: L("canvasLayout.cluster")
        case .scatter: L("canvasLayout.scatter")
        case .timeline: L("canvasLayout.timeline")
        }
    }

    public var icon: String {
        switch self {
        case .grid: "square.grid.3x3"
        case .row: "rectangle.split.3x1"
        case .column: "rectangle.split.1x2"
        case .circle: "circle.dashed"
        case .storyboard: "rectangle.grid.2x2"
        case .cluster: "square.on.square.squareshape.controlhandles"
        case .scatter: "sparkles"
        case .timeline: "arrow.right.to.line"
        }
    }

    /// New top-left corner per item id.
    public func positions(for items: [Item]) -> [String: CGPoint] {
        guard !items.isEmpty else { return [:] }
        let n = Double(items.count)
        let cx = items.map(\.frame.midX).reduce(0, +) / n
        let cy = items.map(\.frame.midY).reduce(0, +) / n
        let maxW = items.map(\.frame.width).max() ?? 0
        let maxH = items.map(\.frame.height).max() ?? 0
        var result: [String: CGPoint] = [:]

        func cells(_ list: [Item], cols: Int, gap: Double, extraRowGap: Double = 0, centre: CGPoint) {
            let w = list.map(\.frame.width).max() ?? 0, h = list.map(\.frame.height).max() ?? 0
            let cellW = w + gap, cellH = h + gap + extraRowGap
            let rows = Int((Double(list.count) / Double(cols)).rounded(.up))
            let startX = centre.x - (Double(cols) * cellW - gap) / 2
            let startY = centre.y - (Double(rows) * cellH - gap) / 2
            for (i, item) in list.enumerated() {
                result[item.id] = CGPoint(x: startX + Double(i % cols) * cellW + (w - item.frame.width) / 2,
                                          y: startY + Double(i / cols) * cellH + (h - item.frame.height) / 2)
            }
        }

        switch self {
        case .grid:
            cells(items, cols: Int(n.squareRoot().rounded(.up)), gap: 40, centre: CGPoint(x: cx, y: cy))
        case .storyboard:
            let cols = min(max(3, Int((n / 2).rounded(.up))), 5)
            cells(items, cols: cols, gap: 30, extraRowGap: 40, centre: CGPoint(x: cx, y: cy))
        case .row:
            let gap = 40.0
            var x = cx - (items.map(\.frame.width).reduce(0, +) + gap * (n - 1)) / 2
            for item in items {
                result[item.id] = CGPoint(x: x, y: cy - item.frame.height / 2 + (maxH - item.frame.height) / 2)
                x += item.frame.width + gap
            }
        case .column:
            let gap = 30.0
            var y = cy - (items.map(\.frame.height).reduce(0, +) + gap * (n - 1)) / 2
            for item in items {
                result[item.id] = CGPoint(x: cx - item.frame.width / 2 + (maxW - item.frame.width) / 2, y: y)
                y += item.frame.height + gap
            }
        case .circle:
            guard items.count > 1 else { return [items[0].id: items[0].frame.origin] }
            let maxDim = max(maxW, maxH)
            let r = max(n * (maxDim + 30) / (2 * .pi), 150)
            for (i, item) in items.enumerated() {
                let angle = -Double.pi / 2 + Double(i) * 2 * .pi / n
                result[item.id] = CGPoint(x: cx + r * cos(angle) - item.frame.width / 2,
                                          y: cy + r * sin(angle) - item.frame.height / 2)
            }
        case .cluster:
            let gap = 40.0, clusterGap = 100.0
            var order: [String] = []
            var groups: [String: [Item]] = [:]
            for item in items {
                if groups[item.type] == nil { order.append(item.type) }
                groups[item.type, default: []].append(item)
            }
            let widths = order.map { type -> Double in
                let list = groups[type]!
                let cols = Double(Int(Double(list.count).squareRoot().rounded(.up)))
                return cols * ((list.map(\.frame.width).max() ?? 0) + gap) - gap
            }
            var x = cx - (widths.reduce(0, +) + clusterGap * Double(order.count - 1)) / 2
            for (i, type) in order.enumerated() {
                let list = groups[type]!
                cells(list, cols: Int(Double(list.count).squareRoot().rounded(.up)), gap: gap,
                      centre: CGPoint(x: x + widths[i] / 2, y: cy))
                x += widths[i] + clusterGap
            }
        case .scatter:
            let minSpacing = 60.0
            let maxDim = max(maxW, maxH)
            let half = max(n * (maxDim + minSpacing) * 1.5, 800) / 2
            // Seeded, so the same set of items always scatters the same way.
            var rng = Double(items.count * 7 + 42)
            func random() -> Double {
                rng = (rng * 16807).truncatingRemainder(dividingBy: 2147483647)
                return rng / 2147483647
            }
            var placed: [CGPoint] = []
            for item in items {
                var best = CGPoint.zero
                var bestDistance = -1.0
                for _ in 0..<30 {
                    let candidate = CGPoint(x: cx - half / 2 + random() * half, y: cy - half / 2 + random() * half)
                    if placed.isEmpty { best = candidate; break }
                    let distance = placed.map { hypot(candidate.x - $0.x, candidate.y - $0.y) }.min() ?? .infinity
                    if distance > bestDistance { bestDistance = distance; best = candidate }
                    if distance >= minSpacing + maxDim { break }
                }
                placed.append(best)
                result[item.id] = best
            }
        case .timeline:
            let gap = 60.0
            var x = cx - (items.map(\.frame.width).reduce(0, +) + gap * (n - 1)) / 2
            for (i, item) in items.enumerated() {
                result[item.id] = CGPoint(x: x, y: cy - item.frame.height / 2 + (i % 2 == 0 ? -20 : 20))
                x += item.frame.width + gap
            }
        }
        return result
    }
}

/// Maps between the board and a minimap that shows all of it plus the visible area.
public struct CanvasMinimap: Sendable, Hashable {
    /// World area the map shows.
    public let world: CGRect
    /// Map points per world point.
    public let scale: CGFloat
    /// Where `world.origin` lands in the map (the content is centred).
    public let offset: CGPoint

    /// Nil when there is nothing to show or no room to show it.
    public init?(content: CGRect?, viewport: CGRect, size: CGSize, padding: CGFloat = 6) {
        let world = (content.map { $0.union(viewport) } ?? viewport)
        guard world.width > 0, world.height > 0, size.width > padding * 2, size.height > padding * 2 else { return nil }
        self.world = world
        scale = min((size.width - padding * 2) / world.width, (size.height - padding * 2) / world.height)
        offset = CGPoint(x: (size.width - world.width * scale) / 2, y: (size.height - world.height * scale) / 2)
    }

    public func mapRect(_ rect: CGRect) -> CGRect {
        CGRect(x: offset.x + (rect.minX - world.minX) * scale, y: offset.y + (rect.minY - world.minY) * scale,
               width: rect.width * scale, height: rect.height * scale)
    }

    public func worldPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: world.minX + (p.x - offset.x) / scale, y: world.minY + (p.y - offset.y) / scale)
    }
}

public extension CanvasModel {
    /// The world area currently on screen.
    var visibleWorldRect: CGRect {
        CGRect(x: viewportOrigin.x, y: viewportOrigin.y, width: viewSize.width / zoom, height: viewSize.height / zoom)
    }

    /// Scrolls so that `world` is at the centre of the view (minimap click).
    func center(on world: CGPoint) {
        pan(byView: CGSize(width: (visibleCenter.x - world.x) * zoom, height: (visibleCenter.y - world.y) * zoom))
    }
}

public extension CanvasNode {
    /// The colour of a new portal, and of one that has none of its own: a fixed colour, the same
    /// on the light board and the dark one (it is stored in the node), so a middle orange of the
    /// accent's hue that stands out 3:1 from both (3.50:1 light, 4.62:1 dark; `ContrastRatioTests`).
    static let defaultPortalColor = "#C76800"
}
