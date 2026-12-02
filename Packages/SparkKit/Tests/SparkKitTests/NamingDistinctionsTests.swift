import Foundation
import Testing
@testable import SparkKit

/// The names decided in block renames: "version"
/// only where the user keeps a copy to go back to, and always with what it is a version of; one
/// name for each meaning of "style". A picture's saved versions are Bildversioner / Image
/// Versions, an item's events Objekthistorik / Item History, the project's copies Snapshots och
/// sparade canvasar / Snapshots and Saved Canvases; a take and a branch are never a version. The
/// prompt bar's built-in style words are a Stilförval / Style Preset, the moodboard kind is a
/// Stilreferens / Style Reference everywhere, and the two never share a text: the prompt bar's
/// button for the project's active style reference has its own key, so "Style: %@" no longer
/// means both. The agent API's title of every command is its English menu title
/// (2026-12-02); only a menu item that changes its title with the state has one
/// title for both states.
@Suite struct NamingDistinctionsTests {
    /// Key → language → texts (every form of a plural), both catalogs.
    static func catalog() throws -> [String: [String: [String]]] { try MenuPathTests.catalog() }

    static func value(_ catalog: [String: [String: [String]]], _ key: String, _ language: String) -> String {
        catalog[key]?[language]?.first ?? "?\(key)"
    }

    @Test("The renamed titles, in both languages")
    func theRenamedTitles() throws {
        let catalog = try Self.catalog()
        let titles: [(key: String, sv: String, en: String)] = [
            ("canvas.menu.tools.versions", "Bildversioner…", "Image Versions…"),
            ("assetVersions.title", "Bildversioner", "Image Versions"),
            ("canvas.menu.history", "Objekthistorik", "Item History"),
            ("command.history", "Snapshots och sparade canvasar…", "Snapshots and Saved Canvases…"),
            ("historySheet.title", "Snapshots och sparade canvasar", "Snapshots and Saved Canvases"),
            ("historySheet.tab.canvasVersions", "Sparade canvasar", "Saved Canvases"),
            ("promptBar.style", "Stilförval", "Style Preset"),
            ("promptBar.style.none", "Inget stilförval", "No Style Preset"),
            ("promptBar.style.custom", "Egna stilförval", "Custom Style Presets"),
            ("promptBar.style.customize", "Egna stilförval…", "Custom Style Presets…"),
            ("promptInfo.style", "Stilförval", "Style Preset"),
            ("command.lookDev", "Moodboards, stilreferenser och paletter…", "Moodboards, Style References and Palettes…"),
            ("lookDev.title", "Moodboards, stilreferenser och paletter", "Moodboards, Style References and Palettes"),
            ("chainOfTitle.noStyle", "Ingen stilreferens", "No Style Reference"),
        ]
        for t in titles {
            #expect(Self.value(catalog, t.key, "sv") == t.sv, "\(t.key) (sv)")
            #expect(Self.value(catalog, t.key, "en") == t.en, "\(t.key) (en)")
        }
    }

