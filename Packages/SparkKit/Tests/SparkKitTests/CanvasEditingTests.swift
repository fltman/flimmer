import Foundation
import CoreGraphics
import Testing
@testable import SparkKit

@MainActor
@Suite(.swedish) struct CanvasWormholeTests {
    func image(_ id: String, x: Double = 0, y: Double = 0, canvas: String? = nil, z: Double = 1) -> CanvasNode {
        var data: [String: JSONValue] = ["url": .string("/uploads/\(id).png")]
        if let canvas { data["canvasId"] = .string(canvas) }
        return CanvasNode(id: id, type: .image, x: x, y: y, width: 100, height: 100, zIndex: z, data: data)
    }

    func hole(_ id: String, to target: String, label: String, on canvas: String? = nil, x: Double = 500) -> CanvasNode {
        var data: [String: JSONValue] = ["targetCanvasId": .string(target), "label": .string(label)]
        if let canvas { data["canvasId"] = .string(canvas) }
        return CanvasNode(id: id, type: .wormhole, x: x, y: 500, width: 120, height: 120, data: data)
    }

    @Test func enteringShowsTheSubCanvasAndBackReturns() {
        let model = CanvasModel(nodes: [image("root"), hole("w", to: "c1", label: "Akt 1"), image("inner", canvas: "c1")])
        #expect(model.visibleNodes.map(\.id).sorted() == ["root", "w"])
        model.selection = ["root"]
        model.enterCanvas("c1")
        #expect(model.currentCanvasId == "c1")
        #expect(model.visibleNodes.map(\.id) == ["inner"])
        #expect(model.selection.isEmpty)
        #expect(model.breadcrumb.map(\.label) == ["Canvas", "Akt 1"])
        #expect(model.navigateBack())
        #expect(model.currentCanvasId == nil)
        #expect(!model.navigateBack())
    }

    @Test func nestedTrailAndLoopsPopBack() {
        let model = CanvasModel(nodes: [
            hole("w1", to: "a", label: "A"), hole("w2", to: "b", label: "B", on: "a"),
            hole("w3", to: "a", label: "Tillbaka till A", on: "b"),
        ])
        model.enterCanvas("a")
        model.enterCanvas("b")
        #expect(model.breadcrumb.map(\.canvasId) == [nil, "a", "b"])
        // A wormhole back to a canvas on the trail pops instead of nesting deeper.
        model.enterCanvas("a")
        #expect(model.breadcrumb.map(\.canvasId) == [nil, "a"])
        model.enterCanvas("b")
        model.navigateToRoot()
        #expect(model.currentCanvasId == nil && model.canvasStack.isEmpty)
    }

    @Test func eachCanvasKeepsItsViewport() {
        let model = CanvasModel(nodes: [hole("w", to: "c1", label: "X"), image("inner", x: 4000, y: 4000, canvas: "c1")])
        model.viewSize = CGSize(width: 800, height: 600)
        model.zoom = 2
        model.viewportOrigin = CGPoint(x: 300, y: 200)
        model.enterCanvas("c1")
        // First visit: fitted to the content, not left at the root's viewport.
        #expect(model.visibleWorldRect.contains(CGPoint(x: 4050, y: 4050)))
        model.enterCanvas(nil)
        #expect(model.zoom == 2 && model.viewportOrigin == CGPoint(x: 300, y: 200))
    }

    @Test func newNodesLandOnTheCurrentCanvas() {
        let model = CanvasModel(nodes: [hole("w", to: "c1", label: "X")])
        model.enterCanvas("c1")
        model.add(CanvasNode(id: "n", type: .stickyNote, x: 0, y: 0, width: 10, height: 10))
        #expect(model.nodesByID["n"]?.canvasId == "c1")
        let inner = model.addWormhole(centredAt: CGPoint(x: 100, y: 100))
        #expect(inner.canvasId == "c1" && inner.targetCanvasId?.hasPrefix("canvas-") == true)
        #expect(inner.frame == CGRect(x: 40, y: 40, width: 120, height: 120))
    }

