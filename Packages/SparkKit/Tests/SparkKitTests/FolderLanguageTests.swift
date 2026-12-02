import Foundation
import Testing
@testable import SparkKit

/// One test per moved folder of the app (docs/DEVELOPMENT.md, "Språk"): every key the folder's
/// views look up has a Swedish and an English text, in every plural variant, and no English text
/// is the Swedish one by mistake. A text that is the same in both languages on purpose (a name,
/// a word the two languages share) is listed in `sameInBoth` with the reason.
@Suite struct FolderLanguageTests {
    enum Which: String { case app = "App/Resources/Localizable.xcstrings", kit = "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings" }

    static func catalog(_ which: Which) throws -> LocalizationTests.Catalog {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(LocalizationTests.Catalog.self, from: Data(contentsOf: root.appendingPathComponent(which.rawValue)))
    }

    static func variants(_ localized: LocalizationTests.Catalog.Localized?) -> [String: String] {
        guard let localized else { return [:] }
        if let unit = localized.stringUnit { return ["": unit.value] }
        return (localized.variations?.plural ?? [:]).mapValues(\.stringUnit.value)
    }

    /// A text with no letters outside its placeholders ("%1$@. %2$@", "%@ · %@") has nothing to translate.
    static func hasWords(_ text: String) -> Bool {
        text.replacing(/%(?:\d+\$)?(?:@|lld)/, with: "").contains { $0.isLetter }
    }

    /// The keys under the areas, each with both languages, and the English different from the Swedish.
    static func check(_ which: Which, areas: [String], sameInBoth: Set<String> = []) throws {
        let strings = try catalog(which).strings
        var unusedExceptions = sameInBoth
        for area in areas {
            let keys = strings.keys.filter { $0 == area || $0.hasPrefix(area + ".") }
            #expect(!keys.isEmpty, "\(which): no key under \(area)")
            for key in keys.sorted() {
                let swedish = variants(strings[key]?.localizations["sv"]), english = variants(strings[key]?.localizations["en"])
                #expect(!swedish.isEmpty && swedish.values.allSatisfy { !$0.isEmpty }, "\(key) has no Swedish")
                #expect(!english.isEmpty && english.values.allSatisfy { !$0.isEmpty }, "\(key) has no English")
                #expect(Set(swedish.keys) == Set(english.keys), "\(key): the plural variants differ between the languages")
                let alike = swedish.contains { variant, text in english[variant] == text && hasWords(text) }
                if sameInBoth.contains(key) {
                    unusedExceptions.remove(key)
                    #expect(alike, "\(key) is listed as the same in both languages but differs: take it out of the list")
                } else {
                    #expect(!alike, "\(key): the English text is the Swedish one (\(english.values.sorted().first ?? ""))")
                }
            }
        }
        #expect(unusedExceptions.isEmpty, "listed as the same in both languages but not under the areas: \(unusedExceptions.sorted())")
    }

    // MARK: App/Sources/Session: sign in, create an account, forgotten password, the start in local mode

    @Test func sessionFolder() throws {
        try Self.check(.app, areas: ["common", "login", "mode", "local", "recovery", "collaboration", "settings.open"],
                       sameInBoth: ["common.ok"])   // the same word
        try Self.check(.kit, areas: ["account", "appMode", "collaboration", "recovery", "localServer", "links", "server"])
    }

    /// The texts the session views build with values, in both languages.
    @Test func sessionTextsWithValues() {
        let short = bothLanguages { AccountRules.passwordProblem("kort") ?? "" }
        #expect(short.sv == "Lösenordet måste ha minst \(AccountRules.minimumPasswordLength) tecken.")
        #expect(short.en == "The password must have at least \(AccountRules.minimumPasswordLength) characters.")
        let hint = bothLanguages { String(FlimmerLinks.serverHint(lead: "«lead»").characters) }
        #expect(hint.sv == "«lead» Se Köra en egen server.")
        #expect(hint.en == "«lead» See Running Your Own Server.")
        #expect(FlimmerLinks.serverHint(lead: "x").runs.contains { $0.link == FlimmerLinks.runningServerManual })
        let failure = bothLanguages { LocalServerFailure.launch(L("localServer.detail.noPort")).message }
        #expect(failure.sv == "Den lokala servern kunde inte startas (ingen ledig port).")
        #expect(failure.en == "The local server could not be started (no free port).")
    }

    // MARK: App/Sources/Projects: the start page, the project list, new project, the trash of projects, missing files

    @Test func projectsFolder() throws {
        try Self.check(.app, areas: ["project", "projects", "start", "browser", "nameSheet", "projectMode", "sidePanel", "palette", "presence",
                                     "projectSettings", "inspector", "uploadFailures", "upload", "projectTrash", "workspaceTrash", "missingFiles"],
                       sameInBoth: ["projectMode.canvas", "projectMode.storyboard",    // the trade's words, the same in Swedish
                                    "sidePanel.copilot",                               // a name
                                    "sidePanel.picker", "projectSettings.format",      // "Panel" and "Format" are both languages' words
                                    "presence.online", "presence.status.online"])       // "3 online: …", "Online"
        try Self.check(.kit, areas: ["missingRows", "shot.defaultName", "shot.copyName"],
                       sameInBoth: ["missingRows.group.shots", "missingRows.kind.film", "shot.defaultName"])   // shot, film: the same words
    }

    // MARK: App/Sources/Settings and App/Sources/Workspace: the app's settings, the workspace's settings, keys, licenses, updates,
    // members, analytics, share links, notifications, the workspace's assets