    @Test("No text calls a take a version, and no text calls a branch one")
    func aTakeIsNeverAVersion() throws {
        let catalog = try Self.catalog()
        let take = #/(?i)\btake(n|s)?\b/#, version = #/(?i)\bversion(en|er|erna|s)?\b/#
        var takeTexts = 0
        for (key, languages) in catalog {
            for (language, texts) in languages {
                for text in texts {
                    // A text about takes, or under a take's key, never says "version".
                    let aboutTakes = key.localizedCaseInsensitiveContains("take") || text.contains(take)
                    if aboutTakes { takeTexts += 1 }
                    if aboutTakes, text.contains(version) { Issue.record("\(key) (\(language)) calls a take a version: \(text)") }
                    // A branch is another way through the screenplay, not "an alternative version".
                    if text.contains(#/(?i)alternati\w* version/#) { Issue.record("\(key) (\(language)) calls something an alternative version: \(text)") }
                }
            }
        }
        #expect(takeTexts > 20, "the texts about takes were found (\(takeTexts))")
        #expect(Self.value(catalog, "scriptBranches.empty.text", "en") == "Create a branch to try another way through the screenplay.")
        #expect(Self.value(catalog, "scriptBranches.empty.text", "sv") == "Skapa en gren för att prova en annan väg i manuset.")
    }

    @Test("The style preset and the style reference have separate keys, and \"Style: %@\" is gone")
    func aStylePresetIsNotAStyleReference() throws {
        let catalog = try Self.catalog()
        #expect(Self.value(catalog, "promptBar.style.named", "en") == "Style Preset: %@")
        #expect(Self.value(catalog, "promptBar.style.named", "sv") == "Stilförval: %@")
        #expect(Self.value(catalog, "promptBar.styleReference.named", "en") == "Style Reference: %@")
        #expect(Self.value(catalog, "promptBar.styleReference.named", "sv") == "Stilreferens: %@")
        // The word that meant both is in no text.
        for (key, languages) in catalog {
            for (language, texts) in languages where texts.contains(where: { ["Style: %@", "Stil: %@"].contains($0) }) {
                Issue.record("\(key) (\(language)) is the old \"Style: %@\", which meant both the preset and the style reference")
            }
        }
        // The prompt bar's button for the project's active style reference uses its own key, and
        // the preset menu the preset's.
        let source = try String(contentsOf: MenuPathTests.repo.appendingPathComponent("App/Sources/Generation/PromptBar.swift"), encoding: .utf8)
        let reference = try MenuPathTests.part(source, from: "if let style = model.activeStyle", to: ".help(style.promptFragment)")
        #expect(reference.contains("L(\"promptBar.styleReference.named\", style.name)"), "the style reference's button")
        #expect(!reference.contains("promptBar.style.named"), "the style reference's button does not use the preset's text")
        let preset = try MenuPathTests.part(source, from: "let preset = model.selectedStyle", to: ".accessibilityValue(")
        #expect(preset.contains("L(\"promptBar.style.named\", $0.name)") && !preset.contains("styleReference"))
    }

    @Test("The renamed commands tell agents their menu titles; the ids stay")
    func theRenamedCommandsSayTheirMenuTitles() throws {
        let catalog = try Self.catalog()
        let keys = try MenuPathTests.titleKeys()
        let renamed: [(CommandID, String)] = [(.history, "Snapshots and Saved Canvases…"), (.lookDev, "Moodboards, Style References and Palettes…")]
        for (id, title) in renamed {
            let spec = try #require(CommandRegistry.all.first { $0.id == id })
            let key = try #require(keys[id], "\(id) has a title key")
            #expect(spec.apiTitle == title, "\(id)'s apiTitle")
            #expect(spec.apiTitle == Self.value(catalog, key, "en"), "\(id)'s apiTitle is its English menu title")
        }
        #expect(CommandID.history.rawValue == "history" && CommandID.lookDev.rawValue == "lookDev", "the ids agents run are unchanged")
    }

    /// The commands whose menu item changes its title with the state: agents read one title that
    /// covers both, since `commands.list` is not read at the moment of the state. The menu's
    /// resting title is the command's; the other state's key is the one the menu switches to, in
    /// the file that does it. No other command may differ from its menu (the
    /// coordinator 2026-12-02).
    static let toggles: [CommandID: (apiTitle: String, otherState: String, file: String)] = [
        .timelinePlay: ("Play or Pause", "canvas.menu.pause", "App/Sources/Workflow/SparkCommands.swift"),
        .lock: ("Lock or Unlock", "canvas.unlock", "App/Sources/Canvas/CanvasNavigation.swift"),
        .collapseGroup: ("Collapse or Expand Group", "canvas.expandGroup", "App/Sources/Canvas/CanvasNavigation.swift"),
        // The audio node's own menu item: Pause while the node plays.
        .playAudioNode: ("Play or Pause", "canvas.menu.pause", "App/Sources/Canvas/CanvasMenu.swift"),
    ]

    /// The commands block apititles gave their menu titles, with the titles they had.
    static let renamedInBlockAPITitles: [(CommandID, old: String)] = [
        (.snapSelectionToGrid, "Snap Selection to Grid"), (.portalFromSelection, "Portal from Selection"),
        (.backToParent, "Back to the Enclosing Canvas"), (.playAudioNode, "Play Sound"),
        (.timelineToStart, "Go to Start"), (.timelineToEnd, "Go to End"), (.timelineSplit, "Split at Playhead"),
        (.timelineDeleteClips, "Delete Clips"), (.timelineSnap, "Snapping"), (.timelineAddSound, "Add Sound…"),
        (.timelineVideoAudio, "Sound from Video"), (.timelineRender, "Render Movie…"),
    ]

    @Test("Every command tells agents its English menu title, and a toggle one title for both states")
    func everyAPITitleIsTheMenuTitle() throws {
        let catalog = try Self.catalog()
        var titles = try MenuPathTests.titleKeys().mapValues { Self.value(catalog, $0, "en") }
        // Arkiv › Exportera's timeline formats are named by the format, in every language.
        let source = try MenuPathTests.text("App/Sources/Workflow/WorkflowCommands.swift")
        let body = try MenuPathTests.part(source, from: "    var title: String {", to: "    /// Group shown")
        for match in body.matches(of: #/case \.(\w+): TimelineExportFormat\.(\w+)\.title \+ "…"/#) {
            let id = try #require(CommandID(rawValue: String(match.1)))
            let format = try #require(TimelineExportFormat.allCases.first { "\($0)" == match.2 })
            titles[id] = format.title + "…"
        }
        #expect(CommandRegistry.all.count == CommandID.allCases.count)
        for spec in CommandRegistry.all {
            let title = try #require(titles[spec.id], "\(spec.id) has a menu title the test can read")
            #expect(!title.hasPrefix("?"), "\(spec.id)'s title key is in the catalog (\(title))")
            if let toggle = Self.toggles[spec.id] {
                #expect(spec.apiTitle == toggle.apiTitle, "\(spec.id) is a toggle: \"\(toggle.apiTitle)\"")
                // It really toggles: the menu shows the other state's title in that state.
                let other = Self.value(catalog, toggle.otherState, "en")
                #expect(!other.hasPrefix("?") && other != title, "\(spec.id)'s other state has its own title")
                let file = try MenuPathTests.text(toggle.file)
                let button = try Regex("CommandButton\\(\\.\(spec.id.rawValue), title: [^\\n]*L\\(\"\(toggle.otherState)\"\\)")
                // A menu item built in place (a node's own menu) switches between the two keys itself.
                let resting = try #require(try MenuPathTests.titleKeys()[spec.id])
                let item = try Regex("\\.action\\([^\\n]*\\? L\\(\"\(toggle.otherState)\"\\) : L\\(\"\(resting)\"\\)")
                #expect(file.contains(button) || file.contains(item), "\(toggle.file) switches \(spec.id)'s title to \(toggle.otherState)")
            } else {
                #expect(spec.apiTitle == title, "\(spec.id)'s apiTitle \"\(spec.apiTitle)\" is its English menu title \"\(title)\"")
            }
        }
        // The names agents run are unchanged, and no title is the old one.
        for (id, old) in Self.renamedInBlockAPITitles {
            #expect(CommandID(rawValue: "\(id)") == id, "\(id)'s name")
            #expect(id.spec.apiTitle != old, "\(id) no longer says \"\(old)\"")
        }
    }
}

/// Promptinformation names the style preset a picture was made with, never its id: the node keeps
/// the id (`stylePreset`), and the panel showed it capitalized ("Noir", or "Custom-1733…" for a
/// custom preset) instead of "Film Noir" or the name the user gave it.
@Suite(.swedish) struct PromptInfoStylePresetTests {
    static func info(_ preset: String) -> PromptInfo {
        PromptInfo(node: CanvasNode(id: "n", type: .image, x: 0, y: 0, width: 300, height: 200,
                                    data: ["prompt": "en katt", "model": "flux", "stylePreset": .string(preset)]))
    }