    @Test func orphanedSubCanvasesStayReachable() {
        // "c9" has content but no wormhole leads to it any more.
        let model = CanvasModel(nodes: [hole("w", to: "c1", label: "Akt 1"), image("lost", canvas: "c9")])
        #expect(Set(model.subCanvases.map(\.canvasId)) == ["c1", "c9"])
        #expect(model.canvasLabel("c9") == "Undercanvas")
        #expect(model.nodeCount(onCanvas: "c9") == 1)
        model.enterCanvas("c9")
        #expect(model.visibleNodes.map(\.id) == ["lost"])
    }

    @Test func droppingOnAWormholeMovesNodesIn() {
        let model = CanvasModel(nodes: [image("a", x: 0, y: 0), image("b", x: 200, y: 50), hole("w", to: "c1", label: "X")])
        // Outside the circle (corner of its square): nothing happens.
        #expect(model.dropIntoWormhole(["a"], at: CGPoint(x: 502, y: 502)) == nil)
        model.selection = ["a", "b"]
        #expect(model.dropIntoWormhole(["a", "b"], at: CGPoint(x: 560, y: 560))?.id == "w")
        #expect(model.nodesByID["a"]?.canvasId == "c1" && model.nodesByID["b"]?.canvasId == "c1")
        // Arrangement kept, top-left at (100, 100).
        #expect(model.nodesByID["a"]?.frame.origin == CGPoint(x: 100, y: 100))
        #expect(model.nodesByID["b"]?.frame.origin == CGPoint(x: 300, y: 150))
        #expect(model.selection.isEmpty)
        #expect(model.visibleNodes.map(\.id) == ["w"])
    }

    @Test(.swedish) func wormholeFromSelectionAndMovingBackOut() throws {
        let model = CanvasModel(nodes: [image("a", x: 0, y: 0), image("b", x: 200, y: 0)])
        let made = model.createWormhole(from: ["a", "b"])
        let target = made?.targetCanvasId
        #expect(target != nil)
        #expect(made?.label == "Portal (2 objekt)")
        #expect(made?.frame.midX == 150 && made?.frame.midY == 50)
        #expect(model.nodesByID["a"]?.canvasId == target)
        let madeID = try #require(made?.id)
        #expect(model.visibleNodes.map(\.id) == [madeID])
        // One undo brings both back and removes the wormhole.
        model.undo()
        #expect(model.nodesByID["a"]?.canvasId == nil && model.nodesByID[madeID] == nil)
        model.redo()
        model.enterCanvas(target)
        model.moveNodes(["a"], toCanvas: nil)
        #expect(model.nodesByID["a"]?.canvasId == nil)
        #expect(model.nodesByID["a"]?.data["canvasId"] == nil)
        #expect(model.visibleNodes.map(\.id) == ["b"])
    }

    @Test func wormholesLieAtTheBottom() {
        let model = CanvasModel(nodes: [image("a", z: 1), hole("w", to: "c", label: "X")])
        model.update("w") { $0.zIndex = 99 }
        #expect(model.visibleNodes.map(\.id) == ["w", "a"])
    }
}

@MainActor
@Suite(.swedish) struct CanvasGroupTests {
    func note(_ id: String, x: Double, y: Double = 0, group: String? = nil, z: Double = 1) -> CanvasNode {
        CanvasNode(id: id, type: .stickyNote, x: x, y: y, width: 100, height: 100, zIndex: z, groupId: group, data: ["text": .string(id)])
    }

    func frame(_ id: String, x: Double = -10, y: Double = -10, w: Double = 320, h: Double = 120, collapsed: Bool = false) -> CanvasNode {
        CanvasNode(id: id, type: .group, x: x, y: y, width: w, height: h, zIndex: 0,
                   data: ["label": "Grupp", "collapsed": .bool(collapsed)])
    }

