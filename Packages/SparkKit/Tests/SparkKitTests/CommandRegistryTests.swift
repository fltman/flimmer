import Foundation
import Testing
@testable import SparkKit

/// One registry for every command of a Flimmer window (5
/// 6, 14 and 25): the menu bar, ⌘K, the Kortkommandon window and the agent API are built from it.
@MainActor
@Suite(.swedish) struct CommandRegistryTests {
    typealias S = CommandSpec
    /// What plays or reaches a device: the user's, never commands.run.
    nonisolated static let audience: Set<CommandID> = [.timelinePlay, .playAudioNode, .animaticPlay]

    // 1
    @Test func everyCommandHasAnAgentCounterpart() {
        let ops = Set(AgentOperations.all.map(\.name))
        for c in CommandRegistry.all {
            switch c.agent {
            case .operation(let name): #expect(ops.contains(name), "\(c.id): no operation \(name)")
            case .command: #expect(!Self.audience.contains(c.id), "\(c.id): what plays is never commands.run")
            case .none(let why): #expect(Exemption.ruleCodes.contains(why.code), "\(c.id)")
            }
            #expect(!c.apiTitle.isEmpty && !c.apiGroup.isEmpty, "\(c.id) has an English name for agents")
        }
        // The gaps are counted from the registry, keyed on the missing operation.
        #expect(CommandRegistry.knownGaps["canvas.group"] == ["group"])
        #expect(CommandRegistry.knownGaps["scripts.write"]?.isSuperset(of: ["formatBold", "elementCharacter"]) == true)
        // Today's catalogue is all there, with today's names for commands.run, in today's order.
        for name in ["modeCanvas", "newStickyNote", "zoomToFit", "voiceover", "formatBold", "importProjectPackage"] {
            #expect(CommandID(rawValue: name) != nil, "\(name)")
        }
        #expect(CommandRegistry.catalogue.count == 50 && CommandRegistry.catalogue.first == .modeCanvas && CommandRegistry.catalogue.last == .formatUnderline)
    }