    @Test func thePanelNamesThePresetNotItsID() throws {
        #expect(Self.info("noir").stylePresetName(custom: []) == "Film Noir")
        #expect(Self.info("technicolor").stylePresetName(custom: []) == "Technicolor 1950s")
        #expect(Self.info("").stylePresetName(custom: []) == nil, "no preset, no row")

        let suite = "prompt-info-style-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PromptPresetStore(defaults: defaults)
        let custom = try #require(store.addStyle(name: "Mörk fantasy", keywords: "dark fantasy art, moody lighting"))
        #expect(custom.id.hasPrefix("custom-"))
        let name = Self.info(custom.id).stylePresetName(custom: store.customStyles)
        #expect(name == "Mörk fantasy")
        #expect(name?.localizedCaseInsensitiveContains("custom-") == false, "never the id")
        // Deleted, or made on another Mac: said so, still not the id.
        store.removeStyle(custom.id)
        #expect(Self.info(custom.id).stylePresetName(custom: store.customStyles) == L("promptInfo.style.customUnknown"))
        // An id this app does not know, as an older client may have saved: as before.
        #expect(Self.info("vintage").stylePresetName(custom: []) == "Vintage")
    }

    @Test func thePanelShowsTheName() throws {
        let source = try String(contentsOf: MenuPathTests.repo.appendingPathComponent("App/Sources/Canvas/PromptInfoPanel.swift"), encoding: .utf8)
        #expect(!source.contains("stylePreset.capitalized"), "the id is never shown")
        #expect(source.components(separatedBy: "info.stylePresetName(custom: PromptPresetStore().customStyles)").count == 3,
                "Detaljer and Arbetsflöde both name the preset")
    }
}
