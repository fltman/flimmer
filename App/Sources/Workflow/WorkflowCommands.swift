import SwiftUI
import SparkKit

/// Every command of a Flimmer window is a `CommandID` of SparkKit's `CommandRegistry` (block
/// its menu, shortcut, the views it applies to, the reason it is off and what an agent has
/// for it are there. Here are the parts that are the app's: the title, the group, the icon and
/// the palette's search words. The old name stays for the code that runs the commands.
typealias WorkflowCommand = CommandID

extension CommandID {
    /// The commands ⌘K, the Kortkommandon window and the agent's list are built from, in their
    /// order (nothing is hidden until tried: the series' provider rules).
    static var offered: [WorkflowCommand] { CommandRegistry.catalogue }

    var mode: ProjectScreen.Mode? {
        switch self {
        case .modeCanvas: .canvas
        case .modeStoryboard: .storyboard
        case .modeShotList: .shotList
        case .modeTimeline: .timeline
        case .modeScreenplay: .screenplay
        case .modeProduction: .production
        default: nil
        }
    }

    static func mode(_ mode: ProjectScreen.Mode) -> WorkflowCommand {
        switch mode {
        case .canvas: .modeCanvas
        case .storyboard: .modeStoryboard
        case .shotList: .modeShotList
        case .timeline: .modeTimeline
        case .screenplay: .modeScreenplay
        case .production: .modeProduction
        }
    }

