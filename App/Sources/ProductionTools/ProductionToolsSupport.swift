import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SparkKit

/// Long-lived per-project state for the production tools (ComfyUI jobs, Photoshop, Glimmer and
/// Jämmer links, comment pins, and results of paid analyses so they are not paid for twice).
///
/// Kept in a registry keyed by the `ProjectSession`, so the tools work without changes to
/// `ProjectSession`. When the lead integrates, this can become a stored property there.
@MainActor
final class ProductionToolsState {
    let comfyUI: ComfyUIController
    let photoshop: PhotoshopLinkController
    /// "Redigera i Glimmer" (the series' shared rules).
    let glimmer: SiblingEditController
    /// "Redigera i Jämmer" for timeline audio clips (the series' shared rules).
    let jammer: JammerEditController
    let commentPins: CommentPinsModel
    /// Working copies from those three with work that never came back to Flimmer.
    let unreturned: UnreturnedEditsModel
    /// Last AI shot suggestions (paid) and dismissed ids.
    var suggestions: [ShotSuggestion] = []
    var dismissedSuggestions: Set<String> = []
    var suggestionsAnalyzedAt: Date?
    /// The ids of paid runs that got no answer yet (shot suggestions, the relationship graph):
    /// a try after a lost answer sends the same id and pays nothing.
    let paidRuns = PaidRunIds()
    /// Last chain-of-title IP scan (paid).
    var ipScan: IPScanResult?
    var ipScanAt: Date?

    private init(session: ProjectSession) {
        comfyUI = ComfyUIController(session: session)
        photoshop = PhotoshopLinkController(session: session)
        glimmer = SiblingEditController(app: .glimmer, session: session)
        jammer = JammerEditController(session: session)
        commentPins = CommentPinsModel(session: session)
        let unreturned = UnreturnedEditsModel(session: session, jammer: jammer)
        self.unreturned = unreturned
        // A link that ended with work still in its copy (a failed upload): it is listed at once.
        let listKept = { [weak unreturned] in
            guard let unreturned else { return }
            Task { await unreturned.refresh() }
        }
        photoshop.onCopyKept = listKept
        glimmer.onCopyKept = listKept
        jammer.onCopyKept = listKept
    }

    private struct Entry { weak var session: ProjectSession?; let state: ProductionToolsState }
    private static var entries: [ObjectIdentifier: Entry] = [:]

    static func of(_ session: ProjectSession) -> ProductionToolsState {
        entries = entries.filter { $0.value.session != nil }
        if let entry = entries[ObjectIdentifier(session)] { return entry.state }
        let state = ProductionToolsState(session: session)
        entries[ObjectIdentifier(session)] = Entry(session: session, state: state)
        return state
    }

    /// Stops watchers and polling (call when the project closes).
    static func tearDown(_ session: ProjectSession) {
        guard let entry = entries.removeValue(forKey: ObjectIdentifier(session)) else { return }
        entry.state.photoshop.unlinkAll()
        entry.state.glimmer.unlinkAll()
        entry.state.jammer.tearDown()
        entry.state.comfyUI.stop()
        entry.state.commentPins.stop()
    }
}

// MARK: - Canvas right-click items

