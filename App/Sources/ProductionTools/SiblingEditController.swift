import SwiftUI
import AppKit
import Observation
import SparkKit

/// A sibling app the user can edit a file in, with the result coming back (the series' shared rules, a
/// linked file): Glimmer for canvas images, Jämmer for timeline audio clips.
struct LinkedEditorApp: Sendable {
    let sibling: Sibling
    /// Two letters on the badge over a linked node.
    let badge: String
    let badgeColor: Color
    /// DEBUG builds: a launch argument (`-glimmerAppPath <path>`, `-jammerAppPath <path>`) that
    /// points at a specific copy of the app, so a live test opens its own build and not one
    /// LaunchServices picks.
    let debugAppPathKey: String
    let checks: ExternalEditLink.SaveChecks
    let debounce: DispatchTimeInterval
    /// Writes the working copy for a canvas node or clip (its id, the media URL, the file's name
    /// without extension: the node's own, never the upload id in the URL) and returns it.
    let prepareWorkingCopy: @Sendable (String, URL, String) async throws -> URL

    var name: String { sibling.displayName }
    /// The app as the working copy's record names it.
    var editor: LinkedEditRecord.Editor { LinkedEditRecord.Editor(rawValue: sibling.slug) ?? .glimmer }

    static let glimmer = LinkedEditorApp(
        sibling: .glimmer, badge: "Gl", badgeColor: Color(red: 0.55, green: 0.36, blue: 0.96),
        debugAppPathKey: "glimmerAppPath", checks: .wholeImage, debounce: GlimmerEdit.debounce,
        prepareWorkingCopy: { nodeId, url, name in try await GlimmerEdit.prepareWorkingCopy(nodeId: nodeId, from: url, name: name) })

    /// Timeline audio: WAV, AIFF or FLAC, written back in place (`JammerEditController`).
    static let jammer = LinkedEditorApp(
        sibling: .jammer, badge: "Jä", badgeColor: Color(red: 0.93, green: 0.42, blue: 0.18), // i18n:ok the app's two-letter mark, as "Gl" and "Ps"
        debugAppPathKey: "jammerAppPath", checks: .wholeAudio, debounce: JammerEdit.debounce,
        prepareWorkingCopy: { clipId, url, name in try await JammerEdit.prepareWorkingCopy(clipId: clipId, from: url, name: name) })

    /// Which copy to open the file in (`SiblingApps`: a running one, else the newest installed
    /// build of exactly this build's sort; the series' shared rules). In a debug build the launch argument
    /// points at a copy, which must be of the same sort, or it is refused.
    @MainActor var resolution: SiblingAppResolution {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: debugAppPathKey), !path.isEmpty,
           FileManager.default.fileExists(atPath: path) {
            return SiblingApps.resolution(for: sibling, debugPath: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return SiblingApps.resolution(for: sibling)
    }

    /// The copy to open the file in, or nil.
    @MainActor var appURL: URL? { resolution.url }

    /// Whether the menus offer it: a copy of the sort is there, or there is something to tell
    /// (a guest without its sibling's guest, a refused launch argument). A release or debug
    /// build without the sibling does not offer it, as before.
    @MainActor static func offers(_ resolution: SiblingAppResolution) -> Bool {
        switch resolution {
        case .found, .refusedPath, .missing(.guest): true
        case .missing: false
        }
    }
}

/// "Redigera i Glimmer": the canvas image is written as a PNG or JPEG working copy in Flimmer's
/// temporary folder and opened in Glimmer through LaunchServices, which tells Glimmer the file
/// came from Flimmer, so Glimmer edits it in linked mode (⌘S writes back into the same file).
/// Each save that decodes as a whole image is uploaded and recorded as a new version of the
/// image's original asset (`LinkedImageVersions`: kept in the node's `data["assetId"]`, so a
/// restart doesn't move the history to the latest upload's asset), and the canvas node shows it
/// (one undoable step per version). Nothing here costs anything; Glimmer asks before its own
/// paid operations.
@MainActor
@Observable
final class SiblingEditController {
    struct Link: Identifiable {
        let nodeId: String
        let file: URL
        let link: ExternalEditLink
        /// Where the saves go: versions of the node's original asset.
        let versions: LinkedImageVersions
        var status: String
        var id: String { nodeId }
    }