    @Test func movingAGroupMovesItsChildren() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g"), note("b", x: 200, group: "g"), note("c", x: 900)])
        model.move(["g"], by: CGSize(width: 50, height: 20))
        #expect(model.nodesByID["g"]?.frame.origin == CGPoint(x: 40, y: 10))
        #expect(model.nodesByID["a"]?.frame.origin == CGPoint(x: 50, y: 20))
        #expect(model.nodesByID["b"]?.frame.origin == CGPoint(x: 250, y: 20))
        #expect(model.nodesByID["c"]?.x == 900)
        // Group and child both selected: the child still moves once.
        model.move(["g", "a"], by: CGSize(width: 10, height: 0))
        #expect(model.nodesByID["a"]?.x == 60)
    }

    @Test func lockedGroupDoesNotDragItsChildren() {
        var g = frame("g")
        g.locked = true
        let model = CanvasModel(nodes: [g, note("a", x: 0, group: "g")])
        model.move(["g"], by: CGSize(width: 50, height: 0))
        #expect(model.nodesByID["a"]?.x == 0)
    }

    @Test func groupAndUngroup() throws {
        let model = CanvasModel(nodes: [note("a", x: 0), note("b", x: 200, y: 50), note("top", x: 900, z: 5)])
        model.selection = ["a", "b"]
        let group = model.groupSelection()
        #expect(group?.frame == CGRect(x: -10, y: -10, width: 320, height: 170))
        #expect(model.nodesByID["a"]?.groupId == group?.id)
        let groupID = try #require(group?.id)
        #expect(model.selection == [groupID])
        // Behind what it frames.
        #expect((group?.zIndex ?? 0) < 1)
        model.undo()
        #expect(model.nodesByID["a"]?.groupId == nil && model.nodesByID[groupID] == nil)
        model.redo()
        model.selection = [groupID]
        model.ungroupSelection()
        #expect(model.nodesByID[groupID] == nil)
        #expect(model.nodesByID["a"]?.groupId == nil && model.nodesByID["b"]?.groupId == nil)
        #expect(model.selection == ["a", "b"])
    }

    @Test func ungroupWithOnlyChildrenSelectedTakesThemOut() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g"), note("b", x: 200, group: "g")])
        model.selection = ["a"]
        model.ungroupSelection()
        #expect(model.nodesByID["a"]?.groupId == nil)
        #expect(model.nodesByID["b"]?.groupId == "g" && model.nodesByID["g"] != nil)
    }

    @Test func collapseHidesChildrenAndExpandRefits() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g"), note("b", x: 200, group: "g")])
        model.selection = ["a"]
        model.toggleCollapse("g")
        #expect(model.visibleNodes.map(\.id) == ["g"])
        #expect(model.selection.isEmpty)
        #expect(model.nodesByID["g"]?.data["_expandedWidth"]?.doubleValue == 320)
        #expect(model.nodesByID["g"]?.bounds.size == CanvasNode.collapsedGroupSize)
        // The card is hit, the rest of the old frame is not.
        #expect(model.hitTest(CGPoint(x: 0, y: 0))?.id == "g")
        #expect(model.hitTest(CGPoint(x: 280, y: 90)) == nil)
        #expect(model.groupSummary("g") == "2 lappar")
        // Children moved while hidden (the group was dragged): the frame follows on expand.
        model.move(["g"], by: CGSize(width: 100, height: 0))
        model.toggleCollapse("g")
        #expect(model.nodesByID["g"]?.isCollapsed == false)
        #expect(model.nodesByID["g"]?.frame == CGRect(x: 90, y: -10, width: 320, height: 120))
        #expect(model.nodesByID["g"]?.data["_expandedWidth"] == nil)
        #expect(Set(model.visibleNodes.map(\.id)) == ["g", "a", "b"])
    }

    @Test func childrenWinHitTestOverAFrameOnTop() {
        var g = frame("g")
        g.zIndex = 50   // the web client puts new groups on top
        let model = CanvasModel(nodes: [g, note("a", x: 0, group: "g")])
        #expect(model.hitTest(CGPoint(x: 50, y: 50))?.id == "a")
        #expect(model.hitTest(CGPoint(x: 150, y: 50))?.id == "g")
    }

    @Test func droppingIntoAFrameJoinsAndDraggingOutLeaves() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g"), note("free", x: 900)])
        model.move(["free"], by: CGSize(width: -700, height: 0))   // centre now inside the frame
        model.regroupAfterMove(["free"])
        #expect(model.nodesByID["free"]?.groupId == "g")
        model.move(["a"], by: CGSize(width: 2000, height: 0))
        model.regroupAfterMove(["a"])
        #expect(model.nodesByID["a"]?.groupId == nil)
        // Moved with its group: stays a member.
        model.move(["g"], by: CGSize(width: 5000, height: 0))
        model.regroupAfterMove(["g", "free"])
        #expect(model.nodesByID["free"]?.groupId == "g")
    }

    @Test func duplicateCopiesAGroupWithItsChildren() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g"), note("b", x: 200, group: "g")])
        model.selection = ["g"]
        let copies = model.duplicate(["g"])
        #expect(copies.count == 3)
        let newGroup = copies.first { $0.type == .group }!
        #expect(newGroup.id != "g" && newGroup.frame.origin == CGPoint(x: 10, y: 10))
        #expect(copies.filter { $0.type == .stickyNote }.allSatisfy { $0.groupId == newGroup.id })
        #expect(model.selection == [newGroup.id])
        #expect(model.allNodes.count == 6)
        model.undo()
        #expect(model.allNodes.count == 3)
    }

    @Test func duplicateKeepsLoneChildInItsGroup() {
        let model = CanvasModel(nodes: [frame("g"), note("a", x: 0, group: "g")])
        let copy = model.duplicate(["a"]).first
        #expect(copy?.groupId == "g" && copy?.x == 20 && copy?.text == "a")
    }

    @Test func stackingOrderSteps() {
        let model = CanvasModel(nodes: [note("a", x: 0, z: 1), note("b", x: 0, z: 2), note("c", x: 0, z: 3)])
        model.sendBackward(["c"])
        #expect(model.visibleNodes.map(\.id) == ["a", "c", "b"])
        model.sendBackward(["c"])
        #expect(model.visibleNodes.map(\.id) == ["c", "a", "b"])
        model.sendBackward(["c"])   // already at the bottom
        #expect(model.visibleNodes.map(\.id) == ["c", "a", "b"])
        model.bringForward(["c"])
        #expect(model.visibleNodes.map(\.id) == ["a", "c", "b"])
        model.undo()
        #expect(model.visibleNodes.map(\.id) == ["c", "a", "b"])
        model.sendToBack(["b"])
        #expect(model.visibleNodes.map(\.id) == ["b", "c", "a"])
        model.bringToFront(["b"])
        #expect(model.visibleNodes.map(\.id) == ["c", "a", "b"])
    }

    @Test func stackingStepWorksWhenZValuesAreEqual() {
        // ids break the tie: a, b, c.
        let model = CanvasModel(nodes: [note("a", x: 0, z: 0), note("b", x: 0, z: 0), note("c", x: 0, z: 0)])
        model.bringForward(["a"])
        #expect(model.visibleNodes.map(\.id) == ["b", "a", "c"])
        model.sendBackward(["c"])
        #expect(model.visibleNodes.map(\.id) == ["b", "c", "a"])
    }

    @Test func toggleLockLocksUnlessAllLocked() {
        var locked = note("b", x: 0)
        locked.locked = true
        let model = CanvasModel(nodes: [note("a", x: 0), locked])
        model.toggleLock(["a", "b"])
        #expect(model.nodesByID["a"]?.locked == true && model.nodesByID["b"]?.locked == true)
        model.toggleLock(["a", "b"])
        #expect(model.nodesByID["a"]?.locked == false && model.nodesByID["b"]?.locked == false)
    }

    @Test func snapToGridMovesGroupsWithChildren() {
        let model = CanvasModel(nodes: [frame("g", x: 62, y: 20), note("a", x: 70, y: 30, group: "g"), note("n", x: 124, y: 76)])
        model.snapNodesToGrid(["g", "a", "n"])
        #expect(model.nodesByID["g"]?.frame.origin == CGPoint(x: 50, y: 0))
        #expect(model.nodesByID["a"]?.frame.origin == CGPoint(x: 58, y: 10))   // moved with the group, not snapped itself
        #expect(model.nodesByID["n"]?.frame.origin == CGPoint(x: 100, y: 100))
    }
}

