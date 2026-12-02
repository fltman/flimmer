import Foundation

// MARK: - The views of a project window

/// The six views of a project window (the app's `ProjectScreen.Mode`, with the same raw values).
public enum WorkMode: String, CaseIterable, Sendable {
    case canvas, storyboard, shotList, timeline, screenplay, production

    /// The command that switches to it (⌘1–⌘6).
    public var command: CommandID {
        switch self {
        case .canvas: .modeCanvas
        case .storyboard: .modeStoryboard
        case .shotList: .modeShotList
        case .timeline: .modeTimeline
        case .screenplay: .modeScreenplay
        case .production: .modeProduction
        }
    }
}

// MARK: - The commands

/// Every command the user can give in a Flimmer window (5, 6, 14, 25):
/// the menu bar, ⌘K, the Kortkommandon window and the agent API are built from this one list, so
/// a name, a shortcut or the reason a command is off cannot differ between them. The first 51
/// are the app's former `WorkflowCommand` catalogue with the same raw values, so `commands.run`
/// keeps its names; titles, icons and search words are the app's (`WorkflowCommands.swift`).
public enum CommandID: String, CaseIterable, Sendable, Identifiable {
    // Modes
    case modeCanvas, modeStoryboard, modeShotList, modeTimeline, modeScreenplay, modeProduction
    // Side panel
    case panelLibrary, panelChat, panelCopilot, panelPrompts, togglePanel
    // Finding things and the view
    case commandPalette, zoomToFit
    // Working on the canvas
    case assetSearch, newStickyNote, history, lookDev
    // Sound and animatic
    case voiceover, radioPlay, animatic, scriptToAnimatic
    // Screenplay
    case screenplayRelations, screenplayAppearances, screenplaySpaceLens
    // Production
    case scouts, time, exportPresets, projectCost
    // AI and rights
    case promptHistory, suggestions, changes, chainOfTitle
    // Integrations
    case comfyUI, toggleComments, refreshComments
    // Export (Arkiv › Exportera)
    case exportFinalCutPackage
    // The project as a package for another Flimmer, and a package back in (Arkiv)
    case exportProjectPackage, importProjectPackage
    // Work from Glimmer, Jämmer or Photoshop that never came back (Arkiv)
    case unreturnedEdits
    // Project
    case projectSettings
    case world3D, members, workspaceSettings, analytics, workspaceAssets, newProject, newProjectFromTemplate
    // Script formatting (Format)
    case formatBold, formatItalic, formatUnderline

    // Ordna: editing the canvas
    case duplicate, group, ungroup, collapseGroup, bringToFront, bringForward, sendBackward, sendToBack,
         lock, snapSelectionToGrid, arrangeAutomatically, newPortal, portalFromSelection, moveToCanvas, shotsFromSelection
    // Visa: zoom for the view in front, and the canvas's view
    case zoomIn, zoomOut, actualSize, showGrid, snapToGrid, showMinimap, backToParent, writePrompt
    // The board's own keys (the canvas handles them; the Kortkommandon window lists them)
    case toolSelect, toolPan, toolPen, toolArrow, toolRectangle, toolEllipse, toolLine, newText
    // A node on the canvas that shows or plays (its context menu)
    case openInLightbox, playAudioNode
    // Tidslinje
    case timelinePlay, timelineToStart, timelineToEnd, timelinePreviousEdit, timelineNextEdit, timelineSplit,
         timelineDeleteClips, timelineToggleTakes, timelinePreviousTake, timelineNextTake,
         timelineSnap, timelineFollow, timelineAddSound, timelineVideoAudio, timelineRender
    // Arkiv › Exportera: the timeline as files for other programs
    case exportFCPXML, exportEDL, exportResolve, exportSubtitlesSRT, exportSubtitlesVTT
    // Format › Element: the script's elements, ⌘1–⌘6 while the text has the keys
    case elementSceneHeading, elementAction, elementCharacter, elementDialogue, elementParenthetical, elementTransition
    // The animatic sheet's Spela
    case animaticPlay
    // Verktyg › Manus: the script's tools beside the open script, in the inspector
    case screenplayWriter, screenplayDramaturg, screenplayRewrite, screenplayBreakdown, screenplayBranches, screenplayStructure,
         screenplayVersions, screenplayComments
    // Arkiv: the shot views' own, and their PDF under Arkiv › Exportera
    case newShot, newScene, newStory, projectTrash, exportStoryboardPDF
    // Hjälp: the manual on Flimmer's site, in the browser
    case helpManual

    /// The palette's and the menus' id of the command (`command.<name>`).
    public var id: String { "command.\(rawValue)" }

    public var spec: CommandSpec { CommandRegistry.spec(self) }
}

/// A key equivalent: the key and its modifiers, without AppKit or SwiftUI (the app makes a
/// `KeyboardShortcut` of it).
public struct KeyShortcut: Hashable, Sendable {
    /// A character ("g", "0", "+", "[") or one of the named keys `KeyShortcut.space` …
    public var key: String
    public var modifiers: KeyModifiers

