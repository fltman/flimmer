import SwiftUI
import SparkKit

/// Sidebar with workspace picker and projects; detail shows the selected project, or the
/// start page when none is open.
struct ProjectBrowserView: View {
    /// A row in the sidebar: the start page or a project.
    private enum SidebarItem: Hashable {
        case start
        case project(Project.ID)
    }

    @Environment(AppSession.self) private var session
    @State private var workspaces: [Workspace] = []
    @State private var workspaceId: String?
    /// Counts up when a switch of workspace was cancelled at the open project's question.
    @State private var workspacePickerEpoch = 0
    /// Drafts saved on this Mac are asked about before the sign-out.
    @State private var signOut = SignOutFlow()
    /// Projects, selection and the sheets the open project can also ask for (palette, menu bar).
    @State private var nav = WorkflowNavigation()
    @State private var error: String?
    /// Set while the project list comes from the offline cache.
    @State private var offlineNotice: String?
    /// Canvas changes waiting on this Mac for projects of this workspace that the server no
    /// longer has for the user (SparkKit `CanvasJournals.orphans`), and the one shown.
    @State private var orphanedJournals: [CanvasJournalOrphan] = []
    /// Screenplay text waiting for projects the server no longer has.
    @State private var orphanedScripts: [ScriptJournalOrphan] = []
    @State private var rescuing: CanvasJournalOrphan?
    /// Work on This Mac: the helper migrated the database at this start, said once.
    @State private var migrationLine: String?
    @State private var filter = ""
    /// The project list of the current workspace has been loaded at least once.
    @State private var loaded = false
    /// Whether the workspace has an API key of its own; nil until known (or when it can't be read).
    @State private var hasAPIKey: Bool?
    @State private var renaming: Project?
    /// The project whose list of missing originals is shown (`MissingMediaSheet`).
    @State private var missingMediaProject: Project?
    /// Notifications and unread chat of the current arbetsyta (live while the app runs).
    @State private var activity: WorkspaceActivity?
    /// Totals and latest activity for the start page.
    @State private var stats: AnalyticsOverview?
    @State private var recentActivity: [ActivityEntry] = []
    /// The workspace to come back to at launch.
    @AppStorage("lastWorkspaceId") private var lastWorkspaceId = ""
    /// Recently opened projects in this workspace, most recent first (saved per workspace).
    @State private var recents = RecentList(capacity: Self.recentCapacity)
    /// The "Senaste" shortcuts as they were when the list loaded, so they don't reorder while you click around.
    @State private var recentSnapshot = RecentList(capacity: Self.recentCapacity)

    private static let recentCapacity = 12
    private static func recentsKey(_ workspaceId: String) -> String { "recentProjects.\(workspaceId)" }