@MainActor
@Suite struct CanvasDrawingTests {
    @Test func penMakesAFreehandNodeInTheWebFormat() {
        let model = CanvasModel()
        model.drawingColor = "#ef4444"
        model.drawingStrokeWidth = 8
        let node = model.addDrawing(.pen, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 90, y: 130),
                                    points: [.zero, CGPoint(x: -20, y: 10), CGPoint(x: -10, y: 30)])
        #expect(node?.type == .freehand)
        #expect(node?.frame == CGRect(x: 100, y: 100, width: 0, height: 0))
        #expect(node?.data["points"] == .array([0, 0, -20, 10, -10, 30].map { .number($0) }))
        #expect(node?.data["strokeColor"] == "#ef4444" && node?.data["strokeWidth"]?.doubleValue == 8)
        // The real extent, although width and height are 0.
        #expect(node?.bounds == CGRect(x: 80, y: 100, width: 20, height: 30))
        #expect(model.hitTest(CGPoint(x: 90, y: 115))?.id == node?.id)
        #expect(model.contentBounds == CGRect(x: 80, y: 100, width: 20, height: 30))
        // A click without a stroke makes nothing.
        #expect(model.addDrawing(.pen, from: .zero, to: .zero, points: [.zero]) == nil)
    }

    @Test func arrowAndLineKeepDirectionInPoints() {
        let arrow = CanvasDrawing.node(tool: .arrow, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 40, y: 150), color: "#000000", strokeWidth: 4)
        #expect(arrow?.type == .arrow && arrow?.x == 100 && arrow?.width == 60 && arrow?.height == 50)
        #expect(arrow?.data["points"] == .array([0, 0, -60, 50].map { .number($0) }))
        #expect(arrow?.data["headSize"]?.doubleValue == 12)
        #expect(arrow?.bounds == CGRect(x: 40, y: 100, width: 60, height: 50))
        let line = CanvasDrawing.node(tool: .line, from: .zero, to: CGPoint(x: 30, y: 0), color: "#000000", strokeWidth: 2)
        #expect(line?.type == .line && line?.data["dashed"] == .bool(false))
        #expect(CanvasDrawing.node(tool: .line, from: .zero, to: CGPoint(x: 1, y: 2), color: "#000000", strokeWidth: 2) == nil)
    }

    @Test func rectangleAndEllipseNormaliseTheirFrame() {
        let rect = CanvasDrawing.node(tool: .rectangle, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 20, y: 40), color: "#3b82f6", strokeWidth: 2)
        #expect(rect?.type == .shape && rect?.frame == CGRect(x: 20, y: 40, width: 80, height: 60))
        #expect(rect?.data["shapeType"] == "rectangle" && rect?.data["fillColor"] == "transparent")
        let ellipse = CanvasDrawing.node(tool: .ellipse, from: .zero, to: CGPoint(x: 50, y: 50), color: "#3b82f6", strokeWidth: 2)
        #expect(ellipse?.data["shapeType"] == "ellipse")
        #expect(CanvasDrawing.node(tool: .select, from: .zero, to: CGPoint(x: 50, y: 50), color: "#000000", strokeWidth: 2) == nil)
    }

    @Test func horizontalLineCanBeMarqueeSelected() throws {
        let model = CanvasModel()
        let line = try #require(model.addDrawing(.line, from: CGPoint(x: 0, y: 50), to: CGPoint(x: 100, y: 50)))
        #expect(model.nodes(in: CGRect(x: 10, y: 0, width: 20, height: 100)).map(\.id) == [line.id])
    }
}

