import SwiftUI
import SparkKit

/// The history of one canvas item in the inspector (Historik in the item's context menu):
/// how it was made and by whom, what it was made from, its upscales, the saved versions of
/// its picture, earlier states in saved canvas versions and the last edit, plus the items on
/// the canvas that belong with it (source, variants, what was made from it).
///
/// Everything is read with free requests. Earlier versions and states can be put back; each
/// restore is one canvas edit that ⌘Z undoes.
struct NodeHistoryPanel: View {
    let session: ProjectSession
    /// The live node, so a restore or a remote edit shows at once.
    let node: CanvasNode
    var escCloses = true
    let close: () -> Void

    @State private var asset: AssetDetails?
    @State private var chain: ProvenanceChain?
    @State private var versions: [AssetVersion] = []
    @State private var savedStates: [SavedNodeState] = []
    @State private var names: [String: String] = [:]
    @State private var loading = 0
    @State private var incomplete = false
    @State private var message: String?

    private var canvas: CanvasModel { session.canvas }
    private var info: PromptInfo { PromptInfo(node: node) }
    private var sceneId: String? { session.store.selectedSceneId ?? session.store.scenes.first?.id }

    private var events: [NodeHistoryEvent] {
        NodeHistory.events(.init(node: node, asset: asset, chain: chain, versions: versions,
                                 savedStates: savedStates, names: names))
    }

