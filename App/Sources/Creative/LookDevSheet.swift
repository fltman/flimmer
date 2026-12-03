import SwiftUI
import SparkKit

/// Look development: mood boards → style references, and color palettes.
struct LookDevSheet: View {
    let session: ProjectSession
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            // action: chrome.valjFlik
            Picker("", selection: $tab) {
                Text(L("lookDev.tab.moodboards")).tag(0)
                Text(L("lookDev.tab.styleReferences")).tag(1)
                Text(L("lookDev.tab.palettes")).tag(2)
            }
            .sparkSegmented().labelsHidden().fixedSize().padding(12)
            Divider()
            switch tab {
            case 0: MoodBoardsPane(session: session)
            case 1: StyleReferencesPane(session: session)
            default: PalettesPane(session: session)
            }
        }
        .toolSheet(L("lookDev.title"), size: .large)
    }
}

// MARK: - Mood boards

private struct MoodBoardsPane: View {
    let session: ProjectSession
    @Environment(AppSession.self) private var app
    @State private var boards: [MoodBoard] = []
    @State private var selected: MoodBoard.ID?
    @State private var assets: [String: Asset] = [:]
    @State private var description = ""
    @State private var busy = false
    @State private var message: String?
    @State private var paid = PaidActionPresenter()
    @State private var deleteTarget: MoodBoard?
    @State private var removeImageId: String?
    @State private var showFromScript = false
    /// Image prompts the last "Från manus" run proposed, for the board it created.
    @State private var scriptPrompts: [String: ScriptMoodBoard] = [:]

    var body: some View {
        HSplitView {
            List(selection: $selected) {
                ForEach(boards) { board in
                    VStack(alignment: .leading) {
                        Text(board.name)
                        Text(status(board)).font(.caption).foregroundStyle(.secondary)
                    }.tag(board.id)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    // action: sheets.nyMoodboardAvMarkeradeBilder
                    Button(L("lookDev.moodboard.new"), systemImage: "plus") { Task { await create() } }
                        .disabled(!session.canEdit)
                        .help(L("lookDev.moodboard.new.help"))
                    // action: sheets.moodboardFranManus
                    Button(L("lookDev.moodboard.fromScript"), systemImage: "doc.text.magnifyingglass") { showFromScript = true }
                        .disabled(!session.canEdit)
                        .help(L("lookDev.moodboard.fromScript.help"))
                        .accessibilityIdentifier("moodboard.fromScript")
                }
                .buttonStyle(.borderless).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            // After the inset, so the whole pane (list and its bottom button) has the width limit.
            .frame(minWidth: 180, idealWidth: 220, maxWidth: 280)
            detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await load() }
        .appSheet(isPresented: $showFromScript) {
            MoodBoardFromScriptSheet(session: session) { result in
                boards.insert(result.moodBoard, at: 0)
                scriptPrompts[result.moodBoard.id] = result
                selected = result.moodBoard.id
            }
        }
        .onChange(of: selected) { description = current?.description ?? "" }
        .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.moodboard")) }) { board in
            Task { await remove(board) }
        }
        .confirmDelete($removeImageId, title: { _ in L("lookDev.moodboard.removeImage.title") },
                       message: L("lookDev.moodboard.removeImage.message")) { id in
            if let board = current { Task { await setImages(board.imageAssetIds.filter { $0 != id }) } }
        }
        .paidConfirmation(paid)
    }

    private var current: MoodBoard? { boards.first { $0.id == selected } }

