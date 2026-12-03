import SwiftUI
import SparkKit

/// Project screenplays: script list + collaborative editor.
struct ScreenplayScreen: View {
    let session: ProjectSession
    @State private var scripts: [Script] = []
    @State private var selectedId: Script.ID?
    /// A script chosen in the command palette.
    @Environment(WorkflowNavigation.self) private var nav: WorkflowNavigation?
    @State private var loadError: String?
    @State private var showNew = false
    @State private var newName = ""
    @State private var renaming: Script?
    @State private var renameText = ""
    @State private var deleting: Script?
    /// Only the page: no script list, no inspector (Esc or the button leaves it).
    @State private var focusMode = false
    @State private var actionError: String?
    @Environment(InspectorContext.self) private var inspector
    /// Width of the whole screen: in a small window with the inspector open the list of
    /// scripts keeps to its narrowest, so the room goes to the script.
    @State private var width: CGFloat = 0
    private var isNarrow: Bool { width > 0 && width < 620 }

    var body: some View {
        HSplitView {
            if !focusMode { scriptList }
            editorArea
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { await load() }
        .onChange(of: nav?.requestedScriptId) { _, id in
            if let id, scripts.contains(where: { $0.id == id }) { selectedId = id; nav?.requestedScriptId = nil }
        }
        .onChange(of: focusMode) { _, on in if on { inspector.close() } }
        // Manus reopens the script last opened in this project.
        .onChange(of: selectedId) { _, id in
            if let id { LastOpenedScript().remember(id, projectId: session.project.id) }
        }
        .alert(L("screenplay.new"), isPresented: $showNew) {
            TextField(L("common.name"), text: $newName).followsAccessibilityValue($newName)
            // action: script.nyttManus
            Button(L("common.create")) { Task { await create() } }
                .accessibilityIdentifier("screenplay.new.create")
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
        }
        .alert(L("screenplay.rename.title"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("common.name"), text: $renameText).followsAccessibilityValue($renameText)
            // action: script.bytNamnPaManus
            Button(L("screenplay.rename.confirm")) { if let script = renaming { Task { await rename(script) } } }
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) {}
        }
        .alert(L("screenplay.failed"), isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            // action: chrome.stangUtanAndring
            Button(L("common.ok")) {}
        } message: {
            Text(actionError ?? "")
        }
        .confirmDelete($deleting, title: { ConfirmText.delete($0.name, fallback: L("confirm.delete.thing.screenplay")) },
                       message: L("screenplay.delete.message")) { script in
            Task { await delete(script) }
        }
    }

    private func storyName(_ id: String?) -> String? {
        id.flatMap { id in session.store.stories.first { $0.id == id }?.name }
    }

