import Foundation
import Testing
@testable import SparkKit

/// The source half of AgentCoverageTests: `WindowAction` is
/// the list of what a person can do in a window that is not a command, and this test holds the
/// list to the views. Every control in the views the list was written from names its row with a
/// `// action: <id>` line right above it (several ids: `// action: a, b`), every id named is a
/// row, and every row is named by a view, so the list neither misses a control nor keeps a row
/// that no view has. The views are read with a Swift tokenizer, not a grep: a control in a
/// string, a comment or a `#if false` block is no control, and `// action:` in a string is no link.
/// A control that runs a command of the registry names the command instead (`// action:
/// command.newShot`): it is that command, with its menu, ⌘K row and agent path, and
/// it runs it the menu bar's way (`theButtonsOfACommandRunTheRegistry`).
@Suite struct AgentCoverageSourceTests {
    /// The views the list was written from (the first list's views and the export buttons,
    /// and CanvasNavigation's bar, drawing tools and Ordna menu), in one place. A new view file is picked up by its name: every file under App/Sources whose
    /// name ends in one of `viewSuffixes` must stand here or in `exempt` with a reason
    /// (`everyViewFileIsListedOrExempt`), and a file with a `// action:` line must stand here.
    static let files = [
        "App/Sources/AudioTools/AnimaticScreen.swift", "App/Sources/AudioTools/RadioPlaySheet.swift",
        "App/Sources/AudioTools/VoiceoverSheet.swift", "App/Sources/Canvas/CanvasAudio.swift",
        "App/Sources/Canvas/CanvasChrome.swift", "App/Sources/Canvas/CanvasMenu.swift",
        "App/Sources/Canvas/CanvasNavigation.swift",
        "App/Sources/Canvas/CanvasNSView.swift", "App/Sources/Canvas/CanvasView.swift",
        "App/Sources/Canvas/Lightbox.swift", "App/Sources/Canvas/NodeHistoryPanel.swift",
        "App/Sources/Canvas/PromptInfoPanel.swift", "App/Sources/Canvas/UpscaleCompareView.swift",
        "App/Sources/Creative/CommentEditing.swift", "App/Sources/Creative/CopilotPanel.swift",
        "App/Sources/Creative/HistorySheet.swift", "App/Sources/Creative/LookDevSheet.swift",
        "App/Sources/Creative/SearchSheet.swift", "App/Sources/Creative/TeamChatPanel.swift",
        "App/Sources/Generation/PromptBar.swift", "App/Sources/Generation/PromptBarModel.swift",
        "App/Sources/Generation/PromptOptionsPopover.swift", "App/Sources/Library/EntityDetailView.swift",
        "App/Sources/Library/LibraryViews.swift", "App/Sources/Pipeline/ProjectCostSheet.swift",
        "App/Sources/Pipeline/ScriptToAnimaticSheet.swift", "App/Sources/Production/ProductionScreen.swift",
        "App/Sources/ProductionTools/AssetVersionsSheet.swift", "App/Sources/ProductionTools/ChainOfTitleSheet.swift",
        "App/Sources/ProductionTools/ChangesSheet.swift", "App/Sources/ProductionTools/ComfyUIPanel.swift",
        "App/Sources/ProductionTools/CommentPinsOverlay.swift", "App/Sources/ProductionTools/ExportPresetsSheet.swift",
        "App/Sources/ProductionTools/PhotoshopLinkController.swift", "App/Sources/ProductionTools/ProductionToolsSupport.swift",
        "App/Sources/ProductionTools/PromptHistorySheet.swift", "App/Sources/ProductionTools/ScoutsSheet.swift",
        "App/Sources/ProductionTools/ShotSuggestionsSheet.swift", "App/Sources/ProductionTools/SiblingEditController.swift",
        "App/Sources/ProductionTools/TemplateGallerySheet.swift", "App/Sources/ProductionTools/TimeTrackingSheet.swift",
        "App/Sources/ProductionTools/UnreturnedEdits.swift", "App/Sources/Projects/CanvasJournalViews.swift",
        "App/Sources/Screenplay/ScriptJournalViews.swift",
        "App/Sources/Projects/ContextInspector.swift", "App/Sources/Projects/ProjectBrowserView.swift",
        "App/Sources/Projects/ProjectPackageViews.swift", "App/Sources/Projects/ProjectScreen.swift",
        "App/Sources/Projects/ProjectSettingsSheet.swift", "App/Sources/Projects/StartPage.swift",
        "App/Sources/Projects/WorkspaceTrashViews.swift", "App/Sources/Screenplay/SceneSyncSheet.swift",
        "App/Sources/Screenplay/ScreenplayEditor.swift", "App/Sources/Screenplay/ScreenplayFormatting.swift",
        "App/Sources/Screenplay/ScreenplayScreen.swift", "App/Sources/Screenplay/ScriptCommentsPanel.swift",
        "App/Sources/Screenplay/ScriptStructurePanel.swift", "App/Sources/Screenplay/ScriptVersionsPanel.swift",
        "App/Sources/ScreenplayTools/ContinuityPane.swift", "App/Sources/ScreenplayTools/DramaturgPanel.swift",
        "App/Sources/ScreenplayTools/ScreenplayCastViews.swift", "App/Sources/ScreenplayTools/ScreenplayTools.swift",
        "App/Sources/ScreenplayTools/ScriptBranchesPanel.swift", "App/Sources/ScreenplayTools/ScriptBreakdownPane.swift",
        "App/Sources/ScreenplayTools/ScriptChatPanel.swift", "App/Sources/ScreenplayTools/ScriptRewritePanel.swift",
        "App/Sources/ScreenplayTools/StoryClockPane.swift", "App/Sources/Settings/ModeSettingsPane.swift",
        "App/Sources/Settings/WorkspaceSettingsSheet.swift", "App/Sources/Shots/ProjectTrashSheet.swift",
        "App/Sources/Shots/ShotBoardView.swift", "App/Sources/Shots/ShotDueDateViews.swift",
        "App/Sources/Shots/ShotGenerateSection.swift", "App/Sources/Shots/ShotInspectorParts.swift",
        "App/Sources/Shots/ShotViews.swift", "App/Sources/Shots/StructureTrashNotice.swift",
        "App/Sources/Support/QuitController.swift", "App/Sources/Timeline/PackageExportJob.swift",
        "App/Sources/Timeline/TimelineAudioEditor.swift", "App/Sources/Timeline/TimelineRenderSheet.swift",
        "App/Sources/Timeline/TimelineScreen.swift", "App/Sources/Timeline/TranscriptSection.swift",
        "App/Sources/Workflow/PromptHistoryPanel.swift", "App/Sources/Workspace/AnalyticsView.swift",
        "App/Sources/Workspace/PresenceList.swift",
        "App/Sources/Workspace/WorkspaceActivity.swift", "App/Sources/Workspace/WorkspaceAssetsView.swift",
        "App/Sources/World3D/World3DViews.swift",
        // The timeline's keys (TimelineKeys): the table its key monitor runs.
        "Packages/SparkKit/Sources/SparkKit/Support/Shortcuts.swift",
    ]

