import SwiftUI
import UniformTypeIdentifiers
import SparkKit

/// Script breakdown: AI extraction of characters, locations, props and scenes from the
/// stored script, review with checkboxes, and apply into the project library/structure.
/// Also imports a script file (Fountain, TXT, Final Draft).
struct ScriptBreakdownPane: View {
    enum Category: Hashable { case characters, locations, props, scenes }

    let session: ProjectSession
    let scriptId: String
    /// The live editor session; imports are pushed through it so they reach the editor.
    let screenplay: ScreenplaySession?
    @State private var breakdowns: [ScriptBreakdown] = []
    @State private var selectedId: ScriptBreakdown.ID?
    @State private var category: Category = .characters
    @State private var excluded: [Category: Set<String>] = [:]
    @State private var storyId: String?
    @State private var busy = false
    @State private var generating = false
    @State private var error: String?
    @State private var resultText: String?
    @State private var paid = PaidActionPresenter()
    @State private var confirmApply = false
    @State private var importing = false
    @State private var proposal: ScriptChangeProposal?
    /// Edit copy of the selected breakdown (nil when not editing).
    @State private var draft: ScriptBreakdown.Content?
    /// Bumped on revert/save/remove so edit rows reload their text fields.
    @State private var draftVersion = 0
    @State private var saving = false
    @State private var pendingForget: ScriptBreakdown?
    private let history = BreakdownHistory()

    private var current: ScriptBreakdown? { breakdowns.first { $0.id == selectedId } }