    // 2
    @Test func aShortcutBelongsToOneCommand() {
        let keyed = CommandRegistry.all.filter { $0.shortcut != nil }
        let groups = Dictionary(grouping: keyed) { "\($0.shortcut?.label ?? "")|\($0.keyContext?.rawValue ?? "")" }
        for (key, cs) in groups where cs.count > 1 {
            let ids = cs.map(\.id)
            let shared = CommandRegistry.sharedKeys.contains { Set($0) == Set(ids) }
            #expect(shared, "\(key) is \(ids)")
            if shared {   // shared only by commands that never apply in the same view
                for (a, b) in zip(cs, cs.dropFirst()) { #expect(!a.modes.isEmpty && a.modes.isDisjoint(with: b.modes), "\(a.id) and \(b.id)") }
            }
        }
        #expect(CommandRegistry.all.filter { $0.shortcut?.label == "⌘0" }.count == 1, "Zooma för att visa allt is defined once")
        #expect(CommandRegistry.spec(.formatBold).shortcut == CommandRegistry.spec(.timelineSplit).shortcut, "⌘B in two views")
        // A key the view handles itself is never also the menu's (Space would leave the text fields).
        for c in CommandRegistry.all where c.viewKey != nil { #expect(c.viewKey != c.shortcut?.label, "\(c.id)") }
        #expect(CommandRegistry.spec(.timelinePlay).shortcut == nil && CommandRegistry.spec(.timelinePreviousTake).shortcut == nil)
    }

    // 3
    @Test func noCommandTakesASystemShortcut() {
        for c in CommandRegistry.all {
            guard let s = c.shortcut, let owner = CommandRegistry.reserved[s] else { continue }
            #expect(owner == c.id, "\(s.label) is macOS's, not \(c.id)'s")
        }
        let label = { (id: CommandID) in CommandRegistry.spec(id).shortcut?.label }
        #expect(label(.group) == "⌥⌘G" && label(.ungroup) == "⌥⇧⌘G")
        #expect(label(.actualSize) == "⇧⌘0")
        #expect(label(.shotsFromSelection) == "⇧⌘T" && label(.writePrompt) == "⌘L" && label(.lock) == "⇧⌘L")
        for key in ["⌘G", "⇧⌘G", "⌘E", "⌘J", "⌥⌘D"] {
            #expect(CommandRegistry.reserved.keys.contains { $0.label == key }, "\(key) is in the list")
        }
        #expect(KeyShortcut(label: "⌥⇧⌘G") == KeyShortcut("g", [.command, .option, .shift]))
    }

    // 4
    @Test func everyCommandIsReachableFromThePalette() {
        // Left out: the palette itself, what needs the node it is on, what plays, a submenu that
        // needs a choice, and the takes' one-step keys.
        let leftOut: Set<CommandID> = [.commandPalette, .timelinePreviousTake, .timelineNextTake, .arrangeAutomatically, .moveToCanvas]
        for c in CommandRegistry.all where !c.inPalette {
            #expect(leftOut.contains(c.id) || !c.contexts.isEmpty || c.agent == .none(.audience), "\(c.id) is left out of ⌘K")
        }
        for id: CommandID in [.group, .bringToFront, .zoomIn, .showGrid, .timelineSplit, .exportEDL, .elementCharacter] {
            #expect(CommandRegistry.spec(id).inPalette, "\(id)")
        }
    }

    // 5
    @Test func theTimelineHasAMenuAndExportHasEveryFormat() {
        let timeline = Set(CommandRegistry.all.filter { $0.menu == .timeline }.map(\.id))
        #expect(timeline.isSuperset(of: [.timelinePlay, .timelineToStart, .timelineToEnd, .timelinePreviousEdit, .timelineNextEdit,
                                         .timelineSplit, .timelineDeleteClips, .timelineToggleTakes, .timelineAddSound, .timelineRender]))
        let export = Set(CommandRegistry.all.filter { $0.menu == .file && $0.submenu == "commandGroup.export" }.map(\.id))
        #expect(export.isSuperset(of: [.exportFinalCutPackage, .exportFCPXML, .exportEDL, .exportResolve, .exportSubtitlesSRT, .exportSubtitlesVTT]))
        #expect(TimelineExportFormat.allCases.count == 3, "a new format needs its command here")
        // ⌘+ ⌘− ⌘0 apply to the view in front, the timeline too.
        for id: CommandID in [.zoomIn, .zoomOut, .zoomToFit] { #expect(CommandRegistry.spec(id).modes.isSuperset(of: [.canvas, .timeline]), "\(id)") }
        // Föregående and Nästa klippgräns: the cuts of 2 s, 4 s and 1 s shots are at 0, 2, 6 and 7.
        var a = Shot(id: "a", sceneId: "sc1", name: "a"); a.duration = 2
        var b = Shot(id: "b", sceneId: "sc1", name: "b"); b.duration = 4
        var c = Shot(id: "c", sceneId: "sc2", name: "c"); c.duration = 1
        let layout = TimelineLayout(shots: [a, b, c], tracks: [])
        #expect(TimelineSnap.edit(from: 3, in: layout, forward: true) == 6 && TimelineSnap.edit(from: 3, in: layout, forward: false) == 2)
        #expect(TimelineSnap.edit(from: 6, in: layout, forward: true) == 7 && TimelineSnap.edit(from: 6, in: layout, forward: false) == 2)
        #expect(TimelineSnap.edit(from: 0, in: layout, forward: false) == nil && TimelineSnap.edit(from: 7, in: layout, forward: true) == nil)
    }

