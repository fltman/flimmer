import Foundation
import os

// WHAT THE APP DOES BEFORE ITS PROCESS ENDS, IN ONE PLACE.
//
// A confirmed quit ends the app for certain: if AppKit has not come as far as the app delegate
// in 1.5 s (30 s once the delegate is reached: `QuitProgress.finishWithin`), `QuitController` calls `exit(0)`
// (`QuitProgress`). That last resort is acceptable only if everything the normal termination
// does has been done BEFORE the `exit`. So both ways out run the same function,
// `QuitCleanup.run()`, and it runs once however many times it is asked:
//
//  1. `markUploads`      uploads still in flight are marked as interrupted (`InterruptedUploads`),
//                        so that the project says so the next time it opens;
//  2. `saveWindowState`  the windows' frames and what else the app keeps about them;
//  3. `flush`            what the app persists (the defaults) is written out;
//  4. `removeTemporaryFiles` what must not outlive the run (the agent API's uploads, up to 2 GB
//                        each) is removed. It was done only in `applicationWillTerminate`, which
//                        the last resort's `exit(0)` never reaches;
//  5. `saveCanvases`     every open project's canvas changes are sent now, with no quiet wait
//                        (`OpenProjectSessions`): at quit no window closes, so the window's own
//                        last save never ran, and up to two seconds of edits were lost at an
//                        ordinary quit. BEFORE the helper stops:
//                        in Work on This Mac the save goes to the helper. Waited for at most
//                        `saveCanvasesWithin`; a save that failed or did not answer in time leaves
//                        the step pending, which the last resort's record and the log say;
//  6. `stopLocalHelper`  the helper is stopped IN ORDER (a shutdown request, then SIGTERM, then
//                        SIGKILL: `LocalServer.stop`), so the database closes cleanly;
//  7. `dropHelperSecret` its cookies and its secret are dropped.
//
// The quick steps come first, so that they are done whatever the canvas save and the helper
// take. Every use of the last resort is logged with what was still pending
// (`QuitLastResortLog`): if it becomes the usual way out, it shows.

/// The steps, in the order they run.
public enum QuitCleanupStage: String, CaseIterable, Sendable {
    case markUploads, saveWindowState, flush, removeTemporaryFiles, saveCanvases, stopLocalHelper, dropHelperSecret
}

/// Runs the steps once, in order. Asked again (the other way out, or twice the same way), it
/// waits for the run in progress and does nothing a second time.
@MainActor
public final class QuitCleanup {
    /// How long the quit waits for the canvas saves (`saveCanvases`), all projects together.
    ///
    /// A save is one PATCH of the changes since the last one (the window sends every two
    /// seconds, so it is small) and is answered well within a second, by a server and by the
    /// helper alike; without a limit of its own a save that hangs would hold the quit for the
    /// request's own timeout (URLSession's 60 s). 8 s leaves a slow network or a big board its
    /// time, and matches what the helper itself gives a request in flight when it is asked to
    /// shut down (up to 8 s), so in Work on This Mac a save still under way when the wait ends
    /// gets that much longer from the helper. The quit's other limits are counted with it:
    /// `QuitProgress.finishWithin` and `cleanupWithin` are the helper's slowest stop
    /// (`LocalServer.Timing.longestStop`, 21 s) PLUS this, so a quit that uses both in full is
    /// not taken for one that did not finish.
    public nonisolated static let saveCanvasesWithin: TimeInterval = 8

    public struct Actions {
        public var markUploads: @MainActor () -> Void
        public var saveWindowState: @MainActor () -> Void
        public var flush: @MainActor () -> Void
        public var removeTemporaryFiles: @MainActor () -> Void
        /// True when every open project's canvas is saved.
        public var saveCanvases: @MainActor @Sendable () async -> Bool
        public var stopLocalHelper: @MainActor () async -> Void
        public var dropHelperSecret: @MainActor () -> Void

