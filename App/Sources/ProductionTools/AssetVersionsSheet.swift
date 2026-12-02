import SwiftUI
import SparkKit

/// Versions of the asset behind a canvas image. The asset id comes from the node's
/// `data["assetId"]` or a lookup by URL (never the canvas node id, unlike the web client).
/// `onRestore` puts a version back on the canvas; `AssetVersionsSheet.restore` is the default.
struct AssetVersionsSheet: View {
    let session: ProjectSession
    let node: CanvasNode
    let onRestore: (AssetVersion) -> Void
    @State private var assetId: String?
    @State private var resolving = true
    @State private var versions: [AssetVersion] = []
    @State private var selection: Set<String> = []
    @State private var compare: (AssetVersion, AssetVersion)?
    @State private var split: Double = 0.5
    @State private var message: String?
    @State private var busy = false
    @State private var toDelete: AssetVersion?

    init(session: ProjectSession, node: CanvasNode, onRestore: @escaping (AssetVersion) -> Void) {
        self.session = session
        self.node = node
        self.onRestore = onRestore
    }

    /// Points the canvas node at `version` (one undoable edit).
    static func restore(_ version: AssetVersion, nodeId: String, in canvas: CanvasModel) {
        canvas.update(nodeId) { $0 = $0.showing(version) }
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 12)]
    private var currentURL: String? { session.canvas.nodesByID[node.id]?.url ?? node.url }

    var body: some View {
        VStack(spacing: 0) {
            if resolving {
                ProgressView(L("assetVersions.resolving")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if assetId == nil {
                ContentUnavailableView(L("assetVersions.noAsset.title"), systemImage: "questionmark.square.dashed",
                                       description: Text(L("assetVersions.noAsset.text")))
            } else if let compare {
                compareView(compare.0, compare.1)
            } else {
                grid
            }
            Divider()
            HStack {
                if compare != nil {
                    // action: chrome.visaEllerDolj
                    Button(L("common.back"), systemImage: "chevron.left") { compare = nil }
                } else {
                    // action: sheets.versionerSparaAktuellBildSom
                    Button(L("assetVersions.saveCurrent"), systemImage: "plus.square.on.square") { Task { await addCurrent() } }
                        .disabled(assetId == nil || currentURL == nil || busy || !session.canEdit
                                  || versions.contains { $0.url == currentURL })
                    // action: sheets.versionerJamforTva
                    Button(L("assetVersions.compare")) {
                        let picked = versions.filter { selection.contains($0.id) }
                        if picked.count == 2 { compare = (picked[0], picked[1]); split = 0.5 }
                    }
                    .disabled(selection.count != 2)
                    .help(L("assetVersions.compare.help"))
                }
                ToolMessage(text: message)
                Spacer()
            }
            .padding(10)
        }
        .toolSheet(L("assetVersions.title"), subtitle: L("assetVersions.subtitle"), size: .medium)
        .task { await resolveAndLoad() }
        .confirmDelete($toDelete, title: { L("assetVersions.delete.title", Localization.number(Double($0.version))) },
                       message: L("assetVersions.delete.message")) { v in
            Task { await delete(v) }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(versions.reversed()) { v in cell(v) }
            }
            .padding(16)
        }
        .overlay {
            if versions.isEmpty {
                ContentUnavailableView(L("assetVersions.empty.title"), systemImage: "square.stack.3d.up",
                                       description: Text(L("assetVersions.empty.text")))
            }
        }
    }

    private func cell(_ v: AssetVersion) -> some View {
        let isSelected = selection.contains(v.id)
        let onCanvas = v.url == currentURL
        return VStack(alignment: .leading, spacing: 6) {
            MediaThumbnail(api: session.api, path: v.thumbnailUrl ?? v.url, availability: session.missingMedia.availability(url: v.url), size: CGSize(width: 160, height: 100))
                .overlay(alignment: .topLeading) {
                    if v.status == .promoted {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).padding(4).help(L("assetVersions.main")) // status:ok category: the star of the main version
                            .accessibilityLabel(L("assetVersions.main"))
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(isSelected ? Color.sparkAccent : .clear, lineWidth: 3))
                .opacity(v.status == .archived ? 0.5 : 1)
            HStack {
                Text(L("assetVersions.version", Localization.number(Double(v.version)))).font(.callout.bold())
                // Which save of a linked app it is ("Glimmer 2"): the version's own name.
                if let name = v.savedName { Text(verbatim: name).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("assetVersions.savedName") }
                if onCanvas { StatusChip(.success, L("assetVersions.onCanvas")) }
            }
            Text("\(v.status.title) · \(Int(v.width))×\(Int(v.height)) · \(v.createdAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                // action: sheets.versionerAterstallTillNoden
                Button(L("common.restore")) { onRestore(v); message = L("assetVersions.restored", Localization.number(Double(v.version))) }
                    .disabled(onCanvas || !session.canEdit)
                Menu {
                    // action: sheets.versionerBefordra
                    Button(L("assetVersions.promote")) { Task { await promote(v) } }.disabled(v.status == .promoted)
                    // action: sheets.versionerArkivera
                    Button(L("assetVersions.archive")) { Task { await archive(v) } }.disabled(v.status == .archived)
                    Divider()
                    // action: sheets.versionerRadera
                    Button(L("assetVersions.delete"), role: .destructive) { toDelete = v }
                } label: { Label(L("assetVersions.more.spoken", Localization.number(Double(v.version))), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("shotInspector.more"))
                .disabled(!session.canEdit)
            }
        }
        .contentShape(.rect)
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
                if isSelected { selection.remove(v.id) } else { selection.insert(v.id) }
            } else {
                selection = [v.id]
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A/B wipe: the left part shows A, the right part B.
    private func compareView(_ a: AssetVersion, _ b: AssetVersion) -> some View {
        VStack {
            GeometryReader { geo in
                ZStack {
                    image(b)
                    image(a).mask(alignment: .leading) {
                        Rectangle().frame(width: geo.size.width * split)
                    }
                    Rectangle().fill(.white).frame(width: 2).position(x: geo.size.width * split, y: geo.size.height / 2)
                        .shadow(radius: 2)
                }
            }
            .padding(16)
            HStack {
                Text(L("assetVersions.version", Localization.number(Double(a.version))))
                // action: sheets.versionerJamforTva
                Slider(value: $split, in: 0...1).accessibilityLabel(L("assetVersions.compare.slider"))
                Text(L("assetVersions.version", Localization.number(Double(b.version))))
            }
            .padding(.horizontal, 16)
        }
    }

    private func image(_ v: AssetVersion) -> some View {
        PanelThumbnail(availability: session.missingMedia.availability(url: v.url), shown: v.url,
                       resolveURL: { session.api.resolveMediaURL($0) }, fills: false) { ProgressView() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    private func resolveAndLoad() async {
        // The original asset, also for an image edited in Glimmer or Photoshop (whose URL is the
        // latest save, an upload with an asset of its own).
        assetId = await session.api.originalAssetId(for: session.canvas.nodesByID[node.id] ?? node)
        resolving = false
        if let assetId, session.canEdit, session.canvas.nodesByID[node.id]?.data["assetId"] == nil {
            // Remember the id so the next lookup is free (and web clients get thumbnails).
            session.canvas.adoptAssetId(assetId, for: node.id)
        }
        await load()
    }

    private func load() async {
        guard let assetId else { return }
        do { versions = try await session.api.assetVersions(assetId: assetId); message = nil }
        catch { message = UserFacingError.message(for: error) }
    }

    private func addCurrent() async {
        guard let assetId, let url = currentURL else { return }
        busy = true; defer { busy = false }
        let current = session.canvas.nodesByID[node.id] ?? node
        // Prefer the asset's pixel size; fall back to the node's aspect ratio.
        let asset = try? await session.api.lookupAsset(url: url)
        let width = Double(asset?.width ?? 0) > 0 ? Double(asset!.width!) : current.width
        let height = Double(asset?.height ?? 0) > 0 ? Double(asset!.height!) : current.height
        do {
            let v = try await session.api.createAssetVersion(assetId: assetId, url: url, thumbnailUrl: current.thumbnailUrl,
                                                             width: width, height: height,
                                                             metadata: current.prompt.map { ["prompt": .string($0)] })
            versions.append(v)
            selection = [v.id]
        } catch { message = UserFacingError.message(for: error) }
    }

    private func promote(_ v: AssetVersion) async {
        guard let assetId else { return }
        do { _ = try await session.api.promoteAssetVersion(assetId: assetId, versionId: v.id); await load() }
        catch { message = UserFacingError.message(for: error) }
    }

    private func archive(_ v: AssetVersion) async {
        guard let assetId else { return }
        do { _ = try await session.api.archiveAssetVersion(assetId: assetId, versionId: v.id); await load() }
        catch { message = UserFacingError.message(for: error) }
    }

    private func delete(_ v: AssetVersion) async {
        guard let assetId else { return }
        do { try await session.api.deleteAssetVersion(assetId: assetId, versionId: v.id); versions.removeAll { $0.id == v.id } }
        catch { message = UserFacingError.message(for: error) }
    }
}
