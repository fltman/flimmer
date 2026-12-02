import AppKit
import Foundation
import Testing
@testable import SparkKit

/// Flimmer is always dark: every window, sheet, popover, menu, alert, panel and the Settings
/// window (the owner's decision of 2026-12-02 for the four apps of the series, the way Jämmer
/// is; block dark). The app sets the dark appearance for itself before the first window is
/// drawn (`SparkAppDelegate`), every window root says `.preferredColorScheme(.dark)`
/// (`sparkWindowStyle`), and nothing opts out: no light appearance is asked for anywhere, and
/// there is no appearance setting or launch argument any more.
@Suite struct DarkAppearanceTests {
    /// The one line that makes the app dark, as Jämmer has it, first in
    /// `applicationWillFinishLaunching` (before any window exists).
    static let darkLine = "NSApp.appearance = NSAppearance(named: .darkAqua)"

    @Test func theAppIsDarkFromLaunch() throws {
        let app = try SourceCorpus.text("App/Sources/SparkApp.swift")
        let delegate = try #require(AppSource.body(of: "final class SparkAppDelegate", in: app))
        let launch = try #require(AppSource.body(of: "func applicationWillFinishLaunching(_ notification: Notification)", in: delegate))
        let firstStatement = launch.components(separatedBy: "\n").dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("//") }
        #expect(firstStatement == Self.darkLine, "the first thing at launch: \(firstStatement ?? "nothing")")
        let style = try #require(AppSource.body(of: "private struct SparkWindowStyle", in: app))
        #expect(style.contains(".preferredColorScheme(.dark)"))
    }

    struct Hit: CustomStringConvertible, Equatable {
        let file: String, line: Int, what: String
        var description: String { "\(file):\(line): \(what)" }
    }

    /// The places in `text` where code asks for anything but dark: a named appearance other than
    /// darkAqua, an `.appearance =` that is not the dark one, a `preferredColorScheme` that is not
    /// `.dark`, a colour scheme set to `.light`, and the old setting (`AppAppearance`, the
    /// `"appearance"` default that `-appearance` on the command line wrote). Reading an
    /// appearance (`bestMatch(from: [.darkAqua, .aqua])`) is not asking for one.
    static func hits(in text: String, file: String) -> [Hit] {
        let tokens = SwiftSource(text).tokens.filter(\.isCode)
        let lines = text.components(separatedBy: "\n")
        func line(_ n: Int) -> String { n >= 1 && n <= lines.count ? lines[n - 1] : "" }
        func tok(_ k: Int) -> String { k >= 0 && k < tokens.count ? tokens[k].text : "" }
        /// The tokens of the argument list that opens at `open` (a `(`), without the parentheses.
        func arguments(_ open: Int) -> [String] {
            guard tok(open) == "(" else { return [] }
            var depth = 0, j = open, out: [String] = []
            while j < tokens.count {
                if tokens[j].text == "(" { depth += 1 } else if tokens[j].text == ")" { depth -= 1; if depth == 0 { break } }
                if j > open { out.append(tokens[j].text) }
                j += 1
            }
            return out
        }
        var found: [Hit] = []
        for (k, t) in tokens.enumerated() {
            var what: String?
            switch t.text {
            case "NSAppearance" where tok(k + 1) == "(":
                let args = arguments(k + 1)
                if args != ["named", ":", ".", "darkAqua"] { what = "NSAppearance(\(args.joined()))" }
            case "appearance" where tok(k - 1) == "." && tok(k + 1) == "=" && tok(k + 2) != "=":
                let rhs = tokens[(k + 2)...].prefix { $0.line == t.line }.prefix(7).map(\.text)
                // `= NSAppearance(named: …)` is the case above's to judge.
                if rhs.first != "NSAppearance", Array(rhs) != ["NSAppearance", "(", "named", ":", ".", "darkAqua", ")"] { what = ".appearance = \(rhs.joined())" }
            case "preferredColorScheme" where tok(k + 1) == "(":
                let args = arguments(k + 1)
                if args != [".", "dark"] { what = "preferredColorScheme(\(args.joined()))" }
            case "light" where tok(k - 1) == "." && line(t.line).contains("olorScheme") && tok(k - 3) != "preferredColorScheme":
                what = "a light colour scheme"
            case "AppAppearance":
                what = "the old appearance setting"
            default:
                break
            }
            if let what { found.append(Hit(file: file, line: t.line, what: what)) }
        }
        // The old setting's key, which `-appearance light` on the command line also set.
        for (n, line) in lines.enumerated()
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && line.contains("\"appearance\"") {
            found.append(Hit(file: file, line: n + 1, what: "the \"appearance\" default"))
        }
        return found
    }

    @Test func theReaderFindsWhatItShouldAndNothingElse() {
        let sample = """
        window.appearance = NSAppearance(named: .aqua)
        NSApp.appearance = nil
        view.preferredColorScheme(.light)
        Text(t).environment(\\.colorScheme, .light)
        @AppStorage("appearance") private var appearance = AppAppearance.fallback
        let p = NSAppearance(named: .vibrantLight)
        Text(t).preferredColorScheme(nil)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        w.appearance = NSAppearance(named: .darkAqua)
        content.preferredColorScheme(.dark)
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // NSApp.appearance = NSAppearance(named: .aqua) in a comment
        let s = "preferredColorScheme(.light)"
        if a == b { }
        .environment(\\.colorScheme, onImage ? .dark : scheme)
        """
        let found = Self.hits(in: sample, file: "Sample.swift")
        // Line 5 twice: the key and the old type.
        #expect(found.map(\.line) == [1, 2, 3, 4, 5, 6, 7, 5], "\(found)")
    }

    /// No window, sheet or scene opts out of the dark appearance, in the app or in SparkKit.
    @Test func nothingAsksForALightAppearance() throws {
        var found: [Hit] = []
        for file in SourceCorpus.files(under: "App/Sources") + SourceCorpus.files(under: "Packages/SparkKit/Sources") {
            found += Self.hits(in: try SourceCorpus.text(file), file: file)
        }
        #expect(found.isEmpty, "Flimmer is always dark: \(found)")
    }

    /// The appearance choice in Settings is gone with its texts, in both catalogues.
    @Test func thereIsNoAppearanceSetting() throws {
        for catalog in ["App/Resources/Localizable.xcstrings", "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings"] {
            let strings = try #require(try JSONSerialization.jsonObject(with: Data(SourceCorpus.text(catalog).utf8)) as? [String: Any])["strings"] as? [String: Any]
            let keys = try #require(strings).keys
            let left = keys.filter { $0 == "settings.appearance" || $0.hasPrefix("settings.appearance.") || $0.hasPrefix("appearance.") }
            #expect(left.isEmpty, "\(catalog): \(left.sorted())")
        }
        let settings = try SourceCorpus.text("App/Sources/Settings/AppSettingsView.swift")
        #expect(!settings.contains("settings.appearance"))
    }

    /// What the line at launch does: an app whose appearance is dark gives it to every AppKit
    /// window it makes, whatever the Mac's own appearance is: a window, a panel, an alert's
    /// window and a view in it all resolve the dark appearance and the system's dark window grey.
    @MainActor @Test func everyWindowOfADarkAppComesUpDark() throws {
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        // The control: the app's own appearance decides, whatever the Mac has. Set light, a new
        // window comes up light; so the dark one below is the line's doing, not the Mac's.
        app.appearance = NSAppearance(named: .aqua)
        let control = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        #expect(control.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        app.appearance = NSAppearance(named: .darkAqua)   // = darkLine, as SparkAppDelegate runs it
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .utilityWindow], backing: .buffered, defer: true)
        let alert = NSAlert()
        alert.messageText = "Delete?"
        alert.layout()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(view)
        let things: [(String, NSAppearance)] = [("window", window.effectiveAppearance), ("panel", panel.effectiveAppearance),
                                                ("alert", alert.window.effectiveAppearance), ("view", view.effectiveAppearance)]
        for (name, appearance) in things {
            #expect(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "\(name): \(appearance.name.rawValue)")
            // The window's background in that appearance: the system's dark grey, not white.
            var luminance = 1.0
            appearance.performAsCurrentDrawingAppearance {
                if let c = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) {
                    luminance = SRGBColor(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent)).relativeLuminance
                }
            }
            #expect(luminance < 0.05, "\(name)'s window background is not dark: \(luminance)")
        }
    }
}
