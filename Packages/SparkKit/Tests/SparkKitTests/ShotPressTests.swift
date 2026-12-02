import Foundation
import Testing
@testable import SparkKit

/// A press on a shot does the same in every shot view. A click marks it (⌘ and
/// ⇧ as in Finder), a double-click or Return opens it, an open detail follows a single selection,
/// and the arrows move in the storyboard's and the board's grid.
@Suite struct ShotPressTests {
    static let order = ["a", "b", "c", "d"]

    // 1
    @Test func aClickSelectsAndOpensNothing() {
        let out = ShotPress.click("b", count: 1, command: false, shift: false, order: Self.order, selection: RowSelection(), detail: nil)
        #expect(out.selection.selected == ["b"] && out.selection.anchor == "b")
        #expect(out.open == nil, "a click marks the shot; the side panel stays as it was")
    }

    // 2
    @Test func aDoubleClickOpensTheShot() {
        let first = ShotPress.click("c", count: 1, command: false, shift: false, order: Self.order,
                                    selection: RowSelection(selected: ["a", "b"], anchor: "a"), detail: nil)
        let second = ShotPress.click("c", count: 2, command: false, shift: false, order: Self.order, selection: first.selection, detail: nil)
        #expect(second.selection.selected == ["c"] && second.open == "c")
    }

    // 3
    @Test func anOpenDetailFollowsASingleSelection() {
        let move = ShotPress.click("c", count: 1, command: false, shift: false, order: Self.order,
                                   selection: RowSelection(selected: ["a"], anchor: "a"), detail: "a")
        #expect(move.open == "c", "with the detail open, it follows the click")
        let add = ShotPress.click("d", count: 1, command: true, shift: false, order: Self.order, selection: move.selection, detail: "c")
        #expect(add.selection.selected == ["c", "d"] && add.open == nil, "two marked: the detail stays where it was")
        let other = ShotPress.click("d", count: 1, command: true, shift: false, order: Self.order,
                                    selection: RowSelection(selected: ["b"], anchor: "b"), detail: "a")
        #expect(other.open == nil, "two marked, neither of them shown: the detail still stays where it was")
        let range = ShotPress.click("a", count: 1, command: false, shift: true, order: Self.order,
                                    selection: RowSelection(selected: ["c"], anchor: "c"), detail: nil)
        #expect(range.selection.selected == ["a", "b", "c"] && range.open == nil, "⇧ marks a range, as the list does")
    }

    // 4
    @Test func returnOpensAndTheArrowsMoveInTheGrid() {
        #expect(ShotPress.returnKey(RowSelection(selected: ["b"], anchor: "b")) == "b")
        #expect(ShotPress.returnKey(RowSelection(selected: ["b", "c"], anchor: "c")) == "c", "several: the last clicked")
        #expect(ShotPress.returnKey(RowSelection()) == nil)
        let board = ShotGrid(groups: [["a", "b", "c", "d"], ["e", "f"]], columns: 3)   // the storyboard: two scenes, three columns
        #expect(board.move(from: "a", .right) == "b" && board.move(from: "c", .right) == "d", "→ in reading order")
        #expect(board.move(from: "a", .down) == "d")
        #expect(board.move(from: "d", .down) == "e", "below a scene's last row: the next scene's first row")
        #expect(board.move(from: "f", .right) == nil && board.move(from: "a", .up) == nil)
        let status = ShotGrid.columns([["a", "b"], [], ["c"]])                        // the board: one column per status
        #expect(status.move(from: "b", .up) == "a")
        #expect(status.move(from: "b", .right) == "c", "an empty column is passed over, the place kept as far as it goes")
    }
}