/// Items for the canvas context menu of one node; `CanvasContextMenu` shows them under
/// "Verktyg". None of them cost anything: ComfyUI runs on the user's own machine.
@MainActor
enum ProductionToolsMenu {
    static func canvasItems(session: ProjectSession, node: CanvasNode?, point: CGPoint,
                            showVersions: @escaping (CanvasNode) -> Void) -> [CanvasMenuItem] {
        let tools = ProductionToolsState.of(session)
        var items: [CanvasMenuItem] = []
        // action: canvasMenu.kommenteraHar, sheets.nyNalkommentar
        items.append(.action(L("canvas.menu.tools.comment"), image: "mappin.and.ellipse", enabled: true) { p in
            tools.commentPins.beginPin(at: p)
        })
        guard let node, node.type == .image, let url = node.url, !ImagePipeline.isVideo(URL(fileURLWithPath: url)),
              !GLTFFile.isModel(url) else {
            return items
        }
        // action: canvasMenu.versionerOppnaArket
        items.append(.action(L("canvas.menu.tools.versions"), image: "square.stack.3d.up", enabled: true) { _ in showVersions(node) })
        let photoshop = tools.photoshop
        if photoshop.isLinked(node.id) {
            // action: canvasMenu.kopplaLossFranPhotoshop
            items.append(.action(L("canvas.menu.tools.photoshopUnlink"), image: "personalhotspot.slash", enabled: true) { _ in photoshop.unlink(node.id) })
        } else {
            // action: canvasMenu.redigeraIPhotoshop
            items.append(.action(L("canvas.menu.tools.photoshop"), image: "paintbrush.pointed", enabled: session.canEdit) { _ in
                photoshop.edit(node)
            })
        }
        // Only when Glimmer is installed; free (Glimmer confirms its own paid operations).
        // "Redigera i Glimmer" stays in the menu while the picture is linked: it hands the same
        // working copy over again (Glimmer may have been quit since; Flimmer cannot know).
        let glimmer = tools.glimmer
        for item in LinkedEditMenu.items(isLinked: glimmer.isLinked(node.id), isAvailable: glimmer.isAvailable) {
            switch item {
            case .edit:
                // action: canvasMenu.redigeraIGlimmer
                items.append(.action(L("canvas.menu.tools.editIn", glimmer.app.name), image: "wand.and.sparkles", enabled: session.canEdit) { _ in
                    glimmer.edit(node)
                })
            case .stop:
                // action: canvasMenu.slutaRedigeraIGlimmer
                items.append(.action(L("canvas.menu.tools.stopEditingIn", glimmer.app.name), image: "link.badge.minus", enabled: true) { _ in
                    glimmer.unlink(node.id)
                })
            }
        }
        // Not offered when Flimmer works on this Mac: ComfyUI would have to fetch the picture
        // from the local helper, which answers only Flimmer (the helper refuses it: `local_mode`).
        guard !KeyPlace.isLocal else { return items }
        let comfy = tools.comfyUI
        comfy.ensureLoaded()
        var comfyChildren: [CanvasMenuItem] = [
            // action: canvasMenu.skickaTillComfyuiStandardEller
            .action(L("canvas.menu.tools.comfyUIDefault"), image: "photo.on.rectangle", enabled: session.canEdit) { _ in comfy.send(node, workflow: nil) },
        ]
        if !comfy.workflows.isEmpty {
            comfyChildren.append(.separator)
            comfyChildren += comfy.workflows.map { wf in
                // action: canvasMenu.skickaTillComfyuiStandardEller
                .action(wf.name, image: "point.3.connected.trianglepath.dotted", enabled: session.canEdit) { _ in comfy.send(node, workflow: wf) }
            }
        }
        items.append(.submenu(L("canvas.menu.tools.comfyUI"), image: "point.3.connected.trianglepath.dotted", children: comfyChildren))
        return items
    }
}

// MARK: - Small shared views

struct MediaThumbnail: View {
    let api: APIClient
    let path: String?
    /// Set when the file is known to be gone (`MissingMediaIndex`): the thumbnail then has the
    /// mark, or the words in its place when nothing is left.
    var availability: MediaAvailability? = nil
    var size = CGSize(width: 64, height: 40)

    var body: some View {
        PanelThumbnail(availability: availability, shown: path, resolveURL: { api.resolveMediaURL($0) }) {
            Rectangle().fill(.quaternary).overlay { Image(systemName: "photo").foregroundStyle(.tertiary) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 5))
    }
}

struct StarRatingControl: View {
    let rating: Int
    var enabled = true
    let onRate: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                // action: sheets.prompthistorikBetyg
                Button { onRate(i) } label: {
                    Image(systemName: i <= rating ? "star.fill" : "star")
                        .foregroundStyle(i <= rating ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary)) // status:ok category: rating stars
                }
                .buttonStyle(.borderless)
                .disabled(!enabled)
                .help(L("rating.star", count: i))
                .accessibilityLabel(L("rating.star", count: i))
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("rating.label", count: rating))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: onRate(min(rating + 1, 5))
            case .decrement: onRate(max(rating - 1, 1))
            @unknown default: break
            }
        }
    }
}

/// Footer line for status and errors in the tool sheets.
struct ToolMessage: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.callout).foregroundStyle(.secondary).padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}

/// Note shown next to buttons that call a paid AI endpoint.
struct ProductionPaidNote: View {
    let text: String
    var body: some View {
        Label(text, systemImage: CostBadge.symbol).font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - File panels

@MainActor
enum FilePanels {
    /// Asks where to save `data`; returns the written URL, or nil if cancelled.
    static func save(_ data: Data, suggestedName: String, type: UTType) throws -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard let url = panel.chosenURL() else { return nil }
        try data.write(to: url, options: .atomic)
        return url
    }

    static func chooseFolder(prompt: String = L("filePanels.chooseFolder")) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.chosenURL()
    }
}