@MainActor
@Suite struct CanvasFilterAndLayoutTests {
    func node(_ id: String, _ type: CanvasNode.Kind, x: Double = 0, y: Double = 0, w: Double = 100, h: Double = 100,
              data: [String: JSONValue] = [:]) -> CanvasNode {
        CanvasNode(id: id, type: type, x: x, y: y, width: w, height: h, zIndex: 1, data: data)
    }

    @Test func typeAndTextFilters() {
        let model = CanvasModel(nodes: [
            node("img", .image, data: ["prompt": "En röd stuga vid havet"]),
            node("note", .stickyNote, data: ["text": "Kom ihåg stugan"]),
            node("grp", .group, data: ["label": "Ram"]),
            node("hole", .wormhole, data: ["targetCanvasId": "c"]),
        ])
        model.typeFilter = .image
        #expect(Set(model.visibleNodes.map(\.id)) == ["img", "grp", "hole"])
        model.typeFilter = nil
        model.searchQuery = "STUGA"
        #expect(Set(model.visibleNodes.map(\.id)) == ["img", "note", "grp", "hole"])
        model.searchQuery = "havet"
        #expect(Set(model.visibleNodes.map(\.id)) == ["img", "grp", "hole"])
        #expect(model.isFiltering)
        #expect(model.currentCanvasNodeCount == 3)   // wormholes are not counted
        model.searchQuery = "  "
        #expect(!model.isFiltering)
    }