    var title: String {
        switch self {
        case .modeCanvas: L("command.modeCanvas")
        case .modeStoryboard: L("command.modeStoryboard")
        case .modeShotList: L("command.modeShotList")
        case .modeTimeline: L("command.modeTimeline")
        case .modeScreenplay: L("command.modeScreenplay")
        case .modeProduction: L("command.modeProduction")
        case .panelLibrary: L("command.panelLibrary")
        case .panelChat: L("command.panelChat")
        case .panelCopilot: L("command.panelCopilot")
        case .panelPrompts: L("command.panelPrompts")
        case .togglePanel: L("command.togglePanel")
        case .commandPalette: L("command.commandPalette")
        case .zoomToFit: L("command.zoomToFit")
        case .assetSearch: L("command.assetSearch")
        case .newStickyNote: L("command.newStickyNote")
        case .history: L("command.history")
        case .lookDev: L("command.lookDev")
        case .voiceover: L("command.voiceover")
        case .radioPlay: L("command.radioPlay")
        case .animatic: L("command.animatic")
        case .scriptToAnimatic: L("command.scriptToAnimatic")
        case .screenplayRelations: L("command.screenplayRelations")
        case .screenplayAppearances: L("command.screenplayAppearances")
        case .screenplaySpaceLens: L("command.screenplaySpaceLens")
        case .projectCost: L("command.projectCost")
        case .scouts: L("command.scouts")
        case .time: L("command.time")
        case .exportPresets: L("command.exportPresets")
        case .promptHistory: L("command.promptHistory")
        case .suggestions: L("command.suggestions")
        case .changes: L("command.changes")
        case .chainOfTitle: L("command.chainOfTitle")
        case .comfyUI: L("command.comfyUI")
        case .toggleComments: L("command.toggleComments")
        case .refreshComments: L("command.refreshComments")
        case .exportFinalCutPackage: L("command.exportFinalCutPackage")
        case .exportProjectPackage: L("command.exportProjectPackage")
        case .importProjectPackage: L("command.importProjectPackage")
        case .unreturnedEdits: L("command.unreturnedEdits")
        case .projectSettings: L("command.projectSettings")
        case .world3D: L("command.world3D")
        case .members: L("command.members")
        case .workspaceSettings: L("command.workspaceSettings")
        case .analytics: L("command.analytics")
        case .workspaceAssets: L("command.workspaceAssets")
        case .newProject: L("command.newProject")
        case .newProjectFromTemplate: L("command.newProjectFromTemplate")
        case .formatBold: L("command.formatBold")
        case .formatItalic: L("command.formatItalic")
        case .formatUnderline: L("command.formatUnderline")
        case .duplicate: L("canvas.duplicate")
        case .group: L("canvas.group")
        case .ungroup: L("canvas.ungroup")
        case .collapseGroup: L("canvas.collapseGroup")
        case .bringToFront: L("canvas.bringToFront")
        case .bringForward: L("canvas.bringForward")
        case .sendBackward: L("canvas.sendBackward")
        case .sendToBack: L("canvas.sendToBack")
        case .lock: L("canvas.lock")
        case .snapSelectionToGrid: L("canvas.snapToGrid")
        case .arrangeAutomatically: L("canvas.arrangeAutomatically")
        case .newPortal: L("canvas.newPortal")
        case .portalFromSelection: L("canvas.portalFromSelection")
        case .moveToCanvas: L("canvas.moveToCanvas")
        case .shotsFromSelection: L("command.shotsFromSelection")
        case .zoomIn: L("canvas.zoomIn")
        case .zoomOut: L("canvas.zoomOut")
        case .actualSize: L("canvas.actualSize")
        case .showGrid: L("canvas.showGrid")
        case .snapToGrid: L("canvas.snapToGrid")
        case .showMinimap: L("canvas.showMinimap")
        case .backToParent: L("canvas.backToParent")
        case .writePrompt: L("canvas.writePrompt")
        case .toolSelect: L("command.toolSelect")
        case .toolPan: L("command.toolPan")
        case .toolPen: L("command.toolPen")
        case .toolArrow: L("command.toolArrow")
        case .toolRectangle: L("command.toolRectangle")
        case .toolEllipse: L("command.toolEllipse")
        case .toolLine: L("command.toolLine")
        case .newText: L("command.newText")
        case .openInLightbox: L("command.openInLightbox")
        case .playAudioNode: L("canvas.menu.play")
        case .timelinePlay: L("timeline.play")
        case .timelineToStart: L("timeline.toStart")
        case .timelineToEnd: L("command.timelineToEnd")
        case .timelinePreviousEdit: L("command.timelinePreviousEdit")
        case .timelineNextEdit: L("command.timelineNextEdit")
        case .timelineSplit: L("timeline.split")
        case .timelineDeleteClips: L("command.timelineDeleteClips")
        case .timelineToggleTakes: L("command.timelineToggleTakes")
        case .timelinePreviousTake: L("command.timelinePreviousTake")
        case .timelineNextTake: L("command.timelineNextTake")
        case .timelineSnap: L("timeline.snap")
        case .timelineFollow: L("timeline.follow")
        case .timelineAddSound: L("timeline.addSound")
        case .timelineVideoAudio: L("command.timelineVideoAudio")
        case .timelineRender: L("timeline.renderVideo")
        case .exportFCPXML: TimelineExportFormat.fcpxml.title + "…"
        case .exportEDL: TimelineExportFormat.edl.title + "…"
        case .exportResolve: TimelineExportFormat.davinci.title + "…"
        case .exportSubtitlesSRT: L("command.exportSubtitlesSRT")
        case .exportSubtitlesVTT: L("command.exportSubtitlesVTT")
        case .elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue, .elementParenthetical, .elementTransition:
            CommandRegistry.element(self)?.title ?? ""
        case .animaticPlay: L("command.animaticPlay")
        case .screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches, .screenplayStructure,
             .screenplayVersions, .screenplayComments:
            ScreenplayPanel(command: self)?.title ?? ""
        case .newShot: L("shots.newShot")
        case .newScene: L("command.newScene")
        case .newStory: L("shots.newStory")
        case .projectTrash: L("command.projectTrash")
        case .exportStoryboardPDF: L("command.exportStoryboardPDF")
        case .helpManual: L("command.helpManual")
        }
    }

