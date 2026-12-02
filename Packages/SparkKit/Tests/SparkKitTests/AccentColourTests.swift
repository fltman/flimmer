import Foundation
import Testing

/// Flimmer's orange, and no system blue anywhere (the owner's decision of 2026-12-01; option B
/// for the controls the same day; always dark since 2026-12-02, so only the dark values
/// count). The icon's orange asset (#FFA630), the text orange as every window
/// root's tint, the readable fill as the app's global accent and on every control macOS fills
/// with white on it, and the app's code
/// (no system blue, no system accent where the app's colour belongs). `Tools/check-strings.py` rule 9 says the same in the gate with a list for the blue
/// categories; this test reads the code tokens the same way, so either one catches a new
/// `Color.blue` or `controlAccentColor`.
@Suite struct AccentColourTests {
    @Test func theAccentAssetIsTheIconsOrange() throws {
        let accent = try AccentTokenContrastTests.colorset("AccentColor")
        #expect(accent.dark.description == "#FFA630")
    }

    /// The controls' accent is the readable fill (a design decision, option B): the
    /// global accent and the name the code uses for it are the same asset.
    @Test func theReadableFillIsTheAppsGlobalAccent() throws {
        let project = try SourceCorpus.text("project.yml")
        #expect(project.contains("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentFill\n"))
        let theme = try SourceCorpus.text("App/Sources/Support/SparkTheme.swift")
        #expect(theme.contains("static let sparkAccentFill = Color(\"AccentFill\")"))
        #expect(theme.contains("static let sparkOrange = Color(\"AccentColor\")"))
        let fill = try AccentTokenContrastTests.colorset("AccentFill")
        #expect(fill.dark.description == "#AE5C00")
    }

    /// macOS gives the app's AccentColor only while the user's accent is "Flerfärgad", so every
    /// window root sets Flimmer's orange itself, through ONE helper: `sparkWindowStyle()`, whose
    /// modifier tints with the text orange, `sparkAccent` (the label of every tinted button; the
    /// filled controls ask for the fill themselves), and makes the window dark. Each scene of
    /// `SparkApp` ends its content in it.
    @Test func everyWindowRootTakesFlimmersAccentThroughTheOneHelper() throws {
        let app = try SourceCorpus.text("App/Sources/SparkApp.swift")
        let style = try #require(AppSource.body(of: "private struct SparkWindowStyle", in: app))
        #expect(style.contains(".tint(Color.sparkAccent)\n") && style.contains(".preferredColorScheme(.dark)"))
        let tokens = SwiftSource(app).tokens.filter(\.isCode)
        var scenes = 0
        for (k, t) in tokens.enumerated() where Self.sceneNames.contains(t.text) && k > 0 && tokens[k - 1].text != "." {
            // The scene's content: its first `{ … }` after the name (and its arguments).
            guard let open = tokens[(k + 1)...].firstIndex(where: { $0.text == "{" }) else { continue }
            var depth = 0, close = open
            for j in open..<tokens.count {
                if tokens[j].text == "{" { depth += 1 } else if tokens[j].text == "}" { depth -= 1; if depth == 0 { close = j; break } }
            }
            let content = tokens[open...close].map(\.text)
            scenes += 1
            #expect(content.contains("sparkWindowStyle"), "\(t.text) at SparkApp.swift:\(t.line) does not end its content in .sparkWindowStyle()")
        }
        #expect(scenes >= 5, "the scenes of SparkApp were not found (\(scenes))")
    }

    static let sceneNames: Set<String> = ["WindowGroup", "Window", "Settings", "MenuBarExtra", "DocumentGroup", "UtilityWindow"]

    /// The places in `text` where a control that macOS FILLS with the tint and writes white on
    /// is made without the readable fill: a bare `.buttonStyle(.borderedProminent)`,
    /// `.keyboardShortcut(.defaultAction)` or `.pickerStyle(.segmented)` (under the root's text
    /// orange white on it would be 1.95:1), and a `.defaultAction` anywhere else unless the line
    /// gives it the fill itself or is a `TitledButton` (AppKit, which takes the global accent,
    /// the fill).
    static func unfilled(in text: String, file: String) -> [Hit] {
        let lines = text.components(separatedBy: "\n")
        let tokens = SwiftSource(text).tokens.filter(\.isCode)
        func tok(_ k: Int) -> String { k >= 0 && k < tokens.count ? tokens[k].text : "" }
        var found: [Hit] = []
        for (k, t) in tokens.enumerated() where tok(k - 1) == "." {
            let line = t.line >= 1 && t.line <= lines.count ? lines[t.line - 1] : ""
            switch t.text {
            case "borderedProminent":
                found.append(Hit(file: file, line: t.line, what: ".borderedProminent without the fill (sparkProminentButton())"))
            case "segmented" where tok(k - 3) == "pickerStyle":
                found.append(Hit(file: file, line: t.line, what: ".segmented without the fill (sparkSegmented())"))
            case "defaultAction" where !line.contains("sparkAccentFill") && !line.contains("TitledButton("):
                found.append(Hit(file: file, line: t.line, what: ".defaultAction without the fill (sparkDefaultAction())"))
            default:
                break
            }
        }
        return found
    }