        public init(markUploads: @escaping @MainActor () -> Void, saveWindowState: @escaping @MainActor () -> Void,
                    flush: @escaping @MainActor () -> Void, removeTemporaryFiles: @escaping @MainActor () -> Void,
                    saveCanvases: @escaping @MainActor @Sendable () async -> Bool,
                    stopLocalHelper: @escaping @MainActor () async -> Void, dropHelperSecret: @escaping @MainActor () -> Void) {
            self.markUploads = markUploads
            self.saveWindowState = saveWindowState
            self.flush = flush
            self.removeTemporaryFiles = removeTemporaryFiles
            self.saveCanvases = saveCanvases
            self.stopLocalHelper = stopLocalHelper
            self.dropHelperSecret = dropHelperSecret
        }
    }

    private let actions: Actions
    private let saveCanvasesWithin: TimeInterval
    private var task: Task<Void, Never>?
    /// Read from any thread (the guard that ends a process whose main thread is stuck).
    private let done = OSAllocatedUnfairLock<[QuitCleanupStage]>(initialState: [])

    /// `saveCanvasesWithin`: the canvas saves' limit (tests give a short one).
    public init(_ actions: Actions, saveCanvasesWithin: TimeInterval = QuitCleanup.saveCanvasesWithin) {
        self.actions = actions
        self.saveCanvasesWithin = saveCanvasesWithin
    }

    /// The steps that have finished, in the order they ran. A step that ran and did not do its
    /// work (canvas saves that failed or did not answer within their limit) is not among them.
    public nonisolated var finished: [QuitCleanupStage] { done.withLock { $0 } }
    /// The steps that have not finished yet, in order; after the run, the ones it could not do.
    public nonisolated var pending: [QuitCleanupStage] {
        let finished = finished
        return QuitCleanupStage.allCases.filter { !finished.contains($0) }
    }
    public nonisolated var isComplete: Bool { pending.isEmpty }
    public var hasStarted: Bool { task != nil }

    /// Everything, in order; returns when all of it is done.
    public func run() async {
        if task == nil {
            task = Task { @MainActor [actions, done, saveCanvasesWithin] in
                for stage in QuitCleanupStage.allCases {
                    var did = true
                    switch stage {
                    case .markUploads: actions.markUploads()
                    case .saveWindowState: actions.saveWindowState()
                    case .flush: actions.flush()
                    case .removeTemporaryFiles: actions.removeTemporaryFiles()
                    case .saveCanvases:
                        // nil: no answer within the limit. The quit goes on to the helper; the
                        // saves are not cancelled (what was sent stays sent).
                        did = await QuitCleanup.answer(within: saveCanvasesWithin, actions.saveCanvases) == true
                    case .stopLocalHelper: await actions.stopLocalHelper()
                    case .dropHelperSecret: actions.dropHelperSecret()
                    }
                    if did { done.withLock { $0.append(stage) } }
                }
            }
        }
        await task?.value
    }

    /// `work`'s answer, or nil when `limit` has passed first (`firstOf`, the shared limit). The
    /// work runs in a task of its own that is never cancelled (the Stop rule: what is sent at quit
    /// is sent from a task nobody cancels), and after the limit it is simply not waited for any more.
    static func answer(within limit: TimeInterval, _ work: @escaping @MainActor @Sendable () async -> Bool) async -> Bool? {
        await firstOf(limit: .seconds(limit)) { await work() }
    }
}

