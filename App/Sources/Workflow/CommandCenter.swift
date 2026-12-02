import SwiftUI
import SparkKit

// MARK: - What the views in front publish

/// The timeline's commands while it is in front (`TimelineScreen`): the Tidslinje menu, the
/// timeline's exports and ⌘+ ⌘− ⌘0 for it. `run` goes through the timeline's own functions.
struct TimelineCommands {
    let state: TimelineCommandState
    /// The timeline's switches: snapping, following the playhead, the video takes' sound.
    let isOn: (CommandID) -> Bool
    let run: (CommandID) -> Void
}

extension FocusedValues {
    @Entry var timelineCommands: TimelineCommands?
}

/// Whether the script's text has the keys: there ⌘1–⌘6 set the element (Final Draft; the owner
/// 2026-11-26), and the modes' items show no key. Set by `ScreenplayTextView`.
@MainActor @Observable
final class ScriptTextFocus {
    static let shared = ScriptTextFocus()
    var isFocused = false
}

// MARK: - A command run from a view's own button

/// What a view's own button stands on when it runs a registry command: the
/// scene of the storyboard's Ny shot, the story of the scene menu's Ny scen…, or that it is a
/// switch (the script's Kommentarer and Versioner close what they opened). Empty: the window's
/// own (the selected scene, its story), as the menu bar, ⌘K and commands.run run it.
struct CommandSubject: Equatable {
    var scene: String?
    var story: String?
    var toggles = false
}

/// A registry command run from a view's own button: the project window's `CommandTarget.perform`,
/// the menu bar's way, so the button and the menu are one code path (
/// AgentCoverageSourceTests). Outside a project window there is nothing to run it: the sound.
struct RunCommand {
    var perform: @MainActor (CommandID, CommandSubject) -> Void = { _, _ in PlaybackMute.alert() }

    @MainActor func callAsFunction(_ id: CommandID, on subject: CommandSubject = CommandSubject()) { perform(id, subject) }
}

extension EnvironmentValues {
    @Entry var runCommand = RunCommand()
}

// MARK: - The window in front, as the registry sees it

/// The window in front: what the registry needs to say whether a command can run, and the way
/// each command is run, through the functions the window has.
@MainActor
struct CommandTarget {
    var project: ProjectCommandContext?
    var browser: BrowserCommandContext?
    var canvas: CanvasModel?
    var prompt: PromptBarModel?
    var timeline: TimelineCommands?
    /// What a view's own button stands on (`RunCommand`); empty from the menu bar and ⌘K.
    var subject = CommandSubject()

    var keyContext: CommandSpec.Context? {
        project?.mode == .screenplay && ScriptTextFocus.shared.isFocused ? .scriptText : nil
    }

    var state: CommandState {
        let mode = project.flatMap { WorkMode(rawValue: $0.mode.rawValue) }
        return CommandState(hasWorkspace: browser?.hasWorkspace == true, canCreateProjects: browser?.canCreateProjects ?? true,
                            canExportSelection: browser?.canExportSelection == true, hasProject: project != nil,
                            canEdit: project?.session.canEdit == true, mode: mode, keyContext: keyContext,
                            canvas: mode == .canvas ? canvas.map(CanvasCommandState.init) : nil,
                            timeline: mode == .timeline ? timeline?.state : nil,
                            hasScript: project?.hasScript == true, stories: project?.session.store.stories.count ?? 0,
                            scenes: project?.session.store.scenes.count ?? 0)
    }

    func availability(_ id: CommandID) -> CommandAvailability { CommandRegistry.availability(id, in: state) }

    /// The key where the keys are now (nil: the key goes to another command there).
    func shortcut(_ id: CommandID) -> KeyboardShortcut? {
        CommandRegistry.shortcut(for: id, in: keyContext).map(KeyboardShortcut.init)
    }

    /// The registry's commands the canvas runs.
    static let canvasCommands: Set<CommandID> = [
        .duplicate, .group, .ungroup, .collapseGroup, .bringToFront, .bringForward, .sendBackward, .sendToBack, .lock,
        .snapSelectionToGrid, .newPortal, .portalFromSelection, .shotsFromSelection, .actualSize, .showGrid, .snapToGrid,
        .showMinimap, .backToParent, .writePrompt, .toolSelect, .toolPan, .toolPen, .toolArrow, .toolRectangle, .toolEllipse,
        .toolLine, .newText,
    ]