    /// View files under App/Sources that the list does not cover, each with why.
    static let exempt: [String: String] = [
        "App/Sources/Agent/SiblingRequestNoticeView.swift": "the agent's own notice: what a sibling asked for, not the window's work",
        "App/Sources/Canvas/ShortcutsPanel.swift": "the Kortkommandon window: a list to read, its search field changes nothing",
        "App/Sources/ProductionTools/ProductionToolsSheets.swift": "only routes the tools' sheets, which are listed one by one",
        "App/Sources/Session/LocalModeViews.swift": "outside a project window: Work on This Mac's start, the session's (system)",
        "App/Sources/Session/LoginView.swift": "outside a project window: signing in is the person's (keys and consent)",
        "App/Sources/Session/InviteLinkViews.swift": "outside a project window: accepting an invitation is the person's (consent)",
        "App/Sources/Settings/AgentSettingsPane.swift": "the Settings window: the agent never widens its own access",
        "App/Sources/Settings/AISettingsPane.swift": "the Settings window: API keys and providers (keys)",
        "App/Sources/Settings/AppSettingsView.swift": "the Settings window: the app's own preferences, not a project's work",
        "App/Sources/Settings/LicensesPanel.swift": "the Settings window: the licenses, to read",
        "App/Sources/Settings/ProviderTermsNoteView.swift": "a note with a link to a provider's terms, nothing to do",
        "App/Sources/Support/AppSheet.swift": "the sheets' frame, no control of its own",
        "App/Sources/Support/ExportPreflightSheet.swift": "the export's check before a save panel (panel files)",
        "App/Sources/Support/MissingMediaViews.swift": "the missing media notice; an agent has media.missing",
        "App/Sources/Support/PlayerView.swift": "a video player (audience)",
        "App/Sources/Support/StatusViews.swift": "status texts, no control",
        "App/Sources/Support/ToolSheet.swift": "the tool sheets' frame (Klar, Avbryt), around sheets listed one by one",
        "App/Sources/Timeline/WaveformView.swift": "draws a waveform, no control",
        "App/Sources/Workflow/CommandPaletteView.swift": "⌘K: every row is a registry command, held by CommandRegistryTests",
    ]

