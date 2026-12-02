import Foundation
import Testing
@testable import SparkKit

/// A text that points to a menu ("Arkiv › Exportera projekt…") must name an item that is in that
/// menu, in every language (Jämmer's MenuPathTests; is the model).
/// The menus are the command registry's (`CommandSpec.menu` and `.submenu`, titled by the app's
/// catalog keys in WorkflowCommands.swift), the system's own items in the system's words, and the
/// few items of the menu bar that are not commands. The texts are both string catalogs, every
/// language checked against its own menus, and the manual, the FAQ and the agent guide, where a
/// path may be written in either language (the manual names the Swedish window and glosses it in
/// English). A path in the toolbar's Verktyg button (`ProjectToolsMenuItems` without the menu bar's
/// limits) counts only on a line that says "toolbar".
@Suite struct MenuPathTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static let catalogs = ["App/Resources/Localizable.xcstrings", "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings"]

    /// Named one by one, so that Tools/lib/gate-scope.zsh runs this test when one of them changes.
    static let pages = [
        "site/manual/01-getting-started.md",
        "site/manual/02-the-window.md",
        "site/manual/03-projects.md",
        "site/manual/04-canvas.md",
        "site/manual/05-generating.md",
        "site/manual/06-copilot-and-assistants.md",
        "site/manual/07-ai-services-keys-and-costs.md",
        "site/manual/08-library.md",
        "site/manual/09-storyboard-and-shots.md",
        "site/manual/10-timeline.md",
        "site/manual/11-screenplay.md",
        "site/manual/12-production.md",
        "site/manual/13-audio-tools.md",
        "site/manual/14-glimmer-and-jammer.md",
        "site/manual/15-running-the-server.md",
        "site/manual/16-collaboration.md",
        "site/manual/17-workspace-and-account.md",
        "site/manual/18-app-settings.md",
        "site/manual/19-agents.md",
        "site/manual/20-keyboard-shortcuts.md",
        "site/manual/21-troubleshooting.md",
        "site/manual/22-working-on-this-mac.md",
        "site/manual/23-licenses-and-acknowledgments.md",
        "site/faq.md",
        "site/agents.md",
    ]

    static func text(_ relative: String) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(relative), encoding: .utf8)
    }

    /// The source between `start` and `end`.
    static func part(_ source: String, from start: String, to end: String) throws -> String {
        let a = try #require(source.range(of: start), "\(start)")
        let b = try #require(source.range(of: end, range: a.upperBound..<source.endIndex), "\(end)")
        return String(source[a.lowerBound..<b.lowerBound])
    }

    // MARK: The catalogs

    /// Key → language → texts (every form of a plural).
    static func catalog() throws -> [String: [String: [String]]] {
        var all: [String: [String: [String]]] = [:]
        for relative in catalogs {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent(relative))) as? [String: Any]
            for (key, entry) in json?["strings"] as? [String: [String: Any]] ?? [:] {
                for (language, localization) in entry["localizations"] as? [String: Any] ?? [:] {
                    all[key, default: [:]][language, default: []] += texts(localization)
                }
            }
        }
        return all
    }

    /// A localization's texts: its string unit, or every form of its variations.
    static func texts(_ any: Any) -> [String] {
        guard let localization = any as? [String: Any] else { return [] }
        var out: [String] = []
        if let value = (localization["stringUnit"] as? [String: Any])?["value"] as? String { out.append(value) }
        for case let group as [String: Any] in (localization["variations"] as? [String: Any] ?? [:]).values {
            for form in group.values { out += texts(form) }
        }
        return out
    }

    // MARK: The menus

    /// A menu and its items, by title.
    struct Node {
        var children: [String: Node] = [:]
        mutating func insert(_ path: ArraySlice<String>) {
            guard let first = path.first else { return }
            children[first, default: Node()].insert(path.dropFirst())
        }
    }

    /// The catalog key of each command's title, read where the app sets it (`CommandID.title` in
    /// WorkflowCommands.swift); the script's elements and tools are titled by their own types.
    static func titleKeys() throws -> [CommandID: String] {
        let body = try part(text("App/Sources/Workflow/WorkflowCommands.swift"), from: "    var title: String {", to: "    /// Group shown")
        var keys: [CommandID: String] = [:]
        for match in body.matches(of: #/case \.(\w+): L\("([^"]+)"\)/#) {
            if let id = CommandID(rawValue: String(match.1)) { keys[id] = String(match.2) }
        }
        for (id, element) in zip(CommandRegistry.elements, ScreenplayElement.allCases) { keys[id] = "screenplay.element.\(element.rawValue)" }
        let panels = try part(text("App/Sources/ScreenplayTools/ScreenplayTools.swift"), from: "    var title: String {", to: "    /// The registry's command")
        for (id, match) in zip(CommandRegistry.screenplayPanels, panels.matches(of: #/case \.\w+: L\("([^"]+)"\)/#)) { keys[id] = String(match.1) }
        return keys
    }

    /// A title: a catalog key, or the system's own words (en, sv).
    enum Title { case key(String), system(String, String) }

    /// What the menu bar shows that is not a command of the registry: the system's items, the
    /// titles an item takes in a state, the Hjälp menu's windows and the comment pins' controls.
    static let menuBarExtras: [[Title]] = {
        let app = Title.system("Flimmer", "Flimmer"), file = Title.system("File", "Arkiv"), edit = Title.system("Edit", "Redigera")
        let view = Title.system("View", "Visa"), window = Title.system("Window", "Fönster"), help = Title.system("Help", "Hjälp")
        let integrations: [Title] = [.key("commandGroup.tools"), .key("commandGroup.integrations")]
        return [
            [app, .system("About Flimmer", "Om Flimmer")], [app, .key("updates.check")], [app, .system("Settings…", "Inställningar…")],
            [app, .system("Hide Flimmer", "Göm Flimmer")], [app, .system("Quit Flimmer", "Avsluta Flimmer")],
            [file, .system("Close", "Stäng")],
            [edit, .system("Undo", "Ångra")], [edit, .system("Redo", "Gör om")], [edit, .system("Cut", "Klipp ut")],
            [edit, .system("Copy", "Kopiera")], [edit, .system("Paste", "Klistra in")], [edit, .system("Select All", "Markera alla")],
            // Visa: the views by their own titles, and the side panel's switch in both states.
            [view, .key("projectMode.canvas")], [view, .key("projectMode.storyboard")], [view, .key("projectMode.shotList")],
            [view, .key("projectMode.timeline")], [view, .key("projectMode.screenplay")], [view, .key("projectMode.production")],
            [view, .key("sidePanel.show")], [view, .key("sidePanel.hide")], [view, .system("Enter Full Screen", "Använd helskärm")],
            [window, .system("Minimize", "Minimera")],
            // Rendera video… is the Tidslinje menu's, and Arkiv › Exportera has it too (SparkCommands).
            [file, .key("commandGroup.export"), .key("timeline.renderVideo")],
            [help, .key("window.shortcuts")], [help, .key("agentSplash.menu")], [help, .key("licenses.title")],
            [.key("menu.timeline"), .key("canvas.menu.pause")],
            [.key("menu.arrange"), .key("canvas.expandGroup")], [.key("menu.arrange"), .key("canvas.unlock")],
            integrations + [.key("menu.commentsOnCanvas")], integrations + [.key("commentPins.show")],
            integrations + [.key("commentPins.showResolved")], integrations + [.key("commentPins.refresh")],
        ]
    }()

    /// The menu bar in `language` ("sv" or "en"); with `toolbar`, Verktyg is the toolbar's copy.
    static func menus(_ language: String, toolbar: Bool = false, catalog: [String: [String: [String]]]) throws -> [String: Node] {
        let keys = try titleKeys()
        func title(_ t: Title) -> String {
            switch t {
            case .key(let key): catalog[key]?[language]?.first ?? "?\(key)"
            case .system(let en, let sv): language == "sv" ? sv : en
            }
        }
        func top(_ menu: CommandSpec.Menu) -> String {
            switch menu {
            case .app: "Flimmer"
            case .file: title(.system("File", "Arkiv"))
            case .edit: title(.system("Edit", "Redigera"))
            case .view: title(.system("View", "Visa"))
            case .help: title(.system("Help", "Hjälp"))
            case .arrange: title(.key("menu.arrange"))
            case .timeline: title(.key("menu.timeline"))
            case .format: title(.key("commandGroup.format"))
            case .tools: title(.key("commandGroup.tools"))
            }
        }
        func commandTitle(_ id: CommandID) -> String {
            switch id {
            case .exportFCPXML: TimelineExportFormat.fcpxml.title + "…"
            case .exportEDL: TimelineExportFormat.edl.title + "…"
            case .exportResolve: TimelineExportFormat.davinci.title + "…"
            default: keys[id].map { title(.key($0)) } ?? "?\(id)"
            }
        }
        var root: [String: Node] = [:]
        func add(_ path: [String]) {
            guard let first = path.first else { return }
            root[first, default: Node()].insert(path.dropFirst())
        }
        let toolsTitle = top(.tools)
        for spec in CommandRegistry.all {
            guard let menu = spec.menu, !(toolbar && menu == .tools) else { continue }
            add([top(menu)] + (spec.submenu.map { [title(.key($0))] } ?? []) + [commandTitle(spec.id)])
        }
        if toolbar {
            for (id, submenu) in try toolsItems(menuBar: false) {
                add([toolsTitle] + (submenu.map { [title(.key($0))] } ?? []) + [commandTitle(id)])
            }
        }
        for path in menuBarExtras { add(path.map(title)) }
        return root
    }

    /// Verktyg as SparkCommands.swift builds it: each command with the submenu key it stands in
    /// (nil at the top). The menu bar's copy leaves out what only the toolbar's copy shows
    /// (`if !inMenuBar { … }`) and adds the workspace's items after `ProjectToolsMenuItems`.
    static func toolsItems(menuBar: Bool) throws -> [(CommandID, String?)] {
        let source = try text("App/Sources/Workflow/SparkCommands.swift")
        var items = try part(source, from: "struct ProjectToolsMenuItems", to: "    /// Only the menu bar's copy has the key")
        if menuBar { items = removingBlocks(items, after: "if !inMenuBar") }
        // `item(.x)` in ProjectToolsMenuItems, `browserItem(.x)` in the menu bar's Verktyg.
        func ids(_ text: Substring, browser: Bool = false) -> [CommandID] {
            (browser ? text.matches(of: #/browserItem\(\.(\w+)\)/#) : text.matches(of: #/item\(\.(\w+)\)/#))
                .compactMap { CommandID(rawValue: String($0.1)) }
        }
        var out: [(CommandID, String?)] = []
        var rest = items
        while let menu = rest.firstMatch(of: #/Menu\(L\("([^"]+)"\)/#) {
            let key = String(menu.1)
            guard let block = block(in: rest, from: menu.range.upperBound) else { break }
            let inside = rest[block]
            if inside.contains("ForEach(CommandRegistry.screenplayMenu") { out += CommandRegistry.screenplayMenu.map { ($0, key) } }
            out += ids(inside).map { ($0, key) }
            rest.removeSubrange(menu.range.lowerBound..<block.upperBound)
        }
        out += ids(rest[...]).map { ($0, nil) }
        if menuBar {
            let menuBarTools = try part(source, from: "CommandMenu(L(\"commandGroup.tools\"))", to: "    private func projectItem")
            out += ids(menuBarTools[...], browser: true).map { ($0, nil) }
        }
        return out
    }

    /// The range of the brace block that opens at the first "{" after `from`, both braces included.
    static func block(in text: String, from: String.Index) -> Range<String.Index>? {
        guard let open = text[from...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var i = open
        while i < text.endIndex {
            if text[i] == "{" { depth += 1 } else if text[i] == "}" { depth -= 1; if depth == 0 { return open..<text.index(after: i) } }
            i = text.index(after: i)
        }
        return nil
    }

    /// `text` without each `marker … { … }`.
    static func removingBlocks(_ text: String, after marker: String) -> String {
        var out = text
        while let r = out.range(of: marker), let b = block(in: out, from: r.upperBound) { out.removeSubrange(r.lowerBound..<b.upperBound) }
        return out
    }

    // MARK: Reading the paths

    /// Every "Menu › …" in `text` whose first part is one of `tops` as a word of its own, not
    /// deeper in a path that starts elsewhere ("Inställningar… › Arbetssätt"): the menu, what
    /// follows it, and whether the path opens a bold run (`**Arkiv › Exportera**`).
    static func paths(in text: String, tops: Set<String>) -> [(top: String, rest: String, bold: Bool)] {
        let text = text.replacingOccurrences(of: " > ", with: " › ")
        var out: [(top: String, rest: String, bold: Bool)] = []
        for top in tops {
            var from = text.startIndex
            while let r = text.range(of: top + " › ", range: from..<text.endIndex) {
                from = r.upperBound
                let before = text[..<r.lowerBound]
                if let c = before.last, c.isLetter || c.isNumber || c == "-" || c == "/" { continue }
                if before.hasSuffix("› ") { continue }
                out.append((top, String(text[r.upperBound...].prefix(160)), before.hasSuffix("**")))
            }
        }
        return out
    }

    /// The path after the menu's title names one of its items: the longest title (with or without
    /// its ellipsis) that the text starts with and that ends there. A submenu's path goes on into
    /// it; an item that opens a window (Inställningar… › Arbetssätt) may be followed by the window's tabs.
    static func names(_ rest: Substring, in node: Node, bold: Bool) -> Bool {
        let titles = node.children.flatMap { title, child in [(title, child)] + (title.hasSuffix("…") ? [(String(title.dropLast()), child)] : []) }
            .filter { rest.hasPrefix($0.0) }
            .sorted { $0.0.count > $1.0.count }
        for (title, child) in titles {
            let after = rest.dropFirst(title.count)
            if after.hasPrefix(" › ") {
                if child.children.isEmpty || names(after.dropFirst(3), in: child, bold: bold) { return true }
                continue
            }
            if bold ? after.hasPrefix("**") : (title.hasSuffix("…") || ends(after)) { return true }
        }
        return false
    }

    /// The text after an item's title ends the path: the end, punctuation, a parenthesis or a quote.
    static func ends(_ after: Substring) -> Bool {
        guard let c = after.first else { return true }
        return ".,;:)!?\"”*|\n".contains(c) || after.hasPrefix(" (")
    }

    /// A text's paths that name no item, each against the menus allowed for it.
    static func wrong(_ text: String, menus: [[String: Node]]) -> (checked: Int, wrong: [String]) {
        let tops = Set(menus.flatMap(\.keys))
        var checked = 0
        var bad: [String] = []
        for path in paths(in: text, tops: tops) {
            checked += 1
            let ok = menus.contains { m in m[path.top].map { names(path.rest[...], in: $0, bold: path.bold) } ?? false }
            if !ok { bad.append("\(path.top) › \(path.rest.prefix(70))") }
        }
        return (checked, bad)
    }

    /// The paths written with ">" instead of "›".
    static func angled(_ text: String, tops: Set<String>) -> [String] {
        tops.filter { top in
            var from = text.startIndex
            while let r = text.range(of: top + " > ", range: from..<text.endIndex) {
                from = r.upperBound
                if let c = text[..<r.lowerBound].last, c.isLetter || c.isNumber || c == "-" { continue }
                return true
            }
            return false
        }.sorted()
    }

    // MARK: Tests

    @Test("Verktyg's commands stand where the registry says, in the menu bar's copy")
    func theRegistryKnowsTheToolsMenu() throws {
        let source = Set(try Self.toolsItems(menuBar: true).map { "\($0.0.rawValue) › \($0.1 ?? "")" })
        let registry = Set(CommandRegistry.all.filter { $0.menu == .tools }.map { "\($0.id.rawValue) › \($0.submenu ?? "")" })
        #expect(source == registry, "only in the menu: \(source.subtracting(registry).sorted()); only in the registry: \(registry.subtracting(source).sorted())")
        #expect(source.contains("time › commandGroup.production") && source.contains("analytics › "), "the menu was read")
        // The toolbar's copy has more under Projekt.
        let toolbar = Set(try Self.toolsItems(menuBar: false).map { "\($0.0.rawValue) › \($0.1 ?? "")" })
        #expect(toolbar.contains("exportFinalCutPackage › commandGroup.project") && !source.contains("exportFinalCutPackage › commandGroup.project"))
    }

    @Test("Every \"Menu › Item\" in the catalogs names an item of that menu, in the text's own language")
    func catalogPaths() throws {
        let catalog = try Self.catalog()
        let menus = ["sv": try Self.menus("sv", catalog: catalog), "en": try Self.menus("en", catalog: catalog)]
        #expect(menus["sv"]?["Arkiv"]?.children["Exportera"]?.children["Storyboard som PDF…"] != nil, "the Swedish menus were read")
        #expect(menus["en"]?["Tools"]?.children["Production"]?.children["Time Report…"] != nil, "the English menus were read")
        var checked = 0
        for (key, languages) in catalog.sorted(by: { $0.key < $1.key }) {
            for (language, texts) in languages {
                guard let own = menus[language] else { continue }
                for text in texts where text.contains("›") || text.contains(" > ") {
                    let result = Self.wrong(text, menus: [own])
                    checked += result.checked
                    for path in result.wrong { Issue.record("\(key) (\(language)): \"\(path)\" names no item of that menu") }
                    for top in Self.angled(text, tops: Set(own.keys)) { Issue.record("\(key) (\(language)): \"\(top) >\" is written with › between menu and item") }
                }
            }
        }
        #expect(checked >= 5, "the catalogs' menu paths were found (\(checked))")
    }

    @Test("Every \"Menu › Item\" in the manual, the FAQ and the agent guide names an item of that menu")
    func pagePaths() throws {
        let catalog = try Self.catalog()
        let sv = try Self.menus("sv", catalog: catalog), en = try Self.menus("en", catalog: catalog)
        let toolbar = [try Self.menus("sv", toolbar: true, catalog: catalog), try Self.menus("en", toolbar: true, catalog: catalog)]
        var checked = 0
        for page in Self.pages {
            for (number, line) in try Self.text(page).components(separatedBy: "\n").enumerated() where line.contains("›") || line.contains(" > ") {
                let allowed = [sv, en] + (line.localizedCaseInsensitiveContains("toolbar") ? toolbar : [])
                let result = Self.wrong(line, menus: allowed)
                checked += result.checked
                for path in result.wrong { Issue.record("\(page):\(number + 1): \"\(path)\" names no item of that menu") }
                for top in Self.angled(line, tops: Set(sv.keys).union(en.keys)) { Issue.record("\(page):\(number + 1): \"\(top) >\" is written with › between menu and item") }
            }
        }
        #expect(checked > 100, "the pages' menu paths were found (\(checked))")
        // Every chapter of the manual is read.
        let chapters = try FileManager.default.contentsOfDirectory(atPath: Self.repo.appendingPathComponent("site/manual").path).filter { $0.hasSuffix(".md") }
        let named = Self.pages.compactMap { $0.hasPrefix("site/manual/") ? String($0.dropFirst("site/manual/".count)) : nil }
        #expect(Set(chapters) == Set(named), "a chapter of the manual is missing from MenuPathTests.pages")
    }

    @Test("The reader finds a path, its end and a submenu, and a wrong item")
    func theReaderReadsPaths() {
        var file = Node(), tools = Node()
        file.insert(["Exportera", "Storyboard som PDF…"][...])
        file.insert(["Exportera projekt…"][...])
        tools.insert(["Produktion", "Tidrapport…"][...])
        let menus = ["Arkiv": file, "Verktyg": tools]
        #expect(Self.wrong("Välj **Arkiv › Exportera projekt…** (File › Export Project…)", menus: [menus]).wrong.isEmpty)
        #expect(Self.wrong("under **Arkiv › Exportera › Storyboard som PDF…**", menus: [menus]).wrong.isEmpty)
        #expect(Self.wrong("Öppna Verktyg › Produktion › Tidrapport.", menus: [menus]).wrong.isEmpty)
        #expect(Self.wrong("**Arkiv › Exportera projektet**", menus: [menus]).wrong.count == 1, "a bold path is the whole run")
        #expect(Self.wrong("Verktyg › Produktion › Tidrapporter.", menus: [menus]).wrong.count == 1)
        #expect(Self.wrong("Verktyg › Historik.", menus: [menus]).wrong.count == 1)
        #expect(Self.wrong("Manus › Verktyg › Historik och Inställningar… › Arbetssätt", menus: [menus]).checked == 0, "deeper in another path")
        #expect(Self.angled("(Arkiv > Exportera projekt…)", tops: ["Arkiv"]) == ["Arkiv"])
    }
}
