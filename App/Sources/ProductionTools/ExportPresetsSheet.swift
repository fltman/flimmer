import SwiftUI
import SparkKit

/// Export presets (built-ins are locked) and batch export of scenes to files.
///
/// Only the formats batch export makes are offered (`ExportPresetsSheet.formats`: FCPXML, EDL,
/// CSV, JSON), and only presets in them are listed (`batchable`). The server also has presets
/// for PDF and PNG sequences (the built-ins Social Media, Instagram Story and Storyboard PDF),
/// which its batch export does not make: they are not shown, so nothing is offered that cannot
/// be exported here. The storyboard's PDF is made with Export PDF… in the storyboard.
struct ExportPresetsSheet: View {
    let session: ProjectSession
    @State private var presets: [ExportPreset] = []
    @State private var selectedId: String?
    @State private var editor: PresetDraft?
    @State private var sceneIds: Set<String> = []
    @State private var result: BatchExportResult?
    @State private var busy = false
    @State private var message: String?
    @State private var confirmDelete = false

    init(session: ProjectSession) { self.session = session }

    struct PresetDraft: Equatable {
        var id: String?
        var name = L("exportPresets.new")
        var format: ExportFormat = .csv
        var width = 1920
        var height = 1080
        var quality: ExportSettings.Quality = .standard
        var fileNameTemplate = "{project}_{scene}_{date}"
        var includeDialogue = true
        var includeShotDetails = true
        var watermark = ExportWatermark()

        init() {}
        init(_ p: ExportPreset) {
            id = p.id; name = p.name; format = p.format; width = p.resolution.width; height = p.resolution.height
            quality = p.settings.quality ?? .standard; fileNameTemplate = p.settings.fileNameTemplate ?? ""
            includeDialogue = p.settings.includeDialogue ?? true; includeShotDetails = p.settings.includeShotDetails ?? true
            watermark = p.watermark ?? ExportWatermark()
        }

        var settings: ExportSettings {
            ExportSettings(includeDialogue: includeDialogue, includeShotDetails: includeShotDetails,
                           fileNameTemplate: fileNameTemplate.isEmpty ? nil : String(fileNameTemplate.prefix(200)), quality: quality)
        }
        var resolution: ExportResolution { ExportResolution(width: min(max(width, 1), 8192), height: min(max(height, 1), 8192)) }
    }

    private var selected: ExportPreset? { presets.first { $0.id == selectedId } }

    /// The formats a preset can have here: those batch export makes.
    static let formats = ExportFormat.allCases.filter(\.supportsBatch)

    /// The presets batch export can use, in the server's order.
    static func batchable(_ presets: [ExportPreset]) -> [ExportPreset] { presets.filter { $0.format.supportsBatch } }

    var body: some View {
        HSplitView {
            List(selection: $selectedId) {
                Section(L("exportPresets.builtIn")) {
                    ForEach(presets.filter(\.isBuiltIn)) { row($0) }
                }
                Section(L("exportPresets.own")) {
                    ForEach(presets.filter { !$0.isBuiltIn }) { row($0) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // action: sheets.nyExportforinstallning
                Button(L("exportPresets.new"), systemImage: "plus") { selectedId = nil; editor = PresetDraft() }
                    .buttonStyle(.borderless).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!session.canEdit)
            }
            // After the inset, so the whole pane (list and its bottom button) has the width limit.
            .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)

            VStack(spacing: 0) {
                if let editor { presetEditor(editor) } else if let selected { presetSummary(selected) }
                else { ContentUnavailableView(L("exportPresets.choose"), systemImage: "square.and.arrow.up.on.square") }
                Divider()
                batchPane
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .exportPreflightQuestion(session.exportPreflight, host: ExportPreflightHost.exportPresets)
        .toolSheet(L("exportPresets.title"), size: .large)
        .task {
            await load()
            if sceneIds.isEmpty, let id = session.store.selectedSceneId ?? session.store.scenes.first?.id { sceneIds = [id] }
        }
        .onChange(of: selectedId) { if selectedId != nil { editor = nil } }
        .confirmDestructive(ConfirmText.delete(selected.map(Self.displayName), fallback: L("confirm.delete.thing.preset")), isPresented: $confirmDelete) {
            Task { await deleteSelected() }
        }
    }

    private func row(_ p: ExportPreset) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(Self.displayName(p))
                Text("\(p.format.title) · \(Self.resolutionLabel(p.resolution))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if p.isBuiltIn { Image(systemName: "lock.fill").foregroundStyle(.tertiary).help(L("exportPresets.locked.help"))
                .accessibilityLabel(L("exportPresets.locked.spoken")) }
        }
        .tag(p.id)
    }

