import AppKit
import SwiftUI
import Testing
@testable import SparkKit

/// The shot list's rows exist only near the visible part, so that the accessibility tree is
/// read in the same time for 41 shots and for 2 000 (see `LazySectionRows`).
///
/// Laid out off-screen (the window is never shown). What this cannot say is how long VoiceOver
/// or a tool outside the app takes on screen, where every question is a message between two
/// programs; it says that the number of rows built, and of elements to ask about, does not
/// grow with the list.
@Suite @MainActor struct LazySectionRowsTests {
    struct Part: Identifiable { let id: Int; let rows: [Line] }
    struct Line: Identifiable { let id: String; let number: Int }
    final class Counter { var built = Set<String>() }

    static func parts(_ count: Int) -> [Part] {
        stride(from: 0, to: count, by: 5).map { start in
            Part(id: start, rows: (start..<min(start + 5, count)).map { Line(id: "row-\($0)", number: $0) })
        }
    }

    /// The list in a window of the shot list's size; returns the hosting view after layout.
    /// The 0.3 s for the list to settle is an await on the main actor, not a nested
    /// `RunLoop.main.run(until:)`: a run loop spun inside a main-actor job holds the main queue
    /// for its whole length, and every other @MainActor test in the suite waits behind it (the
    /// main watchdog, 2026-11-26: 600 ms of a 3.8 s block). Awaiting, the main run loop turns
    /// as usual and the others go on.
    static func host(rows: Int, counter: Counter) async -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let view = LazySectionRows(parts(rows), rows: \.rows) { part in
            Text("Scen \(part.id)").frame(height: 28)
        } row: { line in
            let _ = counter.built.insert(line.id)
            HStack {
                Text("\(line.number)")
                TextField("Namn", text: .constant("Shot \(line.number)"))
                Picker("Status", selection: .constant(0)) { ForEach(0..<6, id: \.self) { Text("Status \($0)").tag($0) } }
            }
            .frame(height: ShotListColumns.rowHeight)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotList.row.\(line.id)")
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 811), styleMask: [.titled], backing: .buffered, defer: true)
        let hosting = NSHostingView(rootView: view)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        hosting.layoutSubtreeIfNeeded()
        return (window, hosting)
    }

    /// Every element under `root`, asked the way a client outside the app asks: one question,
    /// then a turn of the run loop (that is what made a table build its hidden rows again).
    static func walk(_ root: NSObject) -> Int {
        var count = 0
        func visit(_ element: Any, depth: Int) {
            guard depth < 45, let object = element as? NSObject else { return }
            count += 1
            for attribute: NSAccessibility.Attribute in [.role, .title, .description, .value, .position, .size, .identifier] {
                _ = object.accessibilityAttributeValue(attribute)
                RunLoop.main.run(mode: .default, before: Date())
            }
            let children = (object.accessibilityAttributeValue(.children) as? [Any]) ?? []
            for child in children { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return count
    }

    @Test func twoThousandShotsBuildNoMoreRowsThanFortyOne() async {
        let small = Counter(), large = Counter()
        let (smallWindow, smallHost) = await Self.host(rows: 41, counter: small)
        let (largeWindow, largeHost) = await Self.host(rows: 2000, counter: large)
        // A window 811 pt high shows about eighteen rows of 44 pt; a lazy stack builds those and
        // a few more, never the whole list.
        #expect(!large.built.isEmpty)
        #expect(large.built.count < 60, "built \(large.built.count) rows of 2000")
        #expect(large.built.count <= small.built.count + 5, "2000 rows built \(large.built.count), 41 rows built \(small.built.count)")
        #expect(!large.built.contains("row-1999"))

        // Reading the whole tree does not build the rest, and has no more to read for 2 000.
        let smallElements = Self.walk(smallHost)
        let largeElements = Self.walk(largeHost)
        #expect(large.built.count < 60, "the reading built rows: \(large.built.count)")
        #expect(largeElements <= smallElements + 40, "elements read: \(largeElements) for 2000 rows, \(smallElements) for 41")
        _ = (smallWindow, largeWindow)
    }

    // MARK: Selection

    let order = ["a", "b", "c", "d", "e"]

    @Test func aClickSelectsOneAndCommandAddsOrRemoves() {
        var selection = RowSelection()
        selection.click("b", order: order)
        #expect(selection.selected == ["b"] && selection.anchor == "b")
        selection.click("d", order: order, command: true)
        #expect(selection.selected == ["b", "d"])
        selection.click("b", order: order, command: true)
        #expect(selection.selected == ["d"])
        selection.click("a", order: order)
        #expect(selection.selected == ["a"])
    }

    @Test func shiftSelectsTheRangeFromTheLastPlainClick() {
        var selection = RowSelection()
        selection.click("d", order: order)
        selection.click("b", order: order, shift: true)
        #expect(selection.selected == ["b", "c", "d"] && selection.anchor == "d")
        selection.click("e", order: order, shift: true)
        #expect(selection.selected == ["d", "e"])
        // Without an anchor a ⇧-click is a plain click.
        var empty = RowSelection()
        empty.click("c", order: order, shift: true)
        #expect(empty.selected == ["c"])
    }

    @Test func theArrowKeysMoveOneRowAndStopAtTheEnds() {
        var selection = RowSelection()
        #expect(selection.move(1, order: order) == "a")
        #expect(selection.move(1, order: order) == "b")
        #expect(selection.move(-1, order: order) == "a")
        #expect(selection.move(-1, order: order) == nil && selection.selected == ["a"])
        var last = RowSelection()
        #expect(last.move(-1, order: order) == "e")
        #expect(last.move(1, order: order) == nil)
        var none = RowSelection()
        #expect(none.move(1, order: []) == nil)
    }

    @Test func rowsThatAreGoneLeaveTheSelection() {
        var selection = RowSelection(selected: ["b", "x"], anchor: "x")
        selection.keep(only: order)
        #expect(selection.selected == ["b"] && selection.anchor == nil)
    }

    // MARK: Columns

    @Test func theTextColumnsShareWhatIsLeftAndNeverGoUnderTheirMinimum() {
        let wide = ShotListColumns.widths(available: 1600)
        #expect(wide.total == 1600 && wide.name == 200)
        #expect(wide.description >= 140 && wide.dialogue >= 140)
        #expect(abs(ShotListColumns.fixed + wide.name + wide.description + wide.dialogue - 1600) < 0.5)
        // Narrower than the minimum: the list keeps its minimum width (and scrolls sideways).
        let narrow = ShotListColumns.widths(available: 600)
        #expect(narrow.total == ShotListColumns.minimumWidth)
        #expect(narrow.name == 90 && narrow.description >= 70 && narrow.dialogue >= 70, "the smallest widths: \(narrow)")
        // From the comfortable width the texts have their full minimum again.
        let comfortable = ShotListColumns.widths(available: ShotListColumns.comfortableWidth)
        #expect(comfortable.name == 120 && comfortable.description >= 140 && comfortable.dialogue >= 140)
    }

    /// The app has no unit-test target, so this reads its source: the shot list must stay on
    /// the lazy container and not go back to a table or a list.
    @Test @concurrent nonisolated func theShotListIsNotATable() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/Sources/Shots/ShotViews.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "struct ShotListView: View"))
        let end = try #require(source.range(of: "struct EditableText: View"))
        let list = String(source[start.lowerBound..<end.lowerBound])
        #expect(list.contains("LazySectionRows("))
        #expect(!list.contains("Table(") && !list.contains("List("))
        #expect(list.contains(".accessibilityIdentifier(\"shotList.row.\\(row.id)\")"))
    }
}