    public init(_ key: String, _ modifiers: KeyModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    public static let space = " ", upArrow = "↑", downArrow = "↓", escape = "⎋"
    /// How a label writes the space bar (the system's menus write it so in both languages).
    static let spaceName = "Space"

    /// "⌥⇧⌘G": the modifiers in the system's order (⌃⌥⇧⌘), then the key.
    public var label: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case Self.space: return s + Self.spaceName
        case "-": return s + "−"
        default: return s + key.uppercased()
        }
    }

    /// Parses a label of `label`'s form ("⇧⌘G", "⌃⌘Space").
    public init?(label: String) {
        var mods: KeyModifiers = []
        var rest = Substring(label)
        let marks: [(Character, KeyModifiers)] = [("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)]
        while let first = rest.first, let mark = marks.first(where: { $0.0 == first }) {
            mods.insert(mark.1)
            rest = rest.dropFirst()
        }
        guard !rest.isEmpty else { return nil }
        let key = rest == Self.spaceName ? Self.space : rest == "−" ? "-" : rest.lowercased()
        self.init(key, mods)
    }
}

/// One command: where it stands, its key, where it applies, and what an agent has for it.
public struct CommandSpec: Sendable, Identifiable {
    public enum Menu: String, CaseIterable, Sendable { case app, file, edit, view, arrange, timeline, format, tools, help }
    public enum Context: String, CaseIterable, Sendable {
        case canvasNode, canvasEmpty, shot, scene, timelineShot, audioClip, track, emptyTrack, ruler, project, entity, scriptText
    }
    /// What the agent API has for the same thing. A test fails a command without one of the three.
    public enum Agent: Hashable, Sendable {
        /// An operation of `AgentOperations.all` that does it (by id).
        case operation(String)
        /// Offered to `commands.run`.
        case command
        /// Not for agents, for one of the rule's reasons.
        case none(Exemption)
    }
    /// Where a command runs: in the open project, in the project browser (workspace level), or
    /// anywhere, with no workspace or project at all (the Help menu's manual).
    public enum Scope: Sendable { case project, workspace, app }

    public var id: CommandID
    /// The menu bar's menu, nil for a command the menu bar does not list (the board's keys, a node's own menu).
    public var menu: Menu?
    /// The submenu it stands in (a catalog key of the app's: "commandGroup.export").
    public var submenu: String?
    /// The menu bar's key equivalent.
    public var shortcut: KeyShortcut?
    /// A second key for the command that the window takes and no menu item shows: ⌘= for Zooma
    /// in, the + key without Shift, as in Apple's own apps. The Kortkommandon window
    /// lists what the menu shows, one key per item (HIG, Menus: a key equivalent per item), so
    /// never this one.
    public var hiddenShortcut: KeyShortcut? = nil
    /// A key the view handles itself (the board's V, the timeline's Home): listed in the
    /// Kortkommandon window, never a key equivalent of the menu bar.
    public var viewKey: String?
    /// Context menus that offer the command (with the menu bar's title and shortcut).
    public var contexts: Set<Context>
    /// The views where it applies; empty = every view.
    public var modes: Set<WorkMode>
    /// The shortcut belongs to this context only (⌘1–⌘6 set the element while typing in the script).
    public var keyContext: Context?
    /// It changes the project: off for a reader.
    public var edits: Bool
    public var scope: Scope
    public var agent: Agent
    /// ⌘K lists it.
    public var inPalette: Bool
    /// The command's title and group in the agent API: English, and the same whatever language
    /// the app runs in (an agent may show or match on them; the user's title is the app's).
    /// The title is the command's English menu title, word for word; only a command whose menu
    /// item changes its title with the state (Play / Pause, Lock / Unlock, Collapse Group /
    /// Expand Group) has one title for both states (NamingDistinctionsTests, block apititles).
    public var apiTitle: String
    public var apiGroup: String
}

// MARK: - Why the agent API has no way for a command

/// Why the agent API has no way for a command ("Agenten når allt som fönstret gör",
/// the series' rule, and its cases of 2026-11-25). Only the rule's reasons: anything
/// else is `.pending` with the operation that will close it.
public enum Exemption: Hashable, Sendable {
    /// Its operation takes allowPaid; nil = a pure text request the user answers.
    case paid(operation: String?)
    /// Plays, records, goes full screen or to another screen.
    case audience
    /// A gesture that only means something with a pointer (pen, shapes, the hand).
    case pointer
    /// Writes the user's clipboard; the named operation returns the content instead.
    case clipboard(returns: String)
    /// Shows or hides a view without changing what the agent works with.
    case view
    /// API keys never go through the API; settings.open may open the pane.
    case keys
    /// Needs files or folders the person picks in a panel (the sandbox, never a path).
    case panelFiles
    /// Opens another app's window; the named operation fetches through the sibling's API.
    case otherAppWindow(fetch: String)
    /// macOS's own app and window items only (Quit, Hide, Minimise, Full Screen, Window).
    case system
    /// Access, members, roles, keys, consents, links, the bin: the agent never widens its own access.
    case consentSafety
    /// Throws the user's unsaved changes away (an agent closing with unsaved changes gets 409).
    case discardsChanges
    /// Not in the API yet: `CommandRegistry.knownGaps`, which only shrinks.
    case pending(operation: String)

    /// The rule's cases, by code: a new case is a change of the series' shared rules first (AgentCoverageTests).
    public static let ruleCodes = ["paid", "audience", "pointer", "clipboard", "view", "keys", "panel_files",
                                   "other_app_window", "system", "consent_safety", "discards_changes", "pending"]

    /// `reasonCode` in `commands.list`.
    public var code: String {
        switch self {
        case .paid: "paid"
        case .audience: "audience"
        case .pointer: "pointer"
        case .clipboard: "clipboard"
        case .view: "view"
        case .keys: "keys"
        case .panelFiles: "panel_files"
        case .otherAppWindow: "other_app_window"
        case .system: "system"
        case .consentSafety: "consent_safety"
        case .discardsChanges: "discards_changes"
        case .pending: "pending"
        }
    }

    /// The operation an agent uses instead, or the one that will close the gap.
    public var operation: String? {
        switch self {
        case .paid(let op): op
        case .clipboard(let op): op
        case .otherAppWindow(let op): op
        case .pending(let op): op
        default: nil
        }
    }

    /// English for agents, in both languages (`reason` in `commands.list`).
    public var apiText: String {
        switch self {
        case .paid(let op?): "paid: it starts a paid AI call; an agent uses \(op) with \"allowPaid\": true"
        case .paid(nil): "paid: a paid AI request the user writes and sends in the window"
        case .audience: "audience: it plays, records or reaches a screen; Flimmer never does that for an agent"
        case .pointer: "pointer: a gesture that only means something with a pointer"
        case .clipboard(let op): "clipboard: it writes the user's clipboard; \(op) returns the content instead"
        case .view: "view: it shows or hides part of the window and changes nothing an agent works with"
        case .keys: "keys: API keys never go through the agent API"
        case .panelFiles: "panel files: it needs files or folders the user picks in a panel"
        case .otherAppWindow(let op): "another app's window: \(op) fetches it through the sibling's API"
        case .system: "system: macOS's own item"
        case .consentSafety: "consent: access, members, roles, links and the bin are the user's to change"
        case .discardsChanges: "discards changes: it throws away the user's unsaved changes"
        case .pending(let op): "pending: not in the agent API yet; \(op) will do it"
        }
    }
}

// MARK: - Availability

/// What the menus, ⌘K and the agent need to know about the window in front, as a snapshot.
public struct CommandState: Sendable, Equatable {
    public var hasWorkspace: Bool
    /// False for a reader of the workspace (Nytt projekt, Importera projekt).
    public var canCreateProjects: Bool
    /// The project shown in the browser can be exported (its owner or an editor).
    public var canExportSelection: Bool
    public var hasProject: Bool
    public var canEdit: Bool
    public var mode: WorkMode?
    /// Where the keys are: the script text, a list, the board.
    public var keyContext: CommandSpec.Context?
    public var canvas: CanvasCommandState?
    public var timeline: TimelineCommandState?
    /// A script is open beside which the script's tools work (the screenplay view's editor).
    public var hasScript: Bool
    /// The project's stories and scenes (Ny scen… needs a story, the storyboard's PDF a scene).
    public var stories: Int
    public var scenes: Int

    public init(hasWorkspace: Bool = false, canCreateProjects: Bool = true, canExportSelection: Bool = false, hasProject: Bool = false,
                canEdit: Bool = false, mode: WorkMode? = nil, keyContext: CommandSpec.Context? = nil,
                canvas: CanvasCommandState? = nil, timeline: TimelineCommandState? = nil,
                hasScript: Bool = false, stories: Int = 0, scenes: Int = 0) {
        self.hasWorkspace = hasWorkspace
        self.canCreateProjects = canCreateProjects
        self.canExportSelection = canExportSelection
        self.hasProject = hasProject
        self.canEdit = canEdit
        self.mode = mode
        self.keyContext = keyContext
        self.canvas = canvas
        self.timeline = timeline
        self.hasScript = hasScript
        self.stories = stories
        self.scenes = scenes
    }
}

/// The canvas in front, for the Ordna menu's reasons.
public struct CanvasCommandState: Sendable, Equatable {
    public var selected: Int
    /// How many of the selected nodes are locked.
    public var locked: Int
    /// A group is selected, or a selected node is in one.
    public var inGroup: Bool
    /// The selection has something that can go in a group (not only locked nodes or portals).
    public var canGroup: Bool
    public var atRoot: Bool
    /// Something on the canvas can be arranged automatically.
    public var canArrange: Bool
    /// Pictures and films selected (Skapa shots av markerade).
    public var selectedMedia: Int
    /// The canvas itself is read-only (offline, or a reader's).
    public var readOnly: Bool

    public init(selected: Int = 0, locked: Int = 0, inGroup: Bool = false, canGroup: Bool? = nil, atRoot: Bool = true,
                canArrange: Bool = true, selectedMedia: Int = 0, readOnly: Bool = false) {
        self.selected = selected
        self.locked = locked
        self.inGroup = inGroup
        self.canGroup = canGroup ?? (selected > locked)
        self.atRoot = atRoot
        self.canArrange = canArrange
        self.selectedMedia = selectedMedia
        self.readOnly = readOnly
    }

    @MainActor
    public init(_ model: CanvasModel) {
        let nodes = model.selection.compactMap { model.nodesByID[$0] }
        self.init(selected: nodes.count, locked: nodes.filter(\.locked).count,
                  inGroup: !model.selectedGroups.isEmpty || nodes.contains { $0.groupId != nil },
                  canGroup: model.canGroupSelection, atRoot: model.currentCanvasId == nil,
                  canArrange: !model.layoutCandidates.isEmpty, selectedMedia: model.selectedImages.count,
                  readOnly: model.isReadOnly)
    }
}

/// The timeline in front, for the Tidslinje menu's reasons.
public struct TimelineCommandState: Sendable, Equatable {
    public var duration: Double
    public var playing: Bool
    /// A shot or a sound clip lies under the playhead and can be split there.
    public var hasSplitTarget: Bool
    public var selectedClips: Int
    /// The selected clip is in a take group.
    public var hasTakeGroup: Bool

    public init(duration: Double = 0, playing: Bool = false, hasSplitTarget: Bool = false, selectedClips: Int = 0, hasTakeGroup: Bool = false) {
        self.duration = duration
        self.playing = playing
        self.hasSplitTarget = hasSplitTarget
        self.selectedClips = selectedClips
        self.hasTakeGroup = hasTakeGroup
    }
}

public enum CommandAvailability: Equatable, Sendable {
    case on
    case off(UnavailableReason)

    public var reason: UnavailableReason? { if case .off(let r) = self { r } else { nil } }
    public var isOn: Bool { self == .on }
}

/// Why a command is off: said in the window (as the item's help, the palette row's line, the
/// line a refused command shows) in the window's language, and to an agent in English.
public enum UnavailableReason: Hashable, Sendable {
    case noWorkspace, cannotCreateProjects, cannotExportSelection, noProject, readOnly, otherView(WorkMode),
         noSelection, onlyLocked, notInGroup, atRoot, nothingToArrange, noMediaSelected,
         nothingUnderPlayhead, emptyTimeline, playing, noClipSelected, noTakeGroup, noScript, noStory, noScenes

    /// In the window's language (SparkKit's catalog, `reason.*`).
    public var text: String {
        switch self {
        case .noWorkspace: L("reason.noWorkspace")
        case .cannotCreateProjects: L("reason.cannotCreateProjects")
        case .cannotExportSelection: L("reason.cannotExportSelection")
        case .noProject: L("reason.noProject")
        case .readOnly: L("reason.readOnly")
        case .otherView(.canvas): L("reason.otherView.canvas")
        case .otherView(.storyboard): L("reason.otherView.storyboard")
        case .otherView(.shotList): L("reason.otherView.shotList")
        case .otherView(.timeline): L("reason.otherView.timeline")
        case .otherView(.screenplay): L("reason.otherView.screenplay")
        case .otherView(.production): L("reason.otherView.production")
        case .noSelection: L("reason.noSelection")
        case .onlyLocked: L("reason.onlyLocked")
        case .notInGroup: L("reason.notInGroup")
        case .atRoot: L("reason.atRoot")
        case .nothingToArrange: L("reason.nothingToArrange")
        case .noMediaSelected: L("reason.noMediaSelected")
        case .nothingUnderPlayhead: L("reason.nothingUnderPlayhead")
        case .emptyTimeline: L("reason.emptyTimeline")
        case .playing: L("reason.playing")
        case .noClipSelected: L("reason.noClipSelected")
        case .noTakeGroup: L("reason.noTakeGroup")
        case .noScript: L("reason.noScript")
        case .noStory: L("reason.noStory")
        case .noScenes: L("reason.noScenes")
        }
    }

    /// For an agent: English in both languages (Språk), starting with the code's words.
    public var apiText: String {
        switch self {
        case .noWorkspace: "no workspace: the project browser of a workspace is not open in Flimmer"
        case .cannotCreateProjects: "read-only workspace: the user can only view this workspace"
        case .cannotExportSelection: "read-only: only the project's owner and editors can export it"
        case .noProject: "no project: no project is open in Flimmer"
        case .readOnly: "read-only: the user can only view this project"
        case .otherView(let mode): "other view: it applies to the \(mode.apiName); switch with mode.set first"
        case .noSelection: "no selection: nothing is selected on the canvas"
        case .onlyLocked: "locked: what is selected is locked"
        case .notInGroup: "not in a group: select a group first"
        case .atRoot: "at the root: the canvas shown is already the top one"
        case .nothingToArrange: "nothing to arrange: nothing on the canvas can be arranged automatically"
        case .noMediaSelected: "no media selected: select pictures or films on the canvas first"
        case .nothingUnderPlayhead: "nothing under the playhead: no clip lies under the playhead"
        case .emptyTimeline: "empty timeline: the timeline has nothing on it"
        case .playing: "playing: the timeline is playing; Flimmer never moves the playhead for an agent during playback"
        case .noClipSelected: "no clip selected: select a sound clip on the timeline first"
        case .noTakeGroup: "no takes: the selected clip has no takes"
        case .noScript: "no script: no script is open in the screenplay view, and the tools work beside one"
        case .noStory: "no story: the project has no story to put a scene in"
        case .noScenes: "no scenes: the project has no scenes yet"
        }
    }

    /// `reasonCode` in `commands.list`.
    public var code: String {
        switch self {
        case .noWorkspace: "no_workspace"
        case .cannotCreateProjects: "read_only_workspace"
        case .cannotExportSelection: "cannot_export"
        case .noProject: "no_project"
        case .readOnly: "read_only"
        case .otherView: "other_view"
        case .noSelection: "no_selection"
        case .onlyLocked: "locked"
        case .notInGroup: "not_in_group"
        case .atRoot: "at_root"
        case .nothingToArrange: "nothing_to_arrange"
        case .noMediaSelected: "no_media_selected"
        case .nothingUnderPlayhead: "nothing_under_playhead"
        case .emptyTimeline: "empty_timeline"
        case .playing: "playing"
        case .noClipSelected: "no_clip_selected"
        case .noTakeGroup: "no_take_group"
        case .noScript: "no_script"
        case .noStory: "no_story"
        case .noScenes: "no_scenes"
        }
    }
}

extension WorkMode {
    /// The view's English name for an agent ("canvas", "timeline").
    public var apiName: String {
        switch self {
        case .canvas: "canvas"
        case .storyboard: "storyboard"
        case .shotList: "shot list"
        case .timeline: "timeline"
        case .screenplay: "screenplay"
        case .production: "production view"
        }
    }
}

// MARK: - The registry

public enum CommandRegistry {
    public static let all: [CommandSpec] = CommandID.allCases.map(make)

    private static let byID: [CommandID: CommandSpec] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func spec(_ id: CommandID) -> CommandSpec {
        // Every case has a row (`make` is exhaustive), so the lookup cannot miss.
        byID[id] ?? make(id)
    }

    /// The order the views are tried in when a command applies to several: the reason names the first.
    private static let modeOrder: [WorkMode] = [.canvas, .timeline, .screenplay, .storyboard, .shotList, .production]

    /// Whether `id` can run in `state`, and if not, why. Asked when a menu is drawn, when ⌘K's
    /// rows are built, and again when the command runs (a command can go off in between).
    public static func availability(_ id: CommandID, in state: CommandState) -> CommandAvailability {
        let spec = spec(id)
        switch spec.scope {
        case .app:
            return .on
        case .workspace:
            guard state.hasWorkspace else { return .off(.noWorkspace) }
            if [.newProject, .newProjectFromTemplate, .importProjectPackage].contains(id), !state.canCreateProjects { return .off(.cannotCreateProjects) }
            if id == .exportProjectPackage, !state.canExportSelection { return .off(.cannotExportSelection) }
            return .on
        case .project:
            guard state.hasProject else { return .off(.noProject) }
        }
        if !spec.modes.isEmpty, !(state.mode.map(spec.modes.contains) ?? false) {
            return .off(.otherView(modeOrder.first(where: spec.modes.contains) ?? .canvas))
        }
        if spec.edits, !state.canEdit || (spec.modes == [.canvas] && state.canvas?.readOnly == true) { return .off(.readOnly) }
        return specific(id, state)
    }

    /// What a command needs beyond its view and the right to change the project.
    private static func specific(_ id: CommandID, _ state: CommandState) -> CommandAvailability {
        let canvas = state.canvas ?? CanvasCommandState()
        let timeline = state.timeline ?? TimelineCommandState()
        switch id {
        case .duplicate, .bringToFront, .bringForward, .sendBackward, .sendToBack, .lock, .snapSelectionToGrid,
             .portalFromSelection, .moveToCanvas:
            return canvas.selected == 0 ? .off(.noSelection) : .on
        case .group:
            if canvas.selected == 0 { return .off(.noSelection) }
            return canvas.canGroup ? .on : .off(.onlyLocked)
        case .ungroup, .collapseGroup:
            return canvas.inGroup ? .on : .off(.notInGroup)
        case .arrangeAutomatically:
            return canvas.canArrange ? .on : .off(.nothingToArrange)
        case .backToParent:
            return canvas.atRoot ? .off(.atRoot) : .on
        case .shotsFromSelection:
            return canvas.selectedMedia == 0 ? .off(.noMediaSelected) : .on
        case .timelinePlay, .timelineToEnd, .timelinePreviousEdit, .timelineNextEdit:
            return timeline.duration == 0 ? .off(.emptyTimeline) : .on
        case .timelineSplit:
            return timeline.hasSplitTarget ? .on : .off(.nothingUnderPlayhead)
        case .timelineDeleteClips:
            return timeline.selectedClips == 0 ? .off(.noClipSelected) : .on
        case .timelineToggleTakes, .timelinePreviousTake, .timelineNextTake:
            if timeline.selectedClips == 0 { return .off(.noClipSelected) }
            return timeline.hasTakeGroup ? .on : .off(.noTakeGroup)
        case .exportFCPXML, .exportEDL, .exportResolve, .exportSubtitlesSRT, .exportSubtitlesVTT, .timelineRender:
            return timeline.duration == 0 ? .off(.emptyTimeline) : .on
        case _ where screenplayPanels.contains(id):
            return state.hasScript ? .on : .off(.noScript)
        case .newScene:
            return state.stories == 0 ? .off(.noStory) : .on
        case .exportStoryboardPDF:
            return state.scenes == 0 ? .off(.noScenes) : .on
        default:
            return .on
        }
    }

    /// The command's shortcut where the keys are now (nil: the key goes to another command there).
    public static func shortcut(for id: CommandID, in context: CommandSpec.Context?) -> KeyShortcut? {
        let spec = spec(id)
        guard let key = spec.shortcut else { return nil }
        if let own = spec.keyContext { return own == context ? key : nil }
        // Another command owns the same key in this context (⌘3 is Karaktär in the script text).
        if let context, all.contains(where: { $0.id != id && $0.shortcut == key && $0.keyContext == context }) { return nil }
        return key
    }

    /// The commands with a hidden second key (`hiddenShortcut`), which the project window takes
    /// and runs like the menu bar (`HiddenCommandKeys`).
    public static var hiddenShortcuts: [(id: CommandID, key: KeyShortcut)] {
        all.compactMap { spec in spec.hiddenShortcut.map { (spec.id, $0) } }
    }

    /// macOS's own shortcuts and the standard Edit › Find keys, with the command each may belong
    /// to (nil: no command of Flimmer's may take it).
    public static let reserved: [KeyShortcut: CommandID?] = {
        let labels = ["⌘G", "⇧⌘G", "⌘E", "⌘J", "⌘F", "⌘Z", "⇧⌘Z", "⌘X", "⌘C", "⌘V", "⌘A", "⌘N", "⌘O", "⌘W", "⌘S", "⌘Q",
                      "⌘H", "⌥⌘H", "⌘M", "⌥⌘M", "⌘,", "⌘?", "⌃⌘F", "⌃⌘Space", "⌃⌘Q", "⌥⌘D", "⌥⌘⎋", "⇧⌘3", "⇧⌘4",
                      "⇧⌘5", "⇧⌘6", "⌘`", "⌘P"]
        var map: [KeyShortcut: CommandID?] = [:]
        for label in labels { if let key = KeyShortcut(label: label) { map[key] = .some(nil) } }
        return map
    }()

    /// Commands that share a key because they never apply in the same view (⌘B: Fet in the
    /// script, Dela on the timeline). AppKit takes the first enabled item in menu order, so the
    /// other is always off there (`aShortcutBelongsToOneCommand`).
    public static let sharedKeys: [[CommandID]] = [[.formatBold, .timelineSplit]]

    /// The operations still missing, each with the commands it will close (`.none(.pending(op))`).
    /// Counted from the registry; AgentCoverageTests holds the ceiling, which only goes down.
    public static var knownGaps: [String: Set<String>] {
        var gaps: [String: Set<String>] = [:]
        for spec in all {
            if case .none(.pending(let op)) = spec.agent { gaps[op, default: []].insert(spec.id.rawValue) }
        }
        return gaps
    }

    /// The old catalogue's commands (the first 51 cases), in its order.
    public static var catalogue: [CommandID] { Array(CommandID.allCases.prefix(through: CommandID.allCases.firstIndex(of: .formatUnderline) ?? 0)) }

    // MARK: Rows

    private static func make(_ id: CommandID) -> CommandSpec {
        var s = CommandSpec(id: id, menu: nil, submenu: nil, shortcut: nil, viewKey: nil, contexts: [], modes: [], keyContext: nil,
                            edits: false, scope: .project, agent: .command, inPalette: true, apiTitle: "", apiGroup: "")
        func key(_ k: String, _ m: KeyModifiers = .command) { s.shortcut = KeyShortcut(k, m) }
        func canvasEdit(_ op: String) { s.menu = .arrange; s.modes = [.canvas]; s.edits = true; s.agent = .none(.pending(operation: op)); s.apiGroup = "Arrange" }
        func timeline(_ agent: CommandSpec.Agent, edits: Bool = false) { s.menu = .timeline; s.modes = [.timeline]; s.edits = edits; s.agent = agent; s.apiGroup = "Timeline" }
        func board(_ k: String, _ agent: Exemption = .pointer, edits: Bool = true) {
            s.viewKey = k; s.modes = [.canvas]; s.edits = edits; s.agent = .none(agent); s.apiGroup = "Canvas Tools"
        }
        switch id {
        // Modes, ⌘1–⌘6 outside the script text.
        case .modeCanvas: s.menu = .view; key("1"); s.apiTitle = "Canvas"; s.apiGroup = "View"
        case .modeStoryboard: s.menu = .view; key("2"); s.apiTitle = "Storyboard"; s.apiGroup = "View"
        case .modeShotList: s.menu = .view; key("3"); s.apiTitle = "Shot List"; s.apiGroup = "View"
        case .modeTimeline: s.menu = .view; key("4"); s.apiTitle = "Timeline"; s.apiGroup = "View"
        case .modeScreenplay: s.menu = .view; key("5"); s.apiTitle = "Screenplay"; s.apiGroup = "View"
        case .modeProduction: s.menu = .view; key("6"); s.apiTitle = "Production"; s.apiGroup = "View"
        case .panelLibrary: s.menu = .view; key("i", [.command, .option]); s.apiTitle = "Library"; s.apiGroup = "Side Panel"
        case .panelChat: s.menu = .view; key("t", [.command, .option]); s.apiTitle = "Team Chat"; s.apiGroup = "Side Panel"
        case .panelCopilot: s.menu = .view; key("j", .control); s.apiTitle = "Copilot"; s.apiGroup = "Side Panel"
        case .panelPrompts: s.menu = .view; key("p", [.command, .option]); s.apiTitle = "Prompt History"; s.apiGroup = "Side Panel"
        case .togglePanel: s.menu = .view; key("0", [.command, .option]); s.apiTitle = "Show or Hide the Side Panel"; s.apiGroup = "Side Panel"
        case .commandPalette: s.menu = .view; key("k"); s.agent = .none(.view); s.inPalette = false; s.apiTitle = "Command Palette…"; s.apiGroup = "View"
        // The view in front: the canvas or the timeline (an agent has the canvas's fit today, as before).
        case .zoomToFit: s.menu = .view; key("0"); s.modes = [.canvas, .timeline]; s.apiTitle = "Zoom to Fit"; s.apiGroup = "View"
        case .assetSearch: s.menu = .tools; key("f", [.command, .shift]); s.apiTitle = "Search Assets…"; s.apiGroup = "Tools"
        case .newStickyNote: s.menu = .tools; key("n", [.command, .option]); s.edits = true; s.apiTitle = "New Sticky Note"; s.apiGroup = "Tools"
        // Opening a sheet is looking and costs nothing: what is done inside it is a window action of its own.
        case .history: s.menu = .tools; key("y"); s.apiTitle = "Snapshots and Saved Canvases…"; s.apiGroup = "Tools"
        case .lookDev: s.menu = .tools; key("l", [.command, .option]); s.apiTitle = "Moodboards, Style References and Palettes…"; s.apiGroup = "Tools"
        case .voiceover: s.menu = .tools; s.submenu = "commandGroup.soundAndAnimatic"; key("v", [.command, .option]); s.apiTitle = "Voice-over…"; s.apiGroup = "Sound and Animatic"
        case .radioPlay: s.menu = .tools; s.submenu = "commandGroup.soundAndAnimatic"; s.apiTitle = "Radio Play…"; s.apiGroup = "Sound and Animatic"
        case .animatic: s.menu = .tools; s.submenu = "commandGroup.soundAndAnimatic"; key("a", [.command, .option]); s.apiTitle = "Animatics…"; s.apiGroup = "Sound and Animatic"
        case .scriptToAnimatic: s.menu = .tools; s.submenu = "commandGroup.soundAndAnimatic"; s.apiTitle = "From Script to Animatic…"; s.apiGroup = "Sound and Animatic"
        // The screenplay's lenses and the canvas's comment pins are not items of the menu bar (⌘K and
        // commands.run have them; Verktyg › Integrationer shows the pins' own controls, CommentPinsControls):
        // no menu, so that a text naming a menu is held to what the menu shows (MenuPathTests).
        case .screenplayRelations: s.apiTitle = "Relationship Map for the Screenplay"; s.apiGroup = "Screenplay"
        case .screenplayAppearances: s.apiTitle = "Appearances per Scene in the Screenplay"; s.apiGroup = "Screenplay"
        case .screenplaySpaceLens: s.apiTitle = "Spatial Lens (Dramaturg)"; s.apiGroup = "Screenplay"
        case .projectCost: s.menu = .tools; s.submenu = "commandGroup.production"; s.apiTitle = "Project Costs…"; s.apiGroup = "Production"
        case .scouts: s.menu = .tools; s.submenu = "commandGroup.production"; s.apiTitle = "Location Scouting…"; s.apiGroup = "Production"
        case .time: s.menu = .tools; s.submenu = "commandGroup.production"; s.apiTitle = "Time Report…"; s.apiGroup = "Production"
        case .exportPresets: s.menu = .tools; s.submenu = "commandGroup.production"; key("e", [.command, .shift]); s.apiTitle = "Export Presets and Batch Export…"; s.apiGroup = "Production"
        case .promptHistory: s.menu = .tools; s.submenu = "commandGroup.aIAndRights"; s.apiTitle = "Manage Prompt History and Templates…"; s.apiGroup = "AI and Rights"
        case .suggestions: s.menu = .tools; s.submenu = "commandGroup.aIAndRights"; s.apiTitle = "AI Shot Suggestions…"; s.apiGroup = "AI and Rights"
        case .changes: s.menu = .tools; s.submenu = "commandGroup.aIAndRights"; s.apiTitle = "Change Propagation…"; s.apiGroup = "AI and Rights"
        case .chainOfTitle: s.menu = .tools; s.submenu = "commandGroup.aIAndRights"; s.apiTitle = "Chain of Title…"; s.apiGroup = "AI and Rights"
        case .comfyUI: s.menu = .tools; s.submenu = "commandGroup.integrations"; s.apiTitle = "ComfyUI…"; s.apiGroup = "Integrations"
        case .toggleComments: s.apiTitle = "Show or Hide Comments on the Canvas"; s.apiGroup = "Integrations"
        case .refreshComments: s.apiTitle = "Refresh Comments"; s.apiGroup = "Integrations"
        // The package's save panel; K2g1's timeline.export writes it into an approved folder.
        case .exportFinalCutPackage: s.menu = .file; s.submenu = "commandGroup.export"; s.agent = .none(.pending(operation: "timeline.export"))
            s.apiTitle = "Final Cut Package…"; s.apiGroup = "Export"
        case .exportProjectPackage: s.menu = .file; s.scope = .workspace; s.agent = .operation("project.exportPackage")
            s.apiTitle = "Export Project…"; s.apiGroup = "Project"
        case .importProjectPackage: s.menu = .file; s.scope = .workspace; s.agent = .operation("project.importPackage")
            s.apiTitle = "Import Project…"; s.apiGroup = "Project"
        case .unreturnedEdits: s.menu = .file; s.apiTitle = "Edits That Did Not Come Back…"; s.apiGroup = "Project"
        case .projectSettings: s.menu = .tools; s.submenu = "commandGroup.project"; s.apiTitle = "Project Settings…"; s.apiGroup = "Project"
        case .world3D: s.menu = .tools; s.submenu = "commandGroup.integrations"; s.apiTitle = "3D Worlds…"; s.apiGroup = "Project"
        case .members: s.menu = .tools; s.submenu = "commandGroup.project"; s.apiTitle = "Project Members…"; s.apiGroup = "Project"
        // ⌘, opens the app's own Inställningar window.
        case .workspaceSettings: s.menu = .app; key(",", [.command, .option]); s.scope = .workspace; s.apiTitle = "Workspace Settings…"; s.apiGroup = "Workspace"
        case .analytics: s.menu = .tools; s.scope = .workspace; s.apiTitle = "Workspace Analytics…"; s.apiGroup = "Workspace"
        case .workspaceAssets: s.menu = .tools; s.scope = .workspace; s.apiTitle = "All Assets in the Workspace…"; s.apiGroup = "Workspace"
        case .newProject: s.menu = .file; key("n", [.command, .shift]); s.scope = .workspace; s.apiTitle = "New Project…"; s.apiGroup = "Project"
        case .newProjectFromTemplate: s.menu = .file; s.scope = .workspace; s.apiTitle = "New Project from Template…"; s.apiGroup = "Project"
        // Opens the manual on Flimmer's site in the browser (`FlimmerLinks.manual`), with or without a window.
        // Not for agents: it brings the browser forward, which Flimmer does only on the user's press
        // (DirectActivationTests), and changes nothing an agent works with; the guide names the manual.
        case .helpManual: s.menu = .help; s.scope = .app; s.agent = .none(.view); s.apiTitle = "Flimmer Manual"; s.apiGroup = "Help"
        case .formatBold, .formatItalic, .formatUnderline:
            s.menu = .format; s.modes = [.screenplay]; s.edits = true; s.agent = .none(.pending(operation: "scripts.write"))
            key(id == .formatBold ? "b" : id == .formatItalic ? "i" : "u")
            s.apiTitle = id == .formatBold ? "Bold" : id == .formatItalic ? "Italic" : "Underline"; s.apiGroup = "Format"

        // Ordna
        case .duplicate: canvasEdit("canvas.duplicate"); key("d"); s.apiTitle = "Duplicate"
        case .group: canvasEdit("canvas.group"); key("g", [.command, .option]); s.apiTitle = "Group"
        case .ungroup: canvasEdit("canvas.ungroup"); key("g", [.command, .option, .shift]); s.apiTitle = "Ungroup"
        case .collapseGroup: canvasEdit("canvas.updateNode+collapsed"); s.apiTitle = "Collapse or Expand Group"
        case .bringToFront: canvasEdit("canvas.order"); key("]"); s.apiTitle = "Bring to Front"
        case .bringForward: canvasEdit("canvas.order"); key("]", [.command, .option]); s.viewKey = "]"; s.apiTitle = "Bring Forward"
        case .sendBackward: canvasEdit("canvas.order"); key("[", [.command, .option]); s.viewKey = "["; s.apiTitle = "Send Backward"
        case .sendToBack: canvasEdit("canvas.order"); key("["); s.apiTitle = "Send to Back"
        case .lock: canvasEdit("canvas.updateNode+locked"); key("l", [.command, .shift]); s.apiTitle = "Lock or Unlock"
        case .snapSelectionToGrid: canvasEdit("canvas.snapToGrid"); s.apiTitle = "Snap to Grid"
        // Submenus that need a choice (a layout, a canvas): the menu and the canvas's own menu, not ⌘K.
        case .arrangeAutomatically: canvasEdit("canvas.layout"); s.inPalette = false; s.apiTitle = "Arrange Automatically"
        case .newPortal: canvasEdit("canvas.addPortal"); s.viewKey = "W"; s.apiTitle = "New Portal"
        case .portalFromSelection: canvasEdit("canvas.portalFromNodes"); s.apiTitle = "Create Portal from Selection"
        case .moveToCanvas: canvasEdit("canvas.moveToCanvas"); s.inPalette = false; s.apiTitle = "Move to Canvas"
        case .shotsFromSelection: canvasEdit("shots.fromNodes"); key("t", [.command, .shift]); s.apiTitle = "Create Shots from Selection"

        // Visa
        case .zoomIn: s.menu = .view; key("+"); s.hiddenShortcut = KeyShortcut("="); s.modes = [.canvas, .timeline]; s.agent = .none(.view); s.apiTitle = "Zoom In"; s.apiGroup = "View"
        case .zoomOut: s.menu = .view; key("-"); s.modes = [.canvas, .timeline]; s.agent = .none(.view); s.apiTitle = "Zoom Out"; s.apiGroup = "View"
        case .actualSize: s.menu = .view; key("0", [.command, .shift]); s.modes = [.canvas]; s.agent = .none(.view); s.apiTitle = "Actual Size"; s.apiGroup = "View"
        case .showGrid: s.menu = .view; s.viewKey = "G"; s.modes = [.canvas]; s.agent = .none(.view); s.apiTitle = "Show Grid"; s.apiGroup = "View"
        case .snapToGrid: s.menu = .view; s.modes = [.canvas]; s.agent = .none(.view); s.apiTitle = "Snap to Grid"; s.apiGroup = "View"
        case .showMinimap: s.menu = .view; s.viewKey = "M"; s.modes = [.canvas]; s.agent = .none(.view); s.apiTitle = "Show Minimap"; s.apiGroup = "View"
        case .backToParent: s.menu = .view; s.viewKey = "⌘↑"; s.modes = [.canvas]; s.agent = .none(.pending(operation: "canvas.enter"))
            s.apiTitle = "Back to the Parent Canvas"; s.apiGroup = "View"
        // ⌘L puts the cursor in the prompt, like the address field of a browser.
        case .writePrompt: s.menu = .view; key("l"); s.modes = [.canvas]; s.agent = .none(.view); s.apiTitle = "Write a Prompt"; s.apiGroup = "View"

        // The board's keys
        case .toolSelect: board("V", edits: false); s.apiTitle = "Select Tool"
        case .toolPan: board("H", edits: false); s.apiTitle = "Hand Tool"
        case .toolPen: board("P"); s.apiTitle = "Pen"
        case .toolArrow: board("A"); s.apiTitle = "Arrow"
        case .toolRectangle: board("R"); s.apiTitle = "Rectangle"
        case .toolEllipse: board("O"); s.apiTitle = "Ellipse"
        case .toolLine: board("L"); s.apiTitle = "Line"
        case .newText: board("T", .pending(operation: "canvas.addText")); s.apiTitle = "New Text"
        // A node's own menu; it needs the node, so not ⌘K.
        case .openInLightbox: s.contexts = [.canvasNode]; s.modes = [.canvas]; s.agent = .none(.view); s.inPalette = false
            s.apiTitle = "Open in Lightbox"; s.apiGroup = "Canvas"
        case .playAudioNode: s.contexts = [.canvasNode]; s.modes = [.canvas]; s.agent = .none(.audience); s.inPalette = false
            s.apiTitle = "Play or Pause"; s.apiGroup = "Canvas"   // a toggle, like timelinePlay: the node's menu says Pause while it plays

        // Tidslinje. The keys without ⌘ are the timeline's own (its key monitor and the play button):
        // as key equivalents of the menu bar they would take Space and ⌥↑ from a text field.
        case .timelinePlay: timeline(.none(.audience)); s.viewKey = "Space"; s.apiTitle = "Play or Pause"
        case .timelineToStart: timeline(.operation("timeline.seek")); s.viewKey = "Home"; s.apiTitle = "To the Start"
        case .timelineToEnd: timeline(.operation("timeline.seek")); s.viewKey = "End"; s.apiTitle = "To the End"
        case .timelinePreviousEdit: timeline(.operation("timeline.seek")); s.apiTitle = "Previous Edit"
        case .timelineNextEdit: timeline(.operation("timeline.seek")); s.apiTitle = "Next Edit"
        case .timelineSplit: timeline(.none(.pending(operation: "audio.split")), edits: true); key("b"); s.apiTitle = "Split at the Playhead"
        // Beslut 6: the sound clips' bin comes first.
        case .timelineDeleteClips: timeline(.none(.pending(operation: "audio.trash")), edits: true); s.viewKey = "⌫"; s.apiTitle = "Delete Selected Clips"
        case .timelineToggleTakes: timeline(.none(.pending(operation: "takeGroups.update")), edits: true); s.viewKey = "⌥T"; s.apiTitle = "Show or Hide Takes"
        // ⌥↑ ⌥↓ step through the takes while the timeline has the keys, a step at a time: not ⌘K.
        case .timelinePreviousTake: timeline(.none(.pending(operation: "takeGroups.update")), edits: true); s.viewKey = "⌥↑"; s.inPalette = false
            s.apiTitle = "Previous Take"
        case .timelineNextTake: timeline(.none(.pending(operation: "takeGroups.update")), edits: true); s.viewKey = "⌥↓"; s.inPalette = false
            s.apiTitle = "Next Take"
        case .timelineSnap: timeline(.none(.view)); s.apiTitle = "Snap to Edges"
        case .timelineFollow: timeline(.none(.view)); s.apiTitle = "Follow the Playhead"
        case .timelineAddSound: timeline(.operation("audio.applySiblingPlan"), edits: true); s.apiTitle = "Add Sound"
        case .timelineVideoAudio: timeline(.none(.view)); s.apiTitle = "Sound from Video Takes"
        // Beslut 7: rendering lives in the session first.
        case .timelineRender: timeline(.none(.pending(operation: "timeline.render"))); s.apiTitle = "Render Video…"

        // Arkiv › Exportera
        case .exportFCPXML, .exportEDL, .exportResolve:
            s.menu = .file; s.submenu = "commandGroup.export"; s.modes = [.timeline]; s.agent = .none(.pending(operation: "timeline.export")); s.apiGroup = "Export"
            s.apiTitle = id == .exportFCPXML ? "Final Cut Pro / Premiere (FCPXML)…" : id == .exportEDL ? "EDL (CMX 3600)…" : "DaVinci Resolve (XML)…"
        case .exportSubtitlesSRT, .exportSubtitlesVTT:
            s.menu = .file; s.submenu = "commandGroup.export"; s.modes = [.timeline]; s.agent = .none(.pending(operation: "subtitles.get")); s.apiGroup = "Export"
            s.apiTitle = id == .exportSubtitlesSRT ? "Subtitles (SRT)…" : "Subtitles (WebVTT)…"

        // Format › Element: ⌘1–⌘6 while the script text has the keys (Final Draft; the owner's decision of 2026-11-26).
        case .elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue, .elementParenthetical, .elementTransition:
            let index = (CommandRegistry.elements.firstIndex(of: id) ?? 0) + 1
            s.menu = .format; s.submenu = "menu.element"; key("\(index)"); s.keyContext = .scriptText; s.modes = [.screenplay]; s.edits = true
            s.agent = .none(.pending(operation: "scripts.write")); s.apiGroup = "Format"
            s.apiTitle = ["Scene Heading", "Action", "Character", "Dialogue", "Parenthetical", "Transition"][index - 1]

        case .animaticPlay: s.agent = .none(.audience); s.inPalette = false; s.apiTitle = "Play the Animatic"; s.apiGroup = "Sound and Animatic"

        // Verktyg › Manus. Opening a tool's panel beside the script is looking and costs nothing,
        // as the sheets (`history`, `voiceover`): commands.run. What is paid in a panel stays
        // the user's click there, behind its own price question.
        case .screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches, .screenplayStructure,
             .screenplayVersions, .screenplayComments:
            s.menu = .tools; s.submenu = "commandGroup.screenplay"; s.modes = [.screenplay]; s.apiGroup = "Screenplay"
            s.apiTitle = ["AI Writer", "Dramaturg", "Rewrite", "Breakdown", "Branches", "Scene Overview", "Versions", "Comments"][
                screenplayPanels.firstIndex(of: id) ?? 0]

        // Arkiv, after Nytt projekt: what the shot views had only as buttons.
        // Ny shot is made at once in the scene (the button's, else the selected one), as Ny lapp
        // is: commands.run does it (AgentOperation.changingCommands). Ny scen… and Ny story… ask
        // for a name the user types: the agent's way is the operation still missing.
        case .newShot: s.menu = .file; s.modes = shotViews; s.edits = true; s.apiTitle = "New Shot"; s.apiGroup = "Shots"
        case .newScene: s.menu = .file; s.modes = shotViews; s.edits = true; s.agent = .none(.pending(operation: "scenes.create"))
            s.apiTitle = "New Scene…"; s.apiGroup = "Shots"
        case .newStory: s.menu = .file; s.modes = shotViews; s.edits = true; s.agent = .none(.pending(operation: "stories.create"))
            s.apiTitle = "New Story…"; s.apiGroup = "Shots"
        // The project's trash of stories, scenes and shots: opening the sheet is looking (what is
        // restored in it is its own window action, `stories.restore` and the others).
        case .projectTrash: s.menu = .file; s.modes = shotViews; s.edits = true; s.apiTitle = "Project Trash…"; s.apiGroup = "Shots"
        case .exportStoryboardPDF: s.menu = .file; s.submenu = "commandGroup.export"; s.modes = [.storyboard]
            s.agent = .none(.pending(operation: "storyboard.exportPdf")); s.apiTitle = "Storyboard as PDF…"; s.apiGroup = "Export"
        }
        return s
    }

    /// The script's tools in the order of their panels (the app's `ScreenplayPanel.allCases`).
    public static let screenplayPanels: [CommandID] = [.screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown,
                                                        .screenplayBranches, .screenplayStructure, .screenplayVersions, .screenplayComments]

    /// Verktyg › Manus, in the menu's order: every command whose submenu is `commandGroup.screenplay`.
    public static let screenplayMenu: [CommandID] = screenplayPanels

    /// Arkiv's items after Nytt projekt, in the menu's order (the shot views' own).
    public static let fileNewItems: [CommandID] = [.newShot, .newScene, .newStory, .projectTrash]

    /// The views that show the shots, their scenes and stories: the canvas's filmstrip, the
    /// storyboard and the shot list.
    public static let shotViews: Set<WorkMode> = [.canvas, .storyboard, .shotList]

    /// The script's elements in the order of their keys (`ScreenplayElement.allCases`: ⌘1–⌘6).
    public static let elements: [CommandID] = [.elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue,
                                               .elementParenthetical, .elementTransition]

    public static func element(_ id: CommandID) -> ScreenplayElement? {
        elements.firstIndex(of: id).map { ScreenplayElement.allCases[$0] }
    }
}

/// What a command started that lands after the window's state is set (Uppdatera kommentarer
/// loads the pins, Ny shot makes the shot): the project window's `run` returns it instead of
/// starting a task of its own. The menu bar and ⌘K run it in a task;
/// `commands.run` awaits it, so that its answer comes after the work has landed.
public typealias CommandWork = @MainActor () async -> Void