    @Test func settingsAndWorkspaceFolders() throws {
        try Self.check(.app, areas: ["settings", "updates", "licenses", "localSettings", "providerTerms", "wsSettings", "members",
                                     "analytics", "activity", "share", "inbox", "assets"],
                       sameInBoth: ["settings.tab.server", "wsSettings.models.video", "wsSettings.models.text", "wsSettings.audio.status",
                                    "members.role.admin", "assets.type.video", "assets.prompt",
                                    "wsSettings.price.perVideo", "wsSettings.price.perUnit",                      // the same words in both languages
                                    "activity.target.shots",                           // the trade's word
                                    "settings.tab.ai"])                                // "AI" in both languages
        try Self.check(.kit, areas: ["provider.usedFor", "link", "localKeys", "autoAnalyze", "analytics", "shareLinks", "licenses",
                                     "updates", "asset.untitled", "billing"])
    }

    /// Texts of these folders that take values, in both languages.
    @Test func settingsTextsWithValues() {
        let unpriced = bothLanguages { AnalyticsOverview.costText(known: "$0.75", unpriced: 2) }
        #expect(unpriced.sv == "$0.75 + 2 utan känt pris" && unpriced.en == "$0.75 + 2 with no known price")
        let stored = bothLanguages { LocalAIKeys.storedDescription("sk-or-v1-0123456789abcdef") }
        #expect(stored.sv == "Nyckel sparad, slutar på cdef" && stored.en == "Key saved, ends in cdef")
        let link = bothLanguages { L("link.opensInBrowser", "fal.ai") }
        #expect(link.sv == "fal.ai, öppnas i webbläsaren" && link.en == "fal.ai, opens in the browser")
    }

    // MARK: App/Sources/Support, SparkApp.swift, Workflow/SparkCommands.swift and WorkflowCommands.swift: the menus

    @Test func menusAndSupportFolder() throws {
        try Self.check(.app, areas: ["command", "commandGroup", "menu", "window", "serverVersion", "demo", "paidUI", "status.spoken",
                                     "userError", "common.cannotUndo"],
                       sameInBoth: ["command.modeCanvas", "command.modeStoryboard", "command.panelCopilot", "command.animatic",   // the trade's words and a name
                                    "command.voiceover", "command.comfyUI", "commandGroup.format", "status.spoken"])
        try Self.check(.kit, areas: ["quit"])
    }

    /// The menu bar follows Apple's words in both languages, and a command's English title is the one the agent API has.
    @Test func theMenusFollowApplesWords() throws {
        let strings = try Self.catalog(.app).strings
        func both(_ key: String) -> [String] { ["sv", "en"].map { Self.variants(strings[key]?.localizations[$0])[""] ?? "" } }
        #expect(both("menu.quit") == ["Avsluta Flimmer", "Quit Flimmer"])
        #expect(both("menu.arrange") == ["Ordna", "Arrange"])
        #expect(both("commandGroup.tools") == ["Verktyg", "Tools"])
        #expect(both("common.settings") == ["Inställningar…", "Settings…"])
        #expect(both("updates.check") == ["Sök efter uppdateringar…", "Check for Updates…"])
        #expect(both("command.zoomToFit") == ["Zooma för att visa allt", "Zoom to Fit"])
        #expect(both("command.workspaceSettings") == ["Inställningar för arbetsytan…", "Workspace Settings…"])
        // Every command has a title in both languages, and three dots in the one exactly when in the other.
        for (key, entry) in strings where key.hasPrefix("command.") {
            let sv = Self.variants(entry.localizations["sv"])[""] ?? "", en = Self.variants(entry.localizations["en"])[""] ?? ""
            #expect(sv.hasSuffix("…") == en.hasSuffix("…"), "\(key)")
        }
    }

    /// "Requested by …" is in the window's language; the names of the apps are the same in both.
    @Test func requestedByIsInTheAppsLanguage() {
        let jammer = bothLanguages { SiblingRequestText.requestedBy("jammer") }
        #expect(jammer.sv == "Begärt av Jämmer" && jammer.en == "Requested by Jämmer")
        let agent = bothLanguages { SiblingRequestText.requestedBy(AgentOperation.unnamedCaller) }
        #expect(agent.sv == "Begärt av en agent" && agent.en == "Requested by an agent")
        let unknown = bothLanguages { SiblingRequestText.requestedBy("  ") }
        #expect(unknown.sv == "Begärt av en annan app" && unknown.en == "Requested by another app")
        #expect(bothLanguages { SiblingRequestText.requestedBy("klimmer") }.sv == "Begärt av klimmer")
    }

    // MARK: App/Sources/Canvas: the board, its menus and tools, the lightbox, the history, the prompt information, the shortcuts

    @Test func canvasFolder() throws {
        try Self.check(.app, areas: ["canvas", "lightbox", "history", "promptInfo", "upscaleCompare", "viewer", "shortcuts"],
                       sameInBoth: ["canvas.a11y.canvas", "canvas.default.text", "canvas.layer.portal", "canvas.live", "canvas.zoom.label",
                                    "canvas.color.orange", "canvas.filter", "lightbox.info", "lightbox.video", "upscaleCompare.original",
                                    "promptInfo.prompt", "promptInfo.seed", "promptInfo.seed.inline", "promptInfo.seed.value",
                                    "promptInfo.via"])   // the same words in both languages
        try Self.check(.kit, areas: ["canvasNode", "canvasKind", "canvasLayout", "nodeHistory", "shortcuts"],
                       sameInBoth: ["canvasKind.count.textLabel", "canvasKind.count.video", "canvasLayout.storyboard", "canvasNode.kind.film",
                                    "canvasNode.kind.portal", "canvasNode.kind.text", "canvasNode.rootCanvas", "nodeHistory.type.video"])
    }

