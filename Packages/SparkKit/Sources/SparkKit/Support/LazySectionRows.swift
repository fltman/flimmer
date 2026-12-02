import SwiftUI

// A LONG LIST OF ROWS WITH CONTROLS IS A LAZY STACK, NOT A TABLE.
//
// The shot list was a SwiftUI `Table` (an NSOutlineView with one hosting view per CELL). AppKit
// builds the rows that are outside the visible part only when accessibility asks for them, and
// throws them away again when the run loop turns. A client outside the app (VoiceOver's item
// chooser, Voice Control's numbers, a test tool) asks one question per turn, so every question
// about a row below the fold built that row's nine hosting views anew: a reading of a 41-shot
// project took 50 to 94 seconds on screen, and the time grew with the number of rows.
// Measured without a screen (a table shaped like the shot list, walked with one run-loop turn
// per question): 15 rows, all visible, 0.01 s; 41 rows 2.6 s; 200 rows 49 s. A `List` has the
// same fault at a sixth of the price. A lazy stack costs the same for 41 rows and for 2 000,
// because a row that is not near the visible part does not exist: not as a view and not in the
// accessibility tree. VoiceOver reaches the later rows as the list scrolls.
//
// This is the container, here so that it has a test (`LazySectionRowsTests` counts the rows
// built for 2 000 and walks the tree off-screen). The caller draws the rows and the headers.
public struct LazySectionRows<SectionValue: Identifiable, Row: Identifiable, Header: View, RowContent: View>: View {
    let sections: [SectionValue]
    let rows: (SectionValue) -> [Row]
    let header: (SectionValue) -> Header
    let row: (Row) -> RowContent

    public init(_ sections: [SectionValue], rows: @escaping (SectionValue) -> [Row],
                @ViewBuilder header: @escaping (SectionValue) -> Header,
                @ViewBuilder row: @escaping (Row) -> RowContent) {
        self.sections = sections
        self.rows = rows
        self.header = header
        self.row = row
    }

    public var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(sections) { section in
                    Section {
                        ForEach(rows(section)) { value in row(value) }
                    } header: {
                        header(section)
                    }
                }
            }
        }
    }
}

// MARK: - Selection in such a list

/// What a click or an arrow key does to the selected rows of a list (the rules of a table:
/// a click selects one, ⌘ adds or removes, ⇧ selects the range from the last plain click).
public struct RowSelection: Equatable, Sendable {
    public var selected: Set<String>
    /// Where a ⇧-click's range starts and where the arrow keys go from.
    public var anchor: String?

    public init(selected: Set<String> = [], anchor: String? = nil) {
        self.selected = selected
        self.anchor = anchor
    }

    public mutating func click(_ id: String, order: [String], command: Bool = false, shift: Bool = false) {
        if shift, let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) {
            selected = Set(order[min(from, to)...max(from, to)])
        } else if command {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            anchor = id
        } else {
            selected = [id]
            anchor = id
        }
    }

    /// One row up (−1) or down (+1) from the anchor; the first or last row when nothing is
    /// selected. Returns the row to scroll to, nil when there is nowhere to go.
    @discardableResult
    public mutating func move(_ step: Int, order: [String]) -> String? {
        guard !order.isEmpty else { return nil }
        let current = anchor.flatMap { order.firstIndex(of: $0) } ?? order.firstIndex { selected.contains($0) }
        let next: Int
        if let current { next = current + step } else { next = step > 0 ? 0 : order.count - 1 }
        guard order.indices.contains(next) else { return nil }
        selected = [order[next]]
        anchor = order[next]
        return order[next]
    }

    /// Rows that no longer exist are dropped.
    public mutating func keep(only order: [String]) {
        let known = Set(order)
        selected.formIntersection(known)
        if let anchor, !known.contains(anchor) { self.anchor = nil }
    }
}

/// The shot list's columns.
///
/// With room (`comfortableWidth` and wider) the short columns have their full widths and the
/// name and the two texts share what is left. In a NARROWER list (a 1000 pt window beside the
/// sidebar is about 760 pt) every column gives way together, down to its own smallest width,
/// so that the list still fits: Beskrivning and Dialog used to lie outside the window's edge,
/// behind a sideways scroll nobody found. Only below `minimumWidth`, where nothing could be
/// read any more, does the list keep that width and scroll sideways.
public enum ShotListColumns {
    public static let number: CGFloat = 32
    public static let picture: CGFloat = 72
    public static let type: CGFloat = 124
    public static let status: CGFloat = 124
    public static let length: CGFloat = 60
    public static let deadline: CGFloat = 110
    public static let spacing: CGFloat = 12
    public static let edge: CGFloat = 16
    public static let rowHeight: CGFloat = 44
    static let nameRange: ClosedRange<CGFloat> = 120...200
    static let textMinimum: CGFloat = 140