    let app: LinkedEditorApp
    private(set) var links: [String: Link] = [:]
    /// Latest status line ("Laddar upp…", errors) for the project subtitle.
    private(set) var message: String? { didSet { if message != oldValue, settingNotice == false { messageKind = nil } } }
    @ObservationIgnored private var settingNotice = false
    /// The message is a state (`StatusLabel`): no copy of the sibling's sort to open. Nil: a plain line.
    private(set) var messageKind: StatusKind?
    /// A link ended and its working copy was kept: it holds work that never came back.
    @ObservationIgnored var onCopyKept: (() -> Void)?

    @ObservationIgnored private weak var session: ProjectSession?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let workspaceId: String
    @ObservationIgnored private let projectId: String
    @ObservationIgnored private var watchingNodes = false

    init(app: LinkedEditorApp, session: ProjectSession) {
        self.app = app
        self.session = session
        api = session.api
        workspaceId = session.project.workspaceId
        projectId = session.project.id
    }

    var isAvailable: Bool { LinkedEditorApp.offers(app.resolution) }
    func isLinked(_ nodeId: String) -> Bool { links[nodeId] != nil }

    // action: sheets.redigeraIGlimmer
    func edit(_ node: CanvasNode) {
        if let existing = links[node.id] {
            open(existing.file, nodeId: node.id)
            return
        }
        guard let appURL = appURLOrSay() else { return }
        guard let path = node.url, let source = api.resolveMediaURL(path), let canvas = session?.canvas else { return }
        message = L("siblingEdit.preparing", app.name)
        let nodeId = node.id, api = api, app = app, name = node.linkedEditFileStem
        let onEvent: @Sendable (ExternalEditLink.Event) async -> Void = { [weak self] event in
            await self?.handle(event, nodeId: nodeId)
        }
        Task {
            do {
                let file = try await app.prepareWorkingCopy(nodeId, source, name)
                let size = (try? Data(contentsOf: file)).flatMap(LinkedImageFile.pixelSize(of:))
                let versions = await LinkedImageVersions.link(canvas.nodesByID[nodeId] ?? node, editedIn: app.sibling.slug,
                                                              api: api, canvas: canvas, originalSize: size, projectId: projectId)
                versions.onError = { [weak self] error in self?.message = L("photoshop.undoError", String(describing: error)) }
                // On disk from now on: what this copy is, and after each upload what has come back.
                try LinkedEditStore.begin(file: file, projectId: projectId, editor: app.editor, kind: .image, nodeId: nodeId,
                                          assetId: versions.assetId, originalName: UnreturnedEditsModel.name(of: node, file: file),
                                          originalPixelSize: size)
                // The upload holds what it needs itself (the versions and the canvas), not this
                // controller: a save that is on its way when the link or the project ends still
                // becomes a version, and its end is recorded (`ExternalEditLink`).
                let workspaceId = workspaceId
                let link = ExternalEditLink(nodeId: nodeId, file: file, checks: app.checks, upload: { [weak self] copy in
                    try await Self.uploadVersion(copy, versions: versions, canvas: canvas, workspaceId: workspaceId,
                                                 isLinked: { self?.links[nodeId] != nil }, notSaved: { self?.versionNotSaved($0) })
                }, onEvent: onEvent)
                try await link.start(debounce: app.debounce)
                links[nodeId] = Link(nodeId: nodeId, file: file, link: link, versions: versions, status: L("siblingEdit.openIn", app.name))
                watchNodes()
                open(file, nodeId: nodeId, app: appURL)
            } catch {
                message = L("siblingEdit.openFailed", app.name, UserFacingError.message(for: error))
            }
        }
    }

    /// The copy to open in; nil after saying why there is none (`StatusLabel`).
    private func appURLOrSay() -> URL? {
        let resolution = app.resolution
        if let notice = SiblingApps.notice(resolution, name: app.name, notInstalled: L("siblingEdit.notInstalled", app.name)) {
            settingNotice = true
            message = notice.text
            messageKind = notice.kind
            settingNotice = false
            return nil
        }
        return resolution.url
    }

