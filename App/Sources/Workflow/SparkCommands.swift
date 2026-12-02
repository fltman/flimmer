import SwiftUI
import SparkKit

// MARK: - What the frontmost window offers the menu bar

/// The open project's commands, published by `ProjectScreen` for the menu bar.
struct ProjectCommandContext {
    let session: ProjectSession
    let mode: ProjectScreen.Mode
    /// The inspector is on screen, with its tabs or with contextual content.
    let panelOpen: Bool
    /// The tab that is showing; nil when the inspector is hidden or shows contextual content.
    let panel: ProjectScreen.Panel?
    /// False in a window without the project browser (no workspace-level commands).
    let hasBrowser: Bool
    /// A script is open beside which the script's tools work (Verktyg › Manus).
    let hasScript: Bool
    let run: (WorkflowCommand) -> Void
    /// The same, with what a view's own button stands on (`CommandSubject`).
    let runOn: (WorkflowCommand, CommandSubject) -> Void
    let togglePanel: (ProjectScreen.Panel) -> Void
}

/// Workspace-level commands, published by `ProjectBrowserView`.
struct BrowserCommandContext {
    let hasWorkspace: Bool
    /// False for a reader of the workspace: "Nytt projekt" and "Nytt projekt från mall" are off.
    var canCreateProjects = true
    /// The project shown can be exported (its owner or an editor; never a reader).
    var canExportSelection = false
    let run: (WorkflowCommand) -> Void
}

extension FocusedValues {
    @Entry var projectCommands: ProjectCommandContext?
    @Entry var browserCommands: BrowserCommandContext?
}

// MARK: - Menu bar

/// The menu bar, built from SparkKit's `CommandRegistry`: every item is a
/// `CommandButton` or `CommandToggle` with the registry's title, key and reason. It is the
/// single owner of the keyboard shortcuts; an item that is off says why as its help.
struct SparkCommands: Commands {
    @FocusedValue(\.projectCommands) private var project
    @FocusedValue(\.timelineCommands) private var timeline

    var body: some Commands {
        // Flimmer > Inställningar… (⌘,) comes from the Settings scene; the workspace's settings sit beside it.
        CommandGroup(after: .appSettings) {
            browserItem(.workspaceSettings).labelStyle(.titleAndIcon)
        }
        // Hjälp: there is no help book, so no ”Hjälp för Flimmer” that leads nowhere. The menu
        // keeps the system's search field, which finds every menu command, opens the manual on
        // Flimmer's site (as Glimmer's Help menu does), and lists the shortcuts and the licences
        // of what ships with the app.
        CommandGroup(replacing: .help) {
            CommandButton(.helpManual)
            Divider()
            ShortcutsHelpCommand()
            AgentSplashHelpCommand()
            Divider()
            LicensesHelpCommand()
        }
        // Ordna: editing the canvas (duplicate, group, stacking order, portals, layout).
        CommandMenu(L("menu.arrange")) { CanvasArrangeCommands() }
        // Tidslinje: the transport, the cut and the takes (between Ordna and Format).
        CommandMenu(L("menu.timeline")) { TimelineMenuCommands() }
        // Arkiv
        CommandGroup(after: .newItem) {
            browserItem(.newProject)
            browserItem(.newProjectFromTemplate)
            // The shot views' own: Ny shot, Ny scen…, Ny story… and the project's trash.
            Divider()
            ForEach(CommandRegistry.fileNewItems, id: \.self) { projectItem($0) }
        }
        // Arkiv › Exportera: every format the timeline's Exportera button has, the package and the movie.
        CommandGroup(replacing: .importExport) {
            Menu(L("commandGroup.export")) {
                projectItem(.exportFinalCutPackage).labelStyle(.titleAndIcon)
                Divider()
                ForEach([CommandID.exportFCPXML, .exportEDL, .exportResolve], id: \.self) { projectItem($0) }
                Divider()
                projectItem(.exportSubtitlesSRT)
                projectItem(.exportSubtitlesVTT)
                Divider()
                // The storyboard's own PDF (its Exportera PDF… button runs the same command).
                projectItem(.exportStoryboardPDF)
                Divider()
                projectItem(.timelineRender).labelStyle(.titleAndIcon)
            }
            // Working copies from Glimmer, Jämmer or Photoshop with work that never came back.
            projectItem(.unreturnedEdits).labelStyle(.titleAndIcon)
            Divider()
            // The project as a package for another Flimmer, and a package back in.
            browserItem(.exportProjectPackage).labelStyle(.titleAndIcon)
            browserItem(.importProjectPackage).labelStyle(.titleAndIcon)
        }
        // Visa
        CommandGroup(before: .sidebar) {
            // ⌘1–⌘6 switch the view, except in the script's text, where they are its elements.
            ForEach(ProjectScreen.Mode.allCases) { mode in
                CommandToggle(.mode(mode), title: mode.title)
            }
            Divider()
            ForEach(ProjectScreen.Panel.allCases) { panel in
                CommandToggle(panel.command, isOn: { project?.panel == panel }, action: { project?.togglePanel(panel) })
            }
            CommandButton(.togglePanel, title: project?.panelOpen == true ? L("sidePanel.hide") : L("sidePanel.show"))
            Divider()
            projectItem(.commandPalette)
            // Zoom for the view in front (the canvas or the timeline), then that view's switches.
            CommandButton(.zoomIn)
            CommandButton(.zoomOut)
            CommandButton(.actualSize)
            CommandButton(.zoomToFit, icon: "viewfinder")
            Divider()
            if project?.mode == .timeline {
                CommandToggle(.timelineSnap)
                CommandToggle(.timelineFollow)
            } else {
                CommandToggle(.showGrid)
                CommandToggle(.snapToGrid)
                CommandToggle(.showMinimap)
            }
            // ⌘↑ is handled by the board itself, so it never takes ⌘↑ from a text field.
            CommandButton(.backToParent)
            Divider()
            // ⌘L puts the cursor in the prompt, like the address field of a browser.
            CommandButton(.writePrompt)
            Divider()
        }
        // Format: bold, italic and underline in the script, and its elements.
        CommandMenu(L("commandGroup.format")) {
            // Ticked when the selection (or what is typed next) already has the formatting.
            ForEach([CommandID.formatBold, .formatItalic, .formatUnderline], id: \.self) { CommandToggle($0) }
            Divider()
            // ⌘1–⌘6 while the script's text has the keys (Final Draft; the owner's decision of 2026-11-26).
            Menu(L("menu.element")) {
                ForEach(CommandRegistry.elements, id: \.self) { CommandButton($0) }
            }
        }
        // Verktyg
        CommandMenu(L("commandGroup.tools")) {
            ProjectToolsMenuItems(context: project, inMenuBar: true)
            Divider()
            browserItem(.analytics).labelStyle(.titleAndIcon)
            browserItem(.workspaceAssets).labelStyle(.titleAndIcon)
        }
    }