    @Test func rowLayoutKeepsTheCentreAndSpacesEvenly() throws {
        let items = [CanvasLayout.Item(id: "a", frame: CGRect(x: 0, y: 0, width: 100, height: 100)),
                     CanvasLayout.Item(id: "b", frame: CGRect(x: 500, y: 300, width: 200, height: 50))]
        let p = CanvasLayout.row.positions(for: items)
        // Total width 100 + 40 + 200 = 340 around the centroid (325, 187.5).
        #expect(p["a"] == CGPoint(x: 155, y: 137.5))
        #expect(p["b"]?.x == 295)
        let a = try #require(p["a"]), b = try #require(p["b"])
        #expect(b.x - (a.x + 100) == 40)
    }

    @Test func gridLayoutUsesSquareRootColumns() throws {
        let items = (0..<5).map { CanvasLayout.Item(id: "n\($0)", frame: CGRect(x: 0, y: 0, width: 100, height: 100)) }
        let p = CanvasLayout.grid.positions(for: items)
        // 3 columns, cell 140: second row starts under the first item.
        let n0 = try #require(p["n0"]), n1 = try #require(p["n1"]), n3 = try #require(p["n3"])
        #expect(n3.x == n0.x && n3.y - n0.y == 140)
        #expect(n1.x - n0.x == 140)
    }

    @Test func everyLayoutPlacesEveryItemWithoutNaN() {
        var items: [CanvasLayout.Item] = []
        for i in 0..<7 {
            let d = Double(i)
            let frame = CGRect(x: d * 13, y: Double(i % 3) * 40, width: 80 + d, height: 60)
            items.append(CanvasLayout.Item(id: "n\(i)", frame: frame, type: i % 2 == 0 ? "image" : "sticky_note"))
        }
        for layout in CanvasLayout.allCases {
            let p = layout.positions(for: items)
            #expect(p.count == items.count, "\(layout)")
            #expect(p.values.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "\(layout)")
            #expect(Set(p.values.map { "\($0.x),\($0.y)" }).count == items.count, "\(layout) stacked two items on one point")
            #expect(layout.positions(for: items) == p, "\(layout) is not deterministic")
        }
        #expect(CanvasLayout.grid.positions(for: []).isEmpty)
        #expect(CanvasLayout.circle.positions(for: [items[0]]) == ["n0": items[0].frame.origin])
    }

    @Test func clusterLayoutKeepsTypesTogether() throws {
        let items = [CanvasLayout.Item(id: "i1", frame: CGRect(x: 0, y: 0, width: 100, height: 100), type: "image"),
                     CanvasLayout.Item(id: "s1", frame: CGRect(x: 10, y: 0, width: 100, height: 100), type: "sticky_note"),
                     CanvasLayout.Item(id: "i2", frame: CGRect(x: 20, y: 0, width: 100, height: 100), type: "image")]
        let p = CanvasLayout.cluster.positions(for: items)
        let i1 = try #require(p["i1"]), i2 = try #require(p["i2"]), s1 = try #require(p["s1"])
        #expect(max(i1.x, i2.x) < s1.x)
    }