    /// Ticked in the menu.
    func isOn(_ id: CommandID) -> Bool {
        switch id {
        case .showGrid: canvas?.showGrid ?? true
        case .snapToGrid: canvas?.snapToGrid ?? false
        case .showMinimap: canvas?.showMinimap ?? true
        case .timelineSnap, .timelineFollow, .timelineVideoAudio: timeline?.isOn(id) ?? false
        case .formatBold, .formatItalic, .formatUnderline:
            project?.mode == .screenplay && ScreenplayFormatState.shared.active.contains(Self.mark(id))
        default: id.mode.map { project?.mode == $0 } ?? false
        }
    }

    /// Runs the command, asking the registry again: a command that went off since the menu was
    /// drawn (or the palette's row was built) gives the system's sound instead of doing nothing.
    func perform(_ id: CommandID) {
        guard availability(id).isOn else { PlaybackMute.alert(); return }
        if id.spec.scope == .app { AppCommand.run(id); return }
        if id.spec.scope == .workspace { browser?.run(id); return }
        switch id {
        // ⌘+ ⌘− ⌘0 zoom the view in front: the canvas or the timeline.
        case .zoomIn, .zoomOut, .zoomToFit:
            if project?.mode == .timeline { timeline?.run(id); return }
            switch id {
            case .zoomIn: canvas?.zoomIn()
            case .zoomOut: canvas?.zoomOut()
            default: project?.run(id)
            }
        case .elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue, .elementParenthetical, .elementTransition:
            // After a menu or the palette has closed, so the editor has the keys again.
            if let element = CommandRegistry.element(id) { DispatchQueue.main.async { ScreenplayElementAction.send(element) } }
        case _ where Self.canvasCommands.contains(id):
            performOnCanvas(id)
        case _ where id.spec.modes == [.timeline]:
            timeline?.run(id)
        case .openInLightbox, .playAudioNode, .animaticPlay:
            // The node's own menu and the animatic's sheet run these.
            break
        default:
            project?.runOn(id, subject)
        }
    }

    private func performOnCanvas(_ id: CommandID) {
        guard let canvas else { return }
        let selection = canvas.selection
        switch id {
        case .duplicate: _ = canvas.duplicate(selection)
        case .group: _ = canvas.groupSelection()
        case .ungroup: canvas.ungroupSelection()
        case .collapseGroup: for group in canvas.selectedGroups { canvas.toggleCollapse(group.id) }
        case .bringToFront: canvas.bringToFront(selection)
        case .bringForward: canvas.bringForward(selection)
        case .sendBackward: canvas.sendBackward(selection)
        case .sendToBack: canvas.sendToBack(selection)
        case .lock: canvas.toggleLock(selection)
        case .snapSelectionToGrid: canvas.snapNodesToGrid(selection)
        case .newPortal: _ = canvas.addWormhole(centredAt: canvas.placementCenter)
        case .portalFromSelection: _ = canvas.createWormhole(from: selection)
        case .shotsFromSelection: project?.session.createShotsFromSelection()
        case .actualSize: canvas.resetZoom()
        case .showGrid: canvas.showGrid.toggle()
        case .snapToGrid: canvas.snapToGrid.toggle()
        case .showMinimap: canvas.showMinimap.toggle()
        case .backToParent: if !canvas.navigateBack() { PlaybackMute.alert() }
        case .writePrompt: prompt?.requestFocus()
        case .toolSelect: canvas.tool = .select
        case .toolPan: canvas.tool = .pan
        case .toolPen: canvas.tool = .pen
        case .toolArrow: canvas.tool = .arrow
        case .toolRectangle: canvas.tool = .rectangle
        case .toolEllipse: canvas.tool = .ellipse
        case .toolLine: canvas.tool = .line
        case .newText: canvas.addTextLabel()
        default: break
        }
    }

