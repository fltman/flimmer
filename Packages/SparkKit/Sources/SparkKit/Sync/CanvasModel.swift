import Foundation
import CoreGraphics
import Observation

/// Observable state for one project canvas: nodes, selection, viewport and collaborators.
///
/// Local edits are applied immediately and forwarded to `sync`; remote events from
/// `sync.events` are folded in via `apply(_:)`. Like the web client, the client that makes
/// an edit is the one that persists it: the owner observes `isDirty` and drains
/// `takePendingChanges()` into an incremental save.
@MainActor
@Observable
public final class CanvasModel {
    public private(set) var nodesByID: [String: CanvasNode] = [:]
    public var selection: Set<String> = []
    /// Wormhole sub-canvas currently shown; `nil` = root.
    public var currentCanvasId: String?
    public private(set) var collaborators: [Collaborator] = []
    public private(set) var isConnected = false
    public private(set) var isDirty = false
    /// The server said that the project went to the trash while it was open here.
    public private(set) var projectInTrash = false
    /// True when the user may only look (a viewer, or the cached state while offline). Every
    /// local edit is refused here, whatever the UI offers: nothing is added, moved, resized,
    /// changed, removed, undone or drawn. Remote changes (`apply`) still arrive.
    public var isReadOnly = false {
        didSet { if isReadOnly, tool.isDrawing { tool = .select } }
    }
    /// A line the board shows: what a key did not do and why (a locked node that ⌫ left), or a
    /// note's text that could not be saved, kept here to be copied (`CanvasNotice`). Nil: none.
    public var notice: CanvasNotice?
    /// The person making the local edits. When set, added nodes get `createdBy…` and edited
    /// ones `editedBy…` in their data (`NodeHistory.stamped`); nil writes no stamps.
    @ObservationIgnored public var editor: CanvasEditor?
    /// The clock for those stamps (tests set it).
    @ObservationIgnored public var now: () -> Date = { Date() }
    @ObservationIgnored private var pendingUpserts: Set<String> = []
    @ObservationIgnored private var pendingRemovals: Set<String> = []
    /// Where every local change is kept on this Mac until the server has confirmed it (fix
    /// block 3, `CanvasJournal`): recorded in `commit` and `removeNodes`, the two ways every
    /// local edit goes (also undo, redo, an agent's and a sibling's change). Nil: nothing kept.
    @ObservationIgnored public var journal: CanvasJournal?
    /// Edits made while the sync connection was down. The bridge can't deliver those, and
    /// the snapshot that follows a reconnect would otherwise silently undo them.
    @ObservationIgnored private var offlineUpserts: Set<String> = []
    @ObservationIgnored private var offlineRemovals: Set<String> = []

    /// World point shown at the view's origin, and zoom factor (0.05 ... 5).
    public var viewportOrigin: CGPoint = .zero
    public var zoom: CGFloat = 1 {
        didSet {
            // @Observable turns this into a computed property, so re-assigning re-enters
            // didSet; only write when out of range to avoid infinite recursion.
            let clamped = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            if clamped != zoom { zoom = clamped }
        }
    }
    public static let zoomRange: ClosedRange<CGFloat> = 0.05...5

    /// Size of the canvas view in points, kept up to date by the view.
    ///
    /// A new size re-fits a canvas that is still as a fit left it (like new `contentInsets`):
    /// a notice above the project takes its room from the canvas view, and without a new fit
    /// the nodes at the bottom ended up under the zoom control and the prompt bar.
    @ObservationIgnored public var viewSize: CGSize = CGSize(width: 800, height: 600) {
        didSet {
            guard viewSize != oldValue, viewSize.width > 0, viewSize.height > 0, fitStates[currentCanvasId] == .automatic else { return }
            zoomToFit()
        }
    }

    /// Pointer tool: select and move nodes, pan the board, or draw (the web client's drawing
    /// tools: pen, arrow, rectangle, ellipse, line).
    public enum Tool: String, Sendable, CaseIterable {
        case select, pan, pen, arrow, rectangle, ellipse, line

        public var isDrawing: Bool { self != .select && self != .pan }
    }
    public var tool: Tool = .select
    /// Colour (hex) and stroke width of what the drawing tools make; the web client's defaults.
    public var drawingColor = CanvasDrawing.defaultColor
    public var drawingStrokeWidth: Double = 4

    // View options (the web client's `viewOptions`); the app remembers them between launches.
    /// The project's originals that the server no longer has (`MissingMediaIndex`), read when
    /// the project opens. Empty against a server that does not say: nothing is marked.
    public var missingMedia = MissingMediaIndex()

    /// Nil for a node whose file is there (or about which nothing is known).
    public func mediaAvailability(of node: CanvasNode) -> MediaAvailability? {
        // Every node that shows a file: a picture, a film, a 3D model (an `image` node), a sound.
        guard !missingMedia.isEmpty, node.type == .image || node.type == .video || node.type == .audio else { return nil }
        return missingMedia.availability(nodeId: node.id, assetId: node.data["assetId"]?.stringValue, url: node.url)
    }

    public var showGrid = true
    public var showMinimap = true
    public var snapToGrid = false
    public static let gridSize: Double = 50

    /// Filters: only nodes of this type, and only nodes whose text matches. Groups and
    /// wormholes always show, as in the web client.
    public var typeFilter: CanvasNode.Kind?
    public var searchQuery = ""
    public var isFiltering: Bool { typeFilter != nil || !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty }

    /// One step of the way back from a sub-canvas: the canvas (`nil` = root) and its name.
    public struct Crumb: Sendable, Hashable, Identifiable {
        public var canvasId: String?
        public var label: String
        public var id: String { canvasId ?? "" }

