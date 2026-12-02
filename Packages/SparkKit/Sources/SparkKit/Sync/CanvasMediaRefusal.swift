import Foundation

/// A CANVAS SAVE THE SERVER REFUSED FOR A FILE THE USER CANNOT REACH (the server's
/// `lib/canvas-media.ts`): 404 `not_found`, `what: "media"`, with `nodeId` (the first node that
/// names such a file), `nodeIds` (every one, at most 100) and `field` (where in the node). The
/// server wrote nothing of that save.
///
/// It is not "the project is gone" (the other 404 of a canvas save) and not a failure to send
/// again: the same nodes would be refused the same way. So (`CanvasSaver`):
///  - the refused nodes' changes stay in the canvas journal on this Mac (they are not confirmed,
///    not retired, not discarded), and are NOT put back in the canvas's pending changes, so the
///    window's two-second loop does not send them again; a later edit of such a node sends it
///    once more (and is refused once more, if it still names the file);
///  - the rest of the save is put back and goes with the next save, without the refused nodes;
///  - the window says which node it is, with Välj noden (`ProjectSession.mediaRefusal`).
public struct CanvasMediaRefusal: Equatable, Sendable {
    /// The refused nodes, the server's first one first; never empty.
    public let nodeIds: [String]
    /// Where in the first node (`data.url`), when the server said.
    public let field: String?

    public init?(_ error: any Error) {
        guard case APIError.server(404, _, let answer?) = error, answer.code == ServerErrorCode.notFound.rawValue,
              answer.what == "media", let first = answer.nodeId, !first.isEmpty else { return nil }
        var ids = [first]
        for id in answer.nodeIds ?? [] where !id.isEmpty && !ids.contains(id) { ids.append(id) }
        nodeIds = ids
        field = answer.field
    }

    public init(nodeIds first: String, _ more: [String] = [], field: String? = nil) {
        var ids = [first]
        for id in more where !ids.contains(id) { ids.append(id) }
        nodeIds = ids
        self.field = field
    }

    public var firstNodeId: String { nodeIds[0] }

    /// The window's line: which node, and that the change is kept.
    public func message(nodeName: String?) -> String {
        let name = nodeName ?? firstNodeId
        return nodeIds.count == 1
            ? L("canvas.mediaRefused.one", name)
            : L("canvas.mediaRefused.many", String(nodeIds.count), name)
    }

    public static var selectTitle: String { L("canvas.mediaRefused.select") }
    public static var selectHelp: String { L("canvas.mediaRefused.selectHelp") }
    public static var dismissTitle: String { L("canvas.mediaRefused.dismiss") }

    /// Selects the refused nodes the canvas has (on the canvas of the first), as Visa does after
    /// Släng (`CanvasDiscardReveal.take`). False when the canvas has none of them.
    @MainActor @discardableResult
    public func select(in canvas: CanvasModel) -> Bool {
        let ids = nodeIds.filter { canvas.nodesByID[$0] != nil }
        guard let first = ids.first, let node = canvas.nodesByID[first] else { return false }
        if node.canvasId != canvas.currentCanvasId { canvas.enterCanvas(node.canvasId) }
        canvas.selection = Set(ids)
        return true
    }
}