    private var scriptList: some View {
            // action: script.valjaVilketManusSomVisas
            List(selection: $selectedId) {
                Section(L("screenplay.list.title")) {
                    ForEach(scripts) { script in
                        VStack(alignment: .leading, spacing: 1) {
                            Label(script.name, systemImage: "text.page")
                            if let story = storyName(script.storyId) {
                                Text(story).font(.caption).foregroundStyle(.secondary).padding(.leading, 26).lineLimit(1)
                            }
                            // The screenplay stays when its story goes to the trash: say where
                            // the story is, with the way back.
                            if let mark = ScreenplayStoryMark.text(for: script) {
                                Label(mark, systemImage: "trash").font(.caption).foregroundStyle(.secondary)
                                    .padding(.leading, 26).lineLimit(2)
                                    .accessibilityLabel(ScreenplayStoryMark.accessibilityLabel(for: script) ?? mark)
                                    .accessibilityIdentifier("screenplay.storyInTrash.\(script.id)")
                                if session.canEdit, let storyId = script.storyId {
                                    // action: script.aterstallBerattelsenUrPapperskorgen
                                    Button(ScreenplayStoryMark.restoreTitle) { Task { await restoreStory(storyId, name: script.storyName) } }
                                        .sparkLinkButton().font(.caption).padding(.leading, 26)
                                        .accessibilityLabel(L("screenplay.restoreStory.spoken", script.name))
                                }
                            }
                        }
                        .tag(script.id)
                        .contextMenu {
                            if ScreenplayStoryMark.text(for: script) != nil, let storyId = script.storyId {
                                // action: script.aterstallBerattelsenUrPapperskorgen
                                Button(ScreenplayStoryMark.restoreTitle, systemImage: "arrow.uturn.backward") {
                                    Task { await restoreStory(storyId, name: script.storyName) }
                                }.disabled(!session.canEdit)
                                Divider()
                            }
                            scriptMenu(script)
                        }
                    }
                }
            }
            .overlay {
                if scripts.isEmpty, loadError == nil {
                    Text(L("screenplay.list.empty")).foregroundStyle(.secondary)
                }
            }
            .safeAreaInset(edge: .bottom) {
                // action: script.nyttManus
                Button(L("screenplay.new"), systemImage: "plus") { newName = L("screenplay.defaultName", Localization.number(Double(scripts.count + 1))); showNew = true }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("screenplay.new")
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!session.canEdit)
            }
            // After the inset, so the whole pane (list and its button) has the width limit.
            .frame(minWidth: 160, idealWidth: isNarrow ? 160 : 200, maxWidth: isNarrow ? 160 : 280)
    }

    /// Rename, story and delete for one script (context menu, and the editor's Manus menu).
    @ViewBuilder private func scriptMenu(_ script: Script) -> some View {
        // action: script.bytNamnPaManus
        Button(L("common.rename"), systemImage: "pencil") { renameText = script.name; renaming = script }
            .disabled(!session.canEdit)
        // action: script.knytManusTillBerattelse
        Picker(L("screenplay.story"), selection: Binding(get: { script.storyId }, set: { id in Task { await assign(script, to: id) } })) {
            Text(L("screenplay.noStory")).tag(String?.none)
            ForEach(session.store.stories) { Text($0.name).tag(Optional($0.id)) }
        }
        .disabled(!session.canEdit)
        Divider()
        // action: script.raderaManus
        Button(L("screenplay.delete"), systemImage: "trash", role: .destructive) { deleting = script }
            .disabled(!session.canEdit)
    }

    private var editorArea: some View {
            Group {
                if let id = selectedId, let script = scripts.first(where: { $0.id == id }) {
                    ScriptEditorPane(project: session, api: session.api, script: script, focusMode: $focusMode) {
                        scriptMenu(script)
                    }
                    .id(id)
                } else if let loadError {
                    ContentUnavailableView(L("screenplay.loadFailed"), systemImage: StatusKind.errorSymbol,
                                           description: Text(loadError))
                } else if scripts.isEmpty {
                    ContentUnavailableView {
                        Label(L("screenplay.first.title"), systemImage: "text.page")
                    } description: {
                        Text(L("screenplay.first.text"))
                    } actions: {
                        if session.canEdit {
                            // action: script.nyttManus
                            Button(L("screenplay.first.create")) { newName = L("screenplay.defaultName", Localization.number(1)); showNew = true }
                                .sparkProminentButton()
                                .accessibilityIdentifier("screenplay.firstScript")
                        }
                    }
                } else {
                    ContentUnavailableView(L("screenplay.choose.title"), systemImage: "text.page",
                                           description: Text(L("screenplay.choose.text")))
                }
            }
            // The page scales down to fit (see `ScreenplayEditor`), so the editor can share a
            // small window with a wide inspector without pushing anything out of the window.
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Restores a screenplay's story from the trash (one undo step, as from Papperskorgen…),
    /// then reads the list again so the mark goes.
    private func restoreStory(_ storyId: String, name: String?) async {
        do {
            try await session.structureTrash.restore(.story(storyId), undoManager: session.undo.shots)
            await load()
        } catch { loadError = UserFacingError.message(for: error) }
    }

    private func load() async {
        do {
            scripts = try await session.api.scripts(projectId: session.project.id)
            if let wanted = nav?.requestedScriptId, scripts.contains(where: { $0.id == wanted }) {
                selectedId = wanted; nav?.requestedScriptId = nil
            }
            if selectedId == nil {
                selectedId = LastOpenedScript().scriptToOpen(projectId: session.project.id, among: scripts.map(\.id))
            }
            if scripts.isEmpty { nav?.requestedScreenplayLens = nil }
        } catch {
            loadError = UserFacingError.message(for: error)
        }
    }

    private func rename(_ script: Script) async {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !name.isEmpty, name != script.name else { return }
        do {
            let updated = try await session.api.renameScript(script.id, name: String(name.prefix(200)))
            if let i = scripts.firstIndex(where: { $0.id == script.id }) { scripts[i].name = updated.name }
        } catch {
            actionError = UserFacingError.message(for: error)
        }
    }

    private func assign(_ script: Script, to storyId: String?) async {
        guard storyId != script.storyId else { return }
        do {
            let updated = try await session.api.assignScript(script.id, toStory: storyId)
            if let i = scripts.firstIndex(where: { $0.id == script.id }) { scripts[i].storyId = updated.storyId }
        } catch {
            actionError = UserFacingError.message(for: error)
        }
    }

    private func delete(_ script: Script) async {
        do {
            try await session.api.deleteScript(script.id)
            let index = scripts.firstIndex { $0.id == script.id }
            scripts.removeAll { $0.id == script.id }
            if selectedId == script.id {
                focusMode = false
                selectedId = index.flatMap { scripts.indices.contains($0) ? scripts[$0].id : scripts.last?.id }
            }
        } catch {
            actionError = UserFacingError.message(for: error)
        }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            let script = try await session.api.createScript(projectId: session.project.id, name: name)
            scripts.insert(script, at: 0)
            selectedId = script.id
        } catch {
            loadError = UserFacingError.message(for: error)
        }
    }
}