    private func projectItem(_ command: WorkflowCommand) -> some View { CommandButton(command) }

    private func browserItem(_ command: WorkflowCommand) -> some View { CommandButton(command) }
}

/// The Tidslinje menu. Space, Home, End, ⌫ and the takes' ⌥ keys are the timeline's own (its
/// key monitor and the play button), so the items show only ⌘B; the Kortkommandon window lists the rest.
struct TimelineMenuCommands: View {
    @FocusedValue(\.timelineCommands) private var timeline

    var body: some View {
        CommandButton(.timelinePlay, title: timeline?.state.playing == true ? L("canvas.menu.pause") : nil,
                      icon: timeline?.state.playing == true ? "pause.fill" : nil)
        CommandButton(.timelineToStart)
        CommandButton(.timelineToEnd)
        CommandButton(.timelinePreviousEdit)
        CommandButton(.timelineNextEdit)
        Divider()
        CommandButton(.timelineSplit)
        CommandButton(.timelineDeleteClips)
        Divider()
        CommandButton(.timelineToggleTakes)
        CommandButton(.timelinePreviousTake)
        CommandButton(.timelineNextTake)
        Divider()
        CommandButton(.timelineAddSound)
        CommandToggle(.timelineVideoAudio)
        Divider()
        CommandButton(.timelineRender)
    }
}

// MARK: - Tools menu (menu bar and toolbar)

/// The project's tools, grouped the same way in the menu bar's Verktyg menu and in the
/// toolbar's Verktyg button. Only the menu bar copy carries keyboard shortcuts, so a
/// shortcut never fires twice.
struct ProjectToolsMenuItems: View {
    let context: ProjectCommandContext?
    let inMenuBar: Bool

    var body: some View {
        Group {
            // Most used, at the top level.
            if inMenuBar || context?.mode == .canvas {
                item(.newStickyNote)
            }
            item(.assetSearch)
            if !inMenuBar, let context {
                // In the menu bar the side panels live under Visa.
                Button(context.panel == .prompts ? L("menu.promptHistory.hide") : L("command.panelPrompts"),
                       systemImage: WorkflowCommand.panelPrompts.icon) { context.togglePanel(.prompts) }
            }
            item(.history)
            item(.lookDev)
            Divider()
            // The script's tools beside the open script: the same commands
            // as the script view's Verktyg menu and its Kommentarer and Versioner switches.
            Menu(L("commandGroup.screenplay"), systemImage: "text.page") {
                ForEach(CommandRegistry.screenplayMenu, id: \.self) { item($0) }
            }
            Menu(L("commandGroup.soundAndAnimatic"), systemImage: "waveform") {
                item(.voiceover)
                item(.radioPlay)
                item(.animatic)
                Divider()
                item(.scriptToAnimatic)
            }
            Menu(L("commandGroup.production"), systemImage: "calendar") {
                item(.scouts)
                item(.time)
                item(.exportPresets)
                item(.projectCost)
            }
            Menu(L("commandGroup.aIAndRights"), systemImage: "sparkles") {
                item(.suggestions)
                item(.promptHistory)
                Divider()
                item(.changes)
                item(.chainOfTitle)
            }
            Menu(L("commandGroup.integrations"), systemImage: "puzzlepiece.extension") {
                item(.comfyUI)
                item(.world3D)
                if let context {
                    // A section draws its own separator.
                    Section(L("menu.commentsOnCanvas")) { CommentPinsControls(session: context.session) }
                }
            }
            Menu(L("commandGroup.project"), systemImage: "folder") {
                item(.projectSettings)
                item(.members)
                if !inMenuBar {
                    // The menu bar has this under Arkiv › Exportera.
                    Divider()
                    item(.exportFinalCutPackage)
                    item(.unreturnedEdits)
                }
                if !inMenuBar, context?.hasBrowser == true {
                    // The menu bar has this under Flimmer (with its shortcut).
                    Divider()
                    item(.workspaceSettings)
                }
            }
            if !inMenuBar {
                Divider()
                Button(L("menu.allCommands"), systemImage: "command") { context?.run(.commandPalette) }
            }
        }
        // Menus opened from a toolbar button hide icons unless asked to show them.
        .labelStyle(.titleAndIcon)
    }

    /// Only the menu bar's copy has the key, so a shortcut never fires twice.
    private func item(_ command: WorkflowCommand) -> some View { CommandButton(command, showsShortcut: inMenuBar) }
}