    /// The server's built-in presets in the app's language; everything else is shown as is.
    static func displayName(_ p: ExportPreset) -> String {
        switch p.id {
        case "builtin-social-media": L("exportPresets.preset.social")
        case "builtin-youtube": L("exportPresets.preset.youtube")
        case "builtin-instagram-story": L("exportPresets.preset.story")
        case "builtin-cinema": L("exportPresets.preset.cinema")
        case "builtin-storyboard-pdf": L("exportPresets.preset.storyboardPDF")
        default: p.name
        }
    }

    static func resolutionLabel(_ r: ExportResolution) -> String {
        switch r.label {
        case "A4 Landscape": L("exportPresets.a4Landscape") // i18n:ok the server's own label
        case "A4 Portrait": L("exportPresets.a4Portrait") // i18n:ok the server's own label
        case "\(r.width)x\(r.height)": "\(r.width) × \(r.height)"
        default: r.label
        }
    }

    private func presetSummary(_ p: ExportPreset) -> some View {
        Form {
            LabeledContent(L("commandGroup.format"), value: p.format.title)
            LabeledContent(L("exportPresets.resolution"), value: "\(p.resolution.width) × \(p.resolution.height)")
            if p.isBuiltIn { LabeledContent(L("common.type"), value: L("exportPresets.builtIn.duplicate")) }
            if let q = p.settings.quality { LabeledContent(L("exportPresets.quality"), value: q.title) }
            if let t = p.settings.fileNameTemplate { LabeledContent(L("exportPresets.fileName"), value: t) }
            if let w = p.watermark, w.enabled { LabeledContent(L("exportPresets.watermark"), value: w.text ?? L("lightbox.image")) }
            HStack {
                if !p.isBuiltIn {
                    // action: sheets.raderaForinstallning
                    Button(L("assetVersions.delete"), role: .destructive) { confirmDelete = true }
                    // action: sheets.redigeraForinstallning
                    Button(L("comfyUI.edit")) { editor = PresetDraft(p) }
                }
                // action: sheets.dupliceraForinstallning
                Button(L("canvas.duplicate")) { var d = PresetDraft(p); d.id = nil; d.name = L("exportPresets.copyName", Self.displayName(p)); editor = d; selectedId = nil }
            }
            .disabled(!session.canEdit)
        }
        .formStyle(.grouped)
    }