    @Test func theFillReaderFindsWhatItShouldAndNothingElse() {
        let sample = """
        Button(t) {}.buttonStyle(.borderedProminent)
        Button(t) {}.keyboardShortcut(.defaultAction)
        Picker(t, selection: $s) {}.pickerStyle(.segmented)
        Button(t) {}.keyboardShortcut(done ? .defaultAction : .cancelAction)
        Button(t) {}.sparkProminentButton()
        Button(t) {}.sparkDefaultAction()
        Picker(t, selection: $s) {}.sparkSegmented()
        Button(t) {}.keyboardShortcut(done ? .defaultAction : nil).tint(done ? Color.sparkAccentFill : Color.sparkAccent)
        TitledButton(t, kind: .prominent, key: .defaultAction, identifier: "x") {}
        // .buttonStyle(.borderedProminent) in a comment
        let s = ".keyboardShortcut(.defaultAction)"
        """
        let found = Self.unfilled(in: sample, file: "Sample.swift")
        #expect(found.map(\.line) == [1, 2, 3, 4], "\(found)")
    }

    /// Every control macOS fills with white on it takes the readable fill: the root's
    /// tint is the text orange, for the labels.
    @Test func theFilledControlsTakeTheReadableFill() throws {
        var found: [Hit] = []
        for file in SourceCorpus.files(under: "App/Sources")
        where !Self.ownFiles.contains(file) && file != "App/Sources/Support/TitledButton.swift" {
            found += Self.unfilled(in: try SourceCorpus.text(file), file: file)
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No window is made any other way: no scene outside `SparkApp`, no SwiftUI hosted in AppKit.
    @Test func swiftUIIsHostedOnlyThroughTheWindowRoots() throws {
        var found: [String] = []
        for file in SourceCorpus.files(under: "App/Sources") + SourceCorpus.files(under: "Packages/SparkKit/Sources") {
            let tokens = SwiftSource(try SourceCorpus.text(file)).tokens.filter(\.isCode)
            for (k, t) in tokens.enumerated() {
                let next = k + 1 < tokens.count ? tokens[k + 1].text : ""
                let prev = k > 0 ? tokens[k - 1].text : ""
                if t.text.hasPrefix("NSHosting") { found.append("\(file):\(t.line): \(t.text)") }
                if file != "App/Sources/SparkApp.swift", Self.sceneNames.contains(t.text), next == "(" || next == "{", prev != "." {
                    found.append("\(file):\(t.line): a \(t.text) scene")
                }
            }
        }
        #expect(found.isEmpty, "A window that does not go through SparkApp's scenes and sparkWindowStyle() shows the user's accent, not Flimmer's: \(found)")
    }

    /// `StatusProgress` is the series' shared status blue: a state's colour, for status badges
    /// and labels through `StatusKind` only. A progress bar or a spinner is a control and takes
    /// the accent (the window root's tint), never the status blue (2026-12-01).
    @Test func theStatusBlueIsAStatesColourAndProgressIndicatorsTakeTheAccent() throws {
        var found: [String] = []
        for file in SourceCorpus.files(under: "App/Sources") + SourceCorpus.files(under: "Packages/SparkKit/Sources") {
            let lines = try SourceCorpus.text(file).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() {
                if line.contains("\"StatusProgress\""), file != "Packages/SparkKit/Sources/SparkKit/Support/StatusKind.swift" {
                    found.append("\(file):\(n + 1): the status blue named outside StatusKind")
                }
                if line.contains("ProgressView"), line.contains("StatusKind") || line.contains(".progress.color") {
                    found.append("\(file):\(n + 1): a progress indicator in a state's colour")
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
        // The state's own view of progress is a plain ProgressView, so it takes the accent.
        let views = try SourceCorpus.text("App/Sources/Support/StatusViews.swift")
        #expect(views.contains("ProgressView().controlSize(.small)"))
    }

    /// The names that are system blue or the system's accent (and what AppKit derives from it):
    /// the user's own accent when they picked one, and blue for links under every accent.
    static let systemNames: Set<String> = [
        "systemBlue", "accentColor", "controlAccentColor", "selectedContentBackgroundColor", "keyboardFocusIndicatorColor",
        "alternateSelectedControlColor", "selectedControlColor", "selectedTextBackgroundColor", "linkColor",
    ]
    /// Where the tokens and the link helpers are made.
    static let ownFiles: Set<String> = ["App/Sources/Support/SparkTheme.swift"]

    struct Hit: CustomStringConvertible, Equatable {
        let file: String, line: Int, what: String
        var description: String { "\(file):\(line): \(what)" }
    }

    /// The places in `text` where code asks for system blue or the system's accent. A line that
    /// says why (`accent:ok <reason>`, or a category colour's `status:ok <reason>`) is let through.
    static func hits(in text: String, file: String) -> [Hit] {
        let lines = text.components(separatedBy: "\n")
        func justified(_ line: Int) -> Bool {
            guard line >= 1, line <= lines.count else { return false }
            return lines[line - 1].range(of: #"(accent|status):ok[ \t]+\S"#, options: .regularExpression) != nil
        }
        let tokens = SwiftSource(text).tokens.filter(\.isCode)
        func tok(_ k: Int) -> String { k >= 0 && k < tokens.count ? tokens[k].text : "" }
        /// `.name` as an implicit member (not `value.name`), or on Color/NSColor.
        func memberOfNothingOrColour(_ k: Int) -> Bool {
            guard tok(k - 1) == "." else { return false }
            let before = tok(k - 2)
            if ["Color", "NSColor", "UIColor", "CGColor"].contains(before) { return true }
            return !(SwiftSource.isIdentifier(before) || [")", "]", "}", "?", "!"].contains(before)) || SwiftSource.keywords.contains(before)
        }
        var found: [Hit] = []
        for (k, t) in tokens.enumerated() {
            var what: String?
            if systemNames.contains(t.text) { what = t.text }
            else if t.text == "blue", memberOfNothingOrColour(k), tok(k + 1) != ":" { what = ".blue" }
            else if t.text == "tint", memberOfNothingOrColour(k), tok(k + 1) != "(" { what = ".tint as a colour" }
            else if t.text == "buttonStyle", tok(k + 1) == "(", tok(k + 2) == ".", tok(k + 3) == "link" { what = ".buttonStyle(.link)" }
            else if t.text == "Link", tok(k + 1) == "(", tok(k - 1) != "." {
                var depth = 0, j = k + 1
                while j < tokens.count {
                    if tokens[j].text == "(" { depth += 1 } else if tokens[j].text == ")" { depth -= 1; if depth == 0 { break } }
                    if depth == 1, tokens[j].text == "destination", tok(j + 1) == ":" { what = "Link(…, destination:)"; break }
                    j += 1
                }
            }
            if let what, !justified(t.line) { found.append(Hit(file: file, line: t.line, what: what)) }
        }
        return found
    }

    @Test func theReaderFindsWhatItShouldAndNothingElse() {
        let sample = """
        Text(x).foregroundStyle(.blue)
        Circle().fill(Color.blue)
        let a = NSColor.controlAccentColor
        .background(AnyShapeStyle(.tint.opacity(0.1)))
        Button(t) {}.buttonStyle(.link)
        Link(title, destination: url)
        button.contentTintColor = .linkColor
        // .blue and controlAccentColor in a comment
        let s = "Color.blue .buttonStyle(.link)"
        let v = SRGBColor(red: 0, green: 0, blue: rgb.blue)
        let n = GraphLayout.Link(source: a, target: b)
        let p = Link(nodeId: id, file: f)
        Toggle(t, isOn: $on).tint(Color.sparkOrange)
        case 1: .blue // accent:ok category: the act's colour
        SparkLink(t, destination: u)
        """
        let found = Self.hits(in: sample, file: "Sample.swift")
        #expect(found.map(\.line) == [1, 2, 3, 4, 5, 6, 7], "\(found)")
    }

    @Test func noSystemBlueAndNoSystemAccentInTheCode() throws {
        var found: [Hit] = []
        for file in SourceCorpus.files(under: "App/Sources") + SourceCorpus.files(under: "Packages/SparkKit/Sources")
        where !Self.ownFiles.contains(file) {
            found += Self.hits(in: try SourceCorpus.text(file), file: file)
        }
        #expect(found.isEmpty, "Ask for Flimmer's orange by name (SparkTheme: sparkOrange, sparkAccent, sparkAccentFill, SparkLink, sparkLinkButton); a blue that is a category says so with accent:ok and the reason: \(found)")
    }
}