/// One open script: owns its live session.
private struct ScriptEditorPane<ScriptMenu: View>: View {
    let project: ProjectSession
    let api: APIClient
    let script: Script
    @Binding var focusMode: Bool
    /// Rename, story and delete, from the script list.
    @ViewBuilder var scriptMenu: () -> ScriptMenu
    private var scriptId: String { script.id }
    @State private var session: ScreenplaySession?
    @State private var element: ScreenplayElement = .action
    @State private var textView: ScreenplayTextView?
    /// The editor selection for the tools (stash at the cursor).
    @State private var cursor = ScreenplayEditorCursor()
    /// Tools and versions open in the project inspector, beside the script.
    @Environment(InspectorContext.self) private var inspector
    /// The script's tools are the registry's commands: their buttons run them as the menu does.
    @Environment(\.runCommand) private var runCommand
    @State private var showContinuity = false
    @State private var showAnimaticFlow = false
    @State private var showSceneSync = false
    @State private var exportError: String?
    @State private var autocomplete = ScreenplayAutocompleteData()
    @State private var suggestions: [String] = []
    @AppStorage("screenplay.pageBreaks") private var showsPageBreaks = true
    @AppStorage("screenplay.typewriter") private var typewriterMode = false
    /// The page, or the relationship graph / appearances matrix in its place.
    @State private var lens: ScreenplayLens = .script
    /// Relationship types from the graph's (paid) analysis, kept while the script is open.
    @State private var relations: RelationshipAnalysis?
    @Environment(WorkflowNavigation.self) private var nav: WorkflowNavigation?

    private var elementPicker: some View {
        // action: script.bytaElementtypTab16
        Picker(L("screenplay.element"), selection: Binding(get: { element }, set: { textView?.setElement($0); element = $0 })) {
            ForEach(Array(ScreenplayElement.allCases.enumerated()), id: \.element) { i, e in
                Text(e.title).tag(e).help("⌘\(i + 1)")
            }
        }
    }

