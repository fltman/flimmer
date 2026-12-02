import SwiftUI
import SparkKit

/// An open project: Canvas / Storyboard / Shot list over one shared `ProjectSession`.
struct ProjectScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case canvas, storyboard, shotList, timeline, screenplay, production
        var id: String { rawValue }
        var title: String {
            switch self {
            case .canvas: L("projectMode.canvas")
            case .storyboard: L("projectMode.storyboard")
            case .shotList: L("projectMode.shotList")
            case .timeline: L("projectMode.timeline")
            case .screenplay: L("projectMode.screenplay")
            case .production: L("projectMode.production")
            }
        }
        var icon: String {
            switch self {
            case .canvas: "rectangle.3.group"
            case .storyboard: "square.grid.3x2"
            case .shotList: "list.bullet.rectangle"
            case .timeline: "slider.horizontal.below.rectangle"
            case .screenplay: "doc.text"
            case .production: "calendar"
            }
        }
    }

    /// The history each mode shows (`ProjectUndoScopes`): the storyboard, the shot list and the
    /// timeline show the same shots and share one.
    static func undoScope(for mode: Mode) -> ProjectUndoScopes.Scope {
        switch mode {
        case .canvas: .canvas
        case .storyboard, .shotList, .timeline: .shots
        case .screenplay: .screenplay
        case .production: .production
        }
    }

    let project: Project
    @Environment(AppSession.self) private var app
    @State private var session: ProjectSession?
    @State private var loadError: String?
    /// The last save of a window of this project that closed, waited for before the canvas is
    /// read (SparkKit `PreviousCanvasSaveWait`, block reopen).
    @State private var previousSave = PreviousCanvasSaveWait()
    /// The signed-in account, waited for before anything is read: a project is never open without
    /// its journal (SparkKit `SignedInAccountWait`, block export B2).
    @State private var account = SignedInAccountWait()
    @Environment(WorkflowNavigation.self) private var nav: WorkflowNavigation?
    @Environment(WorkspaceActivity.self) private var activity: WorkspaceActivity?
    /// Remembered per project, so reopening a project lands in the mode you left it in.
    @AppStorage private var mode: Mode
    enum Panel: String, CaseIterable, Identifiable {
        case library, chat, copilot, prompts
        var id: String { rawValue }
        var title: String {
            switch self { case .library: L("sidePanel.library"); case .chat: L("sidePanel.chat"); case .copilot: L("sidePanel.copilot"); case .prompts: L("sidePanel.prompts") }
        }
        var command: WorkflowCommand {
            switch self { case .library: .panelLibrary; case .chat: .panelChat; case .copilot: .panelCopilot; case .prompts: .panelPrompts }
        }
    }
    @SceneStorage("sidePanelOpen") private var panelOpen = false
    @SceneStorage("sidePanel") private var panel: Panel = .library
    /// Shot detail or a screenplay tool, shown in the inspector instead of the tabs.
    @State private var inspector = InspectorContext()
    /// The inspector is on screen: for its tabs, or for contextual content over them.
    private var inspectorShown: Bool { panelOpen || inspector.content != nil }
    /// The tab that is showing; nil while contextual content has the inspector.
    private var visiblePanel: Panel? { panelOpen && inspector.content == nil ? panel : nil }
    private func toggle(_ p: Panel) {
        if visiblePanel == p { panelOpen = false } else { show(p) }
    }
    /// Choosing a tab always shows the tabs, also over contextual content.
    private func show(_ p: Panel) { inspector.close(); panel = p; panelOpen = true }
    /// The toolbar button and ⌥⌘0: hides whatever the inspector shows, or brings the tabs back.
    private func toggleInspector() {
        if inspectorShown { inspector.close(); panelOpen = false } else { panelOpen = true }
    }
    @State private var showPalette = false
    /// The window in front as the registry sees it: ⌘K's rows and the commands they run.
    private var focusedCommands = FocusedCommandTarget()
    /// Width of the project's content, which decides whether the mode switcher has room for titles.
    @State private var contentWidth: CGFloat = 0
    /// Bumped shortly after the side panel opens or closes, see `toolbar(_:)`.
    @State private var toolbarEpoch = 0
    /// Text handed from the palette to the asset search.
    @State private var searchSeed = ""
    /// Scripts for the palette; loaded when it opens.
    @State private var scripts: [Script] = []

    init(project: Project) {
        self.project = project
        _mode = AppStorage(wrappedValue: .canvas, "projectMode.\(project.id)")
    }
    @State private var showHistory = false
    @State private var showLookDev = false
    @State private var showSearch = false
    @State private var showMembers = false
    @State private var showProjectSettings = false
    /// The shot views' commands: the new story or scene being named, the
    /// project's trash and the storyboard's PDF, from the menu bar, ⌘K or the views' buttons.
    @State private var structureNaming: StructureNameRequest?
    @State private var showProjectTrash = false
    @State private var showStoryboardPDF = false
    @State private var defineRequest: DefineEntityRequest?
    @State private var lightboxNode: String?
    /// Upscaled image shown before/after (from the canvas context menu).
    @State private var compareNode: String?
    @State private var timelineHover = false
    @State private var show3D = false
    /// Tool sheets opened from the Verktyg menu.
    enum ToolSheet: String, Identifiable {
        case voiceover, radioPlay, animatic, scriptToAnimatic, projectCost
        var id: String { rawValue }
    }
    @State private var toolSheet: ToolSheet?
    @State private var productionTool: ProductionTool?
    /// The linked-edit message the user closed (`LinkedEditMessageNotice`).
    @State private var closedLinkMessage: String?
    /// The line about the server's automatic image analysis was closed in this window.
    @State private var closedAutoAnalyze = false

    /// What the linked editors have to say now: Glimmer's message, else Jämmer's.
    static func linkMessage(_ session: ProjectSession) -> String? {
        let tools = ProductionToolsState.of(session)
        return tools.glimmer.message ?? tools.jammer.message
    }

    /// Whether that message is a state (`StatusLabel`): no copy of the sibling's sort to open.
    static func linkMessageKind(_ session: ProjectSession) -> StatusKind? {
        let tools = ProductionToolsState.of(session)
        return tools.glimmer.message != nil ? tools.glimmer.messageKind : tools.jammer.messageKind
    }

    var body: some View {
        Group {
            if let session {
                content(session)
                    // The notices above the project (what an upload refused; work from Glimmer,
                    // Jämmer or Photoshop that never came back): never a dialog, and in ONE
                    // container whose height is bounded (`noticeArea` in SparkKit, with a layout
                    // test). The room comes from the content, never from the window.
                    .noticeArea(active: ProductionToolsState.of(session).unreturned.noticeContent != .nothing || !session.uploadFailures.isEmpty || !session.uploadedHDR.isEmpty
                                || !AgentController.shared.siblingRequests.notices(for: project.id).isEmpty || CanvasAudioPlayer.of(session).lastError != nil
                                || SiblingPlanProblemNotice.shown(project.id)
                                || AutoAnalyzeProjectNotice.isShown(app.showsAutoAnalyzeNotice, closed: closedAutoAnalyze)
                                || LinkedEditMessageNotice.shown(Self.linkMessage(session), closed: closedLinkMessage) != nil
                                || CanvasJournalNotice.isShown(session.journalReplay) || ScriptJournalProjectNotice.isShown(session)) {
                        // The server sends every new image to a paid analysis (the operator's choice): said to every member.
                        AutoAnalyzeProjectNotice(server: app.serverInfo, shown: app.showsAutoAnalyzeNotice, api: session.api,
                                                 workspaceId: session.project.workspaceId, uploading: session.isUploading,
                                                 closed: $closedAutoAnalyze)
                        // What "Redigera i Glimmer/Jämmer" says, whole (it was the window's subtitle, cut off).
                        LinkedEditMessageNotice(message: Self.linkMessage(session), kind: Self.linkMessageKind(session), closed: $closedLinkMessage)
                        // What a sibling app asked Flimmer to change: "Requested by …", one notice for all of it.
                        // (This project's own: a change made in another project is said there.)
                        SiblingRequestNoticeView(notices: AgentController.shared.siblingRequests.notices(for: project.id))
                        // Why ⌘Z or ⇧⌘Z of a sibling's plan could not be done (a redo without its sound).
                        SiblingPlanProblemNotice(projectId: project.id)
                        // What the last upload could not add: the whole text, in every mode, until it is closed.
                        UploadFailureNotice(session: session)
                        // Which of the last upload's films are HDR: shown and rendered in SDR.
                        UploadHDRNotice(session: session, serverToneMaps: app.serverInfo?.hdrToSdr)
                        // Why a sound on the canvas did not play (its file is gone): the same words as for a film.
                        CanvasAudioNotice(session: session)
                        UnreturnedEditsNotice(session: session, showAll: { productionTool = .unreturnedEdits })
                        // Canvas changes kept on this Mac that wait for a choice, could not be sent or read.
                        CanvasJournalNotice(replay: session.journalReplay)
                        // Screenplay text a crash or a closed window left, sent or waiting.
                        ScriptJournalProjectNotice(session: session) { scriptId in
                            nav?.requestedScriptId = scriptId
                            mode = .screenplay
                        }
                        // A canvas save refused for a node that points at a file this user cannot reach.
                        CanvasMediaRefusalNotice(session: session)
                    }
                    // The question every export of the project window asks when files are missing.
                    .exportPreflightQuestion(session.exportPreflight, host: ExportPreflightHost.project)
                    .task { await ProductionToolsState.of(session).unreturned.refresh() }
                    // Back from the other app: a save there after Flimmer's link ended (a restart) shows now.
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        Task { await ProductionToolsState.of(session).unreturned.refresh() }
                        // A file may have come back or gone while the app was away: the marks follow.
                        Task { await session.refreshMissingMedia(.becameActive) }
                    }
                    // The list of missing files read the report: this project's marks follow it.
                    .onReceive(NotificationCenter.default.publisher(for: MissingMediaNews.read)) { note in
                        if let report = MissingMediaNews.report(in: note, projectId: project.id) { session.adoptMissingMedia(report) }
                    }
                    // The project list's number follows the open project's report.
                    .onChange(of: session.missingMedia.listCount) { _, _ in
                        if let nav, let index = nav.projects.firstIndex(where: { $0.id == project.id }) {
                            nav.projects[index] = nav.projects[index].withMissingMedia(from: session.missingMedia)
                        }
                    }
                    // In every mode, not only on the canvas: the settings sheet
                    // closed, the helper back. A key handed to the helper or saved for the workspace
                    // is followed by the session itself (`KeyChangeSignal`).
                    .modifier(ModelReloadHooks(session: session, settingsShowing: nav?.showSettings ?? false, localRestarting: app.localRestarting))
                    .toolbar { toolbar(session) }
                    // Quitting in the middle of an upload would leave the files out of the project.
                    .holdsQuit(InterruptedUploads.holdId(projectId: project.id), L("project.quitHold.upload", project.name), when: session.isUploading)
                    // Changes on the board the server did not take (offline, or it answered with an
                    // error): quitting asks first when
                    // they are kept only in this window; in the journal on this Mac
                    // they are sent when the project opens again, so a quit loses nothing.
                    // Not kept there either (the journal could not be written): the quit's question
                    // offers Exportera ändringarna… (SparkKit `QuitCanvasExport`).
                    .holdsQuit(QuitCanvasExport.holdId(projectId: project.id), L("project.quitHold.canvas", project.name),
                               when: session.canvas.isDirty && session.saveError != nil && !session.keepsCanvasOnThisMac)
                    // Closing the window (⌘W, the red button) with such changes: saved first, and
                    // asked only if that does not go through (SparkKit `ProjectCloseGuard`).
                    .background(ProjectWindowHook(closeGuard: session.closeGuard))
                    // The same question before every other way that ends this project under the user:
                    // another project or the start page, another workspace, signing out, a switch of mode.
                    .alert(ProjectCloseGuard.title, isPresented: Binding(get: { session.closeGuard.asking }, set: { if !$0 { session.closeGuard.dismissed() } })) {
                        // Försök igen is the default (it saves: it costs nothing and destroys nothing),
                        // Stäng ändå is never, and Esc is Avbryt.
                        // action: sheets.stangfraganForsokIgen
                        Button(ProjectCloseGuard.retryTitle) { session.closeGuard.choose(.retry) }
                            .sparkDefaultAction()
                            .accessibilityIdentifier("project.unsavedClose.retry")
                        // action: sheets.stangfraganStangAnda
                        Button(ProjectCloseGuard.closeAnywayTitle, role: .destructive) { session.closeGuard.choose(.closeAnyway) }
                            .accessibilityIdentifier("project.unsavedClose.closeAnyway")
                        // Not kept on this Mac either: the changes to a file first, never the default.
                        if session.closeGuard.offersExport {
                            // action: sheets.stangfraganExporteraAndringarna
                            Button(ProjectCloseGuard.exportTitle) { session.closeGuard.choose(.export) }
                                .accessibilityIdentifier("project.unsavedClose.export")
                        }
                        // action: chrome.stangUtanAndring
                        Button(L("common.cancel"), role: .cancel) { session.closeGuard.choose(ProjectCloseGuard.escapeAnswer) }
                            .accessibilityIdentifier("project.unsavedClose.cancel")
                    } message: {
                        Text(session.closeGuard.message)
                    }
                    // What waited on this Mac and the server changed meanwhile: the user chooses, per
                    // object or for all; Esc leaves it for the next open.
                    .appSheet(isPresented: Binding(get: { session.journalReplay?.showsConflicts == true },
                                                   set: { if !$0 { session.journalReplay?.later() } })) {
                        if let replay = session.journalReplay { CanvasJournalConflictSheet(replay: replay) }
                    }
                    // The Edit menu and ⌘Z act on the history of the mode in front.
                    .background(WindowAccess { window in
                        UndoScopeRouter.register(window) { [weak session] in session?.undo.current }
                    })
                    .onAppear { session.undo.active = Self.undoScope(for: mode) }
                    .modifier(ShotLengthUnlockDialog(editor: session.shotLengths, undoManager: session.undo.shots))
                    // A shot move (the timeline, the storyboard, the film strip) refused for a locked track.
                    .modifier(ShotMoveUnlockDialog(editor: session.shotEditor, undoManager: session.undo.shots))
                    // Paid actions from the board, the timeline and the production views.
                    .paidConfirmation(session.paid)
                    .overlay {
                        if lightboxNode != nil {
                            Lightbox(canvas: session.canvas, nodeId: $lightboxNode,
                                     resolveURL: { app.api.resolveMediaURL($0) }, session: session)
                        }
                        if let id = compareNode, let comparison = session.canvas.nodesByID[id]?.upscaleComparison {
                            UpscaleCompareView(comparison: comparison, resolveURL: { app.api.resolveMediaURL($0) }) { compareNode = nil }
                        }
                    }
                    .environment(inspector)
                    // One inspector: its tabs, or the shot detail / screenplay tool that has taken it over.
                    .inspector(isPresented: Binding(get: { inspectorShown }, set: { shown in
                        if !shown {
                            inspector.close()
                            panelOpen = false
                        } else if inspector.content == nil {
                            // Not while contextual content is what shows it: closing that
                            // must give back the state the tabs had before.
                            panelOpen = true
                        }
                    })) {
                        let contextual = inspector.content
                        VStack(spacing: 0) {
                            if let contextual {
                                ContextInspectorView(session: session, inspector: inspector, content: contextual,
                                                     escCloses: !showPalette && lightboxNode == nil)
                            } else {
                                // action: sheets.sidopanelensFlikar
                                Picker(L("sidePanel.picker"), selection: $panel) {
                                    ForEach(Panel.allCases) { p in
                                        let unread = p == .chat ? activity?.unreadChat.count(for: project.id) ?? 0 : 0
                                        Text(unread > 0 ? "\(p.title) (\(unread))" : p.title).tag(p)
                                    }
                                }
                                .sparkSegmented().labelsHidden().padding(8)
                                switch panel {
                                case .copilot: CopilotPanel(session: session, mode: mode, switchMode: { mode = $0 },
                                                            runCommand: { start(run($0, session)) })
                                case .chat: TeamChatPanel(session: session)
                                case .library: LibraryInspector(session: session)
                                case .prompts:
                                    PromptHistoryPanel(session: session,
                                                       onReuse: { session.prompt.offer($0, from: .history); mode = .canvas },
                                                       onManage: { productionTool = .promptHistory })
                                }
                            }
                        }
                        // Never taller than the window: a text fixed to its height in a panel
                        // made the column's minimum taller than the window, and the whole window's
                        // content slid up under the title bar (`inspectorColumnFrame`).
                        .inspectorColumnFrame()
                        // Opaque, so the canvas never shows through a panel without a list.
                        .background(Color(nsColor: .windowBackgroundColor))
                        // Forms and tools need a little more room than the tabs' lists, but no more
                        // by default: in a small window the content beside them needs the rest.
                        .inspectorColumnWidth(min: contextual == nil ? 280 : 340, ideal: contextual == nil ? 320 : 340,
                                              max: contextual == nil ? 460 : 520)
                    }
                    .onChange(of: mode) { _, new in
                        // Another mode, another history: the menu's title changes at once.
                        session.undo.active = Self.undoScope(for: new)
                        UndoMenuState.shared.schedule()
                        // Contextual content belongs to the modes that can select it.
                        switch inspector.content {
                        case .screenplay: if new != .screenplay { inspector.close() }
                        case .shot: if new == .screenplay || new == .production { inspector.close() }
                        case .promptInfo, .nodeHistory: if new != .canvas { inspector.close() }
                        case .entity: break
                        case nil: break
                        }
                    }
                    // The menu bar (SparkCommands) runs the project's commands and owns their shortcuts.
                    .focusedSceneValue(\.projectCommands, commandContext(session))
                    // ⌘= for Zooma in: the registry's hidden second key, run like the menu's ⌘+.
                    .background { HiddenCommandKeys { commandTarget(session) } }
                    // The views' own buttons for a registry command run it the menu bar's way.
                    .environment(\.runCommand, RunCommand { id, subject in
                        var target = commandTarget(session)
                        target.subject = subject
                        target.perform(id)
                    })
                    .appSheet(item: $structureNaming) { StructureNameSheet(request: $0, store: session.store) }
                    .appSheet(isPresented: $showProjectTrash) { ProjectTrashSheet(session: session) }
                    .appSheet(isPresented: $showStoryboardPDF) { StoryboardPDFSheet(session: session) }
                    .appSheet(isPresented: $showHistory) { HistorySheet(session: session) }
                    .appSheet(isPresented: $showMembers) { ProjectMembersSheet(session: session) }
                    .appSheet(isPresented: $showProjectSettings) { ProjectSettingsSheet(session: session) }
                    .appSheet(isPresented: Binding(get: { session.packageExport.isShowing },
                                                set: { if !$0 { session.packageExport.dismiss() } })) {
                        PackageExportSheet(job: session.packageExport, projectName: session.project.name)
                    }
                    .appSheet(isPresented: $showLookDev, onDismiss: {
                        Task { await session.prompt.refreshStyle(api: session.api, projectId: session.project.id) }
                    }) { LookDevSheet(session: session) }
                    .appSheet(isPresented: $showSearch, onDismiss: { searchSeed = "" }) {
                        SearchSheet(session: session, initialText: searchSeed, onPlaced: { mode = .canvas }, onJump: { mode = .timeline })
                    }
                    .overlay(alignment: .top) {
                        if let alert = session.chatAlert {
                            HStack(spacing: 10) {
                                StatusSymbol(.warning)
                                VStack(alignment: .leading) {
                                    Text(alert.userName).font(.caption.bold())
                                    Text(alert.content)
                                }
                                // action: chrome.stangUtanAndring
                                Button(L("common.ok")) { session.chatAlert = nil }
                            }
                            .padding(12).glassEffect(in: .rect(cornerRadius: 12)).padding(.top, 60)
                        }
                    }
                    // A restore that a sibling app asked for through the agent API ("Requested by …"),
                    // or the open scene put in the trash by someone else ("Scenen togs bort av …").
                    .overlay(alignment: .top) { StructureTrashNotice(editor: session.structureTrash) }
                    .overlay(alignment: .top) { ShotEditNotice(editor: session.shotEditor) }
                    .appSheet(item: $defineRequest) { DefineEntitySheet(session: session, request: $0) }
                    .appSheet(item: $toolSheet) { sheet in
                        switch sheet {
                        case .voiceover: VoiceoverSheet(session: session)
                        case .radioPlay: RadioPlaySheet(session: session)
                        case .animatic: AnimaticSheet(session: session)
                        case .scriptToAnimatic: ScriptToAnimaticSheet(session: session, scriptId: nil)
                        case .projectCost: ProjectCostSheet(session: session)
                        }
                    }
                    .appSheet(item: $productionTool) { tool in
                        ProductionToolSheet(session: session, tool: tool, tracker: session.timeTracker)
                    }
                    .appSheet(isPresented: $show3D) { World3DLibrary(workspaceId: session.project.workspaceId, session: session) }
                    .appSheet(item: Binding(get: { session.openedWorld }, set: { session.openedWorld = $0 })) {
                        World3DViewer(title: $0.title, cloud: $0.cloud, session: session)
                    }
                    .overlay(alignment: .top) {
                        if let p = session.world3dProgress {
                            HStack(spacing: 10) {
                                ProgressView(L("project.world.building", (Double(p) / 100).formatted(.percent.locale(Localization.locale))), value: Double(p), total: 100)
                                    .frame(width: 260)
                                if session.world3dJob != nil {
                                    // action: canvasMenu.avbryt3dVarld
                                    Button { session.cancelWorld() } label: { Image(systemName: "stop.circle") }
                                        .buttonStyle(.plain)
                                        .help(L("project.world.cancel.help"))
                                        .accessibilityLabel(L("project.world.cancel"))
                                        .accessibilityIdentifier("world3d.cancel")
                                }
                            }
                            .padding(12).glassEffect(in: .rect(cornerRadius: 12)).padding(.top, 100)
                        }
                    }
                    .overlay {
                        if showPalette {
                            CommandPaletteView(items: paletteItems(session), isPresented: $showPalette) { item, query in
                                perform(item, query: query, session)
                            }
                        }
                    }
                    .task(id: showPalette) {
                        guard showPalette, let list = try? await session.api.scripts(projectId: project.id) else { return }
                        scripts = list
                    }
            } else if let loadError {
                ContentUnavailableView(L("project.openFailed"), systemImage: StatusKind.errorSymbol,
                                       description: Text(loadError))
            } else if account.isShown {
                // Opened while Flimmer switches to Work on This Mac, before the helper has signed the
                // user in: the project waits for the account, whose journal keeps its changes.
                VStack(spacing: 12) {
                    ProgressView()
                    Text(SignedInAccountWait.message)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("project.accountWait")
            } else if previousSave.isShown {
                // A window of this project closed with its last save still on its way: waited
                // for before the canvas is read. Stopp opens now; nothing is thrown away.
                VStack(spacing: 12) {
                    ProgressView()
                    Text(PreviousCanvasSaveWait.message)
                        .foregroundStyle(.secondary)
                    // action: sheets.slutaVantaPaForraSparningen
                    Button(PreviousCanvasSaveWait.stopTitle) { previousSave.stop() }
                        .help(PreviousCanvasSaveWait.stopHelp)
                        .accessibilityHint(PreviousCanvasSaveWait.stopHelp)
                        .accessibilityIdentifier("project.previousSave.stop")
                }
                .accessibilityElement(children: .contain)
            } else {
                ProgressView()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        .task(id: inspectorShown) {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { toolbarEpoch += 1 }
        }
        .navigationTitle(project.name)
        // The subtitle is ONE line in the title bar: short states only. The linked editors'
        // sentences are in the notice area, whole (`LinkedEditMessageNotice`).
        .navigationSubtitle(session?.offlineNotice ?? session?.uploadStatus ?? session?.saveError ?? session?.store.lastError ?? "")
        .alert(GLTFFile.refusalTitle, isPresented: Binding(
            get: { session?.modelRefusal != nil }, set: { if !$0 { session?.modelRefusal = nil } })) {
            // action: chrome.stangUtanAndring
            Button(L("common.ok"), role: .cancel) {}
        } message: { Text(session?.modelRefusal ?? "") }
        .task { await open() }
        // The project went to the trash while it is open here, the user was taken out of it, or
        // the server answers "not found" for it: every signal goes to the session's
        // `ProjectAccess` (block 403→404), and its `onLost` (set in `open`) closes the project with
        // a notice that says what had not been saved, after the saves on their way have landed
        // (SparkKit `ProjectAccessClose`). The event that names who trashed it goes to the browser
        // (`WorkspaceActivity`), which fills in the notice.
        .onDisappear {
            AgentController.shared.projectClosed(project.id)
            nav?.openProjectUnsaved = nil
            if nav?.openProjectAccess?.projectId == project.id { nav?.openProjectAccess = nil }
        }
    }

    @ViewBuilder
    private func content(_ session: ProjectSession) -> some View {
        switch mode {
        case .canvas:
            CanvasView(model: session.canvas, resolveURL: { app.api.resolveMediaURL($0) },
                       onOpenNode: { node in
                           if node.type == .image || node.type == .video, node.url != nil { lightboxNode = node.id }
                       },
                       menuItems: { node, point in
                CanvasContextMenu(session: session, define: { defineRequest = $0 },
                                  showVersions: { productionTool = .assetVersions($0) },
                                  showInfo: { inspector.showPromptInfo($0.id) },
                                  compare: { compareNode = $0.id },
                                  showHistory: { inspector.showHistory($0.id) }).items(for: node, at: point)
            }, onDropFiles: session.canEdit ? { files, point in session.uploadFiles(files, at: point) } : nil,
               // action: canvas.draCanvasbilderTillTidslinjen
               onDropOnTimeline: session.canEdit ? { nodes in session.createShots(from: nodes) } : nil,
               onTimelineHover: { timelineHover = $0 }, session: session, serverToneMaps: app.serverInfo?.hdrToSdr)
                .overlay {
                    ZStack {
                        PhotoshopLinkBadgesOverlay(session: session, worldToView: { session.canvas.viewPoint(fromWorld: $0) })
                        SiblingEditBadgesOverlay(session: session, worldToView: { session.canvas.viewPoint(fromWorld: $0) })
                        CanvasCommentPinsOverlay(session: session, worldToView: { session.canvas.viewPoint(fromWorld: $0) })
                    }
                }
                .overlay {
                    // Timeline strip, collaborators, tool palette, zoom control and prompt bar.
                    CanvasChrome(session: session, timelineHover: timelineHover,
                                 openSettings: nav.map { nav in { nav.settingsOpenOnKeys = true; nav.showSettings = true } })
                }
                .focusedSceneValue(\.canvasModel, session.canvas)
                .focusedSceneValue(\.promptBarModel, session.prompt)
        case .storyboard:
            StoryboardView(session: session)
        case .shotList:
            ShotListView(session: session)
        case .timeline:
            TimelineScreen(session: session)
        case .screenplay:
            ScreenplayScreen(session: session)
        case .production:
            ProductionScreen(session: session)
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ session: ProjectSession) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Icon and title for every mode when the window is wide; otherwise icons, with the
            // title kept on the current mode so it is always named.
            ModeSwitcher(mode: $mode, showsTitles: contentWidth >= ModeSwitcher.widthForTitles,
                         iconsOnly: contentWidth - (inspectorShown ? ModeSwitcher.panelAllowance : 0) < ModeSwitcher.widthForCurrentTitle)
                // In a narrow window the toolbar kept the overflow it computed while the side
                // panel was sliding in (account menu, bell and the panel button all hidden).
                // A fresh item after the animation makes it measure again.
                .id(toolbarEpoch)
        }
        // The way between the modes is the last thing to leave the toolbar.
        .visibilityPriority(.high)
        // Who is online is the first thing to go when the window gets narrow.
        // (Not in local mode: on this Mac alone nobody else is ever online.)
        if !session.api.isLocal {
            ToolbarItem {
                PresenceListButton(users: session.presence, openProject: { id in
                    guard let nav, nav.projects.contains(where: { $0.id == id }) else { return false }
                    nav.selection = id
                    return true
                }, currentProjectId: project.id)
            }
            .visibilityPriority(.low)
        }
        ToolbarItem {
            // action: chrome.visaEllerDolj
            Button(L("project.palette"), systemImage: "magnifyingglass") { showPalette.toggle() }
                .help(L("project.palette.help"))
                .accessibilityIdentifier("project.commandPalette")
        }
        ToolbarItem {
            if let activity {
                InboxButton(activity: activity, openProject: { id in
                    guard let nav, nav.projects.contains(where: { $0.id == id }) else { return false }
                    nav.selection = id
                    return true
                })
            } else {
                NotificationsButton(session: session)
            }
        }
        ToolbarItem {
            Menu {
                ProjectToolsMenuItems(context: commandContext(session), inMenuBar: false)
                // The project's own way to the trash, for its owner and the arbetsyta's
                // administrator. The browser asks first (`ProjectTrashQuestionSheet`).
                if let nav, nav.offersTrash(project) {
                    Divider()
                    // action: sheets.laggProjektetIPapperskorgen
                    Button(L("project.putInTrash"), systemImage: "trash", role: .destructive) { nav.trashRequest = project }
                        .accessibilityIdentifier("project.toolsMenu.trash")
                }
            } label: {
                Label(L("project.tools"), systemImage: "wrench.and.screwdriver")
            }
            .help(L("project.tools.help"))
            .accessibilityIdentifier("project.toolsMenu")
        }
        .visibilityPriority(.high)
        ToolbarItem {
            // action: sheets.visaEllerDoljSidopanelen
            Button(inspectorShown ? L("sidePanel.hide") : L("sidePanel.show"), systemImage: "sidebar.right") { toggleInspector() }
                .help(L("sidePanel.help"))
                .accessibilityIdentifier("project.sidePanel")
        }
        .visibilityPriority(.high)
    }

    // MARK: Commands

    /// What the menu bar and the Verktyg menu need to show and run this project's commands.
    private func commandContext(_ session: ProjectSession) -> ProjectCommandContext {
        ProjectCommandContext(session: session, mode: mode, panelOpen: inspectorShown, panel: visiblePanel, hasBrowser: nav != nil,
                              hasScript: inspector.screenplayTarget != nil,
                              run: { start(run($0, session)) }, runOn: { start(run($0, session, on: $1)) }, togglePanel: { toggle($0) })
    }

    /// The menu bar's and ⌘K's way to run a command's work: in a task of its own (the agent's
    /// `commands.run` awaits it instead, `AgentController.ProjectHandle.run`).
    private func start(_ work: CommandWork?) {
        guard let work else { return }
        Task { await work() }
    }

    /// Runs a command. Everything here is safe to repeat (it shows, never toggles), except
    /// the side-panel toggle, the comment toggle and the new note. What the command starts that
    /// lands later is returned (`CommandWork`), never started here in a task of its own, so that an
    /// agent's `commands.run` answers after it (a source test holds it).
    @discardableResult
    private func run(_ command: WorkflowCommand, _ session: ProjectSession, on subject: CommandSubject = CommandSubject()) -> CommandWork? {
        switch command {
        case .modeCanvas, .modeStoryboard, .modeShotList, .modeTimeline, .modeScreenplay, .modeProduction:
            if let m = command.mode { mode = m }
        case .panelLibrary: show(.library)
        case .panelChat: show(.chat)
        case .panelCopilot: show(.copilot)
        case .panelPrompts: show(.prompts)
        case .togglePanel: toggleInspector()
        case .commandPalette: showPalette.toggle()
        case .zoomToFit:
            // The view in front: the canvas or the timeline (an agent's commands.run comes here).
            if mode == .timeline { focusedCommands.target.timeline?.run(.zoomToFit); return nil }
            guard mode == .canvas else { return nil }
            session.canvas.zoomToFit()
        case .assetSearch: showSearch = true
        case .newStickyNote:
            guard session.canEdit else { return nil }
            mode = .canvas
            session.canvas.addStickyNote()
        case .history: showHistory = true
        case .lookDev: showLookDev = true
        case .voiceover: toolSheet = .voiceover
        case .radioPlay: toolSheet = .radioPlay
        case .animatic: toolSheet = .animatic
        case .scriptToAnimatic: toolSheet = .scriptToAnimatic
        case .screenplayRelations, .screenplayAppearances:
            nav?.requestedScreenplayLens = command == .screenplayRelations ? .relations : .appearances
            mode = .screenplay
        case .screenplaySpaceLens:
            mode = .screenplay
            inspector.requestedDramaturgKind = "space"
            inspector.show(.dramaturg)
        case .projectCost: toolSheet = .projectCost
        case .scouts: productionTool = .scouts
        case .time: productionTool = .time
        case .exportPresets: productionTool = .exportPresets
        case .promptHistory: productionTool = .promptHistory
        case .suggestions: productionTool = .suggestions
        case .changes: productionTool = .changes
        case .chainOfTitle: productionTool = .chainOfTitle
        case .comfyUI: productionTool = .comfyUI
        case .toggleComments:
            ProductionToolsState.of(session).commentPins.isVisible.toggle()
            mode = .canvas
        case .refreshComments:
            let pins = ProductionToolsState.of(session).commentPins
            return { await pins.load() }
        case .world3D: show3D = true
        case .members: showMembers = true
        case .projectSettings: showProjectSettings = true
        case .unreturnedEdits: productionTool = .unreturnedEdits
        case .exportFinalCutPackage: session.exportFinalCutPackage()
        case .workspaceSettings: nav?.showSettings = true
        case .analytics: nav?.showAnalytics = true
        case .workspaceAssets: nav?.showAssets = true
        case .newProject: nav?.showNewProject = true
        case .newProjectFromTemplate: nav?.showTemplates = true
        case .exportProjectPackage: if session.project.myRole != .viewer { nav?.packageExportRequest = session.project }
        case .importProjectPackage: nav?.packageImportRequest = true
        case .formatBold, .formatItalic, .formatUnderline:
            guard mode == .screenplay else { return nil }
            let kind: ScreenplayMark.Kind = command == .formatBold ? .bold : command == .formatItalic ? .italic : .underline
            // After the palette has closed, so the editor has the focus again.
            DispatchQueue.main.async { ScreenplayFormatAction.send(kind) }
        // Verktyg › Manus: the tool's panel beside the open script, as the script view's buttons
        // did; its Kommentarer and Versioner switches close what they opened.
        case .screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches, .screenplayStructure,
             .screenplayVersions, .screenplayComments:
            guard mode == .screenplay, let panel = ScreenplayPanel(command: command) else { return nil }
            if subject.toggles, inspector.screenplayPanel == panel { inspector.close() } else { inspector.show(panel) }
        // The shot views' own (Arkiv): in the button's scene or story, else the selected one.
        case .newShot:
            guard session.canEdit else { return nil }
            return { await session.newShotCommand(in: subject.scene) }
        case .newScene:
            guard session.canEdit, let story = ShotCommandTarget.story(subject.story, in: session.store) else { return nil }
            structureNaming = .scene(in: story)
        case .newStory:
            guard session.canEdit else { return nil }
            structureNaming = .story(among: session.store.stories)
        case .projectTrash: showProjectTrash = true
        case .exportStoryboardPDF: showStoryboardPDF = true
        default:
            // The registry's other commands are the canvas's and the timeline's (the menu bar runs them).
            break
        }
        return nil
    }

    /// Everything the palette can find: commands, other projects, scenes, shots, scripts.
    private func paletteItems(_ session: ProjectSession) -> [PaletteItem] {
        // Every command of the registry that ⌘K lists; one that cannot run now stays, dimmed,
        // with the registry's reason (post 33), instead of looking as if there were none.
        let target = commandTarget(session)
        var items = CommandID.allCases.filter { $0.spec.inPalette }.map { command in
            var item = command.paletteItem
            item.unavailable = target.availability(command).reason?.text
            return item
        }
        for other in nav?.projects ?? [] where other.id != project.id {
            items.append(PaletteItem(id: "project.\(other.id)", kind: .project, title: other.name, subtitle: L("palette.openProject"),
                                     keywords: L("palette.keywords.project").split(separator: " ").map(String.init), icon: "film.stack"))
        }
        let store = session.store
        var shots: [PaletteItem] = []
        for ref in store.scenes {
            items.append(PaletteItem(id: "scene.\(ref.id)", kind: .scene, title: ref.scene.name, subtitle: ref.story.name,
                                     keywords: [L("palette.keywords.scene")], icon: "film"))
            for shot in store.shots(in: ref.id) {
                shots.append(PaletteItem(id: "shot.\(shot.id)", kind: .shot, title: shot.name, subtitle: ref.scene.name,
                                         keywords: [shot.description, shot.dialogue].compactMap { $0 }.filter { !$0.isEmpty },
                                         icon: "rectangle.on.rectangle"))
            }
        }
        items += shots
        for script in scripts {
            items.append(PaletteItem(id: "script.\(script.id)", kind: .script, title: script.name, subtitle: L("palette.openScreenplay"),
                                     keywords: L("palette.keywords.screenplay").split(separator: " ").map(String.init), icon: "text.page"))
        }
        return items
    }

    /// This window as the registry sees it: its own project, canvas and prompt bar, and the
    /// browser's and the timeline's commands of the window in front.
    private func commandTarget(_ session: ProjectSession) -> CommandTarget {
        var target = focusedCommands.target
        target.project = commandContext(session)
        target.canvas = session.canvas
        target.prompt = session.prompt
        return target
    }

    /// Acts on a chosen palette row.
    private func perform(_ item: PaletteItem, query: String, _ session: ProjectSession) {
        let id = item.id.split(separator: ".", maxSplits: 1).last.map(String.init) ?? ""
        switch item.kind {
        case .action:
            if let command = WorkflowCommand(rawValue: id) { commandTarget(session).perform(command) }
        case .project:
            nav?.selection = id
        case .scene:
            // The current scene drives the shot strip on the canvas and where new shots go.
            session.store.selectedSceneId = id
            if ![Mode.canvas, .storyboard, .shotList].contains(mode) { mode = .storyboard }
        case .shot:
            if let shot = session.store.shot(id) { session.store.selectedSceneId = shot.sceneId }
            mode = .shotList
        case .script:
            nav?.requestedScriptId = id
            mode = .screenplay
        case .assetSearch:
            searchSeed = query
            showSearch = true
        }
    }

    private func open() async {
        // Never without its journal: the journal is the signed-in account's, so
        // with no account's id (a switch to Work on This Mac, before the helper has signed the
        // user in) the window waits for it; past 0.3 s it says "Byter till den här Macen…".
        guard let userId = await account.userId({ app.user?.id }) else { return }
        // Listed on the other side: a server's project once Flimmer works on this
        // Mac opens nothing; the window closes and the list says where it is, with the way back
        // when the app knows it can work (the server answered the list and the user was signed in).
        if let elsewhere = ProjectElsewhere.check(projectId: project.id, projectName: project.name, listedOn: nav?.projectsListedOn,
                                                  workingOn: app.api.isLocal ? .local : .server,
                                                  serverReachable: nav?.projectsFromCache == false && app.serverLeft?.reachable == true,
                                                  serverSignedIn: app.serverLeft?.signedIn == true) {
            nav?.projectIsElsewhere(elsewhere)
            return
        }
        let api = app.api
        // A window of this project that closed with its last save still on its way: that save
        // comes back first (taken, or refused and kept in the journal), then the server's canvas
        // is read, so that this window never shows the canvas from before it.
        // Past 0.3 s the window says so, with Stopp; an agent's projects.open waits too.
        let owner = DraftOwner(userId: userId, workspaceId: project.workspaceId, projectId: project.id)
        AgentController.shared.projectOpening(project.id, waits: previousSave)
        let waited = await previousSave.wait(for: CanvasJournals.shared.liveJournal(for: owner))
        AgentController.shared.projectOpening(project.id, waits: nil)
        if Task.isCancelled { return }
        let nodes: [CanvasNode]
        var openedOffline = false
        var offlineSavedAt: Date?
        do {
            let result = try await api.canvasNodesOrCached(projectId: project.id, userId: userId)
            nodes = result.value
            openedOffline = result.isOffline
            offlineSavedAt = result.savedAt
            ProjectThumbnail.remember(from: nodes, for: project.id)
        } catch {
            // "Not found" for a project an older list or a notice pointed at (block 403→404): the
            // same notice as for one lost while open, with its journal as it is (the list's banner
            // offers it), never only "Hittades inte".
            if ProjectAccess.classify(error) != .other {
                let loss = ProjectAccessLoss(projectId: project.id, projectName: project.name, reason: .unknown, unsaved: .none,
                                             keptOnThisMac: false, rescue: nil, screenplay: nil)
                AgentController.shared.projectAccessLost(loss)
                nav?.projectAccessLost(loss)
                return
            }
            loadError = UserFacingError.message(for: error)
            return
        }
        // The account changed while the canvas was read (a switch of mode began): opened again,
        // for the account there is now, so that the session's journal is that account's.
        guard app.user?.id == userId else { return await open() }
        let user = app.user
        let session = ProjectSession(
            project: project, api: api, initialNodes: nodes,
            user: .init(name: user?.name ?? "Mac", colorHex: app.cursorColorHex,
                        avatarURL: user?.avatarUrl.flatMap { api.resolveMediaURL($0)?.absoluteString }),
            userId: userId, openedOffline: openedOffline, offlineSavedAt: offlineSavedAt)
        session.userName = user?.name
        session.userId = userId
        // Stopp: what the closed window's save brings to the server from now on (after this
        // window's GET) is shown here. The journal is replayed as usual (`session.run`).
        if waited == .stopped {
            previousSave.afterStop { [weak canvas = session.canvas] taken in
                canvas?.adoptLanded(upserts: taken.upserts, removals: taken.removals)
            }
        }
        self.session = session
        // Visa in "N ändringar hann sparas innan du slängde": what the server took is selected.
        if CanvasDiscardReveal.shared.take(projectId: project.id, in: session.canvas) { mode = .canvas }
        nav?.openProjectUnsaved = { [weak session] in session?.unsavedWork ?? .none }
        // The access went (block 403→404): the close in its order, then the notice, the list read
        // again, the agent told, the offline copy gone. A later signal only refines the notice.
        let projectId = project.id
        session.access.onLost = { [weak session, weak nav] reason in
            guard let session else { return }
            Task { @MainActor in
                let loss = await ProjectAccessClose.close(session, reason: reason)
                await session.removeOfflineCopy()
                AgentController.shared.projectAccessLost(loss)
                nav?.projectAccessLost(loss)
            }
        }
        session.access.onRefined = { [weak nav] reason in
            nav?.refineAccessNotice(projectId, reason)
            AgentController.shared.projectAccessRefined(projectId, reason)
        }
        // The list read again without the project, the trash event: reported to this session.
        nav?.openProjectAccess = (projectId, { [weak session] signal in session?.reportAccess(signal) })
        // Every switch away from this project in this window goes through its question.
        nav?.gate.openGuard = session.closeGuard
        // The local agent API acts on this project through the same commands as the menus.
        AgentController.shared.projectOpened(.init(projectId: project.id, session: session,
                                                   mode: { mode }, hasScript: { inspector.screenplayTarget != nil },
                                                   run: { await run($0, session)?() }))
        await session.run()
    }
}