    /// `bothLanguages` for what the main actor owns (the canvas model).
    @MainActor static func both(_ text: () -> String) -> (sv: String, en: String) {
        (Localization.$override.withValue(.swedish) { text() }, Localization.$override.withValue(.english) { text() })
    }

    /// The canvas's texts that are built from parts, in both languages: whole texts per kind and count.
    @MainActor @Test func canvasTextsWithValues() throws {
        let model = CanvasModel(nodes: [
            CanvasNode(id: "g", type: .group, x: 0, y: 0, width: 400, height: 300, data: ["label": "Akt 1", "collapsed": .bool(true)]),
            CanvasNode(id: "n1", type: .stickyNote, x: 10, y: 10, width: 100, height: 100, groupId: "g"),
            CanvasNode(id: "n2", type: .stickyNote, x: 20, y: 20, width: 100, height: 100, groupId: "g"),
            CanvasNode(id: "i1", type: .image, x: 30, y: 30, width: 100, height: 100, groupId: "g"),
        ])
        let summary = Self.both { model.groupSummary("g") }
        #expect(summary.sv == "1 bild, 2 lappar" && summary.en == "1 image, 2 sticky notes")
        let group = try #require(model.nodesByID["g"])
        let spoken = Self.both { group.spokenLabel }
        #expect(spoken.sv == "Ram: Akt 1, hopfälld" && spoken.en == "Frame: Akt 1, collapsed")
        let button = Self.both { group.spokenButtonLabel() ?? "" }
        #expect(button.sv == "Fäll ut Akt 1" && button.en == "Expand Akt 1")
        let filter = Self.both { CanvasNode.Kind.stickyNote.pluralTitle }
        #expect(filter.sv == "Lappar" && filter.en == "Sticky Notes")
        let created = Self.both { NodeHistory.createdTitle(.stickyNote) }
        #expect(created.sv == "Lapp skapad" && created.en == "Sticky note created")
        let root = Self.both { model.canvasLabel(nil) + " / " + model.canvasLabel("c9") }
        #expect(root.sv == "Canvas / Undercanvas" && root.en == "Canvas / Sub-canvas")
        let layout = Self.both { CanvasLayout.cluster.title }
        #expect(layout.sv == "Gruppera efter typ" && layout.en == "Group by Type")
        let space = Self.both { ShortcutCatalog.timeline.entries.first?.keys ?? "" }
        #expect(space.sv == "mellanslag" && space.en == "Space")
    }

    // MARK: App/Sources/Generation: the prompt bar, its options and the strip of generations

    @Test func generationFolder() throws {
        try Self.check(.app, areas: ["promptBar", "promptOptions", "generation"],
                       sameInBoth: ["generation.failure.help", "promptBar.format", "promptBar.format.named", "promptBar.length.value",
                                    "promptBar.mode.video", "promptOptions.focalLength.spoken"])   // the same words in both languages
        try Self.check(.kit, areas: ["generation", "provider.display"])
    }

    /// The prompt bar's notice and the names of jobs in both languages.
    @Test func generationTextsWithValues() {
        let blocked = bothLanguages { GenerationAvailability.noModels.message ?? "" }
        #expect(blocked.sv == "Inga modeller är tillgängliga. Lägg till en API-nyckel för att generera.")
        #expect(blocked.en == "No models are available. Add an API key to generate.")
        let missing = bothLanguages { GenerationAvailability.missingKey(.openai).message ?? "" }
        #expect(missing.en == "Add an API key for OpenAI to generate, or choose another model.")
        let other = bothLanguages { ProviderName.display("custom") }
        #expect(other.sv == "Egna modeller" && other.en == "Custom Models")
    }

    // MARK: App/Sources/Shots: the storyboard, the shot list and its board, the shot's inspector, takes, clips, comments, the trash

    @Test func shotsFolder() throws {
        try Self.check(.app, areas: ["trashSheet", "board", "dueDate", "shotGenerate", "clips", "shots", "storyboard", "shotList",
                                     "shotInspector", "comments", "count.scenes.app", "count.shots.app"],
                       sameInBoth: ["board.column.spoken", "board.status", "count.shots.app", "dueDate.label", "dueDate.named",
                                    "shotInspector.title", "shots.defaultName.story", "shots.number.spoken", "shots.scene.spoken",
                                    "shots.seconds.short", "shots.take.number", "shots.take.spoken", "shots.take.spoken.video",
                                    "shots.takes.count", "shots.takes.header", "shots.takes.header.clip",
                                    "trashSheet.section.shots", "trashSheet.section.stories"])   // the trade's words: shot, take, story, deadline
        try Self.check(.kit, areas: ["shotStatus", "shotType", "shotPriority"], sameInBoth: ["shotType.pov"])
    }

    /// The shots' statuses and types in both languages.
    @Test func shotTitlesInBothLanguages() {
        let status = bothLanguages { ShotStatus.needsReview.title }
        #expect(status.sv == "Granskas" && status.en == "In Review")
        let type = bothLanguages { ShotType.closeUp.title }
        #expect(type.sv == "Närbild" && type.en == "Close-up")
        let priority = bothLanguages { ShotPriority.high.title }
        #expect(priority.sv == "Hög" && priority.en == "High")
    }

    // MARK: App/Sources/Timeline: the timeline, its tracks and clips, the audio editor, Edit in Jämmer, the render and the package