    private func panelToggle(_ panel: ScreenplayPanel, compact: Bool, help: String, id: String) -> some View {
        // The registry's command, as Verktyg › Manus runs it; the switch closes what it opened.
        // action: command.screenplayComments, command.screenplayVersions
        Toggle(isOn: Binding(get: { inspector.screenplayPanel == panel }, set: { _ in runCommand(panel.command, on: CommandSubject(toggles: true)) })) {
            if compact {
                Label(panel.title, systemImage: panel.icon).labelStyle(.iconOnly)
            } else {
                Label(panel.title, systemImage: panel.icon)
            }
        }
        .toggleStyle(.button).fixedSize()
        .help(help)
        .accessibilityLabel(panel.title)
        .accessibilityIdentifier(id)
    }

    /// Files, scenes and how the page is shown.
    private func fileMenu(compact: Bool) -> some View {
        Menu {
            fileMenuItems
        } label: {
            if compact {
                Label(L("screenplay.fileMenu"), systemImage: "doc.text").labelStyle(.iconOnly)
            } else {
                Label(L("screenplay.fileMenu"), systemImage: "doc.text")
            }
        }
        .fixedSize()
        .help(L("screenplay.fileMenu.help"))
        .accessibilityLabel(L("screenplay.fileMenu"))
        .accessibilityIdentifier("screenplay.fileMenu")
    }

    /// The file menu's items (in the file menu, and in the More menu of the narrowest bar).
    @ViewBuilder private var fileMenuItems: some View {
            Section(L("screenplay.export")) {
                ForEach(ScreenplayExport.Format.allCases) { format in
                    // action: script.exporteraFountain, script.exporteraFdx, script.exporteraPdf
                    Button(L("screenplay.export.format", format.title)) { export(format) }
                        .accessibilityIdentifier("screenplay.export.\(format.rawValue)")
                }
            }
            Divider()
            // action: script.synkaScenrubrikerTillScenerMed
            Button(L("screenplay.syncScenes"), systemImage: "arrow.triangle.2.circlepath") { showSceneSync = true }
                .disabled(!project.canEdit)
                .accessibilityIdentifier("screenplay.syncScenes")
            Divider()
            // action: script.sidbrytningarSkrivmaskinslageFokuslage
            Toggle(L("screenplay.pageBreaks"), isOn: $showsPageBreaks)
            // action: script.sidbrytningarSkrivmaskinslageFokuslage
            Toggle(L("screenplay.typewriter"), isOn: $typewriterMode)
                .help(L("screenplay.typewriter.help"))
            // action: script.sidbrytningarSkrivmaskinslageFokuslage
            Toggle(L("screenplay.focus"), isOn: $focusMode)
                .help(L("screenplay.focus.help"))
            Divider()
            scriptMenu()
    }

    /// The tools menu's items (in the tools menu, and in the More menu of the narrowest bar).
    @ViewBuilder private var toolsMenuItems: some View {
        // Beside the script, in the inspector.
        ForEach(ScreenplayPanel.tools) { t in
            // action: command.screenplayWriter, command.screenplayDramaturg, command.screenplayRewrite, command.screenplayBreakdown, command.screenplayBranches, command.screenplayStructure
            Button(t.title, systemImage: t.icon) { runCommand(t.command) }
                .accessibilityIdentifier("screenplay.tool.\(t.rawValue)")
        }
        Divider()
        // In place of the page, read from the text.
        ForEach([ScreenplayLens.relations, .appearances]) { l in
            // action: script.linsernaRelationerOchForekomster
            Button(l.title, systemImage: l.icon) { lens = l }
                .accessibilityIdentifier("screenplay.lens.\(l.rawValue)")
        }
        Divider()
        // Wide tools that open over the script.
        // action: script.oppnaKontinuitet
        Button(L("screenplay.tools.continuity"), systemImage: "checkmark.seal") { showContinuity = true }
            .accessibilityIdentifier("screenplay.tool.continuity")
        // action: script.manusTillAnimatic
        Button(L("screenplay.tools.animatic"), systemImage: "film.stack") { showAnimaticFlow = true }
    }