struct CollaboratorBadges: View {
    let model: CanvasModel

    var body: some View {
        HStack(spacing: -6) {
            ForEach(model.collaborators) { c in
                Text(initials(c.name))
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color(nsColor: NSColor(hex: c.colorHex) ?? .systemPink)))
                    .overlay(Circle().stroke(.background, lineWidth: 2))
                    .help(c.name)
                    .accessibilityLabel(c.name)
            }
        }
    }

    private func initials(_ name: String) -> String {
        // Skip words like "(web)" so "Alice (web)" → "A", "Sara Lind" → "SL".
        name.split(separator: " ").compactMap { $0.first(where: \.isLetter) == $0.first ? $0.first : nil }
            .prefix(2).map(String.init).joined().uppercased()
    }
}

/// Workspace members online right now, as initials; hover for name and location.
struct PresenceAvatars: View {
    let users: [PresenceUser]

    var body: some View {
        let online = users.filter { $0.status != "offline" }
        HStack(spacing: -6) {
            ForEach(online.prefix(5)) { user in
                Text(initials(user.userName))
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(color(for: user.userId)))
                    .overlay(alignment: .bottomTrailing) {
                        PresenceDot(status: user.status == "idle" ? "idle" : "online", size: 7)
                            .background(Circle().fill(.background).padding(-1))
                    }
                    .help(Self.help(for: user))
            }
            if online.count > 5 {
                Text("+\(online.count - 5)").font(.caption2).padding(.leading, 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(online.isEmpty ? L("presence.nobody") : L("presence.online", count: online.count, Localization.list(online.map(\.userName))))
    }

    /// The name, where the person is, and whether they are idle: one whole sentence per case.
    static func help(for user: PresenceUser) -> String {
        let idle = user.status == "idle"
        guard let page = user.currentPageLabel else { return idle ? L("presence.help.idle", user.userName) : user.userName }
        return idle ? L("presence.help.pageIdle", user.userName, page) : L("presence.help.page", user.userName, page)
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").compactMap { $0.first(where: \.isLetter) == $0.first ? $0.first : nil }
            .prefix(2).map(String.init).joined().uppercased()
    }

    private func color(for id: String) -> Color {
        let palette: [Color] = [.red, .cyan, .teal, .blue, .purple, .pink, .indigo, .mint] // status:ok identity: a person's avatar colour
        return palette[abs(id.hashValue) % palette.count]
    }
}

/// The six project modes in the toolbar: icon and title when there is room, otherwise icons
/// with the title on the current mode. Every button is named for VoiceOver and has a tooltip
/// with its shortcut (the shortcuts themselves belong to the Visa menu).
struct ModeSwitcher: View {
    @Binding var mode: ProjectScreen.Mode
    let showsTitles: Bool
    /// Icons only, also for the current mode: for a narrow window with the side panel open.
    var iconsOnly = false

    /// Content width from which all six titles fit beside the other toolbar items.
    static let widthForTitles: CGFloat = 1120
    /// Below this width (beside the side panel) not even the current mode's title fits.
    static let widthForCurrentTitle: CGFloat = 640
    /// Room the side panel takes from the toolbar when it is open.
    static let panelAllowance: CGFloat = 320

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ProjectScreen.Mode.allCases) { m in
                let selected = m == mode
                // action: sheets.bytLageIVerktygsfaltet
                Button { mode = m } label: {
                    HStack(spacing: 5) {
                        Image(systemName: m.icon).frame(width: 20).accessibilityHidden(true)
                        if !iconsOnly, showsTitles || selected { Text(m.title).lineLimit(1).fixedSize() }
                    }
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .padding(.horizontal, iconsOnly ? 6 : 9)
                    .frame(height: 26)
                    .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .background(selected ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(WorkflowCommand.mode(m).shortcutLabel.map { "\(m.title) (\($0))" } ?? m.title)
                .accessibilityLabel(m.title)
                .accessibilityValue(selected ? L("common.selected") : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("project.mode.\(m.rawValue)")
            }
        }
        .padding(.horizontal, 4)
        .animation(.snappy(duration: 0.18), value: mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("projectMode.picker"))
        .accessibilityIdentifier("project.modePicker")
    }
}


/// A shot length from the inspector or the shot list refused for a locked track: "Lås upp
/// spåret och ändra" (one undo step that locks again on ⌘Z), and other failures.
private struct ShotLengthUnlockDialog: ViewModifier {
    @Bindable var editor: ShotLengthEditor
    let undoManager: UndoManager?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(editor.offer.map { LinkedAudio.unlockOfferTitle($0.tracks, for: .length) } ?? "", isPresented: Binding(
                get: { editor.offer != nil }, set: { if !$0 { editor.offer = nil } }), presenting: editor.offer) { offer in
                // action: sheets.lasUppSparetOchAndra
                Button(LinkedAudio.unlockOfferButton(offer.tracks, for: .length)) {
                    Task { await editor.accept(offer, undoManager: undoManager) }
                }
                .accessibilityIdentifier("shotLength.unlockAndChange")
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) {}
            } message: { offer in
                Text(LinkedAudio.unlockOfferMessage(offer.tracks, for: .length))
            }
            .alert(L("project.lengthFailed"), isPresented: Binding(
                get: { editor.lastError != nil }, set: { if !$0 { editor.lastError = nil } })) {
                // action: chrome.stangUtanAndring
                Button(L("common.ok"), role: .cancel) {}
            } message: { Text(editor.lastError ?? "") }
    }
}

