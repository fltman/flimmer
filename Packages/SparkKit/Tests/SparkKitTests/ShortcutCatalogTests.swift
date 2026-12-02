import Foundation
import Testing
@testable import SparkKit

/// The Kortkommandon window lists what the handlers do: every timeline and lightbox key the
/// window shows is one the timeline's key monitor or the lightbox's key handler takes (they
/// use the same `TimelineKeys` and `LightboxKeys`), every handled key is listed, and the
/// manual's chapter 20 has the same rows.
@Suite(.swedish) struct ShortcutCatalogTests {
    /// How a handled key is written in the window.
    static func display(_ code: UInt16, _ modifiers: KeyModifiers) -> String {
        let key: String = switch code {
        case TimelineKeys.Code.leftArrow: "←"
        case TimelineKeys.Code.rightArrow: "→"
        case TimelineKeys.Code.home: "Home"
        case TimelineKeys.Code.end: "End"
        case TimelineKeys.Code.delete: "⌫"
        case TimelineKeys.Code.forwardDelete: "⌦"
        case TimelineKeys.Code.escape: "esc"
        case TimelineKeys.Code.upArrow: "↑"
        case TimelineKeys.Code.downArrow: "↓"
        case TimelineKeys.Code.t: "T"
        default: "?\(code)"
        }
        return (modifiers.contains(.option) ? "⌥" : "") + (modifiers.contains(.shift) ? "⇧" : "") + key
    }

    /// The entry's keys split into the single shortcuts it shows ("⇧← / ⇧→" → ["⇧←", "⇧→"]).
    static func tokens(_ keys: String) -> Set<String> {
        Set(keys.replacingOccurrences(of: " eller ", with: " / ").replacingOccurrences(of: " or ", with: " / ").components(separatedBy: " / ")
            .map { $0.trimmingCharacters(in: .whitespaces) })
    }

    @Test func everyTimelineKeyIsListedWithTheKeysTheMonitorTakes() {
        let entries = ShortcutCatalog.timeline.entries
        for action in TimelineKeyAction.allCases {
            let listed = entries.filter { $0.timeline.contains(action) }
            #expect(listed.count == 1, "\(action) is listed once")
            guard let entry = listed.first else { continue }
            let keys = TimelineKeys.bindings.filter { $0.action == action }.map { Self.display($0.code, $0.modifiers) }
            #expect(!keys.isEmpty, "\(action) has a key in the monitor")
            #expect(keys.contains { Self.tokens(entry.keys).contains($0) }, "\(entry.keys) shows a key of \(action): \(keys)")
            // And the monitor really does that for the listed key.
            for b in TimelineKeys.bindings where b.action == action {
                #expect(TimelineKeys.action(code: b.code, modifiers: b.modifiers) == action)
            }
        }
        // Keys the monitor does not take are left alone (typing, the menu's own shortcuts).
        #expect(TimelineKeys.action(code: TimelineKeys.Code.leftArrow, modifiers: .command) == nil)
        #expect(TimelineKeys.action(code: 0, modifiers: []) == nil)
        // The transport's buttons.
        #expect(TimelineKeys.playPause.key == " " && TimelineKeys.playPause.modifiers.isEmpty)
        #expect(entries.contains { $0.keys == "mellanslag" && $0.title.contains("Spela upp") })
        #expect(TimelineKeys.split.key == "b" && TimelineKeys.split.modifiers == .command)
        #expect(entries.contains { $0.keys == "⌘B" && $0.title.contains("Dela") })
        // Mouse with modifiers, as the handlers read them.
        #expect(TimelineKeys.extendSelection == [.command, .shift] && entries.contains { $0.keys == "⌘-klick / ⇧-klick" })
        #expect(TimelineKeys.freeDrag == .command && entries.contains { $0.keys.hasPrefix("⌘ medan du drar") })
        #expect(entries.contains { $0.keys == "⌘Z / ⇧⌘Z" })
    }