        public init(canvasId: String?, label: String) {
            self.canvasId = canvasId
            self.label = label
        }
    }
    /// Canvases entered on the way to the current one, root first (the current one excluded).
    public private(set) var canvasStack: [Crumb] = []
    @ObservationIgnored private var savedViewports: [String?: CanvasFit.Viewport] = [:]

    /// Parts of the view covered by floating controls (timeline strip, prompt bar, tool
    /// palette), in view points. Fitting keeps the content clear of them. Changing the
    /// insets re-fits a canvas that is still as a fit left it (see `FitState`).
    @ObservationIgnored public var contentInsets = CanvasFit.Insets() {
        didSet {
            guard contentInsets != oldValue, fitStates[currentCanvasId] == .automatic else { return }
            zoomToFit()
        }
    }

    /// `automatic`: the canvas shows what a fit gave it (the fit on open, or the user's own
    /// "Anpassa", ⌘0, the command) and nobody has zoomed, panned or edited since; a change of
    /// the room (the view's size, the controls' insets) fits it again. `user`: the user has
    /// put the view somewhere or is working in it; nothing moves it behind their back.
    private enum FitState { case automatic, user }
    /// For checks: `automatic` (as a fit left it: fitted again when the room changes), `user`
    /// (the user has navigated or edited), `none` (never fitted).
    public var fitStateName: String {
        switch fitStates[currentCanvasId] {
        case .automatic: "automatic"
        case .user: "user"
        case nil: "none"
        }
    }
    /// Per (sub-)canvas: as a fit left it, or left where the user put it.
    @ObservationIgnored private var fitStates: [String?: FitState] = [:]

