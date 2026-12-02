import CoreGraphics
import Foundation
import Observation

/// What bringing the cover into Flimmer needs from the server: the free asset upload (a cover
/// is made from what the project already has, its title and its sound, so it is uploaded as a
/// derivative and never analysed, also on a server with `AUTO_ANALYZE_UPLOADS=true`:
/// `AssetUploadKind.version`), which project an asset belongs to, the project's picture, saving the canvas at once
/// and the asset trash (`AssetTrashing`). `APIClient` does it; tests use a fake.
public protocol CoverAssetEditing: AssetTrashing {
    /// Uploads the file as a project asset; its URL and, when the server can find it, its id.
    func uploadCover(_ file: URL, workspaceId: String, projectId: String) async throws -> (url: String, assetId: String?)
    /// Moves an asset into a project, or out of every project (nil).
    func setAssetProject(_ assetId: String, projectId: String?) async throws
    /// The project's picture on the start page (nil: none).
    func projectImage(projectId: String) async throws -> String?
    func replaceProjectImage(projectId: String, with url: String?) async throws
    /// The canvas's incremental save, right now: a node that is gone has to be gone on the
    /// server too before the asset it showed can go to the trash.
    func saveCanvasChanges(projectId: String, upsert: [CanvasNode], remove: [String]) async throws
}

extension APIClient: CoverAssetEditing {
    public func uploadCover(_ file: URL, workspaceId: String, projectId: String) async throws -> (url: String, assetId: String?) {
        // Nobody asked for an analysis of the cover, whoever started the round trip (the user
        // in the Copilot, or an agent): said here, not left to the default.
        guard let uploaded = try await upload(files: [file], workspaceId: workspaceId, projectId: projectId, as: .version).first else {
            throw APIError.server(status: 500, message: L("coverImport.noFile"))
        }
        return (uploaded.url, try? await lookupAsset(url: uploaded.url).id)
    }

    public func setAssetProject(_ assetId: String, projectId: String?) async throws {
        try await moveAsset(assetId, toProject: projectId)
    }

    public func projectImage(projectId: String) async throws -> String? {
        let project: JSONValue = try await get("/api/projects/\(projectId)")
        return project["thumbnailUrl"]?.stringValue
    }

    public func replaceProjectImage(projectId: String, with url: String?) async throws {
        /// `{"thumbnailUrl": null}` clears it; the synthesized encoding would leave the key out.
        struct Body: Encodable {
            let thumbnailUrl: String?
            enum CodingKeys: String, CodingKey { case thumbnailUrl }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(thumbnailUrl, forKey: .thumbnailUrl)
            }
        }
        let _: JSONValue = try await patch("/api/projects/\(projectId)", Body(thumbnailUrl: url))
    }
}

/// The cover on the canvas and everything its one undo step does: the canvas node, the project
/// picture when the user chose "Använd som projektbild" (the earlier picture comes back on ⌘Z),
/// and the upload. ⌘Z first removes what uses the upload (the picture, and the node, saved to
/// the server at once) and then puts the asset in the server's trash; ⇧⌘Z takes it out of the
/// trash and puts the uses back. A server without the trash keeps today's behaviour: the asset
/// is only taken out of the project (and put back). Server calls run one after another.
@MainActor
@Observable
public final class CoverHistory {
    public let nodeId: String
    public let url: String
    public let assetId: String?
    public let projectId: String
    @ObservationIgnored let editing: any CoverAssetEditing
    /// The step is undone: the cover is off the canvas.
    public private(set) var isUndone = false
    public private(set) var isProjectImage = false
    @ObservationIgnored private var previousProjectImage: String?
    @ObservationIgnored private var pending: Task<Void, Never>?
    public private(set) var lastError: String?
    /// Told when a server call of undo or redo failed.
    @ObservationIgnored public var onError: (@MainActor (String) -> Void)?

    public static var actionName: String { L("coverImport.actionName") }

    public init(nodeId: String, url: String, assetId: String?, projectId: String, editing: any CoverAssetEditing) {
        self.nodeId = nodeId
        self.url = url
        self.assetId = assetId
        self.projectId = projectId
        self.editing = editing
    }

    /// For `CanvasModel.add(_:undoHook:)`. The canvas's undo stack keeps the history alive.
    public var hook: CanvasUndoHook {
        CanvasUndoHook(name: Self.actionName, undo: { [self] in undo() }, redo: { [self] in redo() })
    }

    /// "Använd som projektbild": the cover becomes the project's picture, in the same undo step.
    public func useAsProjectImage() async throws {
        guard !isUndone, !isProjectImage else { return }
        await idle()
        let previous = try await editing.projectImage(projectId: projectId)
        try await editing.replaceProjectImage(projectId: projectId, with: url)
        previousProjectImage = previous
        isProjectImage = true
    }

    /// Waits for the server calls of the last undo or redo.
    public func idle() async { await pending?.value }

