import Foundation

/// What a press on a shot does, the same in every shot view: the strip over the
/// canvas, the storyboard, the shot list and the status board. A click marks the shot (⌘ adds or
/// removes, ⇧ marks a range, as in Finder and the list), a double-click or Return opens it, and an
/// open detail follows the click when exactly one shot is marked. Before, the storyboard and the
/// board opened on one click, the strip on two, and only the list could mark.
///
/// The rules of a selection are `RowSelection`'s own: this type only decides what opens, so a
/// rule added there (⇧ with the arrows) reaches every shot view through it.
public enum ShotPress {
    public struct Outcome: Equatable, Sendable {
        /// The shots marked after the press.
        public var selection: RowSelection
        /// The shot whose detail to show now; nil: the side panel stays as it is.
        public var open: String?

        public init(selection: RowSelection, open: String?) {
            self.selection = selection
            self.open = open
        }
    }

    /// A press on a shot in any shot view. count 1: marks it (⌘ toggles, ⇧ a range, as in Finder and the
    /// list), and an open detail follows when exactly one shot is marked; count 2: marks it alone and opens it.
    public static func click(_ id: String, count: Int, command: Bool, shift: Bool, order: [String],
                             selection: RowSelection, detail: String?) -> Outcome {
        if count >= 2 {
            return Outcome(selection: RowSelection(selected: [id], anchor: id), open: id)
        }
        var next = selection
        next.click(id, order: order, command: command, shift: shift)
        return Outcome(selection: next, open: following(next, detail: detail))
    }

    /// Return: the marked shot, or the last clicked of several (the anchor); nil when none.
    public static func returnKey(_ selection: RowSelection) -> String? {
        if selection.selected.count == 1 { return selection.selected.first }
        if let anchor = selection.anchor, selection.selected.contains(anchor) { return anchor }
        return nil
    }

    /// The shot an open detail moves to after a change of selection: the one marked shot, when a
    /// detail is open and shows another; nil otherwise (nothing open, or several marked).
    public static func following(_ selection: RowSelection, detail: String?) -> String? {
        guard detail != nil, selection.selected.count == 1, let only = selection.selected.first, only != detail else { return nil }
        return only
    }
}

/// Where the arrow keys go among the shots of a view laid out in two directions: the storyboard
/// (scenes in order, each a grid of cards) and the status board (one column per status).
public struct ShotGrid: Sendable, Equatable {
    public enum Direction: Sendable { case up, down, left, right }

    /// The lines the shots lie in: the storyboard's rows, or the board's columns.
    private let lines: [[String]]
    /// The storyboard: lines are rows, read left to right and on to the next row. The board:
    /// lines are columns, and the arrows stay in a column until its end.
    private let rows: Bool

    private init(lines: [[String]], rows: Bool) {
        self.lines = lines.filter { !$0.isEmpty }
        self.rows = rows
    }

    /// The storyboard: scenes in order, each a grid of `columns`.
    public init(groups: [[String]], columns: Int) {
        let width = max(1, columns)
        let rows = groups.flatMap { group in
            stride(from: 0, to: group.count, by: width).map { Array(group[$0..<min($0 + width, group.count)]) }
        }
        self.init(lines: rows, rows: true)
    }

    /// The status board: one column per status, top to bottom.
    public static func columns(_ columns: [[String]]) -> ShotGrid {
        ShotGrid(lines: columns, rows: false)
    }

    /// The shot the arrow goes to from `id`; nil at the edge, or when `id` is not here.
    public func move(from id: String, _ direction: Direction) -> String? {
        guard let line = lines.firstIndex(where: { $0.contains(id) }),
              let place = lines[line].firstIndex(of: id) else { return nil }
        let across: Int?, along: Int?
        switch direction {
        case .up: (across, along) = rows ? (-1, nil) : (nil, -1)
        case .down: (across, along) = rows ? (1, nil) : (nil, 1)
        case .left: (across, along) = rows ? (nil, -1) : (-1, nil)
        case .right: (across, along) = rows ? (nil, 1) : (1, nil)
        }
        if let across {
            // To the next line, the place kept as far as it goes (a shorter row, a shorter column).
            let next = line + across
            guard lines.indices.contains(next) else { return nil }
            return lines[next][min(place, lines[next].count - 1)]
        }
        guard let along else { return nil }
        if rows {
            // The storyboard reads on: past a row's end to the next row, past a scene to the next scene.
            let all = lines.flatMap { $0 }
            guard let index = all.firstIndex(of: id), all.indices.contains(index + along) else { return nil }
            return all[index + along]
        }
        let next = place + along
        return lines[line].indices.contains(next) ? lines[line][next] : nil
    }
}