    /// Group shown as the palette row's subtitle.
    var group: String {
        switch self {
        case .modeCanvas, .modeStoryboard, .modeShotList, .modeTimeline, .modeScreenplay, .modeProduction: L("commandGroup.view")
        case .panelLibrary, .panelChat, .panelCopilot, .panelPrompts, .togglePanel: L("commandGroup.sidePanel")
        case .commandPalette, .zoomToFit: L("commandGroup.view")
        case .assetSearch, .newStickyNote, .history, .lookDev: L("commandGroup.tools")
        case .voiceover, .radioPlay, .animatic, .scriptToAnimatic: L("commandGroup.soundAndAnimatic")
        case .screenplayRelations, .screenplayAppearances, .screenplaySpaceLens: L("commandGroup.screenplay")
        case .projectCost: L("commandGroup.production")
        case .scouts, .time, .exportPresets: L("commandGroup.production")
        case .promptHistory, .suggestions, .changes, .chainOfTitle: L("commandGroup.aIAndRights")
        case .comfyUI, .toggleComments, .refreshComments: L("commandGroup.integrations")
        case .exportFinalCutPackage: L("commandGroup.export")
        case .exportProjectPackage, .importProjectPackage: L("commandGroup.project")
        case .projectSettings, .world3D, .members, .newProject, .newProjectFromTemplate, .unreturnedEdits: L("commandGroup.project")
        case .workspaceSettings, .analytics, .workspaceAssets: L("commandGroup.workspace")
        case .formatBold, .formatItalic, .formatUnderline: L("commandGroup.format")
        case .duplicate, .group, .ungroup, .collapseGroup, .bringToFront, .bringForward, .sendBackward, .sendToBack, .lock,
             .snapSelectionToGrid, .arrangeAutomatically, .newPortal, .portalFromSelection, .moveToCanvas, .shotsFromSelection: L("menu.arrange")
        case .zoomIn, .zoomOut, .actualSize, .showGrid, .snapToGrid, .showMinimap, .backToParent, .writePrompt: L("commandGroup.view")
        case .toolSelect, .toolPan, .toolPen, .toolArrow, .toolRectangle, .toolEllipse, .toolLine, .newText,
             .openInLightbox, .playAudioNode: L("projectMode.canvas")
        case .timelinePlay, .timelineToStart, .timelineToEnd, .timelinePreviousEdit, .timelineNextEdit, .timelineSplit,
             .timelineDeleteClips, .timelineToggleTakes, .timelinePreviousTake, .timelineNextTake, .timelineSnap, .timelineFollow,
             .timelineAddSound, .timelineVideoAudio, .timelineRender: L("menu.timeline")
        case .exportFCPXML, .exportEDL, .exportResolve, .exportSubtitlesSRT, .exportSubtitlesVTT: L("commandGroup.export")
        case .elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue, .elementParenthetical, .elementTransition: L("commandGroup.format")
        case .animaticPlay: L("commandGroup.soundAndAnimatic")
        case .screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches, .screenplayStructure,
             .screenplayVersions, .screenplayComments: L("commandGroup.screenplay")
        case .newShot, .newScene, .newStory, .projectTrash: L("commandGroup.shots")
        case .exportStoryboardPDF: L("commandGroup.export")
        case .helpManual: L("commandGroup.help")
        }
    }

    /// The command's title and group in the agent API: English, from the registry.
    var apiTitle: String { spec.apiTitle }
    var apiGroup: String { spec.apiGroup }