    @Test func applyLayoutIsOneUndoStepAndSkipsGroupsAndLocked() throws {
        var locked = node("locked", .image, x: 700)
        locked.locked = true
        var child = node("child", .image, x: 300, y: 300)
        child.groupId = "g"
        let model = CanvasModel(nodes: [node("a", .image), node("b", .image, x: 30, y: 400), child, locked,
                                        node("g", .group, x: 290, y: 290, w: 120, h: 120), node("w", .wormhole, x: 900)])
        #expect(model.layoutCandidates.map(\.id) == ["a", "child", "b"])
        model.applyLayout(.row)
        let ys = try ["a", "b", "child"].map { try #require(model.nodesByID[$0]?.y) }
        #expect(Set(ys).count == 1)
        #expect(model.nodesByID["locked"]?.x == 700 && model.nodesByID["w"]?.x == 900)
        // The frame followed its child.
        let c = try #require(model.nodesByID["child"]), g = try #require(model.nodesByID["g"])
        #expect(g.frame == c.frame.insetBy(dx: -10, dy: -10))
        model.undo()
        #expect(model.nodesByID["b"]?.frame.origin == CGPoint(x: 30, y: 400))
        #expect(model.nodesByID["g"]?.frame.origin == CGPoint(x: 290, y: 290))
        // With two or more selected, only those are arranged.
        model.selection = ["a", "b"]
        #expect(model.layoutCandidates.map(\.id) == ["a", "b"])
    }

    @Test func layoutGivesADrawingTheRoomItsStrokeTakes() throws {
        // A pen stroke has no size of its own; its points run 0…300 down from (x, y).
        let stroke = node("s", .freehand, x: 0, y: 0, w: 0, h: 0, data: ["points": .array([0, 0, 10, 300].map { .number($0) })])
        let model = CanvasModel(nodes: [stroke, node("a", .image, x: 0, y: 400), node("b", .image, x: 0, y: 800)])
        model.applyLayout(.column)
        let s = try #require(model.nodesByID["s"]), a = try #require(model.nodesByID["a"])
        #expect(s.bounds.height == 300)
        #expect(!s.bounds.intersects(a.bounds))
    }

    @Test func annotationReachesEveryNodeOfTheImageWithoutAnUndoStep() {
        let model = CanvasModel(nodes: [node("a", .image, data: ["url": "/uploads/x.png"]),
                                        node("b", .image, data: ["url": "/uploads/x.png", "canvasId": "c1"]),
                                        node("c", .image, data: ["url": "/uploads/y.png"])])
        #expect(model.annotate(imageURL: "/uploads/x.png", description: "En katt", keywords: ["katt", "djur"]) == 2)
        #expect(model.nodesByID["b"]?.data["aiDescription"] == "En katt")
        #expect(model.nodesByID["a"]?.data["aiKeywords"] == .array(["katt", "djur"]))
        #expect(model.nodesByID["c"]?.data["aiDescription"] == nil)
        #expect(!model.canUndo)
        #expect(model.isDirty)
        // The same event again changes nothing (every client receives it).
        _ = model.takePendingChanges()
        #expect(model.annotate(imageURL: "/uploads/x.png", description: "En katt", keywords: ["katt", "djur"]) == 0)
        #expect(!model.isDirty)
    }

    @Test func minimapMapsBothWays() throws {
        let map = try #require(CanvasMinimap(content: CGRect(x: 0, y: 0, width: 1000, height: 500),
                                             viewport: CGRect(x: 200, y: 100, width: 400, height: 300), size: CGSize(width: 212, height: 132)))
        #expect(map.scale == 0.2)
        #expect(map.mapRect(CGRect(x: 0, y: 0, width: 1000, height: 500)) == CGRect(x: 6, y: 16, width: 200, height: 100))
        let p = map.worldPoint(CGPoint(x: 106, y: 66))
        #expect(abs(p.x - 500) < 0.001 && abs(p.y - 250) < 0.001)
        // The viewport outside the content widens the map.
        let wide = try #require(CanvasMinimap(content: CGRect(x: 0, y: 0, width: 100, height: 100),
                                              viewport: CGRect(x: -900, y: 0, width: 100, height: 100), size: CGSize(width: 212, height: 132)))
        #expect(wide.world.minX == -900 && wide.world.maxX == 100)
        #expect(CanvasMinimap(content: nil, viewport: .zero, size: CGSize(width: 200, height: 100)) == nil)
    }

    @Test func centerOnScrollsTheView() {
        let model = CanvasModel()
        model.viewSize = CGSize(width: 800, height: 600)
        model.zoom = 2
        model.center(on: CGPoint(x: 1000, y: 1000))
        #expect(abs(model.visibleCenter.x - 1000) < 0.001 && abs(model.visibleCenter.y - 1000) < 0.001)
    }
}