    /// The take group keys (decision 2026-11-19, 5): ⌥↑ ⌥↓ ⌥T, only in the timeline's monitor
    /// (which leaves a text field alone), and no key of the timeline is taken twice: not by
    /// another binding, not by the transport, not by a menu command of the app.
    @Test func theTakeKeysAreTheTimelinesAndNothingCollides() throws {
        #expect(TimelineKeys.action(code: TimelineKeys.Code.upArrow, modifiers: .option) == .previousTake)
        #expect(TimelineKeys.action(code: TimelineKeys.Code.downArrow, modifiers: .option) == .nextTake)
        #expect(TimelineKeys.action(code: TimelineKeys.Code.t, modifiers: .option) == .toggleTakes)
        // Without ⌥ the arrows and T are not the timeline's (typing, the scroll view's own arrows).
        #expect(TimelineKeys.action(code: TimelineKeys.Code.upArrow, modifiers: []) == nil)
        #expect(TimelineKeys.action(code: TimelineKeys.Code.t, modifiers: []) == nil)
        #expect(TimelineKeys.action(code: TimelineKeys.Code.t, modifiers: [.option, .command]) == nil)
        // Every (key, modifiers) once.
        let keys = TimelineKeys.bindings.map { "\($0.code)/\($0.modifiers.rawValue)" }
        #expect(Set(keys).count == keys.count, "a key bound twice: \(keys)")
        // Not the transport's (Space, ⌘B), and not a menu command's: no ⌥-only arrow or T in the app's own shortcuts.
        #expect(TimelineKeys.playPause.modifiers != [.option] && TimelineKeys.split.modifiers != [.option])
        let files = SourceCorpus.urls(under: "App/Sources")
        let taken = try NSRegularExpression(pattern: #"keyboardShortcut\((\.upArrow|\.downArrow|"t"|"T"),\s*modifiers:\s*(\.option|\[\.option\])\)"#)
        for file in files {
            let text = try SourceCorpus.text(at: file)
            let hits = taken.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            #expect(hits == 0, "\(file.lastPathComponent) gives ⌥↑, ⌥↓ or ⌥T to a command of its own")
        }
        // And the window lists them.
        #expect(ShortcutCatalog.timeline.entries.contains { $0.keys == "⌥↑ / ⌥↓" && $0.timeline == [.previousTake, .nextTake] })
        #expect(ShortcutCatalog.timeline.entries.contains { $0.keys == "⌥T" && $0.timeline == [.toggleTakes] })
    }

    @Test func everyLightboxKeyIsListedWithTheKeysTheHandlerTakes() {
        let entries = ShortcutCatalog.lightbox.entries
        var keys: [LightboxKeys.Key] = [.leftArrow, .rightArrow, .escape]
        keys += LightboxKeys.characters.map { .character($0) }
        func display(_ key: LightboxKeys.Key) -> String {
            switch key {
            case .leftArrow: "←"
            case .rightArrow: "→"
            case .escape: "esc"
            case .character("-"): "−"
            case .character(let c): String(c).uppercased() == "I" ? "I" : String(c)
            }
        }
        for key in keys {
            let action = LightboxKeys.action(for: key)
            #expect(action != nil, "\(key) is handled")
            guard let action else { continue }
            let entry = entries.first { $0.lightbox.contains(action) }
            #expect(entry.map { Self.tokens($0.keys).contains(display(key)) } == true, "\(display(key)) is listed for \(action)")
        }
        for action in LightboxKeyAction.allCases {
            #expect(keys.contains { LightboxKeys.action(for: $0) == action }, "\(action) has a key")
            #expect(entries.filter { $0.lightbox.contains(action) }.count == 1, "\(action) is listed once")
        }
        #expect(LightboxKeys.action(for: .character("x")) == nil)
    }

    static let manualFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("site/manual/20-keyboard-shortcuts.md")

    /// The first cells of the table under `## heading`.
    static func manualRows(_ text: String, heading: String) -> [String] {
        guard let start = text.range(of: "\n## \(heading)\n") else { return [] }
        let rest = text[start.upperBound...]
        let section = rest.range(of: "\n## ").map { rest[..<$0.lowerBound] } ?? rest
        return section.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("| "), !line.hasPrefix("|---") else { return nil }
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
            return cells.count > 1 ? cells[1].trimmingCharacters(in: .whitespaces) : nil
        }
    }

    @Test func theManualHasTheSameTimelineAndLightboxRows() throws {
        guard let text = try? String(contentsOf: Self.manualFile, encoding: .utf8) else { return }   // no site checkout
        for section in [ShortcutCatalog.timeline, ShortcutCatalog.lightbox] {
            let heading = try #require(section.manualHeading)
            let rows = Self.manualRows(text, heading: heading)
            #expect(!rows.isEmpty, "the manual has ## \(heading)")
            for entry in section.entries {
                let manual = try #require(entry.manual, "\(entry.keys) says how the manual writes it")
                #expect(rows.contains(manual), "## \(heading) has a row for \(manual)")
            }
        }
        // The chapter says the window shows these sections too.
        #expect(text.contains("timeline") && text.contains("lightbox"))
    }

    @Test func searchFindsByTitleOrKeys() {
        let hits = ShortcutCatalog.filtered(ShortcutCatalog.sections, query: "bildruta")
        #expect(hits.map(\.title) == ["Tidslinje"] && hits[0].entries.count == 1)
        #expect(ShortcutCatalog.filtered(ShortcutCatalog.sections, query: "⌘B").first?.entries.first?.title.contains("Dela") == true)
        #expect(ShortcutCatalog.filtered(ShortcutCatalog.sections, query: " ").count == ShortcutCatalog.sections.count)
    }
}
