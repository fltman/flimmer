import Foundation
import CoreGraphics

// MARK: - The asset an edited image's versions belong to

public extension APIClient {
    /// `GET /api/assets/of-url`: the asset `url` is a version of (following a history that was
    /// split across uploads back to the first asset), else the asset with that URL.
    func assetOfURL(_ url: String) async throws -> Asset {
        try await get("/api/assets/of-url", query: ["url": url])
    }

    /// The asset a canvas image's versions are recorded on: its original asset. `data["assetId"]`
    /// when the node has one; otherwise found from the node's URL. That URL is the latest save
    /// once the image has been edited, and every save is uploaded (an asset of its own), so a plain
    /// `lookupAsset` would answer with the latest upload and split the history. The server's
    /// `/assets/of-url` answers with the asset the URL is a *version* of. A server without that
    /// route: the asset of the previous picture (`data["previousUrl"]`) when it has the current
    /// URL as a version, else the lookup. Nil when the node has no URL or no asset is known.
    func originalAssetId(for node: CanvasNode) async -> String? {
        if let id = node.data["assetId"]?.stringValue, !id.isEmpty { return id }
        guard let url = node.url, !url.isEmpty, !url.hasPrefix("data:") else { return nil }
        if let asset = try? await assetOfURL(url) { return asset.id }
        if let previous = node.data["previousUrl"]?.stringValue, previous != url,
           let asset = try? await lookupAsset(url: previous),
           let versions = try? await assetVersions(assetId: asset.id), versions.contains(where: { $0.url == url }) {
            return asset.id
        }
        return try? await lookupAsset(url: url).id
    }
}

public extension CanvasModel {
    /// Remembers the node's original asset in `data["assetId"]`: saved and synced, but not an
    /// undo step (it is bookkeeping, not an edit, and ⌘Z must not forget it).
    func adoptAssetId(_ assetId: String, for nodeId: String) {
        guard var node = nodesByID[nodeId], node.data["assetId"]?.stringValue != assetId else { return }
        node.data["assetId"] = .string(assetId)
        commitWithoutHistory([node])
    }
}

/// Puts the saves from an app a canvas image is linked to (Glimmer, Photoshop) on the canvas
/// as versions of the image's *original* asset (`APIClient.originalAssetId`), which is resolved
/// once when the link starts and kept in the node's `data["assetId"]`, so a restart of Flimmer
/// in the middle of the edits keeps every version on the same asset. The original picture is
/// recorded as a version first, once, unless that asset already has it. Without an asset (an
/// external URL) the node just points at each upload.
///
/// Each save is one undo step on the canvas (`LinkedVersionHistory`): ⌘Z shows the previous
/// picture, removes the version from the original's history and puts the save's upload in the
/// server's trash; ⇧⌘Z takes it out again and records the version anew. That needs the
/// project (`projectId`), to save the canvas before the upload goes.
@MainActor
public final class LinkedImageVersions {
    public enum Outcome: Sendable {
        /// A new version of `assetId`; the node shows it.
        case version(AssetVersion)
        /// No asset (or recording the version failed: `error`); the node points at the upload.
        case pointedAt(url: String, error: (any Error)?)
        /// The node is gone.
        case nodeGone
    }

    public let nodeId: String
    /// The asset the versions go on (nil: none is known).
    public let assetId: String?
    /// Which app the saves come from, stored as the versions' `metadata.editedIn` ("glimmer").
    public let editedIn: String
    /// What the app is called in a version's name ("Glimmer", "Photoshop"): `metadata.name` is
    /// "Glimmer" for the app's first save of the picture and "Glimmer 2" for the second, so
    /// that the versions of one link can be told apart in "Versioner…".
    public var appName: String
    /// The project the canvas belongs to; nil: undo leaves the server as it is.
    public let projectId: String?
    public private(set) var versions = 0
    /// The undo steps of the saves so far (each with its server calls), newest last.
    public private(set) var histories: [LinkedVersionHistory] = []
    /// Told when a server call of an undo or redo failed.
    public var onError: (@MainActor (String) -> Void)?

    private let api: APIClient
    private weak var canvas: CanvasModel?
    private let originalURL: String?
    private let originalThumbnail: String?
    private let originalSize: CGSize?
    private var originalRecorded = false

    init(nodeId: String, assetId: String?, editedIn: String, api: APIClient, canvas: CanvasModel,
         originalURL: String?, originalThumbnail: String?, originalSize: CGSize?, projectId: String? = nil) {
        self.nodeId = nodeId
        self.assetId = assetId
        self.editedIn = editedIn
        self.appName = Sibling.named(slug: editedIn)?.displayName ?? editedIn.prefix(1).uppercased() + editedIn.dropFirst()
        self.projectId = projectId
        self.api = api
        self.canvas = canvas
        self.originalURL = originalURL
        self.originalThumbnail = originalThumbnail
        self.originalSize = originalSize
    }

