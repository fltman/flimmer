import SwiftUI

public extension View {
    /// AN INSPECTOR COLUMN NEVER ASKS TO BE TALLER THAN THE WINDOW.
    ///
    /// The project window's inspector (`.inspector` in ProjectScreen) is a column of the window's
    /// split view, and SwiftUI tells AppKit how small each column can be by asking its content
    /// with a proposal of 0 × 0. A view stack hands that zero width on to its texts, and a text
    /// with `.fixedSize(horizontal: false, vertical: true)` then answers with its whole height at
    /// zero width: one or two letters per line. `TextPriceLine` (in Breakdown and the writer) and
    /// Scene Overview's template line are such texts, so the inspector answered "at least 1 116
    /// points" (Breakdown), 1 058 (Scene Overview with "Save the Cat!") and 1 200 (the writer) in
    /// a window with 808 points under its toolbar. AppKit laid the split view out that tall
    /// anyway, centred on the window: the whole content, every column, slid up under the title
    /// bar and down past the bottom by exactly the difference (360, 302 and 444 points), until
    /// the inspector closed. Making the window taller or switching mode did not help, because
    /// the minimum was the content's.
    ///
    /// A frame with `minHeight: 0` answers that question with 0 whatever its content says, and
    /// lays the content out in the height the column really has, from the top. The content
    /// itself is measured at its real width there, where those texts take two or three lines.
    /// Every panel of the inspector keeps the part that can grow (its list, its scroll view) in
    /// a scrolling container of its own; the rest is a header and a few rows.
    func inspectorColumnFrame() -> some View {
        frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}
