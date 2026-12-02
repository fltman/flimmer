import Foundation

extension UndoManager {
    /// Registers what `register` adds as one undo step of its own (the series' shared rules, Glimmer's
    /// pattern).
    ///
    /// With `groupsByEvent` (the default) the undo manager opens a group on the first
    /// registration and closes it only when the run loop comes round after an event. Changes
    /// that are not events (an agent API request, a sibling round trip, an upload or job that
    /// finishes) can then land in the same open group, and one ⌘Z takes several of them back,
    /// depending on timing. So such a change gets an explicit group with automatic grouping
    /// off, and never opens an automatic one. Everything registered inside `register` (an
    /// import with several parts) is that one step.
    ///
    /// Two things this must never do, since both make the next `undo()` outside the event
    /// loop throw NSInternalInconsistencyException: close a leftover automatic group by hand,
    /// or call `beginUndoGrouping` while `groupsByEvent` is on. While undoing or redoing the
    /// manager builds the opposite step itself, so `register` just runs.
    ///
    /// Such a step is registered outside any event (and the redo of one while undoing), so
    /// nothing tells the Edit menu: afterwards `UndoMenu.revalidate` runs (the app updates
    /// the main menu), or ⇧⌘Z can stay disabled after ⌘Z.
    public func separateStep(_ register: () -> Void) {
        defer { UndoMenu.stepRegistered() }
        guard !isUndoing, !isRedoing else {
            register()
            return
        }
        let automatic = groupsByEvent
        groupsByEvent = false
        beginUndoGrouping()
        register()
        endUndoGrouping()
        groupsByEvent = automatic
    }
}

/// The Edit menu's Undo and Redo after a step registered outside an event.
public enum UndoMenu {
    /// Set by the app: revalidates the menu items (`NSApp.mainMenu?.update()`).
    @MainActor public static var revalidate: @MainActor () -> Void = {}
    /// How many revalidations were scheduled (for tests).
    @MainActor public private(set) static var scheduled = 0

    /// Runs `revalidate` once the current undo, redo or registration has finished (on the
    /// next turn of the main queue), when the manager's state is final.
    public static func stepRegistered() {
        Task { @MainActor in
            scheduled += 1
            revalidate()
        }
    }
}

extension UndoMenu {
    /// The Edit menu's Undo item for `manager`: "Ångra Begärt av Jämmer" / "Undo Requested by
    /// Jämmer" for a named step (a sibling's plan, a transcript, a timeline edit), plain "Ångra" /
    /// "Undo" without a name or a step. In the app's own language (the catalog), not the system's.
    public static func undoTitle(_ manager: UndoManager?) -> String {
        guard let manager, manager.canUndo, !manager.undoActionName.isEmpty else { return L("undoMenu.undo") }
        return L("undoMenu.undoNamed", manager.undoActionName)
    }

    /// The Edit menu's Redo item: "Gör om Begärt av Jämmer" / "Redo Requested by Jämmer", or plain.
    public static func redoTitle(_ manager: UndoManager?) -> String {
        guard let manager, manager.canRedo, !manager.redoActionName.isEmpty else { return L("undoMenu.redo") }
        return L("undoMenu.redoNamed", manager.redoActionName)
    }
}