    private func open(_ file: URL, nodeId: String, app appURL: URL? = nil) {
        guard let appURL = appURL ?? appURLOrSay() else { return }
        let config = NSWorkspace.OpenConfiguration()
        // activation: the user's press (Redigera i Glimmer, or the same working copy again)
        config.activates = true
        let name = app.name
        NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.message = L("siblingEdit.appOpenFailed", name, error.localizedDescription)
                    self.unlink(nodeId)
                } else {
                    self.message = L("siblingEdit.open", name, name)
                }
            }
        }
    }

    /// Uploads one checked save and puts it on the canvas as a new version of the node's
    /// original asset (else just the new URL). When the link has ended meanwhile (`isLinked`
    /// answers no: "Sluta redigera", or the project closed) the save is finished all the
    /// same, and the node is saved to the server here (`LinkedImageVersions.save`). `canvas`
    /// is held for as long as the upload runs.
    static func uploadVersion(_ copy: URL, versions: LinkedImageVersions, canvas: CanvasModel, workspaceId: String,
                              isLinked: @MainActor () -> Bool, notSaved: @MainActor (any Error) -> Void) async throws -> String {
        defer { withExtendedLifetime(canvas) {} }
        let saved = try await versions.save(copy, workspaceId: workspaceId, detached: { !isLinked() })
        if case .pointedAt(_, let error?) = saved.outcome { notSaved(error) }
        return saved.url
    }

    private func versionNotSaved(_ error: any Error) {
        message = L("photoshop.versionNotSaved", UserFacingError.message(for: error))
    }

    private func handle(_ event: ExternalEditLink.Event, nodeId: String) {
        guard links[nodeId] != nil else { return }
        switch event {
        case .uploading:
            links[nodeId]?.status = L("photoshop.uploading.status")
            message = L("siblingEdit.uploading", app.name)
        case .updated:
            let n = links[nodeId]?.versions.versions ?? 0
            links[nodeId]?.status = L("siblingEdit.newVersion", Date().formatted(date: .omitted, time: .shortened), Localization.number(Double(n)), app.name)
            message = nil
        case .skipped(.notAnImage), .skipped(.notCompleteAudio):
            links[nodeId]?.status = L("siblingEdit.waiting", app.name)
        case .skipped(.unchanged):
            break
        case .failed(let error):
            links[nodeId]?.status = L("photoshop.uploadFailed")
            message = L("siblingEdit.error", app.name, UserFacingError.message(for: "\(error)"))
        }
    }

    /// Stops watching and deletes the working copy (Glimmer may still have it open; its next
    /// ⌘S then fails there instead of coming back). A copy with a save in it that never
    /// reached Flimmer is kept instead, and listed as an unreturned edit.
    // action: sheets.glimmerKopplaLoss
    func unlink(_ nodeId: String) {
        guard let link = links.removeValue(forKey: nodeId) else { return }
        Task { if await link.link.unlink() { onCopyKept?() } }
    }

    func unlinkAll() {
        for id in Array(links.keys) { unlink(id) }
    }

    /// Unlinks nodes that left the canvas, for as long as anything is linked.
    private func watchNodes() {
        guard !watchingNodes, let canvas = session?.canvas else { return }
        watchingNodes = true
        withObservationTracking {
            _ = canvas.nodesByID.count
            for id in links.keys { _ = canvas.nodesByID[id] }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.watchingNodes = false
                self.pruneDeletedNodes()
                if !self.links.isEmpty { self.watchNodes() }
            }
        }
    }

    func pruneDeletedNodes() {
        guard let canvas = session?.canvas else { return }
        for id in Array(links.keys) where canvas.nodesByID[id] == nil { unlink(id) }
    }
}

/// Small badge for nodes linked to a sibling app ("Gl"); like `PhotoshopLinkBadge`.
struct SiblingEditBadge: View {
    let app: LinkedEditorApp
    var body: some View {
        Text(app.badge)
            .font(.caption2.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(app.badgeColor))
            .accessibilityLabel(L("siblingEdit.badge.spoken", app.name))
    }
}

/// Badges for the images being edited in Glimmer, next to the Photoshop badge when both apply.
struct SiblingEditBadgesOverlay: View {
    let session: ProjectSession
    let worldToView: (CGPoint) -> CGPoint

    var body: some View {
        let tools = ProductionToolsState.of(session)
        let controller = tools.glimmer
        ZStack(alignment: .topLeading) {
            ForEach(Array(controller.links.keys), id: \.self) { id in
                if let node = session.canvas.nodesByID[id], node.canvasId == session.canvas.currentCanvasId {
                    let p = worldToView(CGPoint(x: node.x, y: node.y))
                    let shift: CGFloat = tools.photoshop.isLinked(id) ? 24 : 0
                    SiblingEditBadge(app: controller.app)
                        .fixedSize()
                        .position(x: p.x + 16 + shift, y: p.y + 10)
                        .help(L("siblingEdit.badge.help", controller.app.name, controller.links[id]?.status ?? ""))
                        .accessibilityIdentifier("canvas.glimmerBadge")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
