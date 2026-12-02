import Foundation

/// What a mouse-down on the canvas does, in one place (post 72): the Hand tool or a held
/// space bar pans, a drawing tool draws, the corner handle of the selection resizes only with
/// the select tool, and otherwise the node under the pointer is taken or a selection rectangle
/// starts. The pointer's shape asks the same function, so the press and the pointer never say
/// different things (Glimmer's `HandleZones`).
public enum CanvasPress {
    public enum Kind: Sendable, Equatable {
        case pan, draw, resize, node, marquee
    }

    public static func kind(tool: CanvasModel.Tool, spaceHeld: Bool, onHandle: Bool, overNode: Bool, canEdit: Bool) -> Kind {
        if tool == .pan || spaceHeld { return .pan }
        if tool.isDrawing, canEdit { return .draw }
        if onHandle, canEdit { return .resize }
        return overNode ? .node : .marquee
    }
}
