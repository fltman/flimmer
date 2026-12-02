import Foundation
import CoreGraphics

/// A remote collaborator's live state (cursor, selection) on a canvas.
public struct Collaborator: Sendable, Identifiable, Equatable {
    public var id: Int
    public var name: String
    public var colorHex: String
    public var avatarURL: String?
    public var cursor: CGPoint?
    public var selection: [String]
    public var canvasId: String?

    public init(id: Int, name: String, colorHex: String, avatarURL: String? = nil,
                cursor: CGPoint? = nil, selection: [String] = [], canvasId: String? = nil) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.avatarURL = avatarURL
        self.cursor = cursor
        self.selection = selection
        self.canvasId = canvasId
    }
}

/// Changes coming from the shared canvas document.
public enum CanvasSyncEvent: Sendable {
    /// Full state after (re)connecting.
    case snapshot([CanvasNode])
    /// Nodes added or replaced remotely.
    case upserted([CanvasNode])
    /// Nodes removed remotely.
    case removed([String])
    /// Remote collaborators changed.
    case collaborators([Collaborator])
    case connectionChanged(isConnected: Bool)
    /// The project went to the trash while the connection was open: the server refuses every
    /// change from now on and closes the connection (it is not opened again).
    case projectTrashed
    /// The user was taken out of the project while the connection was open (the frame `removed`,
    /// block 403→404): nothing more is sent, and the connection is not opened again.
    case accessRemoved
    /// The server refused the connection itself (404, or 403 from an older server): it is not
    /// tried again; whether the project is still there is for `ProjectAccess` to ask.
    case connectionRefused
}

/// Transport for realtime canvas collaboration.
///
/// The web client shares canvases through a Yjs document whose root `Y.Map("nodes")` maps
/// node id → JSON-encoded `CanvasNode` (last writer wins per node). Implementations of this
/// protocol hide how the native client reaches that document — a Yjs-compatible CRDT
/// library (e.g. yrs bindings) or a server-side JSON bridge — so the rest of the app does
/// not depend on that choice.
public protocol CanvasSync: AnyObject, Sendable {
    /// Stream of remote changes. Finishes when `disconnect()` is called.
    var events: AsyncStream<CanvasSyncEvent> { get }

    func connect() async throws
    func disconnect() async

    func upsert(_ nodes: [CanvasNode]) async
    func remove(_ ids: [String]) async

    /// Broadcast local presence (cursor in world coordinates, selection).
    func updatePresence(cursor: CGPoint?, selection: [String], canvasId: String?) async
}