    @Test func timelineFolder() throws {
        try Self.check(.app, areas: ["timeline", "render", "audioEditor", "jammerEdit", "packageExportJob", "takeGroups"],
                       sameInBoth: ["audioEditor.fadeIn", "render.estimatedSize.value", "timeline.row.video", "timeline.segment.label",
                                    "timeline.shot.help", "timeline.track.solo.spoken",   // "In", "Video", "Solo", units: the same words
                                    "timeline.takes.menu",    // "Takes": the trade's word in both (docs/GLOSSARY.md)
                                    "takeGroups.action.chooseTake"])   // "Takes…", the same word
        try Self.check(.kit, areas: ["clip", "frameRate", "frameSize", "linkedAudio", "shotLength", "timelineExport", "track",
                                     "packageExport", "render", "jammerEdit", "workflow", "mediaDownload", "takeGroups"],
                       sameInBoth: ["mediaDownload.defaultName.video"])
    }

    /// The names the timeline gives new content are in the app's language, and its built texts are whole.
    @MainActor @Test func timelineTextsWithValues() {
        let tracks = [TimelineTrack(id: "a", name: "Ljud 1", position: 0), TimelineTrack(id: "b", name: "Audio 2", position: 1)]
        let name = Self.both { TimelineTrack.nextName(after: tracks) }
        #expect(name.sv == "Ljud 3" && name.en == "Audio 3")
        let locked = Self.both { LinkedAudio.unlockOfferTitle(tracks) }
        #expect(locked.sv == "Ljud som följer shoten ligger i de låsta spåren ”Ljud 1” och ”Audio 2”")
        #expect(locked.en == "Sound that follows the shot is in the locked tracks “Ljud 1” and “Audio 2”")
        let rate = Self.both { FrameRate(num: 24000, den: 1001).title }
        #expect(rate.sv == "23,976 bilder/s" && rate.en == "23.976 fps")
        let undo = Self.both { LinkedAudioTakes.actionName }
        #expect(undo.sv == "Take från Jämmer" && undo.en == "Take from Jämmer")
        let file = Self.both { PackageExport.fileName(project: " ") }
        #expect(file.sv == "Projekt – Final Cut-paket.zip" && file.en == "Project – Final Cut Package.zip")
    }

    // MARK: App/Sources/ProductionTools: versions, chain of title, change propagation, ComfyUI, comment pins, export presets,
    // Photoshop and the siblings' links, prompt history, location scouting, shot suggestions, templates, time report, unreturned edits

    @Test func productionToolsFolder() throws {
        try Self.check(.app, areas: ["assetVersions", "chainOfTitle", "changes", "comfyUI", "commentPins", "exportPresets", "photoshop",
                                     "promptHistory", "scouts", "suggestions", "siblingEdit", "templates", "timeTracking", "unreturned"],
                       sameInBoth: ["assetVersions.version", "chainOfTitle.status.spoken", "comfyUI.error", "exportPresets.preset.youtube",
                                    "exportPresets.sampleShot", "templates.category.animation", "templates.category.film", "templates.shot",
                                    "templates.shots", "timeTracking.person"])   // names, "Status", "Version", "Person", "Film", "Animation": the same words
        try Self.check(.kit, areas: ["assetVersion", "changeSource", "changeStatus", "exportFormat", "watermarkPosition", "exportQuality",
                                     "exportPresets", "promptSort", "scoutStatus", "suggestionSeverity", "suggestionType"],
                       sameInBoth: ["exportQuality.standard"])
    }

    /// Export presets offer only what batch export makes: the server's batch export
    /// makes no PDF and no PNG sequence, so the editor's format menu has neither, presets in them
    /// (the built-ins Social Media, Instagram Story and Storyboard PDF) are not listed, and there is
    /// no note left that says a chosen preset cannot be exported. The storyboard's PDF stays with
    /// its own Export PDF… button.
    @Test func exportPresetsOfferOnlyWhatBatchExportMakes() throws {
        #expect(ExportFormat.allCases.filter(\.supportsBatch) == [.fcpxml, .edl, .csv, .json])
        #expect(!ExportFormat.pdf.supportsBatch && !ExportFormat.pngSequence.supportsBatch)
        let sheet = try AppSource.read("App/Sources/ProductionTools/ExportPresetsSheet.swift")
        #expect(sheet.contains("static let formats = ExportFormat.allCases.filter(\\.supportsBatch)"))
        #expect(sheet.contains("ForEach(Self.formats) { Text($0.title).tag($0) }"))
        #expect(!sheet.contains("ForEach(ExportFormat.allCases)"), "the format menu offers every format")
        #expect(sheet.contains("presets.filter { $0.format.supportsBatch }"))
        #expect(sheet.contains("presets = Self.batchable(try await session.api.exportPresets("), "the list shows presets batch export cannot use")
        #expect(!sheet.contains(".pdf") && !sheet.contains("pngSequence"), "nothing in the sheet is for a PDF or a PNG sequence")
        let strings = try Self.catalog(.app).strings
        for key in ["exportPresets.noBatch", "exportPresets.noBatch.pdf", "exportPresets.noBatch.pngSequence", "exportPresets.columns"] {
            #expect(strings[key] == nil, "\(key) is left")
        }
        func both(_ key: String) -> [String] { ["sv", "en"].map { Self.variants(strings[key]?.localizations[$0])[""] ?? "" } }
        #expect(both("storyboard.exportPDF") == ["Exportera PDF…", "Export PDF…"], "the storyboard's own PDF button stays")
    }

