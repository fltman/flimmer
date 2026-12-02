import AppKit
import QuartzCore
import SparkKit

/// Layer-backed infinite canvas.
///
/// Every node is a `CALayer` inside `worldLayer`; panning and zooming only change
/// `worldLayer`'s transform, so the cost is independent of node count. Node layers are
/// reconciled against `CanvasModel.visibleNodes` in `render()`.
final class CanvasNSView: NSView, NSViewToolTipOwner {
    var model: CanvasModel! { didSet { needsFullRender = true } }
    /// Turns server-relative paths like `/uploads/x.png` into absolute URLs.
    var resolveURL: (String) -> URL? = { URL(string: $0) }
    /// What the server says about tone mapping (`ServerInfo.hdrToSdr`): the words of an HDR film's notice.
    var serverToneMaps: Bool?

    /// A film node is HDR (SparkKit `CanvasNode.hdrKind`).
    func hdrKind(of node: CanvasNode) -> HDRKind? { node.hdrKind(resolveURL: resolveURL) }
    var onOpenNode: ((CanvasNode) -> Void)?
    /// Context-menu items for the node under the pointer (nil = empty canvas).
    var menuItems: ((CanvasNode?, CGPoint) -> [CanvasMenuItem])?
    /// Height of the timeline strip overlaid at the top of the canvas; dragging media into it
    /// and releasing calls `onDropOnTimeline` instead of moving the nodes.
    var timelineZoneHeight: CGFloat = 0
    var onDropOnTimeline: (([CanvasNode]) -> Void)?
    var onTimelineHover: ((Bool) -> Void)?
    private var hoveringTimeline = false
    /// Files dropped from Finder, with the world point they were dropped at.
    var onDropFiles: (([URL], CGPoint) -> Void)?
    /// A library entity dragged in from the Bibliotek panel.
    var onDropLibrary: ((CanvasLibraryDrag, CGPoint) -> Void)?
    /// Play or pause an audio node (double-click, or its play button).
    var onToggleAudio: ((CanvasNode) -> Void)?
    var playingAudioNodeId: String?
    /// "?" on the board.
    var onShowShortcuts: (() -> Void)?
    /// False for viewers: nothing can be dragged, resized, edited, deleted, drawn or added.
    /// Also false whenever the model is read-only, which refuses the edits itself.
    var canEdit: Bool {
        get { editAllowed && model?.isReadOnly != true }
        set { editAllowed = newValue }
    }
    private var editAllowed = true

    private let gridLayer = CanvasGridLayer()
    private let worldLayer = CALayer()
    private let overlayLayer = CALayer()
    private var nodeLayers: [String: NodeLayer] = [:]
    private var cursorLayers: [Int: CollaboratorCursorLayer] = [:]
    private let marqueeLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()
    /// What a drawing tool is making, in world coordinates (inside `worldLayer`).
    private let drawingPreview = CAShapeLayer()
    /// The wormhole the dragged nodes would fall into.
    private var hoverWormholeId: String?
    private var didMoveNodes = false
    private(set) var editor: NSTextView?
    private var editingNodeId: String?
    /// The text the open editor started with: text the user did not change is never "not saved".
    private var editingOriginal: String?
    /// The nodes' accessibility elements by node id (`CanvasAccessibility.swift`).
    var accessibilityNodeElements: [String: CanvasNodeAccessibilityElement] = [:]
    private static let handleSize: CGFloat = 10
    private var needsFullRender = true
    /// The missing-media index the nodes were last drawn with (`showMissingMedia`).
    private var drawnMissingMedia = MissingMediaIndex()
    /// The project's missing originals changed (they are read after the project opens): draw the marks.
    /// Where the mark is the warning sign alone (a small zoom), the words are the node's tooltip.
    struct MissingTip: Equatable { var rect: CGRect; var text: String }
    private var shownMissingTips: [MissingTip] = []
    private var missingTipTexts: [NSView.ToolTipTag: String] = [:]