    /// Starts a link for `node`: resolves its original asset and, the first time, writes it
    /// into the node (unless the canvas is read-only). `originalSize` is the picture's pixel size.
    public static func link(_ node: CanvasNode, editedIn: String, api: APIClient, canvas: CanvasModel,
                            originalSize: CGSize?, projectId: String? = nil) async -> LinkedImageVersions {
        let assetId = await api.originalAssetId(for: node)
        if let assetId { canvas.adoptAssetId(assetId, for: node.id) }
        return LinkedImageVersions(nodeId: node.id, assetId: assetId, editedIn: editedIn, api: api, canvas: canvas,
                                   originalURL: node.url, originalThumbnail: node.thumbnailUrl, originalSize: originalSize,
                                   projectId: projectId)
    }

    /// The number of the app's next save of a picture: one more than the highest `metadata.save`
    /// among the versions the app made (a version from before the numbers counts as one save).
    public static func nextSave(after versions: [AssetVersion], editedIn: String) -> Int {
        let own = versions.filter { $0.metadata?["editedIn"]?.stringValue == editedIn }
        let numbered = own.compactMap { $0.metadata?["save"]?.doubleValue }.map { Int($0) }.max() ?? 0
        return max(numbered, own.count) + 1
    }

    /// The asset the save's upload made (nil without a project, or when the server can't say).
    private func uploadAssetId(_ url: String) async -> String? {
        guard projectId != nil else { return nil }
        return try? await api.lookupAsset(url: url).id
    }

    private func history(url: String, size: CGSize, version: AssetVersion?, uploadAssetId: String?) -> LinkedVersionHistory? {
        guard let projectId, let canvas else { return nil }
        let history = LinkedVersionHistory(nodeId: nodeId, projectId: projectId, url: url, size: size, editedIn: editedIn,
                                           originalAssetId: version == nil ? nil : assetId, versionId: version?.id,
                                           uploadAssetId: uploadAssetId, api: api, canvas: canvas)
        history.onError = { [weak self] message in self?.onError?(message) }
        return history
    }

    /// Changes the node as one step of its own, with the save's undo hook when there is one.
    private func step(_ history: LinkedVersionHistory?, _ change: (inout CanvasNode) -> Void) {
        guard let canvas else { return }
        canvas.separateStep {
            if let history {
                if canvas.update(nodeId, undoHook: history.hook, change) { histories.append(history) }
            } else {
                canvas.update(nodeId, change)
            }
        }
    }

    /// Records one uploaded save (`url`, `size` in pixels) and shows it on the canvas, as one
    /// undo step of its own (also when it lands in the middle of a drag).
    @discardableResult
    public func record(uploadedURL url: String, size: CGSize?) async -> Outcome {
        guard canvas?.nodesByID[nodeId] != nil else { return .nodeGone }
        var failure: (any Error)?
        if let assetId {
            do {
                let existing = try await api.assetVersions(assetId: assetId)
                if !originalRecorded, let originalURL {
                    if !existing.contains(where: { $0.url == originalURL }) {
                        let s = originalSize ?? size ?? CGSize(width: 1, height: 1)
                        _ = try await api.createAssetVersion(assetId: assetId, url: originalURL, thumbnailUrl: originalThumbnail,
                                                             width: s.width, height: s.height, metadata: ["source": .string("original")])
                    }
                    originalRecorded = true
                }
                let s = size ?? originalSize ?? CGSize(width: 1, height: 1)
                // Which save it is: one more than the versions this app has already made of the picture.
                let save = Self.nextSave(after: existing, editedIn: editedIn)
                let version = try await api.createAssetVersion(assetId: assetId, url: url, width: s.width, height: s.height,
                                                               metadata: ["editedIn": .string(editedIn), "save": .number(Double(save)),
                                                                          "name": .string(SiblingRoundTrip.versionName(app: appName, save: save))])
                let upload = await uploadAssetId(url)
                guard let canvas, canvas.nodesByID[nodeId] != nil else { return .nodeGone }
                step(history(url: url, size: s, version: version, uploadAssetId: upload)) { node in
                    node = node.showing(version)
                    node.data["assetId"] = .string(assetId)
                }
                versions += 1
                return .version(version)
            } catch {
                failure = error
            }
        }
        let upload = await uploadAssetId(url)
        guard let canvas, canvas.nodesByID[nodeId] != nil else { return .nodeGone }
        step(history(url: url, size: size ?? originalSize ?? CGSize(width: 1, height: 1), version: nil, uploadAssetId: upload)) { node in
            if let current = node.url { node.data["previousUrl"] = .string(current) }
            node.data["url"] = .string(url)
            node.data["thumbnailUrl"] = nil
        }
        versions += 1
        return .pointedAt(url: url, error: failure)
    }

