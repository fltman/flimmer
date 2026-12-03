import SwiftUI
import SparkKit

// MARK: - Breadcrumb, sub-canvases and filters

/// Top left of the canvas: where you are (Canvas › Akt 1 › …), every sub-canvas in the
/// project, and the type and text filters. Sub-canvases made in the web client are reached
/// here even when no wormhole leads to them any more.
struct CanvasNavigationBar: View {
    let canvas: CanvasModel
    @State private var showFilter = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        let subCanvases = canvas.subCanvases
        let crumbs = canvas.breadcrumb
        HStack(spacing: 8) {
            if canvas.currentCanvasId != nil || !subCanvases.isEmpty {
                HStack(spacing: 4) {
                    if canvas.currentCanvasId != nil {
                        // action: canvasMenu.tillbakaTill
                        Button { canvas.navigateBack() } label: {
                            Image(systemName: "chevron.left").frame(width: 22, height: 24).contentShape(.rect)
                        }
                        .help(L("canvas.back.help"))
                        .accessibilityLabel(L("common.back"))
                        .accessibilityIdentifier("canvas.back")
                    }
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary).accessibilityHidden(true) }
                        let current = index == crumbs.count - 1
                        // action: canvasMenu.gaInIPortalen
                        Button { canvas.enterCanvas(crumb.canvasId) } label: {
                            Text(crumb.label).lineLimit(1).font(.callout.weight(current ? .semibold : .regular))
                                .foregroundStyle(current ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        }
                        .disabled(current)
                        .accessibilityAddTraits(current ? .isSelected : [])
                        .accessibilityIdentifier("canvas.crumb.\(index)")
                    }
                    if !subCanvases.isEmpty {
                        Menu {
                            // action: canvasMenu.tillbakaTill
                            Button(L("canvas.root"), systemImage: "rectangle.3.group") { canvas.navigateToRoot() }
                                .disabled(canvas.currentCanvasId == nil)
                            Section(L("canvas.subCanvases")) {
                                ForEach(subCanvases) { sub in
                                    // action: canvasMenu.gaInIPortalen
                                    Button("\(sub.label) (\(canvas.nodeCount(onCanvas: sub.canvasId)))", systemImage: "circle.circle") {
                                        canvas.enterCanvas(sub.canvasId)
                                    }
                                    .disabled(sub.canvasId == canvas.currentCanvasId)
                                }
                            }
                        } label: {
                            Image(systemName: "square.stack.3d.down.right")
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(L("canvas.subCanvases.help"))
                        .accessibilityLabel(L("canvas.subCanvases"))
                        .accessibilityIdentifier("canvas.subCanvases")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .glassEffect(in: .capsule)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("canvas.whereYouAre"))
            }
            filter
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var filter: some View {
        @Bindable var canvas = canvas
        HStack(spacing: 6) {
            // action: chrome.visaEllerDolj
            Button {
                showFilter.toggle()
                if showFilter { searchFocused = true } else { clear() }
            } label: {
                Image(systemName: canvas.isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .foregroundStyle(canvas.isFiltering ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.primary))
                    .frame(width: 24, height: 24).contentShape(.rect)
            }
            .help(showFilter ? L("canvas.filter.close") : L("canvas.filter.help"))
            .accessibilityLabel(L("canvas.filter"))
            .accessibilityIdentifier("canvas.filter.toggle")
            if showFilter {
                // action: chrome.visaEllerDolj
                TextField(L("canvas.filter.search"), text: $canvas.searchQuery)
                    .followsAccessibilityValue($canvas.searchQuery)
                    .textFieldStyle(.plain)
                    .frame(width: 150)
                    .focused($searchFocused)
                    .onExitCommand { clear(); showFilter = false }
                    .accessibilityLabel(L("canvas.filter.search"))
                    .accessibilityIdentifier("canvas.filter.text")
                // action: chrome.visaEllerDolj
                Picker(L("common.type"), selection: $canvas.typeFilter) {
                    Text(L("canvas.filter.allTypes")).tag(CanvasNode.Kind?.none)
                    Divider()
                    ForEach(Self.filterKinds, id: \.self) { kind in
                        Text(kind.pluralTitle).tag(CanvasNode.Kind?.some(kind))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("canvas.filter.type")
                if canvas.isFiltering {
                    let shown = canvas.visibleNodes.count { $0.type != .wormhole && $0.type != .group }
                    Text(L("canvas.filter.count", Localization.number(Double(shown)), Localization.number(Double(canvas.currentCanvasNodeCount))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("canvas.filter.count")
                    // action: chrome.visaEllerDolj
                    Button { clear() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .help(L("canvas.filter.clear"))
                        .accessibilityLabel(L("canvas.filter.clear"))
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .glassEffect(in: .capsule)
    }

    private func clear() {
        canvas.searchQuery = ""
        canvas.typeFilter = nil
    }

    static let filterKinds: [CanvasNode.Kind] = [.image, .video, .stickyNote, .textLabel, .audio, .shape, .freehand, .arrow, .line]
}

// MARK: - Minimap

/// The whole board in miniature with the visible area marked; click or drag to go there.
struct CanvasMinimapView: View {
    let canvas: CanvasModel
    static let size = CGSize(width: 200, height: 130)

    var body: some View {
        let nodes = canvas.visibleNodes
        let content = canvas.contentBounds
        let viewport = canvas.visibleWorldRect
        let map = CanvasMinimap(content: content, viewport: viewport, size: Self.size)
        Canvas { context, _ in
            guard let map else { return }
            for node in nodes {
                let rect = map.mapRect(node.bounds).insetBy(dx: -0.5, dy: -0.5)
                let shape = node.type == .wormhole ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1.5)
                switch node.type {
                case .group: context.stroke(shape, with: .color(.secondary), lineWidth: 1)
                case .image, .video: context.fill(shape, with: .color(Color.sparkAccent.opacity(0.55)))
                case .wormhole: context.stroke(shape, with: .color(Color.sparkAccent), lineWidth: 1.5)
                default: context.fill(shape, with: .color(.primary.opacity(0.35)))
                }
            }
            let frame = map.mapRect(viewport)
            context.fill(Path(frame), with: .color(Color.sparkAccent.opacity(0.08)))
            context.stroke(Path(frame), with: .color(Color.sparkAccent), lineWidth: 1.5)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard let map else { return }
            canvas.center(on: map.worldPoint(value.location))
        })
        .glassEffect(in: .rect(cornerRadius: 12))
        .help(L("canvas.minimap.help"))
        .accessibilityElement()
        .accessibilityLabel(L("canvas.minimap"))
        .accessibilityValue(L("canvas.minimap.count", count: nodes.count))
        .accessibilityIdentifier("canvas.minimap")
    }
}

// MARK: - Drawing tools

/// The drawing tools with their colour and stroke width, from the tool palette's pen button.
struct DrawingToolsPopover: View {
    let canvas: CanvasModel

    static var tools: [(CanvasModel.Tool, String, String, String)] { [
        (.pen, "pencil.tip", L("canvas.draw.pen"), "P"),
        (.arrow, "arrow.up.right", L("canvas.draw.arrow"), "A"),
        (.rectangle, "rectangle", L("canvas.draw.rectangle"), "R"),
        (.ellipse, "circle", L("canvas.draw.ellipse"), "O"),
        (.line, "line.diagonal", L("canvas.draw.line"), "L"),
    ] }

    static func icon(for tool: CanvasModel.Tool) -> String {
        tools.first { $0.0 == tool }?.1 ?? "pencil.tip"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                ForEach(Self.tools, id: \.0) { tool, symbol, title, key in
                    let selected = canvas.tool == tool
                    // action: canvas.pennanPFrihand, canvas.pilRektangelEllipsLinjeA
                    Button { canvas.tool = tool } label: {
                        Image(systemName: symbol)
                            .frame(width: 32, height: 30)
                            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(selected ? AnyShapeStyle(Color.sparkAccentFill) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 8))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("\(title) (\(key))")
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("canvas.draw.\(tool.rawValue)")
                }
            }
            Text(L("canvas.draw.color")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(CanvasDrawing.colors, id: \.self) { hex in
                    let selected = canvas.drawingColor == hex
                    // action: canvas.fargOchLinjebreddForRitverktygen
                    Button { canvas.drawingColor = hex } label: {
                        Circle()
                            .fill(Color(nsColor: NSColor(hex: hex) ?? .gray))
                            // A rim so black and white both show on either appearance.
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.6), lineWidth: 1))
                            .overlay(Circle().strokeBorder(Color.sparkAccent, lineWidth: selected ? 2.5 : 0).padding(-3))
                            .frame(width: 20, height: 20)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.colorName(hex))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("canvas.draw.color.\(hex.dropFirst())")
                }
            }
            Text(L("canvas.draw.width")).font(.caption).foregroundStyle(.secondary)
            // action: canvas.fargOchLinjebreddForRitverktygen
            Picker(L("canvas.draw.width"), selection: Binding(get: { canvas.drawingStrokeWidth }, set: { canvas.drawingStrokeWidth = $0 })) {
                Text(L("canvas.draw.thin")).tag(2.0)
                Text(L("canvas.draw.medium")).tag(4.0)
                Text(L("canvas.draw.thick")).tag(8.0)
            }
            .sparkSegmented()
            .labelsHidden()
            .accessibilityIdentifier("canvas.draw.width")
            Text(L("canvas.draw.note"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 240)
    }

    static func colorName(_ hex: String) -> String {
        ["#000000": L("canvas.color.black"), "#ffffff": L("canvas.color.white"), "#ef4444": L("canvas.color.red"),
         "#3b82f6": L("canvas.color.blue"), "#22c55e": L("canvas.color.green"), "#eab308": L("canvas.color.yellow"),
         "#a855f7": L("canvas.color.purple"), "#f97316": L("canvas.color.orange")][hex] ?? hex
    }
}

// MARK: - Menu bar: Arrange

/// The Ordna menu: duplicate, groups, stacking order, lock, snapping, automatic layout and
/// portals (sub-canvases), for the canvas in front. Titles, keys and the reason an item is off
/// come from the registry (`CommandButton`); the single-key shortcuts ([ ] G M …) are the board's.
struct CanvasArrangeCommands: View {
    @FocusedValue(\.canvasModel) private var canvas
    private var focused = FocusedCommandTarget()

    var body: some View {
        let selection = canvas?.selection ?? []
        let groups = canvas?.selectedGroups ?? []
        let target = focused.target
        CommandButton(.duplicate)
        Divider()
        CommandButton(.group)
        CommandButton(.ungroup)
        CommandButton(.collapseGroup, title: groups.allSatisfy(\.isCollapsed) && !groups.isEmpty ? L("canvas.expandGroup") : nil)
        Divider()
        CommandButton(.bringToFront)
        CommandButton(.bringForward)
        CommandButton(.sendBackward)
        CommandButton(.sendToBack)
        Divider()
        let allLocked = !selection.isEmpty && selection.allSatisfy { canvas?.nodesByID[$0]?.locked == true }
        CommandButton(.lock, title: allLocked ? L("canvas.unlock") : nil, icon: allLocked ? "lock.open" : nil)
        CommandButton(.snapSelectionToGrid)
        Menu(L("canvas.arrangeAutomatically"), systemImage: "wand.and.rays") {
            ForEach(CanvasLayout.allCases) { layout in
                // action: canvasMenu.ordnaAutomatisktMarkerade
                Button(layout.title, systemImage: layout.icon) { canvas?.applyLayout(layout) }
            }
        }
        .disabled(reason: target.availability(.arrangeAutomatically).reason)
        Divider()
        CommandButton(.newPortal)
        CommandButton(.portalFromSelection)
        MoveToCanvasMenu(canvas: canvas, selection: selection)
            .disabled(reason: target.availability(.moveToCanvas).reason)
        Divider()
        // Skapa shots av markerade bilder (⇧⌘T): from the menu too, not only while the button shows.
        CommandButton(.shotsFromSelection)
    }
}

/// L("canvas.moveToCanvas"): the root and every other sub-canvas.
struct MoveToCanvasMenu: View {
    let canvas: CanvasModel?
    let selection: Set<String>

    var body: some View {
        Menu(L("canvas.moveToCanvas"), systemImage: "arrow.right.circle") {
            if let canvas {
                // Not the canvas the nodes are on.
                if canvas.currentCanvasId != nil {
                    // action: canvasMenu.flyttaTillCanvas
                    Button(L("canvas.root")) { canvas.moveNodes(selection, toCanvas: nil) }
                }
                ForEach(canvas.subCanvases.filter { $0.canvasId != canvas.currentCanvasId }) { sub in
                    // action: canvasMenu.flyttaTillCanvas
                    Button(sub.label) { canvas.moveNodes(selection, toCanvas: sub.canvasId) }
                }
            }
        }
    }
}