    static let viewSuffixes = ["View", "Views", "Sheet", "Sheets", "Panel", "Pane", "Inspector", "Popover", "Screen"]

    /// Every row's id.
    static let ids = Set(WindowAction.all.map(\.id))
    /// A link to a registry command: `command.<CommandID>`.
    static let commandPrefix = "command."
    static func command(_ id: String) -> CommandID? {
        id.hasPrefix(commandPrefix) ? CommandID(rawValue: String(id.dropFirst(commandPrefix.count))) : nil
    }

    /// The listed views, each read once for all the tests (a file that is gone reads as empty
    /// and fails `everyViewFileIsListedOrExempt`).
    static let sources: [String: SwiftSource] = Dictionary(files.map { ($0, SwiftSource((try? AppSource.read($0)) ?? "")) }) { first, _ in first }

    static func read(_ file: String) throws -> SwiftSource { try sources[file] ?? SwiftSource(AppSource.read(file)) }

    // 1: every control in the listed views names its row.
    @Test func everyControlNamesAWindowAction() throws {
        var count = 0
        for file in Self.files {
            let source = try Self.read(file)
            for control in source.controls {
                count += 1
                #expect(!source.links(above: control.line).isEmpty, "\(file):\(control.line): \(control.kind) without a // action: line above it")
            }
        }
        #expect(count >= 800, "the views' controls are read (\(count))")
    }

    // 2: an id that is named is a row of WindowAction, or a command of the registry.
    @Test func everyNamedIdIsAWindowAction() throws {
        for file in Self.files {
            for link in try Self.read(file).links {
                for id in link.ids {
                    #expect(Self.ids.contains(id) || Self.command(id) != nil, "\(file):\(link.line): \(id) is not in WindowAction nor a command")
                }
            }
        }
    }

    /// The views' buttons that are registry commands, and the direct calls they
    /// made before: none of those may come back in the view, so a button cannot go round the
    /// registry (its reason, its availability, its agent path).
    static let oneCodePath: [(file: String, commands: Set<CommandID>, bypasses: [String])] = [
        ("App/Sources/Screenplay/ScreenplayScreen.swift", Set(CommandRegistry.screenplayPanels), ["inspector.show(", "inspector.toggle("]),
        ("App/Sources/ScreenplayTools/ScreenplayTools.swift", Set(CommandRegistry.screenplayPanels), ["inspector.show(", "inspector.toggle("]),
        ("App/Sources/Shots/ShotViews.swift", [.newShot, .newScene, .newStory, .projectTrash, .exportStoryboardPDF, .shotsFromSelection],
         ["session.newShot(", "naming = ", "ProjectTrashSheet(", "StoryboardPDFSheet(", "createShotsFromSelection("]),
    ]