    var icon: String {
        switch self {
        case .modeCanvas, .modeStoryboard, .modeShotList, .modeTimeline, .modeScreenplay, .modeProduction:
            mode?.icon ?? "square"
        case .panelLibrary: "books.vertical"
        case .panelChat: "bubble.left.and.bubble.right"
        case .panelCopilot: "sparkles"
        case .panelPrompts: "text.badge.star"
        case .togglePanel: "sidebar.right"
        case .commandPalette: "command"
        case .zoomToFit: "arrow.up.left.and.arrow.down.right"
        case .assetSearch: "magnifyingglass"
        case .newStickyNote: "note.text.badge.plus"
        case .history: "clock.arrow.circlepath"
        case .lookDev: "paintpalette"
        case .voiceover: "waveform.badge.mic"
        case .radioPlay: "theatermasks"
        case .animatic: "film.stack"
        case .scriptToAnimatic: "wand.and.sparkles"
        case .screenplayRelations: "point.3.connected.trianglepath.dotted"
        case .screenplayAppearances: "tablecells"
        case .screenplaySpaceLens: "cube.transparent"
        case .projectCost: "chart.bar"
        case .scouts: "mappin.and.ellipse"
        case .time: "clock"
        case .exportPresets: "square.and.arrow.up.on.square"
        case .promptHistory: "text.badge.star"
        case .suggestions: "sparkles"
        case .changes: "point.3.filled.connected.trianglepath.dotted"
        case .chainOfTitle: "checkmark.seal"
        case .comfyUI: "point.3.connected.trianglepath.dotted"
        case .toggleComments: "mappin.and.ellipse"
        case .refreshComments: "arrow.clockwise"
        case .exportFinalCutPackage: "shippingbox"
        case .exportProjectPackage: "square.and.arrow.up"
        case .importProjectPackage: "square.and.arrow.down"
        case .unreturnedEdits: "arrow.uturn.backward.circle"
        case .projectSettings: "film"
        case .world3D: "cube.transparent"
        case .members: "person.2"
        case .workspaceSettings: "slider.horizontal.3"
        case .analytics: "chart.bar.xaxis"
        case .workspaceAssets: "photo.stack"
        case .newProject: "plus"
        case .newProjectFromTemplate: "rectangle.stack.badge.plus"
        case .formatBold: "bold"
        case .formatItalic: "italic"
        case .formatUnderline: "underline"
        case .duplicate: "plus.square.on.square"
        case .group: "rectangle.dashed"
        case .ungroup: "rectangle.dashed.badge.record"
        case .collapseGroup: "rectangle.compress.vertical"
        case .bringToFront: "square.3.layers.3d.top.filled"
        case .bringForward: "square.2.layers.3d.top.filled"
        case .sendBackward: "square.2.layers.3d.bottom.filled"
        case .sendToBack: "square.3.layers.3d.bottom.filled"
        case .lock: "lock"
        case .snapSelectionToGrid: "squareshape.split.3x3"
        case .arrangeAutomatically: "wand.and.rays"
        case .newPortal: "circle.circle"
        case .portalFromSelection: "circle.circle.fill"
        case .moveToCanvas: "arrow.right.circle"
        case .shotsFromSelection: "arrow.up.to.line"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .actualSize: "1.magnifyingglass"
        case .showGrid: "grid"
        case .snapToGrid: "squareshape.split.3x3"
        case .showMinimap: "map"
        case .backToParent: "chevron.up"
        case .writePrompt: "sparkles"
        case .toolSelect: "cursorarrow"
        case .toolPan: "hand.raised"
        case .toolPen: "pencil.tip"
        case .toolArrow: "arrow.up.right"
        case .toolRectangle: "rectangle"
        case .toolEllipse: "circle"
        case .toolLine: "line.diagonal"
        case .newText: "textformat"
        case .openInLightbox: "arrow.up.left.and.arrow.down.right"
        case .playAudioNode: "play.fill"
        case .timelinePlay: "play.fill"
        case .timelineToStart: "backward.end.fill"
        case .timelineToEnd: "forward.end.fill"
        case .timelinePreviousEdit: "backward.frame"
        case .timelineNextEdit: "forward.frame"
        case .timelineSplit: "scissors"
        case .timelineDeleteClips: "trash"
        case .timelineToggleTakes: "square.stack.3d.down.right"
        case .timelinePreviousTake: "chevron.up"
        case .timelineNextTake: "chevron.down"
        case .timelineSnap: "dot.squareshape.split.2x2"
        case .timelineFollow: "arrow.right.to.line"
        case .timelineAddSound: "waveform.badge.plus"
        case .timelineVideoAudio: "speaker.wave.2.fill"
        case .timelineRender: "film"
        case .exportFCPXML, .exportEDL, .exportResolve: "square.and.arrow.up"
        case .exportSubtitlesSRT, .exportSubtitlesVTT: "captions.bubble"
        case .elementSceneHeading, .elementAction, .elementCharacter, .elementDialogue, .elementParenthetical, .elementTransition: "text.alignleft"
        case .animaticPlay: "play.fill"
        case .screenplayWriter, .screenplayDramaturg, .screenplayRewrite, .screenplayBreakdown, .screenplayBranches, .screenplayStructure,
             .screenplayVersions, .screenplayComments:
            ScreenplayPanel(command: self)?.icon ?? "text.page"
        case .newShot: "plus.rectangle.on.rectangle"
        case .newScene: "film"
        case .newStory: "books.vertical"
        case .projectTrash: "trash"
        case .exportStoryboardPDF: "doc.richtext"
        case .helpManual: "book"
        }
    }