    static func mark(_ id: CommandID) -> ScreenplayMark.Kind {
        id == .formatBold ? .bold : id == .formatItalic ? .italic : .underline
    }
}

/// The commands that need no window (`CommandSpec.Scope.app`), run from the menu bar or ⌘K.
enum AppCommand {
    static func run(_ id: CommandID) {
        switch id {
        // activation: Hjälp › Flimmers manual, on the user's press of the menu item or ⌘K's row;
        // the manual's first page on Flimmer's site, in the browser.
        case .helpManual: NSWorkspace.shared.open(FlimmerLinks.manual)
        default: break
        }
    }
}

/// The focused values of the window in front, for a menu item.
@MainActor
struct FocusedCommandTarget: DynamicProperty {
    @FocusedValue(\.projectCommands) private var project
    @FocusedValue(\.browserCommands) private var browser
    @FocusedValue(\.canvasModel) private var canvas
    @FocusedValue(\.promptBarModel) private var prompt
    @FocusedValue(\.timelineCommands) private var timeline

    var target: CommandTarget { CommandTarget(project: project, browser: browser, canvas: canvas, prompt: prompt, timeline: timeline) }
}

// MARK: - A command as a menu item

/// One command as a menu item, from the registry: its title, icon, the shortcut where the keys
/// are, and off with the reason as its help (which AppKit shows as the item's tooltip and
/// VoiceOver reads).
struct CommandButton: View {
    let id: CommandID
    /// A title for the item's state (Lås upp, Fäll ut grupp); the command's own otherwise.
    var title: String?
    var icon: String?
    /// False in the toolbar's copy of a menu: a shortcut never fires twice.
    var showsShortcut = true
    private var focused = FocusedCommandTarget()

    init(_ id: CommandID, title: String? = nil, icon: String? = nil, showsShortcut: Bool = true) {
        self.id = id
        self.title = title
        self.icon = icon
        self.showsShortcut = showsShortcut
    }

    var body: some View {
        let target = focused.target
        Button(title ?? id.title, systemImage: icon ?? id.icon) { target.perform(id) }
            .keyboardShortcut(showsShortcut ? target.shortcut(id) : nil)
            .disabled(reason: target.availability(id).reason)
    }
}

/// The registry's hidden second keys (`CommandSpec.hiddenShortcut`: ⌘= for Zooma in, block
/// hidden buttons in the project window, so the key runs the command for the view in
/// front through the same target as the menu bar's ⌘+ (the canvas or the timeline), while no
/// menu item shows it. A key equivalent of the window comes before the canvas's own keyDown.
struct HiddenCommandKeys: View {
    let target: () -> CommandTarget

    var body: some View {
        ForEach(CommandRegistry.hiddenShortcuts, id: \.id) { item in
            Button(item.id.title) { target().perform(item.id) }
                .keyboardShortcut(KeyboardShortcut(item.key))
                .hidden()
                .accessibilityHidden(true)
        }
    }
}

/// A command that is on or off (a view, a switch, a format) as a ticked menu item.
struct CommandToggle: View {
    let id: CommandID
    var title: String?
    /// What a change does, when it is not the command itself (the side panel's tabs toggle).
    var action: (() -> Void)?
    var isOn: (() -> Bool)?
    private var focused = FocusedCommandTarget()

    init(_ id: CommandID, title: String? = nil, isOn: (() -> Bool)? = nil, action: (() -> Void)? = nil) {
        self.id = id
        self.title = title
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        let target = focused.target
        Toggle(isOn: Binding(get: { isOn?() ?? target.isOn(id) },
                             set: { _ in if let action, target.availability(id).isOn { action() } else { target.perform(id) } })) {
            Label(title ?? id.title, systemImage: id.icon)
        }
        .keyboardShortcut(target.shortcut(id))
        .disabled(reason: target.availability(id).reason)
    }
}

extension View {
    /// Off with the reason as the item's help: a command is never grey without saying why
    /// (post 33). The one place a command's control is disabled.
    func disabled(reason: UnavailableReason?) -> some View {
        disabled(reason != nil).help(reason?.text ?? "")
    }
}