    // 6: a control linked to a command runs it through the registry (`runCommand`, the project
    // window's `CommandTarget.perform`), never round it; and each of these commands has its control.
    @Test func theButtonsOfACommandRunTheRegistry() throws {
        for (file, commands, bypasses) in Self.oneCodePath {
            let text = try AppSource.read(file)
            let lines = text.components(separatedBy: "\n")
            let source = try Self.read(file)
            var linked: Set<CommandID> = []
            for control in source.controls {
                let named = source.links(above: control.line).compactMap(Self.command)
                guard !named.isEmpty else { continue }
                linked.formUnion(named)
                // The control's own lines: from it to the next control or link (at most 12 lines).
                let next = (source.controls.map(\.line) + source.links.map(\.line)).filter { $0 > control.line }.min() ?? lines.count + 1
                let body = lines[(control.line - 1)..<min(next - 1, control.line + 11, lines.count)].joined(separator: "\n")
                #expect(body.contains("runCommand("), "\(file):\(control.line): \(control.kind) of \(named.map(\.rawValue)) does not run the registry (runCommand)")
            }
            #expect(linked.isSuperset(of: commands), "\(file): no control of \(commands.subtracting(linked).map(\.rawValue).sorted())")
            for bypass in bypasses {
                for (i, line) in lines.enumerated() where line.contains(bypass) && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                    Issue.record("\(file):\(i + 1): \(bypass) goes round the registry; run the command with runCommand")
                }
            }
        }
        // The window gives the views the menu bar's way: `CommandTarget.perform` with the button's subject.
        let screen = try AppSource.read("App/Sources/Projects/ProjectScreen.swift")
        #expect(screen.contains(".environment(\\.runCommand, RunCommand { id, subject in"))
        #expect(screen.contains("target.subject = subject") && screen.contains("target.perform(id)"))
    }

    // 3: every row is named by a view: the list keeps no dead rows.
    @Test func everyWindowActionIsInAView() throws {
        var named: Set<String> = []
        for file in Self.files { for link in try Self.read(file).links { named.formUnion(link.ids) } }
        #expect(named.compactMap(Self.command).count > 0, "the views name commands too")
        for action in WindowAction.all where !named.contains(action.id) {
            Issue.record("\(action.id) (\(action.place)): no view names it, a dead row")
        }
    }

    // 4: a new view file is listed or exempt, and every link is in a listed file.
    @Test func everyViewFileIsListedOrExempt() throws {
        let listed = Set(Self.files)
        #expect(listed.count == Self.files.count, "a file twice")
        #expect(listed.isDisjoint(with: Self.exempt.keys), "listed and exempt")
        for file in Self.files { #expect(FileManager.default.fileExists(atPath: AppSource.repo.appendingPathComponent(file).path), "\(file) is gone") }
        for (file, why) in Self.exempt {
            #expect(FileManager.default.fileExists(atPath: AppSource.repo.appendingPathComponent(file).path) && !why.isEmpty, "\(file)")
        }
        for file in AppSource.swiftFiles(under: "App/Sources") where !listed.contains(file) {
            let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
            if Self.viewSuffixes.contains(where: name.hasSuffix) {
                #expect(Self.exempt[file] != nil, "\(file) is a view: list it in AgentCoverageSourceTests.files (its controls then need // action:) or exempt it with a reason")
            }
            if let link = try Self.read(file).links.first {
                Issue.record("\(file):\(link.line): a // action: line in a file the test does not read; list the file")
            }
        }
    }

    // 5: the tokenizer: strings, comments and `#if false` are no controls and no links.
    @Test func theTokenizerSkipsStringsCommentsAndIfFalse() {
        let source = SwiftSource(#"""
        // action: a
        Button("x") {}
        let s = "Button(\"no\")" + #"Toggle("no")"#
        /* Picker( /* nested */ Slider( */
        let m = """
            // action: notALink
            Stepper(
            \(Toggle(isOn: $on) { })
            """
        #if false
        Button("gone") {}
        #else
        // action: b, c
        Picker("p", selection: $p) {}
        #endif
        foo.Button(1); func Button() {}
        items.append(.action("t") { _ in })
        x.action(1); switch item { case .action(let t): t }
        """#)
        #expect(source.controls.map(\.line) == [2, 8, 14, 17])
        #expect(source.controls.map(\.kind) == ["Button", "Toggle", "Picker", ".action"])
        #expect(source.links.map(\.ids) == [["a"], ["b", "c"]])
        #expect(source.links(above: 2) == ["a"] && source.links(above: 14) == ["b", "c"] && source.links(above: 8).isEmpty)
    }
}

/// Swift source read as tokens (in the manner of Tools/test-force-unwraps.py): string literals
/// (`"…"`, `"""…"""`, raw `#"…"#` with any number of #) are skipped, their interpolations read
/// as code; comments (`//` and nested `/* */`) give no token, but a `//` comment on a line of its
/// own is kept for its `action:` ids; a `#if false` block is skipped to its `#else` or `#endif`.
/// Regex literals are not read (none of the views has one).
struct SwiftSource {
    struct Token { let text: String; let line: Int; let isCode: Bool }
    struct Control { let kind: String; let line: Int }
    struct Link { let line: Int; let ids: [String] }

    /// The controls a person works with. CanvasMenuItem's `.action(` is a canvas context menu item.
    static let controlNames: Set<String> = ["Button", "Toggle", "Picker", "Stepper", "Slider", "TitledButton", "DatePicker", "ColorPicker"]
    static let declarations: Set<String> = ["func", "struct", "class", "enum", "extension", "protocol", "typealias", "case"]
    static let keywords: Set<String> = ["in", "return", "case", "else", "try", "await", "throw", "where", "if", "guard", "while", "yield"]

    private(set) var tokens: [Token] = []
    /// Line → the text of a `//` comment that is alone on its line.
    private(set) var ownLineComments: [Int: String] = [:]

    init(_ text: String) {
        var lexer = Lexer(Array(text.utf8))
        lexer.lex(untilParen: false)
        tokens = Self.withoutIfFalse(lexer.tokens)
        ownLineComments = lexer.ownLineComments
    }

    var controls: [Control] {
        var found: [Control] = []
        for (k, t) in tokens.enumerated() where t.isCode {
            let next = k + 1 < tokens.count ? tokens[k + 1].text : ""
            let prev = k > 0 ? tokens[k - 1].text : ""
            if Self.controlNames.contains(t.text), next == "(" || next == "{", prev != ".", !Self.declarations.contains(prev) {
                found.append(Control(kind: t.text, line: t.line))
            }
            // An implicit member `.action(`: after an operator or a keyword, not after a value,
            // and not a pattern (`case .action(let title, …)` reads a menu item).
            if t.text == "action", prev == ".", next == "(", k < 2 || tokens[k - 2].text != "case" {
                let before = k > 1 ? tokens[k - 2] : nil
                let afterValue = before.map { b in
                    [")", "]", "}", "?", "!"].contains(b.text) || !b.isCode || (Self.isIdentifier(b.text) && !Self.keywords.contains(b.text))
                } ?? false
                if !afterValue { found.append(Control(kind: ".action", line: t.line)) }
            }
        }
        return found
    }

    /// Every `// action:` line, with its ids.
    var links: [Link] {
        ownLineComments.keys.sorted().compactMap { line in Self.ids(in: ownLineComments[line] ?? "").map { Link(line: line, ids: $0) } }
    }

    /// The ids of the `// action:` lines in the run of comment lines right above `line`.
    func links(above line: Int) -> [String] {
        var ids: [String] = [], l = line - 1
        while let text = ownLineComments[l] {
            ids += Self.ids(in: text) ?? []
            l -= 1
        }
        return ids
    }

    static func ids(in comment: String) -> [String]? {
        let body = comment.dropFirst(2).drop { $0 == " " }
        guard body.hasPrefix("action:") else { return nil }
        return body.dropFirst("action:".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func isIdentifier(_ s: String) -> Bool {
        guard let c = s.unicodeScalars.first else { return false }
        return c == "_" || c == "$" || CharacterSet.letters.contains(c) || c.value >= 0x80
    }

    /// The tokens outside `#if false` blocks (a block's `#else` part is kept).
    static func withoutIfFalse(_ tokens: [Token]) -> [Token] {
        var out: [Token] = [], stack: [Bool] = [], skipping = 0, k = 0
        while k < tokens.count {
            let t = tokens[k]
            if t.text == "#if" {
                let isFalse = k + 1 < tokens.count && tokens[k + 1].text == "false" && (k + 2 >= tokens.count || tokens[k + 2].line != tokens[k + 1].line)
                stack.append(isFalse)
                if isFalse { skipping += 1; k += 2; continue }
            } else if (t.text == "#else" || t.text == "#elseif"), let top = stack.last {
                if top { skipping -= 1; stack[stack.count - 1] = false }
            } else if t.text == "#endif", let top = stack.popLast() {
                if top { skipping -= 1 }
            }
            if skipping == 0 { out.append(t) }
            k += 1
        }
        return out
    }

    private struct Lexer {
        let s: [UInt8]
        var i = 0, line = 1
        var tokens: [Token] = []
        var ownLineComments: [Int: String] = [:]
        var lineHasCode = false

        init(_ s: [UInt8]) { self.s = s }

        static func isIdentByte(_ c: UInt8) -> Bool {
            (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39) || c == 0x5F || c == 0x24 || c >= 0x80
        }

        func at(_ k: Int) -> UInt8 { k < s.count ? s[k] : 0 }
        func starts(_ p: String, _ k: Int) -> Bool {
            var j = k
            for b in p.utf8 {
                guard j < s.count, s[j] == b else { return false }
                j += 1
            }
            return true
        }

        mutating func step() {
            if s[i] == 0x0A { line += 1; lineHasCode = false }
            i += 1
        }

        mutating func emit(_ text: String, code: Bool = true) {
            tokens.append(Token(text: text, line: line, isCode: code))
            lineHasCode = true
        }

        mutating func lex(untilParen: Bool) {
            var depth = 0
            while i < s.count {
                let c = s[i]
                if c == 0x0A || c == 0x20 || c == 0x09 || c == 0x0D { step(); continue }
                if starts("//", i) {
                    let start = i
                    while i < s.count, s[i] != 0x0A { i += 1 }
                    if !lineHasCode { ownLineComments[line] = String(decoding: s[start..<i], as: UTF8.self) }
                    continue
                }
                if starts("/*", i) {
                    var nest = 0
                    while i < s.count {
                        if starts("/*", i) { nest += 1; i += 2 } else if starts("*/", i) { nest -= 1; i += 2; if nest == 0 { break } } else { step() }
                    }
                    continue
                }
                if c == 0x23 || c == 0x22 {  // # or "
                    var j = i
                    while at(j) == 0x23 { j += 1 }
                    if at(j) == 0x22 { string(hashes: j - i); continue }
                }
                if c == 0x23, Self.isIdentByte(at(i + 1)) {  // #if, #else, #endif, #selector …
                    var j = i + 1
                    while j < s.count, Self.isIdentByte(s[j]) { j += 1 }
                    emit(String(decoding: s[i..<j], as: UTF8.self))
                    i = j
                    continue
                }
                if Self.isIdentByte(c), !(c >= 0x30 && c <= 0x39) {
                    var j = i
                    while j < s.count, Self.isIdentByte(s[j]) { j += 1 }
                    emit(String(decoding: s[i..<j], as: UTF8.self))
                    i = j
                    continue
                }
                if c == 0x60 {  // `name`
                    var j = i + 1
                    while j < s.count, s[j] != 0x60, s[j] != 0x0A { j += 1 }
                    emit(String(decoding: s[(i + 1)..<j], as: UTF8.self))
                    i = min(j + 1, s.count)
                    continue
                }
                if c >= 0x30 && c <= 0x39 {
                    var j = i
                    while j < s.count, Self.isIdentByte(s[j]) || s[j] == 0x2E { j += 1 }
                    emit(String(decoding: s[i..<j], as: UTF8.self))
                    i = j
                    continue
                }
                if untilParen {
                    if c == 0x28 { depth += 1 } else if c == 0x29 {
                        if depth == 0 { i += 1; return }
                        depth -= 1
                    }
                }
                emit(String(UnicodeScalar(c)))
                i += 1
            }
        }

        /// A string literal at i (after `hashes` #): one non-code token, its interpolations lexed as code.
        mutating func string(hashes: Int) {
            emit("\"", code: false)
            i += hashes
            let multi = starts("\"\"\"", i)
            let quote = multi ? "\"\"\"" : "\""
            i += quote.utf8.count
            let close = quote + String(repeating: "#", count: hashes)
            let escape = "\\" + String(repeating: "#", count: hashes)
            while i < s.count {
                if starts(close, i) { i += close.utf8.count; lineHasCode = true; return }
                if starts(escape, i) {
                    i += escape.utf8.count
                    if at(i) == 0x28 { i += 1; lex(untilParen: true) } else if i < s.count { step() }
                    continue
                }
                if s[i] == 0x0A, !multi { return }  // an unterminated literal ends at the line
                step()
            }
        }
    }
}