    /// From Script to Animatic's preview said "(1 characters)" when one character was billed: the
    /// count of characters is a plural of its own, and the footer takes it whole.
    @Test func theAnimaticPreviewCountsCharactersWithAPlural() throws {
        let strings = try Self.catalog(.app).strings
        let characters = try #require(strings["scriptToAnimatic.preview.characters"])
        #expect(Self.variants(characters.localizations["en"]) == ["one": "%lld character", "other": "%lld characters"])
        #expect(Self.variants(characters.localizations["sv"]) == ["one": "%lld tecken", "other": "%lld tecken"])
        for language in ["sv", "en"] {
            for (form, text) in Self.variants(strings["scriptToAnimatic.preview.footer"]?.localizations[language]) {
                #expect(text.contains("(%3$@)") && !text.contains("characters)") && !text.contains("tecken)"), "\(language) \(form): \(text)")
            }
        }
        let sheet = try AppSource.read("App/Sources/Pipeline/ScriptToAnimaticSheet.swift")
        #expect(sheet.contains("L(\"scriptToAnimatic.preview.characters\", count: plan.billableCharacters)"))
    }

    /// The storyboard PDF sheet was in Swedish in the English app (part 4, P6), and a
    /// Copilot error was a Swedish literal (CopilotPanel.swift): their texts are in the catalogue,
    /// in both languages, and none is left in the code.
    @Test func theStoryboardPDFSheetAndTheCopilotsMoreToolsErrorAreInBothLanguages() throws {
        let strings = try Self.catalog(.app).strings
        func both(_ key: String) -> [String] { ["sv", "en"].map { Self.variants(strings[key]?.localizations[$0])[""] ?? "" } }
        #expect(both("storyboard.pdf.sheetTitle") == ["Exportera storyboard som PDF", "Export Storyboard as PDF"])
        #expect(both("storyboard.pdf.subtitle") == ["A4 liggande", "A4 landscape"])
        #expect(both("storyboard.pdf.shotDetails") == ["Shotdetaljer (typ, kamera, längd)", "Shot details (type, camera, length)"])
        for key in ["storyboard.pdf.title", "storyboard.pdf.dialogue", "storyboard.pdf.columns", "storyboard.pdf.scenes"] {
            let texts = both(key)
            #expect(!texts[0].isEmpty && !texts[1].isEmpty && texts[0] != texts[1], "\(key): \(texts)")
        }
        #expect(both("copilot.moreTools.tooMany")[1] == "Copilot asked for more tools from %@ too many times. Ask again, preferably with the operation’s name.")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let panel = try String(contentsOf: root.appendingPathComponent("App/Sources/Creative/TeamChatPanel.swift"), encoding: .utf8)
        let start = try #require(panel.range(of: "struct StoryboardPDFSheet: View {"))
        let end = try #require(panel.range(of: "    private func export() async {", range: start.upperBound..<panel.endIndex))
        let sheet = String(panel[start.upperBound..<end.lowerBound])
        // Every string literal in the sheet's body is a key of the catalogue (or a digit, or an identifier).
        let literals = sheet.matches(of: /"([^"\\]*)"/).map { String($0.output.1) }
        for literal in literals {
            #expect(strings[literal] != nil || literal.allSatisfy(\.isNumber), "a literal in the sheet: \(literal)")
        }
        #expect(literals.contains("storyboard.exportPDF"), "the button has the storyboard's own words")
        let copilot = try String(contentsOf: root.appendingPathComponent("App/Sources/Creative/CopilotPanel.swift"), encoding: .utf8)
        for old in ["Copilot bad om fler verktyg", "Hämtade fler verktyg från", "\"Kör i \\(", "\"syskonappen\"", "\" och \""] {
            #expect(!copilot.contains(old), "\(old)")
        }
        #expect(copilot.contains(#"L("copilot.moreTools.tooMany", Self.joined("#))
    }

    /// The team chat was in Swedish in the English app (the film shots: the heading, the field's
    /// placeholder), and so was the reference board beside it in TeamChatPanel.swift: every text is
    /// in the catalogue in both languages, the English is its own, the file looks every text up and
    /// is out of Tools/i18n-pending.txt, and the warning triangle left of the field says what it is
    /// (the switch that sends the message as an alert to everyone).
    @Test func theTeamChatPanelIsInBothLanguages() throws {
        try Self.check(.app, areas: ["teamChat", "referencePins"])
        let strings = try Self.catalog(.app).strings
        func english(_ key: String) -> String { Self.variants(strings[key]?.localizations["en"])[""] ?? "" }
        #expect(english("teamChat.title") == "Team Chat")
        #expect(english("teamChat.placeholder") == "Message (@ to mention someone)")
        #expect(english("teamChat.alertPlaceholder") == "Alert everyone…")
        #expect(english("teamChat.sendAsAlert") == "Send as an alert to everyone")
        #expect(english("teamChat.localNotice").hasPrefix("Team chat is for people who work in the same project"))

        let file = "App/Sources/Creative/TeamChatPanel.swift"
        let panel = try AppSource.read(file)
        // Every key the file looks up is in the app's catalogue.
        let keys = Set(panel.matches(of: /L\("([A-Za-z0-9.]+)"/).map { String($0.output.1) })
        #expect(keys.count >= 30, "the file looks its texts up (\(keys.count) keys)")
        for key in keys.sorted() { #expect(strings[key] != nil, "\(key) is not in the app's catalogue") }
        // No text of the panel stands in the code as a literal, in either language.
        for key in strings.keys.sorted() where key.hasPrefix("teamChat.") || key.hasPrefix("referencePins.") {
            for language in ["sv", "en"] {
                guard let text = Self.variants(strings[key]?.localizations[language])[""], !text.contains("%") else { continue }
                #expect(!panel.contains("\"\(text)\""), "\(file): the \(language) text of \(key) is a literal in the code")
            }
        }
        #expect(!panel.contains { "åäöÅÄÖ".contains($0) }, "\(file) has Swedish letters left")
        let pending = try AppSource.read("Tools/i18n-pending.txt")
        #expect(!pending.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == file }, "\(file) is still pending")

        // The triangle is the alert switch: a system toggle button with its help and its spoken label.
        let toggle = try #require(panel.range(of: "// action: sheets.teamchattSkickaSomLarm"))
        let composer = String(panel[toggle.upperBound...].prefix(600))
        #expect(composer.contains("StatusKind.warningSymbol"))
        #expect(composer.contains(".toggleStyle(.button)"))
        #expect(composer.contains(#".help(L("teamChat.sendAsAlert.help"))"#))
        #expect(composer.contains(#".accessibilityLabel(L("teamChat.sendAsAlert"))"#))
    }

    /// The production tools' states in both languages.
    @Test func productionToolsTextsWithValues() {
        let scout = bothLanguages { ScoutReport.Status.approved.title }
        #expect(scout.sv == "Godkänd" && scout.en == "Approved")
        let change = bothLanguages { ChangeEvent.Status.applied.title }
        #expect(change.sv == "Hanterad" && change.en == "Handled")
        let source = bothLanguages { ChangeEvent.SourceType.schedule.title }
        #expect(source.sv == "Inspelningsdag" && source.en == "Shooting Day")
        let sort = bothLanguages { PromptHistoryQuery.Sort.popular.title }
        #expect(sort.sv == "Mest använda" && sort.en == "Most Used")
        let severity = bothLanguages { ShotSuggestion.Severity.medium.title }
        #expect(severity.sv == "Medel" && severity.en == "Medium")
        let position = bothLanguages { ExportWatermark.Position.bottomRight.title }
        #expect(position.sv == "Nere till höger" && position.en == "Bottom Right")
        let version = bothLanguages { AssetVersion.Status.promoted.title }
        #expect(version.sv == "Huvudversion" && version.en == "Main Version")
    }

    // MARK: App/Sources/Screenplay: the screenplay mode, its list, the editor's bar and status bar, presence, comments,
    // versions, the structure panel and scene sync (pass 8 saw this mode in Swedish in an English run)

    @Test func screenplayFolder() throws {
        try Self.check(.app, areas: ["screenplay", "sceneSync", "scriptComments", "scriptVersions", "scriptStructure"],
                       sameInBoth: ["screenplay.element", "screenplay.status.live", "screenplay.story",
                                    "scriptVersions.unnamed"])   // "Element", "Live", "Story", "Version": the same words
        try Self.check(.kit, areas: ["screenplay", "structureTemplate"])
    }

    // MARK: App/Sources/ScreenplayTools: the AI writer, the dramaturg, the rewrite, breakdown, branches, the story clock,
    // the relationship map and appearances, continuity

    @Test func screenplayToolsFolder() throws {
        try Self.check(.app, areas: ["dramaturg", "scriptRewrite", "screenplayPanel", "storyClock", "breakdown", "scriptBranches",
                                     "screenplayCast", "continuity", "scriptChat"],
                       sameInBoth: ["dramaturg.whatIf.scenario", "screenplayPanel.breakdown", "screenplayPanel.dramaturg", "storyClock.story",
                                    "breakdown.picker", "scriptBranches.revision.default",
                                    "continuity.filter"])   // "Scenario", "Breakdown", "Dramaturg", "Story", "Revision", "Filter"
        try Self.check(.kit, areas: ["screenplayAnalysis", "storyClock", "scriptBranch", "continuity", "scriptChat"],
                       sameInBoth: ["screenplayAnalysis.proximity.neutral", "screenplayAnalysis.relation.mentor",
                                    "screenplayAnalysis.relation.rival", "continuity.severity.info", "scriptChat.field.content",
                                    "scriptChat.field.intExt", "scriptChat.field.storyId"])   // "Neutral", "mentor", "rival", "Info", field words
    }

    /// The screenplay's own texts and the tools' built ones, in both languages: whole sentences, the names a new
    /// skeleton gets, and the change list the AI writer shows.
    @Test func screenplayTextsWithValues() throws {
        let element = bothLanguages { ScreenplayElement.dialogue.title }
        #expect(element.sv == "Dialog" && element.en == "Dialogue")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let script = try decoder.decode(Script.self, from: Data(#"{"id":"s","projectId":"p","name":"Akt 1","createdAt":"2026-11-16T10:00:00Z","updatedAt":"2026-11-16T10:00:00Z","storyId":"st","storyInTrash":true,"storyName":"Hamnen"}"#.utf8))
        let mark = bothLanguages { ScreenplayStoryMark.accessibilityLabel(for: script) ?? "" }
        #expect(mark.sv == "Akt 1. Storyn ”Hamnen” ligger i papperskorgen. Manuset är kvar. Välj Återställ storyn för att få tillbaka storyn.")
        #expect(mark.en == "Akt 1. The story “Hamnen” is in the trash. The screenplay stays. Choose Restore Story to get the story back.")
        let file = bothLanguages { ScreenplayExport.fileName(for: " ", format: .pdf) }
        #expect(file.sv == "Manus.pdf" && file.en == "Screenplay.pdf")
        let threeAct = bothLanguages { StructureTemplate.builtIn.first { $0.id == "three-act" }?.name ?? "" }
        #expect(threeAct.sv == "Treaktsstruktur" && threeAct.en == "Three-Act Structure")
        let heading = bothLanguages { StructureTemplate.builtIn.first { $0.id == "five-act" }?.blocks.first?.text ?? "" }
        #expect(heading.sv == "INT. AKT I: EXPOSITION - DAG" && heading.en == "INT. ACT I: EXPOSITION - DAY")
        let revision = bothLanguages { RevisionColor.title("goldenrod") }
        #expect(revision.sv == "Guldgul" && revision.en == "Goldenrod")
        let status = bothLanguages { ContinuityIssue.Status.dismissed.title }
        #expect(status.sv == "Ignorerad" && status.en == "Ignored")
        let change = bothLanguages {
            ScriptChatChange(tool: "update_shot", action: "updated", kind: "shot", id: "x", name: "Kajen", fields: ["dialogue", "duration"]).line
        }
        #expect(change.sv == "Ändrade shoten ”Kajen” (replik och längd)" && change.en == "Changed the shot “Kajen” (line and length)")
        let created = ScriptChatChange(tool: "create_scene", action: "created", kind: "scene", id: "y", name: "Fyren")
        let spoken = bothLanguages { ScriptChatChangeList.spoken([created]) }
        #expect(spoken.sv == "Ändrade: 1 ändring. Skapade scenen ”Fyren”." && spoken.en == "Changed: 1 change. Created the scene “Fyren”.")
        let beat = bothLanguages { StoryClock.beats[2].title }
        #expect(beat.sv == "Inlåsning" && beat.en == "Lock-In")
    }

    // MARK: App/Sources/AudioTools and the prompt history's side panel (the
    // panel was Swedish in the English app, and voice-over, radio plays and animatics had Swedish in the code)

    static let audioToolFiles = [
        "App/Sources/AudioTools/AnimaticExporter.swift", "App/Sources/AudioTools/AnimaticScreen.swift",
        "App/Sources/AudioTools/AudioToolsShared.swift", "App/Sources/AudioTools/RadioPlaySheet.swift",
        "App/Sources/AudioTools/VoiceoverSheet.swift", "App/Sources/Workflow/PromptHistoryPanel.swift",
    ]

    @Test func audioToolsFolder() throws {
        try Self.check(.app, areas: ["audioTools", "voiceover", "radioPlaySheet", "animatic"],
                       sameInBoth: ["audioTools.player.position", "audioTools.seconds", "audioTools.scene.shots", "voiceover.text",
                                    "radioPlaySheet.status", "animatic.defaultName", "animatic.title", "animatic.entry.shotNumber"])   // "Position", "s", "shots", "Text", "Status", the trade's "Animatic", "Shot"
    }

    /// The texts the round read in Swedish in the English app, now in English.
    @Test func theRoundsSwedishTextsHaveTheirEnglish() throws {
        let strings = try Self.catalog(.app).strings
        func english(_ key: String) -> String { Self.variants(strings[key]?.localizations["en"])[""] ?? "" }
        #expect(english("promptHistory.search") == "Search Prompts")
        #expect(english("promptHistory.favoritesOnly") == "Only Favorites")
        #expect(english("promptHistory.empty.title") == "No History Yet")
        #expect(english("promptHistory.options") == "Options")
        #expect(english("voiceover.sceneDialogue") == "Get the Scene’s Dialogue")
        #expect(english("animatic.new") == "New Animatic")
        #expect(english("radioPlaySheet.delete") == "Delete Radio Play…")
    }

    /// The files have no Swedish left in their code and are off the list of files not moved yet.
    @Test func theAudioToolsAndThePanelHaveNoTextInTheCode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let pending = try String(contentsOf: root.appendingPathComponent("Tools/i18n-pending.txt"), encoding: .utf8)
        for file in Self.audioToolFiles {
            #expect(!pending.contains(file), "\(file) is still in Tools/i18n-pending.txt")
            let lines = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where !line.contains("i18n:ok") {
                let code = line.components(separatedBy: "//").first ?? line
                let literals = code.matches(of: /"([^"\\]|\\.)*"/).map { String($0.output.0) }
                #expect(!literals.contains { $0.contains(where: { "åäöÅÄÖ".contains($0) }) }, "\(file):\(n + 1): \(line)")
            }
        }
    }

    // MARK: The views block filmfix moved before the product films: the library and its detail
    // view, look dev, asset search, the command palette, history and versions, the agent's
    // splash and the cost badge (they were in Tools/i18n-pending.txt)

    static let filmfixFiles = [
        "App/Sources/Agent/AgentSplash.swift", "App/Sources/Creative/HistorySheet.swift", "App/Sources/Creative/LookDevSheet.swift",
        "App/Sources/Creative/SearchSheet.swift", "App/Sources/Library/EntityDetailView.swift", "App/Sources/Library/LibraryViews.swift",
        "App/Sources/Pipeline/CostBadge.swift", "App/Sources/Workflow/CommandPaletteView.swift",
    ]

    @Test func filmfixViews() throws {
        try Self.check(.app, areas: ["library", "entityDetail", "lookDev", "searchSheet", "palette", "historySheet", "agentSplash",
                                     "cost.badge", "costNote", "llmCost", "costRates"],
                       sameInBoth: ["library.row.references", "searchSheet.type.model3d", "lookDev.tab.moodboards", "lookDev.moodboard.defaultName",
                                    "historySheet.auto.minutes", "historySheet.auto.hours", "historySheet.snapshot.defaultName"])
                       // "%lld ref" (one), "3D", "Moodboards", "Moodboard %@", "%@ min", "%@ h", "Snapshot %@": the same words
    }

    /// The files have no Swedish left in their code, no literal in a view call, and are off the
    /// list of files not moved yet.
    @Test func theFilmfixViewsHaveNoTextInTheCode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let pending = try String(contentsOf: root.appendingPathComponent("Tools/i18n-pending.txt"), encoding: .utf8)
        for file in Self.filmfixFiles {
            #expect(!pending.contains(file), "\(file) is still in Tools/i18n-pending.txt")
            let lines = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where !line.contains("i18n:ok") {
                let code = line.components(separatedBy: "//").first ?? line
                let literals = code.matches(of: /"([^"\\]|\\.)*"/).map { String($0.output.0) }
                #expect(!literals.contains { $0.contains(where: { "åäöÅÄÖ".contains($0) }) }, "\(file):\(n + 1): \(line)")
                // A word straight in a view call: Text("Stil"), Button("Spara"), .help("…"), Label("…", …).
                let call = /(?:(?:^|[^\w.])(?:Text|Button|Label|Toggle|Picker|Section|TextField|LabeledContent|Menu|ContentUnavailableView)|\.help|\.accessibilityLabel|\.navigationTitle)\(\s*"[^"\\]*[A-Za-zÅÄÖåäö]{2}|(?:^|[^\w.])(?:confirmTitle|title|prompt):\s*"[^"\\]*[A-Za-zÅÄÖåäö]{2}/
                #expect(code.firstMatch(of: call) == nil, "\(file):\(n + 1): a literal in a view call: \(line)")
            }
        }
    }

    /// The Copilot's card before a Jämmer run says the result is a take beside the original
    /// (`SiblingTake`), not a new track (the card said "ett nytt spår").
    @Test func theCopilotCardSaysTheJammerResultIsATake() throws {
        let strings = try Self.catalog(.app).strings
        let sv = Self.variants(strings["copilot.card.jammer.selected"]?.localizations["sv"])[""] ?? ""
        let en = Self.variants(strings["copilot.card.jammer.selected"]?.localizations["en"])[""] ?? ""
        #expect(sv.contains("en ny take") && !sv.contains("spår"), "\(sv)")
        #expect(en.contains("a new take") && !en.contains("track"), "\(en)")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard let panel = try? String(contentsOf: root.appendingPathComponent("App/Sources/Creative/CopilotPanel.swift"), encoding: .utf8) else { return }
        #expect(panel.contains(#"L("copilot.card.jammer.selected", SiblingRoundTrip.clipName($0), sibling.displayName)"#))
        #expect(!panel.contains("nytt spår"))
    }

    // MARK: SparkKit files that were left in Tools/i18n-pending.txt: the siblings' round trips and covers,
    // the call sheet and 3D models, the radio play and the script-to-animatic run, Copilot's actions, linked edits,
    // the command palette, the offline notice and the errors other views show

    @Test func sparkKitTextsLeftFromPending() throws {
        try Self.check(.kit, areas: ["coverImport", "siblingCall", "siblingClient", "siblingCover", "siblingRoundTrip", "siblingSchema",
                                     "production", "gltf", "radioPlay", "animaticPlan", "animaticRun", "copilot", "linkedEditCopies",
                                     "eventSocket", "linkedImage", "offline", "palette", "glimmerEdit", "world3D", "audioPlacement",
                                     "episodeMix", "projectCost", "linkedEdit.invalidAddress", "siblingPrivacy"],
                       sameInBoth: ["production.department.catering", "production.department.transport", "production.department.vfx",
                                    "animaticRun.step.animatic", "animaticRun.step.shots",
                                    "palette.kind.shot"])   // "Catering", "Transport", "VFX", "Animatic", "Shots", "Shot": the same words
    }

    @Test func sparkKitTextsLeftFromPendingWithValues() {
        let card = bothLanguages { SiblingCallStatus.cardTitle([.done, .failed]) }
        #expect(card.sv == "Delvis klart" && card.en == "Partly Done")
        let issue = bothLanguages { SiblingSchemaIssue(field: "delay", problem: .aboveMaximum(2, exclusive: false, got: 5)).userText }
        #expect(issue.sv == "”delay” är 5 men får vara högst 2." && issue.en == "“delay” is 5 but may be at most 2.")
        let day = bothLanguages { ShootDayStatus.cancelled.title }
        #expect(day.sv == "Inställd" && day.en == "Canceled")
        let action = bothLanguages { CopilotAction.openPanel("voiceover").title }
        #expect(action.sv == "Öppna voice-over" && action.en == "Open Voice-Over")
        let model = bothLanguages { GLTFError.invalid(.truncated).errorDescription ?? "" }
        #expect(model.sv == "Modellfilen är trasig (filen är avklippt)." && model.en == "The model file is damaged (the file is truncated).")
        #expect(GLTFError.invalid(.truncated).agentDescription == "The model file is damaged (the file is truncated).")
        let search = bothLanguages { CommandPalette.assetSearchItem(for: "regn").title }
        #expect(search.sv == "Sök i tillgångar: ”regn”" && search.en == "Search the assets: “regn”")
        let offline = bothLanguages { OfflineState.notice }
        #expect(offline.sv == "Offline – visar senast sparade läge" && offline.en == "Offline – showing the last saved state")
    }

    /// The rows of the list of missing files, in English: whole sentences, and a film is a film by its file, not by its word.
    @Test(.english) func missingFileRowsInEnglish() {
        #expect(MissingMediaRows.kindWord("image", url: "/uploads/a.png") == "Image")
        #expect(MissingMediaRows.kindWord("image", url: "/uploads/a.mp4") == "Film" && MissingMediaRows.isFilm("image", url: "/uploads/a.mp4"))
        #expect(!MissingMediaRows.isFilm("audio", url: "/uploads/a.mp3") && MissingMediaRows.isFilm("video", url: "/uploads/a"))
        #expect(MissingMediaRows.title(name: nil, prompt: nil, nodes: [], kind: "Image", day: nil) == "Image without a name")
        #expect(MissingMediaRows.title(name: nil, prompt: nil, nodes: [], kind: "Image", day: "Nov 3, 2026") == "Image from Nov 3, 2026")
        #expect(L("missingRows.used", L("missingRows.used.canvas", count: 2)) == "Used: 2 nodes on the canvas")
        #expect(L("shot.copyName", "Shot 4") == "Shot 4 (copy)")
    }
}
