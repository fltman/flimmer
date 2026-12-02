import CoreGraphics

/// THE WIDTH OF THE SHOT LIST BOARD'S COLUMNS. Every column was 250 points, so the five of them
/// (No Status, In Progress, In Review, Approved, Done) needed 1 330 points with the gaps, more
/// than the board has beside the sidebar in a 1 440 point window: "Done" lay partly outside the
/// window (pass 7). Now the columns share the board's width, never narrower than
/// `minimumWidth` (below that the board scrolls sideways) and never wider than `maximumWidth`
/// (on a wide screen they keep a card's size and stand to the left).
public enum ShotBoardColumns {
    public static let minimumWidth: CGFloat = 180
    public static let maximumWidth: CGFloat = 340
    /// Between two columns.
    public static let spacing: CGFloat = 12
    /// Around the columns, on every side.
    public static let edge: CGFloat = 16

    /// One column's width on a board `available` points wide with `columns` columns.
    public static func width(available: CGFloat, columns: Int) -> CGFloat {
        guard columns > 0, available.isFinite, available > 0 else { return minimumWidth }
        let share = (available - 2 * edge - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return min(maximumWidth, max(minimumWidth, share.rounded(.down)))
    }

    /// The width the columns take, with the gaps and the edges.
    public static func contentWidth(available: CGFloat, columns: Int) -> CGFloat {
        guard columns > 0 else { return 2 * edge }
        return width(available: available, columns: columns) * CGFloat(columns) + spacing * CGFloat(columns - 1) + 2 * edge
    }

    /// Whether the board has to scroll sideways: only when every column is at its narrowest.
    public static func scrolls(available: CGFloat, columns: Int) -> Bool {
        contentWidth(available: available, columns: columns) > available
    }
}