/// "Lås upp spåret och flytta" / "Lås upp spåret och ändra" for a shot move or a length change
/// from the timeline that was refused because audio linked to it is in a locked track
/// (`ShotEditor.offer`): one undo step that unlocks, moves and (on ⌘Z) moves back and locks again.
struct ShotMoveUnlockDialog: ViewModifier {
    let editor: ShotEditor
    let undoManager: UndoManager?

    func body(content: Content) -> some View {
        let offer = editor.offer
        content.confirmationDialog(offer.map { LinkedAudio.unlockOfferTitle($0.tracks, for: $0.move.change) } ?? "", isPresented: Binding(
            get: { editor.offer != nil }, set: { if !$0 { editor.offer = nil } }), presenting: offer) { offer in
            // action: sheets.lasUppSparetOchAndra
            Button(LinkedAudio.unlockOfferButton(offer.tracks, for: offer.move.change)) {
                Task { await editor.accept(offer, undoManager: undoManager) }
            }
            .accessibilityIdentifier(offer.move.change == .length ? "timeline.unlockAndChange" : "timeline.unlockAndMove")
            // action: chrome.stangUtanAndring
            Button(L("common.cancel"), role: .cancel) { editor.offer = nil }
        } message: { offer in
            Text(LinkedAudio.unlockOfferMessage(offer.tracks, for: offer.move.change))
        }
    }
}

/// The window's reloads of the prompt bar's models and the prices, in every
/// mode: a change made while another mode showed left the models as they were when these sat on
/// the canvas branch only.
private struct ModelReloadHooks: ViewModifier {
    let session: ProjectSession
    let settingsShowing: Bool
    let localRestarting: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: settingsShowing) { _, showing in
                // Keys and default models may have changed in the settings sheet.
                guard !showing else { return }
                Task { await session.reloadModelsAndPrices() }
            }
            .onChange(of: localRestarting) { _, restarting in
                // The helper is back, perhaps with new keys: the models it offers follow its keys.
                guard !restarting else { return }
                Task { await session.reloadModelsAndPrices() }
            }
    }
}