    // 9
    @Test func theShortcutsWindowIsBuiltFromTheRegistry() {
        let keys = Set(ShortcutCatalog.canvas.flatMap(\.entries).map(\.keys))
        for k in ["⌘L", "⇧⌘T", "⌥⌘G", "⌥⇧⌘G", "⇧⌘0", "⌘D", "] / ⌥⌘]", "⌘0 / F"] { #expect(keys.contains(k), "\(k)") }
        #expect(!keys.contains("⌘G") && !keys.contains("⇧⌘G"), "Gruppera left ⌘G")
        for c in CommandRegistry.all where c.modes == [.canvas] {
            if let s = c.shortcut { #expect(keys.contains { $0.contains(s.label) }, "\(c.id) \(s.label) is listed") }
            if let v = c.viewKey, c.menu != nil || c.id.rawValue.hasPrefix("tool") { #expect(keys.contains { $0.contains(v) }, "\(c.id) \(v) is listed") }
        }
    }

    // 6
    @Test func aCommandThatIsOffSaysWhyInTheWindowsLanguageAndInEnglishForAnAgent() {
        var state = CommandState(hasWorkspace: true, hasProject: true, canEdit: false, mode: .canvas)
        state.canvas = CanvasCommandState(selected: 2, locked: 0)
        #expect(CommandRegistry.availability(.group, in: state) == .off(.readOnly))
        #expect(UnavailableReason.readOnly.text == "Du har bara läsrätt i projektet.")
        #expect(UnavailableReason.readOnly.apiText.hasPrefix("read-only"), "an agent gets English in both languages")
        state.canEdit = true; state.canvas = CanvasCommandState(selected: 0, locked: 0)
        #expect(CommandRegistry.availability(.group, in: state) == .off(.noSelection))
        state.canvas = CanvasCommandState(selected: 2, locked: 2)
        #expect(CommandRegistry.availability(.group, in: state) == .off(.onlyLocked))
        state.mode = .timeline
        #expect(CommandRegistry.availability(.bringToFront, in: state) == .off(.otherView(.canvas)))
        #expect(UnavailableReason.otherView(.canvas).text == "Gäller canvasen. Byt till Canvas (⌘1).")
        #expect(CommandRegistry.availability(.formatBold, in: state) == .off(.otherView(.screenplay)))
        #expect(CommandRegistry.availability(.zoomIn, in: state) == .on, "⌘+ zooms the timeline too")
        #expect(CommandRegistry.availability(.modeCanvas, in: CommandState()) == .off(.noProject))
        #expect(CommandRegistry.availability(.newProject, in: CommandState(hasWorkspace: true, canCreateProjects: false)) == .off(.cannotCreateProjects))
        // Every reason has a text in both languages and an English one for agents.
        let reasons: [UnavailableReason] = [.noWorkspace, .cannotCreateProjects, .cannotExportSelection, .noProject, .readOnly,
                                            .noSelection, .onlyLocked, .notInGroup, .atRoot, .nothingToArrange, .noMediaSelected,
                                            .nothingUnderPlayhead, .emptyTimeline, .playing, .noClipSelected, .noTakeGroup,
                                            .noScript, .noStory, .noScenes]
            + WorkMode.allCases.map(UnavailableReason.otherView)
        for r in reasons {
            let texts = bothLanguages { r.text }
            #expect(!texts.sv.hasPrefix("reason.") && !texts.en.hasPrefix("reason.") && texts.sv != texts.en, "\(r)")
            #expect(r.apiText.rangeOfCharacter(from: CharacterSet(charactersIn: "åäöÅÄÖ")) == nil, "\(r)")
        }
    }

    // 7
    @Test func splitSaysWhichReasonItIs() {
        var state = CommandState(hasWorkspace: true, hasProject: true, canEdit: true, mode: .timeline)
        state.timeline = TimelineCommandState(duration: 30, playing: false, hasSplitTarget: false)
        let nothing = CommandRegistry.availability(.timelineSplit, in: state)
        state.canEdit = false
        let reader = CommandRegistry.availability(.timelineSplit, in: state)
        #expect(nothing == .off(.nothingUnderPlayhead) && reader == .off(.readOnly), "two reasons, two texts (the button had one)")
    }

    // 8
    @Test func scriptElementKeysBelongToTheScriptText() {
        #expect(CommandRegistry.shortcut(for: .elementCharacter, in: .scriptText)?.label == "⌘3")
        #expect(CommandRegistry.shortcut(for: .modeShotList, in: .scriptText) == nil, "the menu says what ⌘3 does in the text")
        #expect(CommandRegistry.shortcut(for: .modeShotList, in: .canvasNode)?.label == "⌘3")
        #expect(CommandRegistry.shortcut(for: .modeShotList, in: nil)?.label == "⌘3")
        #expect(CommandRegistry.shortcut(for: .elementCharacter, in: .canvasNode) == nil)
        #expect(CommandRegistry.elements.compactMap(CommandRegistry.element) == ScreenplayElement.allCases, "⌘1–⌘6 in the editor's order")
    }

    // The script's eight tools are commands of Verktyg › Manus,
    // each with a title, the screenplay view, a reason and commands.run (opening a panel is looking).
    @Test func theScriptToolsAreCommandsOfVerktygManus() {
        let tools = CommandRegistry.screenplayPanels
        #expect(tools == [.screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches,
                          .screenplayStructure, .screenplayVersions, .screenplayComments])
        #expect(Set(CommandRegistry.all.filter { $0.submenu == "commandGroup.screenplay" }.map(\.id)) == Set(CommandRegistry.screenplayMenu),
                "every command of Verktyg › Manus is in the menu, and only those")
        #expect(Set(CommandRegistry.screenplayMenu).isSuperset(of: tools))
        for id in tools {
            let spec = CommandRegistry.spec(id)
            #expect(spec.menu == .tools && spec.submenu == "commandGroup.screenplay" && spec.modes == [.screenplay], "\(id)")
            #expect(spec.agent == .command && spec.inPalette && !spec.edits && spec.shortcut == nil && spec.hiddenShortcut == nil, "\(id)")
            #expect(!spec.apiTitle.isEmpty && spec.apiGroup == "Screenplay", "\(id)")
            // Off with its reason: no project, another view, no script; on beside an open script.
            #expect(CommandRegistry.availability(id, in: CommandState()) == .off(.noProject), "\(id)")
            #expect(CommandRegistry.availability(id, in: CommandState(hasProject: true, canEdit: true, mode: .canvas)) == .off(.otherView(.screenplay)))
            #expect(CommandRegistry.availability(id, in: CommandState(hasProject: true, canEdit: true, mode: .screenplay)) == .off(.noScript))
            #expect(CommandRegistry.availability(id, in: CommandState(hasProject: true, mode: .screenplay, hasScript: true)) == .on, "a reader opens them too")
        }
        #expect(UnavailableReason.noScript.text == "Öppna ett manus först.")
        #expect(UnavailableReason.noScript.apiText.hasPrefix("no script") && UnavailableReason.noScript.code == "no_script")
    }