    func undo() {
        isUndone = true
        let (editing, assetId, projectId, nodeId) = (editing, assetId, projectId, nodeId)
        let restore = isProjectImage ? Optional(previousProjectImage) : nil
        chain {
            // The uses first: the project picture, and the node (the canvas's own save may
            // not have run yet).
            if let restore { try await editing.replaceProjectImage(projectId: projectId, with: restore) }
            guard let assetId else { return }
            try await editing.saveCanvasChanges(projectId: projectId, upsert: [], remove: [nodeId])
            if try await editing.trashAsset(assetId) == .unsupported {
                try await editing.setAssetProject(assetId, projectId: nil)
            }
        }
    }

    func redo() {
        isUndone = false
        let (editing, assetId, projectId, url) = (editing, assetId, projectId, url)
        let again = isProjectImage
        chain {
            if let assetId, try await editing.restoreAsset(assetId) == .unsupported {
                try await editing.setAssetProject(assetId, projectId: projectId)
            }
            // The node comes back with the canvas's redo (and its save).
            if again { try await editing.replaceProjectImage(projectId: projectId, with: url) }
        }
    }

    private func chain(_ work: @escaping @Sendable () async throws -> Void) {
        let previous = pending
        pending = Task { [weak self] in
            await previous?.value
            do { try await work() } catch {
                let message = error.localizedDescription
                self?.lastError = message
                self?.onError?(message)
            }
        }
    }
}

/// Where the cover goes on the canvas: to the right of the story's scenes (the canvas nodes
/// that show its shots' takes or its audio clips), else to the right of everything on the
/// canvas, else in the middle of the view.
public enum CoverPlacement {
    public static let side: CGFloat = 300
    public static let gap: CGFloat = 40

    @MainActor
    public static func storyFrames(on canvas: CanvasModel, mediaURLs: Set<String>, audioTrackIds: Set<String>) -> [CGRect] {
        canvas.allNodes.filter { node in
            node.canvasId == canvas.currentCanvasId
                && ([node.url, node.thumbnailUrl].contains { $0.map(mediaURLs.contains) ?? false }
                    || node.audioTrackId.map(audioTrackIds.contains) ?? false)
        }.map(\.bounds)
    }

    public static func origin(size: CGSize, story: [CGRect], content: CGRect?, center: CGPoint) -> CGPoint {
        if let first = story.first {
            let union = story.dropFirst().reduce(first) { $0.union($1) }
            return CGPoint(x: union.maxX + gap, y: union.minY)
        }
        if let content { return CGPoint(x: content.maxX + gap, y: content.minY) }
        return CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    }
}

@MainActor
public enum CoverImporter {
    /// Uploads the cover as a project asset and puts it on the canvas as one undo step.
    /// Nothing is left behind when it fails: an upload whose node can't be placed (a read-only
    /// canvas) goes to the trash again (on a server without the trash: out of the project).
    public static func importCover(_ image: CoverImage, fileName: String, editing: any CoverAssetEditing, canvas: CanvasModel,
                                   workspaceId: String, projectId: String, storyMediaURLs: Set<String> = [],
                                   storyAudioTrackIds: Set<String> = []) async throws -> CoverHistory {
        guard !canvas.isReadOnly else { throw APIError.server(status: 403, message: L("coverImport.readOnly")) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flimmer-cover-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(fileName)
        try image.data.write(to: file)
        let uploaded = try await editing.uploadCover(file, workspaceId: workspaceId, projectId: projectId)

        let height = CoverPlacement.side * CGFloat(image.height) / CGFloat(max(image.width, 1))
        let size = CGSize(width: CoverPlacement.side, height: height)
        let origin = CoverPlacement.origin(size: size,
                                           story: CoverPlacement.storyFrames(on: canvas, mediaURLs: storyMediaURLs, audioTrackIds: storyAudioTrackIds),
                                           content: canvas.contentBounds, center: canvas.placementCenter)
        var data: [String: JSONValue] = ["url": .string(uploaded.url), "filename": .string(fileName)]
        if let id = uploaded.assetId { data["assetId"] = .string(id) }
        let node = CanvasNode(id: "cover-\(UUID().uuidString.lowercased())", type: .image, x: origin.x, y: origin.y,
                              width: size.width, height: size.height, data: data)
        let history = CoverHistory(nodeId: node.id, url: uploaded.url, assetId: uploaded.assetId, projectId: projectId, editing: editing)
        // Its own step, also when the cover arrives in the middle of the user's drag.
        guard canvas.separateStep({ canvas.add(node, undoHook: history.hook) }) else {
            if let id = uploaded.assetId, (try? await editing.trashAsset(id)) != .done {
                try? await editing.setAssetProject(id, projectId: nil)
            }
            throw APIError.server(status: 403, message: L("coverImport.placeFailed"))
        }
        canvas.selection = [node.id]
        return history
    }
}
