import AppKit
import SwiftUI
import SparkKit

/// The Edit menu's Undo and Redo name the step they take back or do again ("Ångra Begärt av
/// Jämmer", "Undo Requested by Jämmer"), also while the menu is closed, while Flimmer is not
/// frontmost, and when the step was registered outside an event (an agent's or a sibling's
/// change, a job that finished).
///
/// They are the app's own items (`UndoRedoCommands`, replacing SwiftUI's `.undoRedo` group),
/// titled by SparkKit `UndoMenuState`. SwiftUI's built-in Undo and Redo only ever said "Ångra" /
/// "Gör om": their titles come from SwiftUI's string table, which has no "Undo %@", and SwiftUI
/// writes them back onto the menu items whenever it updates the menu bar, so the titles this
/// type used to set on the `NSMenuItem`s (e1c7f89) were overwritten before anyone read them
/// (pass 9, F3: five times "Ångra" / "Gör om" in `safemenu`).
@MainActor
enum EditMenuUndoTitles {
    /// The key window, kept while Flimmer is not frontmost (then `NSApp.keyWindow` and
    /// `mainWindow` are nil, and the menu would say the plain words: Jämmer is frontmost when
    /// it sends, and an assistive app may read the menu then).
    private static weak var lastKey: NSWindow?

    /// The undo history the Edit menu acts on: a text's own while it has the insertion point
    /// (typing in a field or in the screenplay), else the one the window registered for what is
    /// in front (`UndoScopeRouter`: the mode's, the animatic draft's), else the window's own.
    static func manager() -> UndoManager? {
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? lastKey
        if let text = window?.firstResponder as? NSText { return text.undoManager }
        if let scoped = UndoScopeRouter.manager(for: window) { return scoped }
        return window?.undoManager
    }

    /// Starts following the undo histories and the key window.
    static func start() {
        let state = UndoMenuState.shared
        state.manager = { manager() }
        state.start()
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                lastKey = window
                state.schedule()
            }
        }
        // After every event (a click into a text field changes the first responder and with
        // it, perhaps, the history), and when a history is emptied (no notification says so).
        center.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { state.schedule() }
        }
    }

    /// ⌘Z / ⇧⌘Z: a text with the insertion point gets `undo:` through the responder chain, as
    /// AppKit's own items do (it undoes its typing). Otherwise the history the menu shows is
    /// undone directly, so the menu and ⌘Z always act on the same one.
    static func perform(undo: Bool) {
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? lastKey
        if (window?.firstResponder as? NSText) != nil, NSApp.sendAction(Selector(undo ? "undo:" : "redo:"), to: nil, from: nil) { return }
        guard let manager = manager() else { return }
        if undo, manager.canUndo { manager.undo() } else if !undo, manager.canRedo { manager.redo() }
    }
}

/// Redigera › Ångra / Gör om, in place of SwiftUI's: the step's name is in the title.
struct UndoRedoCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .undoRedo) { UndoRedoMenuItems() }
    }
}

private struct UndoRedoMenuItems: View {
    private let state = UndoMenuState.shared

    var body: some View {
        Button(state.undoTitle) { EditMenuUndoTitles.perform(undo: true) }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!state.canUndo)
        Button(state.redoTitle) { EditMenuUndoTitles.perform(undo: false) }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!state.canRedo)
    }
}
