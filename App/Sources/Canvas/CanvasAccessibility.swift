import AppKit
import SparkKit

/// A node on the canvas as VoiceOver sees it. The canvas draws nodes as layers, so without
/// these the board is one empty group. Pressing a node selects it (a portal goes through);
/// a group's open/close and an audio node's play button are child buttons.
nonisolated final class CanvasNodeAccessibilityElement: NSAccessibilityElement, @unchecked Sendable {
    let nodeId: String
    /// Set and called on the main thread only (AppKit sends accessibility actions there).
    nonisolated(unsafe) var onPress: (@MainActor () -> Void)?

    init(nodeId: String) {
        self.nodeId = nodeId
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        MainActor.assumeIsolated { onPress() }
        return true
    }

    /// Shows the node's right-click menu (after the accessibility call returns: the menu runs
    /// its own event loop).
    nonisolated(unsafe) var onShowMenu: (@MainActor () -> Void)?

    override func accessibilityPerformShowMenu() -> Bool {
        guard let onShowMenu else { return false }
        DispatchQueue.main.async { MainActor.assumeIsolated { onShowMenu() } }
        return true
    }
}

extension CanvasNSView {
    /// The accessibility elements for the visible nodes, in drawing order (back to front),
    /// reusing the elements of nodes that were there before so VoiceOver keeps its place.
    func nodeAccessibilityElements() -> [Any] {
        guard let model else { return [] }
        let nodes = model.visibleNodes
        var kept: [String: CanvasNodeAccessibilityElement] = [:]
        var result: [Any] = []
        for node in nodes {
            let element = accessibilityNodeElements[node.id] ?? CanvasNodeAccessibilityElement(nodeId: node.id)
            kept[node.id] = element
            configure(element, for: node)
            result.append(element)
        }
        accessibilityNodeElements = kept
        return result
    }