    /// Synonyms and English names the palette also matches.
    var keywords: [String] {
        switch self {
        case .modeCanvas: ["vy", "läge", "duk", "board"] // i18n:ok search words in both languages, never shown
        case .modeStoryboard: ["vy", "läge", "bildmanus", "rutor"] // i18n:ok search words in both languages, never shown
        case .modeShotList: ["vy", "läge", "shotlista", "tagningslista", "tabell"] // i18n:ok search words in both languages, never shown
        case .modeTimeline: ["vy", "läge", "timeline", "klipp", "redigering", "nle"] // i18n:ok search words in both languages, never shown
        case .modeScreenplay: ["vy", "läge", "screenplay", "script", "skriva"] // i18n:ok search words in both languages, never shown
        case .modeProduction: ["vy", "läge", "schema", "kalender", "inspelning", "production"] // i18n:ok search words in both languages, never shown
        case .panelLibrary: ["sidopanel", "karaktärer", "platser", "rekvisita", "library"] // i18n:ok search words in both languages, never shown
        case .panelChat: ["sidopanel", "chatt", "meddelanden", "team", "chat"] // i18n:ok search words in both languages, never shown
        case .panelCopilot: ["sidopanel", "assistent", "ai", "fråga"] // i18n:ok search words in both languages, never shown
        case .panelPrompts: ["sidopanel", "prompter", "prompt history", "återanvänd", "favoriter"] // i18n:ok search words in both languages, never shown
        case .togglePanel: ["inspector", "panel", "sidebar"] // i18n:ok search words in both languages, never shown
        case .commandPalette: ["palette", "sök", "kommandon"] // i18n:ok search words in both languages, never shown
        case .zoomToFit: ["zoom", "fit", "passa", "anpassa", "översikt", "canvas"] // i18n:ok search words in both languages, never shown
        case .assetSearch: ["bilder", "video", "taggar", "assets", "search", "hitta"] // i18n:ok search words in both languages, never shown
        case .newStickyNote: ["sticky", "note", "anteckning", "post-it"] // i18n:ok search words in both languages, never shown
        case .history: ["history", "versions", "ångra", "återställ", "snapshot", "sparade canvasar", "saved canvases"] // i18n:ok search words in both languages, never shown
        case .lookDev: ["look-dev", "lookdev", "moodboard", "stil", "stilreferens", "palett", "färger", "style", "style reference"] // i18n:ok search words in both languages, never shown
        case .voiceover: ["voiceover", "berättarröst", "speaker", "tts", "röst", "ljud"] // i18n:ok search words in both languages, never shown
        case .radioPlay: ["radio play", "radioteater", "ljuddrama", "röster", "ljud"] // i18n:ok search words in both languages, never shown
        case .animatic: ["animatic", "förhandsvisning", "previz", "ljud"] // i18n:ok search words in both languages, never shown
        case .scriptToAnimatic: ["manus", "animatic", "hörspel", "scener", "shots", "pipeline", "flöde"] // i18n:ok search words in both languages, never shown
        case .screenplayRelations: ["relationer", "graf", "karta", "karaktärer", "platser", "relationship", "graph", "nätverk"] // i18n:ok search words in both languages, never shown
        case .screenplayAppearances: ["medverkan", "matris", "karaktärer", "scener", "appearances", "repliker", "rollista"] // i18n:ok search words in both languages, never shown
        case .screenplaySpaceLens: ["rumslig", "lins", "rum", "energi", "dramaturg", "analys", "space", "spatial"] // i18n:ok search words in both languages, never shown
        case .projectCost: ["kostnad", "pengar", "budget", "utgifter", "kronor"] // i18n:ok search words in both languages, never shown
        case .scouts: ["scouts", "location", "platser", "rek", "inspelningsplats"] // i18n:ok search words in both languages, never shown
        case .time: ["time", "tidrapportering", "timmar", "tid"] // i18n:ok search words in both languages, never shown
        case .exportPresets: ["export presets", "exportera", "batch", "leverans", "format"] // i18n:ok search words in both languages, never shown
        case .promptHistory: ["prompt history", "prompter", "mallar", "templates", "betyg"] // i18n:ok search words in both languages, never shown
        case .suggestions: ["ai suggestions", "förslag", "shots", "idéer"] // i18n:ok search words in both languages, never shown
        case .changes: ["changes", "ändringar", "sprid", "propagation", "beroenden"] // i18n:ok search words in both languages, never shown
        case .chainOfTitle: ["chain of title", "rättigheter", "licens", "ip", "upphovsrätt"] // i18n:ok search words in both languages, never shown
        case .comfyUI: ["comfy", "workflow", "noder", "integration"] // i18n:ok search words in both languages, never shown
        case .toggleComments: ["comments", "pins", "nålar", "kommentera"] // i18n:ok search words in both languages, never shown
        case .refreshComments: ["comments", "ladda om"] // i18n:ok search words in both languages, never shown
        /* i18n:ok search words in both languages, never shown */ case .exportFinalCutPackage: ["exportera", "export", "final cut", "fcpxml", "paket", "package", "zip", "media", "klipprogram",
                                      "premiere", "tidslinje"] // i18n:ok search words in both languages, never shown
        /* i18n:ok search words in both languages, never shown */ case .exportProjectPackage: ["exportera", "export", "projektpaket", "flimmerproject", "flytta", "move", "annan mac",
                                "server", "säkerhetskopia", "package"] // i18n:ok search words in both languages, never shown
        /* i18n:ok search words in both languages, never shown */ case .importProjectPackage: ["importera", "import", "projektpaket", "flimmerproject", "öppna", "flytta", "move",
                                "annan mac", "server", "package"] // i18n:ok search words in both languages, never shown
        /* i18n:ok search words in both languages, never shown */ case .unreturnedEdits: ["glimmer", "jämmer", "jammer", "photoshop", "arbetskopia", "arbetskopior", "länkad", "redigering",
                                "hämta in", "försvann", "unreturned", "linked", "edits", "working copy"] // i18n:ok search words in both languages, never shown
        /* i18n:ok search words in both languages, never shown */ case .projectSettings: ["bildfrekvens", "upplösning", "fps", "frame rate", "bilder per sekund", "format", "23,976", "25",
                                "1080p", "4k", "project settings", "tidkod"] // i18n:ok search words in both languages, never shown
        case .world3D: ["3d", "world", "punktmoln", "värld"] // i18n:ok search words in both languages, never shown
        case .members: ["members", "roller", "behörighet", "bjud in", "team"] // i18n:ok search words in both languages, never shown
        case .workspaceSettings: ["settings", "preferences", "workspace", "inställningar", "api-nycklar", "modeller"] // i18n:ok search words in both languages, never shown
        case .analytics: ["analytics", "workspace", "statistik", "kostnader", "aktivitet", "genereringar"] // i18n:ok search words in both languages, never shown
        case .workspaceAssets: ["assets", "tillgångar", "bilder", "video", "bibliotek", "flytta", "alla projekt"] // i18n:ok search words in both languages, never shown
        case .newProject: ["new project", "skapa projekt"] // i18n:ok search words in both languages, never shown
        case .newProjectFromTemplate: ["template", "mall", "mallar", "skapa projekt"] // i18n:ok search words in both languages, never shown
        case .formatBold: ["bold", "fet", "fetstil", "manus", "format"] // i18n:ok search words in both languages, never shown
        case .formatItalic: ["italic", "kursiv", "kursivera", "manus", "format"] // i18n:ok search words in both languages, never shown
        case .formatUnderline: ["underline", "understruken", "understrykning", "manus", "format"] // i18n:ok search words in both languages, never shown
        case .screenplayWriter: ["manus", "verktyg", "skribent", "ai", "chatt", "writer", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayDramaturg: ["manus", "verktyg", "dramaturg", "analys", "struktur", "analysis", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayRewrite: ["manus", "verktyg", "omskrivning", "skriv om", "rewrite", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayBreakdown: ["manus", "verktyg", "breakdown", "uppdelning", "rekvisita", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayBranches: ["manus", "verktyg", "grenar", "gren", "branches", "alternativ", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayStructure: ["manus", "verktyg", "struktur", "akter", "structure", "scener", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayVersions: ["manus", "versioner", "historik", "versions", "script"] // i18n:ok search words in both languages, never shown
        case .screenplayComments: ["manus", "kommentarer", "kommentera", "comments", "script"] // i18n:ok search words in both languages, never shown
        case .newShot: ["shot", "ny", "skapa", "storyboard", "shotlista", "new shot"] // i18n:ok search words in both languages, never shown
        case .newScene: ["scen", "ny", "skapa", "scene", "new scene"] // i18n:ok search words in both languages, never shown
        case .newStory: ["story", "berättelse", "ny", "skapa", "new story"] // i18n:ok search words in both languages, never shown
        case .projectTrash: ["papperskorg", "trash", "återställ", "raderade", "scener", "shots"] // i18n:ok search words in both languages, never shown
        case .exportStoryboardPDF: ["storyboard", "pdf", "exportera", "export", "skriv ut", "print"] // i18n:ok search words in both languages, never shown
        case .helpManual: ["manual", "hjälp", "help", "handbok", "dokumentation", "documentation", "webb", "web"] // i18n:ok search words in both languages, never shown
        default: []
        }
    }

    /// The menu bar's key equivalent, from the registry, if the command has one.
    var shortcut: KeyboardShortcut? { spec.shortcut.map(KeyboardShortcut.init) }

    /// "⌥⌘P" – modifiers in the system's order, then the key.
    var shortcutLabel: String? { spec.shortcut?.label }

    var paletteItem: PaletteItem {
        PaletteItem(id: id, kind: .action, title: title, subtitle: group, keywords: keywords,
                    shortcut: shortcutLabel, icon: icon)
    }
}

extension KeyboardShortcut {
    /// The registry's key as SwiftUI's.
    init(_ key: KeyShortcut) {
        var modifiers: EventModifiers = []
        if key.modifiers.contains(.command) { modifiers.insert(.command) }
        if key.modifiers.contains(.option) { modifiers.insert(.option) }
        if key.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if key.modifiers.contains(.control) { modifiers.insert(.control) }
        let equivalent: KeyEquivalent = switch key.key {
        case KeyShortcut.space: .space
        case KeyShortcut.upArrow: .upArrow
        case KeyShortcut.downArrow: .downArrow
        case KeyShortcut.escape: .escape
        default: KeyEquivalent(key.key.first ?? " ")
        }
        self.init(equivalent, modifiers: modifiers)
    }
}

extension View {
    /// Applies the command's shortcut, if it has one.
    @ViewBuilder
    func shortcut(of command: WorkflowCommand) -> some View {
        if let shortcut = command.shortcut { keyboardShortcut(shortcut) } else { self }
    }
}

/// State shared between the project browser and the open project, so commands in the
/// project (palette, shortcuts) can switch project, open workspace settings and so on.
@Observable
final class WorkflowNavigation {
    /// The list, tied to the side the API works on (SparkKit `SideProjectList`, block export B4):
    /// a switch of mode forgets the old side's list, and it is read again from the new side.
    let list = SideProjectList()
    /// Projects in the current workspace, for "Öppna projekt" in the palette.
    var projects: [Project] {
        get { list.projects }
        set { list.projects = newValue }
    }
    /// Whether `projects` has been read from the server at least once. Until then an unknown
    /// id is not "no such project" (the agent API answers 409 "projektet laddas", not 404).
    var projectsLoaded: Bool {
        get { list.loaded }
        set { list.loaded = newValue }
    }
    /// The side the list was read from, the server or this Mac's helper, and whether it was the
    /// offline copy (the server did not answer): a project from it opens only on that side
    /// (SparkKit `ProjectElsewhere`, block export B3).
    var projectsListedOn: AppMode? { list.listedOn }
    var projectsFromCache: Bool { list.fromCache }
    /// The project the window did not open because it is on the other side: the list says where
    /// it is, with "Byt tillbaka …" when that can work.
    var elsewhere: ProjectElsewhere?
    /// The project shown in the detail column. Every change goes through the open project's
    /// question before it is ended (SparkKit `ProjectSelectionGate` and `ProjectCloseGuard`; fix
    /// block 1b): canvas changes not saved yet are saved first, and the old project stays (and
    /// is marked again in the sidebar) when the user chooses Avbryt. Reading it also reads the
    /// gate's `remarks`, so that a view bound to it is drawn again when the old one stays.
    var selection: Project.ID? {
        get {
            _ = gate.remarks
            return gate.shown
        }
        set { gate.request(newValue) }
    }
    /// The open project's way out (`selection` goes through it; so do a switch of workspace and
    /// an invite that opens its workspace, by `gate.leave`).
    let gate = ProjectSelectionGate()
    var showSettings = false
    /// Set by the prompt bar's ”Lägg till API-nyckel…”: the settings sheet opens on its API keys.
    var settingsOpenOnKeys = false
    var showNewProject = false
    var showTemplates = false
    var showAnalytics = false
    var showAssets = false
    /// A script the palette asked for; the screenplay screen selects it and clears this.
    var requestedScriptId: Script.ID?
    /// The relationship graph or appearances matrix a command asked for; the open script shows it and clears this.
    var requestedScreenplayLens: ScreenplayLens?

    // MARK: Putting a project in the trash

    /// The project the user asked to put in the trash (the list's context menu, the project's
    /// own menu): the browser shows the question (`ProjectTrashQuestionSheet`).
    var trashRequest: Project?
    var showWorkspaceTrash = false

    // MARK: Project packages

    /// The project the user asked to export as a package (Arkiv, the list's menu, the palette):
    /// the browser asks where to save (`ProjectPackageFlow`).
    var packageExportRequest: Project?
    /// Arkiv › Importera projekt…: the browser opens the file panel.
    var packageImportRequest = false
    /// Raised when the project list must be read again (a project came back from the trash). An
    /// agent's import reads it with `AgentController.BrowserHandle.reload` and waits.
    var projectListChanged = 0
    /// The user's role in the arbetsyta, and whether the server has the trash for projects
    /// (`ServerInfo.projectTrash`): what decides who is offered it (`ProjectTrashQuestion.offered`).
    var workspaceRole: WorkspaceRole?
    var serverHasProjectTrash = false

    func offersTrash(_ project: Project) -> Bool {
        ProjectTrashQuestion.offered(projectRole: project.myRole, workspaceRole: workspaceRole, serverHasProjectTrash: serverHasProjectTrash)
    }

    // MARK: A project that went to the trash

    /// The notice for the project that was closed because it went to the trash while it was
    /// open (`ProjectTrashedSheet`); nil when there is nothing to say.
    var trashedNotice: ProjectTrashedNotice?
    /// What the open project has that the server never got; set by `ProjectScreen` while a
    /// project is open, read at the moment the project is closed under the user.
    var openProjectUnsaved: (() -> UnsavedWork)?
    /// The open project's `ProjectAccess` (block 403→404), for the signals the browser hears: the
    /// list read again without it. Set by `ProjectScreen` while the project is open.
    var openProjectAccess: (projectId: Project.ID, report: (ProjectAccess.Signal) -> Void)?

    /// The server said that a project went to the trash (`project:trashed`, from the user or
    /// from someone else): it leaves the list, and if it is the open one it is closed with a
    /// notice that says who did it and what had not been saved.
    func projectTrashed(_ change: ProjectTrashChange, myUserId: String?) {
        // The project was already closed because its connection was (the canvas channel says
        // so before the event does): the notice now learns who did it.
        if var notice = trashedNotice, notice.projectId == change.projectId {
            let named = ProjectTrashedNotice(change, fallbackName: notice.projectName, myUserId: myUserId, unsaved: notice.unsaved)
            notice.byName = named.byName; notice.byMe = named.byMe; notice.knownTrashed = true
            trashedNotice = notice
        }
        guard let index = projects.firstIndex(where: { $0.id == change.projectId }) else { return }
        let project = projects[index]
        if selection == project.id {
            trashedNotice = ProjectTrashedNotice(change, fallbackName: project.name, myUserId: myUserId,
                                                 unsaved: openProjectUnsaved?() ?? .none)
            // Nothing to save to (a trashed project takes nothing): closed at once, no question.
            gate.force(nil)
        }
        projects.remove(at: index)
    }

    /// A switch of mode: the sheets that point at the old side's projects or
    /// workspace close, and so does the notice of a project that went to its trash.
    func closeSheetsOfTheOldSide() {
        trashRequest = nil
        packageExportRequest = nil
        trashedNotice = nil
        showNewProject = false
        showTemplates = false
        showSettings = false
        showAnalytics = false
        showAssets = false
        showWorkspaceTrash = false
        requestedScriptId = nil
        requestedScreenplayLens = nil
    }

    /// The project belongs to the other side: its window opens nothing and
    /// closes, and the list says where it is.
    func projectIsElsewhere(_ notice: ProjectElsewhere) {
        elsewhere = notice
        gate.force(nil)
    }

    /// The open project is gone from the server without an event having said so yet (its
    /// canvas channel was closed as trashed, or a save was answered "not found"): closed with
    /// what is known. `projectTrashed` fills in who did it when the event arrives.
    func openProjectGone(_ projectId: Project.ID, knownTrashed: Bool) {
        // The open project's own access decides, once, after its saves have landed (block 403→404).
        if !knownTrashed, let access = openProjectAccess, access.projectId == projectId, selection == projectId {
            access.report(.projectNotFound)
            return
        }
        guard selection == projectId, let index = projects.firstIndex(where: { $0.id == projectId }) else { return }
        trashedNotice = ProjectTrashedNotice(projectId: projectId, projectName: projects[index].name, knownTrashed: knownTrashed,
                                             unsaved: openProjectUnsaved?() ?? .none)
        // Gone from the server: nothing to save to, so no wait and no question.
        gate.force(nil)
        projects.remove(at: index)
    }

    // MARK: A project the user lost access to (block 403→404)

    /// The open project was closed because the user no longer reaches it (SparkKit
    /// `ProjectAccessClose` has run: the saves on their way landed and the unsaved is counted): the
    /// notice, the window closed with no question, the project out of the list, and the list read
    /// again so that the journal's banner comes from the server's own answer. A notice already
    /// there for it (the trash event came first) is not counted again; it gets the exports.
    func projectAccessLost(_ loss: ProjectAccessLoss) {
        if var notice = trashedNotice, notice.projectId == loss.projectId {
            if notice.rescue == nil { notice.rescue = loss.notice.rescue }
            if notice.screenplay == nil { notice.screenplay = loss.screenplay }
            trashedNotice = notice
            return
        }
        trashedNotice = loss.notice
        if selection == loss.projectId { gate.force(nil) }
        projects.removeAll { $0.id == loss.projectId }
        projectListChanged += 1
    }

    /// A later signal said more about why (`ProjectAccess.onRefined`): the open notice's words.
    func refineAccessNotice(_ projectId: Project.ID, _ reason: ProjectAccess.Reason) {
        guard var notice = trashedNotice, notice.projectId == projectId else { return }
        notice.refine(reason)
        trashedNotice = notice
    }
}