    private func presetEditor(_ draft: PresetDraft) -> some View {
        let binding = Binding<PresetDraft>(get: { editor ?? draft }, set: { editor = $0 })
        return Form {
            FormTextField(L("common.name"), text: binding.name, width: nil)
            // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
            Picker(L("commandGroup.format"), selection: binding.format) {
                ForEach(Self.formats) { Text($0.title).tag($0) }
            }
            LabeledContent(L("exportPresets.resolution")) {
                HStack(spacing: 6) {
                    TextField(L("exportPresets.width"), value: binding.width, format: .number.grouping(.never))
                        .followsAccessibilityValue()
                        .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 72)
                    Text("×").foregroundStyle(.secondary)
                    TextField(L("exportPresets.height"), value: binding.height, format: .number.grouping(.never))
                        .followsAccessibilityValue()
                        .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 72)
                    Text(verbatim: "px").foregroundStyle(.secondary)
                }
            }
            // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
            Picker(L("exportPresets.quality"), selection: binding.quality) {
                ForEach(ExportSettings.Quality.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            FormTextField(L("exportPresets.fileNameTemplate"), text: binding.fileNameTemplate,
                          prompt: "{project}_{scene}_{shot}_{take}_{date}", width: nil)
            LabeledContent(L("exportPresets.insert")) {
                HStack(spacing: 4) {
                    ForEach(Self.fileNameTokens, id: \.self) { token in
                        // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                        Button(token) { binding.wrappedValue.fileNameTemplate += token }
                            .controlSize(.small)
                            .accessibilityIdentifier("exportPresets.token.\(token)")
                    }
                }
            }
            LabeledContent(L("exportPresets.example")) {
                Text(Self.previewFileName(binding.wrappedValue.fileNameTemplate, project: session.project.name))
                    .font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
            Toggle(L("exportPresets.includeDialogue"), isOn: binding.includeDialogue)
            // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
            Toggle(L("exportPresets.includeShotDetails"), isOn: binding.includeShotDetails)
            Section(L("exportPresets.watermark")) {
                // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                Toggle(L("exportPresets.useWatermark"), isOn: binding.watermark.enabled)
                if binding.wrappedValue.watermark.enabled {
                    FormTextField(L("canvas.default.text"), text: Binding(get: { binding.wrappedValue.watermark.text ?? "" },
                                                        set: { binding.wrappedValue.watermark.text = $0.isEmpty ? nil : $0 }),
                                  prompt: L("exportPresets.watermark"), width: nil)
                    FormTextField(L("exportPresets.watermarkImage"), text: Binding(get: { binding.wrappedValue.watermark.imageUrl ?? "" },
                                                                       set: { binding.wrappedValue.watermark.imageUrl = $0.isEmpty ? nil : $0 }),
                                  prompt: L("exportPresets.watermarkImage.prompt"), width: nil)
                        .accessibilityIdentifier("exportPresets.watermarkImage")
                    // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                    Picker(L("exportPresets.position"), selection: binding.watermark.position) {
                        ForEach(ExportWatermark.Position.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                    Slider(value: binding.watermark.opacity, in: 0...1) { Text(L("exportPresets.opacity")) }
                    // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                    Slider(value: binding.watermark.scale, in: 0.1...1) { Text(L("assets.size")) }
                    watermarkPreview(binding.wrappedValue)
                }
            }
            HStack {
                Spacer()
                // action: chrome.stangUtanAndring
                Button(L("common.cancel")) { editor = nil }
                // action: sheets.nyExportforinstallning, sheets.redigeraForinstallning
                Button(draft.id == nil ? L("common.create") : L("common.save")) { Task { await saveEditor() } }
                    .sparkDefaultAction()
                    .disabled(busy || binding.wrappedValue.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private func watermarkPreview(_ d: PresetDraft) -> some View {
        let alignment: Alignment = switch d.watermark.position {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .center: .center
        }
        return RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            .aspectRatio(CGFloat(max(d.width, 1)) / CGFloat(max(d.height, 1)), contentMode: .fit)
            .frame(maxHeight: 120)
            .overlay(alignment: alignment) {
                if let path = d.watermark.imageUrl, d.watermark.text == nil,
                   let url = session.api.resolveMediaURL(path) {
                    AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView().controlSize(.small) }
                        .frame(width: 20 + 80 * d.watermark.scale, height: 20 + 80 * d.watermark.scale)
                        .opacity(d.watermark.opacity).padding(8)
                } else {
                    Text(d.watermark.text ?? L("exportPresets.watermark"))
                        .font(.system(size: 10 + 20 * d.watermark.scale, weight: .bold))
                        .opacity(d.watermark.opacity).padding(8)
                }
            }
            .accessibilityHidden(true)
    }

    static let fileNameTokens = ["{project}", "{scene}", "{shot}", "{take}", "{date}"]

    /// The template with sample values, as a file name would come out.
    static func previewFileName(_ template: String, project: String) -> String {
        let date = Date.now.formatted(.iso8601.year().month().day())
        let filled = template
            .replacingOccurrences(of: "{project}", with: project)
            .replacingOccurrences(of: "{scene}", with: L("exportPresets.sampleScene"))
            .replacingOccurrences(of: "{shot}", with: L("exportPresets.sampleShot"))
            .replacingOccurrences(of: "{take}", with: "v1")
            .replacingOccurrences(of: "{date}", with: date)
        return filled.isEmpty ? "–" : filled
    }

    // MARK: Batch export

    @ViewBuilder private var batchPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("exportPresets.batch")).font(.headline)
                Spacer()
                // action: sheets.exporteraScener
                Button(L("changes.all")) { sceneIds = Set(session.store.scenes.map(\.id)) }.buttonStyle(.borderless)
                // action: sheets.exporteraScener
                Button(L("exportPresets.none")) { sceneIds = [] }.buttonStyle(.borderless)
            }
            List {
                ForEach(session.store.scenes) { ref in
                    // action: sheets.exporteraScener
                    Toggle(isOn: Binding(get: { sceneIds.contains(ref.id) },
                                         set: { if $0 { sceneIds.insert(ref.id) } else { sceneIds.remove(ref.id) } })) {
                        Text("\(ref.story.name) › \(ref.scene.name)")
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(minHeight: 90, maxHeight: 150)
            .overlay { if session.store.scenes.isEmpty { Text(L("exportPresets.noScenes")).foregroundStyle(.secondary) } }
            let blocked = batchBlockedReason
            HStack {
                // action: sheets.exporteraScener
                Button(L("exportPresets.export", count: sceneIds.count), systemImage: "square.and.arrow.up") {
                    Task { await runBatch() }
                }
                .buttonStyle(.bordered)
                .disabled(blocked != nil || busy)
                .help(blocked ?? L("exportPresets.batch.help"))
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                if let result, result.succeeded > 0 {
                    // action: sheets.sparaAllaEllerEnFil
                    Button(L("exportPresets.saveAll")) { Task { await saveAll(result) } }
                }
            }
            if let blocked {
                StatusLabel(.info, blocked, prominent: false).font(.caption)
            }
            if let result, let skipped = SkippedMedia.filesNote(result.skippedMedia) {
                StatusLabel(.warning, skipped).font(.caption).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportPresets.skipped")
            }
            if let result {
                ForEach(result.exports) { item in
                    HStack {
                        if item.succeeded {
                            Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityLabel(L("exportPresets.created"))
                        } else {
                            StatusSymbol(.error, label: L("generation.failed"))
                        }
                        VStack(alignment: .leading) {
                            Text(item.fileName).lineLimit(1)
                            if let e = item.error { Text(UserFacingError.message(for: e)).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer()
                        // action: sheets.sparaAllaEllerEnFil
                        if item.succeeded { Button(L("lightbox.save")) { Task { await saveOne(item) } } }
                    }
                }
            }
            ToolMessage(text: message)
        }
        .padding(12)
    }

    /// Why the batch button cannot act right now (shown under it), or nil when it can.
    private var batchBlockedReason: String? {
        if !session.canEdit { return L("exportPresets.needEdit") }
        guard selected != nil else { return L("exportPresets.choosePreset") }
        if sceneIds.isEmpty { return L("exportPresets.selectScene") }
        return nil
    }

    // MARK: Actions

    private func load() async {
        do {
            presets = Self.batchable(try await session.api.exportPresets(workspaceId: session.project.workspaceId))
            if selectedId == nil, editor == nil { selectedId = presets.first?.id }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func saveEditor() async {
        guard let d = editor else { return }
        busy = true; defer { busy = false }
        let ws = session.project.workspaceId
        do {
            let saved: ExportPreset
            if let id = d.id {
                saved = try await session.api.updateExportPreset(workspaceId: ws, id: id, ExportPresetInput(
                    name: d.name, format: d.format, resolution: d.resolution, watermark: d.watermark, settings: d.settings))
            } else {
                saved = try await session.api.createExportPreset(workspaceId: ws, name: String(d.name.prefix(100)), format: d.format,
                                                                 resolution: d.resolution, watermark: d.watermark.enabled ? d.watermark : nil,
                                                                 settings: d.settings)
            }
            await load()
            editor = nil
            selectedId = saved.id
            message = nil
        } catch { message = UserFacingError.message(for: error) }
    }

    private func deleteSelected() async {
        guard let p = selected else { return }
        do {
            try await session.api.deleteExportPreset(workspaceId: session.project.workspaceId, id: p.id)
            presets.removeAll { $0.id == p.id }
            selectedId = presets.first?.id
        } catch { message = UserFacingError.message(for: error) }
    }

    private func runBatch() async {
        guard let p = selected else { return }
        busy = true; defer { busy = false }
        // Keep the project's scene order.
        let ordered = session.store.scenes.map(\.id).filter(sceneIds.contains)
        // Before anything is made: how many files are missing, and the choice to go on.
        guard await session.confirmExport(.batchExport, sceneIds: ordered, host: ExportPreflightHost.exportPresets) else { return }
        do {
            result = try await session.api.batchExport(projectId: session.project.id, presetId: p.id, sceneIds: ordered)
            message = result.map { L("exportPresets.made", Localization.number(Double($0.succeeded)), Localization.number(Double($0.totalScenes))) }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func saveOne(_ item: BatchExportResult.Item) async {
        guard let url = item.url else { return }
        do {
            let file = try await session.api.downloadMedia(url, fileName: item.fileName, to: FileManager.default.temporaryDirectory)
            defer { try? FileManager.default.removeItem(at: file) }
            let data = try Data(contentsOf: file)
            if let saved = try FilePanels.save(data, suggestedName: item.fileName, type: .data) {
                message = L("chainOfTitle.saved", saved.lastPathComponent)
            }
        } catch { message = UserFacingError.message(for: error) }
    }

    private func saveAll(_ result: BatchExportResult) async {
        guard let folder = FilePanels.chooseFolder(prompt: L("exportPresets.saveHere")) else { return }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        var saved = 0
        for item in result.exports where item.succeeded {
            do { _ = try await session.api.downloadMedia(item.url!, fileName: item.fileName, to: folder); saved += 1 }
            catch { message = "\(item.fileName): \(UserFacingError.message(for: error))" }
        }
        message = L("exportPresets.savedFiles", count: saved, folder.lastPathComponent)
    }
}
