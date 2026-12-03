import SwiftUI
import SparkKit

/// Project snapshots (whole project) and canvas versions (saved under a scene).
struct HistorySheet: View {
    let session: ProjectSession
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker("", selection: $tab) {
                Text(L("historySheet.tab.snapshots")).tag(0)
                Text(L("historySheet.tab.canvasVersions")).tag(1)
            }
            .sparkSegmented().labelsHidden().fixedSize().padding(12)
            Divider()
            if tab == 0 { SnapshotsPane(session: session) } else { CanvasVersionsPane(session: session) }
        }
        .toolSheet(L("historySheet.title"), size: .medium)
    }
}

private struct SnapshotsPane: View {
    let session: ProjectSession
    @State private var snapshots: [ProjectSnapshot] = []
    @State private var interval = 0
    @State private var newName = ""
    @State private var restoreTarget: ProjectSnapshot?
    @State private var deleteTarget: ProjectSnapshot?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(L("historySheet.snapshot.name"), text: $newName).followsAccessibilityValue($newName).textFieldStyle(.roundedBorder).onSubmit { Task { await create() } }
                // action: sheets.sparaSnapshot
                Button(L("historySheet.snapshot.save"), systemImage: "camera.on.rectangle") { Task { await create() } }
                    .disabled(!session.canEdit || busy)
                // action: sheets.intervallForAutomatiskSnapshot
                Picker(L("historySheet.auto"), selection: $interval) {
                    Text(L("historySheet.auto.off")).tag(0)
                    ForEach([15, 30, 60, 120, 240], id: \.self) { m in
                        Text(m < 60 ? L("historySheet.auto.minutes", m.formatted(.number.locale(Localization.locale)))
                                    : L("historySheet.auto.hours", (m / 60).formatted(.number.locale(Localization.locale)))).tag(m)
                    }
                }
                .fixedSize()
                .disabled(!session.canEdit)
                .onChange(of: interval) { _, m in Task { try? await session.api.setAutoSnapshotInterval(projectId: session.project.id, minutes: m) } }
            }
            .padding(12)
            List {
                ForEach(snapshots) { snap in
                    HStack {
                        Image(systemName: snap.isAutomatic ? "clock.arrow.circlepath" : "camera").foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(snap.name)
                            Text(verbatim: [snap.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)),
                                          ByteCountFormatter.string(fromByteCount: Int64(snap.dataSize), countStyle: .file)].joined(separator: " · ") + summary(snap))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        // action: sheets.aterstallSnapshot
                        Button(L("scriptVersions.restore")) { restoreTarget = snap }.disabled(!session.canEdit || busy)
                        // action: sheets.raderaSnapshot
                        Button(L("historySheet.snapshot.delete"), systemImage: "trash", role: .destructive) { deleteTarget = snap }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).disabled(!session.canEdit)
                    }
                }
            }
            .overlay { if snapshots.isEmpty { ContentUnavailableView(L("historySheet.snapshots.empty"), systemImage: "camera.on.rectangle") } }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary).padding(8) }
        }
        .task { await load() }
        .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.snapshot")) }) { snap in
            Task { await remove(snap) }
        }
        .confirmationDialog(L("historySheet.snapshot.restore.question", restoreTarget?.name ?? ""),
                            isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }),
                            titleVisibility: .visible) {
            // action: sheets.aterstallSnapshot
            Button(L("common.restore"), role: .destructive) { if let s = restoreTarget { Task { await restore(s) } } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
                .sparkDefaultAction()
        } message: {
            Text(L("historySheet.snapshot.restore.message"))
        }
    }

    private func summary(_ s: ProjectSnapshot) -> String {
        guard let c = s.tableRowCounts else { return "" }
        let parts = [c["shots"].map { L("count.shots.app", count: $0) },
                     c["canvasObjects"].map { L("historySheet.count.nodes", count: $0) },
                     c["scripts"].map { L("historySheet.count.screenplays", count: $0) }].compactMap { $0 }
        return parts.isEmpty ? "" : " · " + parts.joined(separator: ", ")
    }

    private func load() async {
        snapshots = (try? await session.api.snapshots(projectId: session.project.id)) ?? []
        interval = (try? await session.api.autoSnapshotInterval(projectId: session.project.id)) ?? 0
    }

    private func create() async {
        busy = true; defer { busy = false }
        let name = newName.trimmingCharacters(in: .whitespaces)
        do {
            // Save pending canvas edits first so the snapshot includes them.
            await session.saveCanvas()
            let snap = try await session.api.createSnapshot(projectId: session.project.id,
                                                            name: name.isEmpty ? L("historySheet.snapshot.defaultName", Date().formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale))) : name)
            snapshots.insert(snap, at: 0)
            newName = ""
        } catch { message = UserFacingError.message(for: error) }
    }

    private func restore(_ snap: ProjectSnapshot) async {
        busy = true; defer { busy = false }
        do {
            await session.saveCanvas()
            try await session.api.restoreSnapshot(projectId: session.project.id, snapshotId: snap.id)
            // Canvas and screenplays update live from the server; reload the structure.
            await session.store.load()
            await session.library.load()
            message = L("historySheet.snapshot.restored", snap.name)
            await load()
        } catch { message = L("historySheet.snapshot.restoreFailed", UserFacingError.message(for: error)) }
    }

    private func remove(_ snap: ProjectSnapshot) async {
        do {
            try await session.api.deleteSnapshot(projectId: session.project.id, snapshotId: snap.id)
            snapshots.removeAll { $0.id == snap.id }
        } catch { message = UserFacingError.message(for: error) }
    }
}