/// One use of the last resort: why, and what was pending.
public struct QuitLastResort: Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable {
        /// AppKit did not ask the app delegate within `QuitProgress.reachDelegateWithin`.
        case delegateNotReached
        /// The delegate was asked, and the termination did not finish within `QuitProgress.finishWithin`.
        case terminationDidNotFinish
        /// The main thread never came round again: the guard outside it ended the process.
        case mainThreadStuck
        /// The cleanup itself did not finish within its own limit.
        case cleanupTimedOut
    }
    public var at: Date
    public var reason: Reason
    public var elapsed: Double
    /// Cleanup steps that had not finished when the last resort was taken.
    public var pendingBefore: [String]
    /// Cleanup steps still not finished at the `exit` (empty unless the cleanup timed out).
    public var pendingAtExit: [String]
    /// What quitting was holding (uploads, unsaved edits), by id; and open sheets.
    public var holds: [String]
    public var openSheets: Int

    public init(at: Date, reason: Reason, elapsed: Double, pendingBefore: [QuitCleanupStage], pendingAtExit: [QuitCleanupStage] = [],
                holds: [String], openSheets: Int) {
        self.at = at
        self.reason = reason
        self.elapsed = elapsed
        self.pendingBefore = pendingBefore.map(\.rawValue)
        self.pendingAtExit = pendingAtExit.map(\.rawValue)
        self.holds = holds
        self.openSheets = openSheets
    }

    /// One line for the log. Ids and counts only: no names, no addresses.
    public func line(count: Int) -> String {
        func list(_ items: [String]) -> String { items.isEmpty ? "nothing" : items.joined(separator: ", ") }
        return "last-resort quit #\(count) (\(reason.rawValue)) \(String(format: "%.1f", elapsed)) s after the confirmation: "
            + "pending before the cleanup: \(list(pendingBefore)); not done at exit: \(list(pendingAtExit)); "
            + "held: \(list(holds)); open sheets: \(openSheets)"
    }
}

/// The app's own record of last-resort quits (in its defaults: the unified log ages out): how
/// many there have been and the latest ones, so that it shows if this becomes the usual case.
public struct QuitLastResortLog {
    public static let countKey = "quit.lastResort.count"
    public static let entriesKey = "quit.lastResort.entries"
    public static let unreportedKey = "quit.lastResort.unreported"
    public static let kept = 20

    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var count: Int { defaults.integer(forKey: Self.countKey) }

    public var entries: [QuitLastResort] {
        guard let data = defaults.data(forKey: Self.entriesKey) else { return [] }
        return (try? JSONDecoder().decode([QuitLastResort].self, from: data)) ?? []
    }

    /// Records one use, writes it out at once (the process is about to end) and returns its line.
    /// Recording the same use again (the cleanup's result after the first record) replaces it.
    @discardableResult
    public func record(_ use: QuitLastResort, replacingLatest: Bool = false) -> String {
        var all = entries
        if replacingLatest, !all.isEmpty { all.removeLast() } else { defaults.set(count + 1, forKey: Self.countKey) }
        all.append(use)
        defaults.set(try? JSONEncoder().encode(Array(all.suffix(Self.kept))), forKey: Self.entriesKey)
        defaults.set(true, forKey: Self.unreportedKey)
        defaults.synchronize()
        return use.line(count: count)
    }

    /// At the next launch: the line of the last quit if it was a last-resort one, once.
    public func takeUnreported() -> String? {
        guard defaults.bool(forKey: Self.unreportedKey) else { return nil }
        defaults.removeObject(forKey: Self.unreportedKey)
        return entries.last.map { $0.line(count: count) }
    }
}

/// Uploads that were in flight when the app quit: marked at quit, said when the project opens
/// next ("Uppladdningen avbröts när Flimmer avslutades…"), once.
public struct InterruptedUploads {
    public static let key = "uploads.interruptedAtQuit"
    /// The id a view holds quit by while an upload to a project is going (`View.holdsQuit`).
    public static func holdId(projectId: String) -> String { "upload.\(projectId)" }
    public static var message: String { L("quit.uploadInterrupted") }

    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var projectIds: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    /// Marks the projects whose upload holds quit (ids `upload.<project id>`); other holds are ignored.
    public func mark(holdIds: [String]) {
        let ids = holdIds.compactMap { $0.hasPrefix("upload.") ? String($0.dropFirst("upload.".count)) : nil }.filter { !$0.isEmpty }
        guard !ids.isEmpty else { return }
        var all = projectIds
        for id in ids where !all.contains(id) { all.append(id) }
        defaults.set(all, forKey: Self.key)
    }

    /// True once for a project whose upload was interrupted.
    public func take(projectId: String) -> Bool {
        var all = projectIds
        guard let index = all.firstIndex(of: projectId) else { return false }
        all.remove(at: index)
        if all.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(all, forKey: Self.key) }
        return true
    }
}
