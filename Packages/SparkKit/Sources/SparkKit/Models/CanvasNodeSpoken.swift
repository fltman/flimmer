import Foundation

/// What VoiceOver says for a node on the canvas (the canvas exposes each node as an
/// accessibility element), in the app's language, matching the names the canvas tools use.
extension CanvasNode {
    /// Whether the node shows a film. NOT the same as `type == .video`: an uploaded film is an
    /// `image` node whose address is a film file (as the web client made them, and as every
    /// project already has them), so the node's type cannot be asked. This is the one answer,
    /// by the address (`APIClient.isFilmFile`), that the menus, the lightbox, the drawing and
    /// the exports already go by.
    public var isFilm: Bool { type == .video || (type == .image && (url.map(APIClient.isFilmFile) ?? false)) }

    /// The kind of node: "Bild", "Film", "Lapp", "Ram", … ("Image", "Film", "Sticky note", "Frame" in English). By what the node shows, not by its
    /// stored type alone: an uploaded film and a 3D model are both `image` nodes.
    public var spokenKind: String {
        switch type {
        case .image, .video: isFilm ? L("canvasNode.kind.film") : (isModel3D ? L("canvasNode.kind.model3D") : L("canvasNode.kind.image"))
        case .stickyNote: L("canvasNode.kind.note")
        case .textLabel: L("canvasNode.kind.text")
        case .group: L("canvasNode.kind.frame")
        case .freehand: L("canvasNode.kind.drawing")
        case .arrow: L("canvasNode.kind.arrow")
        case .line: L("canvasNode.kind.line")
        case .wormhole: L("canvasNode.kind.portal")
        case .audio: L("canvasNode.kind.sound")
        case .shape:
            switch data["shapeType"]?.stringValue ?? data["shape"]?.stringValue {
            case "ellipse", "circle": L("canvasNode.kind.ellipse")
            default: L("canvasNode.kind.rectangle")
            }
        }
    }

    /// The kind and what the node says or shows: "Lapp: Ring Anna", "Bild: Ett torg i gryningen",
    /// "Ram: Akt 1, hopfälld", "Rektangel, låst".
    public var spokenLabel: String {
        let keys = ["text", "label", "prompt", "originalName", "filename", "description"]
        let detail = keys.lazy
            .compactMap { self.data[$0]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
            .map { $0.count > 120 ? String($0.prefix(119)) + "…" : $0 }
        // The kind with what it says, then each state as a word of its own (a list for VoiceOver, not a sentence).
        var parts = [detail.map { L("canvasNode.spoken.withDetail", spokenKind, $0) } ?? spokenKind]
        if type == .group, isCollapsed { parts.append(L("canvasNode.spoken.collapsed")) }
        if locked { parts.append(L("canvasNode.spoken.locked")) }
        return parts.joined(separator: ", ")
    }

    /// What a script finds the node by: the node's id never changes, its label does.
    public var accessibilityIdentifier: String { "canvas.node.\(id)" }

    /// The identifier of the small button drawn on the node, if it has one: a sound's play
    /// button is `canvasAudio.play.<node id>` (also while it plays and reads "Pausa"), a
    /// frame's open/close is `canvas.group.toggle.<node id>`.
    public var buttonAccessibilityIdentifier: String? {
        switch type {
        case .audio: "canvasAudio.play.\(id)"
        case .group: "canvas.group.toggle.\(id)"
        default: nil
        }
    }

    /// The small button drawn on a group (open/close) or an audio node (play/pause), if any.
    public func spokenButtonLabel(playing: Bool = false) -> String? {
        let name = data["label"]?.stringValue ?? data["originalName"]?.stringValue ?? data["filename"]?.stringValue
        let named = name.flatMap { $0.isEmpty ? nil : $0 }
        switch type {
        case .group:
            if let named { return isCollapsed ? L("canvasNode.button.expand.named", named) : L("canvasNode.button.collapse.named", named) }
            return isCollapsed ? L("canvasNode.button.expand") : L("canvasNode.button.collapse")
        case .audio:
            if let named { return playing ? L("canvasNode.button.pause.named", named) : L("canvasNode.button.play.named", named) }
            return playing ? L("canvasNode.button.pause") : L("canvasNode.button.play")
        default: return nil
        }
    }
}
