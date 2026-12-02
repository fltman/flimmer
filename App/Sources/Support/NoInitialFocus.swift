import AppKit
import SwiftUI

extension View {
    /// The sheet or window opens with no text field focused. AppKit otherwise focuses the first
    /// field in the key view loop when the window becomes key; for a password field that makes
    /// macOS pop up AutoFill ("Lösenord…") before the user has asked for anything.
    /// Clicking or tabbing into a field still works as usual.
    func noInitialTextFocus() -> some View {
        background(InitialFocusSink().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// An invisible view that takes the window's first responder when it is added, so AppKit has
/// no reason to pick a text field.
private struct InitialFocusSink: NSViewRepresentable {
    final class Sink: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            window.makeFirstResponder(self)
        }
    }

    func makeNSView(context: Context) -> Sink { Sink() }
    func updateNSView(_ nsView: Sink, context: Context) {}
}