private struct CanvasVersionsPane: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    @State private var versions: [CanvasVersionMeta] = []
    @State private var newName = ""
    @State private var message: String?
    @State private var restoreTarget: CanvasVersionMeta?
    @State private var deleteTarget: CanvasVersionMeta?

    private var sceneId: String? { session.store.selectedSceneId ?? session.store.scenes.first?.id }

    var body: some View {
        VStack(spacing: 0) {
            if let sceneId {
                HStack {
                    Text(L("storyClock.scene", session.store.sceneName(sceneId))).foregroundStyle(.secondary)
                    TextField(L("historySheet.version.name"), text: $newName).followsAccessibilityValue($newName).textFieldStyle(.roundedBorder).onSubmit { Task { await save(sceneId) } }
                    // action: sheets.sparaCanvasversion
                    Button(L("historySheet.version.save"), systemImage: "square.and.arrow.down") { Task { await save(sceneId) } }
                        .disabled(!session.canEdit)
                }
                .padding(12)
                List(versions) { v in
                    HStack {
                        if let thumb = v.thumbnail, let url = app.api.resolveMediaURL(thumb) {
                            PanelThumbnail(availability: session.missingMedia.availability(url: thumb), shown: thumb,
                                           resolveURL: { _ in url }, fills: false) { Color.secondary.opacity(0.1) }
                                .frame(width: 80, height: 45)
                        }
                        VStack(alignment: .leading) {
                            Text(v.name)
                            Text(verbatim: [v.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Localization.locale)),
                                          L("historySheet.count.nodes", count: v.nodeCount)].joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        // action: sheets.aterstallCanvasversion
                        Button(L("scriptVersions.restore")) { restoreTarget = v }.disabled(!session.canEdit)
                        // action: sheets.raderaCanvasversion
                        Button(L("historySheet.version.delete"), systemImage: "trash", role: .destructive) { deleteTarget = v }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).disabled(!session.canEdit)
                    }
                }
                .overlay { if versions.isEmpty { ContentUnavailableView(L("historySheet.versions.empty"), systemImage: "square.stack.3d.up") } }
                .task(id: sceneId) { await load(sceneId) }
                .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.version")) }) { v in
                    Task { await remove(v, sceneId) }
                }
                .confirmationDialog(L("historySheet.version.restore.question", restoreTarget?.name ?? ""),
                                    isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }),
                                    titleVisibility: .visible) {
                    // action: sheets.aterstallCanvasversion
                    Button(L("common.restore")) { if let v = restoreTarget { Task { await restore(v, sceneId) } } }
                    // action: chrome.stangUtanAndring
                    Button(L("common.cancel"), role: .cancel) {}
                } message: {
                    Text(L("historySheet.version.restore.message"))
                }
            } else {
                ContentUnavailableView(L("shots.noScene"), systemImage: "film", description: Text(L("historySheet.noScene.text")))
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary).padding(8) }
        }
    }

    private func load(_ sceneId: String) async {
        versions = (try? await session.api.canvasVersions(sceneId: sceneId)) ?? []
    }

    private func save(_ sceneId: String) async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        do {
            try await session.api.saveCanvasVersion(sceneId: sceneId, name: name.isEmpty ? nil : name, nodes: session.canvas.allNodes)
            newName = ""
            await load(sceneId)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func restore(_ v: CanvasVersionMeta, _ sceneId: String) async {
        do {
            let full = try await session.api.canvasVersion(sceneId: sceneId, versionId: v.id)
            session.canvas.replaceAll(with: full.nodes)
            message = L("historySheet.version.restored", v.name)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func remove(_ v: CanvasVersionMeta, _ sceneId: String) async {
        do {
            try await session.api.deleteCanvasVersion(sceneId: sceneId, versionId: v.id)
            versions.removeAll { $0.id == v.id }
        } catch { message = UserFacingError.message(for: error) }
    }
}