    private func showMissingToolTips(_ tips: [MissingTip]) {
        guard tips != shownMissingTips else { return }
        shownMissingTips = tips
        for tag in missingTipTexts.keys { removeToolTip(tag) }
        missingTipTexts = [:]
        for tip in tips.prefix(300) { missingTipTexts[addToolTip(tip.rect, owner: self, userData: nil)] = tip.text }
    }

    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        missingTipTexts[tag] ?? ""
    }

    func showMissingMedia(_ index: MissingMediaIndex) {
        guard index != drawnMissingMedia else { return }
        drawnMissingMedia = index
        needsFullRender = true
        render()
    }
    /// The board's colours in the view's current appearance; see `applyPalette()`.
    private var palette = CanvasPalette(appearance: NSApp?.effectiveAppearance ?? NSAppearance(named: .darkAqua)!)

    private enum Drag {
        /// The nodes taken at mouse-down: a result that lands meanwhile is not moved along.
        case moving(ids: Set<String>, last: CGPoint)
        /// A drawing tool: start point, pen points relative to it, current end point.
        case drawing(start: CGPoint, points: [CGPoint], end: CGPoint)
        case marquee(origin: CGPoint)
        case panning(last: CGPoint)
        /// Bottom-right handle drag; `origin` stays fixed, `aspect` is kept when non-nil.
        case resizing(id: String, origin: CGPoint, aspect: CGFloat?)
    }
    private var drag: Drag?
    /// Space held: the pointer pans. Dropped when the canvas loses the keyboard (`SpacePanLatch`).
    private var spacePan = SpacePanLatch()
    private var spaceHeld: Bool { spacePan.isHeld }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = CALayer()
        layer = root
        worldLayer.anchorPoint = .zero
        for l in [gridLayer, worldLayer, overlayLayer] as [CALayer] {
            l.actions = ["sublayerTransform": NSNull(), "transform": NSNull(), "bounds": NSNull(), "position": NSNull()]
            root.addSublayer(l)
        }
        marqueeLayer.lineWidth = 1
        marqueeLayer.isHidden = true
        overlayLayer.addSublayer(marqueeLayer)
        handleLayer.lineWidth = 1.5
        handleLayer.actions = ["path": NSNull(), "hidden": NSNull()]
        overlayLayer.addSublayer(handleLayer)
        drawingPreview.fillColor = nil
        drawingPreview.lineCap = .round
        drawingPreview.lineJoin = .round
        drawingPreview.opacity = 0.8
        drawingPreview.zPosition = 1_000_000
        drawingPreview.isHidden = true
        drawingPreview.actions = ["path": NSNull(), "hidden": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull()]
        worldLayer.addSublayer(drawingPreview)
        applyPalette()
        registerForDraggedTypes([.fileURL, Self.libraryType])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("canvas.a11y.canvas"))
    }

    /// The visible nodes, so VoiceOver can find and select them (`CanvasAccessibility.swift`),
    /// plus the text editor while a note is being edited.
    override func accessibilityChildren() -> [Any]? {
        nodeAccessibilityElements() + (editor.map { [$0] } ?? [])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// The key that pans may come up where the canvas does not hear it.
    override func resignFirstResponder() -> Bool {
        spacePan.lostKeyboard()
        return super.resignFirstResponder()
    }

    @objc private func windowLostKeyboard(_ note: Notification) { spacePan.lostKeyboard() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowLostKeyboard(_:)), name: NSWindow.didResignKeyNotification, object: window)
            Self.latest = self
        }
    }

    /// The canvas view that is in a window (the newest one), for `debug.canvas`.
    private(set) static weak var latest: CanvasNSView?

    /// DEBUG checks (`debug.canvas`): what a click and a key would meet right now.
    var debugInputState: [String: JSONValue] {
        let dragName: String = switch drag {
        case .moving: "moving"
        case .drawing: "drawing"
        case .marquee: "marquee"
        case .panning: "panning"
        case .resizing: "resizing"
        case nil: "none"
        }
        return [
            "firstResponder": .bool(window?.firstResponder === self),
            "firstResponderClass": .string(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"),
            "keyWindow": .bool(window?.isKeyWindow ?? false),
            "spaceHeld": .bool(spaceHeld),
            "drag": .string(dragName),
            "editingText": .bool(editor != nil),
        ]
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [gridLayer, worldLayer, overlayLayer] as [CALayer] { l.frame = bounds }
        CATransaction.commit()
        model?.viewSize = bounds.size
        render()
    }

    /// The board takes the view's appearance, which is always dark. Layer colours
    /// are fixed `CGColor`s, so they are resolved again here and everything is redrawn if the
    /// effective appearance ever changes.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyPalette()
        render()
    }

    private func applyPalette() {
        palette = CanvasPalette(appearance: effectiveAppearance)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = palette.background.cgColor
        gridLayer.fillColor = palette.grid
        marqueeLayer.fillColor = palette.accent.withAlphaComponent(0.12).cgColor
        marqueeLayer.strokeColor = palette.accent.cgColor
        handleLayer.fillColor = palette.handleFill
        handleLayer.strokeColor = palette.accent.cgColor
        CATransaction.commit()
        needsFullRender = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsFullRender = true
        render()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }

    // MARK: Rendering

    /// Reconciles layers with the model. Called by the SwiftUI wrapper whenever observed
    /// model state changes, and after local interactions.
    func render() {
        guard let model else { return }
        // The board became read-only, or the node was locked or deleted, while its text was being
        // typed: the editor closes now, and the text is kept for copying (`commitText`), never
        // dropped in silence.
        if editor != nil, let id = editingNodeId, !canEdit || model.nodesByID[id]?.locked != false {
            endEditing()
            return
        }
        // First time a (sub-)canvas is shown with content: open it fitted, clear of the overlays.
        if bounds.width > 0, bounds.height > 0 { model.fitOnFirstOpen() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let scale = model.zoom
        let origin = model.viewportOrigin
        var missingTips: [MissingTip] = []
        worldLayer.sublayerTransform = CATransform3DConcat(
            CATransform3DMakeTranslation(-origin.x, -origin.y, 0),
            CATransform3DMakeScale(scale, scale, 1))
        gridLayer.isHidden = !model.showGrid
        if model.showGrid { gridLayer.update(origin: origin, zoom: scale) }

        let backing = window?.backingScaleFactor ?? 2
        let visible = model.visibleNodes
        // What other people have selected on this canvas, in their colours.
        var remote: [String: String] = [:]
        for c in model.collaborators where c.canvasId == model.currentCanvasId {
            for id in c.selection { remote[id] = c.colorHex }
        }
        var seen = Set<String>()
        for (index, node) in visible.enumerated() {
            seen.insert(node.id)
            let layer: NodeLayer
            if let existing = nodeLayers[node.id], existing.kind == node.type {
                layer = existing
            } else {
                nodeLayers[node.id]?.removeFromSuperlayer()
                layer = NodeLayer(kind: node.type)
                nodeLayers[node.id] = layer
                worldLayer.addSublayer(layer)
            }
            layer.zPosition = CGFloat(index)
            var extras = NodeExtras()
            if node.type == .group, node.isCollapsed { extras.groupSummary = model.groupSummary(node.id) }
            extras.highlighted = node.id == hoverWormholeId
            extras.remoteSelectionColor = remote[node.id]
            extras.audioPlaying = node.type == .audio && node.id == playingAudioNodeId
            extras.media = model.mediaAvailability(of: node)
            extras.hdr = hdrKind(of: node) != nil
            layer.configure(node, selected: model.selection.contains(node.id), zoom: scale,
                            force: needsFullRender, palette: palette, resolveURL: resolveURL, backingScale: backing,
                            extras: extras)
            if layer.missingMarkIsSymbolOnly, let gone = extras.media {
                missingTips.append(MissingTip(rect: viewRect(fromWorld: node.bounds).integral, text: "\(gone.mark). \(MediaAvailability.whatToDo)"))
            }
            if let request = layer.pendingImageRequest {
                Task { [weak layer, weak self] in
                    guard let image = await ImagePipeline.shared.image(for: request.url, maxPixel: request.maxPixel) else { return }
                    layer?.setImage(image, for: request.url)
                    // The poster read the film: an HDR film gets its mark now.
                    if HDRVideo.knownKind(of: request.url) ?? nil != nil, layer?.showsHDR == false { self?.render() }
                }
            }
        }
        for (id, layer) in nodeLayers where !seen.contains(id) {
            layer.removeFromSuperlayer()
            nodeLayers[id] = nil
        }
        showMissingToolTips(missingTips)
        renderCollaborators()
        renderHandle()
        if let id = editingNodeId, let node = model.nodesByID[id] { layoutEditor(for: node) }
        needsFullRender = false
    }

    private func renderCollaborators() {
        var seen = Set<Int>()
        for c in model.collaborators where c.canvasId == model.currentCanvasId {
            guard let cursor = c.cursor else { continue }
            seen.insert(c.id)
            let layer = cursorLayers[c.id] ?? {
                let l = CollaboratorCursorLayer()
                overlayLayer.addSublayer(l)
                cursorLayers[c.id] = l
                return l
            }()
            layer.configure(name: c.name, colorHex: c.colorHex)
            layer.position = model.viewPoint(fromWorld: cursor)
        }
        for (id, layer) in cursorLayers where !seen.contains(id) {
            layer.removeFromSuperlayer()
            cursorLayers[id] = nil
        }
    }

    // MARK: Resize handle

    /// The single selected node that can be resized, if any.
    private var resizableSelection: CanvasNode? {
        guard canEdit, model.selection.count == 1, let id = model.selection.first, let node = model.nodesByID[id],
              !node.locked, node.canvasId == model.currentCanvasId,
              ![.freehand, .line, .arrow].contains(node.type), editingNodeId == nil,
              !(node.type == .group && node.isCollapsed) else { return nil }
        return node
    }

    private func handleRect(for node: CanvasNode) -> CGRect {
        let corner = model.viewPoint(fromWorld: CGPoint(x: node.x + node.width, y: node.y + node.height))
        let s = Self.handleSize
        return CGRect(x: corner.x - s / 2, y: corner.y - s / 2, width: s, height: s)
    }

    private func renderHandle() {
        guard let node = resizableSelection else { handleLayer.isHidden = true; return }
        handleLayer.isHidden = false
        handleLayer.path = CGPath(roundedRect: handleRect(for: node), cornerWidth: 2, cornerHeight: 2, transform: nil)
    }

    // MARK: Text editing

    private static func editableKey(_ node: CanvasNode) -> String? {
        switch node.type {
        case .stickyNote, .textLabel: "text"
        case .group, .wormhole: "label"
        default: nil
        }
    }

    func beginEditing(_ node: CanvasNode) {
        guard canEdit, !node.locked, let key = Self.editableKey(node) else { return }
        endEditing()
        let tv = NSTextView(frame: .zero)
        tv.string = node.data[key]?.stringValue ?? ""
        editingOriginal = tv.string
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = true
        tv.delegate = self
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        switch node.type {
        case .stickyNote:
            let named = ["yellow": "#fef08a", "green": "#bbf7d0", "blue": "#bfdbfe", "pink": "#fbcfe8", "purple": "#ddd6fe", "orange": "#fed7aa"]
            tv.backgroundColor = NSColor(hex: node.color.map { named[$0] ?? $0 } ?? "#fef08a") ?? .yellow // status:ok category: a note's colour
            tv.textColor = .black
            tv.insertionPointColor = .black
        default:
            // Dynamic colours: the field follows the appearance, also if it changes while typing.
            tv.backgroundColor = .textBackgroundColor
            tv.textColor = .textColor
            tv.insertionPointColor = .textColor
        }
        NSColor.applySparkLinks(to: tv)
        tv.setAccessibilityRole(.textArea)
        let spokenField: String = switch node.type {
        case .stickyNote: L("canvas.edit.noteText")
        case .group: L("canvas.edit.frameName")
        case .wormhole: L("canvas.edit.portalName")
        default: L("canvas.default.text")
        }
        tv.setAccessibilityLabel(spokenField)
        editor = tv
        editingNodeId = node.id
        addSubview(tv)
        layoutEditor(for: node)
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        renderHandle()
    }

    private func layoutEditor(for node: CanvasNode) {
        guard let tv = editor else { return }
        let inset: CGFloat = node.type == .stickyNote ? 12 : (node.type == .textLabel ? 0 : 10)
        let origin = model.viewPoint(fromWorld: CGPoint(x: node.x + inset, y: node.y + inset))
        let height = node.type == .group ? 30 : node.height - inset * 2
        tv.frame = CGRect(x: origin.x, y: origin.y,
                          width: max(40, (node.width - inset * 2) * model.zoom),
                          height: max(24, height * model.zoom))
        let base: CGFloat = switch node.type {
        case .stickyNote: CGFloat(node.data["fontSize"]?.doubleValue ?? 16)
        case .textLabel: CGFloat(node.data["fontSize"]?.doubleValue ?? 18)
        case .group: 18
        default: 16
        }
        tv.font = .systemFont(ofSize: base * model.zoom, weight: .medium)
    }

    /// Commits the editor's text (if changed) and removes it. Text that cannot be saved (a
    /// read-only board, a node locked or deleted meanwhile) is kept on the board's line to be
    /// copied, with the alert sound (`CanvasModel.commitText`).
    func endEditing() {
        guard let tv = editor, let id = editingNodeId else { return }
        let original = editingOriginal
        editor = nil
        editingNodeId = nil
        editingOriginal = nil
        tv.removeFromSuperview()
        editorUndo.removeAllActions()
        let key = model.nodesByID[id].flatMap(Self.editableKey) ?? "text"
        if !model.commitText(tv.string, to: id, key: key, original: original).isSaved { PlaybackMute.alert() }
        window?.makeFirstResponder(self)
        render()
    }

    /// Esc: the editor goes without saving, and the note keeps the text it had. Nothing is
    /// sent and no step is made.
    func cancelEditing() {
        guard let tv = editor else { return }
        // Cleared first, so the end of editing that removing the view sends saves nothing.
        editor = nil
        editingNodeId = nil
        editingOriginal = nil
        tv.removeFromSuperview()
        editorUndo.removeAllActions()
        window?.makeFirstResponder(self)
        render()
    }

    // MARK: Undo

    /// The canvas's own history (`CanvasModel.undoManager`): the Edit menu and ⌘Z reach it
    /// through the project's history for the mode in front (`ProjectUndoScopes.canvas`).
    override var undoManager: UndoManager? { model.undoManager }

    /// A note's text editor types in a history of its own while it is open, so its typing
    /// never lands among the board's steps (the text becomes one step, "Ändra text", when it
    /// closes).
    private let editorUndo = UndoManager()

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        // The same rule as ⌫ and the context menu: a locked node never goes (`canDelete`).
        case #selector(delete(_:)): canEdit && model.canDelete(model.selection)
        default: true
        }
    }

    // MARK: Navigation

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if editor != nil { endEditing() }
        if event.modifierFlags.contains(.command) || (!event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.shift)) {
            // Mouse wheel or ⌘-scroll zooms around the pointer.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            model.zoom(by: 1 + delta, anchor: p)
        } else {
            model.pan(byView: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        }
        render()
    }

    override func magnify(with event: NSEvent) {
        model.zoom(by: 1 + event.magnification, anchor: convert(event.locationInWindow, from: nil))
        render()
    }

    override func smartMagnify(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        model.zoom(by: model.zoom < 0.9 ? 1 / model.zoom : 0.5, anchor: p)
        render()
    }

    // MARK: Pointer

    override func mouseMoved(with event: NSEvent) {
        model.updatePresence(cursor: model.worldPoint(fromView: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        model.updatePresence(cursor: nil)
    }

    override func mouseDown(with event: NSEvent) {
        if editor != nil { endEditing() }
        // A gesture a lost mouse-up left open ends here, so this press is a step of its own.
        model.closeOpenGesture()
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let world = model.worldPoint(fromView: p)
        let handled = resizableSelection.flatMap { handleRect(for: $0).insetBy(dx: -4, dy: -4).contains(p) ? $0 : nil }
        let hit = model.hitTest(world)

        // One rule for what a press does (SparkKit `CanvasPress`): the Hand and the space bar pan
        // and a drawing tool draws, also over the selection's handle (post 72).
        switch CanvasPress.kind(tool: model.tool, spaceHeld: spaceHeld, onHandle: handled != nil, overNode: hit != nil, canEdit: canEdit) {
        // action: canvas.andraStorlekIHornet
        case .resize:
            guard let node = handled else { break }
            let keepAspect = node.type == .image || node.type == .video
            let lockAspect = keepAspect != event.modifierFlags.contains(.option) || event.modifierFlags.contains(.shift)
            drag = .resizing(id: node.id, origin: CGPoint(x: node.x, y: node.y),
                             aspect: lockAspect ? node.width / max(node.height, 1) : nil)
            model.beginGesture(.resize)
            return
        // action: canvas.mellanslagOchDraPanorerar
        case .pan:
            drag = .panning(last: p)
            NSCursor.closedHand.push()
            return
        // action: canvas.pennanPFrihand, canvas.pilRektangelEllipsLinjeA
        case .draw:
            model.selection = []
            drag = .drawing(start: world, points: [.zero], end: world)
            render()
            return
        case .node, .marquee:
            break
        }

        if let node = hit {
            // The small buttons drawn on nodes: open/close a group, play an audio node.
            // At least 24×24 pt on screen at any zoom (`HitTarget`), and the 4 pt around it as before.
            if let button = buttonRect(of: node),
               button.insetBy(dx: -4, dy: -4).contains(world) || HitTarget.expanded(viewRect(fromWorld: button)).contains(p) {
                if node.type == .audio { onToggleAudio?(node) } else if canEdit { model.toggleCollapse(node.id) }
                model.selection = [node.id]
                render()
                return
            }
            // action: canvas.dubbelklickRedigeraTextPaPlats
            if event.clickCount == 2 {
                switch node.type {
                case .wormhole:
                    // Through the wormhole, as in the web client (rename from the context menu).
                    if let target = node.targetCanvasId { model.enterCanvas(target) }
                case .group where node.isCollapsed:
                    if canEdit { model.toggleCollapse(node.id) }
                case .audio:
                    onToggleAudio?(node)
                default:
                    if Self.editableKey(node) != nil, !node.locked, canEdit { beginEditing(node) } else { onOpenNode?(node) }
                }
                render()
                return
            }
            // action: canvas.markeraMedKlickEllerRuta
            if event.modifierFlags.contains(.shift) {
                model.selection.formSymmetricDifference([node.id])
            } else if !model.selection.contains(node.id) {
                model.selection = [node.id]
            }
            // Viewers can select (to look closer, open the lightbox) but not drag.
            guard canEdit else { render(); return }
            // action: canvas.draNoder
            drag = .moving(ids: model.selection, last: world)
            didMoveNodes = false
            model.beginGesture(.move)
        } else {
            if !event.modifierFlags.contains(.shift) { model.selection = [] }
            drag = .marquee(origin: p)
        }
        render()
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .moving(let ids, let last):
            // What was taken at mouse-down, not what is selected now.
            let world = model.worldPoint(fromView: p)
            model.move(ids, by: CGSize(width: world.x - last.x, height: world.y - last.y))
            drag = .moving(ids: ids, last: world)
            didMoveNodes = true
            setTimelineHover(isOverTimeline(p))
            hoverWormholeId = model.wormhole(at: world, excluding: ids)?.id
        case .drawing(let start, var points, _):
            let world = model.worldPoint(fromView: p)
            if model.tool == .pen { points.append(CGPoint(x: world.x - start.x, y: world.y - start.y)) }
            drag = .drawing(start: start, points: points, end: world)
            updateDrawingPreview(start: start, points: points, end: world)
        case .panning(let last):
            model.pan(byView: CGSize(width: p.x - last.x, height: p.y - last.y))
            drag = .panning(last: p)
        case .marquee(let origin):
            let rect = CGRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            marqueeLayer.isHidden = false
            marqueeLayer.path = CGPath(rect: rect, transform: nil)
            CATransaction.commit()
            let a = model.worldPoint(fromView: rect.origin)
            let b = model.worldPoint(fromView: CGPoint(x: rect.maxX, y: rect.maxY))
            model.selection = Set(model.nodes(in: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)).map(\.id))
        case .resizing(let id, let origin, let aspect):
            let world = model.worldPoint(fromView: p)
            var w = max(20, world.x - origin.x)
            var h = max(20, world.y - origin.y)
            if let aspect {
                // Follow whichever axis the pointer moved further along.
                if w / aspect > h { h = w / aspect } else { w = h * aspect }
            }
            model.update(id) { $0.width = w; $0.height = h }
        case nil:
            break
        }
        model.updatePresence(cursor: model.worldPoint(fromView: p))
        render()
    }

    private func isOverTimeline(_ p: CGPoint) -> Bool {
        onDropOnTimeline != nil && timelineZoneHeight > 0 && p.y <= timelineZoneHeight
            && model.selection.contains { model.nodesByID[$0].map { ($0.type == .image || $0.type == .video) && $0.url != nil } ?? false }
    }

    private func setTimelineHover(_ hovering: Bool) {
        guard hovering != hoveringTimeline else { return }
        hoveringTimeline = hovering
        onTimelineHover?(hovering)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if case .panning = drag { NSCursor.pop() }
        if case .moving = drag, isOverTimeline(p) {
            // Dropped onto the timeline: put the media back and make shots of it.
            let media = model.selectedImages
            model.cancelGesture()
            onDropOnTimeline?(media)
            render()
        } else if case .moving(let ids, _) = drag, didMoveNodes {
            let world = model.worldPoint(fromView: p)
            // Released over a wormhole: into its sub-canvas (part of the same undo step).
            if model.dropIntoWormhole(ids, at: world) == nil {
                if model.snapToGrid { model.snapNodesToGrid(ids) }
                model.regroupAfterMove(ids)
            }
        }
        if case .drawing(let start, let points, let end) = drag {
            model.addDrawing(model.tool, from: start, to: end, points: points)
            drawingPreview.isHidden = true
        }
        hoverWormholeId = nil
        didMoveNodes = false
        setTimelineHover(false)
        model.endGesture()
        drag = nil
        marqueeLayer.isHidden = true
        render()
    }

    // MARK: Drawing and node buttons

    private func updateDrawingPreview(start: CGPoint, points: [CGPoint], end: CGPoint) {
        let path = CGMutablePath()
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch model.tool {
        case .pen:
            path.addLines(between: points.map { CGPoint(x: start.x + $0.x, y: start.y + $0.y) })
        case .line:
            path.addLines(between: [start, end])
        case .arrow:
            path.addLines(between: [start, end])
            ShapePath.addArrowHead(to: path, from: start, to: end, length: max(8, model.drawingStrokeWidth * 3))
        case .rectangle: path.addRect(rect)
        case .ellipse: path.addEllipse(in: rect)
        case .select, .pan: break
        }
        let color = NSColor(hex: model.drawingColor).map(palette.legible) ?? palette.text
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawingPreview.strokeColor = color.cgColor
        drawingPreview.lineWidth = model.drawingStrokeWidth
        drawingPreview.path = path
        drawingPreview.isHidden = false
        CATransaction.commit()
    }

    /// World rect of the button drawn on a group (open / close) or an audio node (play).
    func buttonRect(of node: CanvasNode) -> CGRect? {
        switch node.type {
        case .group where node.isCollapsed:
            let card = CanvasNode.collapsedGroupSize
            return CGRect(x: node.x + card.width - 34, y: node.y + (card.height - 26) / 2, width: 26, height: 26)
        case .group:
            return CGRect(x: node.x + node.width - 34, y: node.y + 6, width: 26, height: 26)
        case .audio:
            let side = min(36, node.height - 16)
            return CGRect(x: node.x + 10, y: node.y + (node.height - side) / 2, width: side, height: side)
        default:
            return nil
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menuItems else { return nil }
        // So ⌘Z right after a menu action (e.g. Ta bort) reaches the canvas.
        if editor == nil { window?.makeFirstResponder(self) }
        let world = model.worldPoint(fromView: convert(event.locationInWindow, from: nil))
        return contextMenu(for: model.hitTest(world), at: world)
    }

    /// The right-click menu for `node` (nil: the empty canvas) at `world`; selects the node.
    func contextMenu(for node: CanvasNode?, at world: CGPoint) -> NSMenu? {
        guard let menuItems else { return nil }
        if let node, !model.selection.contains(node.id) {
            model.selection = [node.id]
            render()
        }
        var items = menuItems(node, world)
        // Renaming is the view's business (it owns the in-place editor).
        if let node, canEdit, !node.locked, let key = Self.editableKey(node) {
            let title = key == "label" ? L("canvas.edit.rename") : L("canvas.edit.text")
            // action: canvas.dubbelklickRedigeraTextPaPlats
            items.insert(contentsOf: [.action(title, image: "pencil") { [weak self] _ in self?.beginEditing(node) }, .separator], at: 0)
        }
        return items.isEmpty ? nil : CanvasMenuBuilder.menu(items, at: world)
    }

    /// VoiceOver's "show menu" (VO-⇧-M) on a node: its right-click menu, at the node.
    func showContextMenu(forNode id: String) {
        guard let node = model.nodesByID[id] else { return }
        if editor == nil { window?.makeFirstResponder(self) }
        let world = CGPoint(x: node.x + node.width / 2, y: node.y + node.height / 2)
        guard let menu = contextMenu(for: node, at: world) else { return }
        menu.popUp(positioning: nil, at: viewRect(fromWorld: node.bounds).origin, in: self)
    }

    // MARK: Drop from Finder

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                        options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls
    }

    static let libraryType = NSPasteboard.PasteboardType(CanvasLibraryDrag.pasteboardType)

    private func libraryItem(_ info: NSDraggingInfo) -> CanvasLibraryDrag? {
        info.draggingPasteboard.data(forType: Self.libraryType).flatMap(CanvasLibraryDrag.decode)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if onDropLibrary != nil, libraryItem(sender) != nil { return .copy }
        return onDropFiles != nil && !droppedFiles(sender).isEmpty ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // action: canvas.slappEttBiblioteksobjektPaCanvasen
        if let onDropLibrary, let item = libraryItem(sender) {
            onDropLibrary(item, model.worldPoint(fromView: convert(sender.draggingLocation, from: nil)))
            return true
        }
        let files = droppedFiles(sender)
        guard let onDropFiles, !files.isEmpty else { return false }
        // action: canvas.slappFilerFranFinderPa
        onDropFiles(files, model.worldPoint(fromView: convert(sender.draggingLocation, from: nil)))
        return true
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags
        let noCommand = flags.intersection([.command, .control]).isEmpty
        let plain = noCommand && !flags.contains(.option)
        // Typed characters whatever keys make them ([ ] are ⌥8 / ⌥9 on a Swedish keyboard).
        if noCommand, let typed = event.characters, ["[", "]", "?"].contains(typed) {
            switch typed {
            // action: canvas.bakat
            case "[" where canEdit: model.sendBackward(model.selection)
            // action: canvas.framat
            case "]" where canEdit: model.bringForward(model.selection)
            // action: canvas.kortkommandon
            case "?": onShowShortcuts?()
            default: break
            }
            render()
            return
        }
        if plain, let key = event.charactersIgnoringModifiers?.lowercased(), handlePlainKey(key) {
            render()
            return
        }
        switch event.keyCode {
        // action: canvas.utUrDelcanvas
        case 126 where flags.contains(.command): // ⌘↑: out of the sub-canvas, like Finder's enclosing folder
            if !model.navigateBack() { PlaybackMute.alert() }
            render()
        // action: canvas.escAvmarkerar
        case 53: // esc: deselect and back to the pointer
            model.selection = []
            model.tool = .select
            render()
        // action: canvas.mellanslagOchDraPanorerar
        case 49: // space
            spacePan.keyDown()
        // action: canvas.raderarMarkerade
        case 51, 117: // delete, forward delete
            deleteSelection()
            render()
        // action: canvas.returnRedigerarLappensText, canvas.returnOppnarBildVideoI
        case 36 where model.selection.count == 1, 76 where model.selection.count == 1:
            // Return: edit the selected note's text, or open the selected image, video or 3D
            // model in the lightbox (what a double-click does). `CanvasReturnKey` decides.
            switch CanvasReturnKey.action(selection: model.selection, node: { self.model.nodesByID[$0] }, canEdit: canEdit) {
            case .edit(let id): if let node = model.nodesByID[id] { beginEditing(node) }
            case .open(let id): if let node = model.nodesByID[id] { onOpenNode?(node) }
            case .nothing, nil: break
            }
        default:
            switch event.charactersIgnoringModifiers {
            // action: canvas.verktygetMarkeraV
            case "v" where !event.modifierFlags.contains(.command): model.tool = .select
            // action: canvas.verktygetPanoreraH
            case "h" where !event.modifierFlags.contains(.command): model.tool = .pan
            // action: canvas.0OchFAnpassar
            case "0" where event.modifierFlags.contains(.command):
                model.zoomToFit(); render()
            // action: canvas.action
            case "+" where event.modifierFlags.contains(.command), "=" where event.modifierFlags.contains(.command):
                model.zoomIn(); render()
            // action: canvas.action
            case "-" where event.modifierFlags.contains(.command):
                model.zoomOut(); render()
            default: super.keyDown(with: event)
            }
        }
    }

    /// The web client's single-key shortcuts. Returns false for keys it doesn't use.
    private func handlePlainKey(_ key: String) -> Bool {
        // action: canvas.pennanPFrihand, canvas.pilRektangelEllipsLinjeA
        let drawing: [String: CanvasModel.Tool] = ["p": .pen, "a": .arrow, "r": .rectangle, "o": .ellipse, "l": .line]
        if let tool = drawing[key] {
            guard canEdit else { return false }
            model.tool = tool
            return true
        }
        switch key {
        // action: canvas.gRutnat
        case "g": model.showGrid.toggle()
        // action: canvas.mMinikarta
        case "m": model.showMinimap.toggle()
        // action: canvas.0OchFAnpassar
        case "f": model.zoomToFit()
        // action: canvas.nyLappN
        case "n" where canEdit: model.addStickyNote()
        // action: canvas.nyTextT
        case "t" where canEdit: model.addTextLabel()
        // action: canvas.nyPortalW
        case "w" where canEdit: model.addWormhole(centredAt: model.placementCenter)
        default: return false
        }
        return true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spacePan.keyUp() }
    }

    // action: canvas.aMarkeraAlla
    override func selectAll(_ sender: Any?) {
        model.selection = Set(model.visibleNodes.map(\.id))
        render()
    }

    @objc func delete(_ sender: Any?) {
        deleteSelection()
        render()
    }

    /// ⌫ and Redigera › Radera: what may go goes; a locked node stays, and the board says so
    /// (`CanvasModel.deleteNodes`), with the alert sound when nothing went.
    private func deleteSelection() {
        guard canEdit else { PlaybackMute.alert(); return }
        guard !model.selection.isEmpty else { return }
        if model.deleteNodes(model.selection).removesNothing { PlaybackMute.alert() }
    }
}

extension CanvasNSView: NSTextViewDelegate, NSMenuItemValidation {
    /// The note editor's typing history (`editorUndo`).
    func undoManager(for view: NSTextView) -> UndoManager? { editorUndo }

    func textDidEndEditing(_ notification: Notification) {
        endEditing()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            // Esc gives back what was there, as when renaming in the Finder;
            // ⌘Return, a click outside and the end of editing save.
            cancelEditing()
            return true
        }
        if selector == #selector(insertNewline(_:)), NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            endEditing()
            return true
        }
        return false
    }
}