    private var projects: [Project] { nav.projects }
    private var workspace: Workspace? { workspaces.first { $0.id == workspaceId } }
    /// The start page's order: opened here most recently first, then the rest by last change.
    private var startProjects: [Project] {
        let split = recents.partition(projects, limit: Self.recentCapacity)
        return split.recent + split.rest.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        @Bindable var nav = nav
        let filtered = filter.isEmpty ? projects : projects.filter { $0.name.localizedStandardContains(filter) }
        // "Senaste" only earns its place when the list is long enough to scan. Its rows are
        // shortcuts: the full list below keeps every project in a fixed place, so nothing
        // moves when a project becomes recent.
        let recent = filter.isEmpty && projects.count > 5 ? recentSnapshot.partition(projects, limit: 3).recent : []
        return NavigationSplitView {
            // Start is selected whenever no project is; clicking it (or deselecting) closes the project.
            List(selection: Binding<SidebarItem?>(
                get: { nav.selection.map(SidebarItem.project) ?? .start },
                set: { if case .project(let id) = $0 { nav.selection = id } else { nav.selection = nil } })) {
                // Sidebar icons take the system accent; an icon on the sidebar wants the text
                // orange (`sparkAccent`). The icon is also coloured itself: a SELECTED row draws a
                // tinted icon in the user's own accent when they picked one.
                Label { Text(L("browser.start")) } icon: { Image(systemName: "house").foregroundStyle(Color.sparkAccent) }
                    .listItemTint(.fixed(Color.sparkAccent))
                    .tag(SidebarItem.start)
                    .accessibilityIdentifier("browser.start")
                if !recent.isEmpty {
                    Section(L("browser.recent")) {
                        ForEach(recent) { project in
                            // action: sheets.oppnaProjekt
                            Button { nav.selection = project.id } label: {
                                Label { Text(project.name) } icon: { Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.sparkAccent) }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .listItemTint(.fixed(Color.sparkAccent))
                            .selectionDisabled()
                            .accessibilityLabel(L("browser.recent.spoken", project.name))
                            .accessibilityHint(L("browser.recent.hint"))
                        }
                    }
                }
                Section(recent.isEmpty ? L("browser.projects") : L("browser.allProjects")) {
                    // action: sheets.oppnaProjekt
                    ForEach(filtered) { row($0) }
                    // The start page has the welcome and the buttons; the list only says why it is empty.
                    if projects.isEmpty, loaded, error == nil {
                        Text(L("browser.empty")).foregroundStyle(.secondary).selectionDisabled()
                    } else if filtered.isEmpty, !filter.isEmpty {
                        Text(L("browser.noMatch", filter)).foregroundStyle(.secondary).selectionDisabled()
                    }
                }
            }
            // action: sheets.filtreraForsokIgen
            .searchable(text: $filter, placement: .sidebar, prompt: L("browser.filter"))
            .searchFieldAccessibilityLabel(L("browser.filter"), prompt: L("browser.filter"))
            .safeAreaInset(edge: .top) {
                if workspaces.count > 1 {
                    // Another workspace ends the open project: its question first.
                    // After Avbryt the picker is drawn again with the workspace it had.
                    // action: sheets.bytArbetsyta
                    Picker(L("common.workspace"), selection: Binding(get: { workspaceId }, set: { new in
                        guard new != workspaceId else { return }
                        nav.gate.leave(then: { workspaceId = new }, stay: { workspacePickerEpoch += 1 })
                    })) {
                        ForEach(workspaces) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .id(workspacePickerEpoch)
                    .labelsHidden()
                    .padding(.horizontal, 10)
                }
            }
            .safeAreaInset(edge: .top) {
                if let migrationLine {
                    HStack(alignment: .top, spacing: 6) {
                        StatusLabel(.info, migrationLine)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("browser.localMigration.text")
                        Spacer(minLength: 4)
                        NoticeCloseButton(help: L("common.close"), spoken: L("localMigration.close.spoken"),
                                          identifier: "browser.localMigration.dismiss") { self.migrationLine = nil }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("browser.localMigration")
                }
            }
            .safeAreaInset(edge: .top) {
                CanvasJournalRescueBanner(orphans: orphanedJournals) { rescuing = $0 }
                    .font(.caption)
            }
            .safeAreaInset(edge: .top) {
                // A project on the other side after a switch of mode: where it is,
                // and the app's own switch back when that can work.
                if let elsewhere = nav.elsewhere {
                    // action: sheets.projektlistanBytTillbaka
                    ProjectElsewhereBanner(notice: elsewhere) {
                        nav.elsewhere = nil
                        Task { await session.switchMode(to: elsewhere.side) }
                    }
                    .font(.caption)
                }
            }
            .safeAreaInset(edge: .top) {
                if let offlineNotice {
                    StatusLabel(.warning, offlineNotice, symbol: "wifi.slash")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            .toolbar {
                // A button and a menu side by side, not a menu with a primary action: SwiftUI
                // gives the arrow half of that split button no accessibility name.
                ToolbarItem {
                    ControlGroup {
                        // action: sheets.nyttProjekt
                        Button {
                            nav.showNewProject = true
                        } label: {
                            Label(L("project.new"), systemImage: "plus")
                        }
                        .help(L("browser.new.help"))
                        .accessibilityIdentifier("browser.newProject")
                        Menu {
                            Group {
                                // action: sheets.nyttProjekt
                                Button(L("browser.new.empty"), systemImage: "plus") { nav.showNewProject = true }
                                // action: sheets.nyttProjektFranMall
                                Button(L("browser.new.fromTemplate"), systemImage: "rectangle.stack.badge.plus") { nav.showTemplates = true }
                                    .accessibilityIdentifier("browser.newProject.fromTemplate")
                            }
                            .labelStyle(.titleAndIcon)
                        } label: {
                            Label(L("browser.new.more"), systemImage: "chevron.down")
                        }
                        .menuIndicator(.hidden)
                        .help(L("browser.new.more.help"))
                        .accessibilityIdentifier("browser.newProjectMenu")
                    }
                    .labelStyle(.iconOnly)
                    // A reader of the workspace cannot create a project (the server refuses it).
                    .disabled(workspaceId == nil || !canCreateProjects)
                    .help(canCreateProjects ? "" : L("browser.new.readerHelp"))
                }
                .visibilityPriority(.high)
            }
        } detail: {
            if let project = projects.first(where: { $0.id == nav.selection }) {
                ProjectScreen(project: project)
                    // Made again after Visa in "N ändringar hann sparas innan du slängde" (block
                    // discard): Släng let its journal go, and a fresh session reads the canvas.
                    .id("\(project.id)\n\(CanvasDiscardReveal.shared.reopens)")
                    .environment(nav)
                    .environment(activity)
            } else if let error {
                ContentUnavailableView {
                    Label(L("browser.loadFailed"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    // action: sheets.filtreraForsokIgen
                    Button(L("common.retry")) { Task { await loadWorkspaces(); await loadProjects() } }
                }
            } else if !loaded {
                ProgressView()
            } else {
                StartPage(userName: session.user?.name, workspaceName: workspace?.name,
                          projects: startProjects,
                          offlineNotice: offlineNotice,
                          // On this Mac the keys are Flimmer's own (the Keychain), not the workspace's.
                          hasAPIKey: ProviderKeyGate.shared.stored.map { !$0.isEmpty } ?? hasAPIKey,
                          resolveURL: { session.api.resolveMediaURL($0) },
                          open: { nav.selection = $0.id },
                          rename: { renaming = $0 },
                          newProject: { nav.showNewProject = true },
                          fromTemplate: { nav.showTemplates = true },
                          openAPIKeys: { nav.settingsOpenOnKeys = true; nav.showSettings = true },
                          offer: WorkspaceAccess.startOffer(role: workspace?.role),
                          stats: stats, recentActivity: recentActivity)
                    .navigationTitle(workspace?.name ?? "Flimmer") // i18n:ok the product name
            }
        }
        .toolbar {
            // An open project has its own bell in its toolbar.
            if nav.selection == nil, let activity {
                ToolbarItem(placement: .primaryAction) {
                    InboxButton(activity: activity, openProject: openProject)
                }
            }
            ToolbarItem(placement: .navigation) {
                Menu {
                    Group {
                        // Local mode has no account: no e-mail to show and nothing to sign out of.
                        Section(session.isLocal ? AppMode.local.title : session.user?.email ?? L("common.account")) {
                            SettingsLink { Label(L("common.settings"), systemImage: "gearshape") }
                        }
                        // Each item is disabled by itself and carries its own identifier. (The
                        // section used to be disabled as a whole, and the trash item's identifier
                        // never reached the accessibility tree: pass 4, 17 November 2026.)
                        Section(workspace?.name ?? L("common.workspace")) {
                            // action: sheets.arbetsytansInstallningarAnalysTillgangar
                            Button(WorkflowCommand.workspaceSettings.title, systemImage: WorkflowCommand.workspaceSettings.icon) {
                                nav.showSettings = true
                            }
                            .disabled(workspaceId == nil)
                            .accessibilityIdentifier("browser.workspaceSettings")
                            // action: sheets.arbetsytansInstallningarAnalysTillgangar
                            Button(WorkflowCommand.analytics.title, systemImage: WorkflowCommand.analytics.icon) {
                                nav.showAnalytics = true
                            }
                            .disabled(workspaceId == nil)
                            .accessibilityIdentifier("browser.workspaceAnalytics")
                            // action: sheets.arbetsytansInstallningarAnalysTillgangar
                            Button(WorkflowCommand.workspaceAssets.title, systemImage: WorkflowCommand.workspaceAssets.icon) {
                                nav.showAssets = true
                            }
                            .disabled(workspaceId == nil)
                            .accessibilityIdentifier("browser.workspaceAssets")
                            // The arbetsyta's trash of projects: what the user owns there, or all of it for an administrator.
                            if nav.serverHasProjectTrash {
                                workspaceTrashItem
                            }
                        }
                        if !session.isLocal {
                            Divider()
                            // action: sheets.loggaUt
                            Button(L("browser.signOut"), systemImage: "rectangle.portrait.and.arrow.right") { signOut.start(session) }
                        }
                    }
                    .labelStyle(.titleAndIcon)
                } label: {
                    Label(session.user?.name ?? L("common.account"), systemImage: "person.crop.circle")
                }
                .help(L("browser.account.help"))
                .accessibilityLabel(L("browser.account.spoken", session.user?.name ?? L("browser.account.notSignedIn")))
                .accessibilityIdentifier("browser.accountMenu")
            }
        }
        // The menu bar (SparkCommands) runs these and owns their shortcuts.
        .focusedSceneValue(\.browserCommands, BrowserCommandContext(hasWorkspace: workspaceId != nil, canCreateProjects: canCreateProjects,
                                                                    canExportSelection: selectedProject.map { $0.myRole != .viewer } ?? false, run: run))
        // Exportera projekt… and Importera projekt…, and a package opened from Finder.
        .projectPackages(nav: nav, session: session, workspace: workspace, canCreateProjects: canCreateProjects) {
            await loadProjects(reopenLast: false)
        }
        // A project restored from the trash notice: in the list again.
        .onChange(of: nav.projectListChanged) { Task { await loadProjects(reopenLast: false) } }
        .appSheet(isPresented: $nav.showNewProject) {
            NewProjectSheet(workspaceName: workspaces.count > 1 ? workspace?.name : nil) { name, description in
                guard let workspaceId else { return }
                let project = try await session.api.createProject(in: workspaceId, name: name, description: description)
                nav.projects.insert(project, at: 0)
                nav.selection = project.id
            }
        }
        .appSheet(item: $missingMediaProject) { project in
            MissingMediaSheet(api: session.api, projectId: project.id, projectName: project.name) { report in
                // The sheet has the newest answer: the list's number and the open project's marks follow it.
                if let index = nav.projects.firstIndex(where: { $0.id == project.id }) { nav.projects[index].missingMediaCount = report.total }
                MissingMediaNews.post(report, projectId: project.id)
            }
        }
        .appSheet(isPresented: $nav.showTemplates) {
            if let workspaceId {
                TemplateGallerySheet(api: session.api, workspaceId: workspaceId) { project in
                    nav.projects.insert(project, at: 0)
                    nav.selection = project.id
                }
            }
        }
        .appSheet(isPresented: $nav.showSettings, onDismiss: { nav.settingsOpenOnKeys = false; Task { await loadWorkspaces(); await loadKeyState() } }) {
            if let workspace { WorkspaceSettingsSheet(workspace: workspace, initialTab: nav.settingsOpenOnKeys ? .keys : .general) }
        }
        .appSheet(isPresented: $nav.showAnalytics) {
            if let workspace { AnalyticsView(workspace: workspace) }
        }
        .appSheet(isPresented: $nav.showAssets) {
            if let workspace {
                WorkspaceAssetsView(workspace: workspace, projects: projects, revision: activity?.assetsRevision ?? 0,
                                    openProject: { nav.showAssets = false; nav.selection = $0 })
            }
        }
        .appSheet(item: $renaming) { project in
            RenameProjectSheet(project: project) { name in
                try await rename(project, to: name)
            }
        }
        // A project went to the trash or came back, by this user or someone else: the list
        // follows, and an open project is closed with a notice (never silently).
        .onChange(of: activity?.projectTrash?.revision) { _, _ in
            guard let change = activity?.projectTrash?.change else { return }
            if change.restored {
                Task { await loadProjects(reopenLast: false) }
            } else {
                nav.projectTrashed(change, myUserId: session.user?.id)
            }
        }
        .onChange(of: activity?.reconnects) { _, _ in Task { await loadProjects(reopenLast: false) } }
        .appSheet(item: $nav.trashedNotice) { ProjectTrashedSheet(notice: $0) }
        // The project closed with its notice: what it kept on this Mac is offered here.
        .onChange(of: nav.trashedNotice == nil) { _, closed in if closed { findOrphanedJournals(in: nav.projects) } }
        // Spara som nytt projekt, Exportera… or Avbryt for what waits for a project the server no longer has.
        .appSheet(item: $rescuing, onDismiss: { findOrphanedJournals(in: nav.projects) }) { orphan in
            CanvasJournalRescueSheet(orphan: orphan, scripts: orphanedScripts.filter { $0.key.project == orphan.owner },
                                     api: session.api, userId: session.user?.id) { made in
                nav.projects.insert(made, at: 0)
                nav.selection = made.id
            }
        }
        .appSheet(item: $nav.trashRequest) { project in
            ProjectTrashQuestionSheet(project: project, api: session.api) { trashed in
                // At once, without waiting for the server's event: out of the list, and if it is
                // the open project it is closed with the notice ("Du lade projektet …").
                nav.projectTrashed(ProjectTrashChange(projectId: trashed.id, name: trashed.name, byUserId: session.user?.id ?? "",
                                                      byName: session.user?.name ?? ""), myUserId: session.user?.id)
            }
        }
        .appSheet(isPresented: $nav.showWorkspaceTrash) {
            if let workspace {
                WorkspaceTrashSheet(workspace: workspace, api: session.api) { Task { await loadProjects(reopenLast: false) } }
            }
        }
        .onChange(of: workspace?.role, initial: true) { _, role in nav.workspaceRole = role }
        .task(id: workspaceId) {
            // Whether this server has the trash for projects: an older one answers 404 to the delete.
            nav.serverHasProjectTrash = (try? await session.api.account())?.server?.projectTrash == true
        }
        .onChange(of: nav.selection) { _, new in
            remember(new)
            // Another project opened: the line about the one on the other side has done its work.
            if new != nil { nav.elsewhere = nil }
        }
        // Visa in "N ändringar hann sparas innan du slängde": that project, in its workspace.
        .onChange(of: CanvasDiscardReveal.shared.request?.id) { revealDiscardLanded() }
        // The local agent API lists and opens projects through this browser.
        .onAppear {
            // `reload`: an agent's import is done once the list has been read again.
            AgentController.shared.browserAppeared(.init(nav: nav, workspace: { workspace }, run: run,
                                                         reload: { await loadProjects(reopenLast: false) }))
        }
        .onDisappear { AgentController.shared.browserDisappeared(nav) }
        .task { await loadWorkspaces() }
        // A switch of mode: the lists are read again from the new side, never shown from the old
        // one in between, and what pointed at the old side closes. On the API's
        // side changing, never on a timer.
        .onChange(of: session.api.isLocal) {
            if followSide().switched { Task { await loadWorkspaces() } }
        }
        // Once: "Databasen uppdaterades till version 12. En kopia från före uppdateringen finns i Säkerhetskopior."
        .task {
            guard session.isLocal, let status = try? await session.api.localStatus() else { return }
            migrationLine = LocalMigration.lineOnce(status.migration)
        }
        // An invite link was just used (`InviteSheet`): the list again, and the workspace it joined.
        .onChange(of: session.joinedWorkspaceId, initial: true) { _, joined in
            guard let joined else { return }
            Task {
                await loadWorkspaces()
                // The workspace the invite joined opens through the open project's question (fix
                // block 1b); after Avbryt the user stays where they were, and it is in the picker.
                if workspaces.contains(where: { $0.id == joined }), joined != workspaceId {
                    nav.gate.leave(then: { workspaceId = joined })
                }
                session.joinedWorkspaceShown()
            }
        }
        .task(id: workspaceId) { loaded = false; hasAPIKey = nil; await loadProjects(); await loadKeyState() }
        .task(id: workspaceId) {
            stats = nil; recentActivity = []
            guard let workspaceId else { return }
            async let o = try? session.api.analyticsOverview(workspaceId: workspaceId)
            async let a = try? session.api.activity(workspaceId: workspaceId, limit: 6)
            let (overview, log) = await (o, a)
            guard workspaceId == self.workspaceId else { return }
            stats = overview
            recentActivity = log?.data ?? []
        }
        .task(id: workspaceId) {
            guard let workspaceId else { activity = nil; return }
            let live = WorkspaceActivity(api: session.api, workspaceId: workspaceId, userId: session.user?.id)
            activity = live
            await withTaskCancellationHandler { await live.run() } onCancel: { Task { @MainActor in live.stop() } }
        }
        .signOutDraftsQuestion(signOut, session: session)
    }

    /// False for a reader of the workspace: no "Nytt projekt" anywhere (`WorkspaceAccess`).
    private var canCreateProjects: Bool { WorkspaceAccess.canCreateProjects(role: workspace?.role) }
    /// The project shown in the detail column.
    private var selectedProject: Project? { nav.projects.first { $0.id == nav.selection } }

    /// Opens a project of this arbetsyta (from a notification); false if it isn't in the list.
    private func openProject(_ id: String) -> Bool {
        guard projects.contains(where: { $0.id == id }) else { return false }
        nav.selection = id
        return true
    }

    /// Workspace-level commands from the menu bar.
    private func run(_ command: WorkflowCommand) {
        guard workspaceId != nil else { return }
        switch command {
        case .newProject: if canCreateProjects { nav.showNewProject = true }
        case .newProjectFromTemplate: if canCreateProjects { nav.showTemplates = true }
        case .exportProjectPackage: if let project = selectedProject, project.myRole != .viewer { nav.packageExportRequest = project }
        case .importProjectPackage: nav.packageImportRequest = true
        case .workspaceSettings: nav.showSettings = true
        case .analytics: nav.showAnalytics = true
        case .workspaceAssets: nav.showAssets = true
        default: break
        }
    }

    /// "Papperskorgen…" in the account menu. A view of its own, so that its identifier
    /// (`browser.workspaceTrash`) sits on the item itself and not on a branch of the menu.
    private var workspaceTrashItem: some View {
        // action: sheets.papperskorgen
        Button(L("browser.trash"), systemImage: "trash") { nav.showWorkspaceTrash = true }
            .disabled(workspaceId == nil)
            .accessibilityIdentifier("browser.workspaceTrash")
    }

    private func row(_ project: Project) -> some View {
        let unread = activity?.unreadChat.count(for: project.id) ?? 0
        // Originals the server no longer has: a small mark with the count, which opens the list.
        let gone = MissingMediaText.mark(project.missingMediaCount)
        return Label {
            HStack(spacing: 6) {
                // The name keeps its room beside the mark; cut in the middle when it must be
                // (the start and the end tell projects apart), and whole in the row's help.
                Text(project.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if let gone {
                    // action: sheets.saknadeFiler
                    Button { missingMediaProject = project } label: {
                        StatusLabel(.warning, "\(project.missingMediaCount ?? 0)")
                            .font(.caption)
                            .minimumHitTarget()
                    }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help(L("browser.missing.help", gone))
                    .accessibilityLabel(L("browser.missing.spoken", MissingMediaText.spoken(project.missingMediaCount) ?? gone))
                    .accessibilityIdentifier("project.missingMedia.\(project.id)")
                }
            }
        } icon: {
            Image(systemName: "film.stack").foregroundStyle(Color.sparkAccent)
        }
            .listItemTint(.fixed(Color.sparkAccent))
            .badge(unread > 0 ? Text("\(unread)").foregroundStyle(Color.sparkAccent) : project.myRole == .viewer ? Text(L("project.role.viewer")) : nil)
            .help(unread > 0 ? L("projects.unreadInTeamChat", count: unread, project.name) : project.name)
            .tag(SidebarItem.project(project.id))
            .contextMenu {
                // action: sheets.oppnaProjekt
                Button(L("common.open"), systemImage: "arrow.up.forward.square") { nav.selection = project.id }
                // action: sheets.bytNamnPaProjekt
                Button(L("common.rename"), systemImage: "pencil") { renaming = project }
                    .disabled(project.myRole == .viewer)
                // Owners and editors export; a reader cannot.
                // action: sheets.exporteraProjektpaket
                Button(WorkflowCommand.exportProjectPackage.title, systemImage: WorkflowCommand.exportProjectPackage.icon) {
                    nav.packageExportRequest = project
                }
                .disabled(project.myRole == .viewer)
                .accessibilityIdentifier("project.exportPackage.\(project.id)")
                if gone != nil {
                    // action: sheets.saknadeFiler
                    Button(L("browser.missingFiles"), systemImage: StatusKind.warningSymbol) { missingMediaProject = project }
                }
                // Only the project's owner and the arbetsyta's administrator see it (the server
                // refuses everyone else), and only against a server that has the trash.
                if nav.offersTrash(project) {
                    Divider()
                    // action: sheets.laggProjektetIPapperskorgen
                    Button(L("browser.putInTrash"), systemImage: "trash", role: .destructive) { nav.trashRequest = project }
                        .accessibilityIdentifier("project.trash.\(project.id)")
                }
            }
    }

    private func rename(_ project: Project, to name: String) async throws {
        struct Body: Encodable { let name: String }
        let _: JSONValue = try await session.api.patch("/api/projects/\(project.id)", Body(name: name))
        if let index = nav.projects.firstIndex(where: { $0.id == project.id }) {
            nav.projects[index].name = name
        }
    }

    private func loadWorkspaces() async {
        // Read for the side the API works on now; dropped if the side changes meanwhile.
        let readFor = followSide().side
        do {
            let read = try await session.api.workspaces()
            guard nav.list.isCurrent(readFor) else { return }
            workspaces = read
            // Without an arbetsyta there is nothing more to wait for: show the start page.
            if workspaces.isEmpty { loaded = true }
            // Come back to the workspace used last, if it still exists.
            if workspaceId == nil {
                workspaceId = workspaces.first { $0.id == lastWorkspaceId }?.id ?? workspaces.first?.id
            }
        } catch {
            guard nav.list.isCurrent(readFor) else { return }
            self.error = UserFacingError.message(for: error)
        }
    }

    /// The side the API works on now, followed by the list (SparkKit `SideProjectList`, block
    /// export B4). When it changed: the selection from the old side closes (with B3's line when it
    /// was the project opening), its sheets close, nothing of its lists is shown, and they are
    /// read again from the new side (by the caller: `switched`). Returns the side, for a read that
    /// begins now.
    @discardableResult
    private func followSide() -> (side: AppMode, switched: Bool) {
        let side: AppMode = session.api.isLocal ? .local : .server
        guard let change = nav.list.follow(side: side, selection: nav.selection,
                                           serverReachable: session.serverLeft?.reachable == true,
                                           serverSignedIn: session.serverLeft?.signedIn == true) else { return (side, false) }
        if let elsewhere = change.elsewhere {
            nav.projectIsElsewhere(elsewhere)
        } else if change.closes != nil {
            nav.gate.force(nil)
        }
        nav.closeSheetsOfTheOldSide()
        renaming = nil
        missingMediaProject = nil
        rescuing = nil
        orphanedJournals = []
        offlineNotice = nil
        error = nil
        stats = nil
        recentActivity = []
        workspaces = []
        loaded = false
        workspaceId = nil
        return (side, true)
    }

    /// `reopenLast`: false for a reload while the app is in use, where nothing may open or close
    /// by itself, except that an OPEN project that is no longer in the list is closed with a
    /// notice (it went to the trash while the event socket was down).
    private func loadProjects(reopenLast: Bool = true) async {
        guard let workspaceId else { return }
        // Another workspace's list is not this one's: until it is read, the agent API says "loading".
        if workspaceId != lastWorkspaceId { nav.projectsLoaded = false }
        // Where the list comes from: a project from it opens only on that side.
        // Read for the side the API works on now; dropped if the side changes meanwhile (B4).
        let (readFor, switched) = followSide()
        if switched {
            // This workspace was the old side's: the new side's are read first.
            Task { await loadWorkspaces() }
            return
        }
        do {
            let result = try await session.api.projectsOrCached(in: workspaceId, userId: session.user?.id)
            let list = result.value
            guard workspaceId == self.workspaceId, nav.list.isCurrent(readFor) else { return }
            offlineNotice = result.isOffline ? OfflineState.notice : nil
            lastWorkspaceId = workspaceId
            recents = RecentList(encoded: UserDefaults.standard.string(forKey: Self.recentsKey(workspaceId)) ?? "",
                                 capacity: Self.recentCapacity)
            recentSnapshot = recents
            if !reopenLast, !result.isOffline, let open = nav.selection, !list.contains(where: { $0.id == open }),
               nav.projects.contains(where: { $0.id == open }) {
                nav.openProjectGone(open, knownTrashed: false)
            }
            nav.list.received(list, readFor: readFor, fromCache: result.isOffline)
            // Only from the server's own answer: the offline copy may be old.
            if !result.isOffline { findOrphanedJournals(in: list) }
            error = nil
            loaded = true
            // Reopen where you were: the project opened last in this workspace.
            // The project shown before is not in this list, so its screen has closed already (after
            // its question, when the workspace was switched): nothing to ask, no wait.
            // Not over the line about a project on the other side (B3, after a switch of mode, B4):
            // it stays until the user opens a project.
            if reopenLast, nav.elsewhere == nil, !list.contains(where: { $0.id == nav.selection }) {
                nav.gate.force(recents.first(in: list.map(\.id)))
            }
            revealDiscardLanded()
        } catch {
            guard nav.list.isCurrent(readFor) else { return }
            self.error = UserFacingError.message(for: error)
        }
    }

    /// Visa in "N ändringar hann sparas innan du slängde": the project opens, in its
    /// workspace (the list read first), and its screen selects what was saved
    /// (`CanvasDiscardReveal.take`). One that is open already is made again (`reopens`).
    private func revealDiscardLanded() {
        guard let request = CanvasDiscardReveal.shared.request else { return }
        if request.owner.workspaceId != workspaceId {
            guard workspaces.contains(where: { $0.id == request.owner.workspaceId }) else { return }
            nav.gate.leave(then: { workspaceId = request.owner.workspaceId })
            return
        }
        guard projects.contains(where: { $0.id == request.owner.projectId }) else { return }
        nav.selection = request.owner.projectId
    }

    /// The journals of this workspace whose project is not in the server's list.
    private func findOrphanedJournals(in list: [Project]) {
        guard let userId = session.user?.id, !userId.isEmpty, let workspaceId else { orphanedJournals = []; return }
        let canvas = CanvasJournals.shared.orphans(userId: userId, workspaceId: workspaceId, listed: Set(list.map(\.id)))
        orphanedJournals = canvas
        // The screenplays' too: a project with only screenplay text gets a
        // line of its own, without canvas changes.
        Task { @MainActor in
            let scripts = await ScriptJournals.shared.orphans(userId: userId, workspaceId: workspaceId, listed: Set(list.map(\.id)))
            orphanedScripts = scripts
            orphanedJournals = canvas + ScriptJournalRescue.projectsWithoutCanvas(scripts, canvas: canvas)
        }
    }

    /// For the start page's note about API keys. The same free settings call the prompt bar
    /// makes; when it fails (offline, no access) the state stays unknown.
    private func loadKeyState() async {
        guard let workspaceId else { return }
        let settings = try? await session.api.workspaceSettings(workspaceId)
        guard workspaceId == self.workspaceId else { return }
        hasAPIKey = settings?.apiKeys.map { keys in keys.values.contains { !($0 ?? "").isEmpty } }
    }

    /// Records an opened project as the most recent one in its workspace.
    private func remember(_ projectId: Project.ID?) {
        guard let projectId, let workspaceId, projects.contains(where: { $0.id == projectId }),
              recents.ids.first != projectId else { return }
        recents.record(projectId)
        UserDefaults.standard.set(recents.encoded, forKey: Self.recentsKey(workspaceId))
    }
}

/// Shown when the open project was closed under the user: it went to the trash (by the user or by
/// someone else), the user was taken out of it, or the server no longer hands it out (block
/// 403→404). What happened and who did it, what had not been saved, where it is now, and the ways
/// to keep the unsaved: Exportera ändringarna… and Exportera manuset….
struct ProjectTrashedSheet: View {
    let notice: ProjectTrashedNotice
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSession.self) private var app
    @Environment(WorkflowNavigation.self) private var nav: WorkflowNavigation?
    @State private var isWorking = false
    @State private var error: String?
    /// The last export's line ("Exporterat till ”…”.").
    @State private var exported: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(ProjectTrashedNotice.title, systemImage: notice.symbol)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            Text(notice.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projectTrashed.headline")
            if let heading = notice.unsavedHeading {
                VStack(alignment: .leading, spacing: 4) {
                    StatusLabel(.warning, heading)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(notice.unsaved.lines.enumerated()), id: \.offset) { index, line in
                        Text("• \(line)")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("projectTrashed.unsaved.\(index)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("projectTrashed.unsaved")
            } else {
                Text(ProjectTrashedNotice.allSaved)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrashed.allSaved")
            }
            Text(notice.whereItIs)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("projectTrashed.where")
            if let error {
                StatusLabel(.error, error).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrashed.restore.error")
            }
            if let exported {
                StatusLabel(.success, exported).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("projectTrashed.exported")
            }
            HStack {
                // Canvas changes the server did not take, from the copy captured at the close
                // (block 403→404): written and read back whole, as in the close question.
                if notice.offersExportChanges {
                    // action: sheets.atkomstenExporteraAndringarna
                    Button(ProjectTrashedNotice.exportChangesTitle) { exportChanges() }
                        .help(ProjectTrashedNotice.exportChangesHelp)
                        .accessibilityIdentifier("projectTrashed.exportChanges")
                }
                // Screenplay text that was not sent (only in memory): a Fountain file.
                if notice.offersExportScreenplay {
                    // action: sheets.atkomstenExporteraManuset
                    Button(ProjectTrashedNotice.exportScreenplayTitle) { exportScreenplay() }
                        .help(ProjectTrashedNotice.exportScreenplayHelp)
                        .accessibilityIdentifier("projectTrashed.exportScreenplay")
                }
                // The user put it there: it comes back from here too.
                if notice.offersRestore {
                    // action: sheets.aterstallProjekt
                    Button(L("common.restore")) { restore() }
                        .disabled(isWorking)
                        .help(L("projectClosed.restore.help"))
                        .accessibilityIdentifier("projectTrashed.restore")
                    if isWorking { ProgressView().controlSize(.small) }
                }
                Spacer()
                // action: chrome.stangUtanAndring
                Button(L("common.close")) {
                    AgentController.shared.accessNoticeClosed(notice.projectId)
                    dismiss()
                }
                    .sparkProminentButton()
                    .sparkDefaultAction()
                    .accessibilityIdentifier("projectTrashed.dismiss")
            }
        }
        .padding(20)
        .frame(width: 480)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectTrashed.notice")
        // VoiceOver hears the whole notice when it comes.
        .onAppear { AccessibilityNotification.Announcement(notice.spoken).post() }
    }

    private func exportChanges() {
        guard let rescue = notice.rescue,
              let url = CanvasExportPanel.choose(ExportFileName.file(notice.projectName, ext: "json", fallback: CanvasJournalRescue.exportFallbackName)) else { return }
        error = nil
        do {
            exported = ProjectTrashedNotice.exported(try CanvasJournalRescue.export(rescue, to: url))
        } catch {
            exported = nil
            self.error = UserFacingError.message(for: error)
        }
    }

    private func exportScreenplay() {
        guard let screenplay = notice.screenplay else { return }
        error = nil
        do {
            if let url = try ScreenplayFileExport.export(screenplay.blocks, title: screenplay.scriptName, format: .fountain) {
                exported = ProjectTrashedNotice.exported(url.lastPathComponent)
            }
        } catch {
            exported = nil
            self.error = UserFacingError.message(for: error)
        }
    }

    /// Takes the project out of the trash (a server action; its share links do not come back)
    /// and reads the list again, so it is there to open.
    private func restore() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await app.api.restoreProject(notice.projectId)
                nav?.projectListChanged += 1
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}

/// A small titled sheet with one name field: used for a new project and for renaming one.
/// A small sheet that asks for a name (a new project, a rename, a new story or scene). Its
/// field and buttons have identifiers: `<identifier>.name`, `.confirm`, `.cancel`.
struct NameSheet: View {
    let title: String
    let subtitle: String?
    let confirmTitle: String
    let initialName: String
    /// Shows a description field (new projects); its text is passed to `confirmWithDescription`.
    var asksForDescription = false
    /// A suggested name ("Scen 2") may be confirmed as it is; a rename needs a change.
    var acceptsInitialName = false
    /// The prefix of the controls' identifiers.
    var identifier = "newProject"
    /// What the empty field says it is for.
    var prompt = L("nameSheet.projectPrompt")
    let confirm: (String) async throws -> Void
    var confirmWithDescription: ((String, String?) async throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    /// Nil until the user types: the field then shows `initialName`. (Copying the initial name
    /// into a state when the sheet appeared left the first frame, and sometimes the sheet, with
    /// an empty field and a grey confirm button.)
    @State private var typed: String?
    @State private var description = ""
    @State private var error: String?
    @State private var working = false
    @FocusState private var focused: Bool

    private var name: String { typed ?? initialName }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold())
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("common.name")).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L("common.name"), text: Binding(get: { name }, set: { typed = $0 }), prompt: Text(prompt))
                    .followsAccessibilityValue(Binding(get: { name }, set: { typed = $0 }))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($focused)
                    .onSubmit(submit)
                    .accessibilityIdentifier("\(identifier).name")
            }
            if asksForDescription {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("nameSheet.descriptionOptional")).font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(L("nameSheet.description"), text: $description, prompt: Text(L("nameSheet.descriptionPrompt")), axis: .vertical)
                        .followsAccessibilityValue($description)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...4)
                        .accessibilityIdentifier("\(identifier).description")
                }
            }
            if let error {
                StatusLabel(.error, error)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if working { ProgressView().controlSize(.small) }
                // action: chrome.stangUtanAndring
                Button(L("common.cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("\(identifier).cancel")
                // action: sheets.nyttProjekt, sheets.bytNamnPaProjekt, shotMenu.nyScenIEnBerattelse, shotMenu.nyBerattelseMedForstaScen
                Button(confirmTitle, action: submit)
                    .sparkProminentButton()
                    .sparkDefaultAction()
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("\(identifier).confirm")
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { focused = true }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var canSubmit: Bool { !trimmedName.isEmpty && (acceptsInitialName || trimmedName != initialName) && !working }

    private func submit() {
        guard canSubmit else { return }
        working = true
        Task {
            defer { working = false }
            do {
                if let confirmWithDescription {
                    let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await confirmWithDescription(trimmedName, d.isEmpty ? nil : d)
                } else {
                    try await confirm(trimmedName)
                }
                dismiss()
            } catch { self.error = UserFacingError.message(for: error) }
        }
    }
}

private struct NewProjectSheet: View {
    /// Named only when there is more than one workspace to confuse it with.
    let workspaceName: String?
    let create: (String, String?) async throws -> Void

    var body: some View {
        NameSheet(title: L("project.new"), subtitle: workspaceName.map { L("project.new.createdIn", $0) },
                         confirmTitle: L("common.create"), initialName: "", asksForDescription: true,
                         confirm: { _ in }, confirmWithDescription: create)
    }
}

private struct RenameProjectSheet: View {
    let project: Project
    let rename: (String) async throws -> Void

    var body: some View {
        NameSheet(title: L("project.rename.title"), subtitle: nil,
                  confirmTitle: L("project.rename.confirm"), initialName: project.name, identifier: "renameProject", confirm: rename)
    }
}