    /// World point at the centre of the visible area.
    public var visibleCenter: CGPoint {
        worldPoint(fromView: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    /// Selected image nodes (with a URL), in selection-independent stable order.
    public var selectedImages: [CanvasNode] {
        selection.compactMap { nodesByID[$0] }
            .filter { ($0.type == .image || $0.type == .video) && $0.url != nil }
            .sorted { ($0.x, $0.y) < ($1.x, $1.y) }
    }

    @ObservationIgnored private let sync: CanvasSync?
    @ObservationIgnored private var listenTask: Task<Void, Never>?

    public init(nodes: [CanvasNode] = [], sync: CanvasSync? = nil) {
        self.sync = sync
        nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    }

    /// Nodes shown on the current (sub-)canvas, back to front: those that pass the filters
    /// and are not inside a collapsed group. Wormholes lie at the bottom, as in the web
    /// client, so things can be dragged onto them.
    public var visibleNodes: [CanvasNode] {
        let filtering = isFiltering
        return nodesByID.values
            .filter { node in
                guard node.canvasId == currentCanvasId else { return false }
                if let groupId = node.groupId, nodesByID[groupId]?.isCollapsed == true { return false }
                return !filtering || node.matches(type: typeFilter, query: searchQuery)
            }
            .sorted { a, b in
                let aw = a.type == .wormhole, bw = b.type == .wormhole
                if aw != bw { return aw }
                return (a.zIndex, a.id) < (b.zIndex, b.id)
            }
    }

    /// Everything on the current (sub-)canvas, filtered or not (wormholes excluded), for the
    /// "12 av 40" counter.
    public var currentCanvasNodeCount: Int {
        nodesByID.values.count { $0.canvasId == currentCanvasId && $0.type != .wormhole }
    }

    public var allNodes: [CanvasNode] { Array(nodesByID.values) }

    // MARK: Sub-canvases (wormholes)

    /// The name of a sub-canvas: the label of the wormhole that leads to it.
    public func canvasLabel(_ canvasId: String?) -> String {
        guard let canvasId else { return L("canvasNode.rootCanvas") }
        let label = nodesByID.values.first { $0.type == .wormhole && $0.targetCanvasId == canvasId }?.label
        return label.flatMap { $0.isEmpty ? nil : $0 } ?? L("canvasNode.subCanvas")
    }

    /// The way from the root to the current canvas, current last.
    public var breadcrumb: [Crumb] {
        canvasStack.map { Crumb(canvasId: $0.canvasId, label: canvasLabel($0.canvasId)) }
            + [Crumb(canvasId: currentCanvasId, label: canvasLabel(currentCanvasId))]
    }

    /// Every sub-canvas that exists: the targets of all wormholes, and canvases that still
    /// hold nodes although their wormhole is gone (so nothing is ever out of reach).
    public var subCanvases: [Crumb] {
        var ids = Set<String>()
        for node in nodesByID.values {
            if let id = node.canvasId { ids.insert(id) }
            if node.type == .wormhole, let id = node.targetCanvasId { ids.insert(id) }
        }
        return ids.map { Crumb(canvasId: $0, label: canvasLabel($0)) }
            .sorted { ($0.label.lowercased(), $0.id) < ($1.label.lowercased(), $1.id) }
    }

    /// Number of nodes on a (sub-)canvas.
    public func nodeCount(onCanvas canvasId: String?) -> Int {
        nodesByID.values.count { $0.canvasId == canvasId }
    }

    /// Shows another (sub-)canvas. Going to a canvas that is already on the way back pops
    /// back to it instead of nesting deeper, so two wormholes pointing at each other cannot
    /// build an endless trail (as `navigateToCanvas` in the web client). Each canvas keeps
    /// its own viewport; one seen for the first time opens fitted to its content.
    public func enterCanvas(_ canvasId: String?) {
        guard canvasId != currentCanvasId else { return }
        if let index = canvasStack.firstIndex(where: { $0.canvasId == canvasId }) {
            canvasStack.removeSubrange(index...)
        } else if canvasId == nil {
            canvasStack = []
        } else {
            canvasStack.append(Crumb(canvasId: currentCanvasId, label: canvasLabel(currentCanvasId)))
        }
        show(canvasId)
    }

    /// One step back towards the root. Returns false on the root canvas.
    @discardableResult
    public func navigateBack() -> Bool {
        guard let previous = canvasStack.popLast() else {
            guard currentCanvasId != nil else { return false }
            show(nil)   // entered without a trail (e.g. from the list of all sub-canvases)
            return true
        }
        show(previous.canvasId)
        return true
    }

    public func navigateToRoot() { enterCanvas(nil) }

    private func show(_ canvasId: String?) {
        savedViewports[currentCanvasId] = CanvasFit.Viewport(zoom: zoom, origin: viewportOrigin)
        currentCanvasId = canvasId
        selection = []
        if let saved = savedViewports[canvasId] {
            zoom = saved.zoom
            viewportOrigin = saved.origin
        } else {
            zoom = 1
            viewportOrigin = .zero
            fitOnFirstOpen()
        }
    }

    // MARK: Sync lifecycle

    public func start() async {
        guard let sync, listenTask == nil else { return }
        listenTask = Task { [weak self] in
            for await event in sync.events {
                self?.apply(event)
            }
        }
        do { try await sync.connect() } catch { isConnected = false }
    }

    public func stop() async {
        listenTask?.cancel()
        listenTask = nil
        await sync?.disconnect()
    }

    /// The channel's refused connection turned out not to mean the project is gone
    /// (`ProjectAccess`'s probe answered 200): it is opened once more.
    public func reconnect() async {
        guard let sync, listenTask != nil else { return }
        do { try await sync.connect() } catch { isConnected = false }
    }

    /// What the canvas channel says about the user's access (block 403→404): its frame `removed`,
    /// its `trashed`, its refused connection. The project's session reports it to `ProjectAccess`.
    @ObservationIgnored public var onAccess: (@MainActor (ProjectAccess.Signal) -> Void)?

    public func apply(_ event: CanvasSyncEvent) {
        switch event {
        case .snapshot(let nodes):
            // Keep local-only nodes if the shared doc is empty (first collaborator seeds it
            // from the REST snapshot, mirroring the web client).
            if nodes.isEmpty, !nodesByID.isEmpty, !isReadOnly {
                let seed = allNodes
                Task { await sync?.upsert(seed) }
            } else {
                // Edits made while disconnected win over the snapshot (last writer wins, as
                // for any concurrent edit) and are sent now that the connection is back.
                let kept = offlineUpserts.compactMap { nodesByID[$0] }
                let removed = offlineRemovals
                nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
                for node in kept { nodesByID[node.id] = node }
                for id in removed { nodesByID[id] = nil }
                selection.formIntersection(nodesByID.keys)
                // The journal's base follows the server's canvas, for the nodes it does not have.
                if !nodes.isEmpty { journal?.serverCanvas(nodes) }
                if !kept.isEmpty { Task { await sync?.upsert(kept) } }
                if !removed.isEmpty { Task { await sync?.remove(Array(removed)) } }
            }
            offlineUpserts = []
            offlineRemovals = []
        case .upserted(let nodes):
            for node in nodes { nodesByID[node.id] = node }
            journal?.serverChanged(upserts: nodes, removals: [])
        case .removed(let ids):
            for id in ids { nodesByID[id] = nil }
            selection.subtract(ids)
            journal?.serverChanged(upserts: [], removals: ids)
        case .collaborators(let list):
            collaborators = list
        case .projectTrashed:
            // Nothing can be changed from here: the server refuses it. What was not saved yet
            // stays counted (`unsavedChanges`) for the one who closes the project to say.
            projectInTrash = true
            isReadOnly = true
            onAccess?(.trashed(byName: ""))
        case .accessRemoved:
            // The same for a user taken out of the project (block 403→404).
            isReadOnly = true
            onAccess?(.removedFrame)
        case .connectionRefused:
            onAccess?(.handshakeRefused)
        case .connectionChanged(let connected):
            isConnected = connected
        }
    }

    // MARK: Local edits

    /// Adds a node as one undo step, named after what it is ("Ny lapp") unless `step` says.
    public func add(_ node: CanvasNode, step: CanvasStep? = nil) {
        var node = node
        if node.zIndex == 0 { node.zIndex = (nodesByID.values.map(\.zIndex).max() ?? 0) + 1 }
        if let currentCanvasId, node.canvasId == nil { node.data["canvasId"] = .string(currentCanvasId) }
        commit([node], step: step ?? .adding([node]))
    }

    /// Changes a node as one undo step named `step` ("Ändra text"; "Ändra objekt" when nothing
    /// better is known).
    public func update(_ id: String, step: CanvasStep = .change, _ change: (inout CanvasNode) -> Void) {
        guard var node = nodesByID[id] else { return }
        change(&node)
        commit([node], step: step)
    }

    /// Moves the given nodes by a world-space delta, skipping locked ones. A group takes its
    /// children along (`CanvasGroup.tsx` in the web client).
    public func move(_ ids: Set<String>, by delta: CGSize) {
        let unlocked = ids.filter { nodesByID[$0]?.locked == false }
        let moved = withGroupChildren(unlocked).compactMap { nodesByID[$0] }.filter { !$0.locked }.map { node -> CanvasNode in
            var n = node
            n.x += delta.width
            n.y += delta.height
            return n
        }
        commit(moved, step: .move)
    }

    /// Removes the nodes that may go: never a locked one (`deletion(of:)`).
    public func remove(_ ids: Set<String>) {
        removeNodes(deletion(of: ids).removable)
    }

    private func removeNodes(_ removable: Set<String>) {
        guard !removable.isEmpty, !isReadOnly else { return }
        let before = snapshot(removable)
        for id in removable { nodesByID[id] = nil }
        recordEdit(before: before, step: .delete(removable.count))
        selection.subtract(removable)
        pendingUpserts.subtract(removable)
        pendingRemovals.formUnion(removable)
        if sync != nil, !isConnected {
            offlineUpserts.subtract(removable)
            offlineRemovals.formUnion(removable)
        }
        isDirty = true
        journal?.record(before: before, after: Dictionary(uniqueKeysWithValues: removable.map { ($0, CanvasNode?.none) }), canvas: { allNodes })
        let list = Array(removable)
        Task { await sync?.remove(list) }
    }

    /// Replaces the whole canvas (restoring a version) as one undoable step.
    public func replaceAll(with nodes: [CanvasNode]) {
        let keep = Set(nodes.map(\.id))
        beginGesture(.restoreVersion)
        removeNodes(Set(nodesByID.keys).subtracting(keep))
        commit(nodes)
        endGesture()
    }

    public func bringToFront(_ ids: Set<String>) {
        var top = nodesByID.values.map(\.zIndex).max() ?? 0
        let raised = ids.compactMap { nodesByID[$0] }.sorted { $0.zIndex < $1.zIndex }.map { node -> CanvasNode in
            top += 1
            var n = node
            n.zIndex = top
            return n
        }
        commit(raised, step: .bringToFront)
    }

    /// Local changes since the last call, for an incremental save. Clears `isDirty`.
    public func takePendingChanges() -> (upserts: [CanvasNode], removals: [String]) {
        let upserts = pendingUpserts.compactMap { nodesByID[$0] }
        let removals = Array(pendingRemovals)
        pendingUpserts = []
        pendingRemovals = []
        isDirty = false
        return (upserts, removals)
    }

    /// What has not been saved to the server yet, counted without taking it: nodes added or
    /// changed, and nodes removed (edits made while the connection was down included).
    public var unsavedChanges: (changed: Int, removed: Int) {
        (pendingUpserts.union(offlineUpserts).filter { nodesByID[$0] != nil }.count, pendingRemovals.union(offlineRemovals).count)
    }

    /// Re-queues changes whose save failed so the next save retries them.
    public func requeue(upserts: [CanvasNode], removals: [String]) {
        for node in upserts where nodesByID[node.id] != nil { pendingUpserts.insert(node.id) }
        pendingRemovals.formUnion(removals.filter { nodesByID[$0] == nil })
        if !pendingUpserts.isEmpty || !pendingRemovals.isEmpty { isDirty = true }
    }

    /// Changes the server has confirmed that did not come from this canvas's own queue (the
    /// journal's replay, or Ta serverns: `CanvasJournalReplay`): shown and shared with the others
    /// on the canvas, not saved again and not an undo step. While the connection is down they win
    /// over the snapshot that follows, as edits made offline do.
    public func adoptSaved(upserts: [CanvasNode], removals: [String]) {
        guard !upserts.isEmpty || !removals.isEmpty else { return }
        for node in upserts { nodesByID[node.id] = node }
        for id in removals { nodesByID[id] = nil }
        selection.subtract(removals)
        if sync != nil, !isConnected {
            for node in upserts { offlineUpserts.insert(node.id); offlineRemovals.remove(node.id) }
            for id in removals { offlineUpserts.remove(id); offlineRemovals.insert(id) }
        }
        if !upserts.isEmpty { Task { await sync?.upsert(upserts) } }
        if !removals.isEmpty { Task { await sync?.remove(removals) } }
    }

    /// A save from a window of this project that has closed, which the server took after this
    /// window had read its canvas (the user chose Stopp while the window waited for it:
    /// `PreviousCanvasSaveWait`, block reopen): shown for every node this canvas has not changed
    /// since (a change here is newer, and its own save sends it), as `adoptSaved`.
    public func adoptLanded(upserts: [CanvasNode], removals: [String]) {
        let mine = pendingUpserts.union(pendingRemovals).union(offlineUpserts).union(offlineRemovals)
        adoptSaved(upserts: upserts.filter { !mine.contains($0.id) }, removals: removals.filter { !mine.contains($0) })
    }

    /// Applies a change that is not the user's own edit (e.g. an AI description that arrived
    /// from the server): saved and synced like any edit, but not an undo step.
    func commitWithoutHistory(_ nodes: [CanvasNode]) {
        let was = applyingHistory
        let fit = fitStates[currentCanvasId]
        applyingHistory = true
        commit(nodes)
        applyingHistory = was
        fitStates[currentCanvasId] = fit
    }

    func commit(_ nodes: [CanvasNode], step: CanvasStep = .change) {
        guard !nodes.isEmpty, !isReadOnly else { return }
        // Who added or changed what, for the node's history (moves and stacking aren't edits).
        let nodes = editor.map { editor in
            let date = now()
            return nodes.map { NodeHistory.stamped($0, previous: nodesByID[$0.id], by: editor, at: date) }
        } ?? nodes
        // A local edit means the user is working here: never auto-fit under them.
        fitStates[currentCanvasId] = .user
        let before = snapshot(Set(nodes.map(\.id)))
        defer { recordEdit(before: before, step: step) }
        for node in nodes {
            nodesByID[node.id] = node
            pendingUpserts.insert(node.id)
            pendingRemovals.remove(node.id)
            if sync != nil, !isConnected {
                offlineUpserts.insert(node.id)
                offlineRemovals.remove(node.id)
            }
        }
        isDirty = true
        journal?.record(before: before, after: Dictionary(nodes.map { ($0.id, Optional($0)) }, uniquingKeysWith: { _, new in new }), canvas: { allNodes })
        Task { await sync?.upsert(nodes) }
    }

    // MARK: Undo / redo

    /// One undoable step: node states before and after (nil = absent), its name, and what else
    /// the step did outside the canvas (`CanvasUndoHook`).
    final class Step {
        let before: [String: CanvasNode?]
        let after: [String: CanvasNode?]
        let name: CanvasStep
        var hook: CanvasUndoHook?

        init(before: [String: CanvasNode?], after: [String: CanvasNode?], name: CanvasStep, hook: CanvasUndoHook?) {
            self.before = before
            self.after = after
            self.name = name
            self.hook = hook
        }

        /// What the Edit menu calls it: the hook's name when the step does something outside
        /// the canvas too, else the step's own.
        var title: String { hook?.name ?? name.title }
    }

    /// The canvas's own history. Every step is one entry with its name ("Flytta",
    /// "Ny lapp", "Ta bort 2 objekt"), so the Edit menu shows it and ⌘Z undoes exactly what the
    /// menu says when the canvas is in front (`ProjectUndoScopes.canvas`). Steps are registered
    /// as explicit groups (`UndoManager.separateStep`), so they never join another step, also
    /// when they arrive outside an event (an agent's request, a finished upload or generation).
    @ObservationIgnored public let undoManager: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = CanvasModel.historyLimit
        return manager
    }()
    /// The steps on the manager's undo and redo stacks, in order (it does not show its own).
    @ObservationIgnored private var undoSteps: [Step] = []
    @ObservationIgnored private var redoSteps: [Step] = []
    /// Bumped on every step, undo and redo, so views that read `canUndo` follow.
    private var historyRevision = 0

    /// An open gesture: the node states from before its first change, its name (the outermost
    /// gesture's, or the first named change inside a nameless one), and how many gestures are
    /// open inside each other. Only the outermost `endGesture` registers.
    private struct Gesture {
        var before: [String: CanvasNode?] = [:]
        var step: CanvasStep
        var depth = 1
    }
    @ObservationIgnored private var gesture: Gesture?
    @ObservationIgnored private var applyingHistory = false
    /// The hook the next step gets (`add(_:undoHook:)`, `update(_:undoHook:_:)`).
    @ObservationIgnored private var pendingHook: CanvasUndoHook?
    /// The last step registered.
    @ObservationIgnored private var lastStep: Step?
    static let historyLimit = 200

    /// Keys of a node's data that are how it is shown, not what it is: a frame folded up and its
    /// open size. They are saved and shared, but never an undo step, and an undo never writes
    /// them (⌘Z of a move does not open a frame that is folded up now).
    public static let viewStateKeys: Set<String> = ["collapsed", "_expandedWidth", "_expandedHeight"]

    public var canUndo: Bool { _ = historyRevision; return !isReadOnly && undoManager.canUndo }
    public var canRedo: Bool { _ = historyRevision; return !isReadOnly && undoManager.canRedo }

    /// Groups all edits until `endGesture()` (e.g. a drag) into one undo step named `step`.
    /// Gestures may be opened inside each other (a drop into a portal inside a drag): they are
    /// one step, named by the outermost one, registered when the outermost ends.
    public func beginGesture(_ step: CanvasStep = .change) {
        if var open = gesture {
            open.depth += 1
            if open.step == .change { open.step = step }
            gesture = open
        } else {
            gesture = Gesture(step: step)
        }
    }

    public func endGesture() {
        guard var open = gesture else { return }
        open.depth -= 1
        guard open.depth <= 0 else { gesture = open; return }
        gesture = nil
        push(before: open.before, step: open.step)
    }

    /// Ends a gesture left open, however deep (a mouse-up that never came), so that the next
    /// one starts afresh and is its own step.
    public func closeOpenGesture() {
        guard let open = gesture else { return }
        gesture = nil
        push(before: open.before, step: open.step)
    }

    /// Makes the edits in `body` an undo step of their own, also while the user is in the middle
    /// of a gesture (a drag). For changes that are not the user's gesture: an agent API request,
    /// a sibling round trip (Glimmer's cover), a finished upload or generation, a new version
    /// from a linked app. Without it such a change, arriving between two mouse events of a
    /// drag, became part of the drag's step (one ⌘Z took both back), and `add(_:undoHook:)`
    /// refused it. The gesture goes on afterwards and is still its own step.
    @discardableResult
    public func separateStep<T>(_ body: () throws -> T) rethrows -> T {
        guard let open = gesture else { return try body() }
        gesture = nil
        defer { gesture = open }
        return try body()
    }

    /// True between `beginGesture()` and `endGesture()`.
    public var isInGesture: Bool { gesture != nil }

    /// Reverts everything changed since `beginGesture()` without recording history
    /// (e.g. a drag that ended by dropping nodes onto the timeline).
    public func cancelGesture() {
        guard let open = gesture else { return }
        gesture = nil
        restoreWhole(open.before)
    }

    public func undo() {
        guard !isReadOnly, undoManager.canUndo else { return }
        undoManager.undo()
    }

    public func redo() {
        guard !isReadOnly, undoManager.canRedo else { return }
        undoManager.redo()
    }

    /// Adds a node as one undo step together with what `hook` does outside the canvas (an
    /// upload, the project's picture): ⌘Z takes the node away and runs `hook.undo`, ⇧⌘Z puts
    /// it back and runs `hook.redo`. The step is called `hook.name`. Returns false when nothing
    /// was added (read-only, or inside a gesture: use `separateStep`).
    @discardableResult
    public func add(_ node: CanvasNode, undoHook hook: CanvasUndoHook) -> Bool {
        let previous = lastStep
        pendingHook = hook
        add(node)
        pendingHook = nil
        guard let step = lastStep, step !== previous, step.after.keys.contains(node.id) else { return false }
        return true
    }

    /// Changes a node as one undo step together with what `hook` does outside the canvas (a new
    /// version from a linked editor: ⌘Z also takes the version and its upload back). Returns
    /// false when nothing changed (no such node, read-only, or the change changed nothing).
    @discardableResult
    public func update(_ id: String, undoHook hook: CanvasUndoHook, _ change: (inout CanvasNode) -> Void) -> Bool {
        let previous = lastStep
        pendingHook = hook
        update(id, change)
        pendingHook = nil
        guard let step = lastStep, step !== previous, step.after.keys.contains(id) else { return false }
        return true
    }

    /// The name of the step ⌘Z would undo, when it is one with a hook.
    public var undoHookName: String? {
        guard undoManager.canUndo, let top = undoSteps.last, undoManager.undoActionName == top.title else { return nil }
        return top.hook?.name
    }

    private func snapshot(_ ids: Set<String>) -> [String: CanvasNode?] {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, nodesByID[$0]) })
    }

    private func recordEdit(before: [String: CanvasNode?], step: CanvasStep) {
        guard !applyingHistory else { return }
        if var open = gesture {
            // Keep the state from the *first* change in the gesture.
            for (id, state) in before where open.before.index(forKey: id) == nil { open.before[id] = state }
            if open.step == .change { open.step = step }
            gesture = open
        } else {
            push(before: before, step: step)
        }
    }

    private func push(before: [String: CanvasNode?], step name: CanvasStep) {
        let after = snapshot(Set(before.keys))
        guard !before.isEmpty, before.keys.contains(where: { before[$0]! != after[$0]! }) else { return }
        let step = Step(before: before, after: after, name: name, hook: pendingHook)
        pendingHook = nil
        lastStep = step
        undoSteps.append(step)
        if undoSteps.count > Self.historyLimit { undoSteps.removeFirst(undoSteps.count - Self.historyLimit) }
        redoSteps.removeAll()
        register(step, back: true)
        historyRevision += 1
    }

    /// Registers `step` on the manager: `back` undoes it (⌘Z), otherwise redoes it (⇧⌘Z).
    /// Running it registers the opposite, the way UndoManager wants it (while undoing, what is
    /// registered is the redo).
    private func register(_ step: Step, back: Bool) {
        undoManager.separateStep {
            undoManager.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.run(step, back: back) }
            }
            undoManager.setActionName(step.title)
        }
    }

    private func run(_ step: Step, back: Bool) {
        if back {
            if let i = undoSteps.lastIndex(where: { $0 === step }) { undoSteps.remove(at: i) }
            redoSteps.append(step)
        } else {
            if let i = redoSteps.lastIndex(where: { $0 === step }) { redoSteps.remove(at: i) }
            undoSteps.append(step)
        }
        register(step, back: !back)
        restore(step, back: back)
        if back { step.hook?.undo() } else { step.hook?.redo() }
        historyRevision += 1
    }

    /// Puts a step's nodes back (`back`) or forward, writing only what the step changed: the
    /// fields that differ between the step's two states, over the node as it is now. A change
    /// someone else made meanwhile to another field (their text, while ⌘Z takes back a move)
    /// stays. The way a node is shown (`viewStateKeys`) is never written.
    private func restore(_ step: Step, back: Bool) {
        let from = back ? step.after : step.before
        let target = back ? step.before : step.after
        var write: [CanvasNode] = []
        var gone: Set<String> = []
        for (id, wanted) in target {
            guard let wanted else {
                if nodesByID[id] != nil { gone.insert(id) }
                continue
            }
            guard let had = from[id] ?? nil, var now = nodesByID[id] else {
                write.append(wanted)
                continue
            }
            if had.x != wanted.x { now.x = wanted.x }
            if had.y != wanted.y { now.y = wanted.y }
            if had.width != wanted.width { now.width = wanted.width }
            if had.height != wanted.height { now.height = wanted.height }
            if had.rotation != wanted.rotation { now.rotation = wanted.rotation }
            if had.zIndex != wanted.zIndex { now.zIndex = wanted.zIndex }
            if had.locked != wanted.locked { now.locked = wanted.locked }
            if had.groupId != wanted.groupId { now.groupId = wanted.groupId }
            for key in Set(had.data.keys).union(wanted.data.keys)
            where !Self.viewStateKeys.contains(key) && had.data[key] != wanted.data[key] {
                now.data[key] = wanted.data[key]
            }
            if now != nodesByID[id] { write.append(now) }
        }
        applyingHistory = true
        defer { applyingHistory = false }
        commit(write)
        removeNodes(gone)
    }

    /// Puts the nodes back exactly as `states` has them, without a step (a cancelled gesture).
    private func restoreWhole(_ states: [String: CanvasNode?]) {
        applyingHistory = true
        defer { applyingHistory = false }
        commit(states.values.compactMap { $0 })
        removeNodes(Set(states.filter { $0.value == nil }.map(\.key)).filter { nodesByID[$0] != nil })
    }

    // MARK: Presence

    public func updatePresence(cursor: CGPoint?) {
        let selection = Array(selection)
        let canvasId = currentCanvasId
        Task { await sync?.updatePresence(cursor: cursor, selection: selection, canvasId: canvasId) }
    }

    // MARK: Geometry

    /// Topmost visible node at a world point. An open group is a frame around other things,
    /// so whatever lies inside it wins, wherever the group is in the stacking order; thin
    /// drawn lines get a few points of slack (more when zoomed out).
    public func hitTest(_ world: CGPoint) -> CanvasNode? {
        let slack = 6 / max(zoom, 0.05)
        func contains(_ node: CanvasNode) -> Bool {
            switch node.type {
            case .freehand, .line, .arrow:
                let half = max(slack, (node.data["strokeWidth"]?.doubleValue ?? 2) / 2 + 2)
                return node.bounds.insetBy(dx: -half, dy: -half).contains(world)
            default:
                return node.bounds.contains(world)
            }
        }
        let nodes = visibleNodes
        func isFrame(_ node: CanvasNode) -> Bool { node.type == .group && !node.isCollapsed }
        return nodes.last { !isFrame($0) && contains($0) } ?? nodes.last { isFrame($0) && contains($0) }
    }

    public func nodes(in worldRect: CGRect) -> [CanvasNode] {
        visibleNodes.filter { node in
            let b = node.bounds
            // A straight horizontal or vertical line has an empty rectangle.
            return worldRect.intersects(b.insetBy(dx: b.width == 0 ? -0.5 : 0, dy: b.height == 0 ? -0.5 : 0))
        }
    }

    public func worldPoint(fromView p: CGPoint) -> CGPoint {
        CGPoint(x: viewportOrigin.x + p.x / zoom, y: viewportOrigin.y + p.y / zoom)
    }

    public func viewPoint(fromWorld p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - viewportOrigin.x) * zoom, y: (p.y - viewportOrigin.y) * zoom)
    }

    /// Zooms keeping the world point under `anchor` (view coordinates) fixed.
    public func zoom(by factor: CGFloat, anchor: CGPoint) {
        let before = worldPoint(fromView: anchor)
        zoom *= factor
        viewportOrigin = CGPoint(x: before.x - anchor.x / zoom, y: before.y - anchor.y / zoom)
        fitStates[currentCanvasId] = .user
    }

    /// Scrolls the board by a view-space distance.
    public func pan(byView delta: CGSize) {
        viewportOrigin.x -= delta.width / zoom
        viewportOrigin.y -= delta.height / zoom
        fitStates[currentCanvasId] = .user
    }

    // MARK: Zoom commands (toolbar, menu bar, keyboard)

    /// Zoom as a whole percentage, for display.
    public var zoomPercent: Int { Int((zoom * 100).rounded()) }

    /// Centre of the part of the view not covered by floating controls, in view points.
    public var unobscuredCenter: CGPoint {
        let rect = CanvasFit.availableRect(viewSize: viewSize, insets: contentInsets)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    /// World point at the centre of the unobscured area: where new things are placed.
    public var placementCenter: CGPoint { worldPoint(fromView: unobscuredCenter) }

    public func zoomIn() { zoom(to: CanvasFit.step(from: zoom, up: true)) }
    public func zoomOut() { zoom(to: CanvasFit.step(from: zoom, up: false)) }
    /// 100 %, keeping the centre of the unobscured area in place.
    public func resetZoom() { zoom(to: 1) }

    /// Sets the zoom, keeping the centre of the unobscured area in place.
    public func zoom(to value: CGFloat) {
        guard zoom > 0 else { return }
        zoom(by: value / zoom, anchor: unobscuredCenter)
    }

    /// Bounding box of the nodes on the current (sub-)canvas; nil when it is empty.
    public var contentBounds: CGRect? {
        let frames = visibleNodes.map(\.bounds)
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Fits all visible nodes into the part of the view not covered by floating controls
    /// (`viewSize` minus `contentInsets`). Never zooms in past 100 %.
    ///
    /// THE one fit: the button, ⌘0, the menu, the command (palette, agent) and the fit when a
    /// project opens all come here. (The command used a second function that ignored the
    /// insets, and left a node under the minimap.)
    public func zoomToFit(padding: CGFloat = 48) {
        guard let bounds = contentBounds,
              let fit = CanvasFit.viewport(content: bounds, viewSize: viewSize, insets: contentInsets, padding: padding)
        else { return }
        zoom = fit.zoom
        viewportOrigin = fit.origin
        // Fitted: it stays fitted when the room changes, until the user navigates or edits.
        fitStates[currentCanvasId] = .automatic
    }

    /// Runs `body` (an edit that is not the user's own: an agent API request) without ending
    /// the fitted state: a canvas that was fitted is fitted again when the room changes, e.g.
    /// when the notice about that very request appears above the project.
    @discardableResult
    public func keepingFit<T>(_ body: () throws -> T) rethrows -> T {
        let fit = fitStates[currentCanvasId]
        defer { fitStates[currentCanvasId] = fit }
        return try body()
    }

    /// Fits the current (sub-)canvas the first time it is shown with content. Returns true
    /// when it changed the viewport. Call when the view has its real size.
    @discardableResult
    public func fitOnFirstOpen() -> Bool {
        guard fitStates[currentCanvasId] == nil, viewSize.width > 0, viewSize.height > 0, contentBounds != nil else { return false }
        zoomToFit()
        return true
    }
}

/// Pure viewport maths for fitting content into a view partly covered by overlays.
public enum CanvasFit {
    /// Edges of the view covered by floating controls, in view points.
    public struct Insets: Sendable, Hashable {
        public var top: CGFloat
        public var leading: CGFloat
        public var bottom: CGFloat
        public var trailing: CGFloat
        /// Something floating in the top trailing corner of what the edges leave (the minimap):
        /// its width and height with the room around it. Fitted content is never put under it.
        public var cornerWidth: CGFloat
        public var cornerHeight: CGFloat

        public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0,
                    cornerWidth: CGFloat = 0, cornerHeight: CGFloat = 0) {
            self.top = top
            self.leading = leading
            self.bottom = bottom
            self.trailing = trailing
            self.cornerWidth = cornerWidth
            self.cornerHeight = cornerHeight
        }
    }

    public struct Viewport: Sendable, Hashable {
        public var zoom: CGFloat
        /// World point shown at the view's top-left corner.
        public var origin: CGPoint
    }

    /// Zoom levels the − / + buttons step through.
    public static let stops: [CGFloat] = [0.05, 0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 5]

    /// The next stop above or below `zoom` (a hair of tolerance, so 100 % → 125 %, not 100 %).
    public static func step(from zoom: CGFloat, up: Bool) -> CGFloat {
        if up { return stops.first { $0 > zoom * 1.01 } ?? stops[stops.count - 1] }
        return stops.last { $0 < zoom * 0.99 } ?? stops[0]
    }

    /// The view minus the insets. Insets that leave less than 80 pt in a direction are
    /// ignored in that direction (a tiny window, where the overlays cover everything anyway).
    public static func availableRect(viewSize: CGSize, insets: Insets = Insets()) -> CGRect {
        var rect = CGRect(origin: .zero, size: viewSize)
        if viewSize.width - insets.leading - insets.trailing >= 80 {
            rect.origin.x = insets.leading
            rect.size.width = viewSize.width - insets.leading - insets.trailing
        }
        if viewSize.height - insets.top - insets.bottom >= 80 {
            rect.origin.y = insets.top
            rect.size.height = viewSize.height - insets.top - insets.bottom
        }
        return rect
    }

    /// The zoom and origin that centre `content` in the unobscured part of the view with
    /// `padding` around it. Never zooms in past `maxZoom`. Nil for an empty view.
    ///
    /// With something in the top trailing corner (`Insets.cornerWidth`/`cornerHeight`, the
    /// minimap): when the centred content would lie under it, the content is fitted beside it
    /// or below it instead, whichever shows it larger. (After a fit the minimap covered the
    /// node in the top right corner.)
    public static func viewport(content: CGRect, viewSize: CGSize, insets: Insets = Insets(), padding: CGFloat = 48,
                                maxZoom: CGFloat = 1, zoomRange: ClosedRange<CGFloat> = 0.05...5) -> Viewport? {
        guard insets.cornerWidth > 0, insets.cornerHeight > 0 else {
            return plainViewport(content: content, viewSize: viewSize, insets: insets, padding: padding, maxZoom: maxZoom, zoomRange: zoomRange)
        }
        var edges = insets
        edges.cornerWidth = 0; edges.cornerHeight = 0
        guard let plain = plainViewport(content: content, viewSize: viewSize, insets: edges, padding: padding, maxZoom: maxZoom, zoomRange: zoomRange) else { return nil }
        let available = availableRect(viewSize: viewSize, insets: edges)
        let corner = CGRect(x: available.maxX - insets.cornerWidth, y: available.minY, width: insets.cornerWidth, height: insets.cornerHeight)
        // Where the content lands in the view with the plain fit.
        let shown = CGRect(x: (content.minX - plain.origin.x) * plain.zoom, y: (content.minY - plain.origin.y) * plain.zoom,
                           width: content.width * plain.zoom, height: content.height * plain.zoom)
        // A corner the edges leave no real room beside or below (a tiny window) is not avoided.
        guard shown.intersects(corner), available.width - insets.cornerWidth >= 80, available.height - insets.cornerHeight >= 80 else { return plain }
        var beside = edges, below = edges
        beside.trailing += insets.cornerWidth
        below.top += insets.cornerHeight
        let a = plainViewport(content: content, viewSize: viewSize, insets: beside, padding: padding, maxZoom: maxZoom, zoomRange: zoomRange)
        let b = plainViewport(content: content, viewSize: viewSize, insets: below, padding: padding, maxZoom: maxZoom, zoomRange: zoomRange)
        guard let a, let b else { return a ?? b ?? plain }
        return b.zoom > a.zoom ? b : a
    }

    private static func plainViewport(content: CGRect, viewSize: CGSize, insets: Insets, padding: CGFloat,
                                      maxZoom: CGFloat, zoomRange: ClosedRange<CGFloat>) -> Viewport? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        let available = availableRect(viewSize: viewSize, insets: insets)
        // Padding shrinks with the area, so a small window still shows the content.
        let pad = max(0, min(padding, min(available.width, available.height) / 4))
        let scale = min((available.width - pad * 2) / max(content.width, 1),
                        (available.height - pad * 2) / max(content.height, 1))
        let zoom = min(max(min(scale, maxZoom), zoomRange.lowerBound), zoomRange.upperBound)
        return Viewport(zoom: zoom, origin: CGPoint(x: content.midX - available.midX / zoom,
                                                    y: content.midY - available.midY / zoom))
    }
}

/// What a canvas undo step also does outside the canvas (`CanvasModel.add(_:undoHook:)`).
public struct CanvasUndoHook {
    public var name: String
    public var undo: @MainActor () -> Void
    public var redo: @MainActor () -> Void

    public init(name: String, undo: @escaping @MainActor () -> Void, redo: @escaping @MainActor () -> Void) {
        self.name = name
        self.undo = undo
        self.redo = redo
    }
}
