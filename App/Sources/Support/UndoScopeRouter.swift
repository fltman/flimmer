import AppKit
import SwiftUI
import SparkKit

/// Which undo history the Edit menu and ⌘Z act on in a window: a project window
/// registers the history of the mode in front (`ProjectUndoScopes.current`), the animatic's
/// sheet its draft's. A text with the insertion point keeps its own typing history
/// (`EditMenuUndoTitles.manager`).
///
/// A child window (a popover) belongs to the window it is shown from (`parent`). A sheet does
/// not reach its parent's history: it has its own or none.
@MainActor
enum UndoScopeRouter {
    private struct Entry {
        weak var window: NSWindow?
        let manager: @MainActor () -> UndoManager?
    }
    private static var entries: [ObjectIdentifier: Entry] = [:]

    /// From now on `window`'s Edit menu acts on `manager()` (read each time the menu asks).
    static func register(_ window: NSWindow, manager: @escaping @MainActor () -> UndoManager?) {
        entries = entries.filter { $0.value.window != nil }
        entries[ObjectIdentifier(window)] = Entry(window: window, manager: manager)
        UndoMenuState.shared.schedule()
    }

    static func unregister(_ window: NSWindow) {
        entries[ObjectIdentifier(window)] = nil
        UndoMenuState.shared.schedule()
    }

    /// The history registered for `window`, or for the window it is a child of (a popover).
    static func manager(for window: NSWindow?) -> UndoManager? {
        var current = window
        var hops = 0
        while let w = current, hops < 8 {
            if let entry = entries[ObjectIdentifier(w)], entry.window === w { return entry.manager() }
            current = w.parent
            hops += 1
        }
        return nil
    }
}

/// Hands the window this view is in to `found` when the view lands in one (to register it
/// with `UndoScopeRouter`).
struct WindowAccess: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> Reader { Reader(found: found) }
    func updateNSView(_ view: Reader, context: Context) { view.found = found }

    final class Reader: NSView {
        var found: @MainActor (NSWindow) -> Void
        init(found: @escaping @MainActor (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}