    var body: some View {
        VStack(spacing: 0) {
            actions
            Divider()
            detail
        }
        .task { await load() }
        .onChange(of: selectedId) { excluded = [:]; resultText = nil; draft = nil }
        .holdsQuit("scriptBreakdown", L("breakdown.unsaved"), when: isDirty)
        .paidConfirmation(paid)
        .confirmationDialog(L("breakdown.reapply.title"), isPresented: $confirmApply, titleVisibility: .visible) {
            // action: script.tillampaUppdelning
            Button(L("breakdown.reapply.confirm")) { Task { await apply() } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(L("breakdown.reapply.message"))
        }
        .confirmDelete($pendingForget,
                       title: { L("breakdown.forget.title", $0.createdAt.formatted(date: .abbreviated, time: .shortened)) },
                       message: L("breakdown.forget.message")) { b in
            history.forget(b.id, scriptId: scriptId)
            breakdowns.removeAll { $0.id == b.id }
            if selectedId == b.id { selectedId = breakdowns.first?.id }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.importTypes) { result in
            if case .success(let url) = result { Task { await importFile(url) } }
        }
        .appSheet(item: $proposal) { p in
            if let screenplay { ApplyScriptChangeSheet(api: session.api, scriptId: scriptId, session: screenplay, proposal: p) }
        }
    }

    static let importTypes: [UTType] = ["fountain", "txt", "fdx"].compactMap { UTType(filenameExtension: $0) } + [.plainText]

    // MARK: Actions and the list of breakdowns

    /// One column, made for the inspector: what you can do, which breakdown is shown, then its content.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // action: script.nyUppdelningBetaldSparas
                Button(L("breakdown.new"), systemImage: "sparkles") {
                    paid.ask(PaidAction(.analysis, title: L("breakdown.new.paid.title"),
                                        detail: L("breakdown.new.paid.detail"),
                                        price: .fixed(.unknown))) { Task { await generate() } }
                }
                    .disabled(!session.canEdit || generating)
                    .accessibilityIdentifier("breakdown.new")
                if generating { ProgressView().controlSize(.small) }
                Spacer(minLength: 4)
                Menu {
                    // action: script.importeraFountainTxtFdx
                    Button(L("breakdown.import"), systemImage: "square.and.arrow.down") {
                        #if DEBUG
                        // `-debugOpenName <name>` (Debug only): the file in debug-save instead of the panel.
                        if let choice = DebugFilePanel.choice(open: true) {
                            if let url = choice { Task { await importFile(url) } }
                            return
                        }
                        #endif
                        importing = true
                    }
                        .disabled(!session.canEdit || screenplay == nil)
                    if let b = current {
                        Divider()
                        // action: script.glomUppdelning
                        Button(L("breakdown.forget"), systemImage: "trash", role: .destructive) { pendingForget = b }
                    }
                } label: { Label(L("shotInspector.more"), systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("breakdown.more.help"))
                .accessibilityLabel(L("shotInspector.more"))
            }
            if generating {
                Text(L("breakdown.generating")).font(.caption).foregroundStyle(.secondary)
            } else {
                PaidNote(text: L("breakdown.paidNote"))
                TextPriceLine(.fixed(.unknown), workspaceId: nil)
            }
            if breakdowns.count > 1 {
                // action: chrome.visaEllerDolj
                Picker(L("breakdown.picker"), selection: $selectedId) {
                    ForEach(breakdowns) { Text(Self.title(of: $0)).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .help(L("breakdown.picker.help"))
            } else if let b = current {
                Text(Self.title(of: b)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func title(of b: ScriptBreakdown) -> String {
        let date = b.createdAt.formatted(date: .abbreviated, time: .shortened)
        return b.isApplied ? L("breakdown.title.applied", date) : L("breakdown.title.draft", date)
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let b = current {
            VStack(spacing: 0) {
                editBar(b)
                List {
                    if let draft {
                        editRows(draft)
                    } else {
                        switch category {
                        case .characters: elements(b.breakdown.characters, category: .characters)
                        case .locations: elements(b.breakdown.locations, category: .locations)
                        case .props: elements(b.breakdown.props, category: .props)
                        case .scenes: scenes(b.breakdown.scenes)
                        }
                    }
                }
                Divider()
                applyBar(b)
            }
        } else {
            VStack {
                if breakdowns.isEmpty, !busy {
                    ContentUnavailableView(L("breakdown.empty.title"), systemImage: "list.bullet.rectangle",
                                           description: Text(L("breakdown.empty.text")))
                } else {
                    Spacer()
                }
                ToolError(message: error).padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func isIncluded(_ key: String, _ category: Category) -> Binding<Bool> {
        Binding(get: { !(excluded[category]?.contains(key) ?? false) },
                set: { on in
                    var set = excluded[category] ?? []
                    if on { set.remove(key) } else { set.insert(key) }
                    excluded[category] = set
                })
    }

    @ViewBuilder private func elements(_ items: [ScriptBreakdown.Element], category: Category) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, e in
            // action: script.tillampaUppdelning
            Toggle(isOn: isIncluded(e.name, category)) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(e.name).font(.headline)
                        if let t = e.timeOfDay, !t.isEmpty { Text(t).font(.caption).foregroundStyle(.secondary) }
                    }
                    if !e.description.isEmpty { Text(e.description).foregroundStyle(.secondary) }
                    if !e.sceneAppearances.isEmpty {
                        let numbers = e.sceneAppearances.map { String($0 + 1) }.joined(separator: ", ")
                        Text(e.sceneAppearances.count == 1 ? L("breakdown.element.scene", numbers) : L("breakdown.element.scenes", numbers))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if items.isEmpty { Text(L("breakdown.nothingFound")).foregroundStyle(.secondary) }
    }

    @ViewBuilder private func scenes(_ scenes: [ScriptBreakdown.Scene]) -> some View {
        ForEach(Array(scenes.enumerated()), id: \.offset) { i, s in
            // action: script.tillampaUppdelning
            Toggle(isOn: isIncluded(String(i), .scenes)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i + 1). \(s.heading)").font(.headline)
                    if !s.description.isEmpty { Text(s.description).foregroundStyle(.secondary) }
                    // Separate facts side by side; each is a whole text.
                    Text([s.locationName.isEmpty ? nil : L("breakdown.scene.location", s.locationName),
                          s.charactersPresent.isEmpty ? nil : L("breakdown.scene.with", Localization.list(s.charactersPresent)),
                          s.dialogue.isEmpty ? L("breakdown.scene.master") : L("breakdown.scene.lines", count: s.dialogue.count)]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if scenes.isEmpty { Text(L("breakdown.noScenes")).foregroundStyle(.secondary) }
    }

    private func applyBar(_ b: ScriptBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // action: script.tillampaUppdelning
            Picker(L("breakdown.apply.storyPicker"), selection: $storyId) {
                Text(L("breakdown.apply.libraryOnly")).tag(String?.none)
                ForEach(session.store.stories) { Text($0.name).tag(Optional($0.id)) }
            }
            HStack {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                // action: script.tillampaUppdelning
                Button(L("breakdown.apply"), systemImage: "checkmark.circle") {
                    if b.isApplied { confirmApply = true } else { Task { await apply() } }
                }
                .sparkProminentButton()
                .disabled(busy || !session.canEdit || draft != nil)
            }
            if draft != nil {
                StatusLabel(.warning, L("breakdown.apply.finishEditing")).font(.caption)
            }
            Text(storyId == nil
                 ? L("breakdown.apply.libraryNote")
                 : L("breakdown.apply.storyNote"))
                .font(.caption).foregroundStyle(.secondary)
            if let resultText { StatusLabel(.success, resultText).font(.callout) }
            ToolError(message: error)
        }
        .padding(10)
    }

    // MARK: Editing (free: PATCH /breakdowns/:id replaces the whole JSON)

    private var isDirty: Bool { draft != nil && draft != current?.breakdown }

    /// Category and editing. Two short rows rather than one long: the inspector is narrow.
    @ViewBuilder private func editBar(_ b: ScriptBreakdown) -> some View {
        let content = draft ?? b.breakdown
        VStack(spacing: 6) {
            HStack {
                // action: chrome.valjFlik
                Picker(L("breakdown.category"), selection: $category) {
                    Text(L("breakdown.category.characters", Localization.number(Double(content.characters.count)))).tag(Category.characters)
                    Text(L("breakdown.category.locations", Localization.number(Double(content.locations.count)))).tag(Category.locations)
                    Text(L("breakdown.category.props", Localization.number(Double(content.props.count)))).tag(Category.props)
                    Text(L("breakdown.category.scenes", Localization.number(Double(content.scenes.count)))).tag(Category.scenes)
                }
                .labelsHidden().fixedSize()
                Spacer(minLength: 4)
                if draft == nil {
                    // action: script.redigeraUppdelning
                    Button(L("breakdown.edit"), systemImage: "pencil") { draft = b.breakdown; draftVersion += 1 }
                        .disabled(!session.canEdit || busy)
                        .help(L("breakdown.edit.help"))
                } else {
                    // action: script.redigeraUppdelning
                    Button(L("common.add"), systemImage: "plus") { addRow() }
                }
            }
            if draft != nil {
                HStack {
                    if saving { ProgressView().controlSize(.small) }
                    Spacer(minLength: 4)
                    // action: script.redigeraUppdelning
                    Button(L("breakdown.revert")) { draft = b.breakdown; draftVersion += 1 }
                        .disabled(!isDirty || saving)
                    // action: chrome.stangUtanAndring
                    Button(L("common.done")) { draft = nil }
                        .disabled(isDirty || saving)
                        .help(isDirty ? L("breakdown.done.dirty") : L("breakdown.done.help"))
                    // action: script.redigeraUppdelning
                    Button(L("common.save")) { Task { await saveDraft() } }
                        .sparkProminentButton()
                        .disabled(!isDirty || saving)
                }
            }
        }
        .padding(10)
    }

    private static let elementPaths: [Category: WritableKeyPath<ScriptBreakdown.Content, [ScriptBreakdown.Element]>] = [
        .characters: \.characters, .locations: \.locations, .props: \.props,
    ]

    @ViewBuilder private func editRows(_ content: ScriptBreakdown.Content) -> some View {
        if let path = Self.elementPaths[category] {
            let items = content[keyPath: path]
            ForEach(items.indices, id: \.self) { i in
                BreakdownElementEditRow(element: binding(path, i, fallback: ScriptBreakdown.Element(name: "")),
                                        showsTimeOfDay: category == .locations) { remove(path, i) }
                    .id("\(draftVersion)-\(category)-\(i)")
            }
            if items.isEmpty { Text(L("breakdown.edit.noRows")).foregroundStyle(.secondary) }
        } else {
            ForEach(content.scenes.indices, id: \.self) { i in
                BreakdownSceneEditRow(number: i + 1, scene: binding(\.scenes, i, fallback: ScriptBreakdown.Scene(heading: ""))) {
                    remove(\.scenes, i)
                }
                .id("\(draftVersion)-\(i)")
            }
            if content.scenes.isEmpty { Text(L("breakdown.edit.noScenes")).foregroundStyle(.secondary) }
        }
    }

    private func binding<T>(_ path: WritableKeyPath<ScriptBreakdown.Content, [T]>, _ i: Int, fallback: T) -> Binding<T> {
        Binding(get: { draft.flatMap { $0[keyPath: path].indices.contains(i) ? $0[keyPath: path][i] : nil } ?? fallback },
                set: { value in if draft?[keyPath: path].indices.contains(i) == true { draft?[keyPath: path][i] = value } })
    }

    private func remove<T>(_ path: WritableKeyPath<ScriptBreakdown.Content, [T]>, _ i: Int) {
        guard draft?[keyPath: path].indices.contains(i) == true else { return }
        draft?[keyPath: path].remove(at: i)
        draftVersion += 1
    }

    private func addRow() {
        if let path = Self.elementPaths[category] {
            draft?[keyPath: path].append(ScriptBreakdown.Element(name: ""))
        } else {
            draft?.scenes.append(ScriptBreakdown.Scene(heading: ""))
        }
    }

    private func saveDraft() async {
        guard let b = current, let draft else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let saved = try await session.api.updateBreakdown(b.id, content: draft.cleaned)
            if let i = breakdowns.firstIndex(where: { $0.id == b.id }) { breakdowns[i] = saved }
            // Names may have changed, so selections keyed by name start over.
            excluded = [:]
            self.draft = nil
            draftVersion += 1
        } catch { self.error = UserFacingError.message(for: error) }
    }

    // MARK: Actions

    private func load() async {
        var loaded: [ScriptBreakdown] = []
        for id in history.ids(scriptId: scriptId) {
            do { loaded.append(try await session.api.breakdown(id)) } catch APIError.server(404, _, _) {
                history.forget(id, scriptId: scriptId)
            } catch { self.error = UserFacingError.message(for: error) }
        }
        breakdowns = loaded
        if selectedId == nil { selectedId = loaded.first?.id }
    }

    private func generate() async {
        generating = true
        error = nil
        defer { generating = false }
        // The breakdown reads the stored script; make sure the latest edits are stored.
        await screenplay?.flushAndSettle()
        do {
            let b = try await session.api.generateBreakdown(scriptId: scriptId)
            history.remember(b.id, scriptId: scriptId)
            breakdowns.insert(b, at: 0)
            selectedId = b.id
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func apply() async {
        guard let b = current else { return }
        busy = true
        error = nil
        resultText = nil
        defer { busy = false }
        func names(_ items: [ScriptBreakdown.Element], _ c: Category) -> [String] {
            items.map(\.name).filter { !(excluded[c]?.contains($0) ?? false) }
        }
        let selection = BreakdownApplySelection(
            selectedCharacters: names(b.breakdown.characters, .characters),
            selectedLocations: names(b.breakdown.locations, .locations),
            selectedProps: names(b.breakdown.props, .props),
            selectedSceneIndices: b.breakdown.scenes.indices.filter { !(excluded[.scenes]?.contains(String($0)) ?? false) },
            storyId: storyId)
        do {
            let r = try await session.api.applyBreakdown(b.id, selection: selection)
            let c = r.created
            resultText = L("breakdown.created", Localization.list([
                L("breakdown.created.characters", count: c.characters), L("breakdown.created.locations", count: c.locations),
                L("breakdown.created.props", count: c.props), L("count.scenes.app", count: c.scenes), L("count.shots.app", count: c.shots)]))
            if let fresh = try? await session.api.breakdown(b.id), let i = breakdowns.firstIndex(where: { $0.id == b.id }) { breakdowns[i] = fresh }
            await session.library.load()
            await session.store.load()
        } catch { self.error = UserFacingError.message(for: error) }
    }

    private func importFile(_ url: URL) async {
        busy = true
        error = nil
        defer { busy = false }
        guard screenplay != nil else { return }
        do {
            // Only READ the file through the server: nothing is written before the yes, which goes
            // through the editor session (a version first, then the live document every editor
            // shows). Cancel then has nothing to undo. (The import used to write the stored text
            // R2.1.)
            let preview = try await withSecurityScopedAccess(url) { try await session.api.previewScriptImport(scriptId, file: url) }
            proposal = ScriptChangeProposal(title: L("breakdown.import.title", url.lastPathComponent), blocks: preview.blocks, defaultPlacement: .wholeScript)
        } catch { self.error = UserFacingError.message(for: error) }
    }
}

/// One editable character/location/prop row.
private struct BreakdownElementEditRow: View {
    @Binding var element: ScriptBreakdown.Element
    let showsTimeOfDay: Bool
    let onDelete: () -> Void
    /// Kept as typed; parsed into `sceneAppearances` on every change.
    @State private var scenes: String

    init(element: Binding<ScriptBreakdown.Element>, showsTimeOfDay: Bool, onDelete: @escaping () -> Void) {
        _element = element
        self.showsTimeOfDay = showsTimeOfDay
        self.onDelete = onDelete
        _scenes = State(initialValue: element.wrappedValue.scenesText)
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    TextField(L("common.name"), text: $element.name, prompt: Text(L("common.name"))).followsAccessibilityValue($element.name).font(.headline)
                    if showsTimeOfDay {
                        TextField(L("breakdown.field.time"), text: Binding(get: { element.timeOfDay ?? "" }, set: { element.timeOfDay = $0 }),
                                  prompt: Text(L("breakdown.field.time.prompt"))).followsAccessibilityValue(Binding(get: { element.timeOfDay ?? "" }, set: { element.timeOfDay = $0 })).frame(width: 110)
                    }
                }
                TextField(L("breakdown.field.description"), text: $element.description, prompt: Text(L("breakdown.field.description")), axis: .vertical).followsAccessibilityValue($element.description).lineLimit(1...4)
                TextField(L("breakdown.field.scenes"), text: $scenes, prompt: Text(L("breakdown.field.scenes.prompt")))
                    .followsAccessibilityValue($scenes)
                    .onChange(of: scenes) { element.sceneAppearances = ScriptBreakdown.Element.parseScenes(scenes) }
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            // action: script.redigeraUppdelning
            Button(L("common.delete"), systemImage: "trash", role: .destructive, action: onDelete)
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("breakdown.deleteRow")).accessibilityLabel(L("breakdown.deleteRow"))
        }
        .padding(.vertical, 2)
    }
}

/// One editable scene row (its dialogue is kept as extracted).
private struct BreakdownSceneEditRow: View {
    let number: Int
    @Binding var scene: ScriptBreakdown.Scene
    let onDelete: () -> Void
    @State private var people: String

    init(number: Int, scene: Binding<ScriptBreakdown.Scene>, onDelete: @escaping () -> Void) {
        self.number = number
        _scene = scene
        self.onDelete = onDelete
        _people = State(initialValue: scene.wrappedValue.charactersPresent.joined(separator: ", "))
    }

    var body: some View {
        HStack(alignment: .top) {
            Text("\(number).").font(.headline).frame(width: 26, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                TextField(L("breakdown.field.heading"), text: $scene.heading, prompt: Text(L("breakdown.field.heading.prompt"))).followsAccessibilityValue($scene.heading).font(.headline)
                TextField(L("breakdown.field.description"), text: $scene.description, prompt: Text(L("breakdown.field.description")), axis: .vertical).followsAccessibilityValue($scene.description).lineLimit(1...4)
                HStack {
                    TextField(L("breakdown.field.location"), text: $scene.locationName, prompt: Text(L("breakdown.field.location"))).followsAccessibilityValue($scene.locationName)
                    TextField(L("breakdown.field.time"), text: Binding(get: { scene.timeOfDay ?? "" }, set: { scene.timeOfDay = $0.isEmpty ? nil : $0 }),
                              prompt: Text(L("breakdown.field.time.prompt"))).followsAccessibilityValue(Binding(get: { scene.timeOfDay ?? "" }, set: { scene.timeOfDay = $0.isEmpty ? nil : $0 })).frame(width: 110)
                }
                TextField(L("breakdown.field.cast"), text: $people, prompt: Text(L("breakdown.field.cast.prompt")))
                    .followsAccessibilityValue($people)
                    .onChange(of: people) {
                        scene.charactersPresent = people.split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    }
                Text(scene.dialogue.isEmpty ? L("breakdown.edit.noLines") : L("breakdown.edit.lines", count: scene.dialogue.count))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            // action: script.redigeraUppdelning
            Button(L("common.delete"), systemImage: "trash", role: .destructive, action: onDelete)
                .labelStyle(.iconOnlyHitTarget).buttonStyle(.borderless).help(L("breakdown.deleteScene")).accessibilityLabel(L("breakdown.deleteScene"))
        }
        .padding(.vertical, 2)
    }
}