    @ViewBuilder private var detail: some View {
        if let board = current {
            Form {
                Section(L("lookDev.moodboard.images")) {
                    HStack(spacing: 10) {
                        ForEach(board.imageAssetIds, id: \.self) { id in
                            PanelThumbnail(availability: session.missingMedia.availability(of: assets[id]) ?? session.missingMedia.availability(assetId: id, url: nil),
                                           shown: assets[id].map { $0.thumbnailUrl ?? $0.url },
                                           resolveURL: { app.api.resolveMediaURL($0) }) { Color.secondary.opacity(0.15) }
                            .frame(width: 110, height: 80).clipShape(.rect(cornerRadius: 6))
                            .contextMenu {
                                // action: sheets.taBortBildFranMoodboard
                                Button(L("lookDev.moodboard.removeImage"), role: .destructive) { removeImageId = id }
                            }
                        }
                        if board.imageAssetIds.count < 4 {
                            // action: sheets.laggTillMarkeradeBilder
                            Button(L("lookDev.moodboard.addSelected"), systemImage: "plus.rectangle.on.rectangle") { Task { await addSelection() } }
                                .disabled(!session.canEdit || session.canvas.selectedImages.isEmpty)
                        }
                    }
                }
                Section(L("lookDev.moodboard.description")) {
                    TextEditor(text: $description).frame(minHeight: 110).font(.body)
                        .editorBorder()
                        .accessibilityLabel(L("lookDev.moodboard.description"))
                    HStack {
                        // action: sheets.sparaBeskrivning
                        Button(L("common.save")) { Task { await saveDescription() } }
                            .disabled(description == (board.description ?? ""))
                        Spacer()
                        // action: sheets.analyseraMoodboard
                        Button(L("lookDev.moodboard.analyze"), systemImage: "eye") {
                            paid.ask(.imageAnalysis(title: L("lookDev.moodboard.analyze.title"),
                                                    detail: L("lookDev.moodboard.analyze.detail"),
                                                    images: board.imageAssetIds.count, pictures: .moodBoard,
                                                    workspaceId: session.project.workspaceId)) {
                                Task { await analyze() }
                            }
                        }
                            .disabled(board.imageAssetIds.isEmpty || busy)
                        // action: sheets.gorStilreferensGratis
                        Button(L("lookDev.moodboard.makeStyle"), systemImage: "paintbrush.pointed") { Task { await makeStyle() } }
                            .disabled((board.description ?? "").isEmpty || busy)
                    }
                    TextPriceLine(.vision(images: max(1, board.imageAssetIds.count), outputCharacters: 0), workspaceId: session.project.workspaceId)
                }
                if let result = scriptPrompts[board.id] {
                    Section {
                        if !result.colorPalette.isEmpty {
                            LabeledContent(L("lookDev.moodboard.script.colors"), value: result.colorPalette)
                        }
                        ForEach(Array(result.prompts.enumerated()), id: \.offset) { _, prompt in
                            HStack(alignment: .top) {
                                Text(prompt).font(.callout).textSelection(.enabled)
                                Spacer()
                                // action: sheets.tillPromptfaltet
                                Button(L("lookDev.moodboard.script.usePrompt")) { session.prompt.offer(prompt, mode: .image, from: .lookDev) }
                                    .controlSize(.small)
                                    .help(L("lookDev.moodboard.script.usePrompt.help"))
                                    .accessibilityIdentifier("moodboard.usePrompt")
                            }
                        }
                    } header: {
                        Text(L("lookDev.moodboard.script.header"))
                    } footer: {
                        Text(L("lookDev.moodboard.script.footer"))
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                Section {
                    // action: sheets.raderaMoodboard
                    Button(L("lookDev.moodboard.delete"), role: .destructive) { deleteTarget = board }
                }
            }
            .formStyle(.grouped)
            .disabled(!session.canEdit)
            .task(id: board.id) { await loadAssets(board) }
        } else {
            ContentUnavailableView(L("lookDev.moodboard.none.title"), systemImage: "photo.stack",
                                   description: Text(L("lookDev.moodboard.none.text")))
        }
    }

    private func status(_ b: MoodBoard) -> String {
        let n = b.imageAssetIds.count
        let state = switch b.analysisStatus {
        case "analyzed": L("lookDev.moodboard.state.analyzed"); case "analyzing": L("lookDev.moodboard.state.analyzing")
        case "failed": L("lookDev.moodboard.state.failed"); default: L("lookDev.moodboard.state.notAnalyzed")
        }
        return L("lookDev.moodboard.status", count: n, state)
    }

    private func load() async {
        boards = (try? await session.api.moodBoards(projectId: session.project.id)) ?? []
        if selected == nil { selected = boards.first?.id }
        description = current?.description ?? ""
    }

    private func selectionAssetIds() async -> [String] {
        var ids: [String] = []
        for node in session.canvas.selectedImages.prefix(4) {
            if let id = node.data["assetId"]?.stringValue { ids.append(id) }
            else if let url = node.url, let asset = try? await session.api.lookupAsset(url: url) { ids.append(asset.id) }
        }
        return ids
    }

    private func create() async {
        let ids = await selectionAssetIds()
        do {
            let board = try await session.api.createMoodBoard(projectId: session.project.id, name: L("lookDev.moodboard.defaultName", (boards.count + 1).formatted(.number.locale(Localization.locale))), imageAssetIds: ids)
            boards.insert(board, at: 0)
            selected = board.id
        } catch { message = UserFacingError.message(for: error) }
    }

    private func addSelection() async {
        guard let board = current else { return }
        let ids = await selectionAssetIds()
        await setImages(Array((board.imageAssetIds + ids.filter { !board.imageAssetIds.contains($0) }).prefix(4)))
    }

    private func setImages(_ ids: [String]) async {
        guard let board = current else { return }
        await replace { try await session.api.updateMoodBoard(board.id, imageAssetIds: ids) }
    }

    private func saveDescription() async {
        guard let board = current else { return }
        await replace { try await session.api.updateMoodBoard(board.id, editedDescription: description) }
    }

    private func analyze() async {
        guard let board = current else { return }
        busy = true; defer { busy = false }
        message = L("lookDev.moodboard.analyzing")
        // The note goes when the analysis is done; an error put in its place by `replace` stays.
        if await replace({ try await session.api.analyzeMoodBoard(board.id) }) { message = nil }
        description = current?.description ?? ""
    }

    private func makeStyle() async {
        guard let board = current else { return }
        if description != (board.description ?? "") { await saveDescription() }
        do {
            let style = try await session.api.createStyleReference(fromMoodBoard: board.id)
            message = L("lookDev.style.created", style.name)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func remove(_ board: MoodBoard) async {
        do {
            try await session.api.deleteMoodBoard(board.id)
            boards.removeAll { $0.id == board.id }
            selected = boards.first?.id
        } catch { message = UserFacingError.message(for: error) }
    }

    /// True when the board was updated; on an error the message says why.
    @discardableResult
    private func replace(_ op: () async throws -> MoodBoard) async -> Bool {
        do {
            let updated = try await op()
            if let i = boards.firstIndex(where: { $0.id == updated.id }) { boards[i] = updated }
            return true
        } catch { message = UserFacingError.message(for: error); return false }
    }

    private func loadAssets(_ board: MoodBoard) async {
        for id in board.imageAssetIds where assets[id] == nil {
            if let asset = try? await session.api.asset(id) { assets[id] = asset }
        }
    }
}

// MARK: - Style references

private struct StyleReferencesPane: View {
    let session: ProjectSession
    @State private var styles: [StyleReference] = []
    @State private var drafts: [String: String] = [:]
    @State private var message: String?
    @State private var deleteTarget: StyleReference?

    var body: some View {
        List {
            ForEach(styles) { style in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(style.name).font(.headline)
                        Spacer()
                        // action: sheets.stilreferensAktivAv
                        Toggle(L("lookDev.style.active"), isOn: Binding(get: { style.isActive }, set: { on in Task { await setActive(style, on) } }))
                            .toggleStyle(.switch).controlSize(.small)
                            .help(L("lookDev.style.active.help"))
                        // action: sheets.raderaStilreferens
                        Button(L("lookDev.style.delete"), systemImage: "trash", role: .destructive) { deleteTarget = style }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    }
                    FormTextArea(L("lookDev.style.fragment"), text: Binding(get: { drafts[style.id] ?? style.promptFragment },
                                                                 set: { drafts[style.id] = $0 }),
                                 prompt: L("lookDev.style.fragment.prompt"), lines: 2...6)
                        .onSubmit { Task { await saveFragment(style) } }
                    if let draft = drafts[style.id], draft != style.promptFragment {
                        // action: sheets.sparaPromptfragment
                        Button(L("common.save")) { Task { await saveFragment(style) } }.controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .overlay {
            if styles.isEmpty {
                ContentUnavailableView(L("lookDev.style.empty.title"), systemImage: "paintbrush.pointed",
                                       description: Text(L("lookDev.style.empty.text")))
            }
        }
        .disabled(!session.canEdit)
        .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.styleReference")) }) { style in
            Task { await remove(style) }
        }
        .task { styles = (try? await session.api.styleReferences(projectId: session.project.id)) ?? [] }
    }

    private func setActive(_ style: StyleReference, _ on: Bool) async {
        do {
            _ = try await session.api.updateStyleReference(style.id, isActive: on)
            styles = try await session.api.styleReferences(projectId: session.project.id)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func saveFragment(_ style: StyleReference) async {
        guard let text = drafts[style.id] else { return }
        do {
            let updated = try await session.api.updateStyleReference(style.id, promptFragment: text)
            if let i = styles.firstIndex(where: { $0.id == style.id }) { styles[i] = updated }
            drafts[style.id] = nil
        } catch { message = UserFacingError.message(for: error) }
    }

    private func remove(_ style: StyleReference) async {
        do {
            try await session.api.deleteStyleReference(style.id)
            styles.removeAll { $0.id == style.id }
        } catch { message = UserFacingError.message(for: error) }
    }
}

// MARK: - Palettes

private struct PalettesPane: View {
    let session: ProjectSession
    @State private var saved: [Palette] = []
    @State private var extracted: [PaletteColor] = []
    @State private var mood = ""
    @State private var suggestions: [PaletteSuggestion] = []
    @State private var message: String?
    @State private var deleteTarget: Palette?
    @State private var customName = L("lookDev.palette.custom.defaultName")
    @State private var customColors: [Color] = [.red, .orange, .yellow] // status:ok content: the user's own palette to start from
    @State private var imageURL = ""

    var body: some View {
        Form {
            Section {
                FormTextField(L("common.name"), text: $customName, width: 240)
                HStack(spacing: 8) {
                    ForEach(customColors.indices, id: \.self) { i in
                        // action: sheets.sparaEgenPalett
                        ColorPicker(L("lookDev.palette.custom.color", (i + 1).formatted(.number.locale(Localization.locale))), selection: $customColors[i], supportsOpacity: false)
                            .labelsHidden()
                            .contextMenu {
                                // action: sheets.sparaEgenPalett
                                Button(L("lookDev.palette.custom.removeColor"), role: .destructive) { customColors.remove(at: i) }
                                    .disabled(customColors.count <= 1)
                            }
                            .accessibilityIdentifier("palette.custom.color.\(i)")
                    }
                    // action: sheets.sparaEgenPalett
                    Button(L("lookDev.palette.custom.addColor"), systemImage: "plus.circle") { customColors.append(customColors.last ?? .gray) }
                        .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                        .disabled(customColors.count >= 10)
                        .accessibilityIdentifier("palette.custom.add")
                    if customColors.count > 1 {
                        // action: sheets.sparaEgenPalett
                        Button(L("lookDev.palette.custom.removeLast"), systemImage: "minus.circle") { customColors.removeLast() }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless)
                    }
                    Spacer()
                    // action: sheets.sparaEgenPalett
                    Button(L("common.save")) {
                        let name = customName.trimmingCharacters(in: .whitespaces)
                        Task { await save(name: name.isEmpty ? L("lookDev.palette.custom.defaultName") : name,
                                          colors: customColors.map { NSColor($0).hexString }, type: "custom") }
                    }
                    .disabled(!session.canEdit || customColors.isEmpty)
                    .accessibilityIdentifier("palette.custom.save")
                }
            } header: {
                Text(L("lookDev.palette.custom.title"))
            } footer: {
                Text(L("lookDev.palette.custom.footer"))
            }
            Section(L("lookDev.palette.fromImage")) {
                LabeledContent(L("lookDev.palette.imageAddress")) {
                    HStack {
                        TextField(L("lookDev.palette.imageAddress"), text: $imageURL, prompt: Text(L("lookDev.palette.imageAddress.prompt")))
                            .followsAccessibilityValue($imageURL)
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                            .onSubmit { Task { await extract(from: imageURL) } }
                            .accessibilityIdentifier("palette.url")
                        // action: sheets.extraheraPalettUrBild
                        Button(L("lookDev.palette.extract")) { Task { await extract(from: imageURL) } }
                            .disabled(imageURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                HStack {
                    // action: sheets.extraheraPalettUrBild
                    Button(L("lookDev.palette.extractSelected"), systemImage: "eyedropper") { Task { await extract() } }
                        .disabled(session.canvas.selectedImages.first?.url == nil)
                    Spacer()
                    if !extracted.isEmpty {
                        // action: sheets.sparaExtraheradPalett
                        Button(L("common.save")) { Task { await save(name: L("lookDev.palette.extracted.defaultName"), colors: extracted.map(\.hex), type: "extracted") } }
                            .disabled(!session.canEdit)
                    }
                }
                if !extracted.isEmpty { PaletteSwatches(colors: extracted.map(\.hex), labels: extracted.map { $0.percentage.map { "\($0) %" } ?? "" }) }
            }
            Section(L("lookDev.palette.byMood")) {
                LabeledContent(L("lookDev.palette.mood")) {
                    HStack {
                        TextField(L("lookDev.palette.mood"), text: $mood, prompt: Text(L("lookDev.palette.mood.prompt")))
                            .followsAccessibilityValue($mood)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                            .onSubmit { Task { await suggest() } }
                        // action: sheets.foreslaPaletterEfterStamning
                        Button(L("lookDev.palette.suggest")) { Task { await suggest() } }
                            .disabled(mood.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                ForEach(suggestions) { s in
                    HStack {
                        Text(s.name).frame(width: 120, alignment: .leading)
                        PaletteSwatches(colors: s.colors)
                        Spacer()
                        // action: sheets.sparaForeslagenPalett
                        Button(L("common.save")) { Task { await save(name: s.name, colors: s.colors, type: "mood") } }
                            .controlSize(.small).disabled(!session.canEdit)
                    }
                }
            }
            Section(L("lookDev.palette.saved")) {
                if saved.isEmpty { Text(L("lookDev.palette.saved.none")).foregroundStyle(.secondary) }
                ForEach(saved) { p in
                    HStack {
                        Text(p.name).frame(width: 120, alignment: .leading)
                        PaletteSwatches(colors: p.colors)
                        Spacer()
                        // action: sheets.raderaPalett
                        Button(L("lookDev.palette.delete"), systemImage: "trash", role: .destructive) { deleteTarget = p }
                            .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).disabled(!session.canEdit)
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .confirmDelete($deleteTarget, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.palette")) }) { p in
            Task { await remove(p) }
        }
        .task { saved = (try? await session.api.palettes(projectId: session.project.id)) ?? [] }
    }

    private func extract() async {
        guard let url = session.canvas.selectedImages.first?.url else { return }
        await extract(from: url)
    }

    /// Dominant colours computed on the server (no AI involved, free).
    private func extract(from url: String) async {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return }
        do { extracted = try await session.api.extractPalette(imageURL: u, colors: 6); message = nil } catch {
            message = UserFacingError.message(for: error)
        }
    }

    private func suggest() async {
        let m = mood.trimmingCharacters(in: .whitespaces)
        guard !m.isEmpty else { return }
        do { suggestions = try await session.api.suggestPalettes(mood: m) } catch { message = UserFacingError.message(for: error) }
    }

    private func save(name: String, colors: [String], type: String) async {
        do {
            let p = try await session.api.savePalette(projectId: session.project.id, name: name, colors: colors, type: type,
                                                      sceneId: session.store.selectedSceneId)
            saved.insert(p, at: 0)
        } catch { message = UserFacingError.message(for: error) }
    }

    private func remove(_ p: Palette) async {
        do {
            try await session.api.deletePalette(projectId: session.project.id, id: p.id)
            saved.removeAll { $0.id == p.id }
        } catch { message = UserFacingError.message(for: error) }
    }
}

/// A row of color chips; click copies the hex code.
struct PaletteSwatches: View {
    let colors: [String]
    var labels: [String] = []

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(colors.enumerated()), id: \.offset) { i, hex in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(nsColor: NSColor(hex: hex) ?? .gray))
                        .frame(width: 34, height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
                        // action: sheets.kopieraHex
                        .onTapGesture {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(hex, forType: .string)
                        }
                        .help(L("lookDev.swatch.help", hex))
                        .accessibilityLabel(L("lookDev.swatch.label", hex))
                        .accessibilityHint(L("lookDev.swatch.hint"))
                        .accessibilityAddTraits(.isButton)
                    if i < labels.count, !labels[i].isEmpty { Text(labels[i]).font(.caption2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

/// "Moodboard från manus": a text model reads a script and proposes a tonality and four
/// image prompts. Paid, so it is confirmed before it runs.
private struct MoodBoardFromScriptSheet: View {
    let session: ProjectSession
    let created: (ScriptMoodBoard) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scripts: [ScriptDocument] = []
    @State private var scriptId: String?
    @State private var name = L("lookDev.fromScript.defaultName")
    @State private var paid = PaidActionPresenter()
    @State private var working = false
    @State private var error: String?

    private var script: ScriptDocument? { scripts.first { $0.id == scriptId } }
    private var text: String { script.map { ScreenplayText.plainText(from: $0.blocks) } ?? "" }

    var body: some View {
        Form {
            // action: sheets.moodboardFranManus
            Picker(L("lookDev.fromScript.script"), selection: $scriptId) {
                if scripts.isEmpty { Text(L("lookDev.fromScript.noScripts")).tag(String?.none) }
                ForEach(scripts) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityIdentifier("moodboard.fromScript.script")
            FormTextField(L("lookDev.fromScript.name"), text: $name, width: nil)
            if script != nil {
                LabeledContent(L("lookDev.fromScript.length"), value: L("lookDev.fromScript.length.value", min(text.count, 30_000).formatted(.number.locale(Localization.locale)),
                                                                    text.count.formatted(.number.locale(Localization.locale))))
            }
            TextPriceLine(.llm(.script, inputCharacters: 0, outputCharacters: 0), workspaceId: session.project.workspaceId)
            PaidNote(text: L("lookDev.fromScript.paidNote"))
            if let error { StatusLabel(.error, error) }
        }
        .formStyle(.grouped)
        .task {
            do {
                scripts = try await session.api.scriptDocuments(projectId: session.project.id)
                scriptId = scriptId ?? scripts.first?.id
            } catch { self.error = UserFacingError.message(for: error) }
        }
        .toolSheetForm(L("lookDev.fromScript.title"), size: .small) {
            // action: sheets.moodboardFranManus
            ToolSheetFormActions(confirmTitle: L("lookDev.fromScript.analyze"), isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                 isWorking: working, returnConfirms: false) {
                paid.ask(.analysis(title: L("lookDev.fromScript.analyze.title"),
                                   detail: L("lookDev.fromScript.analyze.detail", script?.name ?? L("lookDev.fromScript.fallbackName"),
                                              min(text.count, 30_000).formatted(.number.locale(Localization.locale))),
                                   characters: min(text.count, 30_000), answerCharacters: 2_000,
                                   workspaceId: session.project.workspaceId)) { Task { await run() } }
            }
        }
        .paidConfirmation(paid)
    }

    private func run() async {
        working = true; defer { working = false }
        let n = name.trimmingCharacters(in: .whitespaces)
        do {
            let result = try await session.api.moodBoardFromScript(projectId: session.project.id, content: text,
                                                                   name: n.isEmpty ? nil : n)
            created(result)
            dismiss()
        } catch { self.error = UserFacingError.message(for: error) }
    }
}
