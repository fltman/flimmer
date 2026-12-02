#if canImport(AppKit)
import AppKit

public extension NSAlert {
    /// Return never chooses what costs money, deletes or ends something (as in
    /// Jämmer's `returnNeverPays`): no button answers Return, so the choice needs a click, and
    /// Avbryt (the button at `cancel`) answers Esc in every language. AppKit gives Esc only to a
    /// button titled exactly "Cancel", which a Swedish "Avbryt" is not, and Return to the first
    /// button, whatever it does. Call it after the buttons are added.
    func returnNeverConfirms(cancel: Int) {
        for (index, button) in buttons.enumerated() {
            button.keyEquivalent = index == cancel ? "\u{1b}" : ""
            button.keyEquivalentModifierMask = []
        }
    }
}
#endif
