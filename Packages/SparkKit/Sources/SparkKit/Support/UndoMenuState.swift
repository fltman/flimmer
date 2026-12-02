import Foundation
import Observation

/// What the Edit menu's Undo and Redo say and whether they can be chosen: "Ångra Begärt av
/// Jämmer" / "Undo Requested by Jämmer" for a named step, plain "Ångra" / "Undo" otherwise
/// (`UndoMenu.undoTitle`, in the app's own language).
///
/// WHY THIS EXISTS (pass 9, F3). SwiftUI owns the Edit menu's items: its built-in Undo and Redo
/// get their titles from SwiftUI's own string table, which has only the plain words ("Undo",
/// "Ångra"; there is no "Undo %@" in it), and SwiftUI writes those titles back onto the menu
/// items whenever it brings the menu bar up to date with the commands (an edit, a change of
/// focus, the menu being opened or read by an assistive app). A title set on the `NSMenuItem`
/// from outside (the app's `EditMenuUndoTitles`, e1c7f89) was overwritten that way, so the
/// menu said "Ångra" whatever the step was. The app therefore replaces SwiftUI's Undo and Redo
/// with its own (`CommandGroup(replacing: .undoRedo)`), whose titles are THIS state: SwiftUI
/// then shows the step's name itself.
///
/// The state follows the undo history the Edit menu acts on (`manager`, set by the app: the
/// key window's, the last key window's while Flimmer is not frontmost) after every step, undo
/// and redo (the undo managers' notifications) and whenever the app asks (`refresh`).
@MainActor
@Observable
public final class UndoMenuState {
    public static let shared = UndoMenuState()

    public private(set) var undoTitle: String
    public private(set) var redoTitle: String
    public private(set) var canUndo = false
    public private(set) var canRedo = false

    /// The undo history the Edit menu acts on now.
    @ObservationIgnored public var manager: @MainActor () -> UndoManager? = { nil } {
        didSet { refresh() }
    }
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var scheduled = false

    public init() {
        undoTitle = UndoMenu.undoTitle(nil)
        redoTitle = UndoMenu.redoTitle(nil)
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Follows every undo manager's steps, undos and redos (any manager: the one the menu
    /// acts on is read when the titles are set).
    public func start() {
        guard observers.isEmpty else { return }
        // (Not the checkpoint: `canRedo`, which `refresh` reads, posts one.)
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange,
                                          .NSUndoManagerDidRedoChange]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                if Thread.isMainThread { MainActor.assumeIsolated { self.schedule() } }
                else { Task { @MainActor in self.schedule() } }
            }
        }
    }

    /// Once the current undo, redo or registration has finished (its name is set by then).
    public func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor in
            scheduled = false
            refresh()
        }
    }

    /// Reads the titles and the enabled states from `manager` now. Only what changed is
    /// written, so SwiftUI updates the menu only then.
    public func refresh() {
        let current = manager()
        let undo = UndoMenu.undoTitle(current), redo = UndoMenu.redoTitle(current)
        let canUndo = current?.canUndo == true, canRedo = current?.canRedo == true
        if undo != undoTitle { undoTitle = undo }
        if redo != redoTitle { redoTitle = redo }
        if canUndo != self.canUndo { self.canUndo = canUndo }
        if canRedo != self.canRedo { self.canRedo = canRedo }
    }
}