    private func configure(_ element: CanvasNodeAccessibilityElement, for node: CanvasNode) {
        element.setAccessibilityParent(self)
        // An `NSAccessibilityElement` made by hand is DISABLED until it says otherwise: every
        // node on the board was read "dimmed", as something that cannot be acted on. A node
        // can: pressing it selects it (Return then opens it, ⌫ deletes it), and its menu is
        // the right-click menu. A locked node is still enabled: it can be selected and unlocked.
        element.setAccessibilityEnabled(true)
        // "Parent space" is read bottom-up even though this view is flipped.
        let frame = viewRect(fromWorld: node.bounds)
        element.setAccessibilityFrameInParentSpace(CGRect(x: frame.minX, y: bounds.height - frame.maxY,
                                                          width: frame.width, height: frame.height))
        // A file that is not on the server any more is said with the node's name.
        // An HDR film says that it is shown and rendered in SDR (`HDRVideo`), as its mark does.
        let spoken = hdrKind(of: node) != nil ? "\(node.spokenLabel), \(HDRVideo.notice(serverToneMaps: serverToneMaps))" : node.spokenLabel
        element.setAccessibilityLabel(spoken)
        if let gone = model.mediaAvailability(of: node) { element.setAccessibilityLabel("\(spoken), \(gone.spoken)") }
        // The whole message as the node's help too: at a small zoom the mark is the warning sign alone.
        let goneHelp = model.mediaAvailability(of: node).map { "\($0.mark). \(MediaAvailability.whatToDo)" }
        element.setAccessibilityHelp(goneHelp)
        element.setAccessibilitySelected(model.selection.contains(node.id))
        element.setAccessibilityIdentifier(node.accessibilityIdentifier)
        let id = node.id
        element.onShowMenu = { [weak self] in self?.showContextMenu(forNode: id) }
        switch node.type {
        case .wormhole:
            element.setAccessibilityRole(.button)
            element.setAccessibilityHelp(L("canvas.a11y.enterPortal"))
            element.onPress = { [weak self] in
                guard let self, let target = self.model.nodesByID[id]?.targetCanvasId else { return }
                self.model.enterCanvas(target)
                self.render()
            }
        case .stickyNote, .textLabel:
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityValue(node.text ?? "")
            element.onPress = { [weak self] in self?.selectForAccessibility(id) }
        case .group, .audio:
            element.setAccessibilityRole(.group)
            element.onPress = { [weak self] in self?.selectForAccessibility(id) }
        default:
            element.setAccessibilityRole(.image)
            element.onPress = { [weak self] in self?.selectForAccessibility(id) }
        }
        // What a double click does, as an action of its own (VoiceOver's actions rotor): a
        // picture or a film opens in the viewer.
        if node.type == .image || node.type == .video, node.url != nil, onOpenNode != nil {
            element.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: node.isFilm ? L("canvas.a11y.openFilm") : L("common.open")) { [weak self] in
                guard let self, let current = self.model.nodesByID[id] else { return false }
                self.onOpenNode?(current)
                return true
            }])
        } else {
            element.setAccessibilityCustomActions(nil)
        }
        element.setAccessibilityChildren([buttonElement(for: node, in: element), missingMarkElement(for: node, in: element)].compactMap { $0 })
    }

    /// The mark of a file the server no longer has, as an element of its own under the node,
    /// with the same identifier as the mark in every panel (`media.missingMark`): the canvas
    /// draws the mark in a layer, so nothing in the tree said it was there. Its label is the
    /// state's words ("Originalet finns inte kvar" for a picture shown from its thumbnail with
    /// the strip; "Filen finns inte kvar på servern" for the plate with nothing left).
    private func missingMarkElement(for node: CanvasNode, in parent: CanvasNodeAccessibilityElement) -> NSAccessibilityElement? {
        guard node.type == .image || node.type == .video || node.type == .audio, let gone = model.mediaAvailability(of: node) else { return nil }
        let mark = NSAccessibilityElement()
        mark.setAccessibilityParent(parent)
        mark.setAccessibilityEnabled(true)
        mark.setAccessibilityRole(.staticText)
        mark.setAccessibilityLabel(gone.mark)
        mark.setAccessibilityValue(gone.mark)
        mark.setAccessibilityHelp("\(gone.mark). \(MediaAvailability.whatToDo)")
        mark.setAccessibilityIdentifier(MissingMediaMarkIdentifier.mark)
        if let window { mark.setAccessibilityFrame(window.convertToScreen(convert(viewRect(fromWorld: node.bounds), to: nil))) }
        return mark
    }

    /// The group's open/close or the audio node's play button, as a child of the node.
    private func buttonElement(for node: CanvasNode, in parent: CanvasNodeAccessibilityElement) -> NSAccessibilityElement? {
        guard let world = buttonRect(of: node),
              let label = node.spokenButtonLabel(playing: playingAudioNodeId == node.id),
              node.type == .audio || canEdit else { return nil }
        let button = CanvasNodeAccessibilityElement(nodeId: node.id)
        button.setAccessibilityParent(parent)
        button.setAccessibilityEnabled(true)
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(label)
        // Found by the node's id, not by a label that follows the file's name and the state.
        button.setAccessibilityIdentifier(node.buttonAccessibilityIdentifier)
        // In screen coordinates: a frame "in parent space" under another element is not flipped
        // like this view. Refreshed whenever VoiceOver asks the canvas for its children.
        if let window {
            // At least 24×24 pt at any zoom, like the pointer's own area (`HitTarget`).
            button.setAccessibilityFrame(window.convertToScreen(convert(HitTarget.expanded(viewRect(fromWorld: world)), to: nil)))
        }
        let id = node.id
        button.onPress = { [weak self] in
            guard let self, let current = self.model.nodesByID[id] else { return }
            if current.type == .audio { self.onToggleAudio?(current) } else if self.canEdit { self.model.toggleCollapse(id) }
            self.render()
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        return button
    }

    private func selectForAccessibility(_ id: String) {
        model.selection = [id]
        // The canvas takes the keyboard, so the keys act on what was chosen (Return opens it,
        // ⌫ deletes it, ⌘D duplicates it).
        if editor == nil { window?.makeFirstResponder(self) }
        render()
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    /// A rectangle in world coordinates, in this (flipped) view's coordinates.
    func viewRect(fromWorld rect: CGRect) -> CGRect {
        let origin = model.viewPoint(fromWorld: rect.origin)
        return CGRect(x: origin.x, y: origin.y, width: rect.width * model.zoom, height: rect.height * model.zoom)
    }
}
