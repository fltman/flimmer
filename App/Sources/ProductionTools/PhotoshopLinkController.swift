import SwiftUI
import AppKit
import Observation
import SparkKit

/// "Redigera i Photoshop", done locally: the canvas image is downloaded to a temporary
/// folder and opened in Photoshop (or the default image editor). Every save is uploaded and
/// recorded as a new version of the image's original asset (`LinkedImageVersions`, as with
/// Glimmer), which the canvas node then shows. The original asset is kept in the node's
/// `data["assetId"]`; it used to be overwritten with each upload's own asset, so the history
/// split after a restart.
@MainActor
@Observable
final class PhotoshopLinkController {
    struct Link: Identifiable {
        let nodeId: String
        let file: URL
        let link: ExternalEditLink
        let versions: LinkedImageVersions
        var status: String
        var id: String { nodeId }
    }

    private(set) var links: [String: Link] = [:]
    /// Latest status line ("Laddar upp…", errors) for the project subtitle or a banner.
    private(set) var message: String?
    /// A link ended and its working copy was kept: it holds work that never came back.
    @ObservationIgnored var onCopyKept: (() -> Void)?

    @ObservationIgnored private weak var session: ProjectSession?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let workspaceId: String
    @ObservationIgnored private let projectId: String

    static let photoshopBundleIds = ["com.adobe.Photoshop", "com.adobe.photoshop"]

    init(session: ProjectSession) {
        self.session = session
        api = session.api
        workspaceId = session.project.workspaceId
        projectId = session.project.id
    }

    func isLinked(_ nodeId: String) -> Bool { links[nodeId] != nil }

    static var photoshopURL: URL? {
        photoshopBundleIds.lazy.compactMap { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0).first }.first
    }

    // action: sheets.redigeraIPhotoshop
    func edit(_ node: CanvasNode) {
        if let existing = links[node.id] {
            open(existing.file)
            return
        }
        guard let path = node.url, let source = api.resolveMediaURL(path), let canvas = session?.canvas else { return }
        message = L("photoshop.fetching")
        let api = api, workspaceId = workspaceId, projectId = projectId, nodeId = node.id
        let onEvent: @Sendable (ExternalEditLink.Event) async -> Void = { [weak self] event in
            await self?.handle(event, nodeId: nodeId)
        }
        Task {
            do {
                let file = try await ExternalEditLink.prepareWorkingCopy(nodeId: nodeId, from: source)
                let size = (try? Data(contentsOf: file)).flatMap(LinkedImageFile.pixelSize(of:))
                let versions = await LinkedImageVersions.link(canvas.nodesByID[nodeId] ?? node, editedIn: "photoshop",
                                                              api: api, canvas: canvas, originalSize: size, projectId: projectId)
                versions.onError = { [weak self] error in self?.message = L("photoshop.undoError", String(describing: error)) }
                // On disk from now on: what this copy is, and after each upload what has come back.
                try LinkedEditStore.begin(file: file, projectId: projectId, editor: .photoshop, kind: .image, nodeId: nodeId,
                                          assetId: versions.assetId, originalName: UnreturnedEditsModel.name(of: node, file: file),
                                          originalPixelSize: size)
                // A save from Photoshop, not the user's gesture here: a version and an undo step
                // of its own. One that is on its way when the link or the project ends is
                // finished all the same (`SiblingEditController.uploadVersion`).
                let link = ExternalEditLink(nodeId: nodeId, file: file, upload: { [weak self] copy in
                    try await SiblingEditController.uploadVersion(copy, versions: versions, canvas: canvas, workspaceId: workspaceId,
                                                                  isLinked: { self?.isLinked(nodeId) == true },
                                                                  notSaved: { self?.versionNotSaved($0) })
                }, onEvent: onEvent)
                try await link.start()
                links[nodeId] = Link(nodeId: nodeId, file: file, link: link, versions: versions, status: Self.photoshopURL == nil ? L("photoshop.status.editor") : L("photoshop.status.photoshop"))
                open(file)
                message = Self.photoshopURL == nil
                    ? L("photoshop.notFound")
                    : L("photoshop.open")
            } catch {
                message = L("photoshop.openFailed", UserFacingError.message(for: error))
            }
        }
    }

    private func open(_ file: URL) {
        if let app = Self.photoshopURL {
            let config = NSWorkspace.OpenConfiguration()
            // activation: the user's press (Redigera i Photoshop); a failure opens the file the same way
            config.activates = true
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: config) { _, error in
                if error != nil { Task { @MainActor in NSWorkspace.shared.open(file) } }
            }
        } else {
            // activation: the user's press (Redigera i Photoshop without Photoshop)
            NSWorkspace.shared.open(file)
        }
    }

    private func handle(_ event: ExternalEditLink.Event, nodeId: String) {
        switch event {
        case .uploading:
            links[nodeId]?.status = L("photoshop.uploading.status")
            message = L("photoshop.uploading")
        case .updated:
            links[nodeId]?.status = L("photoshop.updated", Date().formatted(date: .omitted, time: .shortened))
            message = nil
        case .skipped:
            break
        case .failed(let error):
            links[nodeId]?.status = L("photoshop.uploadFailed")
            message = L("photoshop.linkError", UserFacingError.message(for: "\(error)"))
        }
    }

    private func versionNotSaved(_ error: any Error) {
        message = L("photoshop.versionNotSaved", UserFacingError.message(for: error))
    }

    /// Stops watching and deletes the local copy (Photoshop may still have it open). A copy
    /// with a save in it that never reached Flimmer is kept instead, and listed as an
    /// unreturned edit.
    // action: sheets.photoshopKopplaLoss
    func unlink(_ nodeId: String) {
        guard let link = links.removeValue(forKey: nodeId) else { return }
        Task { if await link.link.unlink() { onCopyKept?() } }
    }

    func unlinkAll() {
        for id in Array(links.keys) { unlink(id) }
    }
}

/// Small "Ps" badge for linked nodes; place it over a node's view frame.
struct PhotoshopLinkBadge: View {
    var body: some View {
        Text(verbatim: "Ps")
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.19, green: 0.66, blue: 1)))
            .help(L("photoshop.badge.help"))
            .accessibilityLabel(L("photoshop.badge.spoken"))
    }
}

/// Badges at the top-left corner of every linked image node; put it over the canvas
/// (same frame as the canvas view), like `CanvasCommentPinsOverlay`.
struct PhotoshopLinkBadgesOverlay: View {
    let session: ProjectSession
    let worldToView: (CGPoint) -> CGPoint

    var body: some View {
        let controller = ProductionToolsState.of(session).photoshop
        ZStack(alignment: .topLeading) {
            ForEach(Array(controller.links.keys), id: \.self) { id in
                if let node = session.canvas.nodesByID[id], node.canvasId == session.canvas.currentCanvasId {
                    let p = worldToView(CGPoint(x: node.x, y: node.y))
                    PhotoshopLinkBadge()
                        .fixedSize()
                        .position(x: p.x + 16, y: p.y + 10)
                        .help(controller.links[id]?.status ?? "")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
