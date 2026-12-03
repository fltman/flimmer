import SwiftUI
import SparkKit

/// Every asset in the arbetsyta, across projects: search, filter by type and project, page
/// further than the first screenful, preview with metadata, move an asset to another project,
/// and move it to the server's trash ("Flytta till papperskorgen", refused with what uses it
/// while anything does) or bring it back from the trash view ("Återställ"). Browsing, moving and
/// the trash are free (no AI is involved). `revision` changes when the arbetsyta's assets did
/// (`assets:changed`, someone else trashed or restored one): the list is read again.
struct WorkspaceAssetsView: View {
    let workspace: Workspace
    let projects: [Project]
    var revision = 0
    let openProject: (Project.ID) -> Void
    @Environment(AppSession.self) private var app
    @State private var query = WorkspaceAssetQuery()
    @State private var list = WorkspaceAssetList()
    @State private var selection: WorkspaceAsset.ID?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    /// The trash instead of the assets.
    @State private var showTrash = false
    @State private var trash: [TrashedAsset] = []
    @State private var trashSelection: TrashedAsset.ID?
    /// The server has no trash (older than this app).
    @State private var trashUnsupported = false

    private var types: [(String?, String)] { [(nil, L("assets.type.all")), ("image", L("assets.type.images")), ("video", L("assets.type.video")), ("reference", L("assets.type.references"))] }
    private var editableProjects: [Project] { projects.filter { $0.myRole != .viewer } }
    private var selected: WorkspaceAsset? { list.assets.first { $0.id == selection } }
    private var canEditWorkspace: Bool { workspace.role != .viewer }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                filters
                Divider()
                if showTrash { trashGrid } else { assetGrid }
            }
            // Both columns fill the height: a split view leaves a column at its ideal height
            // and puts it at the bottom, which cut the grid off below the search field.
            .frame(minWidth: 460, maxHeight: .infinity, alignment: .top)
            Group { if showTrash { trashDetail } else { detail } }
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 380, maxHeight: .infinity)
        }
        .toolSheet(L("start.stat.assets"), subtitle: showTrash
                   ? L("assets.subtitle.trash", workspace.name, "\(trash.count)")
                   : list.hasMore ? L("assets.subtitle.shownOrMore", workspace.name, "\(list.assets.count)") : L("assets.subtitle.shown", workspace.name, "\(list.assets.count)"), size: .large)
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))   // debounce typing
            await load(reset: true)
        }
        .task(id: showTrash) { if showTrash { await loadTrash() } }
        .onChange(of: revision) {
            Task {
                await load(reset: true)
                if showTrash { await loadTrash() }
            }
        }
    }

    private var assetGrid: some View {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) {
                        // action: sheets.tillgangarSokFiltreraFler
                        ForEach(list.assets) { cell($0) }
                    }
                    .padding(14)
                    if list.hasMore {
                        // action: sheets.tillgangarSokFiltreraFler
                        Button {
                            Task { await load(reset: false) }
                        } label: {
                            if loadingMore { ProgressView().controlSize(.small) } else { Text(L("common.showMore")) }
                        }
                        .disabled(loadingMore)
                        .padding(.bottom, 14)
                        .accessibilityIdentifier("assets.loadMore")
                    }
                }
                .scrollMoreCue()
                .overlay {
                    if loading { ProgressView() }
                    else if list.assets.isEmpty { ContentUnavailableView(L("assets.empty"), systemImage: "photo.stack") }
                }
    }

    private var trashGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) {
                // action: sheets.tillgangarVisaPapperskorgen
                ForEach(trash) { trashCell($0) }
            }
            .padding(14)
        }
        .overlay {
            if trashUnsupported {
                ContentUnavailableView(L("assets.trash.unsupported"), systemImage: "trash.slash",
                                       description: Text(L("assets.trash.unsupported.text")))
            } else if trash.isEmpty {
                ContentUnavailableView(L("workspaceTrash.empty"), systemImage: "trash")
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            // action: sheets.tillgangarSokFiltreraFler
            TextField(L("assets.search"), text: $query.text)
                .followsAccessibilityValue($query.text)
                .textFieldStyle(.plain)
                .disabled(showTrash)
                .accessibilityIdentifier("assets.search")
            // action: sheets.tillgangarSokFiltreraFler
            Picker(L("common.type"), selection: $query.type) {
                ForEach(types, id: \.1) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().fixedSize()
            .disabled(showTrash)
            .accessibilityIdentifier("assets.type")
            // action: sheets.tillgangarSokFiltreraFler
            Picker(L("assets.project"), selection: $query.projectId) {
                Text(L("browser.allProjects")).tag(String?.none)
                Divider()
                ForEach(projects) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden().fixedSize()
            .disabled(showTrash)
            .accessibilityIdentifier("assets.project")
            // action: sheets.tillgangarVisaPapperskorgen
            Toggle(isOn: $showTrash) { Label(L("workspaceTrash.title"), systemImage: "trash") }
                .toggleStyle(.button)
                // Never squeezed to "Pappers…": the search field is what gives way.
                .fixedSize()
                .help(L("assets.trash.help"))
                .accessibilityIdentifier("assets.showTrash")
        }
        .padding(12)
    }

    private func cell(_ asset: WorkspaceAsset) -> some View {
        let isSelected = selection == asset.id
        return VStack(alignment: .leading, spacing: 4) {
            Color.secondary.opacity(0.12)
                .frame(height: 96).frame(maxWidth: .infinity)
                .overlay {
                    LibraryThumbnail(availability: asset.availability, path: asset.thumbnailUrl ?? asset.url, isVideo: asset.type == "video",
                                     resolveURL: { app.api.resolveMediaURL($0) })
                }
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isSelected ? Color.sparkAccent : .clear, lineWidth: 3))
            Text(asset.title).font(.caption).lineLimit(2)
            Text(asset.projectName ?? L("assets.noProject")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(.rect)
        .onTapGesture { selection = asset.id }
        .contextMenu {
            moveMenu(asset)
            Divider()
            trashButton(asset)
        }
        // One element per asset, found by the asset's id; a file that is gone is said after the
        // name, in the mark's own words (the mark's identifier used to become the whole cell's,
        // and the cell said the file name only).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(asset.availability.map { "\(asset.title), \($0.spoken)" } ?? asset.title)
        .accessibilityValue(asset.projectName ?? L("assets.noProject"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection = asset.id }
        .accessibilityIdentifier("assets.cell.\(asset.id)")
    }

    @ViewBuilder
    private func moveMenu(_ asset: WorkspaceAsset) -> some View {
        Menu(L("assets.moveToProject")) {
            ForEach(editableProjects) { project in
                // action: sheets.tillgangarFlyttaTillProjekt
                Button(project.name) { Task { await move(asset, to: project) } }
                    .disabled(project.id == asset.projectId)
            }
        }
        .disabled(editableProjects.isEmpty)
    }

    private func trashButton(_ asset: WorkspaceAsset) -> some View {
        // action: sheets.tillgangarLaggIPapperskorgen
        Button(L("assets.moveToTrash"), systemImage: "trash", role: .destructive) {
            Task { await moveToTrash(asset) }
        }
        .disabled(!canEditWorkspace)
    }

    private func trashCell(_ asset: TrashedAsset) -> some View {
        let isSelected = trashSelection == asset.id
        return VStack(alignment: .leading, spacing: 4) {
            Color.secondary.opacity(0.12)
                .frame(height: 96).frame(maxWidth: .infinity)
                .overlay {
                    LibraryThumbnail(availability: nil, path: asset.thumbnailUrl ?? asset.url, isVideo: asset.type == "video",
                                     resolveURL: { app.api.resolveMediaURL($0) })
                }
                .clipShape(.rect(cornerRadius: 6))
                .opacity(0.6)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isSelected ? Color.sparkAccent : .clear, lineWidth: 3))
            Text(asset.title).font(.caption).lineLimit(2)
            Text(L("assets.deleted", asset.deletedAt.formatted(date: .abbreviated, time: .shortened))).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(.rect)
        .onTapGesture { trashSelection = asset.id }
        .contextMenu {
            // action: sheets.tillgangarAterstall
            Button(L("common.restore"), systemImage: "arrow.uturn.backward") { Task { await restore(asset) } }
                .disabled(!canEditWorkspace)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(asset.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var trashDetail: some View {
        if let asset = trash.first(where: { $0.id == trashSelection }) {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: app.api.resolveMediaURL(asset.thumbnailUrl ?? asset.url)) { $0.resizable().scaledToFit() }
                    placeholder: { Color.secondary.opacity(0.12).frame(height: 160) }
                    .clipShape(.rect(cornerRadius: 8))
                Text(asset.title).font(.headline).textSelection(.enabled)
                Text(L("assets.trash.since", asset.deletedAt.formatted(date: .abbreviated, time: .shortened)))
                    .font(.callout).foregroundStyle(.secondary)
                // action: sheets.tillgangarAterstall
                Button(L("common.restore"), systemImage: "arrow.uturn.backward") { Task { await restore(asset) } }
                    .disabled(!canEditWorkspace)
                    .accessibilityIdentifier("assets.restore")
                if let error { StatusLabel(.error, error).font(.caption) }
                Spacer()
            }
            .padding(14)
        } else {
            ContentUnavailableView(L("assets.choose"), systemImage: "trash",
                                   description: Text(error ?? L("assets.trash.choose.text")))
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let asset = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // The file may be gone: the thumbnail with the mark, or the words when nothing is left.
                    if let gone = asset.availability {
                        MissingMediaPlaceholder(availability: gone, isVideo: asset.type == "video", resolveURL: { app.api.resolveMediaURL($0) })
                            .frame(minHeight: 160, maxHeight: 280)
                    } else {
                        AsyncImage(url: app.api.resolveMediaURL(asset.thumbnailUrl ?? asset.url)) { $0.resizable().scaledToFit() }
                            placeholder: { Color.secondary.opacity(0.12).frame(height: 160) }
                            .clipShape(.rect(cornerRadius: 8))
                    }
                    Text(asset.title).font(.headline).textSelection(.enabled)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        row(L("common.type"), asset.type)
                        row(L("assets.project"), asset.projectName ?? L("assets.noProject"))
                        row(L("assets.created"), asset.createdAt.formatted(date: .abbreviated, time: .shortened))
                        if let by = asset.createdByName { row(L("assets.by"), by) }
                        if let size = asset.dimensions { row(L("assets.size"), size) }
                        if let model = asset.model { row(L("analytics.model"), model) }
                    }
                    .font(.callout)
                    if let prompt = asset.prompt {
                        section(L("assets.prompt"), prompt)
                    }
                    if let description = asset.aiDescription {
                        section(L("nameSheet.description"), description)
                    }
                    HStack {
                        moveMenu(asset)
                            .fixedSize()
                            .accessibilityIdentifier("assets.move")
                        if let id = asset.projectId, projects.contains(where: { $0.id == id }) {
                            // action: sheets.tillgangarOppnaProjektet
                            Button(L("assets.openProject")) { openProject(id) }
                                .accessibilityIdentifier("assets.openProject")
                        }
                    }
                    trashButton(asset)
                        .accessibilityIdentifier("assets.trash")
                    if let error { StatusLabel(.error, error).font(.caption) }
                }
                .padding(14)
            }
        } else {
            ContentUnavailableView(L("assets.choose"), systemImage: "photo",
                                   description: Text(error ?? L("assets.choose.text")))
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func load(reset: Bool) async {
        if reset { loading = true } else { loadingMore = true }
        defer { loading = false; loadingMore = false }
        do {
            let page = try await app.api.workspaceAssets(workspaceId: workspace.id, query, cursor: reset ? nil : list.nextCursor)
            list.apply(page, reset: reset)
            if reset, !list.assets.contains(where: { $0.id == selection }) { selection = nil }
            error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }

    /// To the trash; refused (with what uses it) while anything does.
    private func moveToTrash(_ asset: WorkspaceAsset) async {
        do {
            switch try await app.api.trashAsset(asset.id) {
            case .done:
                list.trashed(asset.id)
                if selection == asset.id { selection = nil }
                error = nil
            case .unsupported:
                error = L("assets.trash.unsupported.short")
            }
        } catch let inUse as AssetInUseError {
            selection = asset.id
            error = L("assets.trash.inUse", inUse.summary)
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func restore(_ asset: TrashedAsset) async {
        do {
            _ = try await app.api.restoreAsset(asset.id)
            trash.removeAll { $0.id == asset.id }
            if trashSelection == asset.id { trashSelection = nil }
            error = nil
            await load(reset: true)
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func loadTrash() async {
        do {
            trash = try await app.api.trashedAssets(workspaceId: workspace.id)
            trashUnsupported = false
            if !trash.contains(where: { $0.id == trashSelection }) { trashSelection = nil }
        } catch {
            trash = []
            if case APIError.server(404, "Not found", _) = error { trashUnsupported = true } else { self.error = UserFacingError.message(for: error) }
        }
    }

    private func move(_ asset: WorkspaceAsset, to project: Project) async {
        do {
            try await app.api.moveAsset(asset.id, toProject: project.id)
            list.moved(asset.id, to: (id: project.id, name: project.name), filter: query.projectId)
            error = nil
        } catch { self.error = UserFacingError.message(for: error) }
    }
}
