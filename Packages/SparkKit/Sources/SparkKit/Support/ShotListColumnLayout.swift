import SwiftUI

/// THE SHOT LIST'S COLUMNS, ONCE. The header row and every shot's row iterate THIS list
/// (`ShotListCells`), so a header and its cells cannot drift apart: there is no second list of
/// cells whose order or count could differ. (They did: the row was nine views in a row placed
/// by INDEX, and the deadline's label is no view at all for a shot without a deadline, so the
/// description was placed in the deadline's column and the dialogue in the description's.)
public enum ShotListColumn: Int, CaseIterable, Sendable, Hashable {
    case number, picture, name, type, status, length, deadline, description, dialogue

    /// The column's width in a row `available` wide (`ShotListColumns.metrics`).
    public func width(available: CGFloat) -> CGFloat { ShotListColumns.metrics(available: available).width(of: self) }
}

private struct ShotListColumnKey: LayoutValueKey {
    static let defaultValue: ShotListColumn? = nil
}

/// THE SHOT LIST'S COLUMNS AS A LAYOUT: places each cell in ITS column (the cell says which,
/// `ShotListCells` sets it) for the width the row REALLY has. The fixed columns keep their
/// widths and the name and the two texts take the rest, so a row always fills the room it is
/// given; in a narrow row every column gives way together (`ShotListColumns.metrics`). No
/// width is measured somewhere else and handed down. A subview that does not say
/// its column is placed by its index (only this file's tests do that).
public struct ShotListColumnLayout: Layout {
    public var height: CGFloat

    public init(height: CGFloat = ShotListColumns.rowHeight) { self.height = height }

    /// The x position and the width of each column, in `ShotListColumn.allCases` order, in a row `available` wide.
    public static func columns(available: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        let metrics = ShotListColumns.metrics(available: available)
        var x = metrics.edge
        return ShotListColumn.allCases.map { column in
            let width = metrics.width(of: column)
            defer { x += width + metrics.spacing }
            return (x, width)
        }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // As wide as it is offered, never narrower than the columns need; asked what it would
        // like (no offer), the narrowest it can be.
        let offered = proposal.width.map { $0.isFinite ? $0 : ShotListColumns.minimumWidth } ?? ShotListColumns.minimumWidth
        return CGSize(width: max(offered, ShotListColumns.minimumWidth), height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.columns(available: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let slot = subview[ShotListColumnKey.self]?.rawValue ?? index
            guard slot < columns.count else { continue }
            let column = columns[slot]
            // Each cell gets its column's width and sits at its leading edge, centred in the row's height.
            subview.place(at: CGPoint(x: bounds.minX + column.x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: column.width, height: bounds.height))
        }
    }
}

/// One row of the shot list's columns: the header row and every shot's row are THIS view with
/// a different `cell`. It iterates `ShotListColumn.allCases` and gives every column a slot of
/// its own that is always there, also when `cell` makes no view for it (a shot without a
/// deadline), and the slot carries its column to the layout. What `cell` makes sits at the
/// slot's leading edge; whatever the slot has left over belongs to the row (a click there is a
/// click on the row).
public struct ShotListCells<Cell: View>: View {
    private let height: CGFloat
    private let cell: (ShotListColumn) -> Cell

    public init(height: CGFloat = ShotListColumns.rowHeight, @ViewBuilder cell: @escaping (ShotListColumn) -> Cell) {
        self.height = height
        self.cell = cell
    }

    public var body: some View {
        ShotListColumnLayout(height: height) {
            ForEach(ShotListColumn.allCases, id: \.self) { column in
                HStack(spacing: 0) {
                    cell(column)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutValue(key: ShotListColumnKey.self, value: column)
            }
        }
    }
}

/// A text field that is as wide as its text, never wider than its place and never narrower
/// than `minimum` (so an empty field is still something to click). In the shot list this is
/// what leaves an EMPTY PART of a row: a double click in the field marks a word, as in any
/// field, and a double click beside it reaches the row and opens the shot's detail.
public struct HugsItsText: Layout {
    public var minimum: CGFloat

    public init(minimum: CGFloat = 72) { self.minimum = minimum }

    /// The width for content whose own width is `ideal`, offered `offered` (nil: no offer).
    public static func width(ideal: CGFloat, minimum: CGFloat, offered: CGFloat?) -> CGFloat {
        let wanted = max(minimum, ideal.isFinite ? ideal.rounded(.up) : minimum)
        guard let offered, offered.isFinite else { return wanted }
        return max(0, min(wanted, offered))
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let field = subviews.first else { return .zero }
        let ideal = field.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        // A few points more than the text: the field's own insets, and room for the caret.
        let width = Self.width(ideal: ideal.width + 6, minimum: minimum, offered: proposal.width)
        return CGSize(width: width, height: field.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// A name to suggest for a new thing among existing ones: "Story 2", "Scen 5".
public enum SuggestedName {
    /// `prefix` and the number after the highest one in use among names of that form, never
    /// lower than one more than how many there are ("Story 1", "Intro" → "Story 3").
    /// Case and surrounding spaces do not matter when looking at what is in use.
    public static func next(_ prefix: String, among existing: [String]) -> String {
        let lead = prefix.lowercased() + " "
        let numbers = existing.compactMap { name -> Int? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard trimmed.hasPrefix(lead) else { return nil }
            return Int(trimmed.dropFirst(lead.count).trimmingCharacters(in: .whitespaces))
        }
        return "\(prefix) \(max(existing.count, numbers.max() ?? 0) + 1)"
    }
}