    /// The narrowest bar's one menu: the file menu, the tools and the two panels, so that the bar
    /// fits beside the inspector in the smallest window.
    private var moreMenu: some View {
        Menu {
            // action: script.exporteraFountain, script.exporteraFdx, script.exporteraPdf, script.synkaScenrubrikerTillScenerMed, script.sidbrytningarSkrivmaskinslageFokuslage
            Menu(L("screenplay.fileMenu"), systemImage: "doc.text") { fileMenuItems }
            // action: command.screenplayWriter, command.screenplayDramaturg, command.screenplayRewrite, command.screenplayBreakdown, command.screenplayBranches, command.screenplayStructure
            Menu(L("screenplay.tools"), systemImage: "wand.and.sparkles") { toolsMenuItems }
            Divider()
            ForEach([ScreenplayPanel.comments, .versions]) { panel in
                // action: command.screenplayComments, command.screenplayVersions
                Toggle(panel.title, systemImage: panel.icon, isOn: Binding(get: { inspector.screenplayPanel == panel },
                                                                         set: { _ in runCommand(panel.command, on: CommandSubject(toggles: true)) }))
            }
        } label: {
            Label(L("screenplay.more"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .fixedSize()
        .help(L("screenplay.more.help"))
        .accessibilityLabel(L("screenplay.more"))
        .accessibilityIdentifier("screenplay.moreMenu")
    }

    /// `overflow`: the narrowest bar, the menus and the panel switches in one More menu.
    private func bar(segmented: Bool, compact: Bool, overflow: Bool = false) -> some View {
        HStack {
            Group {
                if segmented { elementPicker.sparkSegmented() } else { elementPicker.pickerStyle(.menu) }
            }
            .fixedSize()
            .labelsHidden()
            .disabled(session?.canEdit != true || lens != .script)
            Spacer(minLength: 8)
            if focusMode {
                // action: script.sidbrytningarSkrivmaskinslageFokuslage
                Button(L("screenplay.focus.leave"), systemImage: "arrow.down.right.and.arrow.up.left") { focusMode = false }
                    .labelStyle(.iconOnly).help(L("screenplay.focus.leave.help"))
                    // Esc also when the page does not have the focus (right after the menu).
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("screenplay.leaveFocus")
            } else if session != nil, overflow {
                moreMenu
            } else if session != nil {
                fileMenu(compact: compact)
                Menu {
                    toolsMenuItems
                } label: {
                    if compact {
                        Label(L("screenplay.tools"), systemImage: "wand.and.sparkles").labelStyle(.iconOnly)
                    } else {
                        Label(L("screenplay.tools"), systemImage: "wand.and.sparkles")
                    }
                }
                .fixedSize()
                .help(L("screenplay.tools.help"))
                .accessibilityLabel(L("screenplay.tools"))
                .accessibilityIdentifier("screenplay.toolsMenu")
            }
            if let session, !overflow {
                ScreenplayCollaboratorAvatars(collaborators: session.collaborators)
            }
            if let session, !focusMode {
                if !overflow {
                    panelToggle(.comments, compact: compact, help: L("screenplay.comments.help"), id: "screenplay.comments")
                    panelToggle(.versions, compact: compact, help: L("screenplay.versions.help"), id: "screenplay.versions")
                }
                let status = session.isConnected ? (session.canEdit ? L("screenplay.status.live") : L("screenplay.status.readOnly")) : L("screenplay.status.connecting")
                // Connected is a filled dot, connecting a ring: the form says it without the colour.
                StatusDot(kind: session.isConnected ? .success : .progress, filled: session.isConnected, label: status)
                    .accessibilityHidden(!compact)
                if !compact {
                    Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }
        }
    }

    /// The server's names, with the library's names in the screenplay first (the cue COBRA for
    /// Otávio "O Cobra" Valente): the server's list has only the entries' names.
    private var suggestionData: ScreenplayAutocompleteData { autocomplete.merging(library: project.library.entities) }

    /// Words, pages and the page the caret is on; name suggestions while typing a cue or heading.
    @ViewBuilder private func statusBar(_ session: ScreenplaySession) -> some View {
        let blocks = session.blocks
        let starts = ScreenplayPagination.pageStarts(in: blocks)
        let pages = starts.count + 1
        let words = ScreenplayPagination.wordCount(of: blocks)
        HStack(spacing: 10) {
            if !suggestions.isEmpty {
                Text("⇥").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .help(L("screenplay.suggestion.help"))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            // A library entry's name in the screenplay says whose it is: "COBRA – Otávio "O Cobra" Valente".
                            let owners = ScreenplayAutocomplete.libraryNames(for: suggestion, element: element, data: suggestionData)
                            // action: script.godtaNamnforslag
                            Button(suggestion) { textView?.acceptSuggestion(suggestion) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .help(owners.isEmpty ? "" : L("screenplay.suggestion.fromLibrary", suggestion, Localization.list(owners)))
                                .accessibilityHint(owners.isEmpty ? "" : L("screenplay.suggestion.fromLibrary.spoken", Localization.list(owners)))
                                .accessibilityIdentifier("screenplay.suggestion")
                        }
                    }
                }
            } else {
                Text(element.title).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let block = cursor.selection?.start.block, pages > 1 {
                Text(L("screenplay.pageOf", Localization.number(Double(ScreenplayPagination.page(ofBlock: block, starts: starts))), Localization.number(Double(pages))))
            } else {
                Text(L("screenplay.pages", count: pages))
            }
            Text(L("screenplay.words", count: words))
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screenplay.statusBar")
    }

    var body: some View {
        VStack(spacing: 0) {
            // Everything spelled out when there is room; then the element picker becomes a pop-up
            // menu; beside the inspector in a small window the buttons keep only their icons; and
            // narrower still (the smallest window with the inspector open: the bar was clipped on
            // the left, block fixes-b, I17), the menus and the panel switches go into one More menu.
            ViewThatFits(in: .horizontal) {
                bar(segmented: true, compact: false)
                bar(segmented: false, compact: false)
                bar(segmented: false, compact: true)
                bar(segmented: false, compact: true, overflow: true)
            }
            .padding(8)
            Divider()
            if let session, session.hasLoaded {
                ZStack {
                    // The page stays (with its undo and caret) under the graph and the matrix.
                    ScreenplayEditor(session: session, currentElement: $element, textView: $textView,
                                     showsPageBreaks: showsPageBreaks, typewriterMode: typewriterMode,
                                     autocomplete: suggestionData, suggestions: $suggestions,
                                     onEscape: focusMode ? { focusMode = false } : nil)
                        .opacity(lens == .script ? 1 : 0)
                        .allowsHitTesting(lens == .script)
                        .accessibilityHidden(lens != .script)
                    if lens != .script {
                        ScreenplayCastView(project: project, session: session, lens: $lens, relations: $relations,
                                           openScene: openScene, openEntity: { inspector.showEntity($0) })
                    }
                }
                Divider()
                statusBar(session)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let session, let note = session.journalNotice {
                ScriptJournalBand(session: session, note: note, scriptName: script.name, scriptId: scriptId, project: project)
            }
            if let notice = session?.notice {
                HStack {
                    StatusLabel(.warning, notice).font(.callout)
                    Spacer()
                    // action: chrome.stangUtanAndring
                    Button(L("common.ok")) { session?.notice = nil }
                }
                .padding(8)
                .background(StatusKind.warning.bandBackground)
            }
        }
        .appSheet(isPresented: $showAnimaticFlow) {
            ScriptToAnimaticSheet(session: project, scriptId: scriptId, liveBlocks: session?.blocks)
        }
        .appSheet(isPresented: $showContinuity) {
            ContinuityPane(session: project).toolSheet(L("screenplay.continuity.title"), subtitle: L("screenplay.continuity.subtitle"), size: .large)
        }
        .appSheet(isPresented: $showSceneSync) {
            SceneSyncSheet(session: project, blocks: session?.blocks ?? [], scriptStoryId: script.storyId)
        }
        .alert(L("screenplay.exportFailed"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            // action: chrome.stangUtanAndring
            Button(L("common.ok")) {}
        } message: {
            Text(exportError ?? "")
        }
        .onChange(of: textView) {
            cursor.attach(textView)
            textView?.showCollaborators(session?.collaborators ?? [])
        }
        // Co-writers see where we are; we see where they are (ScreenplayPresence.swift).
        .onChange(of: cursor.selection) { _, selection in session?.updateSelection(selection.map(ScreenplayPeerSelection.init)) }
        .onChange(of: session?.collaborators) { _, list in textView?.showCollaborators(list ?? []) }
        .onChange(of: lens) { _, new in
            // Keys must not reach the hidden page.
            if new != .script, let textView, textView.window?.firstResponder === textView {
                textView.window?.makeFirstResponder(nil)
            }
        }
        .onChange(of: nav?.requestedScreenplayLens, initial: true) { _, requested in
            if let requested { lens = requested; nav?.requestedScreenplayLens = nil }
        }
        .onChange(of: focusMode) { _, on in if on { lens = .script } }
        .onDisappear {
            // Another script (or mode) takes over; the inspector must not keep working on this one.
            if inspector.screenplayTarget?.scriptId == scriptId { inspector.screenplayTarget = nil }
        }
        .task {
            // Library names for the suggestions; the script's own names are added as you write.
            if let names = try? await api.screenplayAutocomplete(projectId: project.project.id) { autocomplete = names }
        }
        .task {
            // Its journal on this Mac: written before every send, and what
            // a crash or a closed window left is merged with the server's text at the first snapshot.
            let journal = await project.screenplayJournal(scriptId: scriptId, scriptName: script.name)
            let s = ScreenplaySession(transport: WebSocketScreenplayTransport(api: api, scriptId: scriptId), journal: journal)
            session = s
            // Taken out of the project, or the channel refused (block 403→404): to the project's
            // `ProjectAccess`; its unsent text is counted and offered as Exportera manuset….
            s.onAccess = { [weak project] signal in project?.reportAccess(signal) }
            project.openScreenplay = s
            project.openScreenplayName = script.name
            inspector.screenplayTarget = .init(scriptId: scriptId, screenplay: s, cursor: cursor)
            // The Edit menu acts on this script's own history while Manus is in front.
            project.undo.screenplay = s.undoManager
            UndoMenuState.shared.schedule()
            // Alive until the view goes away; then the last edits are sent and the connection
            // closed, from a task of its own (`runUntilCancelled`).
            await s.runUntilCancelled {
                if project.undo.screenplay === s.undoManager { project.undo.screenplay = nil }
                UndoMenuState.shared.schedule()
            }
        }
    }

    /// Back to the page, with the caret at the start of the scene's heading (nothing selected, so typing
    /// doesn't overwrite it), as the structure panel does.
    private func openScene(_ scene: ScreenplayCast.Scene) {
        lens = .script
        DispatchQueue.main.async { cursor.reveal(block: scene.blockIndex, range: NSRange(location: 0, length: 0)) }
    }

    private func export(_ format: ScreenplayExport.Format) {
        guard let session else { return }
        do {
            _ = try ScreenplayFileExport.export(session.blocks, title: script.name, format: format)
        } catch {
            exportError = UserFacingError.message(for: error)
        }
    }
}