    /// The smallest each column gets (the picture keeps its width: the thumbnail is 64 pt).
    enum Compact {
        static let number: CGFloat = 28
        static let picture: CGFloat = 72
        static let type: CGFloat = 96
        static let status: CGFloat = 96
        static let length: CGFloat = 48
        static let deadline: CGFloat = 84
        static let spacing: CGFloat = 8
        static let edge: CGFloat = 12
        static let name: CGFloat = 90
        static let text: CGFloat = 70
        static var fixed: CGFloat { number + picture + type + status + length + deadline + 8 * spacing + 2 * edge }
    }

    public struct Widths: Equatable, Sendable {
        public var name: CGFloat
        public var description: CGFloat
        public var dialogue: CGFloat
        public var total: CGFloat
    }

    /// Every measure of a row `available` wide: each column's width, the space between two
    /// columns and the space at the row's two edges.
    public struct Metrics: Equatable, Sendable {
        public var number: CGFloat
        public var picture: CGFloat
        public var type: CGFloat
        public var status: CGFloat
        public var length: CGFloat
        public var deadline: CGFloat
        public var name: CGFloat
        public var description: CGFloat
        public var dialogue: CGFloat
        public var spacing: CGFloat
        public var edge: CGFloat
        /// The row's whole width: `available`, or `minimumWidth` when less is offered.
        public var total: CGFloat

        public func width(of column: ShotListColumn) -> CGFloat {
            switch column {
            case .number: number
            case .picture: picture
            case .name: name
            case .type: type
            case .status: status
            case .length: length
            case .deadline: deadline
            case .description: description
            case .dialogue: dialogue
            }
        }
    }

    static var fixed: CGFloat { number + picture + type + status + length + deadline + 8 * spacing + 2 * edge }
    /// From this width the short columns have their full widths.
    public static var comfortableWidth: CGFloat { fixed + nameRange.lowerBound + 2 * textMinimum }
    /// The narrowest the list gets; offered less, it keeps this width and scrolls sideways.
    public static var minimumWidth: CGFloat { Compact.fixed + Compact.name + 2 * Compact.text }

    public static func metrics(available: CGFloat) -> Metrics {
        let total = max(available.isFinite ? available : minimumWidth, minimumWidth)
        if total >= comfortableWidth {
            let rest = total - fixed
            let name = min(nameRange.upperBound, max(nameRange.lowerBound, rest - 2 * textMinimum))
            let texts = rest - name
            let description = min(max(textMinimum, (texts * 0.53).rounded(.down)), texts - textMinimum)
            return Metrics(number: number, picture: picture, type: type, status: status, length: length, deadline: deadline,
                           name: name, description: description, dialogue: texts - description, spacing: spacing, edge: edge, total: total)
        }
        // Narrower than comfortable: every measure goes the same share of the way from its
        // smallest to its full value, so the columns give way together and nothing jumps.
        let t = (total - minimumWidth) / (comfortableWidth - minimumWidth)
        func mix(_ small: CGFloat, _ full: CGFloat) -> CGFloat { (small + (full - small) * t).rounded(.down) }
        var m = Metrics(number: mix(Compact.number, number), picture: picture, type: mix(Compact.type, type), status: mix(Compact.status, status),
                        length: mix(Compact.length, length), deadline: mix(Compact.deadline, deadline),
                        name: mix(Compact.name, nameRange.lowerBound), description: mix(Compact.text, textMinimum), dialogue: 0,
                        spacing: mix(Compact.spacing, spacing), edge: mix(Compact.edge, edge), total: total)
        // The last column takes exactly what is left, so the row ends at its trailing edge.
        m.dialogue = total - 2 * m.edge - 8 * m.spacing - m.number - m.picture - m.type - m.status - m.length - m.deadline - m.name - m.description
        return m
    }

    public static func widths(available: CGFloat) -> Widths {
        let m = metrics(available: available)
        return Widths(name: m.name, description: m.description, dialogue: m.dialogue, total: m.total)
    }
}