    var body: some View {
        VStack(spacing: 0) {
            // action: canvasPanels.stangaHistoriken
            InspectorHeader(escCloses: escCloses, close: close) {
                InspectorTitle(title: L("canvas.menu.history"), subtitle: label)
            } accessory: {
                if loading > 0 { ProgressView().controlSize(.small) }
            }
            Divider()
            Form {
                if let url = (node.thumbnailUrl ?? node.url).flatMap(session.api.resolveMediaURL), node.type == .image || node.type == .video {
                    Section { MediaThumb(url: url, size: 160, wide: true) }
                }
                Section(L("history.events")) {
                    let list = events
                    if list.isEmpty {
                        Text(loading > 0 ? L("history.loading") : L("history.empty"))
                            .foregroundStyle(.secondary)
                    // action: canvasPanels.lasaEttObjektsHistorik
                    }
                    ForEach(list) { row($0) }
                    if incomplete {
                        StatusLabel(.warning, L("history.incomplete"), prominent: false)
                            .font(.caption)
                    }
                }
                let related = NodeHistory.related(to: node, in: canvas.allNodes)
                if !related.isEmpty {
                    Section(L("history.related")) {
                        ForEach(related) { relatedRow($0) }
                    }
                }
                Section {
                    Text(L("history.note"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            ToolMessage(text: message)
        }
        .task(id: node.url) { await loadAsset() }
        .task(id: info.generationId) { await loadChain() }
        .task(id: sceneId) { await loadSavedStates() }
        .task { await loadNames() }
        .onChange(of: node.id) { message = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history")
    }

    private var label: String {
        let type = NodeHistory.typeName(node.type)
        let name = [info.filename, node.text ?? "", node.label ?? "", info.prompt]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        guard let name else { return type }
        return "\(type) · \(name.count > 40 ? String(name.prefix(40)) + "…" : name)"
    }

    // MARK: Rows

    private func row(_ event: NodeHistoryEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Self.icon(event.kind))
                .foregroundStyle(event.isCurrent ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // The words are one element; the restore button under them stays its own, so
                // `history.restore.<id>` can be found and pressed (a combined row hid it).
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).fontWeight(.medium)
                    let byline = [event.actor, event.date.map(Self.when)].compactMap { $0 }.joined(separator: " · ")
                    if !byline.isEmpty { Text(byline).font(.caption).foregroundStyle(.secondary) }
                    if let detail = event.detail, !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("history.event.text.\(event.id)")
                if event.restore != nil {
                    // action: canvasPanels.aterstallaVersionTillstandEllerBild
                    Button(L("common.restore"), systemImage: "arrow.uturn.backward") { restore(event) }
                        .controlSize(.small)
                        .disabled(!session.canEdit || node.locked)
                        .help(node.locked ? L("history.restore.locked") : L("history.restore.help"))
                        .accessibilityIdentifier("history.restore.\(event.id)")
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if let path = event.imagePath, let url = session.api.resolveMediaURL(path) {
                MediaThumb(url: url, size: 44)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.event.\(event.id)")
    }

    private func relatedRow(_ item: RelatedNode) -> some View {
        // action: canvasPanels.visaRelateradMarkeraCentreraGa
        Button {
            reveal(item.node)
        } label: {
            HStack(spacing: 10) {
                if let url = (item.node.thumbnailUrl ?? item.node.url).flatMap(session.api.resolveMediaURL) {
                    MediaThumb(url: url, size: 40)
                } else {
                    Image(systemName: "square.on.square").frame(width: 40, height: 40).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.relation.title)
                    Text(item.node.prompt ?? item.node.data["filename"]?.stringValue ?? NodeHistory.typeName(item.node.type))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "scope").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L("history.related.help"))
        .accessibilityLabel(L("history.related.spoken", item.relation.title))
        .accessibilityIdentifier("history.related.\(item.id)")
    }

    static func icon(_ kind: NodeHistoryEvent.Kind) -> String {
        switch kind {
        case .generated: "sparkles"
        case .uploaded: "square.and.arrow.up"
        case .created: "plus.circle"
        case .madeFrom: "point.3.connected.trianglepath.dotted"
        case .upscaled: "arrow.up.backward.and.arrow.down.forward.square"
        case .version: "square.stack.3d.up"
        case .replacedImage: "photo.on.rectangle"
        case .savedState: "clock.arrow.circlepath"
        case .edited: "pencil"
        }
    }

    static func when(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    // MARK: Actions

    private func restore(_ event: NodeHistoryEvent) {
        guard session.canEdit, let restore = event.restore else { return }
        switch restore {
        case .assetVersion(let version):
            AssetVersionsSheet.restore(version, nodeId: node.id, in: canvas)
        case .savedState(let saved):
            canvas.update(node.id) { $0 = NodeHistory.restoring($0, to: saved) }
        case .previousImage(let url):
            canvas.update(node.id) { $0 = NodeHistory.restoringImage($0, to: url) }
        }
        message = L("history.restored")
    }

    /// Selects `other` and scrolls it into view, on its own sub-canvas if need be.
    private func reveal(_ other: CanvasNode) {
        guard let live = canvas.nodesByID[other.id] else { return }
        if live.canvasId != canvas.currentCanvasId { canvas.enterCanvas(live.canvasId) }
        canvas.selection = [live.id]
        canvas.center(on: CGPoint(x: live.bounds.midX, y: live.bounds.midY))
    }

    // MARK: Loading (all free reads)

    private func begin() { loading += 1 }
    private func end() { loading -= 1 }

    private func loadAsset() async {
        asset = nil
        versions = []
        guard let url = node.url, !url.hasPrefix("data:"), node.type == .image || node.type == .video else { return }
        begin(); defer { end() }
        do {
            let found = try await session.api.assetDetails(url: url)
            asset = found
            let id = node.data["assetId"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? found.id
            versions = try await session.api.assetVersions(assetId: id)
        } catch is CancellationError {
        } catch APIError.server(status: 404, _, _) {
            // Not in the library (an external URL): nothing more to read.
        } catch {
            incomplete = true
        }
    }

    private func loadChain() async {
        chain = nil
        guard let id = info.generationId else { return }
        begin(); defer { end() }
        do { chain = try await session.api.provenance(generationId: id) }
        catch is CancellationError {}
        catch APIError.server(status: 404, _, _) {}
        catch { incomplete = true }
    }

    private func loadSavedStates() async {
        savedStates = []
        guard let sceneId else { return }
        begin(); defer { end() }
        do { savedStates = try await session.api.savedStates(of: node.id, sceneId: sceneId) }
        catch is CancellationError {}
        catch { incomplete = true }
    }

    private func loadNames() async {
        guard let members = try? await session.api.projectMembers(session.project.id) else { return }
        var map: [String: String] = [:]
        for m in members { map[m.user.id] = m.user.displayName }
        names = map
    }
}