    /// One checked save (`copy`, a stable file) all the way: uploaded, recorded as a version
    /// and shown on the canvas. It runs to its end whether or not the link that started it is
    /// still there. `detached` says so when it is asked, after the version is recorded: the
    /// link or the whole project has gone, the project's own save no longer runs, and the
    /// node is saved to the server here. Throws when the upload failed, when the picture has
    /// left the canvas (`UnreturnedEditReturn.Failure.targetGone`: nothing shows the save, so
    /// it has not come back) and when that last save of the node failed.
    @discardableResult
    public func save(_ copy: URL, workspaceId: String, detached: @MainActor () -> Bool = { false }) async throws -> (url: String, outcome: Outcome) {
        let uploaded = try await api.upload(files: [copy], workspaceId: workspaceId, projectId: projectId)
        guard let url = uploaded.first?.url else { throw APIError.decoding(L("linkedImage.emptyUpload")) }
        let size = (try? Data(contentsOf: copy)).flatMap(LinkedImageFile.pixelSize(of:))
        let outcome = await record(uploadedURL: url, size: size)
        if case .nodeGone = outcome { throw UnreturnedEditReturn.Failure.targetGone }
        if detached() { try await saveNode() }
        return (url, outcome)
    }

    /// The node as the canvas has it now, saved to the server at once.
    private func saveNode() async throws {
        guard let projectId, let node = canvas?.nodesByID[nodeId] else { return }
        try await api.saveCanvasChanges(projectId: projectId, upsert: [node], remove: [])
    }

    /// A version the server already has (an upload that was cut off after the version was
    /// recorded and before the canvas showed it) is shown on the canvas as its save would
    /// have been: one undo step, nothing uploaded and no version made.
    @discardableResult
    public func adopt(_ version: AssetVersion) async -> Outcome {
        guard let canvas, canvas.nodesByID[nodeId] != nil else { return .nodeGone }
        let upload = await uploadAssetId(version.url)
        guard canvas.nodesByID[nodeId] != nil else { return .nodeGone }
        let size = CGSize(width: max(version.width, 1), height: max(version.height, 1))
        step(history(url: version.url, size: size, version: version, uploadAssetId: upload)) { node in
            node = node.showing(version)
            if let assetId { node.data["assetId"] = .string(assetId) }
        }
        versions += 1
        return .version(version)
    }
}

/// One save from a linked editor as an undo step, with what it did on the server: the version
/// on the original asset (when there is one) and the upload's own asset.
///
/// ⌘Z removes the uses of the upload first, the canvas node as it now is (saved at once: the
/// canvas's own save may not have run yet) and the version on the original, and then puts the
/// upload in the server's trash. ⇧⌘Z takes the upload out of the trash and records the version
/// again (the node comes back with the canvas's redo and its save). A server without the trash
/// leaves the upload as it is, as before. Server calls run one after another.
@MainActor
public final class LinkedVersionHistory {
    public let nodeId: String
    public let projectId: String
    public let url: String
    public let size: CGSize
    public let editedIn: String
    /// The asset the version is on (nil: the node only pointed at the upload).
    public let originalAssetId: String?
    /// The version on the original asset, while it is recorded (a redo records a new one).
    public private(set) var versionId: String?
    public let uploadAssetId: String?
    public private(set) var isUndone = false
    public private(set) var lastError: String?
    public var onError: (@MainActor (String) -> Void)?
    private let api: APIClient
    private weak var canvas: CanvasModel?
    private var pending: Task<Void, Never>?

    public static var actionName: String { L("linkedImage.newVersion.actionName") }

    init(nodeId: String, projectId: String, url: String, size: CGSize, editedIn: String, originalAssetId: String?,
         versionId: String?, uploadAssetId: String?, api: APIClient, canvas: CanvasModel) {
        self.nodeId = nodeId
        self.projectId = projectId
        self.url = url
        self.size = size
        self.editedIn = editedIn
        self.originalAssetId = originalAssetId
        self.versionId = versionId
        self.uploadAssetId = uploadAssetId
        self.api = api
        self.canvas = canvas
    }

    var hook: CanvasUndoHook {
        CanvasUndoHook(name: Self.actionName, undo: { [self] in undo() }, redo: { [self] in redo() })
    }

    /// Waits for the server calls of the last undo or redo.
    public func idle() async { await pending?.value }

    func undo() {
        isUndone = true
        // The node as the canvas's undo left it (showing the previous picture), or gone.
        let node = canvas?.nodesByID[nodeId]
        chain { [self] in
            if let node {
                try await api.saveCanvasChanges(projectId: projectId, upsert: [node], remove: [])
            } else {
                try await api.saveCanvasChanges(projectId: projectId, upsert: [], remove: [nodeId])
            }
            if let originalAssetId, let versionId {
                do { try await api.deleteAssetVersion(assetId: originalAssetId, versionId: versionId) }
                catch APIError.server(404, _, _) { /* already gone */ }
                self.versionId = nil
            }
            if let uploadAssetId { _ = try await api.trashAsset(uploadAssetId) }
        }
    }

    func redo() {
        isUndone = false
        chain { [self] in
            if let uploadAssetId { _ = try await api.restoreAsset(uploadAssetId) }
            if let originalAssetId, versionId == nil {
                let version = try await api.createAssetVersion(assetId: originalAssetId, url: url, width: size.width, height: size.height,
                                                               metadata: ["editedIn": .string(editedIn)])
                versionId = version.id
            }
        }
    }

    private func chain(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = pending
        pending = Task { @MainActor [weak self] in
            await previous?.value
            do { try await work() } catch {
                let message = error.localizedDescription
                self?.lastError = message
                self?.onError?(message)
            }
        }
    }
}
