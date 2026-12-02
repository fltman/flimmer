import Foundation

/// Something open in a window that has work only the server keeps: an open project, whose
/// canvas changes are sent about two seconds after they are made (`CanvasSaver`). Saved at quit
/// (`OpenProjectSessions`) and before its window closes (`ProjectCloseGuard`).
@MainActor
public protocol QuitSaving: AnyObject, Sendable {
    /// Canvas changes the server has not taken yet (not sent, on their way, or refused), that a
    /// save could still send.
    var hasUnsavedCanvas: Bool { get }
    /// The question its window asks before the project is ended under the user
    /// (`ProjectCloseGuard`); nil for something without a window of its own.
    var leaveGuard: ProjectCloseGuard? { get }
    /// Sends what is unsaved now, with no quiet wait, and waits for a save already on its way.
    /// True when nothing is left unsaved afterwards.
    func saveBeforeQuit() async -> Bool
    /// What the server has not taken is kept on this Mac and sent when the project opens again
    /// (`CanvasJournal`): closing anyway loses nothing.
    var keepsCanvasOnThisMac: Bool { get }
    /// The journal tries once more to write what waits, before the question is asked (block
    /// export): true when the changes are kept on this Mac now.
    func retryKeepingCanvasOnThisMac() -> Bool
    /// What Exportera ändringarna… writes: the canvas and its waiting changes, as
    /// `CanvasJournalRescue.export` writes them. Nil: nothing to export (the journal was let go).
    var canvasExport: CanvasJournalOrphan? { get }
}

public extension QuitSaving {
    var keepsCanvasOnThisMac: Bool { false }
    func retryKeepingCanvasOnThisMac() -> Bool { keepsCanvasOnThisMac }
    var canvasExport: CanvasJournalOrphan? { nil }
}

/// The open project sessions, for the quit's step `saveCanvases` (`QuitCleanup`): at quit no
/// window closes, so the window's own last save (in its teardown) never runs, and without this
/// step up to two seconds of canvas edits were lost at an ordinary
/// quit.
///
/// Held WEAKLY: the register never keeps a window's session alive. A session joins when its
/// window starts it (`ProjectSession.run`) and leaves when its teardown has made its own last
/// save; a window closed before the quit has saved already, and if its teardown is still
/// saving, the quit's save waits for that save (`CanvasSaver`) rather than sending it twice.
@MainActor
public final class OpenProjectSessions {
    public static let shared = OpenProjectSessions()

    private struct Entry {
        weak var session: (any QuitSaving)?
    }
    private var entries: [ObjectIdentifier: Entry] = [:]

    public init() {}

    public func opened(_ session: any QuitSaving) {
        prune()
        entries[ObjectIdentifier(session)] = Entry(session: session)
    }

    public func closed(_ session: any QuitSaving) {
        entries[ObjectIdentifier(session)] = nil
        prune()
    }

    /// The sessions still open (a session that went away without leaving is not among them).
    public var sessions: [any QuitSaving] { entries.values.compactMap(\.session) }

    /// The open projects' questions, for what ends them all (signing out, a switch of mode):
    /// `ProjectCloseGuard.leave(_:then:stay:)` asks them one at a time.
    public var leaveGuards: [ProjectCloseGuard] { sessions.compactMap(\.leaveGuard) }

    /// Every open session's unsaved work, now, all at once. Each save goes in a task of its own
    /// that nothing cancels (the Stop rule); the time limit is the quit's (`QuitCleanup`), which
    /// stops WAITING for them, never the saves themselves. True when nothing is left unsaved.
    public func saveAll() async -> Bool {
        let saves = sessions.map { session in Task { @MainActor in await session.saveBeforeQuit() } }
        var allSaved = true
        for save in saves {
            if await !save.value { allSaved = false }
        }
        return allSaved
    }

    private func prune() { entries = entries.filter { $0.value.session != nil } }
}
