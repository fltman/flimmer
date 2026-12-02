import SwiftUI

public extension View {
    /// A SMALL MARK IS NEVER SQUEEZED. A status mark (a symbol and a word in a capsule) that
    /// was offered less width than its word needs broke the word letter by letter into a tall,
    /// narrow capsule ("F/el", "Va/rn/in/g": five marks in a third of the status gallery's
    /// width, and the same on any picture narrower than its mark). A mark is one line and as
    /// wide as its content, whatever it is offered: where there is no room it overlaps or is
    /// clipped by its container, which is visible and fixable, never an unreadable column.
    func keepsItsWidth() -> some View {
        lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}