    // The shot views' own are in Arkiv after Nytt projekt, with no key.
    @Test func theShotViewsCommandsAreInArkiv() {
        #expect(CommandRegistry.fileNewItems == [.newShot, .newScene, .newStory, .projectTrash])
        let expected: [CommandID: CommandSpec.Agent] = [
            .newShot: .command, .newScene: .none(.pending(operation: "scenes.create")), .newStory: .none(.pending(operation: "stories.create")),
            .projectTrash: .command, .exportStoryboardPDF: .none(.pending(operation: "storyboard.exportPdf")),
        ]
        for (id, agent) in expected {
            let spec = CommandRegistry.spec(id)
            #expect(spec.menu == .file && spec.agent == agent && spec.inPalette && spec.shortcut == nil && !spec.apiTitle.isEmpty, "\(id)")
            #expect(CommandRegistry.availability(id, in: CommandState()) == .off(.noProject), "\(id)")
        }
        #expect(CommandRegistry.spec(.exportStoryboardPDF).submenu == "commandGroup.export" && CommandRegistry.spec(.exportStoryboardPDF).modes == [.storyboard])
        for id in CommandRegistry.fileNewItems {
            let spec = CommandRegistry.spec(id)
            #expect(spec.modes == CommandRegistry.shotViews && spec.edits && spec.submenu == nil, "\(id)")
            var state = CommandState(hasProject: true, canEdit: true, mode: .storyboard, stories: 1, scenes: 2)
            #expect(CommandRegistry.availability(id, in: state) == .on, "\(id)")
            state.canEdit = false
            #expect(CommandRegistry.availability(id, in: state) == .off(.readOnly), "\(id)")
            state.canEdit = true; state.mode = .timeline
            #expect(CommandRegistry.availability(id, in: state) == .off(.otherView(.canvas)), "\(id)")
        }
        // Ny scen… needs a story to go in; the storyboard's PDF a scene.
        #expect(CommandRegistry.availability(.newScene, in: CommandState(hasProject: true, canEdit: true, mode: .shotList)) == .off(.noStory))
        #expect(CommandRegistry.availability(.newShot, in: CommandState(hasProject: true, canEdit: true, mode: .shotList)) == .on,
                "Ny shot makes the first scene, as the empty shot list did")
        #expect(CommandRegistry.availability(.exportStoryboardPDF, in: CommandState(hasProject: true, mode: .storyboard)) == .off(.noScenes))
        #expect(CommandRegistry.availability(.exportStoryboardPDF, in: CommandState(hasProject: true, mode: .storyboard, scenes: 1)) == .on)
        // Ny shot changes the project by itself, so a sibling's commands.run of it is said.
        #expect(AgentOperation.changingCommands.contains("newShot") && !AgentOperation.changingCommands.contains("projectTrash"))
    }

    // The menu bar has every new command where the registry puts it (a tool without its
    // menu item fails here), and ⌘K finds them, dimmed with the reason when they cannot run.
    @Test @concurrent nonisolated func theNewCommandsAreInTheMenuBarAndThePalette() async throws {
        let menus = try AppSource.read("App/Sources/Workflow/SparkCommands.swift")
        let tools = try #require(AppSource.body(of: "struct ProjectToolsMenuItems", in: menus))
        let manus = try #require(AppSource.body(of: "Menu(L(\"commandGroup.screenplay\")", in: tools))
        #expect(manus.contains("ForEach(CommandRegistry.screenplayMenu, id: \\.self) { item($0) }"))
        let file = try #require(AppSource.body(of: "CommandGroup(after: .newItem)", in: menus))
        #expect(file.contains("ForEach(CommandRegistry.fileNewItems, id: \\.self) { projectItem($0) }"))
        let export = try #require(AppSource.body(of: "Menu(L(\"commandGroup.export\"))", in: menus))
        #expect(export.contains("projectItem(.exportStoryboardPDF)"))
        // ⌘K: every command the registry lists, with its reason when off (ProjectScreen.paletteItems).
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains("CommandID.allCases.filter { $0.spec.inPalette }") && screen.contains("item.unavailable = target.availability(command).reason?.text"))
        let canvas = CommandState(hasProject: true, canEdit: true, mode: .canvas, stories: 0, scenes: 0)
        let new: [CommandID] = CommandRegistry.screenplayPanels + [.newShot, .newScene, .newStory, .projectTrash, .exportStoryboardPDF]
        let items = new.map { id -> PaletteItem in
            var item = PaletteItem(id: id.id, title: id.rawValue, keywords: [id.spec.apiTitle])
            item.unavailable = CommandRegistry.availability(id, in: canvas).reason?.text
            return item
        }
        let dramaturg = CommandPalette.rank(items, query: "Dramaturg").items.first { $0.id == "command.screenplayDramaturg" }
        #expect(dramaturg?.unavailable == "Gäller manuset. Byt till Manus (⌘5).", "found, dimmed, with the reason")
        let scene = CommandPalette.rank(items, query: "New Scene").items.first { $0.id == "command.newScene" }
        #expect(scene?.unavailable == UnavailableReason.noStory.text)
        let shot = CommandPalette.rank(items, query: "New Shot").items.first { $0.id == "command.newShot" }
        #expect(shot != nil && shot?.unavailable == nil, "Ny shot can run on the canvas")
    }

    // ⌘= is Zooma in's second key, hidden. The menu shows ⌘+ and the project
    // window takes ⌘= as well, for the view in front; the Kortkommandon window lists ⌘+ only, as
    // the menu shows one key per item (HIG, Menus).
    @Test @concurrent nonisolated func zoomInHasAHiddenSecondKey() async throws {
        let equals = KeyShortcut("=")
        #expect(CommandRegistry.spec(.zoomIn).hiddenShortcut == equals)
        #expect(CommandRegistry.spec(.zoomIn).shortcut?.label == "⌘+", "the menu still shows ⌘+")
        #expect(CommandRegistry.hiddenShortcuts.map(\.id) == [.zoomIn], "no other command has a hidden key")
        for c in CommandRegistry.all {
            #expect(c.shortcut != equals, "\(c.id) has ⌘= in the menu")
            // A hidden key is never a menu's key, nor macOS's.
            if let hidden = c.hiddenShortcut {
                #expect(!CommandRegistry.all.contains { $0.shortcut == hidden } && CommandRegistry.reserved[hidden] == nil, "\(c.id)")
            }
        }
        // The Kortkommandon window: its sections and its menu section take `shortcut`, never the hidden key.
        let keys = ShortcutCatalog.sections.flatMap(\.entries).map(\.keys)
        #expect(keys.contains { $0.contains("⌘+") } && !keys.contains { $0.contains("⌘=") })
        #expect(try !AppSource.read("App/Sources/Canvas/ShortcutsPanel.swift").contains("hiddenShortcut"))
        // The app: the project window has the hidden keys, run through the menu bar's target.
        let center = try AppSource.read("App/Sources/Workflow/CommandCenter.swift")
        let hidden = try #require(AppSource.body(of: "struct HiddenCommandKeys", in: center))
        #expect(hidden.contains("CommandRegistry.hiddenShortcuts") && hidden.contains("target().perform(item.id)") && hidden.contains(".hidden()"))
        #expect(try AppSource.read("App/Sources/Projects/ProjectScreen.swift").contains("HiddenCommandKeys { commandTarget(session) }"))
    }

    /// Hjälp › Flimmers manual opens the manual on Flimmer's site, from the registry, with or without a
    /// window: the same site the app's other manual links go to, the menu bar's
    /// Help menu first, and never for an agent (it brings the browser forward; DirectActivationTests).
    @Test @concurrent nonisolated func theHelpMenuOpensTheManualOnTheSite() async throws {
        let spec = CommandRegistry.spec(.helpManual)
        #expect(spec.menu == .help && spec.scope == .app && spec.submenu == nil && spec.shortcut == nil)
        #expect(spec.agent == .none(.view) && spec.apiTitle == "Flimmer Manual" && spec.apiGroup == "Help")
        #expect(CommandRegistry.availability(.helpManual, in: CommandState()) == .on, "no workspace, no project: still on")
        #expect(FlimmerLinks.manual.absoluteString == "https://flimmer.brattoo.com/manual/")
        #expect(FlimmerLinks.manual.host() == FlimmerLinks.runningServerManual.host() && FlimmerLinks.runningServerManual.path.hasPrefix(FlimmerLinks.manual.path))
        let menus = try AppSource.read("App/Sources/Workflow/SparkCommands.swift")
        let help = try #require(AppSource.body(of: "CommandGroup(replacing: .help)", in: menus))
        #expect(help.contains("CommandButton(.helpManual)"))
        let center = try AppSource.read("App/Sources/Workflow/CommandCenter.swift")
        #expect(center.contains("if id.spec.scope == .app { AppCommand.run(id); return }"))
        #expect(center.contains("case .helpManual: NSWorkspace.shared.open(FlimmerLinks.manual)"))
    }
}
